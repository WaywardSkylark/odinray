// SPDX-License-Identifier: GPL-2.0-or-later
// The Level drawer says when the game folder will not give the picked game its colours.
package tests

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:levels"
import "src:scene"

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

// The command line says it too, in the export's message.
@(test)
exporting_without_the_games_palette_says_so :: proc(t: ^testing.T) {
	if quake.find_tools_bin() == "" do return
	s := scene.default_scene()
	defer scene.destroy(&s)
	quake_dir := test_temp_path(t, "quake")
	id1_gfx, _ := filepath.join({quake_dir, "id1", "gfx"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(id1_gfx) == nil)
	palette: [768]u8
	for i in 0 ..< 768 do palette[i] = u8(i / 3)
	lmp, _ := filepath.join({id1_gfx, "palette.lmp"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(lmp, palette[:]) == nil)
	for dir in ([]string{"", test_temp_path(t, "empty"), quake_dir}) {
		ok, message := app.export_scene_level(&s, "q1", test_temp_path(t, "room.bsp"), dir)
		defer delete(message)
		testing.expectf(t, ok && strings.contains(message, "without its palette") == (dir != quake_dir), "with the folder %q: %s", dir, message)
	}
}

// Quake shows the palette's last 32 colours at full brightness: only a material that gives off light may use them.
@(test)
quake_textures_glow_only_when_their_material_does :: proc(t: ^testing.T) {
	pal: quake.Palette
	for &c, i in pal do c = {u8(i / 2), u8(i / 2), u8(i / 2)}
	for &c in pal[quake.Q1_FULLBRIGHT:] do c = {255, 200, 120}
	s: scene.Scene
	defer scene.destroy(&s)
	tan := scene.Material{color = {1, 0.58, 0.19}, roughness = 1}
	_ = scene.add_material(&s, tan)
	tan.pattern = {kind = .Checker, color_b = {0, 0, 0}, scale = 1}
	_ = scene.add_material(&s, tan)
	tan.emission = {2, 1, 0.5}
	_ = scene.add_material(&s, tan)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	wad := quake.build_wad(&lvl, pal)
	defer delete(wad)
	for i in 0 ..< 3 {
		lump, ok := quake.read_wad2_lump(wad, i)
		if !testing.expect(t, ok, "a texture") do return
		bright := 0
		for c in wad[lump.offset + 40:][:lump.size - 40] do if c >= quake.Q1_FULLBRIGHT do bright += 1
		testing.expectf(t, (bright > 0) == (i == 2), "texture %d: %d texels at full brightness", i, bright)
	}
}
