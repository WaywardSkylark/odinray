// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the terrain settings rows in the Shape tab.
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

@(test)
terrain_settings_rows_clear_each_other_and_look_row :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8

	testing.expectf(t, panellayout.TERRAIN_WIDTH_Y == 158, "Width is at 158, got %d", panellayout.TERRAIN_WIDTH_Y)
	testing.expectf(t, panellayout.TERRAIN_DEPTH_Y == 177, "Depth is at 177, got %d", panellayout.TERRAIN_DEPTH_Y)
	testing.expectf(t, panellayout.TERRAIN_HEIGHT_Y == 196, "Height is at 196, got %d", panellayout.TERRAIN_HEIGHT_Y)
	testing.expectf(t, panellayout.TERRAIN_DETAIL_Y == 215, "Detail is at 215, got %d", panellayout.TERRAIN_DETAIL_Y)
	testing.expectf(t, panellayout.TERRAIN_SEED_Y == 237, "Seed is at 237, got %d", panellayout.TERRAIN_SEED_Y)
	testing.expectf(t, panellayout.TERRAIN_ROUGHNESS_Y == 256, "Roughness is at 256, got %d", panellayout.TERRAIN_ROUGHNESS_Y)
	testing.expectf(t, panellayout.TERRAIN_START_Y == 276, "Start over is at 276, got %d", panellayout.TERRAIN_START_Y)
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y == 296, "Delete is at 296, got %d", panellayout.TERRAIN_DELETE_Y)
	testing.expectf(t, panellayout.TERRAIN_ROW_H == 18, "terrain rows are 18 px tall, got %d", panellayout.TERRAIN_ROW_H)

	testing.expectf(t, panellayout.TERRAIN_WIDTH_Y >= ui.TABS2_CONTENT_Y + panellayout.TERRAIN_ROW_H,
		"the terrain rows start below the name field")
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
	testing.expectf(t, panellayout.TERRAIN_START_Y + panellayout.TERRAIN_ROW_H <= panellayout.TERRAIN_DELETE_Y,
		"Start over clears Delete and Sculpt")
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y == panellayout.SCULPT_ENTER_Y,
		"Delete shares the Sculpt row at %d, got %d", panellayout.SCULPT_ENTER_Y, panellayout.TERRAIN_DELETE_Y)
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y + panellayout.TERRAIN_ROW_H <= panellayout.LOOK_Y,
		"the Delete and Sculpt row clears Look at it")
	testing.expectf(t, panellayout.LOOK_Y + panellayout.LOOK_H <= panellayout.PANEL_BOTTOM,
		"Look at it stays inside the panel bottom")
	testing.expectf(t, panellayout.TERRAIN_DELETE_Y + panellayout.TERRAIN_ROW_H <= panellayout.PANEL_BOTTOM,
		"the last terrain row stays inside the panel bottom")
	testing.expectf(t, inner > 0, "the panel has a positive inner width")
}

@(test)
terrain_settings_drag_labels_fit :: proc(t: ^testing.T) {
	// drag_number gives its label column 62 px, with text starting 4 px in and values at 62.
	column := 62 - ui.PAD
	labels := [5]string{
		panellayout.TERRAIN_WIDTH_LABEL,
		panellayout.TERRAIN_DEPTH_LABEL,
		panellayout.TERRAIN_HEIGHT_LABEL,
		panellayout.TERRAIN_SEED_LABEL,
		panellayout.TERRAIN_ROUGHNESS_LABEL,
	}
	expected := [5]string{"Width", "Depth", "Height", "Seed", "Roughness"}
	for label, i in labels {
		testing.expectf(t, label == expected[i], "terrain label %d is %s, got %s", i, expected[i], label)
		testing.expectf(t, ui.text_width(label) <= column,
			"%s needs %d px in the %d px drag_number label column", label, ui.text_width(label), column)
	}
	testing.expectf(t, ui.text_width(panellayout.TERRAIN_ROUGHNESS_LABEL) == 54,
		"Roughness is 54 px wide, got %d", ui.text_width(panellayout.TERRAIN_ROUGHNESS_LABEL))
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

	for label in ([4]string{
		panellayout.TERRAIN_FLAT_LABEL,
		panellayout.TERRAIN_HILLS_LABEL,
		panellayout.TERRAIN_DELETE_LABEL,
		panellayout.SCULPT_LABEL,
	}) {
		testing.expectf(t, half >= ui.PAD + ui.text_width(label),
			"half-width button %d px fits %s with padding", half, label)
		testing.expectf(t, other_half >= ui.PAD + ui.text_width(label),
			"right half-width button %d px fits %s with padding", other_half, label)
	}
	testing.expectf(t, panellayout.TERRAIN_FLAT_LABEL == "Flat", "the Flat button label is Flat")
	testing.expectf(t, panellayout.TERRAIN_HILLS_LABEL == "Hills", "the Hills button label is Hills")
	testing.expectf(t, panellayout.TERRAIN_DELETE_LABEL == "Delete", "the terrain Delete button label is Delete")
	testing.expectf(t, panellayout.SCULPT_LABEL == "Sculpt", "the terrain Sculpt button label is Sculpt")
}
