// SPDX-License-Identifier: GPL-2.0-or-later
// The Sky tab: sky colours, sun and haze, model import path, and level export.
package main

import "src:scene"
import "src:trace"
import "src:ui"

sky_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: PANEL_X
	W :: PANEL_W - 2 * X
	k := s.sky
	k.sun_disc = ui.toggle(c, 70, X, 138, W, 18, "Sun disc", k.sun_disc)
	k.sun_glow = ui.slider(c, 71, X, 158, W, 18, "Glow", k.sun_glow, 0, 1)
	k.horizon_glow = ui.slider(c, 72, X, 178, W, 18, "Horiz", k.horizon_glow, 0, 1)
	k.haze = ui.slider(c, 73, X, 198, W, 18, "Haze", k.haze, 0, 0.1)
	scene.set_sky(s, history, k, dragging = c.pointer.down && !c.pointer.pressed)   // one drag, one undo step
	ui.tooltip(c, X, 138, W, 18, "Show the sun as a disc in the sky")
	ui.tooltip(c, X, 198, W, 18, "Fade far things into the sky")
	ui.label(c, X, 218, "Render quality")
	quality = trace.Quality(ui.tabs(c, 74, X, 230, W, {"Draft", "Normal", "Fine"}, int(quality)))
	ui.tooltip(c, X, 230, W, 18, "Draft: fast. Fine: slow, cleaner")
	ui.label(c, X, 250, "File")
	ui.text_field(c, PATH_FIELD, X, 262, W, 18, path_buf[:len(path_buf) - 8], &path_len)   // room for ".odinray"
	if c.focus_id == PATH_FIELD do save_armed = false   // a new name is a new question
	ui.label(c, X, 282, "Quake folder")
	ui.text_field(c, QUAKE_FIELD, X, 294, W, 18, quake_buf[:], &quake_len)
	if ui.button(c, 78, X, 318, (W - 2) / 2, 18, "Replace file" if save_armed else "Save") do want_save = true
	if ui.button(c, 79, X + (W - 2) / 2 + 2, 318, W - (W - 2) / 2 - 2, 18, "Export level") do want_export = true
	return selected
}
