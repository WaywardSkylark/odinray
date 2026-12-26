// SPDX-License-Identifier: GPL-2.0-or-later
// The Pakdin window beside OdinRay's own: game packages, what is missing in them, and mending it. The views and
// all they do are src/pakview, a copy from Pakdin itself (tools/take-pakview.sh); here is only their window.
package main

import "core:strings"
import "src:pakview"
import "src:platform"
import "src:ui"

// The views' least size, and how large each of their pixels is on the screen.
PAKDIN_W :: 640
PAKDIN_H :: 360
PAKDIN_ZOOM :: 2

// Its address stays the same, since threads read from it.
Pakdin_State :: struct {
	view:  pakview.View,
	state: pakview.State,
	work:  pakview.Work,
}

Pakdin_Window :: struct {
	open:        bool,
	win:         platform.Window,
	using now:   ^Pakdin_State,
	fb:          []u32,
	input, last: platform.Input,
	wheel:       f32,            // what is left of a step
	look:        int,
	sent:        pakview.Want,   // the dialog that is out
	quitting:    bool,           // OdinRay was asked to close, and this window has a question first
	quit_main:   bool,           // it was answered: OdinRay goes on closing
}
pakdin: Pakdin_Window

// Closed while a thread was still reading: freed when that is over.
@(private = "file")
pakdin_left: [dynamic]^Pakdin_State

pakdin_show :: proc() -> bool {
	if pakdin.open {
		platform.raise(&pakdin.win)
		return true
	}
	win, ok := platform.open("Pakdin", PAKDIN_W * PAKDIN_ZOOM, PAKDIN_H * PAKDIN_ZOOM, PAKDIN_W, PAKDIN_H)
	if !ok {
		edit_message = "could not open the Pakdin window"
		return false
	}
	platform.set_least_size(&win, PAKDIN_W * PAKDIN_ZOOM, PAKDIN_H * PAKDIN_ZOOM)
	pakdin_begin()
	pakdin.win = win
	return true
}

// Everything but the window, which is all a test needs.
pakdin_begin :: proc() {
	pakdin = {open = true, now = new(Pakdin_State), look = ui.current_palette()}
	pakview.init(&pakdin.state)
	pakdin.view.s, pakdin.view.again = &pakdin.state, true
}

pakdin_close :: proc() {
	if !pakdin.open do return
	platform.close(&pakdin.win)
	delete(pakdin.fb)
	append(&pakdin_left, pakdin.now)
	pakdin = {quit_main = pakdin.quitting}
	pakdin_free_left()
}

// Reading a large package takes seconds, so nobody waits for it. When the program ends, it ends with it.
@(private = "file")
pakdin_free_left :: proc() {
	for i := len(pakdin_left) - 1; i >= 0; i -= 1 do if p := pakdin_left[i]; pakview.work_over(&p.work) {
		pakview.work_stop(&p.work, &p.view)
		pakview.view_destroy(&p.view)
		pakview.destroy(&p.state)
		free(p)
		unordered_remove(&pakdin_left, i)
	}
	if len(pakdin_left) == 0 {
		delete(pakdin_left)
		pakdin_left = nil
	}
}

pakdin_typing :: proc() -> bool { return pakdin.view.c.focus_id != 0 }

pakdin_unsaved :: proc() -> bool { return pakview.unsaved(&pakdin.view) }

// OdinRay is asked to close while packages have changes that are not saved.
pakdin_ask_quit :: proc() {
	pakdin_drop_dialog()
	if !pakview.quitting(&pakdin.view) do pakview.quit(&pakdin.view)
	pakdin.quitting = true
}

// Closing does not wait for a file dialog: some desktops never answer one.
@(private = "file")
pakdin_drop_dialog :: proc() {
	if pakdin.sent == .None do return
	platform.dialog_forget(&pakdin.win)
	pakview.answer(&pakdin.view, pakdin.sent, nil)
	pakdin.sent = .None
}

// One turn of the window in the main loop, like suite_frame. The scene is not touched.
pakdin_frame :: proc() {
	if pakdin_left != nil do pakdin_free_left()
	if !pakdin.open do return
	v := &pakdin.view
	pakview.work(&pakdin.work, v)
	redraw := window_input_moves(pakdin.input, pakdin.last) || pakdin.look != ui.current_palette()
	pakdin.last, pakdin.look = pakdin.input, ui.current_palette()
	if pakdin.input.quit {
		pakdin_drop_dialog()
		pakview.quit(v)
	}
	if pakdin.input.full_screen do platform.full_screen(&pakdin.win)
	if pakdin_answer() do redraw = true
	if redraw || v.again do pakdin_draw()
	if v.play {
		v.play = false
		pakview.report(v, "Sounds can't be played here yet. Pakdin itself plays them.")
	}
	pakdin_wants()
	if pakdin.open && pakdin.quitting && !pakview.quitting(v) do pakdin.quitting = false   // Cancel: OdinRay stays open too
}

@(private = "file")
pakdin_draw :: proc() {
	w, h := PAKDIN_W, PAKDIN_H
	if pakdin.win.window != nil do w, h = platform.fit(&pakdin.win, PAKDIN_W, PAKDIN_H, PAKDIN_ZOOM)
	if len(pakdin.fb) != w * h {
		delete(pakdin.fb)
		pakdin.fb = make([]u32, w * h)
	}
	v, raw := &pakdin.view, pakdin.input
	pakdin.wheel += raw.wheel
	steps := int(pakdin.wheel)
	pakdin.wheel -= f32(steps)
	input := pakview.Input{
		pointer = {x = int(raw.mouse_x), y = int(raw.mouse_y), down = raw.held, pressed = raw.pressed, released = raw.released, wheel = steps},
		text = raw.text[:raw.text_len], backspace = raw.backspace,
	}
	for key, move in ([platform.Move_Key]pakview.Key{.Up = .Up, .Down = .Down, .Left = .Left, .Right = .Right, .Page_Up = .Page_Up, .Page_Down = .Page_Down}) {
		if move in raw.moves do input.keys += {key}
	}
	if raw.enter || raw.confirm do input.keys += {.Enter}
	if raw.escape || raw.leave do input.keys += {.Escape}
	if raw.delete do input.keys += {.Delete}
	if raw.find do input.keys += {.Find}
	if raw.undo do input.keys += {.Undo}
	if raw.save_scene do input.keys += {.Save}
	if raw.open_scene do input.keys += {.Open}
	if raw.help do input.keys += {.Help}
	if raw.dropped do input.dropped = pakdin.win.dropped[:]
	pakview.frame(v, pakdin.fb, w, h, input)
	if pakdin.win.window == nil do return
	platform.present(&pakdin.win, pakdin.fb)
	platform.set_pointer(&pakdin.win, platform.choose_pointer({over_panel = true, over_text = v.c.over_text}))
}

// Does what the views can't do themselves.
@(private = "file")
pakdin_wants :: proc() {
	v, win := &pakdin.view, &pakdin.win
	want := v.want
	v.want = .None
	#partial switch want {
	case .None: return
	case .Quit:
		pakdin_close()
		return
	case .Save:
		pakview.answer(v, .Save, nil)
		return
	}
	if pakdin.sent != .None do return   // one dialog at a time
	packages := []string{"pk3", "pak"}
	started := false
	#partial switch want {
	case .Open_Packages: started = platform.request_open_files("Open packages", packages, win)
	case .Open_Folder:   started = platform.request_folder("Open a game folder", win)
	case .Add_Files:     started = platform.request_open_files("Add files", nil, win)
	case .Add_Folder:    started = platform.request_folder("Add a folder", win)
	case .Take_Out:      started = platform.request_folder("Copy to a folder", win)
	case .New_Package:   started = platform.request_save_file("New package", "new.pk3", packages[:1], win)
	case .One_File:
		ends := make([]string, len(v.ends), context.temp_allocator)
		for end, i in v.ends do ends[i] = strings.trim_prefix(end, ".")
		started = platform.request_open_file("Choose a file", ends, win)
	}
	if started do pakdin.sent = want
	else {
		pakview.answer(v, want, nil)
		pakview.report(v, "Could not open the file dialog.")
	}
}

// Hands the views the answer of the dialog.
@(private = "file")
pakdin_answer :: proc() -> bool {
	v := &pakdin.view
	_, paths, cancelled, ready, left_out := platform.poll_dialog_results(&pakdin.win)
	if !ready do return false
	want := pakdin.sent
	pakdin.sent = .None
	pakview.answer(v, want, nil if cancelled else paths)
	if why := platform.dialog_failure(&pakdin.win); why != "" do pakview.report(v, why)
	else if left_out > 0 do pakview.report(v, "Too many files at once: some were left out. Choose their folder instead.")
	return true
}
