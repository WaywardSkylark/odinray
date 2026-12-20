// SPDX-License-Identifier: GPL-2.0-or-later
// UT2004 terrain: a TerrainInfo actor's heightmap, cut to the part the game shows and placed as an
// odinray terrain the same size and in the same place as in the game, with its first layer's
// texture.
package unreal

import "core:strings"
import "src:levels"

// The Format of a heightmap texture: one 16-bit height a sample.
TEXF_G16 :: 10
// The largest heightmap side read. UT2004's own maps use 16 to 256.
TERRAIN_MAX_SIDE :: 1024

// A TerrainInfo read up to its texture, which is only known once every texture is read.
@(private)
Pending_Terrain :: struct {
	terrain: levels.Imported_Terrain,
	uscale:  f32,   // the first layer's texture repeats every uscale texture widths
}

// The heights of a TerrainMap texture: its first, full-size picture (temp allocator).
@(private)
read_heightmap :: proc(p: ^Package, e: ^Export) -> (side: int, heights: []u16, ok: bool) {
	props, r := export_props(p, e)
	if prop_byte(props, "Format", -1) != TEXF_G16 do return 0, nil, false
	if count := r_index(&r); r.bad || count < 1 do return 0, nil, false
	if p.version >= 63 do r_u32(&r)   // where this picture's bytes end
	size := r_index(&r)
	if r.bad || size < 0 do return 0, nil, false
	bytes := r_take(&r, size)
	w, h := r_i32(&r), r_i32(&r)
	if r.bad || w != h || w < 2 || w > TERRAIN_MAX_SIDE || size != w * h * 2 do return 0, nil, false
	heights = make([]u16, w * h, context.temp_allocator)
	for &v, i in heights do v = u16(bytes[2 * i]) | u16(bytes[2 * i + 1]) << 8
	return w, heights, true
}

// The export an object reference of the map stands for: in the map, or found by name and class
// in the game folder's package of that name.
@(private)
finder_export :: proc(f: ^Texture_Finder, ref: int) -> (q: ^Package, e: ^Export) {
	p := f.map_pkg
	if e = export_of(p, ref); e != nil do return p, e
	im := import_of(p, ref)
	if im == nil do return nil, nil
	name, class := im.name, im.class_name
	q = finder_package(f, ref_package(p, ref))
	if q == nil do return nil, nil
	for &x in q.exports {
		if x.class != 0 && strings.equal_fold(x.name, name) && strings.equal_fold(export_class(q, &x), class) do return q, &x
	}
	return nil, nil
}

// Whether the game draws quad (x, y) of a terrain side samples across. A missing or short
// bitmap hides nothing.
@(private)
quad_shown :: proc(bitmap: []u8, side, x, y: int) -> bool {
	bit := y * side + x
	if bit / 8 >= len(bitmap) do return true
	return bitmap[bit / 8] >> uint(bit % 8) & 1 != 0
}

// Read a TerrainInfo. hidden counts the quads inside the part kept that the game does not draw:
// odinray's terrain has no holes, so they show. ok is false when there is nothing to show.
@(private)
read_terrain :: proc(b: ^Build, props: []Prop, name: string) -> (out: Pending_Terrain, hidden: int, ok: bool) {
	scale := prop_vec(props, "TerrainScale")
	if scale.x == 0 || scale.y == 0 do return {}, 0, false
	q, he := finder_export(b.finder, prop_object(props, "TerrainMap"))
	if he == nil do return {}, 0, false
	n, heights, hok := read_heightmap(q, he)
	if !hok do return {}, 0, false

	// QuadVisibilityBitmap: a list of 32-bit words, bit y * side + x set for each quad drawn
	bitmap: []u8
	if pr := prop_find(props, "QuadVisibilityBitmap"); pr != nil {
		r := Reader{data = pr.data}
		words := r_index(&r)
		if !r.bad && words > 0 && words <= (len(pr.data) - r.at) / 4 do bitmap = pr.data[r.at:][:words * 4]
	}
	// the rectangle of quads drawn, widened to a square (odinray's terrain is square) inside the map
	lo, hi := [2]int{n, n}, [2]int{-1, -1}
	for y in 0 ..< n - 1 do for x in 0 ..< n - 1 {
		if !quad_shown(bitmap, n, x, y) do continue
		lo = {min(lo.x, x), min(lo.y, y)}
		hi = {max(hi.x, x), max(hi.y, y)}
	}
	if hi.x < 0 do return {}, 0, false   // the game draws none of it
	side := max(hi.x - lo.x, hi.y - lo.y) + 2
	x0, y0 := min(lo.x, n - side), min(lo.y, n - side)
	for y in y0 ..< y0 + side - 1 do for x in x0 ..< x0 + side - 1 do if !quad_shown(bitmap, n, x, y) do hidden += 1

	// Samples run along odinray's x and z as the game's run along its X and Y; a negative scale
	// runs them the other way. Heights fill odinray's 0..1 over the heightmap's whole range, so
	// they can be raised and lowered as far as in the game's editor.
	samples := make([]f32, side * side)
	for iz in 0 ..< side do for ix in 0 ..< side {
		gx := x0 + ix if scale.x > 0 else x0 + side - 1 - ix
		gy := y0 + iz if scale.y > 0 else y0 + side - 1 - iz
		h := f32(heights[gy * n + gx]) / 65535
		samples[iz * side + ix] = h if scale.z >= 0 else 1 - h
	}
	// In the game a sample (x, y) of height h stands at ((x - n/2) * scale.x, (y - n/2) * scale.y,
	// (h - 32768) * scale.z / 256) from the actor. The actor's Rotation is not applied: on the
	// stock maps whose terrain actor is turned, the player starts stand on the terrain unturned.
	span := max(65535 * abs(scale.z) / 256, 1)
	low := (f32(-32768) if scale.z >= 0 else f32(32767)) * scale.z / 256
	middle := [2]f32{f32(x0) + f32(side - 1) / 2 - f32(n / 2), f32(y0) + f32(side - 1) / 2 - f32(n / 2)}
	centre := [3]f32{middle.x * scale.x, middle.y * scale.y, low}

	out.terrain = levels.Imported_Terrain{
		name = strings.clone(name),
		res = side,
		heights = samples,
		size = {f32(side - 1) * abs(scale.x), span, f32(side - 1) * abs(scale.y)} / b.scale,
		position = from_unreal(prop_vec(props, "Location") + centre, b.game),
		texture = -1,
	}
	out.uscale = 1
	// the first layer: a struct of its own properties (Texture, AlphaMap, UScale...)
	if pr := prop_find(props, "Layers", 0); pr != nil && pr.type == .Struct {
		r := Reader{data = pr.data}
		layer := read_props(b.p, &r)
		if tex := prop_object(layer, "Texture"); tex != 0 do out.terrain.texture = build_texture(b, b.p, "", tex)
		out.uscale = prop_float(layer, "UScale", 1)
		if !(out.uscale > 0) do out.uscale = 1
	}
	return out, hidden, true
}

// Hand the terrains to the level once their textures are read: the picture repeats every
// UScale texture widths, as the game lays it.
@(private)
build_terrains :: proc(b: ^Build, pending: []Pending_Terrain) {
	for &pt in pending {
		t := pt.terrain
		if t.texture >= 0 {
			// shortcut: UScale taken as texture widths per repeat; VScale and the layer's turn and pan are not read
			t.tile = pt.uscale * b.sources[t.texture].size.x / b.scale / 2
		}
		append(&b.out.terrains, t)
	}
}
