// SPDX-License-Identifier: GPL-2.0-or-later
// The Pakdin window beside OdinRay's own: game packages, what is missing in them, and mending it. The views and
// all they do are src/pakview, a copy from Pakdin itself (tools/take-pakview.sh); here is only their window.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games"
import "src:games/quake3"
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

// The map that was asked for in the Pakdin window, for perform_open_level.
level_to_open: struct {
	path:     string,     // "x.pk3:maps/y.bsp"
	dir:      string,     // the package's folder
	packages: []string,   // that are open there, those that win first
}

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
	pakdin.view.s, pakdin.view.again, pakdin.view.takes_maps = &pakdin.state, true, true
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

// The PK3 that the export of a Quake III or OpenArena level writes beside its .bsp.
level_package :: proc(bsp_path: string) -> string {
	return strings.concatenate({strings.trim_suffix(bsp_path, ".bsp"), ".pk3"}, context.temp_allocator)
}

// An export is about to write this file: the Pakdin window lets go of it until pakdin_take_back. Returns why not.
pakdin_let_go :: proc(path: string) -> string {
	return pakview.let_go(&pakdin.work, &pakdin.view, path) if pakdin.open else ""
}

pakdin_take_back :: proc() {
	if !pakdin.open do return
	if why := pakview.take_back(&pakdin.view); why != "" do pakview.report(&pakdin.view, why)
}

// Before a level's export: makes the Pakdin window let go of the package it writes. ask: that package isn't as the last
// export left it, so nothing may be written until the user says so (replace). why: it can't be exported now.
export_ready :: proc(bsp_path, game: string, replace: bool) -> (ask: bool, why: string) {
	if game != "q3" && game != "oa" do return   // no package
	path := level_package(bsp_path)
	if why = pakdin_let_go(path); why != "" do return
	if ask = !replace && quake3.pk3_changed(path); ask do pakdin_take_back()
	return
}

// Show an exported level's package with its map chosen. When nothing is open yet the game's own packages go below
// it, if their folder is known: what is in them isn't missing.
pakdin_show_level :: proc(bsp_path, game: string) {
	if !pakdin_show() do return
	s := &pakdin.state
	if at := games.index_of(game); len(s.packs) == 0 && at >= 0 && games.folder_of(at) != "" {
		for sub in ([2]string{"baseoa" if game == "oa" else "baseq3", ""}) {
			dir, _ := filepath.join({games.folder_of(at), sub}, context.temp_allocator)
			files, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
			for f in files do if pakview.game_name(f.name) do pakview.open(s, f.fullpath)
			if len(s.packs) > 0 do break
		}
	}
	path, _ := os.get_absolute_path(level_package(bsp_path), context.temp_allocator)
	why := pakview.open(s, path)
	map_name := strings.to_lower(fmt.tprintf("maps/%s", filepath.base(bsp_path)), context.temp_allocator)
	for p in s.packs do if p.path == path do for m, i in p.members do if m.key == map_name do pakview.reveal(s, {kind = .File, pack = p, member = i, name = m.key})
	pakview.report(&pakdin.view, why)
}

// The chosen map goes into the scene: the main loop asks about unsaved work first.
@(private = "file")
pakdin_open_map :: proc() {
	s := &pakdin.state
	if s.chosen.kind != .File do return
	p := s.chosen.pack
	l := &level_to_open
	delete(l.path)
	delete(l.dir)
	for path in l.packages do delete(path)
	delete(l.packages)
	l.path = strings.concatenate({p.path, ":", p.members[s.chosen.member].on_disk})
	l.dir = strings.clone(filepath.dir(p.path))
	list := make([dynamic]string)
	#reverse for q in s.packs do if q.format == .PK3 do append(&list, strings.clone(q.path))
	l.packages = list[:]
	want_file_action = .Level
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
		pakview.report(v, "Sounds can't be played in this window yet.")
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
	case .Open_Map:
		pakdin_open_map()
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
