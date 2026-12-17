// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the terrain sculpt controls in the Shape tab.
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

@(test)
terrain_sculpt_rows_clear_each_other_and_look_row :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8

	testing.expectf(t, panellayout.SCULPT_BRUSH_Y == panellayout.CONTENT_Y + 18, "the first brush row is 18 px below the content row, got %d", panellayout.SCULPT_BRUSH_Y)
	testing.expectf(t, panellayout.SCULPT_BRUSH_ROW2_Y == panellayout.CONTENT_Y + 38, "the second brush row is 38 px below the content row, got %d", panellayout.SCULPT_BRUSH_ROW2_Y)
	testing.expectf(t, panellayout.SCULPT_BRUSH_H == 18, "brush rows are 18 px tall, got %d", panellayout.SCULPT_BRUSH_H)
	testing.expectf(t, panellayout.SCULPT_SIZE_Y == panellayout.CONTENT_Y + 62, "Size is 62 px below the content row, got %d", panellayout.SCULPT_SIZE_Y)
	testing.expectf(t, panellayout.SCULPT_STRENGTH_Y == panellayout.CONTENT_Y + 82, "Strength is 82 px below the content row, got %d", panellayout.SCULPT_STRENGTH_Y)
	testing.expectf(t, panellayout.SCULPT_SOFT_Y == panellayout.CONTENT_Y + 102, "Soft is 102 px below the content row, got %d", panellayout.SCULPT_SOFT_Y)
	testing.expectf(t, panellayout.SCULPT_SLIDER_H == 18, "sliders are 18 px tall, got %d", panellayout.SCULPT_SLIDER_H)
	testing.expectf(t, panellayout.SCULPT_TOGGLE_Y == panellayout.CONTENT_Y + 150, "the leave Sculpt toggle is 150 px below the content row, got %d", panellayout.SCULPT_TOGGLE_Y)
	testing.expectf(t, panellayout.SCULPT_TOGGLE_H == 18, "the leave Sculpt toggle is 18 px tall, got %d", panellayout.SCULPT_TOGGLE_H)
	testing.expectf(t, panellayout.SCULPT_ENTER_Y == panellayout.CONTENT_Y + 158, "the enter Sculpt button is 158 px below the content row, got %d", panellayout.SCULPT_ENTER_Y)
	testing.expectf(t, panellayout.SCULPT_ENTER_H == 18, "the enter Sculpt button is 18 px tall, got %d", panellayout.SCULPT_ENTER_H)

	testing.expectf(t, panellayout.SCULPT_BRUSH_Y >= panellayout.CONTENT_Y,
		"the brush rows start below the tab bar")
	testing.expectf(t, panellayout.SCULPT_BRUSH_Y + panellayout.SCULPT_BRUSH_H <= panellayout.SCULPT_BRUSH_ROW2_Y,
		"the first brush row clears the second")
	testing.expectf(t, panellayout.SCULPT_BRUSH_ROW2_Y + panellayout.SCULPT_BRUSH_H <= panellayout.SCULPT_SIZE_Y,
		"the brush rows clear the Size slider")
	testing.expectf(t, panellayout.SCULPT_SIZE_Y + panellayout.SCULPT_SLIDER_H <= panellayout.SCULPT_STRENGTH_Y,
		"Size clears Strength")
	testing.expectf(t, panellayout.SCULPT_STRENGTH_Y + panellayout.SCULPT_SLIDER_H <= panellayout.SCULPT_SOFT_Y,
		"Strength clears Soft")
	testing.expectf(t, panellayout.SCULPT_SOFT_Y + panellayout.SCULPT_SLIDER_H <= panellayout.SCULPT_HINT_Y,
		"Soft clears the hint line")
	testing.expectf(t, panellayout.SCULPT_HINT_Y + ui.GLYPH_H <= panellayout.SCULPT_TOGGLE_Y,
		"the hint line clears the leave Sculpt toggle")
	testing.expectf(t, panellayout.SCULPT_TOGGLE_Y + panellayout.SCULPT_TOGGLE_H <= panellayout.LOOK_Y,
		"the leave Sculpt toggle clears Look at it")
	testing.expectf(t, panellayout.SCULPT_ENTER_Y + panellayout.SCULPT_ENTER_H <= panellayout.LOOK_Y,
		"the enter Sculpt button clears Look at it")
	testing.expectf(t, panellayout.SCULPT_ENTER_Y >= panellayout.CONTENT_Y + 136 + 18,
		"the enter Sculpt button clears Delete on the terrain's Shape tab")
	testing.expectf(t, panellayout.LOOK_Y + panellayout.LOOK_H <= panellayout.PANEL_BOTTOM,
		"Look at it stays inside the panel bottom")
	testing.expectf(t, panellayout.SCULPT_HINT_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM,
		"the sculpt hint line stays inside the panel bottom")
	testing.expectf(t, inner > 0, "the panel has a positive inner width")
}

@(test)
terrain_sculpt_brush_widths_and_labels_fit :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8
	gap := panellayout.SCULPT_BRUSH_GAP
	half := (inner - gap) / 2
	other_half := inner - half - gap
	testing.expectf(t, gap == 2, "the brush columns have a 2 px gap, got %d", gap)
	testing.expectf(t, half > 0 && other_half > 0, "both brush columns have positive width")

	expected := [4]string{"Raise", "Lower", "Smooth", "Flatten"}
	for label, i in panellayout.SCULPT_BRUSH_LABELS {
		testing.expectf(t, label == expected[i], "brush %d is %s, got %s", i, expected[i], label)
		testing.expectf(t, half >= ui.PAD + ui.text_width(label),
			"half-width toggle %d px fits %s with padding (%d px)", half, label, ui.PAD + ui.text_width(label))
		testing.expectf(t, other_half >= ui.PAD + ui.text_width(label),
			"right half-width toggle %d px fits %s with padding", other_half, label)
	}
	testing.expectf(t, panellayout.SCULPT_LABEL == "Sculpt", "the toggle label is Sculpt")
	testing.expectf(t, inner >= ui.text_width(panellayout.SCULPT_LABEL),
		"the centered Sculpt button fits the panel width")
	testing.expectf(t, inner >= ui.PAD + ui.text_width(panellayout.SCULPT_LABEL),
		"the left-aligned Sculpt toggle fits the panel width")
	testing.expectf(t, inner >= ui.text_width(panellayout.SCULPT_HINT),
		"the sculpt hint fits the panel inner width (%d px)", ui.text_width(panellayout.SCULPT_HINT))
}

@(test)
terrain_sculpt_slider_labels_fit :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8
	labels := [3]string{panellayout.SCULPT_SIZE_LABEL, panellayout.SCULPT_STRENGTH_LABEL, panellayout.SCULPT_SOFT_LABEL}
	expected := [3]string{"Size", "Strength", "Soft"}
	for label, i in labels {
		testing.expectf(t, label == expected[i], "slider %d is %s, got %s", i, expected[i], label)
		needed := ui.slider_name_width(label) + ui.SLIDER_VALUE_W + 2 * ui.PAD + 8
		testing.expectf(t, inner >= needed,
			"the %s slider needs %d px, panel has %d px", label, needed, inner)
	}
}
