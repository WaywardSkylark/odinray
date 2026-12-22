// SPDX-License-Identifier: GPL-2.0-or-later
// The Render tab: how good and how big Render! makes the picture, its exposure, the cartoon look
// and outline, and Save picture (as F12).
package main

import "src:panellayout"
import "src:scene"
import "src:trace"
import "src:ui"

RENDER_QUALITY_ID :: 730   // 730..732, Draft, Normal, Fine
RENDER_EXPOSURE_ID :: 88
RENDER_SAVE_ID :: 733

QUALITY_NAMES :: [3]string{"Draft", "Normal", "Fine"}
QUALITY_HINTS :: [3]string{"Render fast and blocky", "Render at the usual quality", "Render slowly and cleanly"}

want_save_picture: bool   // Save picture was pressed: the main loop saves as for F12

render_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	H :: panellayout.RENDER_ROW_H
	LW :: panellayout.RENDER_LIST_LABEL_W
	k := s.sky

	names, hints := QUALITY_NAMES, QUALITY_HINTS
	for name, i in names {
		x := X + i * W / len(names)
		r := ui.Rect{x, panellayout.RENDER_QUALITY_Y, X + (i + 1) * W / len(names) - x - (2 if i < len(names) - 1 else 0), H}
		if ui.block_button(c, RENDER_QUALITY_ID + i, r, name, ui.COLORS.accent if int(quality) == i else ui.COLORS.button) do quality = trace.Quality(i)
		ui.tooltip(c, r.x, r.y, r.w, r.h, hints[i])
	}

	label_y := (H - ui.GLYPH_H) / 2
	ui.label(c, X, panellayout.RENDER_SIZE_Y + label_y, panellayout.RENDER_SIZE_LABEL)
	size_names := RENDER_SIZE_NAMES
	render_size = Render_Size(ui.dropdown(c, ID_RENDER_SIZE, X + LW, panellayout.RENDER_SIZE_Y, W - LW, H, size_names[:], int(render_size)))
	ui.tooltip(c, X, panellayout.RENDER_SIZE_Y, W, H, "How big the picture is. Bigger takes longer.")

	k.exposure = ui.slider(c, RENDER_EXPOSURE_ID, X, panellayout.RENDER_EXPOSURE_Y, W, H,
		panellayout.RENDER_EXPOSURE_LABEL, k.exposure, panellayout.RENDER_EXPOSURE_MIN, panellayout.RENDER_EXPOSURE_MAX)
	ui.tooltip(c, X, panellayout.RENDER_EXPOSURE_Y, W, H, "Exposure in stops: 0 normal, +1 twice as bright, -1 half")

	// The cartoon look: on or off, and how many bands of light; then the outline. Saved with the scene.
	k.cel = ui.toggle(c, ID_CEL, X, panellayout.RENDER_CEL_Y, W, H, panellayout.CEL_LABEL, k.cel)
	ui.tooltip(c, X, panellayout.RENDER_CEL_Y, W, H, "Light in a few flat bands, like a cartoon")
	ui.label(c, X, panellayout.RENDER_BANDS_Y + label_y, panellayout.RENDER_BANDS_LABEL, !k.cel)
	band_names := CEL_BAND_NAMES
	bands := k.cel_bands if k.cel_bands != 0 else scene.CEL_BANDS_DEFAULT
	picked := ui.dropdown(c, ID_CEL_BANDS, X + LW, panellayout.RENDER_BANDS_Y, W - LW, H, band_names[:], bands - scene.CEL_BANDS_MIN) + scene.CEL_BANDS_MIN
	ui.tooltip(c, X, panellayout.RENDER_BANDS_Y, W, H, "How many bands of light the cartoon look has")
	if picked != bands do k.cel_bands, k.cel = picked, true   // choosing bands turns the look on
	k.outline = ui.toggle(c, ID_OUTLINE, X, panellayout.RENDER_OUTLINE_Y, W, H, panellayout.OUTLINE_LABEL, k.outline)
	ui.tooltip(c, X, panellayout.RENDER_OUTLINE_Y, W, H, "A dark line round every thing, in the view and the render")
	scene.set_sky(s, history, k, dragging = c.pointer.down && !c.pointer.pressed)   // one drag, one undo step

	if ui.button(c, RENDER_SAVE_ID, X, panellayout.RENDER_SAVE_Y, W, panellayout.RENDER_SAVE_H, panellayout.RENDER_SAVE_LABEL) do want_save_picture = true
	ui.tooltip(c, X, panellayout.RENDER_SAVE_Y, W, panellayout.RENDER_SAVE_H, "Save what the picture shows as a PNG (F12)")
	export_folder_line(c, .Picture, X, panellayout.RENDER_FOLDER_Y, W)
	ui.label(c, X, panellayout.RENDER_HINT_Y, panellayout.RENDER_HINT_LINE, true)
	return selected
}
