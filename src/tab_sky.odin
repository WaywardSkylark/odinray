// SPDX-License-Identifier: GPL-2.0-or-later
// The Sky tab: sun, haze and render quality. Files and level export live in the File menu and Level tab.
package main

import "src:scene"
import "src:trace"
import "src:ui"

sky_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: PANEL_X
	W :: PANEL_W - 2 * X
	k := s.sky
	k.sun_disc = ui.toggle(c, 70, X, 138, W, 16, "Sun disc", k.sun_disc)
	k.sun_glow = ui.slider(c, 71, X, 155, W, 16, "Glow", k.sun_glow, 0, 1)
	k.horizon_glow = ui.slider(c, 72, X, 172, W, 16, "Horiz", k.horizon_glow, 0, 1)
	k.haze = ui.slider(c, 73, X, 189, W, 16, "Haze", k.haze, 0, 0.1)
	scene.set_sky(s, history, k, dragging = c.pointer.down && !c.pointer.pressed)   // one drag, one undo step
	ui.tooltip(c, X, 138, W, 16, "Show the sun as a disc in the sky")
	ui.tooltip(c, X, 189, W, 16, "Fade far things into the sky")
	ui.label(c, X, 207, "Render quality")
	quality = trace.Quality(ui.tabs(c, 74, X, 217, W, {"Draft", "Normal", "Fine"}, int(quality)))
	ui.tooltip(c, X, 217, W, 18, "Draft: fast. Fine: slow, cleaner")
	return selected
}
