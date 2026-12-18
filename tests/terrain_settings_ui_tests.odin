// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the terrain settings rows in the Shape tab.
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

@(test)
terrain_settings_rows_clear_each_other_and_look_row :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8

	testing.expectf(t, panellayout.TERRAIN_NAME_Y == panellayout.CONTENT_Y, "Name is on the content row, got %d", panellayout.TERRAIN_NAME_Y)
	testing.expectf(t, panellayout.TERRAIN_NAME_H == 18, "Name is 18 px tall, got %d", panellayout.TERRAIN_NAME_H)
	testing.expectf(t, panellayout.TERRAIN_X_Y == panellayout.CONTENT_Y + 20, "X is 20 px below the content row, got %d", panellayout.TERRAIN_X_Y)
	testing.expectf(t, panellayout.TERRAIN_Y_Y == panellayout.CONTENT_Y + 35, "Y is 35 px below the content row, got %d", panellayout.TERRAIN_Y_Y)
	testing.expectf(t, panellayout.TERRAIN_Z_Y == panellayout.CONTENT_Y + 50, "Z is 50 px below the content row, got %d", panellayout.TERRAIN_Z_Y)
	testing.expectf(t, panellayout.TERRAIN_WIDTH_Y == panellayout.CONTENT_Y + 65, "Width is 65 px below the content row, got %d", panellayout.TERRAIN_WIDTH_Y)
	testing.expectf(t, panellayout.TERRAIN_DEPTH_Y == panellayout.CONTENT_Y + 80, "Depth is 80 px below the content row, got %d", panellayout.TERRAIN_DEPTH_Y)
	testing.expectf(t, panellayout.TERRAIN_HEIGHT_Y == panellayout.CONTENT_Y + 95, "Height is 95 px below the content row, got %d", panellayout.TERRAIN_HEIGHT_Y)
	testing.expectf(t, panellayout.TERRAIN_DETAIL_Y == panellayout.CONTENT_Y + 110, "Detail is 110 px below the content row, got %d", panellayout.TERRAIN_DETAIL_Y)
	testing.expectf(t, panellayout.TERRAIN_SEED_Y == panellayout.CONTENT_Y + 125, "Seed is 125 px below the content row, got %d", panellayout.TERRAIN_SEED_Y)
	testing.expectf(t, panellayout.TERRAIN_ROUGHNESS_Y == panellayout.CONTENT_Y + 140, "Roughness is 140 px below the content row, got %d", panellayout.TERRAIN_ROUGHNESS_Y)
	testing.expectf(t, panellayout.TERRAIN_START_Y == panellayout.CONTENT_Y + 155, "Start over is 155 px below the content row, got %d", panellayout.TERRAIN_START_Y)
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y == panellayout.CONTENT_Y + 181, "Delete is 181 px below the content row, got %d", panellayout.TERRAIN_DELETE_Y)
	testing.expectf(t, panellayout.TERRAIN_HINT_Y == panellayout.CONTENT_Y + 171, "the hint line is 171 px below the content row, got %d", panellayout.TERRAIN_HINT_Y)
	testing.expectf(t, panellayout.TERRAIN_ROW_H == 14, "terrain rows are 14 px tall, got %d", panellayout.TERRAIN_ROW_H)
	testing.expectf(t, panellayout.TERRAIN_STEP == 15, "terrain rows step by 15 px, got %d", panellayout.TERRAIN_STEP)
	testing.expectf(t, panellayout.TERRAIN_LOOK_Y == panellayout.LOOK_Y && panellayout.TERRAIN_LOOK_H == panellayout.LOOK_H,
		"terrain's Look at it row matches the panel's Look row")
	testing.expectf(t, panellayout.LOOK_Y == panellayout.CONTENT_Y + 196 && panellayout.LOOK_H == 12,
		"Look at it is at 334 and 12 px tall, got %d/%d", panellayout.LOOK_Y, panellayout.LOOK_H)

	testing.expectf(t, panellayout.TERRAIN_NAME_Y == panellayout.CONTENT_Y,
		"the terrain name field starts below the tab bar")
	testing.expectf(t, panellayout.TERRAIN_NAME_Y + panellayout.TERRAIN_NAME_H <= panellayout.TERRAIN_X_Y,
		"Name clears X")
	testing.expectf(t, panellayout.TERRAIN_X_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_Y_Y,
		"X clears Y")
	testing.expectf(t, panellayout.TERRAIN_Y_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_Z_Y,
		"Y clears Z")
	testing.expectf(t, panellayout.TERRAIN_Z_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_WIDTH_Y,
		"Z clears Width")
	testing.expectf(t, panellayout.TERRAIN_WIDTH_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_DEPTH_Y,
		"Width clears Depth")
	testing.expectf(t, panellayout.TERRAIN_DEPTH_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_HEIGHT_Y,
		"Depth clears Height")
	testing.expectf(t, panellayout.TERRAIN_HEIGHT_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_DETAIL_Y,
		"Height clears Detail")
	testing.expectf(t, panellayout.TERRAIN_DETAIL_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_SEED_Y,
		"Detail clears Seed")
	testing.expectf(t, panellayout.TERRAIN_SEED_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_ROUGHNESS_Y,
		"Seed clears Roughness")
	testing.expectf(t, panellayout.TERRAIN_ROUGHNESS_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_START_Y,
		"Roughness clears Start over")
	testing.expectf(t, panellayout.TERRAIN_START_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_HINT_Y,
		"Start over clears the hint line under it")
	testing.expectf(t, panellayout.TERRAIN_HINT_Y + ui.GLYPH_H <= panellayout.TERRAIN_DELETE_Y,
		"the hint line clears Delete and Sculpt")
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y + panellayout.TERRAIN_ROW_H <= panellayout.LOOK_Y,
		"Delete and Sculpt clear Look at it")
	testing.expectf(t, panellayout.LOOK_Y + panellayout.LOOK_H <= panellayout.PANEL_BOTTOM,
		"Look at it stays inside the panel bottom")
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y + panellayout.TERRAIN_ROW_H <= panellayout.PANEL_BOTTOM,
		"the last terrain row stays inside the panel bottom")
	testing.expectf(t, panellayout.TERRAIN_HINT_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM,
		"the terrain hint line stays inside the panel bottom")

	rows := [10]int{
		panellayout.TERRAIN_X_Y,
		panellayout.TERRAIN_Y_Y,
		panellayout.TERRAIN_Z_Y,
		panellayout.TERRAIN_WIDTH_Y,
		panellayout.TERRAIN_DEPTH_Y,
		panellayout.TERRAIN_HEIGHT_Y,
		panellayout.TERRAIN_DETAIL_Y,
		panellayout.TERRAIN_SEED_Y,
		panellayout.TERRAIN_ROUGHNESS_Y,
		panellayout.TERRAIN_START_Y,   // Delete follows the hint line under Start over, checked above
	}
	for row_y, i in rows {
		testing.expectf(t, row_y >= panellayout.CONTENT_Y && row_y + panellayout.TERRAIN_ROW_H <= panellayout.PANEL_BOTTOM,
			"terrain row %d at %d stays between the tab bar and panel bottom", row_y, i)
		if i > 0 {
			testing.expectf(t, rows[i] - rows[i - 1] == panellayout.TERRAIN_STEP,
				"terrain row %d steps by %d px, got %d", i, panellayout.TERRAIN_STEP, rows[i] - rows[i - 1])
		}
	}
	testing.expectf(t, inner > 0, "the panel has a positive inner width")
}

@(test)
terrain_settings_drag_labels_fit :: proc(t: ^testing.T) {
	// drag_number gives its label column 62 px, with text starting 4 px in and values at 62.
	column := 62 - ui.PAD
	labels := [8]string{
		panellayout.TERRAIN_X_LABEL,
		panellayout.TERRAIN_Y_LABEL,
		panellayout.TERRAIN_Z_LABEL,
		panellayout.TERRAIN_WIDTH_LABEL,
		panellayout.TERRAIN_DEPTH_LABEL,
		panellayout.TERRAIN_HEIGHT_LABEL,
		panellayout.TERRAIN_SEED_LABEL,
		panellayout.TERRAIN_ROUGHNESS_LABEL,
	}
	expected := [8]string{"X", "Y", "Z", "Width", "Depth", "Height", "Seed", "Roughness"}
	for label, i in labels {
		testing.expectf(t, label == expected[i], "terrain label %d is %s, got %s", i, expected[i], label)
		testing.expectf(t, ui.text_width(label) <= column,
			"%s needs %d px in the %d px drag_number label column", label, ui.text_width(label), column)
	}
	testing.expectf(t, ui.text_width(panellayout.TERRAIN_ROUGHNESS_LABEL) == 54,
		"Roughness is 54 px wide, got %d", ui.text_width(panellayout.TERRAIN_ROUGHNESS_LABEL))
	testing.expectf(t, panellayout.TERRAIN_X_Y < panellayout.TERRAIN_WIDTH_Y,
		"the position rows sit above the terrain size rows")
}

@(test)
terrain_settings_detail_dropdown_fits :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8
	detail_w := inner - panellayout.TERRAIN_DETAIL_LABEL_W
	testing.expectf(t, ui.text_width(panellayout.TERRAIN_DETAIL_LABEL) + ui.PAD <= panellayout.TERRAIN_DETAIL_LABEL_W,
		"the Detail label fits in its %d px column", panellayout.TERRAIN_DETAIL_LABEL_W)
	testing.expectf(t, detail_w > 0, "the detail dropdown has positive width")

	expected := [4]int{33, 65, 129, 257}
	names := panellayout.TERRAIN_DETAIL_NAMES
	for choice, i in panellayout.TERRAIN_DETAIL_CHOICES {
		testing.expectf(t, choice == expected[i], "detail choice %d is %d, got %d", i, expected[i], choice)
		name := names[i]
		testing.expectf(t, name != "", "detail choice %d has a visible name", i)
		needed := ui.text_width(name) + 2 * ui.PAD + ui.GLYPH_W
		testing.expectf(t, detail_w >= needed,
			"the detail dropdown needs %d px for %s, has %d px", needed, name, detail_w)
	}
}

@(test)
terrain_settings_half_buttons_fit :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8
	gap := panellayout.TERRAIN_HALF_GAP
	half := (inner - gap) / 2
	other_half := inner - half - gap
	testing.expectf(t, gap == 2, "the half-width rows have a 2 px gap, got %d", gap)
	testing.expectf(t, half > 0 && other_half > 0, "both half-width columns have positive width")

	for label in ([2]string{
		panellayout.TERRAIN_DELETE_LABEL,
		panellayout.SCULPT_LABEL,
	}) {
		testing.expectf(t, half >= ui.PAD + ui.text_width(label),
			"half-width button %d px fits %s with padding", half, label)
		testing.expectf(t, other_half >= ui.PAD + ui.text_width(label),
			"right half-width button %d px fits %s with padding", other_half, label)
	}
	testing.expectf(t, panellayout.TERRAIN_DELETE_LABEL == "Delete", "the terrain Delete button label is Delete")
	testing.expectf(t, panellayout.SCULPT_LABEL == "Sculpt", "the terrain Sculpt button label is Sculpt")

	// Start over shares the row with its label, which leaves two narrower buttons.
	label_w := panellayout.TERRAIN_START_LABEL_W
	testing.expectf(t, panellayout.TERRAIN_START_LABEL == "Start over", "the Start over label is Start over")
	testing.expectf(t, label_w == 64, "the Start over label column is 64 px, got %d", label_w)
	testing.expectf(t, ui.text_width(panellayout.TERRAIN_START_LABEL) + ui.PAD <= label_w,
		"Start over needs %d px with padding in its %d px column", ui.text_width(panellayout.TERRAIN_START_LABEL) + ui.PAD, label_w)
	testing.expectf(t, label_w < inner, "the Start over label leaves room for the buttons on a %d px panel", inner)
	available := inner - label_w
	flat_w := (available - gap) / 2
	hills_w := available - flat_w - gap
	testing.expectf(t, flat_w > 0 && hills_w > 0, "both Start over buttons have positive width")
	testing.expectf(t, flat_w + gap + hills_w == available,
		"Flat, the gap and Hills fill the space after the Start over label")
	testing.expectf(t, flat_w == 38 && hills_w == 38,
		"Flat and Hills are ~38 px wide, got %d/%d", flat_w, hills_w)
	testing.expectf(t, flat_w >= ui.PAD + ui.text_width(panellayout.TERRAIN_FLAT_LABEL),
		"the %d px Flat button fits %s with padding", flat_w, panellayout.TERRAIN_FLAT_LABEL)
	testing.expectf(t, hills_w >= ui.PAD + ui.text_width(panellayout.TERRAIN_HILLS_LABEL),
		"the %d px Hills button fits %s with padding", hills_w, panellayout.TERRAIN_HILLS_LABEL)
	testing.expectf(t, panellayout.TERRAIN_FLAT_LABEL == "Flat", "the Flat button label is Flat")
	testing.expectf(t, panellayout.TERRAIN_HILLS_LABEL == "Hills", "the Hills button label is Hills")
}

@(test)
terrain_settings_hint_fits :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8
	testing.expectf(t, panellayout.TERRAIN_HINT == "Seed/Roughness: Hills",
		"the terrain hint explains Seed/Roughness need Hills, got %s", panellayout.TERRAIN_HINT)
	testing.expectf(t, ui.text_width(panellayout.TERRAIN_HINT) <= inner,
		"the terrain hint needs %d px, panel has %d px", ui.text_width(panellayout.TERRAIN_HINT), inner)
	testing.expectf(t, panellayout.TERRAIN_HINT_Y >= panellayout.TERRAIN_START_Y + panellayout.TERRAIN_ROW_H,
		"the hint line sits under Start over, which it explains")
	testing.expectf(t, panellayout.TERRAIN_HINT_Y + ui.GLYPH_H <= panellayout.LOOK_Y,
		"the hint line clears Look at it")
}
