// SPDX-License-Identifier: GPL-2.0-or-later
// Tidy snapping for edit-mode drags.  A step is one tenth of the shape's size rounded to a
// familiar number, and a move is snapped component-wise while an axis lock keeps its axis.
package snapping

import "core:math"
import "core:fmt"

TIDY :: [9]f32{0.01, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10}

snap_step :: proc(size: f32) -> f32 {
	target := abs(size) * 0.1
	if target <= 0 do return TIDY[0]
	best := TIDY[0]
	best_diff := abs(best - target)
	tidies := TIDY
	for i in 1 ..< len(tidies) {
		d := abs(tidies[i] - target)
		if d < best_diff {
			best, best_diff = tidies[i], d
		}
	}
	return best
}

snap_move :: proc(delta: [3]f32, step: f32, axis: int) -> [3]f32 {
	out := delta
	if step <= 0 do return out
	for i in 0 ..< 3 {
		if axis != 0 && axis != i + 1 {
			out[i] = 0
			continue
		}
		out[i] = math.floor(delta[i] / step + 0.5) * step
	}
	return out
}

// Status-line wording for a drag, kept here so the exact format is testable.
format_move :: proc(buf: []u8, move: [3]f32) -> string {
	return fmt.bprintf(buf, "moved %.3g, %.3g, %.3g", move.x, move.y, move.z)
}
