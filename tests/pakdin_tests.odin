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
import "src:platform"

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
