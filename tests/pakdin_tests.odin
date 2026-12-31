// SPDX-License-Identifier: GPL-2.0-or-later
// The Pakdin window without a screen: mending a package up to Save, and closing with changes that are not saved.
package tests

import "base:runtime"
import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import app "src:."
import "src:meshio"
import "src:pakview"
import "src:games/quake"
import "src:games/quake3"
import "src:platform"
import "src:scene"
import "src:scenefile"
import suitewindow "src:texsuite/window"
import "src:texture"
import "src:unsaved"

@(private = "file")
FAN :: "textures/tower/fan.tga"

// Frames until nothing is read any more.
@(private = "file")
rest :: proc(t: ^testing.T, input := platform.Input{}) {
	app.pakdin.input = input
	began := time.tick_now()
	for time.tick_since(began) < 10 * time.Second {
		app.pakdin_frame(nil, nil)
		app.pakdin.input = {mouse_x = -1, mouse_y = -1}
		if !app.pakdin.open || !app.pakdin.view.again && app.pakdin.view.want == .None && !pakview.working(&app.pakdin.work) do return
		time.sleep(time.Millisecond)
	}
	testing.expect(t, false, "it never comes to rest")
}

// A package with a skin whose picture is missing.
@(private = "file")
tower :: proc(t: ^testing.T, dir: string) -> string {
	path, _ := filepath.join({dir, "tower.pk3"}, context.temp_allocator)
	s := &app.pakdin.state
	p, why := pakview.new_package(s, path)
	testing.expect_value(t, why, "")
	testing.expect_value(t, pakview.add_bytes(s, p, "models/tower/a.skin", transmute([]byte)string("body," + FAN + "\n")), "")
	testing.expect_value(t, pakview.save(s), "")
	return path
}

@(test)
pakdin_window_mends_a_package :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()   // its threads use it too
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	dir := test_temp_path(t, "pakdin")
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	app.pakdin_begin()
	defer app.pakdin_close()
	path := tower(t, dir)
	rest(t)
	s := &app.pakdin.state
	testing.expect_value(t, s.counts[.Missing], 1)

	// The missing picture is let go over the window.
	picture: [18 + 4 * 4 * 3]byte
	picture[2], picture[12], picture[14], picture[16] = 2, 4, 4, 24
	file, _ := filepath.join({dir, "new.tga"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(file, picture[:]) == nil)
	pakview.reveal(s, {kind = .Missing, pack = s.packs[0], name = FAN})
	append(&app.pakdin.win.dropped, strings.clone(file))
	rest(t, {dropped = true})
	testing.expect(t, s.counts[.Missing] == 0 && app.pakdin_unsaved(), "mended, but not saved")
	rest(t, {undo = true})
	testing.expect(t, s.counts[.Missing] == 1 && !app.pakdin_unsaved(), "taken back")
	pakview.reveal(s, {kind = .Missing, pack = s.packs[0], name = FAN})
	rest(t, {dropped = true})

	// OdinRay is asked to close: the question, and staying.
	app.pakdin_ask_quit()
	rest(t)
	testing.expect(t, app.pakdin.open && app.pakdin.quitting, "it asks first")
	rest(t, {leave = true})
	testing.expect(t, app.pakdin.open && !app.pakdin.quitting && !app.pakdin.quit_main && app.pakdin_unsaved(), "Escape keeps both open")

	rest(t, {save_scene = true})
	testing.expect(t, !app.pakdin_unsaved(), "saved")
	rest(t, {quit = true})
	testing.expect(t, !app.pakdin.open && !app.pakdin.quit_main, "nothing to ask: only this window closes")

	// Closed in the middle of reading, then opened again: the file holds the picture.
	app.pakdin_begin()
	testing.expect_value(t, pakview.open(&app.pakdin.state, path), "")
	app.pakdin_frame(nil, nil)
	app.pakdin_close()
	app.pakdin_begin()
	testing.expect_value(t, pakview.open(&app.pakdin.state, path), "")
	rest(t)
	testing.expect_value(t, app.pakdin.state.counts[.Missing], 0)
	testing.expect_value(t, len(app.pakdin.state.packs[0].members), 2)
}

// A map of one brush, two triangles, their shader and a player start.
@(private = "file")
little_map :: proc() -> []byte {
	entities := "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"info_player_deathmatch\"\n\"origin\" \"0 0 32\"\n}\n\x00"
	sizes := [17]int{len(entities), 72, 16, 36, 48, 0, 0, 40, 12, 6 * 8, 4 * 44, 6 * 4, 0, 104, 0, 0, 0}
	n := 8 + 17 * 8
	for s in sizes do n += (s + 3) / 4 * 4
	out := make([]byte, n, context.temp_allocator)
	put :: proc(b: []byte, at: int, v: $T) { v := v; copy(b[at:], (cast([^]byte)&v)[:size_of(T)]) }
	copy(out, "IBSP")
	put(out, 4, i32(46))
	starts: [17]int
	at := 8 + 17 * 8
	for s, i in sizes {
		starts[i] = at
		put(out, 8 + i * 8, i32(at))
		put(out, 12 + i * 8, i32(s))
		at += (s + 3) / 4 * 4
	}
	copy(out[starts[0]:], entities)
	copy(out[starts[1]:], FAN[:len(FAN) - 4])
	put(out, starts[2] + 8, f32(1))
	put(out, starts[3] + 4, [2]i32{-1, -1})
	put(out, starts[4], [2]i32{-1, -1})
	put(out, starts[7] + 28, i32(1))   // the world has one surface and one brush
	put(out, starts[7] + 36, i32(1))
	put(out, starts[8] + 4, i32(6))
	for corner, i in ([4][2]f32{{0, 0}, {64, 0}, {64, 64}, {0, 64}}) {
		put(out, starts[10] + i * 44, [3]f32{corner.x, corner.y, 0})
		put(out, starts[10] + i * 44 + 28, [3]f32{0, 0, 1})
	}
	for v, i in ([6]i32{0, 1, 2, 0, 2, 3}) do put(out, starts[11] + i * 4, v)
	s := starts[13]
	put(out, s + 4, i32(-1))
	put(out, s + 8, i32(1))
	put(out, s + 16, i32(4))
	put(out, s + 24, i32(6))
	put(out, s + 28, i32(-3))
	return out
}

@(test)
pakdin_level_goes_both_ways :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	dir := test_temp_path(t, "pakdin_level")
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	bsp, _ := filepath.join({dir, "Hall.bsp"}, context.temp_allocator)
	path := app.level_package(bsp)
	picture: [18 + 4 * 4 * 3]byte
	picture[2], picture[12], picture[14], picture[16] = 2, 4, 4, 24
	export :: proc(t: ^testing.T, path: string, entries: []quake3.Zip_Entry) {
		ok, why := quake3.write_pk3(path, entries)
		testing.expect(t, ok, why)
	}
	export(t, path, {{"maps/Hall.bsp", little_map()}})

	// Out of the scene: the new package with its map chosen.
	app.pakdin_begin()
	defer app.pakdin_close()
	app.pakdin_show_level(bsp, "q3")
	rest(t)
	s := &app.pakdin.state
	testing.expect(t, len(s.packs) == 1 && s.chosen.kind == .File && s.chosen.name == "maps/hall.bsp", "the map is chosen")
	testing.expect(t, s.counts[.Missing] == 1 && s.counts[.Damaged] == 0)

	// Exported again, now with the picture: refused while there are changes, else the window shows the new file.
	testing.expect_value(t, pakview.add_bytes(s, s.packs[0], "a.txt", {65}), "")
	testing.expect(t, strings.contains(app.pakdin_let_go(path), "not saved"), "unsaved changes stop the export")
	testing.expect(t, pakview.undo(s))
	testing.expect_value(t, app.pakdin_let_go(path), "")
	export(t, path, {{"maps/Hall.bsp", little_map()}, {FAN, picture[:]}})
	app.pakdin_take_back()
	rest(t)
	testing.expect(t, len(s.packs[0].members) == 2 && s.counts[.Missing] == 0, "read anew")

	// Mended and saved: the next export asks, also after a restart, and writes nothing until the answer.
	ask, why := app.export_ready(bsp, "q3", false)
	testing.expect(t, !ask && why == "", "as the last export left it")
	app.pakdin_take_back()
	testing.expect_value(t, pakview.add_bytes(s, s.packs[0], "a.txt", {65}), "")
	ask, why = app.export_ready(bsp, "q1", false)
	testing.expect(t, !ask && why == "", "a Quake export writes no package")
	ask, why = app.export_ready(bsp, "q3", true)
	testing.expect(t, strings.contains(why, "not saved"), "changes that wait stop it, whatever was answered")
	testing.expect_value(t, pakview.save(s), "")
	mended, _ := os.read_entire_file(path, context.temp_allocator)
	ask, why = app.export_ready(bsp, "q3", false)
	after, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, ask && why == "" && string(after) == string(mended), "asks, and the file is untouched")
	testing.expect_value(t, len(s.packs[0].members), 3)   // and still open
	ask, why = app.export_ready(bsp, "q3", true)
	testing.expect(t, !ask && why == "", "agreed")
	export(t, path, {{"maps/Hall.bsp", little_map()}, {FAN, picture[:]}})
	app.pakdin_take_back()
	testing.expect(t, !quake3.pk3_changed(path) && len(s.packs[0].members) == 2, "replaced")

	// Into the scene. The question about unsaved work is the main loop's, by the plan of the action.
	app.pakdin_show_level(bsp, "q3")
	app.pakdin.view.want = .Open_Map
	rest(t)
	testing.expect_value(t, app.want_file_action, app.File_Action.Level)
	app.want_file_action = .None
	testing.expect(t, app.plan_file_action(.Level, "", true, nil).needs_confirm)
	testing.expect_value(t, app.plan_file_action(.Level, "", false, nil).immediate.kind, app.File_Outcome_Kind.Open_Level)
	sc := scene.default_scene()
	defer scene.destroy(&sc)
	h: scene.History
	defer scene.history_destroy(&h)
	mark: unsaved.Mark
	selected: scene.Node_ID
	buf: [300]u8
	ok, message := app.perform_open_level(&sc, &h, &mark, &selected, buf[:])
	testing.expect(t, ok, message)
	starts, pictures := 0, 0
	for n in sc.nodes do if _, is_start := n.kind.(scene.Player_Start); is_start && !n.hidden do starts += 1
	for m in sc.meshes do for image in m.group_images do if image != "" do pictures += 1
	testing.expect(t, starts == 1 && pictures == 1, "the level with the package's picture")
	testing.expect(t, !unsaved.is_dirty(&sc, &h, &mark), "nothing to save yet")
	testing.expect_value(t, sc.level.game, app.GAME_Q3)

	// A damaged map leaves the scene alone.
	export(t, path, {{"maps/Hall.bsp", {1, 2, 3}}})
	count := len(sc.nodes)
	ok, message = app.perform_open_level(&sc, &h, &mark, &selected, buf[:])
	testing.expect(t, !ok && message != "" && len(sc.nodes) == count, "still the level from before")
}

@(test)
pakdin_play_asks_before_it_replaces_the_games_copy :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the Pakdin window is one
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	root := test_temp_path(t, "pakdin_play")
	defer os.remove_all(root)
	base, _ := filepath.join({root, ".q3a", "baseq3"}, context.temp_allocator)
	_ = os.make_directory_all(base)
	bsp, _ := filepath.join({root, "Hall.bsp"}, context.temp_allocator)
	from := app.level_package(bsp)
	to, _ := filepath.join({base, "Hall.pk3"}, context.temp_allocator)
	place := quake.Play_Place{home = root}
	export :: proc(t: ^testing.T, path, text: string) {
		ok, why := quake3.write_pk3(path, {{"textures/odinray_Hall/a.txt", transmute([]byte)text}})
		testing.expect(t, ok, why)
	}
	quiet :: proc(t: ^testing.T, place: quake.Play_Place, bsp: string, replace: bool, what: string) {
		ask, why := app.play_ready(place, "q3", bsp, replace)
		testing.expect(t, !ask && why == "", what)
	}
	export(t, from, "one")
	quiet(t, place, bsp, false, "nothing there yet")
	_, ok, why := quake.play_setup("q3", bsp, place)
	testing.expect(t, ok, why)
	export(t, from, "two")
	quiet(t, place, bsp, false, "as Play left it")

	// Mended there, as another program writes it: without odinray's mark.
	mended := quake3.build_pk3({{"textures/odinray_Hall/a.txt", {65}}})
	defer delete(mended)
	testing.expect(t, os.write_entire_file(to, mended) == nil)
	ask, _ := app.play_ready(place, "q3", bsp, false)
	testing.expect(t, ask, "it was changed")
	quiet(t, place, bsp, true, "agreed")
	quiet(t, {home = root, windows = true}, bsp, false, "no such folder: play_setup says so")
	// The same file on both sides is no loss, and another program's own is refused by play_setup.
	testing.expect(t, os.write_entire_file(from, mended) == nil)
	quiet(t, place, bsp, false, "the same on both sides")
	testing.expect(t, os.write_entire_file(to, "PK of the game") == nil)
	quiet(t, place, bsp, false, "not an odinray level")
	ask, _ = app.play_ready(place, "q1", bsp, false)
	testing.expect(t, !ask, "Quake reads no package")
}

@(test)
pakdin_pictures_go_both_ways :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	dir := test_temp_path(t, "pakdin_pictures")
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	app.pakdin_begin()
	defer app.pakdin_close()
	s := &app.pakdin.state
	RED, CLEAR_GREEN :: [4]u8{255, 0, 0, 255}, [4]u8{0, 255, 0, 9}
	solid := [4][4]u8{RED, RED, {0, 0, 255, 255}, {0, 0, 255, 255}}   // red above blue
	glass := [4][4]u8{RED, CLEAR_GREEN, RED, RED}
	bytes :: proc(p: ^[4][4]u8) -> []u8 { return (cast([^]u8)p)[:16] }
	holds :: proc(t: ^testing.T, name: string, want: ^[4][4]u8, loc := #caller_location) {
		p := app.pakdin.state.packs[0]
		for m, i in p.members do if !m.gone && m.key == name {
			data, err := pakview.read(p, i)
			testing.expect(t, err == nil, loc = loc)
			defer delete(data)
			w, h, rgba, ok := texture.decode_image(data, name)
			defer delete(rgba)
			testing.expect(t, ok && w == 2 && h == 2 && string(rgba) == string(bytes(want)), name, loc = loc)
			testing.expect(t, data[17] & 0x20 == 0, "rows from the bottom up, as the game reads them", loc = loc)
			return
		}
		testing.expect(t, false, name, loc = loc)
	}
	from: app.Package_File
	defer app.package_file_destroy(&from)
	testing.expect(t, strings.contains(app.pakdin_put_picture(bytes(&solid), 2, 2, "x", &from), "Open a package"), "nothing is open")

	// For the missing picture that is chosen.
	path := tower(t, dir)
	rest(t)
	pakview.reveal(s, {kind = .Missing, pack = s.missing[0].pack, name = FAN})
	app.pakdin_put_picture(bytes(&solid), 2, 2, "My Picture", &from)
	rest(t)
	holds(t, FAN, &solid)
	testing.expect_value(t, s.counts[.Missing], 0)

	// A new file, named at once; it is followed through that and a save.
	app.package_file_destroy(&from)
	app.pakdin_put_picture(bytes(&solid), 2, 2, "My Picture", &from)
	testing.expect(t, app.pakdin.view.naming && from.name == "textures/tower/my_picture.tga", from.name)
	testing.expect_value(t, pakview.rename(s, s.chosen, "textures/a/floor.tga"), "")
	app.suite.from, from = from, {}   // the suite holds the one that is followed every turn
	defer app.package_file_destroy(&app.suite.from)
	rest(t)
	testing.expect_value(t, pakview.save(s), "")
	rest(t)
	count := len(s.packs[0].members)
	app.pakdin_put_picture(bytes(&glass), 2, 2, "My Picture", &app.suite.from)
	holds(t, "textures/a/floor.tga", &glass)
	testing.expect_value(t, len(s.packs[0].members), count)
	testing.expect(t, pakview.undo(s))
	holds(t, "textures/a/floor.tga", &solid)

	// Out into the Texture suite, and back over the same file.
	app.package_file_destroy(&app.suite.from)
	sc := scene.default_scene()
	defer scene.destroy(&sc)
	h: scene.History
	defer scene.history_destroy(&h)
	app.suite_begin()
	defer { app.suite_close(&sc, &h); app.suite.quit_main = false }
	for m, i in s.packs[0].members do if m.key == FAN do pakview.reveal(s, {kind = .File, pack = s.packs[0], member = i, name = m.key})
	app.pakdin.view.want = .Open_Picture
	rest(t)
	app.suite_frame(&sc, &h, 0, true)
	st := app.suite.state
	testing.expect(t, string(suitewindow.finished_picture(st).pixels) == string(bytes(&solid)) && app.suite.from.name == FAN, app.suite.from.name)
	st.picture_request = .Into_Package
	before := len(s.steps)
	app.suite_frame(&sc, &h, 0, true)
	testing.expect(t, len(s.steps) == before + 1 && len(s.packs[0].members) == count, "replaced, not added")
	testing.expect(t, strings.contains(suitewindow.status_string(st), FAN), suitewindow.status_string(st))
	holds(t, FAN, &solid)
	testing.expect(t, os.exists(path))
	// From a package that can't be changed it goes into the one above, and nowhere when there is none.
	game := s.packs[0]
	game.locked = "it belongs to the game"
	before = len(s.steps)
	testing.expect(t, strings.contains(app.pakdin_put_picture(bytes(&glass), 2, 2, "x", &app.suite.from), "can be changed") && len(s.steps) == before)
	high, _ := pakview.new_package(s, fmt.tprintf("%s/z.pk3", dir))
	app.pakdin_put_picture(bytes(&glass), 2, 2, "x", &app.suite.from)
	testing.expect(t, len(high.members) == 1 && high.members[0].key == FAN && app.suite.from.pack == high.path, "over it")
	game.locked, high.locked = "", "it belongs to the game"
	testing.expect(t, strings.contains(app.pakdin_put_picture(bytes(&solid), 2, 2, "x", &app.suite.from), "can be changed"), "one below doesn't count")
	// Another texture in the suite has nothing to do with that file.
	opened, _ := suitewindow.open_picture(st, 2, 2, bytes(&glass), "other")
	for _ in 0 ..< 3 do app.suite_frame(&sc, &h, 0, true)
	testing.expect(t, opened && (app.suite.from.pack == "" || suitewindow.picture_waiting(st)), "let go")
}

@(test)
pakdin_models_go_both_ways :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	dir := test_temp_path(t, "pakdin_models")
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	app.pakdin_begin()
	defer app.pakdin_close()
	s := &app.pakdin.state
	key_of :: proc(name: string) -> int {
		for m, i in app.pakdin.state.packs[0].members do if !m.gone && m.key == name do return i
		return -1
	}
	near :: proc(a, b: scene.Vec3) -> bool { return max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z)) < 0.02 }

	// A box of two parts, one with a picture and one without; twice as big, mirrored and turned, with a second frame.
	sc := scene.default_scene()
	defer scene.destroy(&sc)
	h: scene.History
	defer scene.history_destroy(&h)
	box := scene.mesh_box({1, 2, 3})
	append(&box.groups, strings.clone("lid"))
	box.faces[0].group = 1
	red := make([]u8, 16)
	for i := 0; i < 16; i += 4 do red[i], red[i + 3] = 255, 255
	texture.texture_register_painted("pakdin-models-red", 2, 2, red)
	quake.model_picture(&box, 1, strings.clone("pakdin-models-red"))
	quake.model_picture(&box, 0, strings.clone(""))
	frame := make([dynamic]scene.Vec3)
	for p in box.positions do append(&frame, p + {0, 1, 0})
	append(&box.frames, frame)
	node := app.add_read_model(&sc, nil, box, "My Box")
	n := scene.find_node(&sc, node)
	n.xform.scale = {-2, 2, 2}
	n.xform.position = {5, 6, 7}
	sc.materials[n.material].color = {0, 0, 1}
	testing.expect(t, strings.contains(app.pakdin_put_model(&sc, n), "Open a package"), "nothing is open")

	path := tower(t, dir)
	_ = path
	rest(t)
	count := len(s.packs[0].members)
	said := app.pakdin_put_model(&sc, n)
	testing.expect(t, strings.contains(said, "In tower.pk3 as models/tower/my_box.md3"), said)
	testing.expect(t, len(s.packs[0].members) == count + 3 && len(s.steps) == 1, "a model and two pictures, one change")
	rest(t)
	data, pictures, wears, why := pakview.read_model(s, s.chosen, context.temp_allocator)
	testing.expect_value(t, why, "")
	m, ok, wrong := quake.read_md3(data)
	defer scene.mesh_destroy(&m)
	testing.expect(t, ok && len(m.groups) == 2 && len(m.frames) == 1, wrong)
	lo, hi := scene.mesh_bounds(m)
	testing.expect(t, near(lo, {-32, -64, -96}) && near(hi, {32, 64, 96}), "as big as in the scene, in its own middle")
	testing.expect(t, near(m.frames[0][0] - m.positions[0], {0, 64, 0}), "the frame too")
	for f in m.faces {
		a := m.positions[m.corners[f.first].vertex]
		testing.expect(t, linalg.dot(scene.mesh_face_direction(m, m.positions[:], f), a) > 0, "its faces still look out")
	}
	testing.expect(t, len(pictures) == 2 && len(wears) == 2 && wears[0] != wears[1], "each part has its own")
	for name, i in m.groups {
		w, high, rgba, read := texture.decode_image(pictures[wears[i]], name)
		defer delete(rgba)
		testing.expect(t, read && w > 0 && high > 0 && rgba[0] == 0 && rgba[2] == (0 if name == "lid" else 255), "tinted as in the scene")
	}

	// Again: the same files, and it says so by name. One undo is the first one again.
	said = app.pakdin_put_model(&sc, n)
	testing.expect(t, strings.contains(said, "Replaced") && strings.contains(said, "models/tower/my_box.md3") && len(s.packs[0].members) == count + 3, said)
	testing.expect(t, strings.contains(string(app.pakdin.view.message[:app.pakdin.view.message_len]), "models/tower/my_box.md3"))
	testing.expect(t, pakview.undo(s) && len(s.steps) == 1)
	rest(t)

	// Back into a scene: one undo step, as big as it was, with the pictures in the scene itself.
	pakview.reveal(s, {kind = .File, pack = s.packs[0], member = key_of("models/tower/my_box.md3"), name = "models/tower/my_box.md3"})
	nodes := len(sc.nodes)
	app.pakdin.view.want = .Open_Model
	testing.expect_value(t, app.pakdin_frame(&sc, &h, free = false), 0)
	app.pakdin.view.want = .Open_Model
	made := app.pakdin_frame(&sc, &h)
	testing.expect(t, made != 0 && len(sc.nodes) == nodes + 1)
	back := scene.find_node(&sc, made)
	mesh := scene.find_mesh(&sc, back.kind.(scene.Shape).(scene.Mesh_Ref).mesh)
	lo, hi = scene.mesh_bounds(mesh^)
	testing.expect(t, back.name == "my_box" && near((hi - lo) * back.xform.scale, {2, 4, 6}))
	testing.expect(t, scene.undo(&sc, &h) && h.at == 0 && scene.redo(&sc, &h), "one undo step")
	file := fmt.tprintf("%s/kept.odinray", dir)
	testing.expect(t, meshio.save_scene_meshes(&sc, file) && scenefile.save(file, &sc))
	app.pakdin_close()
	app.pakdin_begin()
	loaded: scene.Scene
	defer scene.destroy(&loaded)
	read, load_why := scenefile.load(file, &loaded)
	testing.expect(t, read, load_why)
	if read {
		again := &loaded.meshes[len(loaded.meshes) - 1]
		testing.expect(t, len(again.groups) == 2 && len(again.frames) == 1)
		for name, g in again.groups {
			tex, there, bad := texture.load_mesh_group(again, g)
			testing.expect(t, there && tex.width > 0 && tex.pixels[2] == (0 if name == "lid" else 255), bad)
		}
	}

	// What the game would refuse is found before it goes in, and nothing goes in that can't be written.
	s = &app.pakdin.state
	_, why = pakview.new_package(s, fmt.tprintf("%s/b.pk3", dir))
	ball := scene.mesh_from_shape(scene.Sphere{radius = 1}, scene.Shape_Detail{segments = 56}) or_else {}
	big := app.add_read_model(&sc, nil, ball, "Ball")
	n = scene.find_node(&sc, big)
	testing.expect(t, app.export_row_applies(&sc, .Package, big))
	over := app.check_over(&sc, n, scene.find_mesh(&sc, n.kind.(scene.Shape).(scene.Mesh_Ref).mesh), n.kind.(scene.Shape).(scene.Mesh_Ref).mesh, .Package)
	testing.expect(t, over.count == 1 && over.splits)
	app.export_do(&sc, .Package, big)
	testing.expect(t, app.check_box.open && app.check_box.row == .Package && len(s.packs[0].members) == 0, "the Check box asks first")
	app.check_box = {}
	n.xform.scale = {900, 900, 900}
	said = app.pakdin_put_model(&sc, n)
	testing.expect(t, strings.contains(said, "Not put into the package") && strings.contains(said, "511 units") && len(s.packs[0].members) == 0, said)
}

@(test)
packed_game_window :: proc(t: ^testing.T) {
	dir := scratch(t)
	defer cleanup(t, dir)
	path := fmt.tprintf("%s/without-extension", dir)
	dest := fmt.tprintf("%s/another", dir)
	small_game(t, path, "MZ test")
	s: pakview.State
	pakview.init(&s)
	defer pakview.destroy(&s)
	v := pakview.View{s = &s}
	defer pakview.view_destroy(&v)
	pakview.answer(&v, .Open_Packages, {path})
	if !testing.expect(t, len(s.packs) == 1 && s.packs[0].game && s.packs[0].locked == "") do return
	p := s.packs[0]
	testing.expect(t, pakview.add_bytes(&s, p, "LICENSES.TXT", nil) != "")
	ref := pakview.Ref{pack = p, member = 1, name = "licenses.txt", kind = .File}
	testing.expect(t, pakview.remove(&s, ref) != "" && pakview.rename(&s, ref, "lost.txt") != "")
	testing.expect(t, pakview.add_bytes(&s, p, "A.TXT", transmute([]byte)string("edited")) == "")
	pakview.answer(&v, .Save, nil)
	testing.expect(t, v.game == p && v.box == .Game)
	pakview.answer(&v, .Save_As, nil)
	testing.expect(t, pakview.unsaved(&v))
	pakview.answer(&v, .Save, nil)
	pakview.answer(&v, .Save_As, {dest})
	testing.expect(t, p.game && same_path(p.path, dest) && !pakview.unsaved(&v))
	pakview.answer(&v, .Open_Packages, {path})
	if !testing.expect(t, len(s.packs) == 2) do return
	for q, i in s.packs {
		b, err := pakview.read(q, 0)
		defer delete(b)
		testing.expect(t, err == nil && string(b) == ("edited" if i == 0 else "one"))
	}
	files, why := quake3.CORE_BOXER.open(dest)
	testing.expect(t, files != nil && why == "", why)
	if files != nil do quake3.CORE_BOXER.close(files)
	testing.expect(t, len(quake3.CORE_BOXER.sources(dest)) == 1)

	installer := fmt.tprintf("%s/other.exe", dir)
	zip := fixture()
	b := make([]byte, len(zip)+2, context.temp_allocator)
	copy(b, "MZ")
	copy(b[2:], zip[:])
	testing.expect(t, os.write_entire_file(installer, b) == nil)
	pakview.answer(&v, .Open_Packages, {installer})
	if !testing.expect(t, len(s.packs) == 3) do return
	other := s.packs[2]
	testing.expect(t, !other.game && other.locked != "" && pakview.add_bytes(&s, other, "blocked", nil) != "")
	data, err := pakview.read(other, 0)
	defer delete(data)
	testing.expect(t, err == nil && string(data) == "a")
}

@(test)
incomplete_export_is_visible :: proc(t: ^testing.T) {
	job := app.Export_Job_State{state = .Done}
	job.message_len = copy(job.message_buf[:], "models left out: worldspawn")
	buf: [120]byte
	testing.expect(t, strings.contains(app.export_job_state_text(&job, buf[:]), "Incomplete"))
}
