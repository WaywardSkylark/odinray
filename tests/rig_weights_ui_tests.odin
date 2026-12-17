// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the Rig tab's weight-brush layout.
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

@(test)
rig_weights_layout_fits_above_panel_bottom :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.RIG_LIST_Y >= panellayout.CONTENT_Y,
		"the bone list starts at the content row")
	testing.expectf(t, panellayout.RIG_LIST_Y + panellayout.RIG_LIST_H <= panellayout.RIG_RENAME_Y,
		"the bone list clears the rename field")
	testing.expectf(t, panellayout.RIG_RENAME_Y + panellayout.RIG_RENAME_H <= panellayout.RIG_TOGGLE_Y,
		"the rename field clears the Weights/X-ray toggle row")
	testing.expectf(t, panellayout.RIG_TOGGLE_Y + panellayout.RIG_TOGGLE_H <= panellayout.RIG_MODE_Y,
		"the toggle row clears the weight mode tabs")
	testing.expectf(t, panellayout.RIG_TOGGLE_Y + panellayout.RIG_TOGGLE_H <= panellayout.RIG_ADD_Y,
		"the toggle row clears Add bone")

	testing.expectf(t, panellayout.RIG_MODE_Y + panellayout.RIG_MODE_H <= panellayout.RIG_SIZE_Y,
		"the weight mode tabs clear Size")
	testing.expectf(t, panellayout.RIG_MODE_H == ui.TAB_H,
		"the weight mode tabs use the standard tab height")
	testing.expectf(t, panellayout.RIG_SIZE_Y + panellayout.RIG_SLIDER_H <= panellayout.RIG_STRENGTH_Y,
		"Size clears Strength")
	testing.expectf(t, panellayout.RIG_STRENGTH_Y + panellayout.RIG_SLIDER_H <= panellayout.RIG_SOFT_Y,
		"Strength clears Soft")
	testing.expectf(t, panellayout.RIG_SOFT_Y + panellayout.RIG_SLIDER_H <= panellayout.RIG_HINT_Y,
		"Soft clears the hint line")

	testing.expectf(t, panellayout.RIG_ADD_Y + panellayout.RIG_BTN_H <= panellayout.RIG_DELETE_Y,
		"Add bone clears Delete and Reset bone")
	testing.expectf(t, panellayout.RIG_DELETE_Y + panellayout.RIG_BTN_H <= panellayout.RIG_AUTO_Y,
		"Delete and Reset bone clear Auto weights")
	testing.expectf(t, panellayout.RIG_AUTO_Y + panellayout.RIG_BTN_H <= panellayout.RIG_RESET_POSE_Y,
		"Auto weights clears Reset pose")
	testing.expectf(t, panellayout.RIG_RESET_POSE_Y + panellayout.RIG_BTN_H <= panellayout.RIG_KEEP_Y,
		"Reset pose clears Keep pose as frame")
	testing.expectf(t, panellayout.RIG_KEEP_Y + panellayout.RIG_BTN_H <= panellayout.RIG_HINT_Y,
		"Keep pose as frame clears the hint line")

	testing.expectf(t, panellayout.RIG_HINT_Y + ui.GLYPH_H <= panellayout.RIG_STATUS_Y,
		"the hint line clears the status line")
	testing.expectf(t, panellayout.RIG_STATUS_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM,
		"the status line stays inside the panel bottom")
}

@(private)
rig_weights_ui_click_mode :: proc(
	c: ^ui.Context, id, x, y, w: int, names: []string, current, target: int,
) -> int {
	widths: [3]int
	left := w
	for name, i in names {
		widths[i] = left if i == len(names) - 1 else min(ui.text_width(name) + 4, left)
		left -= widths[i]
	}
	cx := x + widths[target] / 2
	for i in 0 ..< target do cx += widths[i]
	cy := y + panellayout.RIG_MODE_H / 2
	c.pointer = ui.Pointer{x = cx, y = cy, down = true, pressed = true}
	result := ui.tabs_fit(c, id, x, y, w, names, current)
	c.pointer = ui.Pointer{x = cx, y = cy, down = false, released = true}
	return ui.tabs_fit(c, id, x, y, w, names, result)
}

@(test)
rig_weights_controls_fit_the_panel_width :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8
	testing.expectf(t, inner == 142, "the Rig tab's inner width is 142 px, got %d", inner)

	toggle_half := (inner - panellayout.RIG_BTN_GAP) / 2
	testing.expectf(t, toggle_half >= ui.PAD + ui.text_width("Weights"),
		"Weights fits its half of the toggle row")
	testing.expectf(t, inner - toggle_half - panellayout.RIG_BTN_GAP >= ui.PAD + ui.text_width("X-ray"),
		"X-ray fits its half of the toggle row")

	names := [3]string{"Add", "Subtract", "Smooth"}
	other := 0
	for name in names[:len(names) - 1] do other += ui.text_width(name) + 4
	testing.expectf(t, inner - other >= ui.text_width("Smooth"),
		"the mode tabs fit Add, Subtract and Smooth in 142 px")
	testing.expectf(t, inner >= ui.text_width("Subtract") + 4,
		"Subtract fits its fitted tab")

	fb := make([]u32, 320 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 320, h = 360}
	for name, i in names {
		_ = name
		got := rig_weights_ui_click_mode(&c, 190, 4, panellayout.RIG_MODE_Y, inner, names[:], 0, i)
		testing.expectf(t, got == i, "clicking mode tab %d selects it, got %d", i, got)
	}

	for name in ([3]string{"Size", "Strength", "Soft"}) {
		used := ui.slider_name_width(name) + ui.SLIDER_VALUE_W + 2 * ui.PAD + 8
		testing.expectf(t, inner >= used,
			"%s slider fits its label and value in the panel (%d px)", name, used)
	}
	for text in ([5]string{
		"Select a bone", "Drag turn; Shift moves", "Painting weights",
		"Weights: Subtract", "Bone: ",
	}) {
		testing.expectf(t, inner >= ui.text_width(text),
			"the Rig panel text %q fits the panel width", text)
	}
}
