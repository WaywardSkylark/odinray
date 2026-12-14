// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "src:editlayout"
import "src:panellayout"
import "src:ui"

@(test)
edit_mode_tool_rows_clear_the_hint_line :: proc(t: ^testing.T) {
	rows := editlayout.ROW_Y
	testing.expectf(t, editlayout.HINT_Y + ui.GLYPH_H <= rows[0],
		"the hint line (ends %d) clears the first tool row (%d)", editlayout.HINT_Y + ui.GLYPH_H, rows[0])
	for i in 0 ..< len(rows) - 1 {
		testing.expectf(t, rows[i] + editlayout.ROW_H <= rows[i + 1],
			"tool row %d overlaps row %d", i, i + 1)
	}
	testing.expectf(t, rows[len(rows) - 1] + editlayout.ROW_H <= editlayout.PANEL_BOTTOM,
		"the last tool row stays inside the panel")
}

@(test)
edit_look_xray_done_row_fits_the_panel :: proc(t: ^testing.T) {
	total := editlayout.LOOK_W + editlayout.BUTTON_GAP + editlayout.XRAY_W + editlayout.BUTTON_GAP + editlayout.DONE_W
	testing.expectf(t, total <= panellayout.PANEL_W - 8, "Look/X-ray/Done row is %d px, panel inner is %d", total, panellayout.PANEL_W - 8)
}
