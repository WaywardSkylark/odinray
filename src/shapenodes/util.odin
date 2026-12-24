// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:math"

// JS Math.round: floor(x + 0.5), passing non-finite values through.
js_round :: #force_inline proc(x: f64) -> f64 {
	if !is_finite_f64(x) {
		return x
	}
	return math.floor(x + 0.5)
}

is_finite_f64 :: #force_inline proc(x: f64) -> bool {
	return !math.is_nan(x) && !math.is_inf(x, 0)
}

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

js_min2 :: proc(a, b: f64) -> f64 {
	if math.is_nan(a) || math.is_nan(b) {
		return math.nan_f64()
	}
	if a < b {
		return a
	}
	if b < a {
		return b
	}
	// Handle signed zero like Math.min(-0, +0) => -0.
	if a == 0 && b == 0 {
		if math.sign_bit(a) || math.sign_bit(b) {
			return -0.0
		}
		return 0.0
	}
	return a
}

js_max2 :: proc(a, b: f64) -> f64 {
	if math.is_nan(a) || math.is_nan(b) {
		return math.nan_f64()
	}
	if a > b {
		return a
	}
	if b > a {
		return b
	}
	// Handle signed zero like Math.max(-0, +0) => +0.
	if a == 0 && b == 0 {
		if !math.sign_bit(a) || !math.sign_bit(b) {
			return 0.0
		}
		return -0.0
	}
	return a
}

// Free an owned string if it has storage.
free_owned_string :: proc(s: string) {
	if len(s) > 0 {
		delete(s)
	}
}
