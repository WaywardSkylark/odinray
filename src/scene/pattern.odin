// SPDX-License-Identifier: GPL-2.0-or-later
// Shared procedural material pattern evaluation, used by both renderers and level texture export.
package scene

import "core:math"

// Evaluate one material pattern at a shape-local point and world-space normal.
pattern_color :: proc(base: Vec3, p: Pattern, local, normal: Vec3) -> Vec3 {
	if p.kind == .None do return base
	scale := p.scale if p.scale > 0 else 1
	switch p.kind {
	case .Checker:
		i := int(math.floor(local.x / scale)) + int(math.floor(local.y / scale)) + int(math.floor(local.z / scale))
		return p.color_b if i & 1 != 0 else base
	case .Stripes:
		return p.color_b if int(math.floor(local.x / scale)) & 1 != 0 else base
	case .Noise:
		return base + (p.color_b - base) * pattern_value_noise3(local / scale)
	case .Zigzag:
		x := local.x / scale
		v := local.z / scale + abs((x - math.floor(x)) * 2 - 1)
		return p.color_b if int(math.floor(v)) & 1 != 0 else base
	case .Terrain:
		high := p.high if p.high > p.low else p.low + 1
		height := clamp((local.y - p.low) / (high - p.low), 0, 1)
		slope := clamp((1 - abs(normal.y) - p.slope) * 4, 0, 1)
		c := base + (p.color_b - base) * slope
		return c + (p.color_c - c) * height
	case .Picture:
		if picture_sampler != nil && p.picture != 0 {
			if c, ok := picture_sampler(p.picture, picture_uv(local, Vec3{0, 1, 0} if p.from_above else normal, scale)); ok do return c
		}
	case .None:
	}
	return base
}

@(private)
pattern_hash3 :: proc(x, y, z: int) -> u32 {
	h := u64(x + 4096) * 0x9E3779B97F4A7C15 ~ u64(y + 4096) * 0xC2B2AE3D27D4EB4F ~ u64(z + 4096)
	h ~= h >> 30; h *= 0xBF58476D1CE4E5B9; h ~= h >> 27; h *= 0x94D049BB133111EB; h ~= h >> 31
	return u32(h >> 32)
}

@(private)
pattern_value_noise3 :: proc(p: Vec3) -> f32 {
	x := math.floor(p.x); y := math.floor(p.y); z := math.floor(p.z)
	fx := p.x - x; fy := p.y - y; fz := p.z - z
	ix, iy, iz := int(x), int(y), int(z)
	u := fx * fx * (3 - 2 * fx); v := fy * fy * (3 - 2 * fy); w := fz * fz * (3 - 2 * fz)
	c000 := f32(pattern_hash3(ix, iy, iz) & 0xffffff) / f32(0xffffff)
	c100 := f32(pattern_hash3(ix + 1, iy, iz) & 0xffffff) / f32(0xffffff)
	c010 := f32(pattern_hash3(ix, iy + 1, iz) & 0xffffff) / f32(0xffffff)
	c110 := f32(pattern_hash3(ix + 1, iy + 1, iz) & 0xffffff) / f32(0xffffff)
	c001 := f32(pattern_hash3(ix, iy, iz + 1) & 0xffffff) / f32(0xffffff)
	c101 := f32(pattern_hash3(ix + 1, iy, iz + 1) & 0xffffff) / f32(0xffffff)
	c011 := f32(pattern_hash3(ix, iy + 1, iz + 1) & 0xffffff) / f32(0xffffff)
	c111 := f32(pattern_hash3(ix + 1, iy + 1, iz + 1) & 0xffffff) / f32(0xffffff)
	x00 := c000 + (c100 - c000) * u; x10 := c010 + (c110 - c010) * u
	x01 := c001 + (c101 - c001) * u; x11 := c011 + (c111 - c011) * u
	y0 := x00 + (x10 - x00) * v; y1 := x01 + (x11 - x01) * v
	return y0 + (y1 - y0) * w
}
