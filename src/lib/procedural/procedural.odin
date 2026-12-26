// SPDX-License-Identifier: GPL-2.0-or-later
// Values that look random and are the same every time and on every computer: smooth noise, and one
// number from another. Nothing is allocated and nothing is kept.
//
// Limit: noise repeats after 2^32 grid steps along x or y.
//
//	height := procedural.noise2(x * 4, z * 4, seed)
//	size := 1 + procedural.random_at(f64(i))
package procedural

import "core:math"

@(private)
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

@(private)
fade :: proc(t: f64) -> f64 {
	return t * t * t * (t * (t * 6 - 15) + 10)
}

// Smooth noise from 0 to 1 at a point, 0 where a number is not finite. Whole numbers are the grid it is made on.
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

// The same along a line.
noise1 :: proc(x, seed: f64) -> f64 {
	return noise2(x, 0, seed)
}

@(private)
is_finite_f64 :: #force_inline proc(x: f64) -> bool {
	return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(private)
// JS ToInt32 for a double (used by the noise hash).
js_to_i32 :: proc(v: f64) -> i32 {
	if !is_finite_f64(v) {
		return 0
	}
	t := math.trunc(v)
	m := math.mod(t, 4294967296.0)
	if m < 0 {
		m += 4294967296.0
	}
	u := u32(m)
	return i32(u)
}
