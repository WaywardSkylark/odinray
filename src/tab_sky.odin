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
	ui.label(c, X, 246, "File")
	ui.text_field(c, PATH_FIELD, X + 28, 241, W - 28, 18, path_buf[:len(path_buf) - 8], &path_len)   // room for ".odinray"
	if c.focus_id == PATH_FIELD do save_armed = false   // a new name is a new question
	ui.label(c, X, 268, "Game")
	export_game = ui.dropdown(c, GAME_TABS, X + 28, 263, W - 28, 18, {"Quake", "Quake II", "Quake III Arena", "OpenArena"}, export_game)
	ui.label(c, X, 285, "Game folder")
	ui.text_field(c, GAME_FIELD, X, 295, W, 18, game_buf[:], &game_len)
	ui.tooltip(c, X, 295, W, 18, "Quake/Quake II palette folders (id1/ or baseq2/pak0.pak); Q3/OpenArena need no palette; empty grey")
	if ui.button(c, 78, X, 318, (W - 2) / 2, 18, "Replace file" if save_armed else "Save") do want_save = true
	if ui.button(c, 79, X + (W - 2) / 2 + 2, 318, W - (W - 2) / 2 - 2, 18, "Export level") do want_export = true
	return selected
}
