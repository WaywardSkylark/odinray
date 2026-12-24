// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:math"

mix_hash :: proc(ix, iy, seed: f64) -> f64 {
	// Math.imul semantics with 32-bit wrapping arithmetic.
	h := u32(js_to_i32(ix)) * u32(0x27d4eb2d)
	h ~= u32(js_to_i32(iy)) * u32(0x165667b1)
	seed_int := math.floor(seed)
	seed_frac := math.floor((seed - seed_int) * 16777216.0)
	h ~= u32(js_to_i32(seed_int)) * u32(0x9e3779b1)
	h ~= u32(js_to_i32(seed_frac)) * u32(0x85ebca6b)
	h = (h ~ (h >> 15)) * u32(0x85ebca6b)
	h = (h ~ (h >> 13)) * u32(0xc2b2ae35)
	h ~= h >> 16
	return f64(h) / 4294967296.0
}

fade :: proc(t: f64) -> f64 {
	return t * t * t * (t * (t * 6 - 15) + 10)
}

noise2 :: proc(x, y, seed: f64) -> f64 {
	if !is_finite_f64(x) || !is_finite_f64(y) || !is_finite_f64(seed) {
		return 0
	}
	x0 := math.floor(x)
	y0 := math.floor(y)
	fx := fade(x - x0)
	fy := fade(y - y0)

	v00 := mix_hash(x0, y0, seed)
	v10 := mix_hash(x0 + 1, y0, seed)
	v01 := mix_hash(x0, y0 + 1, seed)
	v11 := mix_hash(x0 + 1, y0 + 1, seed)

	top := v00 + (v10 - v00) * fx
	bottom := v01 + (v11 - v01) * fx
	value := top + (bottom - top) * fy
	if value < 0 {
		return 0
	}
	if value > 1 {
		return 1
	}
	return value
}

// An even value from 0 up to 1 for each number: near numbers give unrelated values, the same one
// always the same.
random_at :: proc(n: f64) -> f64 {
	return mix_hash(17, 59, n) if is_finite_f64(n) else 0
}

noise1 :: proc(x, seed: f64) -> f64 {
	return noise2(x, 0, seed)
}
