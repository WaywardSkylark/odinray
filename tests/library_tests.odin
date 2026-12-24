// SPDX-License-Identifier: GPL-2.0-or-later
// The Library drawer: a folder of 200 models opens fast, search narrows, what is added is a copy
// that remembers its file, and adding to the library never writes over anything.
package tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import app "src:."
import "src:meshio"
import "src:panellayout"
import "src:scene"
import "src:scenefile"
import "src:sound"
import "src:texture"
import "src:ui"

@(private = "file")
LIBRARY_CUBE :: "v -1 0 -1\nv 1 0 -1\nv 1 0 1\nv -1 0 1\nv -1 2 -1\nv 1 2 -1\nv 1 2 1\nv -1 2 1\nf 1 2 3 4\nf 8 7 6 5\nf 1 5 6 2\nf 2 6 7 3\nf 3 7 8 4\nf 4 8 5 1\n"

@(private = "file")
put_file :: proc(t: ^testing.T, path, text: string) {
	_ = os.make_directory_all(filepath.dir(path))
	testing.expectf(t, os.write_entire_file(path, transmute([]u8)text) == nil, "wrote %s", path)
}

// A library in a folder of the test's own; take it down with library_test_end.
@(private = "file")
library_test_begin :: proc(t: ^testing.T, name: string) -> (root: string) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)   // other tests empty the picture cache
	sync.mutex_lock(&PANEL_TEST_LOCK)     // always taken after it
	root = test_temp_path(t, name)
	_ = os.make_directory_all(root)
	app.folds_settings_path = fmt.tprintf("%s/settings/settings.txt", root)
	_ = os.make_directory_all(filepath.dir(app.folds_settings_path))
	app.library_folder_lens = {}
	app.export_folder_lens = {}
	return
}
@(private = "file")
library_test_end :: proc() {
	app.library_close()
	app.library_folder_lens = {}
	app.export_folder_lens = {}
	app.folds_settings_path = ""
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}
@(private = "file")
list_all :: proc() { for !app.library.listed do app.library_list() }
@(private = "file")
search_for :: proc(text: string) -> int {
	app.library.search_len = copy(app.library.search[:], text)
	return len(app.library_shown())
}

@(test)
library_of_200_models_opens_fast_and_narrows :: proc(t: ^testing.T) {
	root := library_test_begin(t, "lib200")
	defer library_test_end()
	models := fmt.tprintf("%s/models", root)
	for i in 0 ..< 200 do put_file(t, fmt.tprintf("%s/%s/thing%d.obj", models, "Chairs" if i % 2 == 0 else "Tables", i), LIBRARY_CUBE)
	put_file(t, fmt.tprintf("%s/readme.txt", models), "not a model")
	ok, why := app.set_library_folder(models)
	testing.expectf(t, ok && why == "", "the folder is taken: %s", why)
	settings, read := sound.read_settings(app.folds_settings_path)
	testing.expect(t, read && string(settings.library_folders[0][:settings.library_folder_lens[0]]) == models, "and remembered")
	again, _ := app.set_library_folder(models)
	testing.expect(t, !again, "but not twice")

	// The first time every picture is drawn; the second time all 200 come from their files.
	app.library_open()
	list_all()
	testing.expectf(t, len(app.library.items) == 200, "200 models, got %d", len(app.library.items))
	for &item in app.library.items {
		app.library_picture_make(&item)
		testing.expectf(t, item.state == .Ready, "%s has a picture", item.name)
	}
	start := time.now()
	app.library_open()
	list_all()
	for &item in app.library.items do testing.expect(t, app.library_picture_read(&item), "the picture was kept")
	took := time.duration_seconds(time.since(start))
	testing.expectf(t, took < 1, "opened again, with every picture, in %.3f s", took)

	different := false
	for p in app.library.items[0].picture do if p != app.library.items[0].picture[0] do different = true
	testing.expect(t, different, "the picture shows something")

	testing.expect(t, search_for("") == 200, "no search: all")
	testing.expectf(t, search_for("thing1") == 111, "thing1, 10-19 and 100-199: %d", search_for("thing1"))
	testing.expect(t, search_for("THING19") == 11, "narrower, in any case")
	testing.expect(t, search_for("chair") == 100, "a folder's name works too")
	testing.expect(t, search_for("nothing") == 0, "and nothing")
	search_for("")
	testing.expectf(t, len(app.library.categories) == 3, "All and two folders: %v", app.library.categories[:])
	app.library.category = 2
	testing.expect(t, len(app.library_shown()) == 100, "one folder")

	// A changed file is drawn again.
	put_file(t, app.library.items[0].path, LIBRARY_CUBE + "v 9 9 9\n")
	app.library_open()
	list_all()
	testing.expect(t, !app.library_picture_read(&app.library.items[0]), "a changed file's old picture is not used")
	testing.expect(t, app.library_picture_read(&app.library.items[1]), "the others are")
}

@(test)
library_model_added_is_a_copy :: proc(t: ^testing.T) {
	root := library_test_begin(t, "libcopy")
	defer library_test_end()
	file := fmt.tprintf("%s/models/cube.obj", root)
	put_file(t, file, LIBRARY_CUBE)
	app.set_library_folder(fmt.tprintf("%s/models", root))
	app.library_open()
	list_all()
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	at := h.at
	id, ok := app.library_add(&s, &h, app.library.items[0], {5, 0, 3}, 0)
	testing.expect(t, ok && scene.undo(&s, &h) && h.at == at && scene.redo(&s, &h), "one undo step")
	lo, hi, _ := app.node_bounds(&s, id)
	testing.expectf(t, abs(lo.y) < 1e-4 && abs((lo.x + hi.x) / 2 - 5) < 1e-4 && abs((lo.z + hi.z) / 2 - 3) < 1e-4, "stands where it was put: %v %v", lo, hi)
	ref, _ := app.mesh_ref_of(scene.find_node(&s, id))
	m := scene.find_mesh(&s, ref.mesh)
	testing.expectf(t, same_path(m.library, file) && m.source == "", "remembers its file, and has none of its own yet: %q %q", m.library, m.source)

	// Edited and saved: the library's file is as it was, and the scene has its own.
	before := scene.mesh_edit_begin(&s, ref.mesh)
	m.positions[0].x -= 1
	scene.mesh_edit_commit(&s, &h, ref.mesh, before)
	saved := fmt.tprintf("%s/room.odinray", root)
	testing.expect(t, meshio.save_scene_meshes(&s, saved) && scenefile.save(saved, &s), "saved")
	now, _ := os.read_entire_file(file, context.temp_allocator)
	testing.expect(t, string(now) == LIBRARY_CUBE, "the library's copy is untouched")

	// The library file goes: the scene opens whole, lists it, and can be told where it is.
	os.remove(file)
	back: scene.Scene
	defer scene.destroy(&back)
	loaded, why := scenefile.load(saved, &back)
	defer delete(why)
	testing.expectf(t, loaded && len(back.meshes) == 1, "opens without the library: %s", why)
	if len(back.meshes) != 1 do return
	testing.expect(t, same_path(back.meshes[0].library, file) && back.meshes[0].positions[0].x == -2, "with the edit, and the file it came from")
	app.library_find_missing(&back)
	testing.expect(t, app.library.missing_count == 1 && same_path(app.library.missing, file), "the missing file is listed")
	moved := fmt.tprintf("%s/moved.obj", root)
	put_file(t, moved, LIBRARY_CUBE)
	app.library_relink(&back, moved)
	testing.expect(t, app.library.missing_count == 0 && back.meshes[0].library == moved, "and found again")
}

@(test)
library_keeps_things_and_materials :: proc(t: ^testing.T) {
	root := library_test_begin(t, "libkeep")
	defer library_test_end()
	app.set_library_folder(root)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	ball := s.nodes[1].id
	red := s.materials[s.nodes[1].material]
	// Painted on, once in the pattern and once in the graph: each gets a file of its own.
	painted := fmt.tprintf("libkeep painted %p", &s)
	pixels := make([]u8, 2 * 2 * 4, runtime.heap_allocator())
	for &v in pixels do v = 200
	{
		context.allocator = runtime.heap_allocator()   // the cache outlives this test
		texture.texture_register_painted(painted, 2, 2, pixels)
	}
	red.pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(painted)}
	red.graph.count, red.graph.out[.Colour] = 1, 1
	red.graph.nodes[0] = {kind = .Picture, pattern = red.pattern}
	s.materials[s.nodes[1].material] = red
	first, ok, why := app.library_keep(&s, ball, false)
	testing.expectf(t, ok, "kept: %s", why)
	second, ok2, _ := app.library_keep(&s, ball, false)
	testing.expectf(t, ok2 && first != second && os.exists(first) && os.exists(second), "a second one gets a name of its own: %s", second)
	look, ok3, _ := app.library_keep(&s, ball, true)
	testing.expect(t, ok3 && strings.has_suffix(look, scenefile.MATERIAL_EXT), "its material")

	app.library_open()
	list_all()
	own, _, _ := scenefile.load_material(look)
	for p in scene.material_pictures(&own) {
		file := scene.picture_name(p.picture)
		testing.expectf(t, file != painted && os.exists(file) && strings.contains(file, "Materials"), "its picture has its own file: %s", file)
	}
	testing.expect(t, len(scene.material_pictures(&own)) == 2 && s.materials[s.nodes[1].material] == red, "both pictures, and the scene's material is as it was")
	testing.expectf(t, len(app.library.items) == 3, "all three are listed: %d", len(app.library.items))
	for &item in app.library.items {
		app.library_picture_make(&item)
		testing.expectf(t, item.state == .Ready, "%s has a picture", item.name)
	}
	room := scene.default_scene()
	defer scene.destroy(&room)
	rh: scene.History
	defer scene.history_destroy(&rh)
	room.materials[room.nodes[1].material].color = {0, 0, 1}
	// Found however its path is spelled.
	thing, stuff := app.library_find(first), app.library_find(look)
	other, _ := strings.replace(first, "Things", "Things/../Things", 1, context.temp_allocator)
	testing.expect(t, thing != nil && stuff != nil && app.library_find(other) == thing && app.library_find("") == nil, "what was kept is in the list")
	if thing == nil || stuff == nil do return
	id, added := app.library_add(&room, &rh, thing^, {4, 0, 0}, 0)
	n := scene.find_node(&room, id)
	testing.expect(t, added && n != nil && len(room.nodes) == 3 && room.materials[n.material].color == red.color, "the thing, in its own material, with no second ground")
	target := room.nodes[1].id
	_, on_nothing := app.library_add(&room, &rh, stuff^, {}, 0)
	testing.expect(t, !on_nothing, "a material needs a thing")
	_, on := app.library_add(&room, &rh, stuff^, {}, target)
	testing.expect(t, on && room.materials[room.nodes[1].material].color == red.color && room.materials[room.nodes[1].material].graph.count == 1, "the material goes on the thing")
	scene.undo(&room, &rh)
	testing.expect(t, room.materials[room.nodes[1].material].color == {0, 0, 1}, "one undo takes it off")
	scenes := make(map[string]bool, context.temp_allocator)
	scenes["/a/room"] = true
	testing.expect(t, app.library_side_file("/a/room-mesh2-group0.png", scenes) && !app.library_side_file("/a/room-red.obj", scenes), "a scene's own files are part of it")
}

@(test)
library_animated_model_keeps_its_frames :: proc(t: ^testing.T) {
	root := library_test_begin(t, "libframes")
	defer library_test_end()
	s: scene.Scene
	defer scene.destroy(&s)
	m := scene.mesh_box({1, 1, 1})
	frame := make([dynamic]scene.Vec3)
	for p in m.positions do append(&frame, p + {0, 1, 0})
	append(&m.frames, frame)
	id := scene.add_mesh(&s, m)
	scene.add_node(&s, "Flag", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id})), {}, scene.add_material(&s, {color = {1, 1, 1}}))
	path := fmt.tprintf("%s/flag.odinray", root)
	testing.expect(t, meshio.save_scene_meshes(&s, path), "saved")
	back, ok, _ := meshio.load_mesh(s.meshes[0].source)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok && len(back.frames) == 1, "the frame is in %s", s.meshes[0].source)
}

@(test)
library_drawer_picks_adds_and_fits :: proc(t: ^testing.T) {
	root := library_test_begin(t, "libdrawer")
	defer library_test_end()
	for i in 0 ..< 9 do put_file(t, fmt.tprintf("%s/models/cube%d.obj", root, i), LIBRARY_CUBE)
	app.set_library_folder(fmt.tprintf("%s/models", root))
	W, H :: 640, 360
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H}
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	old_tab := app.panel_tab
	defer app.panel_tab = old_tab
	app.panel_tab = panellayout.TAB_ADD
	app.library_open()
	list_all()
	sel := scene.Node_ID(0)
	step :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: ^scene.Node_ID, x, y: int, down, pressed, released: bool) {
		c.pointer = {x = x, y = y, down = down, pressed = pressed, released = released}
		sel^ = app.draw_panel(c, s, h, sel^)
	}
	step(&c, &s, &h, &sel, 0, 0, false, false, false)
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
	testing.expect(t, app.library.want != "" && app.library_work(&s, true) == false && app.library.want != "", "no drawing while busy")
	testing.expect(t, app.library_work(&s, false) && app.library.want == "", "then one picture")

	// Press the first one, let go: picked. Add puts it in.
	x, y := panellayout.CONTENT_X + 20, app.LIBRARY_GRID_Y + 20
	step(&c, &s, &h, &sel, x, y, true, true, false)
	step(&c, &s, &h, &sel, x, y, false, false, true)
	testing.expect(t, strings.has_suffix(app.library.picked, "cube0.obj") && len(s.nodes) == 2, "picked, and not added yet")
	add_y := panellayout.tray_top(H, app.tray_open) - 44 + 9
	step(&c, &s, &h, &sel, panellayout.CONTENT_X + 10, add_y, true, true, false)
	step(&c, &s, &h, &sel, panellayout.CONTENT_X + 10, add_y, false, false, true)
	testing.expect(t, len(s.nodes) == 3 && sel == s.nodes[2].id, "Add puts it in and picks it")
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)

	// Dragged into the view: on the ground under the pointer.
	view := app.view_area(W, H)
	dx, dy := view.x + view.w / 2, view.y + view.h * 3 / 4
	step(&c, &s, &h, &sel, x, y, true, true, false)
	step(&c, &s, &h, &sel, dx, dy, true, false, false)
	step(&c, &s, &h, &sel, dx, dy, false, false, true)
	testing.expect(t, len(s.nodes) == 4, "dropped in the view")
	ground, _ := scene.ray_at_height(scene.camera_ray(s.camera, f32(dx) / W, f32(dy) / H, f32(W) / H), 0)
	lo, hi, _ := app.node_bounds(&s, sel)
	testing.expectf(t, abs((lo.x + hi.x) / 2 - ground.x) < 1e-3 && abs((lo.z + hi.z) / 2 - ground.z) < 1e-3, "under the pointer: %v %v, %v", lo, hi, ground)

	// Another tool leaves the library.
	app.panel_tab = panellayout.TAB_SHAPE
	step(&c, &s, &h, &sel, 0, 0, false, false, false)
	testing.expect(t, !app.library.on, "another tool closes it")
}

@(test)
library_pictures_let_go_of_what_they_loaded :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	root := test_temp_path(t, "libborrow")
	_ = os.make_directory_all(root)
	names: [3]string
	for &n, i in names {
		n, _ = filepath.join({root, fmt.tprintf("p%d.png", i)}, context.temp_allocator)   // as the cache spells it
		testing.expect(t, app.save_png(n, {0xFF0000, 0xFF00, 0xFF, 0xFFFFFF}, 2, 2), "a picture")
	}
	context.allocator = runtime.heap_allocator()   // the cache outlives this test, and so must what is put in it
	mine, _, _ := texture.texture_load(names[0])
	texture.texture_borrow_begin()
	again, _, _ := texture.texture_load(names[0])
	texture.texture_load(names[1])
	shared, _, _ := texture.texture_load(names[2])
	other := fmt.tprintf("%s/other", root)
	texture.texture_alias(other, shared)
	texture.texture_borrow_end()
	testing.expect(t, again == mine && texture.texture_lookup(names[0]) == mine, "one held before stays")
	testing.expect(t, texture.texture_lookup(names[1]) == nil, "one loaded for the thumbnail goes")
	testing.expect(t, texture.texture_lookup(names[2]) == nil && texture.texture_lookup(other) == shared && shared.width == 2, "one with another name stays under that")
}
