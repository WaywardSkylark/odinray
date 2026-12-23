// SPDX-License-Identifier: GPL-2.0-or-later
// Render a level material's pattern into a small RGBA tile for the game texture writers.
package levels

import "core:fmt"
import "core:strings"
import "src:maths"
import "src:scene"

MATERIAL_TILE_SIZE :: 64
// The sides a game's textures can have, for a material with a picture on it; a plain pattern is
// always MATERIAL_TILE_SIZE.
Tile_Rule :: struct {
	max:    int,
	powers: bool,   // powers of two; else multiples of 16
	dense:  f32,    // the most texels on a unit of wall, 0 for any: Quake and Quake II cut their faces
	                // and lay their light by the texel, so a big level with finer ones is over their limits
}

// The side a picture's side gets: its own when the game takes that, else the next below. A small
// one is brought up to the size of a pattern's tile.
@(private = "file")
tile_side :: proc(side: int, rule: Tile_Rule) -> int {
	n := min(side, rule.max)
	if n <= MATERIAL_TILE_SIZE do return MATERIAL_TILE_SIZE
	if !rule.powers do return n / 16 * 16
	p := MATERIAL_TILE_SIZE
	for p * 2 <= n do p *= 2
	return p
}

// The size a game gets a picture of w x h in, on a material of that scale.
picture_tile_size :: proc(w, h: int, rule: Tile_Rule, scale: f32) -> [2]int {
	rule := rule
	if rule.dense > 0 do rule.max = int(min(f32(rule.max), rule.dense * MATERIAL_TILE_SIZE * scale))
	return {tile_side(w, rule), tile_side(h, rule)}
}

// The size of a material's texture. Whatever it is, it covers the same place on a wall.
tile_size :: proc(m: Material, rule: Tile_Rule) -> [2]int {
	if scene.picture_size == nil do return MATERIAL_TILE_SIZE
	if m.graph.out[.Colour] > 0 {
		// Its finest picture decides; one that repeats on the tile needs that much more.
		m := m
		w, h := 0, 0
		for &n in m.graph.nodes[:m.graph.count] do if n.kind == .Picture {
			times := material_texture_scale(m) / tile_scale(n.pattern)
			pw, ph := scene.picture_size(n.pattern.picture)
			w, h = max(w, int(f32(pw) * times)), max(h, int(f32(ph) * times))
		}
		return picture_tile_size(w, h, rule, material_texture_scale(m))
	}
	if m.own.name != "" || m.pattern.kind != .Picture do return MATERIAL_TILE_SIZE
	w, h := scene.picture_size(m.pattern.picture)
	return picture_tile_size(w, h, rule, tile_scale(m.pattern))
}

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

// Render one tile as row-major top-first sRGB RGBA (alpha 255); caller deletes the slice.
// The tile samples a 2*scale odinray slice of shape-local x/z, centered on the pattern origin:
// Checker, Stripes and Zigzag are periodic over this span. Noise is 3D, so it uses the horizontal
// y = 0 slice; Terrain depends on per-position height and world slope, so it uses a vertical
// x/height slice with a steep normal to still show its rock-to-snow colouring.
render_material_tile :: proc(m: Material, size: [2]int) -> []u8 {
	w, h := max(size.x, 1), max(size.y, 1)
	out := make([]u8, w * h * 4)
	if m.graph.out[.Colour] > 0 {
		graph_tile(m, w, h, out)
		return out
	}
	if m.pattern.kind == .None {
		r := u8(maths.to_srgb8(m.color.x))
		g := u8(maths.to_srgb8(m.color.y))
		b := u8(maths.to_srgb8(m.color.z))
		for i in 0 ..< w * h {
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
		picture_tile(m, w, h, span, out)
		return out
	}
	for y in 0 ..< h {
		v := (f32(y) + 0.5) / f32(h)
		for x in 0 ..< w {
			u := (f32(x) + 0.5) / f32(w)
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
			i := (y * w + x) * 4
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
picture_tile :: proc(m: Material, w, h: int, span: f32, out: []u8) {
	pw, ph: int
	if scene.picture_size != nil do pw, ph = scene.picture_size(m.pattern.picture)
	// shortcut: 16 samples a side reach every pixel of a picture up to 32 tiles wide (2048 for 64);
	// past that some are passed over. More samples if a level is ever made from bigger ones.
	kx, ky := clamp((pw + 2 * w - 1) / (2 * w), 1, 16), clamp((ph + 2 * h - 1) / (2 * h), 1, 16)
	for y in 0 ..< h do for x in 0 ..< w {
		sum: scene.Vec3
		for sy in 0 ..< ky do for sx in 0 ..< kx {
			u := (f32(x) + (f32(sx) + 0.5) / f32(kx)) / f32(w)
			v := (f32(y) + (f32(sy) + 0.5) / f32(ky)) / f32(h)
			sum += scene.pattern_color(m.color, m.pattern, {(u - 0.5) * span, 0, (v - 0.5) * span}, {0, 1, 0})
		}
		c := sum / f32(kx * ky)
		if m.model do c *= m.color
		i := (y * w + x) * 4
		out[i], out[i + 1], out[i + 2], out[i + 3] = u8(maths.to_srgb8(c.x)), u8(maths.to_srgb8(c.y)), u8(maths.to_srgb8(c.z)), 255
	}
}

// A material's nodes at a place on its tile, 0 to 1 across and down: a floor seen from above.
@(private = "file")
tile_surface :: proc(m: ^scene.Material, u, v, span: f32) -> scene.Surface {
	return scene.material_surface(m, {(u - 0.5) * span, 0, (v - 0.5) * span}, {0, 1, 0})
}

@(private = "file")
graph_tile :: proc(m: Material, w, h: int, out: []u8) {
	made := scene.Material{color = m.color, pattern = m.pattern, graph = m.graph}
	span := MATERIAL_TILE_SPAN_CELLS * material_texture_scale(m)
	SIDE := 4 if max(w, h) <= MATERIAL_TILE_SIZE else 2   // samples a side, so finer pictures are averaged
	for y in 0 ..< h do for x in 0 ..< w {
		sum: scene.Vec3
		for k in 0 ..< SIDE * SIDE {
			u, v := (f32(x) + (f32(k % SIDE) + 0.5) / f32(SIDE)) / f32(w), (f32(y) + (f32(k / SIDE) + 0.5) / f32(SIDE)) / f32(h)
			sum += tile_surface(&made, u, v, span).color
		}
		c := sum / f32(SIDE * SIDE)
		i := (y * w + x) * 4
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
graph_note :: proc(lvl: ^Level, rule: Tile_Rule, allocator := context.allocator) -> string {
	count := 0
	size: [2]int   // the biggest
	fed: bit_set[scene.Graph_Out]
	for m in lvl.materials do if m.graph.count > 0 {
		count += 1
		if now := tile_size(m, rule); now.x * now.y > size.x * size.y do size = now
		for from, out in m.graph.out do if from > 0 do fed += {out}
	}
	if count == 0 || fed == {} do return ""
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "%d material%s of nodes", count, "" if count == 1 else "s")
	if .Colour in fed do fmt.sbprintf(&b, ": the colour became a picture%s %d x %d", " of" if count == 1 else ", at most", size.x, size.y)
	if fed & {.Metal, .Glow} != {} do strings.write_string(&b, "; metal and glow are the same all over")
	if fed & {.Bumps, .Roughness} != {} do strings.write_string(&b, "; bumps and roughness are left out")
	return strings.to_string(b)
}

// A line for the export's message when pictures were scaled down, or "".
picture_note :: proc(lvl: ^Level, rule: Tile_Rule, allocator := context.allocator) -> string {
	count := 0
	size: [2]int   // the biggest
	for m in lvl.materials do if m.pattern.kind == .Picture && scene.picture_size != nil {
		w, h := scene.picture_size(m.pattern.picture)
		now := tile_size(m, rule)
		if w <= now.x && h <= now.y do continue
		count += 1
		if now.x * now.y > size.x * size.y do size = now
	}
	if count == 0 do return ""
	return fmt.aprintf("%d picture%s scaled down to %d x %d%s", count, "" if count == 1 else "s", size.x, size.y, "" if count == 1 else " at most", allocator = allocator)
}
