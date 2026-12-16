// SPDX-License-Identifier: GPL-2.0-or-later
// Render a level material's pattern into a small RGBA tile for the game texture writers.
package levels

import "src:maths"
import "src:scene"

MATERIAL_TILE_SIZE :: 64
MATERIAL_TILE_SPAN_CELLS :: f32(2)   // tile covers two pattern cells in each axis

// Effective pattern scale in odinray units, matching the renderers' fallback for scale <= 0.
tile_scale :: proc(p: scene.Pattern) -> f32 {
	return p.scale if p.scale > 0 else 1
}

// Map face projection scale for a patterned material; flat materials keep the default 1.
material_texture_scale :: proc(m: Material) -> f32 {
	if m.pattern.kind == .None do return 1
	return tile_scale(m.pattern)
}

// Half a 64 px tile in texels: centers the pattern origin at world zero on map faces.
material_texture_shift :: proc(m: Material) -> f32 {
	if m.pattern.kind == .None do return 0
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
