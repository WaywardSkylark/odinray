// SPDX-License-Identifier: GPL-2.0-or-later
// Read a Quake BSP29 level into plain imported-level data: entity models, textured faces and
// player starts. Texture pixels embedded in the BSP are decoded with the game folder's palette.
package quake

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
bsp_read_u16 :: proc(b: []u8, at: int) -> u16 {
	return u16(b[at]) | u16(b[at + 1]) << 8
}

@(private)
bsp_read_i16 :: proc(b: []u8, at: int) -> i16 {
	return i16(bsp_read_u16(b, at))
}

@(private)
bsp_read_f32 :: proc(b: []u8, at: int) -> f32 {
	return transmute(f32)read_le32(b, at)
}

@(private)
BSP_Entity :: struct {
	classname:  string,
	targetname: string,
	model:      string,
	origin:     scene.Vec3,
	have_origin: bool,
	angle:      f32,
}

@(private)
bsp_parse_entities :: proc(text: []u8) -> []BSP_Entity {
	entities: [dynamic]BSP_Entity
	entities.allocator = context.temp_allocator
	current: BSP_Entity
	in_entity := false
	i := 0
	skip_ws :: proc(text: []u8, start: int) -> int {
		i := start
		for i < len(text) {
			c := text[i]
			if c == ' ' || c == '\t' || c == '\r' || c == '\n' do i += 1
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
		s = string(text[begin:i])
		return s, i + 1, true
	}
	parse_origin :: proc(s: string) -> (v: scene.Vec3, ok: bool) {
		fields := strings.fields(s, context.temp_allocator)
		if len(fields) < 3 do return
		x, xok := strconv.parse_f32(fields[0])
		y, yok := strconv.parse_f32(fields[1])
		z, zok := strconv.parse_f32(fields[2])
		if !xok || !yok || !zok do return
		return scene.Vec3{x, y, z}, true
	}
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
			if o, ok := parse_origin(val); ok {
				current.origin = o
				current.have_origin = true
			}
		case strings.equal_fold(key, "angle"):
			if a, aok := strconv.parse_f32(val); aok do current.angle = a
		}
	}
	return entities[:]
}

@(private)
bsp_model_owner :: proc(ents: []BSP_Entity, model_index: int) -> int {
	if model_index == 0 {
		for e, i in ents {
			if strings.equal_fold(e.classname, "worldspawn") do return i
		}
		return 0 if len(ents) > 0 else -1
	}
	want := fmt.tprintf("*%d", model_index)
	for e, i in ents {
		if strings.equal_fold(e.model, want) do return i
	}
	return -1
}

@(private)
bsp_entity_name :: proc(e: BSP_Entity, model_index: int) -> string {
	if e.targetname != "" do return strings.clone(e.targetname)
	if e.classname != "" do return strings.clone(e.classname)
	return fmt.aprintf("model %d", model_index)
}

@(private)
Miptex_Info :: struct {
	name:   string,
	width:  int,
	height: int,
	pixels: []u8,
}

@(private)
bsp_read_miptex :: proc(tex_lump: []u8, index: int) -> (m: Miptex_Info, ok: bool) {
	if len(tex_lump) < 4 do return
	count := int(read_le32(tex_lump, 0))
	if count <= 0 || index < 0 || index >= count do return
	if 4 + index * 4 + 4 > len(tex_lump) do return
	offset := int(i32(read_le32(tex_lump, 4 + index * 4)))
	if offset < 0 || offset + 40 > len(tex_lump) do return
	base := offset
	n := 0
	for n < 16 && tex_lump[base + n] != 0 do n += 1
	name := string(tex_lump[base : base + n])
	w := int(read_le32(tex_lump, base + 16))
	h := int(read_le32(tex_lump, base + 20))
	if name == "" || w <= 0 || h <= 0 || w > 4096 || h > 4096 do return
	pix_off := int(read_le32(tex_lump, base + 24))
	if pix_off < 40 || pix_off > len(tex_lump) - base do return
	if w * h > len(tex_lump) - base - pix_off do return
	m = Miptex_Info{name = name, width = w, height = h, pixels = tex_lump[base + pix_off : base + pix_off + w * h]}
	return m, true
}

@(private)
bsp_decode_texture :: proc(m: Miptex_Info, pal: Palette) -> (uri: string) {
	if len(m.pixels) < m.width * m.height do return ""
	rgba := make([]u8, m.width * m.height * 4, context.temp_allocator)
	for i in 0 ..< m.width * m.height {
		p := pal[m.pixels[i]]
		rgba[i * 4 + 0] = p[0]
		rgba[i * 4 + 1] = p[1]
		rgba[i * 4 + 2] = p[2]
		rgba[i * 4 + 3] = 255
	}
	return levels.rgba_to_data_uri(m.width, m.height, rgba)
}

// Read a BSP29 file into game-agnostic imported-level data. When game_dir is set, embedded
// texture images are decoded with its palette; otherwise textures keep their fallback colours.
// On failure message is a plain error owned by the caller.
read_bsp_level :: proc(data: []u8, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	version, lumps, hok := read_bsp_header(data)
	if !hok || version != BSP_VERSION do return out, false, fmt.aprintf("not a Quake BSP (BSP version 29)")
	lump_ok := proc(data: []u8, l: BSP_Lump) -> bool {
		return l.offset >= 0 && l.length >= 0 && l.offset <= len(data) - l.length
	}
	for l in lumps do if !lump_ok(data, l) do return out, false, fmt.aprintf("Quake BSP lump is outside the file")
	ent_data := data[lumps[0].offset : lumps[0].offset + lumps[0].length]
	ents := bsp_parse_entities(ent_data)

	// Spawns first, so an export with no models still reports its player starts.
	for e in ents {
		if !(strings.equal_fold(e.classname, "info_player_start") || strings.equal_fold(e.classname, "info_player_deathmatch") || strings.equal_fold(e.classname, "info_player_coop")) do continue
		a := math.to_radians_f32(e.angle)
		origin := e.origin if e.have_origin else scene.Vec3{}
		append(&out.spawns, levels.Imported_Spawn{
			position = from_quake(origin),
			forward = {math.cos(a), 0, -math.sin(a)},
		})
	}

	vertexes := data[lumps[3].offset : lumps[3].offset + lumps[3].length]
	edges := data[lumps[12].offset : lumps[12].offset + lumps[12].length]
	surfedges := data[lumps[13].offset : lumps[13].offset + lumps[13].length]
	faces := data[lumps[7].offset : lumps[7].offset + lumps[7].length]
	texinfos := data[lumps[6].offset : lumps[6].offset + lumps[6].length]
	models := data[lumps[14].offset : lumps[14].offset + lumps[14].length]
	textures := data[lumps[2].offset : lumps[2].offset + lumps[2].length]
	model_count := len(models) / 64
	face_count := len(faces) / 20
	texinfo_count := len(texinfos) / 40
	vertex_count := len(vertexes) / 12
	edge_count := len(edges) / 4

	pal := palette_for_dir(game_dir)
	have_palette := game_dir != "" && strings.trim_space(game_dir) != ""
	miptex_cache := make(map[int]Miptex_Info, context.temp_allocator)
	resolved := make(map[int]bool, context.temp_allocator)
	tex_widths := make([dynamic]int, context.temp_allocator)
	tex_heights := make([dynamic]int, context.temp_allocator)
	defer delete(miptex_cache)
	defer delete(resolved)

	for mi in 0 ..< model_count {
		owner := bsp_model_owner(ents, mi)
		if mi > 0 && owner < 0 do continue
		first_face := int(read_le32(models, mi * 64 + 56))
		num_faces := int(read_le32(models, mi * 64 + 60))
		if first_face < 0 || num_faces < 0 || first_face > face_count do continue
		num_faces = min(num_faces, face_count - first_face)
		model := levels.Imported_Model{
			model_index = mi,
			entity_index = owner,
		}
		if owner >= 0 {
			model.name = bsp_entity_name(ents[owner], mi)
		} else {
			model.name = strings.clone("worldspawn")
		}
		local_of := make([]u32, vertex_count, context.temp_allocator)
		for &v in local_of do v = u32(0xFFFFFFFF)
		for fi in first_face ..< first_face + num_faces {
			base := fi * 20
			first_edge := int(read_le32(faces, base + 4))
			num_edge := int(bsp_read_i16(faces, base + 8))
			ti := int(bsp_read_i16(faces, base + 10))
			if num_edge < 3 || ti < 0 || ti >= texinfo_count || first_edge < 0 || first_edge > len(surfedges) / 4 do continue
			if first_edge + num_edge > len(surfedges) / 4 do continue
			miptex_idx := int(read_le32(texinfos, ti * 40 + 32))
			mt, mtok := miptex_cache[miptex_idx]
			if !mtok && miptex_idx >= 0 {
				if m, mok := bsp_read_miptex(textures, miptex_idx); mok {
					mt = m
					miptex_cache[miptex_idx] = m
				}
			}
			tex_name := mt.name if mt.name != "" else fmt.tprintf("miptex%d", miptex_idx)
			tex_idx := levels.imported_add_texture(&out, tex_name)
			for len(tex_widths) < len(out.textures) {
				append(&tex_widths, 64)
				append(&tex_heights, 64)
			}
			if mt.width > 0 && mt.height > 0 {
				tex_widths[tex_idx] = mt.width
				tex_heights[tex_idx] = mt.height
			}
			if have_palette && !resolved[tex_idx] && mt.width > 0 && mt.height > 0 && len(mt.pixels) > 0 {
				resolved[tex_idx] = true
				if uri := bsp_decode_texture(mt, pal); uri != "" {
					delete(out.textures[tex_idx].image_path)
					out.textures[tex_idx].image_path = uri
				}
			}
			// Collect polygon vertices in Quake coordinates, then reverse to CCW for scene meshes.
			qpos: [dynamic]scene.Vec3
			qpos.allocator = context.temp_allocator
			qidx: [dynamic]int
			qidx.allocator = context.temp_allocator
			ok_face := true
			for k in 0 ..< num_edge {
				se := int(i32(read_le32(surfedges, (first_edge + k) * 4)))
				eidx := se if se >= 0 else -se
				if eidx < 0 || eidx >= edge_count {
					ok_face = false
					break
				}
				vi := int(bsp_read_u16(edges, eidx * 4 + (0 if se >= 0 else 2)))
				if vi < 0 || vi >= vertex_count {
					ok_face = false
					break
				}
				v3 := scene.Vec3{bsp_read_f32(vertexes, vi * 12), bsp_read_f32(vertexes, vi * 12 + 4), bsp_read_f32(vertexes, vi * 12 + 8)}
				if len(qpos) > 0 && qpos[len(qpos) - 1] == v3 do continue
				append(&qpos, v3)
				append(&qidx, vi)
			}
			if !ok_face || len(qpos) < 3 do continue
			if qpos[0] == qpos[len(qpos) - 1] {
				pop(&qpos)
				pop(&qidx)
			}
			if len(qpos) < 3 do continue
			// Compute UVs before reversing winding (same vertex positions, same texcoords).
			uvs := make([][2]f32, len(qpos), context.temp_allocator)
			s0 := bsp_read_f32(texinfos, ti * 40 + 0)
			s1 := bsp_read_f32(texinfos, ti * 40 + 4)
			s2 := bsp_read_f32(texinfos, ti * 40 + 8)
			s3 := bsp_read_f32(texinfos, ti * 40 + 12)
			t0 := bsp_read_f32(texinfos, ti * 40 + 16)
			t1 := bsp_read_f32(texinfos, ti * 40 + 20)
			t2 := bsp_read_f32(texinfos, ti * 40 + 24)
			t3 := bsp_read_f32(texinfos, ti * 40 + 28)
			w := max(tex_widths[tex_idx], 1)
			h := max(tex_heights[tex_idx], 1)
			for p, k in qpos {
				s := p.x * s0 + p.y * s1 + p.z * s2 + s3
				t := p.x * t0 + p.y * t1 + p.z * t2 + t3
				uvs[k] = {s / f32(w), 1 - t / f32(h)}
			}
			// Reverse the clockwise BSP winding into CCW; collect shared model vertices.
			first_corner := len(model.corners)
			good := true
			for k := len(qpos) - 1; k >= 0; k -= 1 {
				vi_global := qidx[k]
				li := local_of[vi_global]
				if li == u32(0xFFFFFFFF) {
					li = u32(len(model.positions))
					local_of[vi_global] = li
					append(&model.positions, from_quake(qpos[k]))
				}
				append(&model.corners, levels.Imported_Corner{vertex = li, uv = uvs[k]})
			}
			if !good {
				resize(&model.corners, first_corner)
				continue
			}
			append(&model.faces, levels.Imported_Face{first = u32(first_corner), count = u32(len(qpos)), texture = tex_idx})
		}
		append(&out.models, model)
	}
	return out, true, ""
}

// Read a BSP29 file and return its imported-level data. On failure message is owned by caller.
load_bsp_level :: proc(path: string, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return out, false, fmt.aprintf("could not read %s", path)
	return read_bsp_level(data, game_dir)
}
