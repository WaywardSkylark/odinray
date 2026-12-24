// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:slice"
import shapewindow "src:shapenodes/window"

// What a frame said, and whether the picture became another one or wants to without any input.
Shape_Frame :: struct {
	quit, redraw: bool,
}

shape_frame :: proc(s: ^shapewindow.State, input: shapewindow.Input, fb: []u32, w, h: int, now: f32) -> (r: Shape_Frame) {
	before := slice.clone(fb)
	defer delete(before)
	r.quit = shapewindow.frame(s, input, fb, w, h, now)
	r.redraw = shapewindow.needs_redraw(s) || !slice.equal(before, fb)
	return
}

// The window with an empty sheet in place of the example.
shape_empty_state :: proc() -> shapewindow.State {
	s := shapewindow.state_init()
	shapewindow.start_graph(&s, false)
	return s
}
