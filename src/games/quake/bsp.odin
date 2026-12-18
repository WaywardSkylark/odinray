// SPDX-License-Identifier: GPL-2.0-or-later
// Read a Quake BSP29 level into plain imported-level data: entity models, textured faces and
// player starts. Embedded miptex pixels are decoded with the game folder's palette when set.
package quake

import "core:fmt"
import "core:os"
import "core:strings"
import "src:levels"
import "src:scene"

@(private)
Miptex_Info :: struct {
	name:   string,
	width:  int,
	height: int,
	pixels: []u8,
}

@(private)
miptex_from_lump :: proc(tex_lump: []u8, index: int) -> (m: Miptex_Info, ok: bool) {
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
bsp_decode_texture :: proc(m: Miptex_Info, pal: Palette) -> string {
	if len(m.pixels) < m.width * m.height do return ""
	rgba := make([]u8, m.width * m.height * 4, context.temp_allocator)
	for i in 0 ..< m.width * m.height {
		p := pal[m.pixels[i]]
		rgba[i * 4 + 0] = p[0]
		rgba[i * 4 + 1] = p[1]
		rgba[i * 4 + 2] = p[2]
		rgba[i * 4 + 3] = 255
	}
	return rgba_to_data_uri(m.width, m.height, rgba)
}

// The texture's fullbright texels (palette 224..254, which Quake draws unlit), black elsewhere,
// as a data URI; "" when it has none.
bsp_decode_fullbright :: proc(m: Miptex_Info, pal: Palette) -> string {
	if len(m.pixels) < m.width * m.height do return ""
	rgba := make([]u8, m.width * m.height * 4, context.temp_allocator)
	any := false
	for i in 0 ..< m.width * m.height {
		rgba[i * 4 + 3] = 255
		if m.pixels[i] < 224 || m.pixels[i] == 255 do continue   // (255: see-through in { textures)
		p := pal[m.pixels[i]]
		rgba[i * 4 + 0], rgba[i * 4 + 1], rgba[i * 4 + 2] = p[0], p[1], p[2]
		any = true
	}
	return rgba_to_data_uri(m.width, m.height, rgba) if any else ""
}

// Read a BSP29 file into game-agnostic imported-level data. When game_dir is set, embedded
// texture images are decoded with its palette; otherwise textures keep their fallback colours.
// On failure message is a plain error owned by the caller.
read_bsp_level :: proc(data: []u8, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	version, lumps, hok := read_bsp_header(data)
	if !hok || version != BSP_VERSION do return out, false, fmt.aprintf("not a Quake BSP (BSP version 29)")
	for l in lumps do if l.offset < 0 || l.length < 0 || l.offset > len(data) - l.length {
		return out, false, fmt.aprintf("Quake BSP lump is outside the file")
	}
	ents := bsp_parse_entities(data[lumps[0].offset : lumps[0].offset + lumps[0].length])

	for e in ents {
		class := bsp_entity_get(e, "classname")
		if strings.equal_fold(class, "info_player_start") || strings.equal_fold(class, "info_player_deathmatch") || strings.equal_fold(class, "info_player_coop") {
			append(&out.spawns, bsp_entity_spawn(e))
		}
		if kind, ok := item_kind_for_classname(class); ok {
			append(&out.items, levels.Imported_Item{kind = kind, position = bsp_entity_origin(e)})
		}
		if l, is_light := bsp_entity_light(e, ents[:]); is_light do append(&out.lights, l)
	}

	vertexes := data[lumps[3].offset : lumps[3].offset + lumps[3].length]
	edges := data[lumps[12].offset : lumps[12].offset + lumps[12].length]
	surfedges := data[lumps[13].offset : lumps[13].offset + lumps[13].length]
	faces := data[lumps[7].offset : lumps[7].offset + lumps[7].length]
	texinfos := data[lumps[6].offset : lumps[6].offset + lumps[6].length]
	models := data[lumps[14].offset : lumps[14].offset + lumps[14].length]
	textures := data[lumps[2].offset : lumps[2].offset + lumps[2].length]
	lighting := data[lumps[8].offset : lumps[8].offset + lumps[8].length]
	model_count := len(models) / 64
	face_count := len(faces) / 20
	texinfo_count := len(texinfos) / 40
	vertex_count := len(vertexes) / 12
	edge_count := len(edges) / 4
	surfedge_count := len(surfedges) / 4

	pal, have_palette := palette_for_dir(game_dir), strings.trim_space(game_dir) != ""
	miptex_cache := make(map[int]Miptex_Info, context.temp_allocator)
	tex_widths, tex_heights: [dynamic]int
	tex_tried: [dynamic]bool
	tex_widths.allocator = context.temp_allocator
	tex_heights.allocator = context.temp_allocator
	tex_tried.allocator = context.temp_allocator

	for mi in 0 ..< model_count {
		owner := bsp_model_owner(ents[:], mi)
		if mi > 0 && (owner < 0 || bsp_model_is_trigger(ents[:], owner)) do continue
		first_face := int(i32(read_le32(models, mi * 64 + 56)))
		num_faces := int(i32(read_le32(models, mi * 64 + 60)))
		if first_face < 0 || num_faces < 0 || first_face > face_count do continue
		num_faces = min(num_faces, face_count - first_face)
		model := levels.Imported_Model{
			name = bsp_model_name(ents[:], mi, owner),
			model_index = mi,
			entity_index = owner,
		}
		local_of := make([]u32, vertex_count, context.temp_allocator)
		for &v in local_of do v = 0xFFFFFFFF
		for fi in first_face ..< first_face + num_faces {
			base := fi * 20
			first_edge := int(i32(read_le32(faces, base + 4)))
			num_edge := int(read_i16(faces, base + 8))
			ti := int(read_i16(faces, base + 10))
			if num_edge < 3 || ti < 0 || ti >= texinfo_count || first_edge < 0 || first_edge > surfedge_count do continue
			if num_edge > surfedge_count - first_edge do continue
			miptex_idx := int(i32(read_le32(texinfos, ti * 40 + 32)))
			mt, cached := miptex_cache[miptex_idx]
			if !cached && miptex_idx >= 0 {
				mt, _ = miptex_from_lump(textures, miptex_idx)
				miptex_cache[miptex_idx] = mt
			}
			tex_name := mt.name if mt.name != "" else fmt.tprintf("miptex%d", miptex_idx)
			tex_idx := levels.imported_add_texture(&out, tex_name)
			for len(tex_widths) <= tex_idx {
				append(&tex_widths, 64)
				append(&tex_heights, 64)
				append(&tex_tried, false)
			}
			if mt.width > 0 && mt.height > 0 {
				tex_widths[tex_idx] = mt.width
				tex_heights[tex_idx] = mt.height
			}
			if have_palette && !tex_tried[tex_idx] && len(mt.pixels) > 0 && mt.width > 0 && mt.height > 0 {
				tex_tried[tex_idx] = true
				if uri := bsp_decode_texture(mt, pal); uri != "" {
					delete(out.textures[tex_idx].image_path)
					out.textures[tex_idx].image_path = uri
					out.textures[tex_idx].fullbright = bsp_decode_fullbright(mt, pal)
				}
			}

			qpos: [dynamic]scene.Vec3
			qidx: [dynamic]int
			qpos.allocator = context.temp_allocator
			qidx.allocator = context.temp_allocator
			ok_face := true
			for k in 0 ..< num_edge {
				se := int(i32(read_le32(surfedges, (first_edge + k) * 4)))
				eidx := se if se >= 0 else -se
				if eidx < 0 || eidx >= edge_count {
					ok_face = false
					break
				}
				vi := int(read_le16(edges, eidx * 4 + (0 if se >= 0 else 2)))
				if vi < 0 || vi >= vertex_count {
					ok_face = false
					break
				}
				v3 := scene.Vec3{read_f32(vertexes, vi * 12), read_f32(vertexes, vi * 12 + 4), read_f32(vertexes, vi * 12 + 8)}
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
			uvs := make([][2]f32, len(qpos), context.temp_allocator)
			s0 := read_f32(texinfos, ti * 40 + 0)
			s1 := read_f32(texinfos, ti * 40 + 4)
			s2 := read_f32(texinfos, ti * 40 + 8)
			s3 := read_f32(texinfos, ti * 40 + 12)
			t0 := read_f32(texinfos, ti * 40 + 16)
			t1 := read_f32(texinfos, ti * 40 + 20)
			t2 := read_f32(texinfos, ti * 40 + 24)
			t3 := read_f32(texinfos, ti * 40 + 28)
			w := max(tex_widths[tex_idx], 1)
			h := max(tex_heights[tex_idx], 1)
			for p, k in qpos {
				s := p.x * s0 + p.y * s1 + p.z * s2 + s3
				t := p.x * t0 + p.y * t1 + p.z * t2 + t3
				uvs[k] = {s / f32(w), 1 - t / f32(h)}
			}
			// (a level compiled without light has an empty lighting lump: no lightmap then)
			light_px := make([][2]f32, len(qpos), context.temp_allocator)
			if len(lighting) > 0 do face_light(&model.lightmap, lighting, faces, base + 12, base + 16, {s0, s1, s2, s3}, {t0, t1, t2, t3}, qpos[:], false, light_px)
			// Reverse the clockwise BSP winding into CCW; share positions by BSP vertex.
			first_corner := len(model.corners)
			for k := len(qpos) - 1; k >= 0; k -= 1 {
				vi_global := qidx[k]
				li := local_of[vi_global]
				if li == 0xFFFFFFFF {
					li = u32(len(model.positions))
					local_of[vi_global] = li
					append(&model.positions, from_quake(qpos[k]))
				}
				append(&model.corners, levels.Imported_Corner{vertex = li, uv = uvs[k], light_uv = light_px[k]})
			}
			append(&model.faces, levels.Imported_Face{first = u32(first_corner), count = u32(len(qpos)), texture = tex_idx})
		}
		append(&out.models, model)
	}
	return out, true, ""
}

// Read a BSP29 file and return its imported-level data. On failure message is owned by caller.
load_bsp_level :: proc(path: string, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		if data != nil do delete(data)
		return out, false, fmt.aprintf("could not read %s", path)
	}
	defer delete(data)
	return read_bsp_level(data, game_dir)
}
