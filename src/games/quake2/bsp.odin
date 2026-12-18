// SPDX-License-Identifier: GPL-2.0-or-later
// Read a Quake II BSP38 level into plain imported-level data: entity models, textured polygon
// faces, WAL texture images and player starts.
package quake2

import "core:fmt"
import "core:os"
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
Q2_LUMP_LIGHTING :: 7
@(private)
Q2_LUMP_EDGES :: 11
@(private)
Q2_LUMP_SURFEDGES :: 12
@(private)
Q2_LUMP_MODELS :: 13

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
	lighting := q2_bsp_lump_slice(data, lumps[Q2_LUMP_LIGHTING])

	entities := quake.bsp_parse_entities(entity_data)

	// Spawns and items are collected before geometry so an entity-only export still reports them.
	for e in entities {
		class := quake.bsp_entity_get(e, "classname")
		if strings.equal_fold(class, "info_player_start") || strings.equal_fold(class, "info_player_deathmatch") || strings.equal_fold(class, "info_player_coop") {
			append(&out.spawns, quake.bsp_entity_spawn(e))
		}
		if kind, ok := item_kind_for_classname(class); ok {
			append(&out.items, levels.Imported_Item{kind = kind, position = quake.bsp_entity_origin(e)})
		}
		if l, is_light := quake.bsp_entity_light(e, entities[:]); is_light do append(&out.lights, l)
	}

	finder: quake.Wal_Texture_Finder
	defer quake.wal_finder_destroy(&finder)
	finder.dir = strings.trim_space(game_dir)
	if finder.dir != "" do finder.palette = palette_for_dir(finder.dir)

	model_count := len(models_data) / 48
	face_count := len(face_data) / 20
	texinfo_count := len(texinfo_data) / 76
	vertex_count := len(vertex_data) / 12
	edge_count := len(edge_data) / 4
	surfedge_count := len(surfedge_data) / 4

	tex_widths: [dynamic]int
	tex_widths.allocator = context.temp_allocator
	tex_heights: [dynamic]int
	tex_heights.allocator = context.temp_allocator
	tex_resolved: [dynamic]bool
	tex_resolved.allocator = context.temp_allocator

	for mi in 0 ..< model_count {
		owner := quake.bsp_model_owner(entities[:], mi)
		if mi > 0 && (owner < 0 || quake.bsp_model_is_trigger(entities[:], owner)) do continue
		model := levels.Imported_Model{
			name = quake.bsp_model_name(entities[:], mi, owner),
			model_index = mi,
			entity_index = owner,
		}
		mbase := mi * 48
		first_face := int(i32(quake.read_le32(models_data, mbase + 40)))
		num_faces := int(i32(quake.read_le32(models_data, mbase + 44)))
		if first_face < 0 || num_faces < 0 || first_face > face_count {
			first_face = 0
			num_faces = 0
		}
		if num_faces > face_count - first_face do num_faces = face_count - first_face

		local_of := make([]u32, vertex_count, context.temp_allocator)
		for &v in local_of do v = u32(0xFFFFFFFF)

		for fi in first_face ..< first_face + num_faces {
			fbase := fi * 20
			first_edge := int(i32(quake.read_le32(face_data, fbase + 4)))
			num_edge := int(quake.read_i16(face_data, fbase + 8))
			ti := int(quake.read_i16(face_data, fbase + 10))
			if num_edge < 3 || ti < 0 || ti >= texinfo_count do continue
			if first_edge < 0 || first_edge > surfedge_count do continue
			if num_edge > surfedge_count - first_edge do continue
			tbase := ti * 76
			if tbase < 0 || tbase + 76 > len(texinfo_data) do continue
			// Sky and no-draw faces are left out, so the scene's own sky shows instead of flat walls.
			if quake.read_le32(texinfo_data, tbase + 32) & (Q2_SURF_SKY | Q2_SURF_NODRAW) != 0 do continue

			qpos: [dynamic]scene.Vec3
			qpos.allocator = context.temp_allocator
			qidx: [dynamic]int
			qidx.allocator = context.temp_allocator
			ok_face := true
			for k in 0 ..< num_edge {
				se := i32(quake.read_le32(surfedge_data, (first_edge + k) * 4))
				eidx64 := i64(se)
				if eidx64 < 0 do eidx64 = -eidx64
				eidx := int(eidx64)
				if eidx < 0 || eidx >= edge_count {
					ok_face = false
					break
				}
				ebase := eidx * 4
				vi := int(quake.read_le16(edge_data, ebase + (0 if se >= 0 else 2)))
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
					quake.read_f32(vertex_data, vbase),
					quake.read_f32(vertex_data, vbase + 4),
					quake.read_f32(vertex_data, vbase + 8),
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

			s0 := quake.read_f32(texinfo_data, tbase + 0)
			s1 := quake.read_f32(texinfo_data, tbase + 4)
			s2 := quake.read_f32(texinfo_data, tbase + 8)
			s3 := quake.read_f32(texinfo_data, tbase + 12)
			t0 := quake.read_f32(texinfo_data, tbase + 16)
			t1 := quake.read_f32(texinfo_data, tbase + 20)
			t2 := quake.read_f32(texinfo_data, tbase + 24)
			t3 := quake.read_f32(texinfo_data, tbase + 28)

			raw_name := texinfo_data[tbase + 40 : tbase + 72]
			n := 0
			for n < 32 && raw_name[n] != 0 do n += 1
			tex_name := strings.trim_space(string(raw_name[:n]))
			tex_idx := levels.imported_add_texture(&out, tex_name)
			// see-through faces: Quake II blends them a third or two thirds opaque
			// (shortcut: kept per texture name, as groups are; a name used both ways takes the see-through one)
			surf_flags := quake.read_le32(texinfo_data, tbase + 32)
			if surf_flags & Q2_SURF_TRANS33 != 0 do out.textures[tex_idx].opacity = 0.33
			else if surf_flags & Q2_SURF_TRANS66 != 0 do out.textures[tex_idx].opacity = 0.66
			for len(tex_widths) <= tex_idx {
				append(&tex_widths, 64)
				append(&tex_heights, 64)
				append(&tex_resolved, false)
			}
			if !tex_resolved[tex_idx] {
				tex_resolved[tex_idx] = true
				if finder.dir != "" && out.textures[tex_idx].name != "" {
					w, h, uri := quake.wal_finder_find(&finder, out.textures[tex_idx].name)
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
			// (a level compiled without light has an empty lighting lump: no lightmap then)
			light_px := make([][2]f32, len(qpos), context.temp_allocator)
			if len(lighting) > 0 do quake.face_light(&model.lightmap, lighting, face_data, fbase + 12, fbase + 16, {s0, s1, s2, s3}, {t0, t1, t2, t3}, qpos[:], true, light_px)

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
				append(&model.corners, levels.Imported_Corner{vertex = li, uv = uvs[k], light_uv = light_px[k]})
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
