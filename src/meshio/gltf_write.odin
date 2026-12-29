// SPDX-License-Identifier: GPL-2.0-or-later
// glTF 2.0 writing: .glb with embedded buffers and pictures, or .gltf beside a .bin.
package meshio

import "core:encoding/base64"
import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "src:lib/savefile"
import "src:scene"
import "src:texture"

@(private)
gltf_uri_encode :: proc(s: string, allocator := context.temp_allocator) -> string {
	// Escape characters that would break a JSON string or URI; model names are short.
	b := strings.builder_make(allocator)
	for ch in transmute([]u8)s {
		switch ch {
		case '\\': strings.write_string(&b, "\\\\")
		case '"': strings.write_string(&b, "\\\"")
		case '\n': strings.write_string(&b, "\\n")
		case '\r': strings.write_string(&b, "\\r")
		case '\t': strings.write_string(&b, "\\t")
		case: 
			if ch < 0x20 do fmt.sbprintf(&b, "\\u%04x", ch)
			else do strings.write_byte(&b, ch)
		}
	}
	return strings.to_string(b)
}

@(private)
gltf_json_string :: proc(s: string) -> string {
	// Reuse the JSON escaper for embedding names.
	return gltf_uri_encode(s)
}

@(private)
gltf_put_u32_le :: proc(out: ^[dynamic]u8, v: u32) {
	append(out, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
gltf_put_u16_le :: proc(out: ^[dynamic]u8, v: u16) {
	append(out, u8(v), u8(v >> 8))
}

@(private)
gltf_put_f32_le :: proc(out: ^[dynamic]u8, v: f32) {
	gltf_put_u32_le(out, transmute(u32)v)
}

@(private)
gltf_pad4 :: proc(out: ^[dynamic]u8, pad_byte: u8 = 0) {
	for len(out^) % 4 != 0 do append(out, pad_byte)
}

// Write a .glb from a mesh. Each group becomes a mesh/primitive; frames become morph targets.
// looks: each group's material, for a mesh with several (Mesh.group_look); the others are as material_color and nodes say.
write_glb :: proc(m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil, nodes: ^Nodes_Bake = nil, name_game_files := false, looks: []scene.Material = nil) -> (bytes: []u8, ok: bool, message: string) {
	if len(m.faces) == 0 do return nil, false, "no faces to write"
	for f, fi in m.frames do if len(f) != len(m.positions) do return nil, false, fmt.tprintf("animation frame %d does not match the model's points", fi + 1)
	// Gather vertices/indices per group.
	Group_Part :: struct {
		name:      string,
		group:     int,
		positions: [dynamic]scene.Vec3,
		uvs:       [dynamic][2]f32,
		luvs:      [dynamic][2]f32,
		colors:    [dynamic][4]u8,
		normals:   [dynamic]scene.Vec3,
		kept:      [dynamic]i32,   // the normal the model came with, or -1
		has_kept:  bool,
		indices:   [dynamic]u32,
		old_vertex: [dynamic]u32,
		image_bytes: []u8,
		image_mime:  string,
		image_name:  string,   // a picture named, not copied in: it stays in a game's files
		has_image:   bool,
		alpha_cutoff: f32,
	}
	parts: [dynamic]Group_Part
	parts.allocator = context.temp_allocator
	max_corners := 0
	for f in m.faces do max_corners = max(max_corners, int(f.count))
	tri_buf := make([]u32, max(0, max_corners - 2) * 3, context.temp_allocator)
	part_of := make(map[int]int, context.temp_allocator)
	for f in m.faces {
		gi := int(f.group)
		pi, has := part_of[gi]
		if !has {
			pi = len(parts)
			part_of[gi] = pi
			p: Group_Part
			p.positions.allocator = context.temp_allocator
			p.uvs.allocator = context.temp_allocator
			p.luvs.allocator = context.temp_allocator
			p.colors.allocator = context.temp_allocator
			p.normals.allocator = context.temp_allocator
			p.kept.allocator = context.temp_allocator
			p.indices.allocator = context.temp_allocator
			p.old_vertex.allocator = context.temp_allocator
			name := "mesh"
			if gi < len(m.groups) && m.groups[gi] != "" do name = m.groups[gi]
			p.name = name
			p.group = gi
			if gi < len(m.group_alpha_cutoff) do p.alpha_cutoff = m.group_alpha_cutoff[gi]
			append(&parts, p)
		}
		p := &parts[pi]
	}
	// Smooth vertex normals average the smooth faces at each spatial point (so a point split
	// across UV seams keeps one smooth normal); flat faces use their own.
	face_normals := make([]scene.Vec3, len(m.faces), context.temp_allocator)
	smooth_acc := make(map[[3]f32]scene.Vec3, len(m.positions), context.temp_allocator)
	for f, fi in m.faces {
		fn := scene.mesh_face_normal(m, fi)
		if gltf_len(fn) < 1e-9 do fn = {0, 1, 0}   // glTF wants unit normals, even on a face with no area
		face_normals[fi] = fn
		if f.smooth {
			for k in 0 ..< f.count {
				p := m.positions[m.corners[f.first + k].vertex]
				acc := smooth_acc[p]
				acc.x += fn.x
				acc.y += fn.y
				acc.z += fn.z
				smooth_acc[p] = acc
			}
		}
	}
	for p in smooth_acc {
		n := smooth_acc[p]
		l := gltf_len(n)
		if l > 1e-9 {
			n.x /= l; n.y /= l; n.z /= l
		} else {
			n = {}
		}
		smooth_acc[p] = n
	}
	// Vertex dedup key: group, point, texture position, normal and smooth/flat side.
	V_Key :: struct {
		group:  int,
		vertex: u32,
		u, v:   f32,
		lu, lv: f32,
		color:  [4]u8,
		nx, ny, nz: f32,
		smooth: bool,
		kept:   i32,
	}
	whole := m
	corner_normals := scene.mesh_corner_normals(&whole)
	vmap := make(map[V_Key]u32, context.temp_allocator)
	seen := make([]bool, len(m.positions), context.temp_allocator)
	split := false   // a point became several vertices
	for f, fi in m.faces {
		gi := int(f.group)
		pi := part_of[gi]
		p := &parts[pi]
		fn := face_normals[fi]
		tn := scene.mesh_face_triangles(m, m.positions[:], f, tri_buf)
		for ti in 0 ..< tn {
			for k in 0 ..< 3 {
				ci := tri_buf[ti * 3 + k]
				c := m.corners[ci]
				nrm := fn
				if f.smooth {
					if acc, has := smooth_acc[m.positions[c.vertex]]; has {
						nrm = acc
						if gltf_len(nrm) < 1e-9 do nrm = fn
					}
				}
				kept := corner_normals[ci] if corner_normals != nil else -1
				if kept >= 0 do nrm = scene.mesh_kept_normal(m, kept, 0)
				vk := V_Key{gi, c.vertex, c.uv.x, c.uv.y, c.light_uv.x, c.light_uv.y, c.color, nrm.x, nrm.y, nrm.z, f.smooth, kept}
				li, has := vmap[vk]
				if !has {
					li = u32(len(p.positions))
					vmap[vk] = li
					split |= seen[c.vertex]
					seen[c.vertex] = true
					append(&p.positions, m.positions[c.vertex])
					append(&p.uvs, c.uv)
					append(&p.luvs, c.light_uv)
					append(&p.colors, c.color if c.color.a != 0 else 255)
					append(&p.normals, nrm)
					append(&p.kept, kept)
					p.has_kept |= kept >= 0
					append(&p.old_vertex, c.vertex)
				}
				append(&p.indices, li)
			}
		}
	}
	if len(parts) == 0 do return nil, false, "no triangle faces to write"
	// Resolve each group's picture into bytes to embed as a bufferView image.
	m_copy := m
	for &p in parts {
		img := m.group_images[p.group] if p.group >= 0 && p.group < len(m.group_images) else ""
		resolved := texture.resolve_mesh_group_image(&m_copy, p.group)
		if img == "" && resolved == "" do continue
		if nodes != nil && nodes.made do continue   // it is in the nodes' pictures
		src := resolved if resolved != "" else img
		data: []u8
		mime := "image/png"
		if name_game_files && strings.has_prefix(src, texture.GAME_FILE) {
			p.image_name, p.has_image = strings.clone(src, context.temp_allocator), true
			continue
		}
		if texture.is_game_picture(src) {
			data = texture.package_picture_png(src) or_continue
		} else if strings.has_prefix(src, "data:") {
			comma := strings.index_byte(src, ',')
			if comma < 0 do continue
			head := src[:comma]
			if !strings.has_suffix(head, ";base64") do continue
			semi := strings.index_byte(head, ';')
			if semi > 5 do mime = head[5:semi]
			decoded, derr := base64.decode(src[comma + 1:], base64.DEC_TABLE, context.temp_allocator)
			if derr != nil || len(decoded) == 0 do continue
			data = decoded
		} else {
			resolved = meshio_native_path(resolved)
			if resolved == "" do continue
			file_data, ferr := os.read_entire_file(resolved, context.temp_allocator)
			if ferr != nil || len(file_data) == 0 do continue
			data = file_data
			lower := strings.to_lower(resolved, context.temp_allocator)
			if strings.has_suffix(lower, ".jpg") || strings.has_suffix(lower, ".jpeg") do mime = "image/jpeg"
			else if strings.has_suffix(lower, ".tga") do mime = "image/x-tga"
			else if strings.has_suffix(lower, ".bmp") do mime = "image/bmp"
		}
		if mime != "image/png" && mime != "image/jpeg" {
			// glTF images must be PNG or JPEG; other picture files are converted.
			tex, tok, _ := texture.texture_load(src)
			if !tok do continue
			png_data, pok := texture.texture_png(tex)
			if !pok do continue
			data, mime = png_data, "image/png"
		}
		p.image_bytes = data
		p.image_mime = mime
		p.has_image = true
	}
	bin: [dynamic]u8
	bin.allocator = context.temp_allocator
	acc_s: [dynamic]string
	view_s: [dynamic]string
	mesh_s: [dynamic]string
	node_s: [dynamic]string
	mat_s: [dynamic]string
	tex_s: [dynamic]string
	img_s: [dynamic]string
	acc_s.allocator = context.temp_allocator
	view_s.allocator = context.temp_allocator
	mesh_s.allocator = context.temp_allocator
	node_s.allocator = context.temp_allocator
	mat_s.allocator = context.temp_allocator
	tex_s.allocator = context.temp_allocator
	img_s.allocator = context.temp_allocator
	has_factor := false
	factor := scene.Vec3{}
	if c, cok := material_color.?; cok {
		factor = c
		has_factor = true
	} else if m.has_import_color {
		factor = m.import_color
		has_factor = true
	}
	acc_count, view_count := 0, 0
	add_view :: proc(view_s: ^[dynamic]string, view_count: ^int, off, byte_len, target: int) -> int {
		append(view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d,\"target\":%d}}", off, byte_len, target, allocator = context.temp_allocator))
		idx := view_count^
		view_count^ += 1
		return idx
	}
	add_acc :: proc(acc_s: ^[dynamic]string, acc_count: ^int, bv: int, count: int, typ: string, comp: int, minmax: string) -> int {
		append(acc_s, fmt.aprintf("{{\"bufferView\":%d,\"componentType\":%d,\"count\":%d,\"type\":\"%s\"%s}}", bv, comp, count, typ, minmax, allocator = context.temp_allocator))
		idx := acc_count^
		acc_count^ += 1
		return idx
	}
	// The pictures of a material's nodes, one of each for the whole model: their texture numbers.
	node_tex := [Nodes_Channel]int{.Colour = -1, .Metal_Rough = -1, .Bumps = -1, .Glow = -1}
	if nodes != nil do for png_data, ch in nodes.pictures {
		if png_data == nil do continue
		gltf_pad4(&bin)
		append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", len(bin), len(png_data), allocator = context.temp_allocator))
		append(&bin, ..png_data)
		node_tex[ch] = len(tex_s)
		append(&tex_s, fmt.aprintf("{{\"source\":%d}}", len(img_s), allocator = context.temp_allocator))
		append(&img_s, fmt.aprintf("{{\"bufferView\":%d,\"mimeType\":\"image/png\"}}", view_count, allocator = context.temp_allocator))
		view_count += 1
	}
	strong_glow := nodes != nil && max(nodes.glow.x, nodes.glow.y, nodes.glow.z) > 1
	for l in looks do if max(l.emission.x, l.emission.y, l.emission.z) > 1 do strong_glow = true
	has_colors := scene.mesh_has_colors(m)
	for p, pi in parts {
		// POSITION
		gltf_pad4(&bin)
		off := len(bin)
		lo, hi := scene.Vec3{1e30, 1e30, 1e30}, scene.Vec3{-1e30, -1e30, -1e30}
		for pos in p.positions {
			gltf_put_f32_le(&bin, pos.x); gltf_put_f32_le(&bin, pos.y); gltf_put_f32_le(&bin, pos.z)
			lo.x = min(lo.x, pos.x); lo.y = min(lo.y, pos.y); lo.z = min(lo.z, pos.z)
			hi.x = max(hi.x, pos.x); hi.y = max(hi.y, pos.y); hi.z = max(hi.z, pos.z)
		}
		bv_pos := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
		mm := fmt.tprintf(",\"min\":[%v,%v,%v],\"max\":[%v,%v,%v]", lo.x, lo.y, lo.z, hi.x, hi.y, hi.z)
		apos := add_acc(&acc_s, &acc_count, bv_pos, len(p.positions), "VEC3", 5126, mm)
		// TEXCOORD_0
		gltf_pad4(&bin)
		off = len(bin)
		for uv in p.uvs { gltf_put_f32_le(&bin, uv.x); gltf_put_f32_le(&bin, uv.y) }
		bv_uv := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
		auv := add_acc(&acc_s, &acc_count, bv_uv, len(p.uvs), "VEC2", 5126, "")
		// TEXCOORD_1: where the lightmap is read, when the mesh has one
		aluv := -1
		if m.lightmap != "" {
			gltf_pad4(&bin)
			off = len(bin)
			for uv in p.luvs { gltf_put_f32_le(&bin, uv.x); gltf_put_f32_le(&bin, uv.y) }
			bv_luv := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			aluv = add_acc(&acc_s, &acc_count, bv_luv, len(p.luvs), "VEC2", 5126, "")
		}
		// COLOR_0: Prelight's corner colours, when the mesh has them
		acol := -1
		if has_colors {
			gltf_pad4(&bin)
			off = len(bin)
			for col in p.colors do append(&bin, col.r, col.g, col.b, 255)
			bv_col := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			acol = add_acc(&acc_s, &acc_count, bv_col, len(p.colors), "VEC4", 5121, ",\"normalized\":true")
		}
		// NORMAL
		gltf_pad4(&bin)
		off = len(bin)
		for n in p.normals {
			gltf_put_f32_le(&bin, n.x); gltf_put_f32_le(&bin, n.y); gltf_put_f32_le(&bin, n.z)
		}
		bv_norm := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
		anorm := add_acc(&acc_s, &acc_count, bv_norm, len(p.normals), "VEC3", 5126, "")
		// _KEPT: 1 where the normal is the one the model came with, not worked out from its faces.
		akept := -1
		if p.has_kept {
			gltf_pad4(&bin)
			off = len(bin)
			for kept in p.kept do gltf_put_f32_le(&bin, 1 if kept >= 0 else 0)
			bv_kept := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			akept = add_acc(&acc_s, &acc_count, bv_kept, len(p.kept), "SCALAR", 5126, "")
		}
		// _POINT: the point each vertex was, for the reader to join a seam's again. (glTF has no whole
		// numbers of this size for a vertex; a float counts exactly to 2^24.)
		apoint := -1
		if split && len(m.positions) <= 1 << 24 {
			gltf_pad4(&bin)
			off = len(bin)
			for old_v in p.old_vertex do gltf_put_f32_le(&bin, f32(old_v))
			bv_point := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			apoint = add_acc(&acc_s, &acc_count, bv_point, len(p.old_vertex), "SCALAR", 5126, "")
		}
		// JOINTS_0 / WEIGHTS_0 for rigged meshes.
		ajoints, aweights := -1, -1
		if len(m.bones) > 0 {
			gltf_pad4(&bin)
			off = len(bin)
			for old_v in p.old_vertex {
				sk: scene.Mesh_Skin
				if int(old_v) < len(m.skin) do sk = m.skin[old_v]
				for k in 0 ..< 4 do gltf_put_u16_le(&bin, sk.bone[k])
			}
			bv_joints := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			ajoints = add_acc(&acc_s, &acc_count, bv_joints, len(p.positions), "VEC4", 5123, "")
			gltf_pad4(&bin)
			off = len(bin)
			for old_v in p.old_vertex {
				sk: scene.Mesh_Skin
				if int(old_v) < len(m.skin) do sk = m.skin[old_v]
				for k in 0 ..< 4 do gltf_put_f32_le(&bin, sk.weight[k])
			}
			bv_weights := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			aweights = add_acc(&acc_s, &acc_count, bv_weights, len(p.positions), "VEC4", 5126, "")
		}
		// indices (uint32)
		gltf_pad4(&bin)
		off = len(bin)
		for idx in p.indices do gltf_put_u32_le(&bin, idx)
		bv_idx := add_view(&view_s, &view_count, off, len(bin) - off, 34963)
		aidx := add_acc(&acc_s, &acc_count, bv_idx, len(p.indices), "SCALAR", 5125, "")
		// Morph targets.
		target_json: [dynamic]string
		target_json.allocator = context.temp_allocator
		for frame, fi in m.frames {
			gltf_pad4(&bin)
			off = len(bin)
			dlo, dhi := scene.Vec3{1e30, 1e30, 1e30}, scene.Vec3{-1e30, -1e30, -1e30}
			for old_v in p.old_vertex {
				d := frame[old_v] - m.positions[old_v]
				gltf_put_f32_le(&bin, d.x); gltf_put_f32_le(&bin, d.y); gltf_put_f32_le(&bin, d.z)
				dlo.x = min(dlo.x, d.x); dlo.y = min(dlo.y, d.y); dlo.z = min(dlo.z, d.z)
				dhi.x = max(dhi.x, d.x); dhi.y = max(dhi.y, d.y); dhi.z = max(dhi.z, d.z)
			}
			bv_t := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			dmm := fmt.tprintf(",\"min\":[%v,%v,%v],\"max\":[%v,%v,%v]", dlo.x, dlo.y, dlo.z, dhi.x, dhi.y, dhi.z)
			at := add_acc(&acc_s, &acc_count, bv_t, len(p.positions), "VEC3", 5126, dmm)
			turned := ""
			if p.has_kept {
				gltf_pad4(&bin)
				off = len(bin)
				for kept in p.kept {
					d: scene.Vec3
					if kept >= 0 do d = scene.mesh_kept_normal(m, kept, fi + 1) - scene.mesh_kept_normal(m, kept, 0)
					gltf_put_f32_le(&bin, d.x); gltf_put_f32_le(&bin, d.y); gltf_put_f32_le(&bin, d.z)
				}
				bv_n := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
				turned = fmt.tprintf(",\"NORMAL\":%d", add_acc(&acc_s, &acc_count, bv_n, len(p.kept), "VEC3", 5126, ""))
			}
			append(&target_json, fmt.aprintf("{{\"POSITION\":%d%s}}", at, turned, allocator = context.temp_allocator))
		}
		// Material, embedded image and alpha cutout for this group.
		mat_idx := -1
		tex_idx := -1
		if p.image_name != "" {
			tex_idx = len(tex_s)
			append(&tex_s, fmt.aprintf("{{\"source\":%d}}", len(img_s), allocator = context.temp_allocator))
			append(&img_s, fmt.aprintf("{{\"uri\":\"%s\"}}", gltf_json_string(p.image_name), allocator = context.temp_allocator))
		} else if p.has_image {
			gltf_pad4(&bin)
			img_off := len(bin)
			append(&bin, ..p.image_bytes)
			append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", img_off, len(p.image_bytes), allocator = context.temp_allocator))
			img_bv := view_count
			view_count += 1
			img_idx := len(img_s)
			append(&img_s, fmt.aprintf("{{\"bufferView\":%d,\"mimeType\":\"%s\"}}", img_bv, gltf_json_string(p.image_mime), allocator = context.temp_allocator))
			tex_idx = len(tex_s)
			append(&tex_s, fmt.aprintf("{{\"source\":%d}}", img_idx, allocator = context.temp_allocator))
		}
		// Quake's fullbright texels, kept as the emissive picture
		fb_idx := -1
		if p.group >= 0 && p.group < len(m.group_fullbright) && m.group_fullbright[p.group] != "" && node_tex[.Glow] < 0 {
			if fb, fok, _ := texture.texture_load(m.group_fullbright[p.group]); fok {
				if png_data, pok := texture.texture_png(fb); pok {
					gltf_pad4(&bin)
					fb_off := len(bin)
					append(&bin, ..png_data)
					append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", fb_off, len(png_data), allocator = context.temp_allocator))
					append(&img_s, fmt.aprintf("{{\"bufferView\":%d,\"mimeType\":\"image/png\"}}", view_count, allocator = context.temp_allocator))
					view_count += 1
					fb_idx = len(tex_s)
					append(&tex_s, fmt.aprintf("{{\"source\":%d}}", len(img_s) - 1, allocator = context.temp_allocator))
				}
			}
		}
		// a see-through group (an imported level's glass): blended at its opacity
		opacity := m.group_opacity[p.group] if p.group >= 0 && p.group < len(m.group_opacity) else 0
		// Every part has a material, and says how metal it is: a reader takes what isn't said as all metal.
		{
			mb := strings.builder_make(context.temp_allocator)
			nodes, node_tex, has_factor, factor := nodes, node_tex, has_factor, factor
			own: Nodes_Bake
			if p.group < len(looks) && scene.group_look(m, p.group) != 0 {   // a look of its own, not the thing's
				l := looks[p.group]
				own = {glow = l.emission, metal = l.metal, roughness = l.roughness}
				nodes, has_factor, factor = &own, true, l.color
				for &tex in node_tex do tex = -1
			}
			metal, roughness: f32 = 0, 1
			if nodes != nil do metal, roughness = nodes.metal, nodes.roughness
			fmt.sbprintf(&mb, "{{\"pbrMetallicRoughness\":{{\"metallicFactor\":%v,\"roughnessFactor\":%v", metal, roughness)
			if has_factor || opacity > 0 {
				f := factor if has_factor else {1, 1, 1}
				fmt.sbprintf(&mb, ",\"baseColorFactor\":[%v,%v,%v,%v]", clamp(f.x, 0, 1), clamp(f.y, 0, 1), clamp(f.z, 0, 1), opacity if opacity > 0 else 1)
			}
			if p.has_image do fmt.sbprintf(&mb, ",\"baseColorTexture\":{{\"index\":%d}}", tex_idx)
			if node_tex[.Colour] >= 0 do fmt.sbprintf(&mb, ",\"baseColorTexture\":{{\"index\":%d}}", node_tex[.Colour])
			if node_tex[.Metal_Rough] >= 0 do fmt.sbprintf(&mb, ",\"metallicRoughnessTexture\":{{\"index\":%d}}", node_tex[.Metal_Rough])
			strings.write_byte(&mb, '}')
			if p.alpha_cutoff > 0 do fmt.sbprintf(&mb, ",\"alphaMode\":\"MASK\",\"alphaCutoff\":%v", clamp(p.alpha_cutoff, 0, 1))
			else if opacity > 0 do strings.write_string(&mb, ",\"alphaMode\":\"BLEND\"")
			if fb_idx >= 0 do fmt.sbprintf(&mb, ",\"emissiveTexture\":{{\"index\":%d}},\"emissiveFactor\":[1,1,1]", fb_idx)
			else if nodes != nil && nodes.glow != {} {
				strength := max(1, nodes.glow.x, nodes.glow.y, nodes.glow.z)
				g := nodes.glow / strength
				fmt.sbprintf(&mb, ",\"emissiveFactor\":[%v,%v,%v]", max(g.x, 0), max(g.y, 0), max(g.z, 0))
				if node_tex[.Glow] >= 0 do fmt.sbprintf(&mb, ",\"emissiveTexture\":{{\"index\":%d}}", node_tex[.Glow])
				if strong_glow do fmt.sbprintf(&mb, ",\"extensions\":{{\"KHR_materials_emissive_strength\":{{\"emissiveStrength\":%v}}}}", strength)
			}
			if node_tex[.Bumps] >= 0 do fmt.sbprintf(&mb, ",\"normalTexture\":{{\"index\":%d}}", node_tex[.Bumps])
			strings.write_byte(&mb, '}')
			mat_idx = len(mat_s)
			append(&mat_s, strings.to_string(mb))
		}
		// Mesh JSON.
		mj := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&mj, "{{\"name\":\"%s\",\"primitives\":[{{\"attributes\":{{\"POSITION\":%d,\"TEXCOORD_0\":%d,\"NORMAL\":%d", gltf_json_string(p.name), apos, auv, anorm)
		if len(m.bones) > 0 do fmt.sbprintf(&mj, ",\"JOINTS_0\":%d,\"WEIGHTS_0\":%d", ajoints, aweights)
		if aluv >= 0 do fmt.sbprintf(&mj, ",\"TEXCOORD_1\":%d", aluv)
		if acol >= 0 do fmt.sbprintf(&mj, ",\"COLOR_0\":%d", acol)
		if akept >= 0 do fmt.sbprintf(&mj, ",\"_KEPT\":%d", akept)
		if apoint >= 0 do fmt.sbprintf(&mj, ",\"_POINT\":%d", apoint)
		fmt.sbprintf(&mj, "}},\"indices\":%d", aidx)
		if mat_idx >= 0 do fmt.sbprintf(&mj, ",\"material\":%d", mat_idx)
		names_json := ""
		if len(target_json) > 0 {
			strings.write_string(&mj, ",\"targets\":[")
			for idx, ti in target_json {
				if ti > 0 do strings.write_string(&mj, ",")
				strings.write_string(&mj, idx)
			}
			strings.write_string(&mj, "]")
			// targetNames from frame_names[1..] when present.
			names_b := strings.builder_make(context.temp_allocator)
			any_name := false
			for k in 0 ..< len(m.frames) {
				name := ""
				if k + 1 < len(m.frame_names) do name = m.frame_names[k + 1]
				else if k < len(m.frame_names) do name = m.frame_names[k]
				if name != "" do any_name = true
				if k > 0 do strings.write_string(&names_b, ",")
				fmt.sbprintf(&names_b, "\"%s\"", gltf_json_string(name))
			}
			if any_name {
				names_json = fmt.aprintf(",\"extras\":{{\"targetNames\":[%s]}}", strings.to_string(names_b), allocator = context.temp_allocator)
			}
		}
		strings.write_string(&mj, "}]")
		if names_json != "" do strings.write_string(&mj, names_json)
		strings.write_string(&mj, "}")
		append(&mesh_s, strings.to_string(mj))
		if len(m.bones) > 0 {
			append(&node_s, fmt.aprintf("{{\"mesh\":%d,\"name\":\"%s\",\"skin\":0}}", pi, gltf_json_string(p.name), allocator = context.temp_allocator))
		} else {
			append(&node_s, fmt.aprintf("{{\"mesh\":%d,\"name\":\"%s\"}}", pi, gltf_json_string(p.name), allocator = context.temp_allocator))
		}
	}
	// Skin: inverse bind matrices and joint nodes with local TRS from rest.
	joint_s: [dynamic]string
	joint_s.allocator = context.temp_allocator
	skin_ibm_acc := -1
	if len(m.bones) > 0 {
		part_count := len(parts)
		children: [dynamic][dynamic]int
		children.allocator = context.temp_allocator
		for _ in 0 ..< len(m.bones) {
			c: [dynamic]int
			c.allocator = context.temp_allocator
			append(&children, c)
		}
		for b, bi in m.bones do if b.parent >= 0 do append(&children[b.parent], part_count + bi)
		for b, bi in m.bones {
			local := b.rest
			if b.parent >= 0 do local = linalg_mat_mul(linalg.inverse(m.bones[b.parent].rest), b.rest)
			t, r, sc, dok := gltf_decompose_trs(local)
			if !dok do return nil, false, "a bone rest matrix could not be decomposed"
			jb := strings.builder_make(context.temp_allocator)
			fmt.sbprintf(&jb, "{{\"name\":\"%s\",\"translation\":[%v,%v,%v],\"rotation\":[%v,%v,%v,%v],\"scale\":[%v,%v,%v]",
				gltf_json_string(b.name), t.x, t.y, t.z, r.x, r.y, r.z, r.w, sc.x, sc.y, sc.z)
			if len(children[bi]) > 0 {
				strings.write_string(&jb, ",\"children\":[")
				for ch, ci in children[bi] {
					if ci > 0 do strings.write_byte(&jb, ',')
					fmt.sbprintf(&jb, "%d", ch)
				}
				strings.write_byte(&jb, ']')
			}
			strings.write_byte(&jb, '}')
			append(&joint_s, strings.to_string(jb))
		}
		gltf_pad4(&bin)
		ibm_off := len(bin)
		for b in m.bones {
			if !gltf_mat4_finite(b.rest) || abs(gltf_det4(b.rest)) < 1e-12 do return nil, false, "a bone rest matrix is singular"
			inv := linalg.inverse(b.rest)
			if !gltf_mat4_finite(inv) do return nil, false, "a bone rest matrix is singular"
			for col in 0 ..< 4 {
				for row in 0 ..< 4 do gltf_put_f32_le(&bin, inv[col][row])
			}
		}
		append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", ibm_off, len(bin) - ibm_off, allocator = context.temp_allocator))
		ibm_bv := view_count
		view_count += 1
		skin_ibm_acc = add_acc(&acc_s, &acc_count, ibm_bv, len(m.bones), "MAT4", 5126, "")
	}
	// Keys: an animation on the joint nodes, sampled once a frame (10 a second, LINEAR), so every
	// tool plays it as odinray does whatever the keys' kinds and Loop. The keys themselves ride in
	// its extras, so odinray reading the file back gets them exactly (gltf_skin.odin).
	anim_json := ""
	if count := scene.mesh_anim_frames(m); len(m.bones) > 0 && count > 0 {
		work := scene.mesh_clone(m)
		defer scene.mesh_destroy(&work)
		trans := make([][dynamic]scene.Vec3, len(m.bones), context.temp_allocator)
		turns := make([][dynamic]quaternion128, len(m.bones), context.temp_allocator)
		for bi in 0 ..< len(m.bones) {
			trans[bi].allocator = context.temp_allocator
			turns[bi].allocator = context.temp_allocator
		}
		for f in 0 ..< count {
			scene.mesh_pose_at(&work, f32(f))
			for b, bi in work.bones {
				local := linalg_mat_mul(b.rest, linalg_mat_mul(linalg.matrix4_translate(b.move), linalg.matrix4_from_quaternion(b.turn)))
				if b.parent >= 0 do local = linalg_mat_mul(linalg.inverse(work.bones[b.parent].rest), local)
				t, rq, _, dok := gltf_decompose_trs(local)
				if !dok do return nil, false, "a posed bone could not be decomposed"
				if f > 0 {   // the short way round from the frame before, as LINEAR rotations go
					prev := turns[bi][f - 1]
					if prev.x * rq.x + prev.y * rq.y + prev.z * rq.z + prev.w * rq.w < 0 do rq = -rq
				}
				append(&trans[bi], t)
				append(&turns[bi], rq)
			}
		}
		gltf_pad4(&bin)
		time_off := len(bin)
		for f in 0 ..< count do gltf_put_f32_le(&bin, f32(f) / 10)
		append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", time_off, len(bin) - time_off, allocator = context.temp_allocator))
		time_acc := add_acc(&acc_s, &acc_count, view_count, count, "SCALAR", 5126,
			fmt.tprintf(",\"min\":[0],\"max\":[%v]", f32(count - 1) / 10))
		view_count += 1
		ab := strings.builder_make(context.temp_allocator)
		strings.write_string(&ab, ",\"animations\":[{\"name\":\"keys\",\"samplers\":[")
		for bi in 0 ..< len(m.bones) {
			off := len(bin)
			for t in trans[bi] do for x in t do gltf_put_f32_le(&bin, x)
			append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", off, len(bin) - off, allocator = context.temp_allocator))
			t_acc := add_acc(&acc_s, &acc_count, view_count, count, "VEC3", 5126, "")
			view_count += 1
			off = len(bin)
			for q in turns[bi] do for x in ([4]f32{q.x, q.y, q.z, q.w}) do gltf_put_f32_le(&bin, x)
			append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", off, len(bin) - off, allocator = context.temp_allocator))
			r_acc := add_acc(&acc_s, &acc_count, view_count, count, "VEC4", 5126, "")
			view_count += 1
			if bi > 0 do strings.write_byte(&ab, ',')
			fmt.sbprintf(&ab, "{{\"input\":%d,\"output\":%d,\"interpolation\":\"LINEAR\"}},{{\"input\":%d,\"output\":%d,\"interpolation\":\"LINEAR\"}}", time_acc, t_acc, time_acc, r_acc)
		}
		strings.write_string(&ab, "],\"channels\":[")
		for bi in 0 ..< len(m.bones) {
			if bi > 0 do strings.write_byte(&ab, ',')
			node := len(parts) + bi
			fmt.sbprintf(&ab, "{{\"sampler\":%d,\"target\":{{\"node\":%d,\"path\":\"translation\"}}}},{{\"sampler\":%d,\"target\":{{\"node\":%d,\"path\":\"rotation\"}}}}", 2 * bi, node, 2 * bi + 1, node)
		}
		strings.write_string(&ab, "],\"extras\":{\"odinray_loop\":")
		strings.write_string(&ab, "true" if m.loop else "false")
		strings.write_string(&ab, ",\"odinray_keys\":[")
		for k, ki in m.keys {
			if ki > 0 do strings.write_byte(&ab, ',')
			fmt.sbprintf(&ab, "[%d,%d,%d,%v,%v,%v,%v,%v,%v,%v]", k.bone, k.frame, int(k.kind), k.turn.x, k.turn.y, k.turn.z, k.turn.w, k.move.x, k.move.y, k.move.z)
		}
		strings.write_string(&ab, "]}}]")
		anim_json = strings.to_string(ab)
	}
	// Final JSON.
	j := strings.builder_make(context.temp_allocator)
	strings.write_string(&j, "{\"asset\":{\"version\":\"2.0\",\"generator\":\"odinray\"},\"scene\":0,\"scenes\":[{\"nodes\":[")
	for i in 0 ..< len(parts) {
		if i > 0 do strings.write_string(&j, ",")
		fmt.sbprintf(&j, "%d", i)
	}
	if len(m.bones) > 0 {
		for b, bi in m.bones {
			if b.parent >= 0 do continue
			strings.write_byte(&j, ',')
			fmt.sbprintf(&j, "%d", len(parts) + bi)
		}
	}
	strings.write_string(&j, "]}],\"nodes\":[")
	first_node := true
	for s2 in node_s {
		if !first_node do strings.write_byte(&j, ',')
		first_node = false
		strings.write_string(&j, s2)
	}
	for s2 in joint_s {
		if !first_node do strings.write_byte(&j, ',')
		first_node = false
		strings.write_string(&j, s2)
	}
	// The lightmap: one more image, named in the file's extras (glTF has no place of its own for it).
	lightmap_img := -1
	if m.lightmap != "" {
		if tex, tok, _ := texture.texture_load(m.lightmap); tok {
			if png_data, pok := texture.texture_png(tex); pok {
				gltf_pad4(&bin)
				img_off := len(bin)
				append(&bin, ..png_data)
				append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", img_off, len(png_data), allocator = context.temp_allocator))
				lightmap_img = len(img_s)
				append(&img_s, fmt.aprintf("{{\"bufferView\":%d,\"mimeType\":\"image/png\"}}", view_count, allocator = context.temp_allocator))
				view_count += 1
			}
		}
	}
	strings.write_string(&j, "],\"meshes\":[")
	for s, i in mesh_s {
		if i > 0 do strings.write_string(&j, ",")
		strings.write_string(&j, s)
	}
	strings.write_string(&j, "]")
	part_groups := make([]int, len(parts), context.temp_allocator)
	for p, i in parts do part_groups[i] = p.group
	if strong_glow do strings.write_string(&j, ",\"extensionsUsed\":[\"KHR_materials_emissive_strength\"]")
	strings.write_string(&j, ",\"extras\":{")
	if lightmap_img >= 0 do fmt.sbprintf(&j, "\"odinray_lightmap\":%d,", lightmap_img)
	gltf_write_odinray_model(&j, m, part_groups)
	strings.write_byte(&j, '}')
	if len(mat_s) > 0 || len(img_s) > 0 {
		strings.write_string(&j, ",\"materials\":[")
		for s2, i in mat_s {
			if i > 0 do strings.write_string(&j, ",")
			strings.write_string(&j, s2)
		}
		strings.write_string(&j, "],\"textures\":[")
		for s2, i in tex_s {
			if i > 0 do strings.write_string(&j, ",")
			strings.write_string(&j, s2)
		}
		strings.write_string(&j, "],\"images\":[")
		for s2, i in img_s {
			if i > 0 do strings.write_string(&j, ",")
			strings.write_string(&j, s2)
		}
		strings.write_string(&j, "]")
	}
	if len(m.bones) > 0 {
		strings.write_string(&j, ",\"skins\":[{\"name\":\"skin\",\"joints\":[")
		for b, bi in m.bones {
			if bi > 0 do strings.write_byte(&j, ',')
			fmt.sbprintf(&j, "%d", len(parts) + bi)
		}
		strings.write_string(&j, "],\"inverseBindMatrices\":")
		fmt.sbprintf(&j, "%d}]", skin_ibm_acc)
	}
	strings.write_string(&j, anim_json)
	strings.write_string(&j, ",\"accessors\":[")
	for s, i in acc_s {
		if i > 0 do strings.write_string(&j, ",")
		strings.write_string(&j, s)
	}
	strings.write_string(&j, "],\"bufferViews\":[")
	for s, i in view_s {
		if i > 0 do strings.write_string(&j, ",")
		strings.write_string(&j, s)
	}
	gltf_pad4(&bin)
	fmt.sbprintf(&j, "],\"buffers\":[{{\"byteLength\":%d}}]}}", len(bin))
	json_str := strings.to_string(j)
	// GLB container: 12-byte header, padded JSON chunk, padded BIN chunk.
	json_padded := len(json_str)
	for json_padded % 4 != 0 do json_padded += 1
	out: [dynamic]u8
	out.allocator = context.temp_allocator
	gltf_put_u32_le(&out, 0x46546C67)
	gltf_put_u32_le(&out, 2)
	gltf_put_u32_le(&out, u32(12 + 8 + json_padded + 8 + len(bin)))
	gltf_put_u32_le(&out, u32(json_padded))
	gltf_put_u32_le(&out, 0x4E4F534A)
	for i in 0 ..< json_padded do append(&out, json_str[i] if i < len(json_str) else u8(' '))
	gltf_put_u32_le(&out, u32(len(bin)))
	gltf_put_u32_le(&out, 0x004E4942)
	append(&out, ..bin[:])
	result := make([]u8, len(out))
	copy(result, out[:])
	return result, true, ""
}

@(private)
write_gltf_json :: proc(m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil) -> (text: string, ok: bool, message: string) {
	// Reuse write_glb by converting the GLB's JSON chunk and binary into an embedded data URI.
	glb, gok, gmsg := write_glb(m, material_color)
	if !gok do return "", false, gmsg
	defer delete(glb)
	if len(glb) < 20 do return "", false, "internal glTF write failed"
	json_len := int(gltf_le_u32(glb, 12))
	json_start := 20
	bin_start := json_start + json_len + 8
	if bin_start > len(glb) do return "", false, "internal glTF write failed"
	bin_len := int(gltf_le_u32(glb, json_start + json_len))
	if bin_start + bin_len > len(glb) do return "", false, "internal glTF write failed"
	json_text := string(glb[json_start:json_start + json_len])
	// Replace the buffers array (last field) with an embedded base64 data URI.
	marker := "],\"buffers\":[{\"byteLength\":"
	at := strings.last_index(json_text, marker)
	if at < 0 do return "", false, "internal glTF write failed"
	b64, _ := base64.encode(glb[bin_start:bin_start + bin_len], base64.ENC_TABLE, context.temp_allocator)
	b := strings.builder_make()
	strings.write_string(&b, json_text[:at + 2])
	fmt.sbprintf(&b, "\"buffers\":[{{\"byteLength\":%d,\"uri\":\"data:application/octet-stream;base64,%s\"}}]}}", bin_len, b64)
	return strings.to_string(b), true, ""
}

save_glb :: proc(path: string, m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil, nodes: ^Nodes_Bake = nil, name_game_files := false, looks: []scene.Material = nil) -> (ok: bool, message: string) {
	bytes, wok, wmsg := write_glb(m, material_color, nodes, name_game_files, looks)
	if !wok do return false, wmsg
	defer delete(bytes)
	native := meshio_native_path(path)
	if savefile.write(native, bytes) != nil do return false, "could not write the file"
	return true, ""
}

save_gltf :: proc(path: string, m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil) -> (ok: bool, message: string) {
	text, wok, wmsg := write_gltf_json(m, material_color)
	if !wok do return false, wmsg
	defer delete(text)
	native := meshio_native_path(path)
	if savefile.write(native, transmute([]u8)text) != nil do return false, "could not write the file"
	return true, ""
}
