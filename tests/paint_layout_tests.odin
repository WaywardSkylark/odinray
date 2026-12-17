// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

@(test)
paint_tab_rows_fit_above_the_panel_bottom :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.PAINT_COLOR_Y == panellayout.CONTENT_Y, "the Paint tab starts at the drawer's content row")
	testing.expectf(t, panellayout.PAINT_COLOR_Y + ui.COLOR_FIELD_H <= panellayout.PAINT_PALETTE_Y,
		"the colour field clears the palette swatches")
	testing.expectf(t, panellayout.PAINT_PALETTE_Y + panellayout.PAINT_SWATCH_H <= panellayout.PAINT_SIZE_Y,
		"the palette row clears the Size slider")
	testing.expectf(t, panellayout.PAINT_SIZE_Y + panellayout.PAINT_ROW_H <= panellayout.PAINT_SOFT_Y,
		"Size clears Soft")
	testing.expectf(t, panellayout.PAINT_SOFT_Y + panellayout.PAINT_ROW_H <= panellayout.PAINT_OPACITY_Y,
		"Soft clears Opacity")
	testing.expectf(t, panellayout.PAINT_OPACITY_Y + panellayout.PAINT_ROW_H <= panellayout.PAINT_HINT_Y,
		"Opacity clears the hint label")
	testing.expectf(t, panellayout.PAINT_HINT_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM,
		"the hint label stays inside the panel bottom")
}

@(test)
paint_palette_and_five_tabs_fit_the_panel_width :: proc(t: ^testing.T) {
	testing.expect(t, panellayout.PAINT_SWATCH_COUNT == 5, "the Paint tab has five palette swatches")
	row_w := panellayout.PAINT_SWATCH_COUNT * panellayout.PAINT_SWATCH_W +
		(panellayout.PAINT_SWATCH_COUNT - 1) * panellayout.PAINT_SWATCH_GAP
	testing.expectf(t, row_w <= panellayout.PANEL_W - 8,
		"the five swatches fit the panel inner width (%d px)", row_w)
	names := [5]string{"Shape", "Look", "Add", "Sky", "Paint"}
	inner := panellayout.PANEL_W - 8
	used := 0
	for name, i in names {
		if i < len(names) - 1 do used += ui.text_width(name) + 4
	}
	last := inner - used
	testing.expectf(t, last >= ui.text_width("Paint"),
		"the last fitted tab (%d px) fits Paint", last)
	testing.expectf(t, last > 0, "the last fitted tab fills a positive remainder")
}
