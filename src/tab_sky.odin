// SPDX-License-Identifier: GPL-2.0-or-later
// The Sky tab: sun, haze and render quality. Files and level export live in the File menu and Level tab.
package main

import "src:scene"
import "src:trace"
import "src:ui"
import "src:panellayout"

sky_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	k := s.sky
	k.sun_disc = ui.toggle(c, 70, X, CY, W, 16, "Sun disc", k.sun_disc)
	k.sun_glow = ui.slider(c, 71, X, CY + 17, W, 16, "Glow", k.sun_glow, 0, 1)
	k.horizon_glow = ui.slider(c, 72, X, CY + 34, W, 16, "Horiz", k.horizon_glow, 0, 1)
	k.haze = ui.slider(c, 73, X, CY + 51, W, 16, "Haze", k.haze, 0, 0.1)
	ui.label(c, X, CY + 72, "Render quality: pick", true)
	ui.label(c, X, CY + 82, "it in the tray below", true)
	scene.set_sky(s, history, k, dragging = c.pointer.down && !c.pointer.pressed)   // one drag, one undo step
	ui.tooltip(c, X, CY, W, 16, "Show the sun as a disc in the sky")
	ui.tooltip(c, X, CY + 51, W, 16, "Fade far things into the sky")
	return selected
}
