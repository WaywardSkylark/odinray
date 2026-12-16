// SPDX-License-Identifier: GPL-2.0-or-later
// Read a Quake III Arena / OpenArena BSP46 level into plain imported-level data: entity models,
// textured triangles from the draw arrays, and player starts. Texture images are looked up by
// shader name in loose files and PK3 archives under the game folder when one is supplied.
package quake3

import "core:encoding/base64"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

@(private)
Q3_IMAGE_EXTS :: [4]string{".tga", ".jpg", ".jpeg", ".png"}

@(private)
Q3_MAX_COORD :: f32(1e9)

@(private)
q3_read_f32 :: proc(b: []u8, at: int) -> f32 {
	return transmute(f32)quake.read_le32(b, at)
}

@(private)
q3_read_i32 :: proc(b: []u8, at: int) -> i32 {
	return transmute(i32)quake.read_le32(b, at)
}

@(private)
q3_has_prefix_fold :: proc(s, prefix: string) -> bool {
	if len(s) < len(prefix) do return false
	return strings.equal_fold(s[:len(prefix)], prefix)
}

@(private)
Q3_Entity :: struct {
	classname:    string,
	targetname:   string,
	model:        string,
	origin:       scene.Vec3,
	have_origin:  bool,
	angle:        f32,
	have_angle:   bool,
	angles_yaw:   f32,
	have_angles:  bool,
}

@(private)
q3_parse_entities :: proc(text: []u8) -> []Q3_Entity {
	entities: [dynamic]Q3_Entity
	entities.allocator = context.temp_allocator
	current: Q3_Entity
	in_entity := false
	skip_ws :: proc(text: []u8, start: int) -> int {
		i := start
		for i < len(text) {
			c := text[i]
			if c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == 0 do i += 1
			else do break
		}
		return i
	}
	read_string :: proc(text: []u8, start: int) -> (s: string, next: int, ok: bool) {
		i := skip_ws(text, start)
		if i >= len(text) || text[i] != '"' do return "", i, false
		i += 1
		begin := i
		for i < len(text) && text[i] != '"' do i += 1
		if i >= len(text) do return "", i, false
		return string(text[begin:i]), i + 1, true
	}
	parse_origin :: proc(s: string) -> (v: scene.Vec3, ok: bool) {
		fields := strings.fields(strings.trim_space(s), context.temp_allocator)
		if len(fields) < 3 do return
		x, xok := strconv.parse_f32(fields[0])
		y, yok := strconv.parse_f32(fields[1])
		z, zok := strconv.parse_f32(fields[2])
		if !xok || !yok || !zok do return
		return scene.Vec3{x, y, z}, true
	}
	parse_first_f32 :: proc(s: string) -> (f: f32, ok: bool) {
		fields := strings.fields(strings.trim_space(s), context.temp_allocator)
		if len(fields) < 1 do return
		return strconv.parse_f32(fields[0])
	}
	i := 0
	for i < len(text) {
		i = skip_ws(text, i)
		if i >= len(text) do break
		c := text[i]
		if c == '{' {
			current = {}
			in_entity = true
			i += 1
			continue
		}
		if c == '}' {
			if in_entity do append(&entities, current)
			in_entity = false
			current = {}
			i += 1
			continue
		}
		if c == '/' && i + 1 < len(text) && text[i + 1] == '/' {
			for i < len(text) && text[i] != '\n' do i += 1
			continue
		}
		key, next1, kok := read_string(text, i)
		if !kok {
			i += 1
			continue
		}
		val, next2, vok := read_string(text, next1)
		i = next2 if vok else next1
		if !vok do continue
		switch {
		case strings.equal_fold(key, "classname"):
			current.classname = val
		case strings.equal_fold(key, "targetname"):
			current.targetname = val
		case strings.equal_fold(key, "model"):
			current.model = val
		case strings.equal_fold(key, "origin"):
			if o, ook := parse_origin(val); ook {
				current.origin = o
				current.have_origin = true
			}
		case strings.equal_fold(key, "angle"):
			if a, aok := strconv.parse_f32(strings.trim_space(val)); aok {
				current.angle = a
				current.have_angle = true
			}
		case strings.equal_fold(key, "angles"):
			if a, aok := parse_first_f32(val); aok {
				current.angles_yaw = a
				current.have_angles = true
			}
		}
	}
	return entities[:]
}

@(private)
q3_parse_model_ref :: proc(s: string) -> (index: int, ok: bool) {
	v := strings.trim_space(s)
	if len(v) < 2 || v[0] != '*' do return 0, false
	index = 0
	for i in 1 ..< len(v) {
		c := v[i]
		if c < '0' || c > '9' do return 0, false
		if index > (max(int) - 9) / 10 do return 0, false
		index = index * 10 + int(c - '0')
	}
	return index, true
}

@(private)
q3_model_owner :: proc(ents: []Q3_Entity, model_index: int) -> int {
	if model_index == 0 {
		for e, i in ents {
			if strings.equal_fold(e.classname, "worldspawn") do return i
		}
		return 0 if len(ents) > 0 else -1
	}
	for e, i in ents {
		if ref, ok := q3_parse_model_ref(e.model); ok && ref == model_index do return i
	}
	return -1
}

@(private)
q3_model_name :: proc(ents: []Q3_Entity, model_index, entity_index: int) -> string {
	if entity_index >= 0 && entity_index < len(ents) {
		e := ents[entity_index]
		if e.targetname != "" do return strings.clone(e.targetname)
		if e.classname != "" do return strings.clone(e.classname)
	}
	return fmt.aprintf("model %d", model_index)
}

@(private)
q3_is_player_start :: proc(classname: string) -> bool {
	return strings.equal_fold(classname, "info_player_deathmatch") || strings.equal_fold(classname, "info_player_start")
}

@(private)
q3_shader_name :: proc(shaders: []u8, index: int) -> string {
	base := index * 72
	if base < 0 || base + 64 > len(shaders) do return ""
	n := 0
	for n < 64 && shaders[base + n] != 0 do n += 1
	return string(shaders[base:base + n])
}

@(private)
q3_drawvert_pos :: proc(drawverts: []u8, index: int) -> scene.Vec3 {
	base := index * 44
	return scene.Vec3{
		q3_read_f32(drawverts, base + 0),
		q3_read_f32(drawverts, base + 4),
		q3_read_f32(drawverts, base + 8),
	}
}

@(private)
q3_drawvert_uv :: proc(drawverts: []u8, index: int) -> [2]f32 {
	base := index * 44
	return [2]f32{q3_read_f32(drawverts, base + 12), 1 - q3_read_f32(drawverts, base + 16)}
}

@(private)
q3_valid_drawvert_pos :: proc(p: scene.Vec3) -> bool {
	for c in ([3]f32{p.x, p.y, p.z}) {
		if math.is_nan(c) || math.is_inf(c, 0) do return false
		if abs(c) > Q3_MAX_COORD do return false
	}
	return true
}

@(private)
q3_add_corner :: proc(model: ^levels.Imported_Model, local_of: []u32, draw_index: int, pos: scene.Vec3, uv: [2]f32) {
	li := local_of[draw_index]
	if li == 0xFFFFFFFF {
		li = u32(len(model.positions))
		local_of[draw_index] = li
		append(&model.positions, pos)
	}
	append(&model.corners, levels.Imported_Corner{vertex = li, uv = uv})
}

@(private)
q3_mime_for_ext :: proc(ext: string) -> string {
	if strings.equal_fold(ext, ".tga") do return "image/tga"
	if strings.equal_fold(ext, ".jpg") || strings.equal_fold(ext, ".jpeg") do return "image/jpeg"
	if strings.equal_fold(ext, ".png") do return "image/png"
	return "application/octet-stream"
}

@(private)
q3_data_uri_from_bytes :: proc(data: []u8, mime: string) -> string {
	if len(data) == 0 do return ""
	b64, berr := base64.encode(data, base64.ENC_TABLE, context.allocator)
	if berr != nil {
		delete(b64)
		return ""
	}
	defer delete(b64)
	return strings.concatenate({"data:", mime, ";base64,", b64})
}

@(private)
q3_add_root :: proc(roots: ^[dynamic]string, root: string) {
	if root == "" do return
	for r in roots {
		if r == root do return
	}
	append(roots, root)
}

// Resolve a shader name to a loose image path or an image data URI from a PK3 entry, or "".
// The returned string is owned by the caller.
@(private)
q3_resolve_shader_image :: proc(game_dir, shader_name: string) -> string {
	shader := strings.trim_space(shader_name)
	if shader == "" do return ""
	shader, _ = strings.replace_all(shader, "\\", "/", context.temp_allocator)
	for strings.has_prefix(shader, "/") do shader = shader[1:]
	if shader == "" do return ""

	variants: [dynamic]string
	variants.allocator = context.temp_allocator
	append(&variants, shader)
	if q3_has_prefix_fold(shader, "textures/") {
		rest := shader[len("textures/"):]
		if rest != "" do append(&variants, rest)
	} else {
		append(&variants, strings.concatenate({"textures/", shader}, context.temp_allocator))
	}

	roots: [dynamic]string
	roots.allocator = context.temp_allocator
	q3_add_root(&roots, game_dir)
	for sub in ([2]string{"baseq3", "baseoa"}) {
		joined, jerr := filepath.join({game_dir, sub}, context.temp_allocator)
		if jerr == .None do q3_add_root(&roots, joined)
	}

	// Loose files first.
	for root in roots {
		if !os.is_dir(root) do continue
		for rel_base in variants {
			for ext in Q3_IMAGE_EXTS {
				rel := strings.concatenate({rel_base, ext}, context.temp_allocator)
				full, jerr := filepath.join({root, rel}, context.temp_allocator)
				if jerr != .None do continue
				if os.exists(full) && !os.is_dir(full) do return strings.clone(full)
			}
		}
	}

	// Then entries inside PK3 archives under the same roots.
	wanted: [dynamic]Zip_Name
	wanted.allocator = context.temp_allocator
	for rel_base in variants {
		for ext in Q3_IMAGE_EXTS {
			append(&wanted, Zip_Name{
				path = strings.concatenate({rel_base, ext}, context.temp_allocator),
				mime = q3_mime_for_ext(ext),
			})
		}
	}
	for root in roots {
		if !os.is_dir(root) do continue
		files, derr := os.read_all_directory_by_path(root, context.temp_allocator)
		if derr != nil do continue
		pk3_paths: [dynamic]string
		pk3_paths.allocator = context.temp_allocator
		for fi in files {
			if fi.type == .Directory do continue
			if !strings.has_suffix(strings.to_lower(fi.name, context.temp_allocator), ".pk3") do continue
			full, jerr := filepath.join({root, fi.name}, context.temp_allocator)
			if jerr == .None do append(&pk3_paths, full)
		}
		slice.sort(pk3_paths[:])
		for pk3 in pk3_paths {
			mime, data, found := find_zip_entry(pk3, wanted[:])
			if !found do continue
			uri := q3_data_uri_from_bytes(data, mime)
			delete(data)
			if uri != "" do return uri
		}
	}
	return ""
}

// Read a Quake III BSP46 file into game-agnostic imported-level data. When game_dir is set,
// shader textures are looked up as loose files and PK3 entries there; otherwise textures keep
// their deterministic flat fallback colours. On failure message is owned by the caller.
read_bsp_level :: proc(data: []u8, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	version, lumps, header_ok := read_bsp_header(data)
	if !header_ok || version != BSP_VERSION {
		return out, false, fmt.aprintf("not a Quake III BSP (IBSP version 46)")
	}
	for l, li in lumps {
		if l.offset < 0 || l.length < 0 || l.offset > len(data) || l.length > len(data) - l.offset {
			return out, false, fmt.aprintf("Quake III BSP lump %d is outside the file", li)
		}
	}

	ent_data := data[lumps[0].offset:lumps[0].offset + lumps[0].length]
	shader_data := data[lumps[1].offset:lumps[1].offset + lumps[1].length]
	model_data := data[lumps[7].offset:lumps[7].offset + lumps[7].length]
	drawvert_data := data[lumps[10].offset:lumps[10].offset + lumps[10].length]
	drawindex_data := data[lumps[11].offset:lumps[11].offset + lumps[11].length]
	surface_data := data[lumps[13].offset:lumps[13].offset + lumps[13].length]

	shader_count := len(shader_data) / 72
	model_count := len(model_data) / 40
	drawvert_count := len(drawvert_data) / 44
	drawindex_count := len(drawindex_data) / 4
	surface_count := len(surface_data) / 104

	ents := q3_parse_entities(ent_data)

	for e in ents {
		if !q3_is_player_start(e.classname) do continue
		origin := e.origin if e.have_origin else scene.Vec3{}
		yaw := f32(0)
		if e.have_angle do yaw = e.angle
		else if e.have_angles do yaw = e.angles_yaw
		if math.is_nan(yaw) || math.is_inf(yaw, 0) do yaw = 0
		a := math.to_radians_f32(yaw)
		append(&out.spawns, levels.Imported_Spawn{
			position = quake.from_quake(origin),
			forward = {math.cos(a), 0, -math.sin(a)},
		})
	}

	local_of := make([]u32, drawvert_count, context.temp_allocator)
	for mi in 0 ..< model_count {
		owner := q3_model_owner(ents, mi)
		if mi > 0 && owner < 0 do continue
		base := mi * 40
		first_surface := int(q3_read_i32(model_data, base + 24))
		num_surfaces := int(q3_read_i32(model_data, base + 28))
		model := levels.Imported_Model{
			name = q3_model_name(ents, mi, owner),
			model_index = mi,
			entity_index = owner,
		}
		for &v in local_of do v = 0xFFFFFFFF
		if first_surface >= 0 && first_surface < surface_count && num_surfaces > 0 {
			if num_surfaces > surface_count - first_surface do num_surfaces = surface_count - first_surface
			for si in first_surface ..< first_surface + num_surfaces {
				sbase := si * 104
				shader_num := int(q3_read_i32(surface_data, sbase + 0))
				surface_type := int(q3_read_i32(surface_data, sbase + 8))
				first_vert := int(q3_read_i32(surface_data, sbase + 12))
				num_verts := int(q3_read_i32(surface_data, sbase + 16))
				first_index := int(q3_read_i32(surface_data, sbase + 20))
				num_indexes := int(q3_read_i32(surface_data, sbase + 24))
				if surface_type < 1 || surface_type > 3 do continue // skip billboards/flares and unknown
				if shader_num < 0 || shader_num >= shader_count do continue
				if first_vert < 0 || num_verts < 0 || first_vert > drawvert_count || num_verts > drawvert_count - first_vert do continue
				if first_index < 0 || num_indexes < 3 || first_index > drawindex_count do continue
				available := min(num_indexes, drawindex_count - first_index)
				if available < 3 do continue
				shader_name := q3_shader_name(shader_data, shader_num)
				if shader_name == "" do shader_name = "noshader"
				tex_idx := -1
				for k := 0; k + 2 < available; k += 3 {
					i0 := int(q3_read_i32(drawindex_data, (first_index + k + 0) * 4))
					i1 := int(q3_read_i32(drawindex_data, (first_index + k + 1) * 4))
					i2 := int(q3_read_i32(drawindex_data, (first_index + k + 2) * 4))
					if i0 < 0 || i1 < 0 || i2 < 0 do continue
					if i0 >= num_verts || i1 >= num_verts || i2 >= num_verts do continue
					vi0 := first_vert + i0
					vi1 := first_vert + i1
					vi2 := first_vert + i2
					if vi0 < 0 || vi1 < 0 || vi2 < 0 do continue
					if vi0 >= drawvert_count || vi1 >= drawvert_count || vi2 >= drawvert_count do continue
					if vi0 == vi1 || vi1 == vi2 || vi0 == vi2 do continue
					q0 := q3_drawvert_pos(drawvert_data, vi0)
					q1 := q3_drawvert_pos(drawvert_data, vi1)
					q2 := q3_drawvert_pos(drawvert_data, vi2)
					if !q3_valid_drawvert_pos(q0) || !q3_valid_drawvert_pos(q1) || !q3_valid_drawvert_pos(q2) do continue
					p0 := quake.from_quake(q0)
					p1 := quake.from_quake(q1)
					p2 := quake.from_quake(q2)
					e1 := p1 - p0
					e2 := p2 - p0
					cr := scene.Vec3{
						e1.y * e2.z - e1.z * e2.y,
						e1.z * e2.x - e1.x * e2.z,
						e1.x * e2.y - e1.y * e2.x,
					}
					if cr.x * cr.x + cr.y * cr.y + cr.z * cr.z <= 1e-20 do continue
					if tex_idx < 0 do tex_idx = levels.imported_add_texture(&out, shader_name)
					uv0 := q3_drawvert_uv(drawvert_data, vi0)
					uv1 := q3_drawvert_uv(drawvert_data, vi1)
					uv2 := q3_drawvert_uv(drawvert_data, vi2)
					first_corner := len(model.corners)
					// Drawindex winding is clockwise from the front; emit 0,2,1 for CCW.
					q3_add_corner(&model, local_of, vi0, p0, uv0)
					q3_add_corner(&model, local_of, vi2, p2, uv2)
					q3_add_corner(&model, local_of, vi1, p1, uv1)
					append(&model.faces, levels.Imported_Face{
						first = u32(first_corner),
						count = 3,
						texture = tex_idx,
					})
				}
			}
		}
		append(&out.models, model)
	}

	if strings.trim_space(game_dir) != "" {
		for &tex in out.textures {
			resolved := q3_resolve_shader_image(game_dir, tex.name)
			if resolved != "" {
				delete(tex.image_path)
				tex.image_path = resolved
			}
		}
	}
	return out, true, ""
}

// Read a BSP46 file and return its imported-level data. On failure message is owned by caller.
load_bsp_level :: proc(path: string, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return out, false, fmt.aprintf("could not read %s", path)
	defer delete(data)
	return read_bsp_level(data, game_dir)
}
