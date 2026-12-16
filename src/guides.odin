// SPDX-License-Identifier: GPL-2.0-or-later
// A small axes marker in the viewport's corner: which way X, Y and Z point from this view.
package main

import "core:math"
import "src:scene"
import "src:ui"

// Each axis gets its colour and its letter, so the marker reads without colour too.
draw_axes_marker :: proc(screen: []u32, w, h: int, c: scene.Camera) {
	view := scene.camera_view(c)
	cx, cy := w - 34, h - ui.GLYPH_H - 40
	L :: 20
	axes := [3]struct { dir: [4]f32, color: u32, name: string }{
		{{1, 0, 0, 0}, 0xE04040, "X"},
		{{0, 1, 0, 0}, 0x40B040, "Y"},
		{{0, 0, 1, 0}, 0x4070E0, "Z"},
	}
	for a in axes {
		v := view * a.dir   // direction only: the camera's turn, not its place
		ex := cx + int(math.round(v.x * L))
		ey := cy - int(math.round(v.y * L))
		steps := max(abs(ex - cx), abs(ey - cy), 1)
		for k in 0 ..= steps {
			x := cx + (ex - cx) * k / steps
			y := cy + (ey - cy) * k / steps
			ui.fill_rect(screen, w, h, x, y, 2, 2, a.color)
		}
		ui.draw_text(screen, w, h, ex + (3 if v.x >= 0 else -9), ey - (12 if v.y >= 0 else -2), a.name, a.color)
	}
}
