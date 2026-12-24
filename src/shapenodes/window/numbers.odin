// SPDX-License-Identifier: GPL-2.0-or-later
// The program's number controls work in f32 and a graph in f64: a value that was not touched stays exactly as it was.
package shapewindow

import "core:fmt"
import "core:math"
import "core:strconv"
import "src:ui"

NUMBER_LIMIT :: 1.0e9

@(private)
shown_number :: proc(v: f64) -> f32 {
	return f32(clamp(v, -NUMBER_LIMIT, NUMBER_LIMIT))
}

// 0.1 typed is 0.1, and not the nearest f32 written out in full.
@(private)
exact_number :: proc(v: f32) -> f64 {
	out, ok := strconv.parse_f64(fmt.tprintf("%.7g", v))
	return out if ok else f64(v)
}

number_slider :: proc(c: ^ui.Context, id, x, y, w, h: int, name: string, value, min_v, max_v, step: f64, clip: ^ui.Rect = nil) -> f64 {
	shown := shown_number(value)
	got := ui.slider(c, id, x, y, w, h, name, shown, shown_number(min_v), shown_number(max_v), clip)
	if got == shown do return value
	out := exact_number(got)
	if step > 0 do out = exact_number(f32(min_v + math.round((out - min_v) / step) * step))
	return clamp(out, min_v, max_v)
}

// parts: a drag lands on whole 1/parts; a typed number is taken as it is.
number_drag :: proc(c: ^ui.Context, id, x, y, w, h: int, name: string, value, min_v, max_v, per_pixel: f64, clip: ^ui.Rect = nil, parts := 0.0) -> f64 {
	shown := shown_number(value)
	got := ui.drag_number(c, id, x, y, w, h, name, shown, f32(min_v), f32(max_v), f32(per_pixel), clip)
	if got == shown do return value
	out := exact_number(got)
	if parts > 0 && c.active == id && c.pointer.down do out = math.round(out * parts) / parts
	return clamp(out, min_v, max_v)
}
