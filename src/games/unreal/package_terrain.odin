// SPDX-License-Identifier: GPL-2.0-or-later
// UT2004 terrain: a TerrainInfo actor's heightmap, cut to the part the game shows and placed as an
// odinray terrain the same size and in the same place as in the game, with its texture layers laid
// and blended into one picture seen from above.
package unreal

import "core:math"
import "core:os"
import "core:strings"
import "core:thread"
import "src:levels"

// The Format of a heightmap texture: one 16-bit height a sample.
TEXF_G16 :: 10
// The largest heightmap side read. UT2004's own maps use 16 to 256.
TERRAIN_MAX_SIDE :: 1024

// The picture of a terrain's layers has this many texels to a quad, up to a largest side.
// shortcut: big maps get fewer (16 to a quad for 128 quads), blurred up close; a material of several layers would keep them sharp.
TERRAIN_QUAD_TEXELS :: 32
TERRAIN_PICTURE_MAX :: 2048

// One texture layer: the picture coordinates (in repeats) of a point of the map are its X, Y, Z
// and 1 times these.
@(private)
Terrain_Layer :: struct {
	u, v:  [4]f32,
	pic:   Picture,
	alpha: Picture,   // where the layer shows, over the whole heightmap; none: everywhere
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
read_terrain :: proc(b: ^Build, props: []Prop, name: string) -> (out: levels.Imported_Terrain, hidden: int, ok: bool) {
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

	out = levels.Imported_Terrain{
		name = strings.clone(name),
		res = side,
		heights = samples,
		size = {f32(side - 1) * abs(scale.x), span, f32(side - 1) * abs(scale.y)} / b.scale,
		position = from_unreal(prop_vec(props, "Location") + centre, b.game),
		texture = -1,
	}
	layers := read_layers(b, props, scale)
	if len(layers) == 0 do return out, hidden, true
	most := side - 1
	size := 1
	for size < min(most * TERRAIN_QUAD_TEXELS, TERRAIN_PICTURE_MAX) do size *= 2
	// the picture is square and covers the longer side of the terrain, both centred
	reach := max(out.size.x, out.size.z)
	out.tile = reach / 2
	location := prop_vec(props, "Location")
	rgba := make([]u8, size * size * 4)
	defer delete(rgba)
	texel := reach * b.scale / f32(size)   // game units
	for &l in layers do layer_shrink(&l, texel)
	bake := Terrain_Bake{
		layers = layers, rgba = rgba, size = size, heights = heights, n = n, side = side, x0 = x0, y0 = y0,
		scale = scale, location = location, spread = {reach / out.size.x, reach / out.size.z},
	}
	// a share of the rows to each core, as the renderers do
	bake.shares = clamp(os.get_processor_core_count(), 1, 16)
	threads: [16]^thread.Thread
	for k in 1 ..< bake.shares do threads[k] = thread.create_and_start_with_poly_data2(&bake, k, bake_rows)
	bake_rows(&bake, 0)
	for th, k in threads[:bake.shares] do if k > 0 {
		if th == nil {   // no thread to be had
			bake_rows(&bake, k)
			continue
		}
		thread.join(th)
		thread.destroy(th)
	}
	out.texture = levels.imported_add_texture(b.out, strings.concatenate({name, " layers"}, context.temp_allocator))
	if out.texture == len(b.sources) do append(&b.sources, Texture_Source{size = {f32(size), f32(size)}, resolved = true})
	if uri := picture_uri({w = size, h = size, rgba = rgba}); uri != "" do b.out.textures[out.texture].image_path = uri
	return out, hidden, true
}

@(private)
Terrain_Bake :: struct {
	layers:   []Terrain_Layer,
	rgba:     []u8,
	size:     int,
	heights:  []u16,
	n:        int,        // the heightmap's side
	side:     int,        // the kept part's, from sample x0, y0
	x0, y0:   int,
	scale:    [3]f32,
	location: [3]f32,
	spread:   [2]f32,     // the picture's reach over the terrain's size
	shares:   int,
}

// Fill every shares'th row of the layers' picture, from row share on.
@(private)
bake_rows :: proc(b: ^Terrain_Bake, share: int) {
	for y := share; y < b.size; y += b.shares do for x in 0 ..< b.size {
		// the heightmap sample under the texel
		sx := clamp(((f32(x) + 0.5) / f32(b.size) - 0.5) * b.spread.x + 0.5, 0, 1) * f32(b.side - 1)
		sy := clamp(((f32(y) + 0.5) / f32(b.size) - 0.5) * b.spread.y + 0.5, 0, 1) * f32(b.side - 1)
		gx := f32(b.x0) + (sx if b.scale.x > 0 else f32(b.side - 1) - sx)
		gy := f32(b.y0) + (sy if b.scale.y > 0 else f32(b.side - 1) - sy)
		h := terrain_height(b.heights, b.n, gx, gy)
		at := [4]f32{b.location.x + (gx - f32(b.n / 2)) * b.scale.x, b.location.y + (gy - f32(b.n / 2)) * b.scale.y, b.location.z + (h - 32768) * b.scale.z / 256, 1}
		// each layer over those before it, as the game draws them, taken from the top down until
		// nothing more shows; where they leave gaps, what there is stands for the whole
		c: [3]f32
		left := f32(1)
		#reverse for &l in b.layers {
			a := f32(1)
			if l.alpha.rgba != nil do a = alpha_at(&l.alpha, gx / f32(b.n) * f32(l.alpha.w), gy / f32(b.n) * f32(l.alpha.h))
			if a <= 0 do continue
			t := picture_at(&l.pic, dot4(at, l.u) * f32(l.pic.w) - 0.5, dot4(at, l.v) * f32(l.pic.h) - 0.5)
			c += t.rgb * a * left
			left *= 1 - a
			if left < 1.0 / 512 do break
		}
		cover := 1 - left
		if cover <= 0 {
			l := &b.layers[0]
			c, cover = picture_at(&l.pic, dot4(at, l.u) * f32(l.pic.w) - 0.5, dot4(at, l.v) * f32(l.pic.h) - 0.5).rgb, 1
		}
		o := (y * b.size + x) * 4
		for k in 0 ..< 3 do b.rgba[o + k] = u8(clamp(c[k] / cover + 0.5, 0, 255))
		b.rgba[o + 3] = 255
	}
}

@(private)
dot4 :: proc(a, b: [4]f32) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w }

// The height between the samples of an n x n heightmap.
@(private)
terrain_height :: proc(heights: []u16, n: int, x, y: f32) -> f32 {
	ix, iy := clamp(int(x), 0, n - 2), clamp(int(y), 0, n - 2)
	fx, fy := x - f32(ix), y - f32(iy)
	a := math.lerp(f32(heights[iy * n + ix]), f32(heights[iy * n + ix + 1]), fx)
	b := math.lerp(f32(heights[(iy + 1) * n + ix]), f32(heights[(iy + 1) * n + ix + 1]), fx)
	return math.lerp(a, b, fy)
}

// A repeating picture between its texels (whole numbers are texel middles).
@(private)
picture_at :: proc(p: ^Picture, x, y: f32) -> (c: [4]f32) {
	fx, fy := math.floor(x), math.floor(y)
	dx, dy := x - fx, y - fy
	x0, y0 := int(fx) %% p.w, int(fy) %% p.h
	x1, y1 := x0 + 1 if x0 + 1 < p.w else 0, y0 + 1 if y0 + 1 < p.h else 0
	texel :: proc(p: ^Picture, x, y: int) -> [4]f32 {
		t := p.rgba[(y * p.w + x) * 4:]
		return {f32(t[0]), f32(t[1]), f32(t[2]), f32(t[3])}
	}
	top := texel(p, x0, y0) * (1 - dx) + texel(p, x1, y0) * dx
	low := texel(p, x0, y1) * (1 - dx) + texel(p, x1, y1) * dx
	return top * (1 - dy) + low * dy
}

// How much a layer shows, 0..1, between the texels of its alpha map, held at its edges.
@(private)
alpha_at :: proc(p: ^Picture, x, y: f32) -> f32 {
	x0, y0 := clamp(int(x), 0, p.w - 1), clamp(int(y), 0, p.h - 1)
	x1, y1 := min(x0 + 1, p.w - 1), min(y0 + 1, p.h - 1)
	a, b := p.rgba[(y0 * p.w + x0) * 4 + 3], p.rgba[(y0 * p.w + x1) * 4 + 3]
	c, d := p.rgba[(y1 * p.w + x0) * 4 + 3], p.rgba[(y1 * p.w + x1) * 4 + 3]
	if a == b && b == c && c == d do return f32(a) / 255
	return math.lerp(math.lerp(f32(a), f32(b), x - f32(x0)), math.lerp(f32(c), f32(d), x - f32(x0)), y - f32(y0)) / 255
}

// Halve a layer's picture until its texels are about as big on the ground as the baked ones
// (texel game units), so it is not sampled in gaps.
@(private)
layer_shrink :: proc(l: ^Terrain_Layer, texel: f32) {
	for l.pic.w >= 2 && l.pic.h >= 2 && math.sqrt(l.u.x * l.u.x + l.u.y * l.u.y + l.u.z * l.u.z) * texel * f32(l.pic.w) > 1.5 {
		w, h := l.pic.w / 2, l.pic.h / 2
		out := make([]u8, w * h * 4, context.temp_allocator)
		for y in 0 ..< h do for x in 0 ..< w do for c in 0 ..< 4 {
			i := (2 * y * l.pic.w + 2 * x) * 4 + c
			j := i + l.pic.w * 4
			out[(y * w + x) * 4 + c] = u8((int(l.pic.rgba[i]) + int(l.pic.rgba[i + 4]) + int(l.pic.rgba[j]) + int(l.pic.rgba[j + 4]) + 2) / 4)
		}
		l.pic.w, l.pic.h, l.pic.rgba = w, h, out
	}
}

// The texture layers a TerrainInfo shows, bottom first (temp allocator).
@(private)
read_layers :: proc(b: ^Build, props: []Prop, scale: [3]f32) -> []Terrain_Layer {
	// A layer painted only to say where grass and bushes grow has a marker texture (plain red,
	// say); its alpha map is the density map of a DecoLayer.
	density := make([dynamic]int, 0, 4, context.temp_allocator)
	if pr := prop_find(props, "DecoLayers"); pr != nil {
		r := Reader{data = pr.data}
		count := r_index(&r)
		for _ in 0 ..< min(count, 64) {
			deco := read_props(b.p, &r)
			if r.bad do break
			append(&density, prop_object(deco, "DensityMap"))
		}
	}
	out := make([dynamic]Terrain_Layer, 0, 8, context.temp_allocator)
	next: for i in 0 ..< 32 {
		pr := prop_find(props, "Layers", i)
		if pr == nil || pr.type != .Struct do continue
		r := Reader{data = pr.data}
		layer := read_props(b.p, &r)
		tex, alpha := prop_object(layer, "Texture"), prop_object(layer, "AlphaMap")
		if tex == 0 || (alpha == 0 && len(out) > 0) do continue
		if alpha != 0 do for d in density do if d == alpha do continue next
		l: Terrain_Layer
		if !layer_mapping(b.p, layer, scale, &l) do continue
		ok: bool
		if l.pic, ok = texture_finder_read(b.finder, "", tex); !ok {
			b.missing += 1
			continue
		}
		if alpha != 0 {
			if q, e := finder_export(b.finder, alpha); e != nil do l.alpha, _ = read_texture(q, e)
			if l.alpha.rgba == nil && len(out) > 0 do continue
		}
		append(&out, l)
	}
	return out[:]
}

// How a layer's texture lies on the map. The game keeps it worked out in the map as TerrainMatrix
// (a row each for X, Y, Z and 1), with the scales, pans, both turns and the axis it is laid along
// in it: a texture repeats every UScale by VScale quads. A layer without one is laid from above.
@(private)
layer_mapping :: proc(p: ^Package, layer: []Prop, scale: [3]f32, l: ^Terrain_Layer) -> bool {
	if pr := prop_find(layer, "TerrainMatrix"); pr != nil {
		r := Reader{data = pr.data}
		rows := read_props(p, &r)
		for name, i in ([4]string{"XPlane", "YPlane", "ZPlane", "WPlane"}) {
			row := prop_find(rows, name)
			if row == nil do continue
			rr := Reader{data = row.data}
			plane := read_props(p, &rr)
			l.u[i], l.v[i] = prop_float(plane, "X", 0), prop_float(plane, "Y", 0)
		}
		if l.u.xyz != {} && l.v.xyz != {} do return true
	}
	us, vs := prop_float(layer, "UScale", 1), prop_float(layer, "VScale", 1)
	if us == 0 || vs == 0 do return false   // the game shows no such layer
	l.u = {1 / (us * scale.x), 0, 0, -prop_float(layer, "UPan", 0)}
	l.v = {0, 1 / (vs * scale.y), 0, -prop_float(layer, "VPan", 0)}
	return true
}
