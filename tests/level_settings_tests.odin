// SPDX-License-Identifier: GPL-2.0-or-later
// The Level drawer's choices: the game and Light with odinray go with the scene; the game folder
// and engine go in the settings file, which belongs to the computer.
package tests

import "core:strings"
import "core:testing"
import "src:scene"
import "src:scenefile"
import "src:sound"
import app "src:."

@(test)
level_game_and_bake_round_trip_through_the_scene_file :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, distance = 6, fov_y = 0.8}
	plain := scenefile.write(&s)
	defer delete(plain)
	testing.expect(t, !strings.contains(plain, "level game"), "Quake without baking, the default, writes nothing")

	s.level = {game = 2, bake = true}
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "level game q3 bake on"), "the game and baking are written")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "reads back: %s", msg)
	testing.expect_value(t, back.level, scene.Level_Settings{game = 2, bake = true})

	testing.expect(t, !strings.contains(text, "patterns"), "patterns that go on, the default, write nothing")
	s.level.shape_patterns = true
	shaped := scenefile.write(&s)
	defer delete(shaped)
	third: scene.Scene
	defer scene.destroy(&third)
	ok, msg = scenefile.read(shaped, &third)
	testing.expectf(t, ok, "reads back: %s", msg)
	testing.expect_value(t, third.level, s.level)

	s.level = {game = 3}
	oa := scenefile.write(&s)
	defer delete(oa)
	other: scene.Scene
	defer scene.destroy(&other)
	_, _ = scenefile.read(oa, &other)
	testing.expect_value(t, other.level, scene.Level_Settings{game = 3})

	bad, _ := strings.replace(text, "level game q3", "level game q9", 1, context.temp_allocator)
	wrong: scene.Scene
	defer scene.destroy(&wrong)
	ok, msg = scenefile.read(bad, &wrong)
	defer delete(msg)
	testing.expectf(t, !ok && strings.contains(msg, "unknown level game"), "an unknown game is refused: %s", msg)
}

@(test)
level_choices_are_one_undo_step :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	scene.set_level_settings(&s, &h, {game = 1})
	scene.set_level_settings(&s, &h, {game = 1})   // no change, no step
	testing.expect_value(t, h.at, 1)
	scene.set_level_settings(&s, &h, {game = 2, bake = true})
	scene.undo(&s, &h)
	testing.expect_value(t, s.level, scene.Level_Settings{game = 1})
	scene.undo(&s, &h)
	testing.expect_value(t, s.level, scene.Level_Settings{})
	scene.redo(&s, &h)
	scene.redo(&s, &h)
	testing.expect_value(t, s.level, scene.Level_Settings{game = 2, bake = true})
}

@(test)
game_folder_and_engine_are_kept_in_the_settings_file :: proc(t: ^testing.T) {
	path := test_temp_path(t, "level-settings.txt")
	testing.expect(t, app.save_palette_setting(path, "mint"), "a palette is saved first")
	folder := "/home/someone/Quake #2; games/id1"   // # and ; are kept in a path
	engine := "C:\\Games\\Quake II\\yquake2.exe"
	testing.expect(t, app.save_level_paths_to(path, folder, engine), "the paths are saved")
	loaded := sound.load_settings(path)
	testing.expect_value(t, sound.settings_game_folder(&loaded), folder)
	testing.expect_value(t, sound.settings_engine(&loaded), engine)
	testing.expect_value(t, sound.settings_palette(&loaded), "mint")
	testing.expect(t, loaded.enabled, "the sounds setting is kept")
	// Choosing only a folder later clears no other setting.
	testing.expect(t, app.save_level_paths_to(path, "/other/baseq2", engine), "saved again")
	loaded = sound.load_settings(path)
	testing.expect_value(t, sound.settings_game_folder(&loaded), "/other/baseq2")
	testing.expect_value(t, sound.settings_engine(&loaded), engine)
}
