// SPDX-License-Identifier: GPL-2.0-or-later
// The Texture suite tied to the scene: what is painted there shows on the object, undo and saving
// know about it, and a picture opened again has its layers back.
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:platform"
import "src:scene"
import "src:scenefile"
import "src:texsuite"
import suitewindow "src:texsuite/window"
import "src:texture"
import sdl "vendor:sdl3"

@(private = "file")
Desk :: struct {
	s:      scene.Scene,
	h:      scene.History,
	a, b:   scene.Node_ID,   // two boxes of one material
	folder: string,
}

@(private = "file")
desk_begin :: proc(t: ^testing.T, d: ^Desk, name: string) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	d.folder = test_temp_path(t, name)
	_ = os.make_directory_all(d.folder)
	d.s = scene.default_scene()
	mat := scene.add_material(&d.s, {color = {1, 1, 1}, roughness = 0.7})
	d.a = scene.add_node(&d.s, "A", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
	d.b = scene.add_node(&d.s, "B", scene.Shape(scene.Box{size = {1, 1, 1}}), {3, 0, 0}, mat)
	app.suite_begin()
}

@(private = "file")
desk_end :: proc(d: ^Desk) {
	app.suite_close(&d.s, &d.h)
	app.suite.quit_main = false
	app.suite_layers_clear()
	scene.history_destroy(&d.h)
	scene.destroy(&d.s)
	app.path_len, app.safe_len = 0, 0
	app.export_folder_lens = {}
	_ = os.remove_all(d.folder)
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

@(private = "file")
turn :: proc(d: ^Desk, input := platform.Input{}, selected: scene.Node_ID = 0, free := true) -> bool {
	app.suite.input = input
	app.suite.settle = 1
	return app.suite_frame(&d.s, &d.h, selected, free)
}

// The picture a thing's material shows, and its pixels.
@(private = "file")
shown :: proc(d: ^Desk, id: scene.Node_ID) -> (name: string, tex: ^texture.Texture) {
	p := d.s.materials[scene.find_node(&d.s, id).material].pattern
	if p.kind != .Picture do return
	name = scene.picture_name(p.picture)
	return name, texture.texture_lookup(name)
}

// Whether the thing shows just what the suite has open.
@(private = "file")
same :: proc(d: ^Desk, id: scene.Node_ID) -> bool {
	_, tex := shown(d, id)
	return tex != nil && slice.equal(tex.pixels, suitewindow.finished_picture(app.suite.state).pixels)
}

// A stroke of the brush across the open texture, held for a few turns.
@(private = "file")
stroke :: proc(d: ^Desk, y: int) {
	st := app.suite.state
	st.tool = .Brush
	ox, oy := suitewindow.canvas_origin(st)
	at := [2]f32{f32(ox + suitewindow.zoomed(8, st.zoom)), f32(oy + suitewindow.zoomed(y, st.zoom))}
	turn(d, {mouse_x = at.x, mouse_y = at.y, pressed = true, held = true})
	for i in 1 ..= 3 do turn(d, {mouse_x = at.x + f32(i * 6), mouse_y = at.y, held = true, drag_x = 6})
	turn(d, {mouse_x = at.x + 18, mouse_y = at.y, released = true})
	turn(d)
}

@(test)
suite_paints_on_the_object_it_was_used_on :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_live")
	defer desk_end(&d)
	testing.expect(t, !app.suite_use(&d.s, &d.h, 0), "nothing selected")
	testing.expect_value(t, d.h.at, 0)

	testing.expect(t, app.suite_use(&d.s, &d.h, d.a))
	testing.expect_value(t, d.h.at > 0, true)
	testing.expect(t, same(&d, d.a), "the object wears it")
	b_name, _ := shown(&d, d.b)
	testing.expect(t, b_name == "", "the other thing with that material keeps its look")

	// A stroke shows while it is made and is one undo step.
	steps := d.h.at
	stroke(&d, 20)
	testing.expect(t, same(&d, d.a), "the stroke shows")
	testing.expect_value(t, d.h.at, steps + 1)
	_, tex := shown(&d, d.a)
	painted := slice.clone(tex.pixels, context.temp_allocator)
	testing.expect(t, scene.undo(&d.s, &d.h))
	testing.expect(t, !slice.equal(tex.pixels, painted), "undo takes it off the object")
	turn(&d)
	testing.expect(t, !slice.equal(tex.pixels, painted), "and it stays off until something new is painted")
	testing.expect(t, scene.redo(&d.s, &d.h))
	testing.expect(t, slice.equal(tex.pixels, painted))

	// On a second object: the same picture, so both follow.
	testing.expect(t, app.suite_use(&d.s, &d.h, d.b))
	stroke(&d, 30)
	testing.expect(t, same(&d, d.a) && same(&d, d.b), "both follow")
	testing.expect(t, !app.suite_use(&d.s, &d.h, d.b), "it is there already")

	// While the main window asks something, the scene is left alone; afterwards it catches up.
	suitewindow.set_seed(app.suite.state, 77)
	testing.expect(t, !turn(&d, free = false) && !same(&d, d.a), "not under a question")
	testing.expect(t, turn(&d) && same(&d, d.a), "afterwards")
}

@(test)
suite_lets_go_of_a_picture_that_is_no_longer_there :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_untie")
	defer desk_end(&d)
	app.suite_use(&d.s, &d.h, d.a)
	for scene.undo(&d.s, &d.h) {}
	at := d.h.at
	stroke(&d, 20)
	testing.expect_value(t, d.h.at, at)
	testing.expect(t, len(d.h.edits) > at, "what was undone can still be redone")
	name, _ := shown(&d, d.a)
	testing.expect_value(t, name, "")
}

@(test)
suite_gives_a_picture_its_layers_back :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_layers")
	defer desk_end(&d)
	st := app.suite.state
	layers := len(st.doc.layers)
	testing.expect(t, layers > 1, "the first texture has layers")
	app.suite_use(&d.s, &d.h, d.a)
	stroke(&d, 20)
	layers = len(st.doc.layers)

	// Another texture is made, then this one is opened from the object again.
	app.suite_edit(&d.s, &d.h, app.suite_place_of(&d.s, scene.find_node(&d.s, d.a)))
	suitewindow.create_new_document(st, 32, 32)
	turn(&d)
	testing.expect(t, !app.suite.at.on, "the new one is on nothing")
	stroke(&d, 10)
	st.dirty = false
	ok, why := app.suite_edit(&d.s, &d.h, app.suite_place_of(&d.s, scene.find_node(&d.s, d.a)))
	testing.expect(t, ok, why)
	turn(&d)
	testing.expect_value(t, len(st.doc.layers), layers)
	testing.expect(t, app.suite.at.on && same(&d, d.a), "tied again")
	stroke(&d, 40)
	testing.expect(t, same(&d, d.a), "and live")

	// Saved, closed, and opened as if in a new session: the layers come from beside the picture.
	path := fmt.tprintf("%s/room.odinray", d.folder)
	app.path_len = copy(app.path_buf[:], path)
	buf: [512]u8
	saved, message := app.try_save(&d.s, buf[:])
	testing.expect(t, saved && !strings.contains(message, "could not"), message)
	name, _ := shown(&d, d.a)
	testing.expectf(t, strings.contains(name, "suite_layers") && os.is_file(name), "the picture is a file: %s", name)
	testing.expect(t, os.is_file(fmt.tprintf("%s%s", name, app.SUITE_LAYERS_EXT)), "with its layers beside it")
	stroke(&d, 50)
	testing.expect(t, same(&d, d.a), "saving does not cut the tie")
	app.try_save(&d.s, buf[:])
	app.suite_close(&d.s, &d.h)
	app.suite_layers_clear()
	texture.texture_cache_clear()
	again: scene.Scene
	loaded, lwhy := scenefile.load(path, &again)
	testing.expect(t, loaded, lwhy)
	scene.history_destroy(&d.h)
	d.h = {}
	scene.destroy(&d.s)
	d.s = again
	for &n in d.s.nodes do if n.name == "A" do d.a = n.id
	app.suite_begin()
	ok, why = app.suite_edit(&d.s, &d.h, app.suite_place_of(&d.s, scene.find_node(&d.s, d.a)))
	testing.expect(t, ok, why)
	turn(&d)
	testing.expect_value(t, len(app.suite.state.doc.layers), layers)

	// Its file is never written to by painting: the object gets a picture of its own.
	name, _ = shown(&d, d.a)
	file, _ := os.read_entire_file(name, context.temp_allocator)
	stroke(&d, 30)
	now, _ := shown(&d, d.a)
	after, _ := os.read_entire_file(name, context.temp_allocator)
	testing.expect(t, now != name && slice.equal(file, after) && same(&d, d.a), "the file stays as it was")
	testing.expect(t, scene.undo(&d.s, &d.h) && d.h.at == 0, "one undo step, the copy included")
	testing.expect(t, scene.redo(&d.s, &d.h) && same(&d, d.a))

	// Painted on elsewhere, the layers no longer make the picture: it opens flat.
	app.suite_close(&d.s, &d.h)
	_, tex := shown(&d, d.a)
	tex.pixels[0] ~= 255
	tex.version += 1
	app.suite_begin()
	app.suite_edit(&d.s, &d.h, app.suite_place_of(&d.s, scene.find_node(&d.s, d.a)))
	turn(&d)
	testing.expect_value(t, len(app.suite.state.doc.layers), 1)
}

@(test)
suite_paints_on_a_models_own_picture :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_model")
	defer desk_end(&d)
	testing.expect(t, app.make_editable(&d.s, &d.h, d.a), "the box is a model now")
	ref, _ := app.mesh_ref_of(scene.find_node(&d.s, d.a))
	m := scene.find_mesh(&d.s, ref.mesh)
	pixels := make([]u8, 16 * 16 * 4)
	slice.fill(pixels, 255)
	texture.texture_register_painted("suite-model.png", 16, 16, pixels)
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	delete(m.group_images[0])
	m.group_images[0] = strings.clone("suite-model.png")

	place := app.suite_place_of(&d.s, scene.find_node(&d.s, d.a))
	testing.expect(t, place.material == -1 && place.mesh == ref.mesh && place.group == 0, "its own picture, not its material's")
	ok, why := app.suite_edit(&d.s, &d.h, place)
	testing.expect(t, ok, why)
	turn(&d)
	stroke(&d, 8)
	pic := suitewindow.finished_picture(app.suite.state)
	tex := texture.texture_lookup("suite-model.png")
	testing.expect(t, pic.width == 16 && slice.equal(tex.pixels, pic.pixels) && !slice.contains(tex.pixels, 254), "painted in place")

	// A texture of another size takes its place, and undo brings the old one back.
	suitewindow.create_new_document(app.suite.state, 32, 32)
	turn(&d)
	testing.expect(t, app.suite_use(&d.s, &d.h, d.a))
	m = scene.find_mesh(&d.s, ref.mesh)
	testing.expect(t, m.group_images[0] != "suite-model.png" && texture.texture_lookup(m.group_images[0]).width == 32)
	testing.expect(t, scene.undo(&d.s, &d.h))
	testing.expect_value(t, scene.find_mesh(&d.s, ref.mesh).group_images[0], "suite-model.png")
}

@(test)
suite_question_comes_before_odinray_closes :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_quit")
	defer desk_end(&d)
	st := app.suite.state
	quit := platform.Input{quit = true}

	suitewindow.set_seed(st, 5)
	app.suite.quitting = true   // as suite_poll sets it
	turn(&d, quit)
	testing.expect(t, app.suite.open && app.suite.quitting && suitewindow.is_asking(st), "it asks")
	click :: proc(d: ^Desk, x, y: int) {
		turn(d, {mouse_x = f32(x), mouse_y = f32(y), pressed = true, held = true})
		turn(d, {mouse_x = f32(x), mouse_y = f32(y), released = true})
	}
	no, away := suitewindow.UNSAVED_CANCEL_RECT, suitewindow.UNSAVED_DONT_SAVE_RECT
	click(&d, no.x + 5, no.y + 5)
	testing.expect(t, app.suite.open && !app.suite.quitting && !app.suite.quit_main, "Cancel keeps both open")
	app.suite.quitting = true
	turn(&d, quit)
	click(&d, away.x + 5, away.y + 5)
	testing.expect(t, !app.suite.open && app.suite.quit_main, "Don't save goes on closing OdinRay")

	// What is on an object is kept with it: no question.
	app.suite_begin()
	suitewindow.set_seed(app.suite.state, 6)
	app.suite_use(&d.s, &d.h, d.a)
	turn(&d, quit)
	testing.expect(t, !app.suite.open && len(app.suite_layers) == 1, "closed, its layers kept")
}

@(test)
suite_adds_to_the_library_without_writing_over :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_library")
	defer desk_end(&d)
	_, none, why := app.suite_to_library()
	testing.expect(t, !none && why != "", "no library folder")
	app.export_folder_lens[.Odinray] = copy(app.export_folder_bufs[.Odinray][:], d.folder)
	first, ok, message := app.suite_to_library()
	testing.expect(t, ok, message)
	second, ok2, message2 := app.suite_to_library()
	testing.expect(t, ok2 && first != second, message2)
	for path in ([]string{first, second}) {
		tex, read, wrong := texture.texture_load(path)
		testing.expect(t, read && slice.equal(tex.pixels, suitewindow.finished_picture(app.suite.state).pixels), wrong)
		doc, has := app.suite_find_layers(path, tex)
		testing.expect(t, has && len(doc.layers) == len(app.suite.state.doc.layers), "the layers are beside it")
		texsuite.doc_destroy(&doc)
	}
}

@(test)
suite_asks_about_a_texture_the_scene_let_go_of :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_let_go")
	defer desk_end(&d)
	quit := platform.Input{quit = true}
	away := suitewindow.UNSAVED_DONT_SAVE_RECT
	for how in 0 ..< 4 {
		stroke(&d, 20)
		app.suite_use(&d.s, &d.h, d.a)
		if how == 3 {   // OdinRay's cross, then Cancel in its own question: that leaves no mark behind
			win: platform.Window
			app.suite.quit_main = true
			raw := app.suite_poll(&win, &d.s, false)
			testing.expect(t, raw.quit && !app.suite.quitting, "on an object there is nothing to ask")
		}
		switch how {
		case 0, 3: for scene.undo(&d.s, &d.h) {}
		case 1:
			mat := d.s.materials[scene.find_node(&d.s, d.a).material]
			mat.pattern = {}
			scene.set_material(&d.s, &d.h, scene.find_node(&d.s, d.a).material, mat)
		case 2:
			stroke(&d, 30)
			scene.undo(&d.s, &d.h)   // one stroke only: it is still on the object, but looks different
		}
		turn(&d, quit)
		testing.expectf(t, app.suite.open && suitewindow.is_asking(app.suite.state), "case %d: closing asks", how)
		turn(&d, {mouse_x = f32(away.x + 5), mouse_y = f32(away.y + 5), pressed = true, held = true})
		turn(&d, {mouse_x = f32(away.x + 5), mouse_y = f32(away.y + 5), released = true})
		testing.expectf(t, !app.suite.open && len(app.suite_layers) == 0, "case %d: closed, and no layers kept that make another picture", how)
		app.suite_begin()
	}
}

@(test)
suite_shows_what_the_object_shows_after_an_undo :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_undone")
	defer desk_end(&d)
	app.suite_use(&d.s, &d.h, d.a)
	layers := len(app.suite.state.doc.layers)
	path := fmt.tprintf("%s/room.odinray", d.folder)
	app.path_len = copy(app.path_buf[:], path)
	buf: [512]u8
	app.try_save(&d.s, buf[:])
	name, _ := shown(&d, d.a)
	beside := fmt.tprintf("%s%s", name, app.SUITE_LAYERS_EXT)
	good, _ := os.read_entire_file(beside, context.temp_allocator)
	testing.expect(t, len(good) > 0, "the layers are beside the picture")

	// A stroke undone in the main window: saving leaves the layers that still fit alone.
	stroke(&d, 20)
	scene.undo(&d.s, &d.h)
	turn(&d)
	app.try_save(&d.s, buf[:])
	after, _ := os.read_entire_file(beside, context.temp_allocator)
	testing.expect(t, slice.equal(good, after), "the file is as it was")

	app.suite_close(&d.s, &d.h)
	app.suite_begin()
	ok, why := app.suite_edit(&d.s, &d.h, app.suite_place_of(&d.s, scene.find_node(&d.s, d.a)))
	testing.expect(t, ok, why)
	turn(&d)
	testing.expect(t, same(&d, d.a), "the undone stroke does not come back")
	testing.expect_value(t, len(app.suite.state.doc.layers), layers)
}

@(test)
suite_closes_while_a_file_dialog_never_answers :: proc(t: ^testing.T) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	d: Desk
	desk_begin(t, &d, "suite_dialog")
	defer desk_end(&d)
	sdl.SetHintWithPriority(sdl.HINT_VIDEO_DRIVER, "dummy", .OVERRIDE)
	sdl.SetHintWithPriority(sdl.HINT_RENDER_DRIVER, "software", .OVERRIDE)
	win, ok := platform.open("main", 100, 100, 100, 100)
	defer platform.close(&win)
	ok2: bool
	app.suite.win, ok2 = platform.open("suite", suitewindow.WINDOW_W, suitewindow.WINDOW_H, suitewindow.WINDOW_W, suitewindow.WINDOW_H)
	testing.expect(t, ok && ok2 && sdl.GetCurrentVideoDriver() == "dummy", "both windows open")
	st := app.suite.state
	suitewindow.set_seed(st, 5)
	no := suitewindow.UNSAVED_CANCEL_RECT
	for main_cross in ([2]bool{false, true}) {
		// As suite_dialogs leaves it once the dialog is asked for.
		st.native_pending, app.suite.sent = true, .Open_Document
		late := platform.dialog_begin_for_test(.Open, &app.suite.win)
		testing.expect(t, late != 0, "a dialog can open")
		if main_cross {
			app.suite.quit_main = true
			testing.expect(t, !app.suite_poll(&win, &d.s, false).quit, "the suite's question comes first")
			app.suite_frame(&d.s, &d.h, 0, true)
		} else do turn(&d, {quit = true})
		testing.expect(t, app.suite.open && st.modal == .Confirm_Unsaved && !st.native_pending, "it asks about the texture")
		testing.expect_value(t, app.suite.quitting, main_cross)
		platform.dialog_answer_for_test(late, "/late.texlab")
		turn(&d)
		testing.expect(t, st.modal == .Confirm_Unsaved, "the late answer goes nowhere")
		turn(&d, {mouse_x = f32(no.x + 5), mouse_y = f32(no.y + 5), pressed = true, held = true})
		turn(&d, {mouse_x = f32(no.x + 5), mouse_y = f32(no.y + 5), released = true})
		testing.expect(t, app.suite.open && !suitewindow.is_asking(st) && !app.suite.quitting, "Cancel keeps both open")
	}
	// A new dialog works.
	st.native_pending, app.suite.sent = true, .Open_Document
	platform.dialog_answer_for_test(platform.dialog_begin_for_test(.Open, &app.suite.win), "/none/there.texlab")
	turn(&d)
	testing.expect(t, !st.native_pending && app.suite.sent == .None, "its answer arrives")
}

@(test)
suite_requests_wait_for_the_main_windows_question :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_waits")
	defer desk_end(&d)
	app.export_folder_lens[.Odinray] = copy(app.export_folder_bufs[.Odinray][:], d.folder)
	app.suite.state.picture_request = .Add_To_Library
	turn(&d, free = false)
	testing.expect(t, !os.is_dir(fmt.tprintf("%s/Textures", d.folder)), "not under a question")
	turn(&d)
	testing.expect(t, os.is_dir(fmt.tprintf("%s/Textures", d.folder)), "afterwards")
}

@(test)
suite_large_textures_are_tied_like_small_ones :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "suite_large")
	defer desk_end(&d)
	st := app.suite.state
	SIZE :: 512
	pixels := make([]u8, SIZE * SIZE * 4)
	defer delete(pixels)
	for i in 0 ..< SIZE * SIZE do pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2], pixels[i * 4 + 3] = u8(i), u8(i >> 8), 90, 255
	png, made := texture.texture_png(&{width = SIZE, height = SIZE, pixels = pixels})
	path := fmt.tprintf("%s/./wall.png", d.folder)   // not how the picture is held: as with / on Windows
	testing.expect(t, made && os.write_entire_file(path, png) == nil)
	m := d.s.materials[scene.find_node(&d.s, d.a).material]
	m.pattern = {kind = .Picture, picture = scene.picture_intern(path), scale = 1}
	scene.set_material(&d.s, &d.h, scene.find_node(&d.s, d.a).material, m)

	settle :: proc(d: ^Desk) {
		for i := 0; i < 5000 && (i < 3 || !suitewindow.picture_done(app.suite.state)); i += 1 do turn(d)
		turn(d)
	}
	steps := d.h.at
	ok, message := app.suite_edit(&d.s, &d.h, app.suite_place_of(&d.s, scene.find_node(&d.s, d.a)))
	testing.expect(t, ok, message)
	settle(&d)
	name, _ := shown(&d, d.a)
	testing.expect(t, d.h.at == steps && name == path, "opening it changes nothing in the scene")

	// Layers that take a while, so that the stroke ends before the picture is drawn.
	for _ in 0 ..< 3 do texsuite.doc_add_layer(&st.doc, .Corrosion)
	suitewindow.doc_changed(st)
	settle(&d)
	testing.expect(t, same(&d, d.a), "the object follows")
	name, _ = shown(&d, d.a)
	testing.expect(t, name != path, "on a picture of its own: the file is not written to")
	steps = d.h.at
	stroke(&d, 100)
	settle(&d)
	testing.expect(t, same(&d, d.a), "and the stroke")
	testing.expect_value(t, d.h.at, steps + 1)
	testing.expect(t, scene.undo(&d.s, &d.h) && scene.redo(&d.s, &d.h) && same(&d, d.a))

	// Closed before it is drawn: the object still gets all of it.
	suitewindow.set_seed(st, 13)
	want := texsuite.render(&st.doc)
	defer delete(want)
	turn(&d, {quit = true})
	testing.expect(t, !app.suite.open, "on the object, so there is no question")
	_, tex := shown(&d, d.a)
	testing.expect(t, tex != nil && slice.equal(tex.pixels, want), "all of it")
}
