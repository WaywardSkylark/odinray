// SPDX-License-Identifier: GPL-2.0-or-later
// Paths inside the files odinray writes: with /, and relative inside the scene's folder, so a scene
// comes back the same on every system and after its folder has moved.
package tests

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:lib/savefile"
import "src:scene"
import "src:scenefile"

@(test)
paths_in_files_are_written_with_slashes :: proc(t: ^testing.T) {
	testing.expect_value(t, savefile.written_path(`C:\models\a b.png`, windows = true, allocator = context.temp_allocator), "C:/models/a b.png")
	testing.expect_value(t, savefile.written_path(`C:/models\a.png`, windows = true, allocator = context.temp_allocator), "C:/models/a.png")
	testing.expect_value(t, savefile.written_path(`odd\name.png`, windows = false, allocator = context.temp_allocator), `odd\name.png`)
}

@(test)
picture_paths_come_back_from_a_scene :: proc(t: ^testing.T) {
	root := test_temp_path(t, "room")
	testing.expect(t, os.make_directory_all(root) == nil, "the folder")
	s := scene.default_scene()
	defer scene.destroy(&s)
	// One picture inside the scene's folder and one outside it; neither file is there just now.
	names := [2]string{test_temp_path(t, "room/sub/gone.png"), test_temp_path(t, "elsewhere.png")}
	for name, i in names do s.materials[i].pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(name)}
	text := scenefile.write(&s, context.temp_allocator, root)
	testing.expect(t, strings.contains(text, `picture "sub/gone.png"`), "inside: from the scene's folder on")
	testing.expect(t, strings.contains(text, `/elsewhere.png"`) && !strings.contains(text, `\`), "outside: the whole path, with /")

	path := test_temp_path(t, "room/a.odinray")
	testing.expect(t, scenefile.save(path, &s), "saved")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, message := scenefile.load(path, &back)
	defer delete(message)
	testing.expectf(t, ok, "opens: %s", message)
	for name, i in names {
		native, _ := filepath.clean(name, context.temp_allocator)   // the system's own spelling: a picture is found by its name
		testing.expect_value(t, scene.picture_name(back.materials[i].pattern.picture), native)
	}
	testing.expect_value(t, scenefile.write(&back, context.temp_allocator, root), text)
}

@(test)
a_models_material_file_names_its_picture_with_slashes :: proc(t: ^testing.T) {
	picture := test_temp_path(t, "maps/wall.png")
	testing.expect(t, os.make_directory_all(test_temp_path(t, "maps")) == nil && os.write_entire_file(picture, []u8{1}) == nil, "a picture in a folder")
	m := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&m)
	append(&m.group_images, strings.clone(picture))
	testing.expect(t, meshio.save_obj(test_temp_path(t, "box.obj"), m), "saved")
	mtl, _ := os.read_entire_file(test_temp_path(t, "box.odinray.mtl"), context.temp_allocator)
	testing.expectf(t, strings.contains(string(mtl), "map_Kd maps/wall.png\n"), "%s", string(mtl))
}
