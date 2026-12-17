// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:panellayout"
import "src:ui"

// Undo and Redo live in the title bar now, after the scene's name and File.
@(test)
undo_redo_buttons_clear_the_title_and_each_other :: proc(t: ^testing.T) {
	name_end := 6 + ui.text_width("odinray ") + ui.text_width("untitled*")
	testing.expectf(t, name_end <= panellayout.TOP_FILE_X, "the scene's name clears File (%d > %d)", name_end, panellayout.TOP_FILE_X)
	testing.expectf(t, panellayout.TOP_UNDO_X + panellayout.TOP_UNDO_W <= panellayout.TOP_REDO_X, "Undo clears Redo")
	testing.expectf(t, panellayout.TOP_BUTTON_Y + panellayout.TOP_BUTTON_H <= panellayout.TOP_H, "the buttons stay inside the title bar")
}
