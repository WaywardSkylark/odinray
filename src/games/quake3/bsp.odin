// SPDX-License-Identifier: GPL-2.0-or-later
// Read a Quake III Arena / OpenArena BSP46 level into plain imported-level data: entity models,
// textured triangles from the draw arrays, and player starts. Texture images are looked up by
// shader name in loose files and PK3 archives under the game folder when one is supplied.
package quake3

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

@(private)
Q3_MAX_COORD :: f32(1e9)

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
		quake.read_f32(drawverts, base + 0),
		quake.read_f32(drawverts, base + 4),
		quake.read_f32(drawverts, base + 8),
	}
}

@(private)
q3_drawvert_uv :: proc(drawverts: []u8, index: int) -> [2]f32 {
	base := index * 44
	return [2]f32{quake.read_f32(drawverts, base + 12), quake.read_f32(drawverts, base + 16)}
}

@(private)
q3_valid_drawvert_pos :: proc(p: scene.Vec3) -> bool {
	for c in ([3]f32{p.x, p.y, p.z}) {
		if math.is_nan(c) || math.is_inf(c, 0) do return false
		if abs(c) > Q3_MAX_COORD do return false
	}
	return true
}

// A surface's baked light in its model's atlas: its block of the lightmap page, or for a surface
// lit by its vertex colours, one sample of their average.
@(private)
Q3_Light :: struct {
	x, y:       int,   // where the page (or a vertex-lit surface's one sample) sits in the atlas
	flat:       bool,
	large:      bool,
}

Q3_LIGHTMAP_SIZE :: 128

// A vertex-lit surface's one light sample, kept so it can go to full light once the shader
// scripts say the surface glows.
@(private)
Q3_Vertex_Lit :: struct {
	model, shader: int,
	x, y:          int,
}

// Quake III brightens light by one overbright bit (x2) at load, scaling a colour down as a whole
// when a channel would pass full; the draw doubles light, so this keeps it at half that.
@(private)
q3_light_rgb :: proc(r, g, b: u8) -> [3]u8 {
	m := max(r, g, b)
	if int(m) * 2 <= 255 do return {r, g, b}
	s := 127.5 / f32(m)
	return {u8(f32(r) * s), u8(f32(g) * s), u8(f32(b) * s)}
}

// A surface's light: its lightmap page, put in the atlas whole the first time a surface of this
// model uses it (pages: page -> where it sits), and read through each drawvert's lightmap UV as
// the game does. (q3map2 often leaves a surface's lightmap X/Y/W/H at 0, so those are not used.)
@(private)
q3_surface_light :: proc(atlas: ^levels.Lightmap_Atlas, pages: ^map[int][2]int, lightmaps, surface_data, drawverts: []u8, sbase, first_vert, num_verts: int, full := false) -> (l: Q3_Light, ok: bool) {
	page := int(i32(quake.read_le32(surface_data, sbase + 28)))
	page_bytes := Q3_LIGHTMAP_SIZE * Q3_LIGHTMAP_SIZE * 3
	if page >= 0 && (page + 1) * page_bytes <= len(lightmaps) {
		at, placed := pages[page]
		if !placed {
			rgb := make([]u8, page_bytes, context.temp_allocator)
			for i in 0 ..< Q3_LIGHTMAP_SIZE * Q3_LIGHTMAP_SIZE {
				s := page * page_bytes + i * 3
				c := q3_light_rgb(lightmaps[s], lightmaps[s + 1], lightmaps[s + 2])
				rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2] = c[0], c[1], c[2]
			}
			ax, ay, aok := levels.lightmap_atlas_add(atlas, Q3_LIGHTMAP_SIZE, Q3_LIGHTMAP_SIZE, rgb)
			if !aok do return {}, false
			at = {ax, ay}
			pages[page] = at
		}
		return Q3_Light{x = at.x, y = at.y}, true
	}
	// No lightmap and drawn at full light (surfaceparm nolightmap: glows, flames)
	if full {
		x, y := levels.lightmap_atlas_white(atlas)
		return Q3_Light{x = x, y = y, flat = true}, true
	}
	// No lightmap (lit by vertex): the average of its vertex colours.
	sum: [3]int
	n := 0
	lo := max(first_vert, 0)
	hi := min(lo + max(num_verts, 0), len(drawverts) / 44)
	for vi in lo ..< hi {
		if vi < 0 || (vi + 1) * 44 > len(drawverts) do continue
		for k in 0 ..< 3 do sum[k] += int(drawverts[vi * 44 + 40 + k])
		n += 1
	}
	if n == 0 do return {}, false
	c := q3_light_rgb(u8(sum[0] / n), u8(sum[1] / n), u8(sum[2] / n))
	ax, ay, aok := levels.lightmap_atlas_add(atlas, 1, 1, c[:])
	return Q3_Light{x = ax, y = ay, flat = true}, aok
}

// Where a drawvert's light is, in atlas pixels.
@(private)
q3_light_px :: proc(l: Q3_Light, drawverts: []u8, index: int) -> [2]f32 {
	if l.flat do return {f32(l.x) + 0.5, f32(l.y) + 0.5}
	base := index * 44
	side := f32(BOXER_PAGE if l.large else Q3_LIGHTMAP_SIZE)
	u := quake.read_f32(drawverts, base + 20) * side
	v := quake.read_f32(drawverts, base + 24) * side
	return {f32(l.x) + u, f32(l.y) + v}
}

@(private)
q3_add_corner :: proc(model: ^levels.Imported_Model, local_of: []u32, draw_index: int, pos: scene.Vec3, uv: [2]f32, luv: [2]f32 = {}) {
	li := local_of[draw_index]
	if li == 0xFFFFFFFF {
		li = u32(len(model.positions))
		local_of[draw_index] = li
		append(&model.positions, pos)
	}
	append(&model.corners, levels.Imported_Corner{vertex = li, uv = uv, light_uv = luv})
}

// Tessellate an IBSP46 surfaceType 2 patch from its quadratic control grid into triangles.
// Q3 patches store only control points (numIndexes is 0), so the triangles are generated here.
@(private)
q3_add_patch_surface :: proc(model: ^levels.Imported_Model, out: ^levels.Imported_Level, drawvert_data: []u8, drawvert_count: int, shader_data: []u8, shader_count, shader_num, first_vert, num_verts, patch_width, patch_height: int, light: Maybe(Q3_Light) = nil) -> bool {
	if shader_num < 0 || shader_num >= shader_count do return false
	if !patch_valid_dims(patch_width, patch_height) do return false
	count := patch_width * patch_height
	if first_vert < 0 || num_verts < count || first_vert > drawvert_count || count > drawvert_count - first_vert do return false
	pts := make([]Patch_Point, count, context.temp_allocator)
	for r in 0 ..< patch_height {
		for c in 0 ..< patch_width {
			di := first_vert + r * patch_width + c
			q := q3_drawvert_pos(drawvert_data, di)
			if !q3_valid_drawvert_pos(q) do return false
			pts[r * patch_width + c] = Patch_Point{pos = q, uv = q3_drawvert_uv(drawvert_data, di)}
			if l, lit := light.?; lit do pts[r * patch_width + c].luv = q3_light_px(l, drawvert_data, di)
		}
	}
	grid := Patch_Grid{width = patch_width, height = patch_height, points = pts}
	tess, tok := tessellate_patch(&grid)
	if !tok do return false
	defer destroy_patch_tess(&tess)
	if len(tess.triangles) == 0 do return false
	shader_name := q3_shader_name(shader_data, shader_num)
	if shader_name == "" do shader_name = "noshader"
	tex_idx := levels.imported_add_texture(out, shader_name)
	pos_base := len(model.positions)
	for p in tess.positions do append(&model.positions, quake.from_quake(p))
	for tri in tess.triangles {
		first_corner := len(model.corners)
		for k in 0 ..< 3 {
			vi := tri[k]
			if int(vi) >= len(tess.positions) {
				first_corner = -1
				break
			}
			append(&model.corners, levels.Imported_Corner{vertex = u32(pos_base) + vi, uv = tess.uvs[vi], light_uv = tess.luvs[vi]})
		}
		if first_corner < 0 do continue
		append(&model.faces, levels.Imported_Face{first = u32(first_corner), count = 3, texture = tex_idx})
	}
	return true
}

Q3_SURF_SKY :: u32(0x4)
Q3_SURF_NOLIGHTMAP :: u32(0x400)
Q3_CONTENTS_TRANSLUCENT :: u32(0x20000000)

@(private)
q3_shader_surface_flags :: proc(shader_data: []u8, index: int) -> u32 {
	base := index * 72
	if index < 0 || base + 72 > len(shader_data) do return 0
	return quake.read_le32(shader_data, base + 64)
}

// Read a Quake III BSP46 file into game-agnostic imported-level data. When game_dir is set,
// shader textures are looked up as loose files and PK3 entries there; otherwise textures keep
// their deterministic flat fallback colours. The PK3 files in packages come before those, the first one first.
// On failure message is owned by the caller.
read_bsp_level :: proc(data: []u8, game_dir: string = "", packages: []string = nil) -> (out: levels.Imported_Level, ok: bool, message: string) {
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
	lightmap_data := data[lumps[14].offset:lumps[14].offset + lumps[14].length]
	vertex_lit: [dynamic]Q3_Vertex_Lit
	vertex_lit.allocator = context.temp_allocator

	shader_count := len(shader_data) / 72
	model_count := len(model_data) / 40
	drawvert_count := len(drawvert_data) / 44
	drawindex_count := len(drawindex_data) / 4
	surface_count := len(surface_data) / 104

	ents := quake.bsp_parse_entities(ent_data)

	for e in ents {
		classname := quake.bsp_entity_get(e, "classname")
		if strings.equal_fold(classname, "info_player_deathmatch") || strings.equal_fold(classname, "info_player_start") {
			append(&out.spawns, quake.bsp_entity_spawn(e))
		}
		if kind, ok := item_kind_for_classname(classname); ok {
			append(&out.items, levels.Imported_Item{kind = kind, position = quake.bsp_entity_origin(e)})
		}
		if l, is_light := quake.bsp_entity_light(e, ents[:]); is_light do append(&out.lights, l)
	}

	local_of := make([]u32, drawvert_count, context.temp_allocator)
	resolve := strings.trim_space(game_dir) != "" || len(packages) > 0
	resolver: Q3_Texture_Resolver
	lights: map[string]Q3_Surface_Light
	defer { if resolve do q3_resolver_destroy(&resolver) }
	if resolve {
		q3_resolver_init(&resolver, game_dir, packages)
		lights = q3_resolver_surface_lights(&resolver)
	}
	external := make(map[int]string, context.temp_allocator)
	if len(lightmap_data) == 0 && len(lights) > 0 {
		for si in 0..<shader_count {
			sl := lights[strings.to_lower(q3_shader_name(shader_data, si), context.temp_allocator)]
			if sl.page != "" do external[si] = sl.page
		}
	}
	for mi in 0 ..< model_count {
		owner := quake.bsp_model_owner(ents[:], mi)
		if mi > 0 && (owner < 0 || quake.bsp_model_is_trigger(ents[:], owner)) do continue
		base := mi * 40
		first_surface := int(i32(quake.read_le32(model_data, base + 24)))
		num_surfaces := int(i32(quake.read_le32(model_data, base + 28)))
		model := levels.Imported_Model{
			name = quake.bsp_model_name(ents[:], mi, owner),
			model_index = mi,
			entity_index = owner,
		}
		loaded := make(map[string]Maybe(Q3_Light), context.temp_allocator)
		if len(external) > 0 do model.lightmap.width = BOXER_PAGE + 2
		for &v in local_of do v = 0xFFFFFFFF
		pages := make(map[int][2]int, context.temp_allocator)   // this model's lightmap pages in its atlas
		if first_surface >= 0 && first_surface < surface_count && num_surfaces > 0 {
			if num_surfaces > surface_count - first_surface do num_surfaces = surface_count - first_surface
			for si in first_surface ..< first_surface + num_surfaces {
				sbase := si * 104
				shader_num := int(i32(quake.read_le32(surface_data, sbase + 0)))
				surface_type := int(i32(quake.read_le32(surface_data, sbase + 8)))
				first_vert := int(i32(quake.read_le32(surface_data, sbase + 12)))
				num_verts := int(i32(quake.read_le32(surface_data, sbase + 16)))
				first_index := int(i32(quake.read_le32(surface_data, sbase + 20)))
				num_indexes := int(i32(quake.read_le32(surface_data, sbase + 24)))
				// Compiled sky surfaces (surfaceparm sky or skyparms) carry SURF_SKY; leave them
				// out of the imported mesh so the scene's sky shows through instead of a flat wall.
				if shader_num < 0 || shader_num >= shader_count do continue
				if (q3_shader_surface_flags(shader_data, shader_num) & Q3_SURF_SKY) != 0 do continue
				// (a level compiled without light has no lightmap lump: its meshes then have no lightmap)
				light: Maybe(Q3_Light)
				if name, found := external[shader_num]; found {
					if name not_in loaded do loaded[name] = preview_page(&resolver, &model.lightmap, name)
					light = loaded[name]
				} else if (len(lightmap_data) > 0 || len(external) > 0) && (surface_type == 1 || surface_type == 2 || surface_type == 3) {
					full := (q3_shader_surface_flags(shader_data, shader_num) & Q3_SURF_NOLIGHTMAP) != 0
					if l, lok := q3_surface_light(&model.lightmap, &pages, lightmap_data, surface_data, drawvert_data, sbase, first_vert, num_verts, full); lok {
						light = l
						if l.flat && !full do append(&vertex_lit, Q3_Vertex_Lit{model = len(out.models), shader = shader_num, x = l.x, y = l.y})
					}
				}
				luv :: proc(light: Maybe(Q3_Light), drawverts: []u8, vi: int) -> [2]f32 {
					l, lit := light.?
					return q3_light_px(l, drawverts, vi) if lit else {}
				}
				if surface_type == 2 {
					// Curved patch: control points live in drawverts; no drawindexes are stored.
					patch_width := int(i32(quake.read_le32(surface_data, sbase + 96)))
					patch_height := int(i32(quake.read_le32(surface_data, sbase + 100)))
					_ = q3_add_patch_surface(&model, &out, drawvert_data, drawvert_count, shader_data, shader_count, shader_num, first_vert, num_verts, patch_width, patch_height, light)
					continue
				}
				if surface_type != 1 && surface_type != 3 do continue // skip billboards/flares and unknown
				if shader_num < 0 || shader_num >= shader_count do continue
				if first_vert < 0 || num_verts < 0 || first_vert > drawvert_count || num_verts > drawvert_count - first_vert do continue
				if first_index < 0 || num_indexes < 3 || first_index > drawindex_count do continue
				available := min(num_indexes, drawindex_count - first_index)
				if available < 3 do continue
				shader_name := q3_shader_name(shader_data, shader_num)
				if shader_name == "" do shader_name = "noshader"
				tex_idx := -1
				for k := 0; k + 2 < available; k += 3 {
					i0 := int(i32(quake.read_le32(drawindex_data, (first_index + k + 0) * 4)))
					i1 := int(i32(quake.read_le32(drawindex_data, (first_index + k + 1) * 4)))
					i2 := int(i32(quake.read_le32(drawindex_data, (first_index + k + 2) * 4)))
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
					q3_add_corner(&model, local_of, vi0, p0, uv0, luv(light, drawvert_data, vi0))
					q3_add_corner(&model, local_of, vi2, p2, uv2, luv(light, drawvert_data, vi2))
					q3_add_corner(&model, local_of, vi1, p1, uv1, luv(light, drawvert_data, vi1))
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

	// See-through shaders (surfaceparm trans) are blended; their scripts' alphaGen const says how
	// much, below. shortcut: without the scripts half opaque, a guess; read the texture's alpha to do better
	for &tex in out.textures {
		for si in 0 ..< shader_count do if strings.equal_fold(q3_shader_name(shader_data, si), tex.name) {
			if quake.read_le32(shader_data, si * 72 + 68) & Q3_CONTENTS_TRANSLUCENT != 0 do tex.opacity = 0.5
			break
		}
	}
	if resolve {
		for &tex in out.textures {
			name := tex.name
			if len(external) > 0 && lights[strings.to_lower(name, context.temp_allocator)].page != "" {
				if suffix := strings.last_index(name, "_p"); suffix > 0 do name = name[:suffix]
			}
			resolved := q3_resolver_resolve(&resolver, name)
			if resolved != "" {
				delete(tex.image_path)
				tex.image_path = resolved
			}
		}
		q3_apply_surface_lights(&resolver, out.textures[:], lights)
		// A glowing shader's surface without a lightmap shows at full light, not its vertex colours
		for v in vertex_lit {
			name := q3_shader_name(shader_data, v.shader)
			for tex in out.textures do if tex.glow != {} && strings.equal_fold(tex.name, name) {
				levels.lightmap_atlas_fill(&out.models[v.model].lightmap, v.x, v.y, {128, 128, 128})
				break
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
