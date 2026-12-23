// SPDX-License-Identifier: GPL-2.0-or-later
// Render a level material's pattern into a small RGBA tile for the game texture writers.
package levels

import "core:fmt"
import "core:strings"
import "src:maths"
import "src:scene"

MATERIAL_TILE_SIZE :: 64
MATERIAL_TILE_SPAN_CELLS :: f32(2)   // tile covers two pattern cells in each axis

// Effective pattern scale in odinray units, matching the renderers' fallback for scale <= 0.
tile_scale :: proc(p: scene.Pattern) -> f32 {
	return p.scale if p.scale > 0 else 1
}

// Whether a material needs a picture in a game, not just a colour.
patterned :: proc(m: Material) -> bool {
	return m.pattern.kind != .None || m.graph.out[.Colour] > 0 || m.own.name != ""
}

// Map face projection scale for a patterned material; flat materials keep the default 1.
// Nodes get the scale of their largest pattern, so that one is whole.
// shortcut: a smaller one whose size doesn't divide it has a seam at the tile's edge; a tile as big
// as their common multiple if anyone needs it.
material_texture_scale :: proc(m: Material) -> f32 {
	if m.own.name != "" do return m.own.scale
	if m.graph.out[.Colour] > 0 {
		m := m
		scale := f32(0)
		for &n in m.graph.nodes[:m.graph.count] {
			if (n.kind == .Picture || n.kind == .Pattern) && n.pattern.kind != .Terrain do scale = max(scale, tile_scale(n.pattern))
		}
		return scale if scale > 0 else 1
	}
	if m.pattern.kind == .None do return 1
	return tile_scale(m.pattern)
}

// Half a 64 px tile in texels: centers the pattern origin at world zero on map faces.
material_texture_shift :: proc(m: Material) -> f32 {
	if !patterned(m) do return 0
	return f32(MATERIAL_TILE_SIZE) * 0.5
}

// Render one tile as row-major top-first sRGB RGBA (alpha 255); caller deletes the slice.
// The tile samples a 2*scale odinray slice of shape-local x/z, centered on the pattern origin:
// Checker, Stripes and Zigzag are periodic over this span. Noise is 3D, so it uses the horizontal
// y = 0 slice; Terrain depends on per-position height and world slope, so it uses a vertical
// x/height slice with a steep normal to still show its rock-to-snow colouring.
render_material_tile :: proc(m: Material, size: int) -> []u8 {
	n := max(size, 1)
	out := make([]u8, n * n * 4)
	if m.graph.out[.Colour] > 0 {
		graph_tile(m, n, out)
		return out
	}
	if m.pattern.kind == .None {
		r := u8(maths.to_srgb8(m.color.x))
		g := u8(maths.to_srgb8(m.color.y))
		b := u8(maths.to_srgb8(m.color.z))
		for i in 0 ..< n * n {
			out[i * 4 + 0] = r
			out[i * 4 + 1] = g
			out[i * 4 + 2] = b
			out[i * 4 + 3] = 255
		}
		return out
	}
	p := m.pattern
	scale := tile_scale(p)
	span := MATERIAL_TILE_SPAN_CELLS * scale
	if p.kind == .Picture {
		picture_tile(m, n, span, out)
		return out
	}
	for y in 0 ..< n {
		v := (f32(y) + 0.5) / f32(n)
		for x in 0 ..< n {
			u := (f32(x) + 0.5) / f32(n)
			local, normal: scene.Vec3
			if p.kind == .Terrain {
				high := p.high if p.high > p.low else p.low + 1
				local = {(u - 0.5) * span, p.low + v * (high - p.low), 0}
				normal = {0, 0, 1}
			} else {
				local = {(u - 0.5) * span, 0, (v - 0.5) * span}
				normal = {0, 1, 0}
			}
			c := scene.pattern_color(m.color, p, local, normal)
			i := (y * n + x) * 4
			out[i + 0] = u8(maths.to_srgb8(c.x))
			out[i + 1] = u8(maths.to_srgb8(c.y))
			out[i + 2] = u8(maths.to_srgb8(c.z))
			out[i + 3] = 255
		}
	}
	return out
}

// The tile of a material with a picture: the whole picture. A bigger one is scaled down, each pixel
// the mean of what it covers (a sample reads up to 2 x 2 of the picture's pixels).
@(private)
picture_tile :: proc(m: Material, n: int, span: f32, out: []u8) {
	w, h: int
	if scene.picture_size != nil do w, h = scene.picture_size(m.pattern.picture)
	// shortcut: 16 samples a side reach every pixel of a picture up to 32 tiles wide (2048 for 64);
	// past that some are passed over. More samples if a level is ever made from bigger ones.
	kx, ky := clamp((w + 2 * n - 1) / (2 * n), 1, 16), clamp((h + 2 * n - 1) / (2 * n), 1, 16)
	for y in 0 ..< n do for x in 0 ..< n {
		sum: scene.Vec3
		for sy in 0 ..< ky do for sx in 0 ..< kx {
			u := (f32(x) + (f32(sx) + 0.5) / f32(kx)) / f32(n)
			v := (f32(y) + (f32(sy) + 0.5) / f32(ky)) / f32(n)
			sum += scene.pattern_color(m.color, m.pattern, {(u - 0.5) * span, 0, (v - 0.5) * span}, {0, 1, 0})
		}
		c := sum / f32(kx * ky)
		i := (y * n + x) * 4
		out[i], out[i + 1], out[i + 2], out[i + 3] = u8(maths.to_srgb8(c.x)), u8(maths.to_srgb8(c.y)), u8(maths.to_srgb8(c.z)), 255
	}
}

// A material's nodes at a place on its tile, 0 to 1 across and down: a floor seen from above.
@(private = "file")
tile_surface :: proc(m: ^scene.Material, u, v, span: f32) -> scene.Surface {
	return scene.material_surface(m, {(u - 0.5) * span, 0, (v - 0.5) * span}, {0, 1, 0})
}

@(private = "file")
graph_tile :: proc(m: Material, n: int, out: []u8) {
	made := scene.Material{color = m.color, pattern = m.pattern, graph = m.graph}
	span := MATERIAL_TILE_SPAN_CELLS * material_texture_scale(m)
	SIDE :: 4   // samples a side, so finer pictures are averaged
	for y in 0 ..< n do for x in 0 ..< n {
		sum: scene.Vec3
		for k in 0 ..< SIDE * SIDE {
			u, v := (f32(x) + (f32(k % SIDE) + 0.5) / SIDE) / f32(n), (f32(y) + (f32(k / SIDE) + 0.5) / SIDE) / f32(n)
			sum += tile_surface(&made, u, v, span).color
		}
		c := sum / (SIDE * SIDE)
		i := (y * n + x) * 4
		out[i], out[i + 1], out[i + 2], out[i + 3] = u8(maths.to_srgb8(c.x)), u8(maths.to_srgb8(c.y)), u8(maths.to_srgb8(c.z)), 255
	}
}

// Sets a level material's colour and metal to the averages of what its nodes make, as a game has one
// of each. Returns the average glow. `m` is the scene's material.
@(private)
graph_average :: proc(out: ^Material, m: scene.Material) -> (glow: scene.Vec3) {
	m := m
	color: scene.Vec3
	metal: f32
	SIDE :: 32
	span := MATERIAL_TILE_SPAN_CELLS * material_texture_scale(out^)
	for k in 0 ..< SIDE * SIDE {
		s := tile_surface(&m, (f32(k % SIDE) + 0.5) / SIDE, (f32(k / SIDE) + 0.5) / SIDE, span)
		color += s.color
		metal += s.metal
		glow += s.glow
	}
	if m.graph.out[.Colour] > 0 do out.color = color / (SIDE * SIDE)
	out.metal = metal / (SIDE * SIDE)
	return glow / (SIDE * SIDE)
}

// A line for the export's message about materials made of nodes, or "".
graph_note :: proc(lvl: ^Level, allocator := context.allocator) -> string {
	count := 0
	fed: bit_set[scene.Graph_Out]
	for m in lvl.materials do if m.graph.count > 0 {
		count += 1
		for from, out in m.graph.out do if from > 0 do fed += {out}
	}
	if count == 0 || fed == {} do return ""
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "%d material%s of nodes", count, "" if count == 1 else "s")
	if .Colour in fed do fmt.sbprintf(&b, ": the colour became a %d x %d picture", MATERIAL_TILE_SIZE, MATERIAL_TILE_SIZE)
	if fed & {.Metal, .Glow} != {} do strings.write_string(&b, "; metal and glow are the same all over")
	if fed & {.Bumps, .Roughness} != {} do strings.write_string(&b, "; bumps and roughness are left out")
	return strings.to_string(b)
}

// Whether picture `id` is bigger than the tile a game gets of it.
picture_shrinks :: proc(id: u32) -> bool {
	if scene.picture_size == nil do return false
	w, h := scene.picture_size(id)
	return max(w, h) > MATERIAL_TILE_SIZE
}

// A line for the export's message when pictures were scaled down, or "".
picture_note :: proc(lvl: ^Level, allocator := context.allocator) -> string {
	count := 0
	for m in lvl.materials do if m.pattern.kind == .Picture && picture_shrinks(m.pattern.picture) do count += 1
	if count == 0 do return ""
	return fmt.aprintf("%d picture%s scaled down to %d x %d", count, "" if count == 1 else "s", MATERIAL_TILE_SIZE, MATERIAL_TILE_SIZE, allocator = allocator)
}
