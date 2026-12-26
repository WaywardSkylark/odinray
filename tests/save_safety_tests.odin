// SPDX-License-Identifier: GPL-2.0-or-later
// Saving never loses the user's work: settings kept, originals untouched, old files survive a
// failed write, long paths refused, unreadable settings left alone.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import app "src:."
import "src:meshio"
import "src:lib/savefile"
import "src:scene"
import "src:sound"

@(test)
saved_scene_keeps_render_mode_and_level :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.render_mode = .Game_Light
	s.level = {game = 2, bake = true}
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, kept.render_mode == .Game_Light, "the render mode is saved")
	testing.expect(t, kept.level == scene.Level_Settings{game = 2, bake = true}, "the level settings are saved")
}

@(test)
saving_never_rewrites_an_imported_model :: proc(t: ^testing.T) {
	scene_path := test_temp_path(t, "room.odinray")
	user_obj := test_temp_path(t, "someones-model.obj")
	side_glb := test_temp_path(t, "room-mesh1.glb")
	original := "# someone's model\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"
	testing.expect(t, os.write_entire_file(user_obj, transmute([]u8)original) == nil, "the user's model is written")

	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	m.source = strings.clone(user_obj)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	_ = scene.mesh_add_face(&m, {0, 1, 2}, [][2]f32{{0, 0}, {1, 0}, {0, 1}}, 0)
	append(&m.groups, strings.clone("part"))
	id := scene.add_mesh(&s, m)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}})
	scene.add_node(&s, "Model", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, mat)
	mesh := scene.find_mesh(&s, id)
	mesh.saved = mesh.version - 1   // edited since import

	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "the scene's meshes save")
	testing.expectf(t, same_path(scene.find_mesh(&s, id).source, side_glb), "the edit goes to a side file: %s", scene.find_mesh(&s, id).source)
	testing.expect(t, os.exists(side_glb), "the side file is written")
	back, _ := os.read_entire_file(user_obj, context.temp_allocator)
	testing.expect(t, string(back) == original, "the imported file is untouched")
}

@(test)
a_failed_save_leaves_the_old_file :: proc(t: ^testing.T) {
	path := test_temp_path(t, "kept.txt")
	testing.expect(t, savefile.write(path, transmute([]u8)string("old")) == nil, "first save")
	testing.expect(t, savefile.write(path, transmute([]u8)string("new")) == nil, "a save replaces the file")
	data, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, string(data) == "new", "with the new content")
	testing.expect(t, !os.exists(strings.concatenate({path, ".tmp"}, context.temp_allocator)), "and leaves no temporary file")

	// A temporary file that cannot be written (a folder in its place) fails the save...
	blocked := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	testing.expect(t, os.make_directory(blocked) == nil, "block the temporary file")
	defer os.remove(blocked)
	testing.expect(t, savefile.write(path, transmute([]u8)string("lost")) != nil, "the save reports the failure")
	data, _ = os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, string(data) == "new", "...and the old file is still whole")
}

@(test)
a_too_long_path_is_refused_not_cut :: proc(t: ^testing.T) {
	buf: [app.PATH_CAP]u8
	long := strings.repeat("a", app.PATH_CAP, context.temp_allocator)
	for req in ([]app.Dialog_Request{.Open_Scene, .Save_Scene, .Save_As_Scene, .Import_Model, .Game_Folder, .Engine_Path}) {
		out := app.apply_file_dialog(req, long, false, buf[:])
		testing.expectf(t, out.kind == .Path_Too_Long, "%v refuses a path longer than it can keep", req)
	}
	fits := strings.repeat("b", app.PATH_CAP - len(".odinray") - 1, context.temp_allocator)
	out := app.apply_file_dialog(.Save_Scene, fits, false, buf[:])
	testing.expect(t, out.kind == .Save_To && out.path == strings.concatenate({fits, ".odinray"}, context.temp_allocator), "the longest path that fits is kept whole")
}

@(test)
unreadable_settings_are_not_overwritten :: proc(t: ^testing.T) {
	// A settings "file" that exists but cannot be read (here a folder) must not get the defaults.
	path := test_temp_path(t, "settings.txt")
	testing.expect(t, os.make_directory(path) == nil, "an unreadable settings file")
	defer os.remove(path)
	_, ok := sound.read_settings(path)
	testing.expect(t, !ok, "the read failure is reported")
	testing.expect(t, !app.save_level_paths_to(path, "C:/games/quake", ""), "the folder setting is not saved over it")
	testing.expect(t, !app.save_palette_setting(path, "mint"), "nor the palette")
	testing.expect(t, os.is_dir(path), "the file is left as it was")

	missing := test_temp_path(t, "none.txt")
	_, ok = sound.read_settings(missing)
	testing.expect(t, ok, "a missing settings file reads fine as the defaults")
}
