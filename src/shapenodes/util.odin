// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:math"
import "core:strings"
import "src:lib/formula"

js_round :: formula.js_round
js_min2 :: formula.js_min2
js_max2 :: formula.js_max2

is_finite_f64 :: #force_inline proc(x: f64) -> bool {
	return !math.is_nan(x) && !math.is_inf(x, 0)
}

// Free an owned string if it has storage.
free_owned_string :: proc(s: string) {
	if len(s) > 0 {
		delete(s)
	}
}

// The text of a builder in memory of its own; frees the builder.
builder_finish :: proc(sb: ^strings.Builder) -> string {
	defer delete(sb.buf)
	return strings.clone(strings.to_string(sb^))
}
