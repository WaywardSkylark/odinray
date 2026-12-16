// SPDX-License-Identifier: GPL-2.0-or-later
// Long paths in the panel keep their end, where the file's own name is.
package tests

import "core:strings"
import "core:testing"
import "src:ui"

@(test)
path_end_keeps_the_end_and_fits :: proc(t: ^testing.T) {
	short := "id1"
	testing.expect_value(t, ui.path_end(short, 142), short)
	long := "/home/someone/games/quake-1.06/Quake/id1/maps/levels/room.bsp"
	got := ui.path_end(long, 142)
	testing.expectf(t, ui.text_width(got) <= 142, "%q is %d px", got, ui.text_width(got))
	testing.expectf(t, strings.has_prefix(got, "...") && strings.has_suffix(long, got[3:]), "%q is not the end of the path", got)
	testing.expect(t, strings.has_suffix(got, "levels/room.bsp"))
	testing.expect_value(t, ui.path_end(long, 10), "...")   // too narrow for any of it
}
