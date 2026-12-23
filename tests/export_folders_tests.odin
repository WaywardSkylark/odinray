// SPDX-License-Identifier: GPL-2.0-or-later
// The Pictures folder and the odinray folder: unset (beside the scene), set, cleared, missing,
// remembered in a settings file of the test's own, and the replace-only-our-files rule there.
package tests

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:levels"
import "src:scene"
import "src:sound"
import "src:ui"

@(test)
export_folders_default_set_clear_and_missing :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the settings path and the folders are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old_settings := app.folds_settings_path
	defer app.folds_settings_path = old_settings
	defer for f in app.Export_Folder do app.export_folder_lens[f] = 0
	root := test_temp_path(t, "exports")
	settings := strings.concatenate({root, "-settings.ini"}, context.temp_allocator)
	app.folds_settings_path = settings
	for f in app.Export_Folder do app.export_folder_lens[f] = 0

	// Unset: beside the scene file, as always.
	scene_dir := filepath.dir(string(app.path_buf[:app.path_len])) if app.path_len > 0 else ""
	for kind in app.Export_Kind {
		dir, ok, _ := app.export_dir(kind, "Quake")
		testing.expectf(t, ok && dir == scene_dir, "%v unset goes beside the scene: %q", kind, dir)
	}

	// Set: the odinray folder holds Games/<game>/Maps, Games/<game>/Models and Models, made on use.
	testing.expect(t, os.make_directory_all(root) == nil, "the test folder")
	pictures, _ := filepath.join({root, "shots"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(pictures) == nil, "the pictures folder")
	testing.expect(t, app.set_export_folder(.Odinray, root), "remembered in the settings file")
	testing.expect(t, app.set_export_folder(.Pictures, pictures), "both remembered")
	maps, _, _ := app.export_dir(.Level, "Unreal Tournament")
	want_maps, _ := filepath.join({root, "Games", "Unreal Tournament", "Maps"}, context.temp_allocator)
	testing.expectf(t, maps == want_maps && os.is_dir(maps), "levels: %s", maps)
	player, _, _ := app.export_dir(.Player, app.player_game(app.GAME_OA))
	want_player, _ := filepath.join({root, "Games", "OpenArena", "Models"}, context.temp_allocator)   // the system's own separators
	testing.expectf(t, player == want_player && os.is_dir(player), "player models: %s", player)
	model, _, _ := app.export_dir(.Model)
	want_model, _ := filepath.join({root, "Models"}, context.temp_allocator)
	testing.expectf(t, model == want_model, "models: %s", model)
	shot, _, _ := app.export_dir(.Picture)
	testing.expect(t, shot == pictures, "pictures go to the Pictures folder")
	back, read_ok := sound.read_settings(settings)
	testing.expect(t, read_ok && sound.settings_export_folder(&back, int(app.Export_Folder.Odinray)) == root &&
		sound.settings_export_folder(&back, int(app.Export_Folder.Pictures)) == pictures, "the settings file has both")

	// The box and the lines fit their words, with long folders set.
	for size in ([2][2]int{{1024, 600}, {1536, 864}}) {
		fb := make([]u32, size.x * size.y)
		defer delete(fb)
		c := ui.Context{framebuffer = fb, w = size.x, h = size.y}
		app.draw_settings_page(&c)
		for kind in app.Export_Kind do app.export_folder_line(&c, kind, 48, 300, 142, "Quake III Arena")
		testing.expectf(t, c.labels_cut == 0, "%v: %q is cut", size, c.label_cut)
	}

	// A picture is never saved over a file already there.
	shots := 0
	taken, _ := filepath.join({pictures, "odinray-001.png"}, context.temp_allocator)
	_ = os.write_entire_file(taken, transmute([]u8)string("mine"))
	next, next_ok, _ := app.next_picture_path(&shots)
	testing.expectf(t, next_ok && filepath.base(next) == "odinray-002.png", "the next free number: %s", next)

	// Missing: a plain message, and nothing made anywhere else.
	gone, _ := filepath.join({root, "gone"}, context.temp_allocator)
	app.set_export_folder(.Odinray, gone)
	_, missing_ok, why := app.export_dir(.Level, "Quake")
	testing.expect(t, !missing_ok && strings.contains(why, "missing") && strings.contains(why, gone), "a missing folder is said plainly")
	testing.expect(t, !os.exists(gone), "and not made")

	// Clear: back beside the scene, and gone from the settings file.
	app.set_export_folder(.Odinray, "")
	app.set_export_folder(.Pictures, "")
	dir, ok, _ := app.export_dir(.Model)
	testing.expect(t, ok && dir == scene_dir, "cleared: beside the scene again")
	cleared, _ := sound.read_settings(settings)
	testing.expect(t, sound.settings_export_folder(&cleared, 0) == "" && sound.settings_export_folder(&cleared, 1) == "", "cleared in the settings file")

	// No settings file (every other test): a choice works but nothing is written.
	app.folds_settings_path = ""
	before, _ := os.read_entire_file(settings, context.temp_allocator)
	testing.expect(t, !app.set_export_folder(.Odinray, root), "not remembered without a settings file")
	after, _ := os.read_entire_file(settings, context.temp_allocator)
	testing.expect(t, string(before) == string(after), "nothing written")
	app.set_export_folder(.Odinray, "")
}

@(test)
export_folder_keeps_the_replace_rule :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old_settings := app.folds_settings_path
	defer app.folds_settings_path = old_settings
	defer for f in app.Export_Folder do app.export_folder_lens[f] = 0
	app.folds_settings_path = ""
	root := test_temp_path(t, "odinray-folder")
	testing.expect(t, os.make_directory_all(root) == nil, "the folder")
	app.set_export_folder(.Odinray, root)

	s := scene.default_scene()
	defer scene.destroy(&s)
	s.level.game = app.GAME_UT99
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	out, ok, why := app.level_output_path(&s)
	want_maps, _ := filepath.join({root, "Games", "Unreal Tournament", "Maps"}, context.temp_allocator)
	testing.expectf(t, ok && filepath.dir(out) == want_maps, "the level goes in the game's Maps: %s %s", out, why)
	done, message := app.export_level_description(&lvl, "ut99", out, "")
	delete(message)
	t3d := strings.concatenate({out[:len(out) - len(".bsp")], ".t3d"}, context.temp_allocator)
	testing.expectf(t, done && os.exists(t3d), "written there: %s", t3d)
	again, message2 := app.export_level_description(&lvl, "ut99", out, "")
	delete(message2)
	testing.expect(t, again, "its own file is written over")

	// Someone else's file of that name in the chosen folder is left alone.
	_ = os.write_entire_file(t3d, transmute([]u8)string("Begin Map\nEnd Map\n"))
	refused, message3 := app.export_level_description(&lvl, "ut99", out, "")
	defer delete(message3)
	testing.expect(t, !refused && strings.contains(message3, "not written by odinray"), "a stranger's file is never replaced")
}
