// SPDX-License-Identifier: GPL-2.0-or-later
// The Pakdin window without a screen: mending a package up to Save, and closing with changes that are not saved.
// What the views themselves do is tested in Pakdin.
package tests

import "base:runtime"
import "core:crypto/hash"
import "core:encoding/hex"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import app "src:."
import "src:pakview"
import "src:games/quake"
import "src:games/quake3"
import "src:platform"
import "src:scene"
import "src:unsaved"

@(private = "file")
FAN :: "textures/tower/fan.tga"

// Frames until nothing is read any more.
@(private = "file")
rest :: proc(t: ^testing.T, input := platform.Input{}) {
	app.pakdin.input = input
	began := time.tick_now()
	for time.tick_since(began) < 10 * time.Second {
		app.pakdin_frame()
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
	app.pakdin_frame()
	app.pakdin_close()
	app.pakdin_begin()
	testing.expect_value(t, pakview.open(&app.pakdin.state, path), "")
	rest(t)
	testing.expect_value(t, app.pakdin.state.counts[.Missing], 0)
	testing.expect_value(t, len(app.pakdin.state.packs[0].members), 2)
}

// src/pakview and src/store are changed in Pakdin and copied with tools/take-pakview.sh.
@(test)
pakview_is_an_unchanged_copy :: proc(t: ^testing.T) {
	root, _ := filepath.join({#directory, ".."}, context.temp_allocator)
	at, _ := filepath.join({root, "src", "pakview", "VERSION"}, context.temp_allocator)
	list, err := os.read_entire_file(at, context.temp_allocator)
	if !testing.expect(t, err == nil, "VERSION is there") do return
	seen := 0
	for line in strings.split_lines(string(list), context.temp_allocator)[1:] {
		if len(line) < 67 do continue
		file, _ := filepath.join({root, line[66:]}, context.temp_allocator)
		data, bad := os.read_entire_file(file, context.temp_allocator)
		testing.expectf(t, bad == nil, "%s is there", line[66:])
		text, _ := strings.remove_all(string(data), "\r", context.temp_allocator)   // a checkout can change the line ends
		sum := hex.encode(hash.hash_string(.SHA256, text, context.temp_allocator), context.temp_allocator)
		testing.expectf(t, string(sum) == line[:64], "%s is as in Pakdin", line[66:])
		seen += 1
	}
	files := 0
	for folder in ([2]string{"src/pakview", "src/store"}) {
		dir, _ := filepath.join({root, folder}, context.temp_allocator)
		all, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
		for f in all do if strings.has_suffix(f.name, ".odin") do files += 1
	}
	testing.expect_value(t, seen, files)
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
