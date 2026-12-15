// SPDX-License-Identifier: GPL-2.0-or-later
// Deterministic value-noise terrain heights.  Heights are row major: z rows, x columns, y up.
package terrain

import "core:math"

// Returns res*res heights in 0..1.  The border rows/columns are exactly zero after the falloff.
generate :: proc(res: int, seed: u64, roughness: f32, allocator := context.allocator) -> []f32 {
	if res < 1 do return {}
	out := make([]f32, res * res, allocator)
	if res == 1 {
		return out
	}
	persistence := clamp(roughness, 0.05, 0.95)
	raw := make([]f32, res * res, context.temp_allocator)
	lo := f32(1e30)
	hi := f32(-1e30)
	for z in 0 ..< res {
		nz := f32(z) / f32(res - 1)
		for x in 0 ..< res {
			nx := f32(x) / f32(res - 1)
			amplitude := f32(1)
			frequency := f32(2.5)
			total := f32(0)
			normalizer := f32(0)
			for octave in 0 ..< 5 {
				v := value_noise(nx * frequency, nz * frequency, seed + u64(octave) * 0x9E3779B97F4A7C15)
				total += v * amplitude
				normalizer += amplitude
				amplitude *= persistence
				frequency *= 2
			}
			h := total / normalizer
			// Flatten the low land into broad valleys; the top stays untouched.
			if h < 0.30 {
				v := h / 0.30
				h = 0.30 * v * v * (3 - 2 * v)
			}
			// A round island: fall to exactly zero before any square edge is reached.
			rx := (f32(x) / f32(res - 1) - 0.5) * 2
			rz := (f32(z) / f32(res - 1) - 0.5) * 2
			radius := math.sqrt(rx * rx + rz * rz)
			tf := clamp((radius - 0.55) / 0.45, 0, 1)
			h *= 1 - tf * tf * (3 - 2 * tf)
			raw[z * res + x] = h
			lo = min(lo, h)
			hi = max(hi, h)
		}
	}
	span := hi - lo
	if span <= 1e-12 {
		return out
	}
	for h, i in raw {
		out[i] = clamp((h - lo) / span, 0, 1)
	}
	return out
}

hash2 :: proc(x: i64, y: i64, seed: u64) -> u32 {
	h := seed ~ (u64(x) * 0x9E3779B97F4A7C15) ~ (u64(y) * 0xC2B2AE3D27D4EB4F)
	h ~= h >> 30
	h *= 0xBF58476D1CE4E5B9
	h ~= h >> 27
	h *= 0x94D049BB133111EB
	h ~= h >> 31
	return u32(h >> 32)
}

value_noise :: proc(x, y: f32, seed: u64) -> f32 {
	x0 := i64(math.floor(x))
	y0 := i64(math.floor(y))
	tx := x - f32(x0)
	ty := y - f32(y0)
	sx := tx * tx * tx * (tx * (tx * 6 - 15) + 10)
	sy := ty * ty * ty * (ty * (ty * 6 - 15) + 10)
	v00 := f32(hash2(x0, y0, seed)) / f32(0xFFFFFFFF)
	v10 := f32(hash2(x0 + 1, y0, seed)) / f32(0xFFFFFFFF)
	v01 := f32(hash2(x0, y0 + 1, seed)) / f32(0xFFFFFFFF)
	v11 := f32(hash2(x0 + 1, y0 + 1, seed)) / f32(0xFFFFFFFF)
	a := v00 + (v10 - v00) * sx
	b := v01 + (v11 - v01) * sx
	return a + (b - a) * sy
}
