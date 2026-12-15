// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

@(test)
undo_redo_buttons_clear_the_title_and_each_other :: proc(t: ^testing.T) {
	testing.expectf(t, 4 + panellayout.TITLE_TEXT_W <= panellayout.UNDO_X,
		"the Scene title clears Undo (%d > %d)", 4 + panellayout.TITLE_TEXT_W, panellayout.UNDO_X)
	testing.expectf(t, panellayout.UNDO_X + panellayout.BUTTON_W <= panellayout.REDO_X,
		"Undo clears Redo")
	testing.expectf(t, panellayout.REDO_X + panellayout.BUTTON_W <= panellayout.PANEL_W,
		"Redo stays inside the panel")
	testing.expectf(t, panellayout.BUTTON_Y + panellayout.BUTTON_H <= ui.GLYPH_H + 2 * ui.PAD,
		"the buttons stay inside the title bar")
}
