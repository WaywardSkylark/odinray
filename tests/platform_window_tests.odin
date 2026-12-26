// SPDX-License-Identifier: GPL-2.0-or-later
// Several windows, one event queue: each window gets its own events and nothing of the other's.
// SDL's dummy video driver stands in for the screen, so no window is ever shown.
package tests

import "core:sync"
import "core:testing"
import sdl "vendor:sdl3"
import "src:platform"

@(private = "file")
Two :: struct {
	main, suite: platform.Window,
	third:       platform.Window,   // open in the second run of each test, and never touched
	t:           ^testing.T,
	id:          [2]sdl.WindowID,
	at:          u64,   // the time given to the next key, in nanoseconds
}

// Runs body with two windows open, then again with a third one that must notice nothing.
@(private = "file")
with_windows :: proc(t: ^testing.T, body: proc(t: ^testing.T, two: ^Two)) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	for with_third in ([2]bool{false, true}) {
		// Set anew each time: closing the last window ends SDL, and it forgets them.
		sdl.SetHintWithPriority(sdl.HINT_VIDEO_DRIVER, "dummy", .OVERRIDE)
		sdl.SetHintWithPriority(sdl.HINT_RENDER_DRIVER, "software", .OVERRIDE)
		two := Two{t = t}
		ok, ok2: bool
		ok3 := true
		two.main, ok = platform.open("main", 200, 100, 100, 50)
		if with_third do two.third, ok3 = platform.open("third", 100, 100, 100, 100)
		two.suite, ok2 = platform.open("suite", 100, 100, 100, 100)
		testing.expect(t, ok && ok2 && ok3, "the windows open")
		testing.expect(t, sdl.GetCurrentVideoDriver() == "dummy", "nothing is shown on the real screen")
		if ok && ok2 && ok3 {
			two.id = {sdl.GetWindowID(two.main.window), sdl.GetWindowID(two.suite.window)}
			two.at = sdl.GetTicksNS() + 60_000_000_000 * u64(two.id[1])   // far from any other test's keys
			two_poll(&two)   // what opening them sent
			body(t, &two)
		}
		platform.close(&two.suite)
		platform.close(&two.third)
		platform.close(&two.main)
	}
}

@(private = "file")
two_poll :: proc(two: ^Two) -> (main, suite: platform.Input) {
	inputs: [3]platform.Input
	platform.poll_all({&two.main, &two.suite, &two.third}, inputs[:])
	inputs[2].exposed = false
	testing.expect(two.t, inputs[2] == {}, "the third window notices nothing")
	return inputs[0], inputs[1]
}

@(private = "file")
push :: proc(e: sdl.Event) {
	e := e
	_ = sdl.PushEvent(&e)
}

@(private = "file")
push_window :: proc(type: sdl.EventType, id: sdl.WindowID) {
	e: sdl.Event
	e.window = {type = type, windowID = id}
	push(e)
}

@(private = "file")
push_button :: proc(id: sdl.WindowID, button: u8, down: bool, x: f32 = 0, y: f32 = 0) {
	e: sdl.Event
	e.button = {type = down ? .MOUSE_BUTTON_DOWN : .MOUSE_BUTTON_UP, windowID = id, button = button, down = down, x = x, y = y}
	push(e)
}

@(private = "file")
push_motion :: proc(id: sdl.WindowID, x, y, dx, dy: f32, state: sdl.MouseButtonFlags) {
	e: sdl.Event
	e.motion = {type = .MOUSE_MOTION, windowID = id, state = state, x = x, y = y, xrel = dx, yrel = dy}
	push(e)
}

// raw = 0 is the let-go SDL makes up when a window loses the keyboard.
@(private = "file")
push_key :: proc(two: ^Two, id: sdl.WindowID, code: sdl.Scancode, key: sdl.Keycode, down: bool, mod: sdl.Keymod = {}, raw: u16 = 1, after_ms: u64 = 10) {
	two.at += after_ms * 1_000_000
	e: sdl.Event
	e.key = {type = down ? .KEY_DOWN : .KEY_UP, timestamp = two.at, windowID = id, scancode = code, key = key, mod = mod, raw = raw, down = down}
	push(e)
}

@(private = "file")
push_focus_lost :: proc(two: ^Two, id: sdl.WindowID) {
	e: sdl.Event
	e.window = {type = .WINDOW_FOCUS_LOST, timestamp = two.at + 1000, windowID = id}
	push(e)
}

@(private = "file")
push_text :: proc(id: sdl.WindowID, text: cstring) {
	e: sdl.Event
	e.text = {type = .TEXT_INPUT, windowID = id, text = text}
	push(e)
}

@(test)
two_windows_each_get_their_own_mouse :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {

	// The main window is shown at twice its picture's size, the suite's at its own size.
	push_motion(two.id[0], 80, 40, 4, 2, {})
	push_motion(two.id[1], 80, 40, 4, 2, {})
	main, suite := two_poll(two)
	testing.expectf(t, main.mouse_x == 40 && main.mouse_y == 20, "main's place in its own picture, got %v %v", main.mouse_x, main.mouse_y)
	testing.expectf(t, suite.mouse_x == 80 && suite.mouse_y == 40, "the suite's too, got %v %v", suite.mouse_x, suite.mouse_y)

	push_button(two.id[1], sdl.BUTTON_LEFT, true, 10, 10)
	push_motion(two.id[1], 13, 10, 3, 0, {.LEFT})
	push_motion(two.id[0], 50, 50, 5, 5, {.LEFT})
	main, suite = two_poll(two)
	testing.expect(t, suite.pressed && suite.held && suite.drag_x == 3, "the press and drag are the suite's")
	testing.expect(t, !main.pressed && !main.held && main.drag_x == 0, "the main window has no drag")

	// It ends over the main window, or over none at all: the suite's button comes up either way.
	push_button(two.id[0], sdl.BUTTON_LEFT, false)
	main, suite = two_poll(two)
	testing.expect(t, suite.released && !suite.held, "the suite's drag ends")
	testing.expect(t, !main.released, "the main window hears nothing of it")
	push_button(two.id[0], sdl.BUTTON_RIGHT, true)
	main, suite = two_poll(two)
	testing.expect(t, main.other_pressed == 3 && suite.other_held == 0, "a right press in the main window")
	push_motion(two.id[0], 80, 40, 6, 2, {.RIGHT})
	push_button(0, sdl.BUTTON_RIGHT, false)
	main, suite = two_poll(two)
	testing.expect(t, main.right_drag_x == 3 && suite.right_drag_x == 0, "and its drag")
	testing.expect(t, main.other_released == 3 && main.other_held == 0 && suite.other_released == 0, "and its end")

	// A press in each window is no double click; two in one window are.
	push_button(two.id[0], sdl.BUTTON_LEFT, true, 20, 20)
	push_button(two.id[0], sdl.BUTTON_LEFT, false)
	push_button(two.id[1], sdl.BUTTON_LEFT, true, 10, 10)
	push_button(two.id[1], sdl.BUTTON_LEFT, false)
	main, suite = two_poll(two)
	testing.expect(t, main.pressed && suite.pressed && !main.double_click, "one click each")
	push_button(two.id[0], sdl.BUTTON_LEFT, true, 20, 20)
	push_button(two.id[0], sdl.BUTTON_LEFT, false)
	main, _ = two_poll(two)
	testing.expect(t, main.double_click, "the second click in the main window")
}) }

@(test)
closing_a_window_with_a_button_down_leaves_nothing_behind :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	push_button(two.id[1], sdl.BUTTON_LEFT, true, 10, 10)
	two_poll(two)
	platform.close(&two.suite)
	push_motion(two.id[0], 50, 50, 5, 5, {.LEFT})
	push_button(two.id[0], sdl.BUTTON_LEFT, false)
	push_button(two.id[1], sdl.BUTTON_LEFT, true)   // still in the queue for the closed window
	main, suite := two_poll(two)
	testing.expect(t, !main.held && !main.pressed && !main.released && main.drag_x == 0, "the main window saw no button")
	testing.expect(t, suite == {}, "a closed window has no input")

	ok: bool
	two.suite, ok = platform.open("suite", 100, 100, 100, 100)
	testing.expect(t, ok, "it opens again")
	_, suite = two_poll(two)
	testing.expect(t, !suite.held && !suite.released, "with no button down")
}) }

@(test)
two_windows_each_get_their_own_keys :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	two.suite.typing = true
	push_key(two, two.id[0], .R, sdl.K_R, true)
	push_text(two.id[0], "r")
	push_key(two, two.id[0], .R, sdl.K_R, false)
	push_key(two, two.id[1], .G, sdl.K_G, true)
	push_text(two.id[1], "g")
	push_key(two, two.id[1], .G, sdl.K_G, false)
	main, suite := two_poll(two)
	testing.expect(t, main.toggle_render && !main.xray && main.text_len == 0, "R is a shortcut in the main window")
	testing.expect(t, !suite.toggle_render && !suite.xray && string(suite.text[:suite.text_len]) == "g", "g is a letter in the suite's field")

	// Shift and Ctrl count where the keyboard is.
	sdl.SetModState(sdl.KMOD_SHIFT | sdl.KMOD_CTRL)
	defer sdl.SetModState({})
	for w, i in ([2]^sdl.Window{two.main.window, two.suite.window}) {
		_ = sdl.HideWindow(w)
		_ = sdl.ShowWindow(w)   // the dummy driver gives the keyboard to the window shown last
		sdl.SetModState(sdl.KMOD_SHIFT | sdl.KMOD_CTRL)
		testing.expect(t, sdl.GetKeyboardFocus() == w, "the window has the keyboard")
		main, suite = two_poll(two)
		testing.expect(t, main.shift == (i == 0) && main.ctrl == (i == 0), "Shift and Ctrl in the main window")
		testing.expect(t, suite.shift == (i == 1) && suite.ctrl == (i == 1), "Shift and Ctrl in the suite")
	}
}) }

@(test)
a_key_held_while_the_keyboard_moves_stays_with_its_window :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {

	// Ctrl+Q held: it closes the suite, the keyboard goes to the main window and the key repeats there.
	push_key(two, two.id[1], .Q, sdl.K_Q, true, sdl.KMOD_CTRL)
	main, suite := two_poll(two)
	testing.expect(t, suite.quit && !main.quit, "Ctrl+Q closes the suite only")
	push_key(two, two.id[1], .Q, sdl.K_Q, false, raw = 0)
	platform.close(&two.suite)
	two.main.typing = true
	for i in 0 ..< 40 {
		push_key(two, two.id[0], .Q, sdl.K_Q, true, sdl.KMOD_CTRL, after_ms = i == 0 ? 900 : 100)
		push_text(two.id[0], "q")
	}
	main, _ = two_poll(two)
	testing.expect(t, !main.quit && main.text_len == 0, "the held key never reaches the main window")

	push_key(two, two.id[0], .Q, sdl.K_Q, false)
	push_key(two, two.id[0], .Q, sdl.K_Q, true, sdl.KMOD_CTRL)
	push_text(two.id[0], "q")
	main, _ = two_poll(two)
	testing.expect(t, main.quit && main.text_len == 1, "pressed anew, it does")
	push_key(two, two.id[0], .Q, sdl.K_Q, false)

	// Let go while no window heard it: a later press counts.
	ok: bool
	two.suite, ok = platform.open("suite", 100, 100, 100, 100)
	testing.expect(t, ok, "the suite opens again")
	id := sdl.GetWindowID(two.suite.window)
	push_key(two, id, .Z, sdl.K_Z, true, sdl.KMOD_CTRL)
	push_key(two, id, .Z, sdl.K_Z, false, raw = 0)
	push_focus_lost(two, id)
	push_key(two, two.id[0], .Z, sdl.K_Z, true, sdl.KMOD_CTRL, after_ms = 1200)
	main, suite = two_poll(two)
	testing.expect(t, suite.undo && main.undo, "one undo each")
	push_key(two, two.id[0], .Z, sdl.K_Z, false)
	two_poll(two)
}) }

@(test)
a_key_without_a_raw_code_loses_one_press_at_most :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	// Some input methods and tools press keys without a raw code, releases included.
	tap :: proc(two: ^Two, id: sdl.WindowID) {
		push_key(two, id, .Z, sdl.K_Z, true, sdl.KMOD_CTRL, raw = 0)
		push_key(two, id, .Z, sdl.K_Z, false, raw = 0)
	}
	tap(two, two.id[1])
	push_key(two, two.id[0], .Z, sdl.K_Z, true, sdl.KMOD_CTRL, raw = 0, after_ms = 60)
	main, suite := two_poll(two)
	testing.expect(t, suite.undo && main.undo, "a release that was heard loses nothing")
	push_key(two, two.id[0], .Z, sdl.K_Z, false, raw = 0)

	// The release looks made up, since the keyboard moves right after it: one press is lost, no more.
	tap(two, two.id[1])
	push_focus_lost(two, two.id[1])
	tap(two, two.id[0])
	main, _ = two_poll(two)
	testing.expect(t, !main.undo, "the first press may be the held key")
	for _ in 0 ..< 3 {
		tap(two, two.id[0])
		main, _ = two_poll(two)
		testing.expect(t, main.undo, "every later one counts")
	}
}) }

@(test)
a_held_key_stays_with_its_window_over_two_moves :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	push_key(two, two.id[1], .Q, sdl.K_Q, true, sdl.KMOD_CTRL)
	push_key(two, two.id[1], .Q, sdl.K_Q, false, raw = 0)
	push_focus_lost(two, two.id[1])
	push_key(two, two.id[0], .Q, sdl.K_Q, true, sdl.KMOD_CTRL, after_ms = 500)
	main, suite := two_poll(two)
	testing.expect(t, suite.quit && !main.quit, "held in the suite, it does nothing in the main window")
	push_key(two, two.id[0], .Q, sdl.K_Q, false, raw = 0)
	push_focus_lost(two, two.id[0])
	platform.close(&two.suite)
	ok: bool
	two.suite, ok = platform.open("suite", 100, 100, 100, 100)
	testing.expect(t, ok, "the suite opens again")
	id := sdl.GetWindowID(two.suite.window)
	push_key(two, id, .Q, sdl.K_Q, true, sdl.KMOD_CTRL, after_ms = 500)
	main, suite = two_poll(two)
	testing.expect(t, !suite.quit && !main.quit, "nor in the next window")
	push_key(two, id, .Q, sdl.K_Q, false)
	two_poll(two)
}) }

@(test)
each_window_is_closed_by_its_own_cross :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	push_window(.WINDOW_CLOSE_REQUESTED, two.id[1])
	main, suite := two_poll(two)
	testing.expect(t, suite.quit && !main.quit, "the suite's cross")
	push_window(.WINDOW_CLOSE_REQUESTED, two.id[0])
	main, suite = two_poll(two)
	testing.expect(t, main.quit && !suite.quit, "the main window's cross")
	push_window(.QUIT, 0)
	main, suite = two_poll(two)
	testing.expect(t, main.quit && !suite.quit, "the program is told to stop")
	push_window(.WINDOW_EXPOSED, two.id[1])
	main, suite = two_poll(two)
	testing.expect(t, suite.exposed && !main.exposed, "only the uncovered window is shown again")

	platform.close(&two.suite)
	push_window(.QUIT, 0)
	testing.expect(t, platform.poll(&two.main).quit, "one window alone still hears it")
}) }

@(test)
a_second_window_opens_and_closes_fifty_times :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	full, open := two.third.window != nil, i32(two.third.window != nil ? 2 : 1)
	if full {
		fourth, ok := platform.open("fourth", 100, 100, 100, 100)
		fifth, too_many := platform.open("fifth", 100, 100, 100, 100)
		testing.expect(t, ok && !too_many && fifth.window == nil, "there are four windows at most")
		platform.close(&fourth)
	}
	picture: [100 * 100]u32
	vsync: i32
	for _ in 0 ..< 50 {
		platform.close(&two.suite)
		platform.close(&two.suite)   // closing a closed window does nothing
		testing.expect(t, sdl.WasInit({.VIDEO}) != {}, "SDL goes on")
		n: i32
		list := sdl.GetWindows(&n)
		sdl.free(rawptr(list))
		testing.expectf(t, n == open, "only the others are left, got %d", n)
		ok: bool
		two.suite, ok = platform.open("suite", 100, 100, 100, 100)
		testing.expect(t, ok, "the second window opens")
		platform.set_pointer(&two.suite, .Busy)
		platform.present(&two.suite, picture[:])
		platform.present(&two.main, picture[:100 * 50])
		two_poll(two)
	}
	_ = sdl.GetRenderVSync(two.suite.renderer, &vsync)
	testing.expect(t, vsync == 0, "the second window does not wait for the screen")
}) }

@(test)
a_second_window_opens_beside_the_first :: proc(t: ^testing.T) {
	screen := sdl.Rect{0, 0, 1536, 816}
	Case :: struct { main, second: sdl.Rect, w, h, x, y: i32 }
	cases := [?]Case{
		{{100, 50, 800, 600}, {}, 600, 500, 900, 50},     // room on the right
		{{700, 50, 800, 600}, {}, 600, 500, 100, 50},     // only on the left
		{{100, 400, 800, 400}, {}, 600, 700, 900, 116},   // moved up to end on the screen
		{{100, 50, 1200, 600}, {}, 600, 500, 936, 316},   // no room: over the right part of main
		{{300, 50, 1200, 600}, {}, 600, 500, 0, 316},     // no room: over the left part
		{{0, 0, 1536, 816}, {}, 2000, 900, 0, 0},         // larger than the screen: its top left shows
		// A third window, with the second where the rules above put it.
		{{500, 50, 500, 600}, {1000, 50, 400, 400}, 400, 400, 100, 50},    // on the other side
		{{0, 50, 500, 600}, {500, 50, 400, 400}, 400, 400, 900, 50},       // past the second
		{{0, 0, 1000, 816}, {1000, 0, 500, 400}, 500, 400, 1000, 416},     // under the second
		{{100, 50, 1200, 600}, {936, 50, 600, 500}, 600, 500, 0, 316},     // no room: not over the second
	}
	for c in cases {
		windows := [2]sdl.Rect{c.main, c.second}
		x, y := platform.beside(windows[:c.second == {} ? 1 : 2], screen, c.w, c.h)
		testing.expectf(t, x == c.x && y == c.y, "%v: got %d %d", c, x, y)
	}
}

@(test)
a_dialog_answers_the_window_that_asked :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	for _ in 0 ..< 2 do platform.poll_dialog_result()

	from_main := platform.dialog_begin_for_test(.Save)
	from_suite := platform.dialog_begin_for_test(.Open, &two.suite)
	testing.expect(t, from_main != 0 && from_suite != 0 && from_main != from_suite, "each window may ask")
	platform.dialog_answer_for_test(from_suite, "/a.png", "/b.png", "/c.png")
	_, _, _, ready := platform.poll_dialog_result()
	testing.expect(t, !ready, "the main window does not get the suite's answer")
	kind, paths, cancelled, ready2, left_out := platform.poll_dialog_results(&two.suite)
	testing.expect(t, ready2 && kind == .Open && !cancelled && left_out == 0, "the suite does")
	testing.expect(t, len(paths) == 3 && paths[0] == "/a.png" && paths[2] == "/c.png", "every file of it")
	platform.dialog_answer_for_test(from_main, "/scene.odinray")
	path: string
	kind, path, cancelled, ready = platform.poll_dialog_result(&two.main)
	testing.expect(t, ready && kind == .Save && path == "/scene.odinray", "the main window gets its own")

	// More files than there is room for are counted.
	many: [300]cstring
	for &p in many do p = "/x.png"
	platform.dialog_answer_for_test(platform.dialog_begin_for_test(.Open, &two.suite), ..many[:])
	_, paths, _, _, left_out = platform.poll_dialog_results(&two.suite)
	testing.expect(t, len(paths) == 256 && left_out == 44, "256 files, and 44 left out")

	// The window closes with its dialog up: the answer is dropped, also by the next window.
	late := platform.dialog_begin_for_test(.Open, &two.suite)
	platform.close(&two.suite)
	testing.expect(t, platform.dialog_begin_for_test(.Open, &two.suite) == 0, "a closed window cannot ask")
	ok: bool
	two.suite, ok = platform.open("suite", 100, 100, 100, 100)
	testing.expect(t, ok, "the suite opens again")
	platform.dialog_answer_for_test(late, "/late.png")
	_, _, _, ready = platform.poll_dialog_result(&two.suite)
	testing.expect(t, !ready, "nobody gets the late answer")
	again := platform.dialog_begin_for_test(.Open, &two.suite)
	testing.expect(t, again != 0, "a new dialog can open")
	platform.dialog_answer_for_test(late, "/late.png")
	platform.dialog_answer_for_test(again, "/new.png")
	_, path, _, ready = platform.poll_dialog_result(&two.suite)
	testing.expect(t, ready && path == "/new.png", "and is answered")
}) }

@(test)
a_window_hears_of_dropped_files_and_moving_keys :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	drop :: proc(id: sdl.WindowID, type: sdl.EventType, path: cstring = nil) {
		e: sdl.Event
		e.drop = {type = type, windowID = id, data = path}
		push(e)
	}
	drop(two.id[1], .DROP_BEGIN)
	drop(two.id[1], .DROP_FILE, "/one.tga")
	drop(two.id[1], .DROP_FILE, "/two.tga")
	main, suite := two_poll(two)
	testing.expect(t, !suite.dropped, "not all of them are there yet")
	drop(two.id[1], .DROP_COMPLETE)
	main, suite = two_poll(two)
	testing.expect(t, suite.dropped && !main.dropped && len(two.suite.dropped) == 2 && two.suite.dropped[1] == "/two.tga", "both, in their own window")
	drop(two.id[1], .DROP_BEGIN)
	drop(two.id[1], .DROP_COMPLETE)
	_, suite = two_poll(two)
	testing.expect(t, !suite.dropped && len(two.suite.dropped) == 0, "the next drop starts anew")

	// A list is walked while its search is typed.
	for typing in ([2]bool{false, true}) {
		two.suite.typing = typing
		push_key(two, two.id[1], .DOWN, sdl.K_DOWN, true)
		push_key(two, two.id[1], .DOWN, sdl.K_DOWN, false)
		push_key(two, two.id[1], .RETURN, sdl.K_RETURN, true)
		push_key(two, two.id[1], .RETURN, sdl.K_RETURN, false)
		push_key(two, two.id[1], .F, sdl.K_F, true, sdl.KMOD_CTRL)
		push_key(two, two.id[1], .F, sdl.K_F, false)
		main, suite = two_poll(two)
		testing.expect(t, suite.moves == {.Down} && suite.find && !suite.focus && main.moves == {}, "down, and Ctrl+F")
		testing.expect(t, suite.enter == typing && suite.confirm == !typing, "Enter says whether a field had it")
	}
}) }

@(test)
a_picture_grows_with_its_window :: proc(t: ^testing.T) { with_windows(t, proc(t: ^testing.T, two: ^Two) {
	w, h := platform.fit(&two.suite, 40, 40, 2)
	testing.expectf(t, w == 50 && h == 50, "100 by 100 in twos, got %v %v", w, h)
	push_motion(two.id[1], 80, 40, 4, 2, {})
	_, suite := two_poll(two)
	testing.expectf(t, suite.mouse_x == 40 && suite.mouse_y == 20, "the pointer is in the picture's pixels, got %v %v", suite.mouse_x, suite.mouse_y)
	_ = sdl.SetWindowSize(two.suite.window, 201, 120)
	_ = sdl.SyncWindow(two.suite.window)
	w, h = platform.fit(&two.suite, 40, 40, 2)
	testing.expectf(t, w == 101 && h == 60, "more to see, and no empty strip, got %v %v", w, h)
	_ = sdl.SetWindowSize(two.suite.window, 60, 60)
	_ = sdl.SyncWindow(two.suite.window)
	w, h = platform.fit(&two.suite, 40, 40, 2)
	testing.expectf(t, w == 60 && h == 60, "too small for twos, got %v %v", w, h)
	pixels := make([]u32, w * h)
	defer delete(pixels)
	platform.present(&two.suite, pixels)
}) }
