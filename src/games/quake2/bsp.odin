// SPDX-License-Identifier: GPL-2.0-or-later
// Read a Quake II BSP38 level into plain imported-level data: entity models, textured polygon
// faces, WAL texture images and player starts.
package quake2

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
Q2_LUMP_ENTITIES :: 0
@(private)
Q2_LUMP_VERTEXES :: 2
@(private)
Q2_LUMP_TEXINFO :: 5
@(private)
Q2_LUMP_FACES :: 6
@(private)
Q2_LUMP_EDGES :: 11
@(private)
Q2_LUMP_SURFEDGES :: 12
@(private)
Q2_LUMP_MODELS :: 13

@(private)
q2_bsp_read_u16 :: proc(b: []u8, at: int) -> u16 {
	return u16(b[at]) | u16(b[at + 1]) << 8
}

@(private)
q2_bsp_read_i16 :: proc(b: []u8, at: int) -> i16 {
	return i16(q2_bsp_read_u16(b, at))
}

@(private)
q2_bsp_read_i32 :: proc(b: []u8, at: int) -> i32 {
	return i32(quake.read_le32(b, at))
}

@(private)
q2_bsp_read_f32 :: proc(b: []u8, at: int) -> f32 {
	return transmute(f32)quake.read_le32(b, at)
}

@(private)
q2_bsp_skip_ws :: proc(text: []u8, start: int) -> int {
	i := start
	for i < len(text) {
		c := text[i]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
			i += 1
		} else {
			break
		}
	}
	return i
}

@(private)
q2_bsp_read_quoted :: proc(text: []u8, start: int) -> (s: string, next: int, ok: bool) {
	i := q2_bsp_skip_ws(text, start)
	if i >= len(text) || text[i] != '"' do return "", i, false
	i += 1
	begin := i
	has_escape := false
	for i < len(text) {
		c := text[i]
		if c == '\\' && i + 1 < len(text) {
			has_escape = true
			i += 2
			continue
		}
		if c == '"' {
			if !has_escape do return string(text[begin:i]), i + 1, true
			out: [dynamic]u8
			out.allocator = context.temp_allocator
			j := begin
			for j < i {
				if text[j] == '\\' && j + 2 <= i {
					nc := text[j + 1]
					if nc == '"' || nc == '\\' {
						append(&out, nc)
						j += 2
						continue
					}
				}
				append(&out, text[j])
				j += 1
			}
			return string(out[:]), i + 1, true
		}
		i += 1
	}
	return "", i, false
}

@(private)
q2_bsp_parse_entities :: proc(text: []u8) -> [dynamic]map[string]string {
	entities: [dynamic]map[string]string
	entities.allocator = context.temp_allocator
	current: map[string]string
	in_entity := false
	i := 0
	for i < len(text) {
		i = q2_bsp_skip_ws(text, i)
		if i >= len(text) do break
		c := text[i]
		if c == 0 do break
		if c == '/' && i + 1 < len(text) && text[i + 1] == '/' {
			for i < len(text) && text[i] != '\n' && text[i] != 0 do i += 1
			continue
		}
		if c == '/' && i + 1 < len(text) && text[i + 1] == '*' {
			i += 2
			for i + 1 < len(text) && !(text[i] == '*' && text[i + 1] == '/') do i += 1
			if i + 1 < len(text) {
				i += 2
			} else {
				i = len(text)
			}
			continue
		}
		if c == '{' {
			if in_entity && len(current) > 0 do append(&entities, current)
			current = make(map[string]string, context.temp_allocator)
			in_entity = true
			i += 1
			continue
		}
		if c == '}' {
			if in_entity && len(current) > 0 do append(&entities, current)
			in_entity = false
			i += 1
			continue
		}
		key, next1, kok := q2_bsp_read_quoted(text, i)
		if !kok {
			i += 1
			continue
		}
		val, next2, vok := q2_bsp_read_quoted(text, next1)
		if !vok {
			i = next1
			continue
		}
		i = next2
		if !in_entity {
			current = make(map[string]string, context.temp_allocator)
			in_entity = true
		}
		lkey := strings.to_lower(key, context.temp_allocator)
		current[lkey] = val
	}
	if in_entity && len(current) > 0 do append(&entities, current)
	return entities
}

@(private)
q2_bsp_entity_get :: proc(e: map[string]string, key: string) -> string {
	if v, ok := e[key]; ok do return v
	return ""
}

@(private)
q2_bsp_parse_vec3 :: proc(s: string) -> (v: scene.Vec3, ok: bool) {
	fields := strings.fields(s, context.temp_allocator)
	if len(fields) < 3 do return scene.Vec3{}, false
	x, xok := strconv.parse_f32(fields[0])
	y, yok := strconv.parse_f32(fields[1])
	z, zok := strconv.parse_f32(fields[2])
	if !xok || !yok || !zok do return scene.Vec3{}, false
	return scene.Vec3{x, y, z}, true
}

@(private)
Q2_Model_Ref :: struct {
	model_index:  int,
	entity_index: int,
}

@(private)
q2_bsp_entity_model_name :: proc(e: map[string]string, model_index: int) -> string {
	if t := q2_bsp_entity_get(e, "targetname"); t != "" do return strings.clone(t)
	if c := q2_bsp_entity_get(e, "classname"); c != "" do return strings.clone(c)
	return fmt.aprintf("model %d", model_index)
}

@(private)
Q2_Pak :: struct {
	data: []u8,
}

@(private)
Q2_Texture_Finder :: struct {
	dir:         string,
	palette:     quake.Palette,
	paks:        [dynamic]Q2_Pak,
	paks_loaded: bool,
}

@(private)
q2_bsp_finder_destroy :: proc(f: ^Q2_Texture_Finder) {
	for p in f.paks do delete(p.data)
	delete(f.paks)
	f^ = {}
}

@(private)
q2_bsp_finder_load_paks :: proc(f: ^Q2_Texture_Finder) {
	if f.paks_loaded do return
	f.paks_loaded = true
	if f.dir == "" do return
	roots: [dynamic]string
	roots.allocator = context.temp_allocator
	base2, berr := filepath.join({f.dir, "baseq2"}, context.temp_allocator)
	if berr == .None && base2 != "" do append(&roots, base2)
	append(&roots, f.dir)
	seen := make(map[string]bool, context.temp_allocator)
	for root in roots {
		paths: [dynamic]string
		paths.allocator = context.temp_allocator
		entries, derr := os.read_all_directory_by_path(root, context.temp_allocator)
		if derr == nil {
			for entry in entries {
				if entry.type == .Directory do continue
				lower := strings.to_lower(entry.name, context.temp_allocator)
				if strings.has_prefix(lower, "pak") && strings.has_suffix(lower, ".pak") {
					append(&paths, entry.fullpath)
				}
			}
			os.file_info_slice_delete(entries, context.temp_allocator)
			slice.sort(paths[:])
		} else {
			for name in ([2]string{"pak0.pak", "PAK0.PAK"}) {
				joined, jerr := filepath.join({root, name}, context.temp_allocator)
				if jerr == .None && os.exists(joined) && !os.is_dir(joined) do append(&paths, joined)
			}
		}
		for path in paths {
			if _, exists := seen[path]; exists do continue
			seen[path] = true
			if !os.exists(path) || os.is_dir(path) do continue
			data, rerr := os.read_entire_file(path, context.allocator)
			if rerr != nil {
				if data != nil do delete(data)
				continue
			}
			if len(data) < 12 || string(data[:4]) != "PACK" {
				delete(data)
				continue
			}
			append(&f.paks, Q2_Pak{data = data})
		}
	}
}

@(private)
q2_bsp_decode_wal :: proc(data: []u8, pal: quake.Palette) -> (width, height: int, uri: string) {
	if len(data) < Q2_WAL_HEADER_SIZE do return 0, 0, ""
	w0 := int(quake.read_le32(data, 32))
	h0 := int(quake.read_le32(data, 36))
	if w0 <= 0 || h0 <= 0 || w0 > 16384 || h0 > 16384 do return 0, 0, ""
	header, hok := read_wal_header(data)
	if !hok do return 0, 0, ""
	width, height = header.width, header.height
	if width <= 0 || height <= 0 || width > 16384 || height > 16384 do return 0, 0, ""
	if width * height > len(data) do return 0, 0, ""
	mip, mok := read_wal_mip(data, 0)
	if !mok || len(mip) < width * height do return width, height, ""
	rgba := make([]u8, width * height * 4, context.temp_allocator)
	for i in 0 ..< width * height {
		p := pal[mip[i]]
		rgba[i * 4 + 0] = p[0]
		rgba[i * 4 + 1] = p[1]
		rgba[i * 4 + 2] = p[2]
		rgba[i * 4 + 3] = 255
	}
	return width, height, levels.rgba_to_data_uri(width, height, rgba)
}

@(private)
q2_bsp_add_texture_rels :: proc(rels: ^[dynamic]string, raw: string) {
	if raw == "" do return
	stem := raw
	stem_low := strings.to_lower(raw, context.temp_allocator)
	if strings.has_suffix(stem_low, ".wal") {
		cut := len(stem_low) - 4
		stem = stem[:cut]
		stem_low = stem_low[:cut]
	}
	if strings.has_prefix(stem_low, "textures/") {
		cut := len("textures/")
		stem = stem[cut:]
	} else if strings.has_prefix(stem_low, "baseq2/textures/") {
		cut := len("baseq2/textures/")
		stem = stem[cut:]
	}
	if stem == "" do return
	append(rels, strings.concatenate({"textures/", stem, ".wal"}, context.temp_allocator))
	append(rels, strings.concatenate({stem, ".wal"}, context.temp_allocator))
}

@(private)
q2_bsp_find_wal :: proc(f: ^Q2_Texture_Finder, name: string) -> (width, height: int, image_path: string) {
	if f.dir == "" do return 0, 0, ""
	clean := strings.trim_space(name)
	clean, _ = strings.replace_all(clean, "\\", "/", context.temp_allocator)
	for len(clean) > 0 && clean[0] == '/' do clean = clean[1:]
	if clean == "" do return 0, 0, ""
	rels: [dynamic]string
	rels.allocator = context.temp_allocator
	q2_bsp_add_texture_rels(&rels, clean)
	lower_clean := strings.to_lower(clean, context.temp_allocator)
	if lower_clean != clean do q2_bsp_add_texture_rels(&rels, lower_clean)

	roots: [2]string
	roots[0] = f.dir
	base2, berr := filepath.join({f.dir, "baseq2"}, context.temp_allocator)
	if berr == .None && base2 != "" do roots[1] = base2
	for root in roots {
		if root == "" do continue
		for rel in rels {
			path, perr := filepath.join({root, rel}, context.temp_allocator)
			if perr != .None do continue
			if !os.exists(path) || os.is_dir(path) do continue
			data, rerr := os.read_entire_file(path, context.temp_allocator)
			if rerr != nil do continue
			w, h, uri := q2_bsp_decode_wal(data, f.palette)
			if w > 0 && h > 0 do return w, h, uri
		}
	}

	if len(rels) > 0 {
		q2_bsp_finder_load_paks(f)
		for rel in rels {
			for pak in f.paks {
				entry, eok := quake.read_pak_entry(pak.data, rel)
				if !eok do continue
				w, h, uri := q2_bsp_decode_wal(entry, f.palette)
				if w > 0 && h > 0 do return w, h, uri
			}
		}
	}
	return 0, 0, ""
}

@(private)
q2_bsp_lump_in_bounds :: proc(data: []u8, l: BSP_Lump) -> bool {
	if l.offset < 0 || l.length < 0 do return false
	if l.offset > len(data) do return false
	if l.length > len(data) - l.offset do return false
	return true
}

@(private)
q2_bsp_lump_slice :: proc(data: []u8, l: BSP_Lump) -> []u8 {
	return data[l.offset : l.offset + l.length]
}

// Read a BSP38 file into game-agnostic imported-level data. When game_dir is set, referenced
// WAL textures are looked up through its loose texture folders and PAK archives and decoded
// with its palette; otherwise textures keep their fallback colours. On failure message is a plain
// error owned by the caller and out is destroyed.
read_bsp_level :: proc(data: []u8, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	version, lumps, hok := read_bsp_header(data)
	if !hok || version != BSP_VERSION {
		levels.destroy_imported_level(&out)
		return out, false, fmt.aprintf("not a Quake II BSP (IBSP version 38)")
	}
	for l, i in lumps {
		if !q2_bsp_lump_in_bounds(data, l) {
			levels.destroy_imported_level(&out)
			return out, false, fmt.aprintf("Quake II BSP lump %d is outside the file", i)
		}
		header_size := 8 + BSP_LUMP_COUNT * 8
		if l.length > 0 && l.offset < header_size {
			levels.destroy_imported_level(&out)
			return out, false, fmt.aprintf("Quake II BSP lump %d overlaps the header", i)
		}
	}
	checks := [6][2]int{
		{Q2_LUMP_VERTEXES, 12},
		{Q2_LUMP_TEXINFO, 76},
		{Q2_LUMP_FACES, 20},
		{Q2_LUMP_EDGES, 4},
		{Q2_LUMP_SURFEDGES, 4},
		{Q2_LUMP_MODELS, 48},
	}
	for c in checks {
		if lumps[c[0]].length % c[1] != 0 {
			levels.destroy_imported_level(&out)
			return out, false, fmt.aprintf("Quake II BSP lump %d is truncated", c[0])
		}
	}

	entity_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_ENTITIES])
	vertex_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_VERTEXES])
	texinfo_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_TEXINFO])
	face_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_FACES])
	edge_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_EDGES])
	surfedge_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_SURFEDGES])
	models_data := q2_bsp_lump_slice(data, lumps[Q2_LUMP_MODELS])

	entities := q2_bsp_parse_entities(entity_data)

	// Spawns are collected before geometry so an entity-only export still reports starts.
	for e in entities {
		class := q2_bsp_entity_get(e, "classname")
		if !(strings.equal_fold(class, "info_player_start") || strings.equal_fold(class, "info_player_deathmatch") || strings.equal_fold(class, "info_player_coop")) do continue
		origin := scene.Vec3{}
		if s := q2_bsp_entity_get(e, "origin"); s != "" {
			if v, vok := q2_bsp_parse_vec3(s); vok do origin = v
		}
		angle := f32(0)
		have_angle := false
		if s := q2_bsp_entity_get(e, "angle"); s != "" {
			if a, aok := strconv.parse_f32(strings.trim_space(s)); aok {
				angle = a
				have_angle = true
			}
		}
		if !have_angle {
			if s := q2_bsp_entity_get(e, "angles"); s != "" {
				fields := strings.fields(s, context.temp_allocator)
				if len(fields) > 0 {
					if a, aok := strconv.parse_f32(fields[0]); aok do angle = a
				}
			}
		}
		a := math.to_radians_f32(angle)
		append(&out.spawns, levels.Imported_Spawn{
			position = quake.from_quake(origin),
			forward = scene.Vec3{math.cos(a), 0, -math.sin(a)},
		})
	}

	finder: Q2_Texture_Finder
	finder.paks.allocator = context.allocator
	defer q2_bsp_finder_destroy(&finder)
	finder.dir = strings.trim_space(game_dir)
	if finder.dir != "" do finder.palette = palette_for_dir(finder.dir)

	model_count := len(models_data) / 48
	face_count := len(face_data) / 20
	texinfo_count := len(texinfo_data) / 76
	vertex_count := len(vertex_data) / 12
	edge_count := len(edge_data) / 4
	surfedge_count := len(surfedge_data) / 4

	refs: [dynamic]Q2_Model_Ref
	refs.allocator = context.temp_allocator
	if model_count > 0 {
		world_owner := -1
		for e, ei in entities {
			if strings.equal_fold(q2_bsp_entity_get(e, "classname"), "worldspawn") {
				world_owner = ei
				break
			}
		}
		if world_owner < 0 && len(entities) > 0 do world_owner = 0
		append(&refs, Q2_Model_Ref{model_index = 0, entity_index = world_owner})
		for e, ei in entities {
			m := strings.trim_space(q2_bsp_entity_get(e, "model"))
			if len(m) < 2 || m[0] != '*' do continue
			n, nok := strconv.parse_int(m[1:])
			if !nok || n <= 0 || n >= model_count do continue
			already := false
			for ref in refs do if ref.model_index == n do already = true
			if !already do append(&refs, Q2_Model_Ref{model_index = n, entity_index = ei})
		}
	}

	tex_widths: [dynamic]int
	tex_widths.allocator = context.temp_allocator
	tex_heights: [dynamic]int
	tex_heights.allocator = context.temp_allocator
	tex_resolved: [dynamic]bool
	tex_resolved.allocator = context.temp_allocator

	for ref in refs {
		model := levels.Imported_Model{
			model_index = ref.model_index,
			entity_index = ref.entity_index,
		}
		if ref.entity_index >= 0 {
			model.name = q2_bsp_entity_model_name(entities[ref.entity_index], ref.model_index)
		} else {
			model.name = fmt.aprintf("model %d", ref.model_index)
		}
		mbase := ref.model_index * 48
		first_face := int(q2_bsp_read_i32(models_data, mbase + 40))
		num_faces := int(q2_bsp_read_i32(models_data, mbase + 44))
		if first_face < 0 || num_faces < 0 || first_face > face_count {
			first_face = 0
			num_faces = 0
		}
		if num_faces > face_count - first_face do num_faces = face_count - first_face

		local_of := make([]u32, vertex_count, context.temp_allocator)
		for &v in local_of do v = u32(0xFFFFFFFF)

		for fi in first_face ..< first_face + num_faces {
			fbase := fi * 20
			first_edge := int(q2_bsp_read_i32(face_data, fbase + 4))
			num_edge := int(q2_bsp_read_i16(face_data, fbase + 8))
			ti := int(q2_bsp_read_i16(face_data, fbase + 10))
			if num_edge < 3 || ti < 0 || ti >= texinfo_count do continue
			if first_edge < 0 || first_edge > surfedge_count do continue
			if num_edge > surfedge_count - first_edge do continue
			tbase := ti * 76
			if tbase < 0 || tbase + 76 > len(texinfo_data) do continue

			qpos: [dynamic]scene.Vec3
			qpos.allocator = context.temp_allocator
			qidx: [dynamic]int
			qidx.allocator = context.temp_allocator
			ok_face := true
			for k in 0 ..< num_edge {
				se := q2_bsp_read_i32(surfedge_data, (first_edge + k) * 4)
				eidx64 := i64(se)
				if eidx64 < 0 do eidx64 = -eidx64
				eidx := int(eidx64)
				if eidx < 0 || eidx >= edge_count {
					ok_face = false
					break
				}
				ebase := eidx * 4
				vi := int(q2_bsp_read_u16(edge_data, ebase + (0 if se >= 0 else 2)))
				if vi < 0 || vi >= vertex_count {
					ok_face = false
					break
				}
				vbase := vi * 12
				if vbase < 0 || vbase + 12 > len(vertex_data) {
					ok_face = false
					break
				}
				q := scene.Vec3{
					q2_bsp_read_f32(vertex_data, vbase),
					q2_bsp_read_f32(vertex_data, vbase + 4),
					q2_bsp_read_f32(vertex_data, vbase + 8),
				}
				if len(qpos) > 0 && qpos[len(qpos) - 1] == q {
					continue
				}
				append(&qpos, q)
				append(&qidx, vi)
			}
			if !ok_face || len(qpos) < 3 do continue
			if qpos[0] == qpos[len(qpos) - 1] {
				pop(&qpos)
				pop(&qidx)
			}
			if len(qpos) < 3 do continue

			s0 := q2_bsp_read_f32(texinfo_data, tbase + 0)
			s1 := q2_bsp_read_f32(texinfo_data, tbase + 4)
			s2 := q2_bsp_read_f32(texinfo_data, tbase + 8)
			s3 := q2_bsp_read_f32(texinfo_data, tbase + 12)
			t0 := q2_bsp_read_f32(texinfo_data, tbase + 16)
			t1 := q2_bsp_read_f32(texinfo_data, tbase + 20)
			t2 := q2_bsp_read_f32(texinfo_data, tbase + 24)
			t3 := q2_bsp_read_f32(texinfo_data, tbase + 28)

			raw_name := texinfo_data[tbase + 40 : tbase + 72]
			n := 0
			for n < 32 && raw_name[n] != 0 do n += 1
			tex_name := strings.trim_space(string(raw_name[:n]))
			tex_idx := levels.imported_add_texture(&out, tex_name)
			for len(tex_widths) <= tex_idx {
				append(&tex_widths, 64)
				append(&tex_heights, 64)
				append(&tex_resolved, false)
			}
			if !tex_resolved[tex_idx] {
				tex_resolved[tex_idx] = true
				if finder.dir != "" && out.textures[tex_idx].name != "" {
					w, h, uri := q2_bsp_find_wal(&finder, out.textures[tex_idx].name)
					if w > 0 && h > 0 {
						tex_widths[tex_idx] = w
						tex_heights[tex_idx] = h
					}
					if uri != "" do out.textures[tex_idx].image_path = uri
				}
			}

			w := max(tex_widths[tex_idx], 1)
			h := max(tex_heights[tex_idx], 1)
			uvs := make([][2]f32, len(qpos), context.temp_allocator)
			for p, k in qpos {
				s := p.x * s0 + p.y * s1 + p.z * s2 + s3
				t := p.x * t0 + p.y * t1 + p.z * t2 + t3
				uvs[k] = {s / f32(w), 1 - t / f32(h)}
			}

			// Reverse the clockwise BSP winding into CCW while keeping each corner's UV.
			first_corner := len(model.corners)
			for k := len(qpos) - 1; k >= 0; k -= 1 {
				vi_global := qidx[k]
				li := local_of[vi_global]
				if li == u32(0xFFFFFFFF) {
					li = u32(len(model.positions))
					local_of[vi_global] = li
					append(&model.positions, quake.from_quake(qpos[k]))
				}
				append(&model.corners, levels.Imported_Corner{vertex = li, uv = uvs[k]})
			}
			append(&model.faces, levels.Imported_Face{
				first = u32(first_corner),
				count = u32(len(qpos)),
				texture = tex_idx,
			})
		}
		append(&out.models, model)
	}
	return out, true, ""
}

// Read a BSP38 file and return its imported-level data. On failure message is owned by caller.
load_bsp_level :: proc(path: string, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		if data != nil do delete(data)
		return out, false, fmt.aprintf("could not read %s", path)
	}
	defer delete(data)
	return read_bsp_level(data, game_dir)
}
