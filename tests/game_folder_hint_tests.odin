// SPDX-License-Identifier: GPL-2.0-or-later
// The Level drawer says when the game folder will not give the picked game its colours.
package tests

import "core:os"
import "core:path/filepath"
import "core:testing"
import app "src:."

@(test)
game_folder_hint_names_a_folder_that_does_not_fit :: proc(t: ^testing.T) {
	quake_dir := test_temp_path(t, "quake")
	id1_gfx, _ := filepath.join({quake_dir, "id1", "gfx"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(id1_gfx) == nil)
	palette: [768]u8   // a made-up ramp, standing in for the game's own
	for i in 0 ..< 768 do palette[i] = u8(i / 3)
	lmp, _ := filepath.join({id1_gfx, "palette.lmp"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(lmp, palette[:]) == nil)

	short, full := app.game_folder_hint(app.GAME_Q1, quake_dir)
	testing.expectf(t, short == "" && full == "", "a Quake folder fits Quake: %q", short)
	short, full = app.game_folder_hint(app.GAME_Q2, quake_dir)
	testing.expectf(t, short != "" && len(short) <= 23 && full != "", "a Quake folder does not fit Quake II: %q", short)
	short, _ = app.game_folder_hint(app.GAME_Q1, "")
	testing.expect(t, short != "", "no folder at all is named too")
	short, _ = app.game_folder_hint(app.GAME_Q1, test_temp_path(t, "empty"))
	testing.expect(t, short != "", "a folder with no game data does not fit")
	for game in ([]int{app.GAME_Q3, app.GAME_OA}) {
		short, _ = app.game_folder_hint(game, "")
		testing.expect(t, short == "", "Quake III and OpenArena need no folder")
	}
}
