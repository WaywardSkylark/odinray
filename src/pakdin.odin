// SPDX-License-Identifier: GPL-2.0-or-later
// The Pakdin window beside OdinRay's own. The views and editing operations live in src/pakview.
package main

import "core:encoding/base64"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games"
import "src:games/quake"
import "src:games/quake3"
import "src:lib/archive"
import "src:pakview"
import "src:platform"
import "src:scene"
import "src:sound"
import "src:texture"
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

// A file in a package that is open in the Pakdin window, found again after it was renamed or saved.
Package_File :: struct {
	pack:   string,   // the package's path, "" for none; owned
	name:   string,   // the file's, as Pakdin compares it; owned
	member: int,      // its place when it was last seen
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
	pakdin.view.takes_pictures, pakdin.view.takes_models = true, true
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
	if game != quake3.BOXER.code && game != "q3" && game != "oa" do return   // no package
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
		if game == quake3.BOXER.code && archive.is_game(games.folder_of(at)) do pakview.open(s, games.folder_of(at))
		for sub in ([2]string{quake3.target(model_game(at)).folder, ""}) {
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

package_file_destroy :: proc(f: ^Package_File) {
	delete(f.pack)
	delete(f.name)
	f^ = {}
}

@(private = "file")
package_file_of :: proc(ref: pakview.Ref) -> Package_File {
	return {strings.clone(ref.pack.path), strings.clone(ref.pack.members[ref.member].key), ref.member}
}

// Where the file is now. Called every turn: a new name at the same place is a renaming, the old name at another
// place is what a save leaves.
@(private = "file")
package_file_find :: proc(f: ^Package_File) -> (ref: pakview.Ref, ok: bool) {
	if f.pack == "" || !pakdin.open do return
	for p in pakdin.state.packs do if p.path == f.pack {
		if f.member >= len(p.members) || p.members[f.member].gone || p.members[f.member].key != f.name {
			at := -1
			for m, i in p.members do if !m.gone && m.key == f.name do at = i
			if at >= 0 do f.member = at
			else if f.member >= len(p.members) || p.members[f.member].gone do return
			else {
				delete(f.name)
				f.name = strings.clone(p.members[f.member].key)
			}
		}
		return {kind = .File, pack = p, member = f.member, name = p.members[f.member].key}, true
	}
	return
}

// Where something new goes: the chosen package, else the one that wins of those that can be changed.
@(private = "file")
pakdin_own_package :: proc() -> (own: ^pakview.Pack) {
	s := &pakdin.state
	for p in s.packs do if p.locked == "" do own = p
	if s.chosen.pack != nil && s.chosen.pack.locked == "" do own = s.chosen.pack
	return
}

@(private = "file")
pakdin_no_package :: proc() -> string {
	why := "Open a package that can be changed first"
	pakview.report(&pakdin.view, why)
	return fmt.tprintf("%s, in the Pakdin window.", why)
}

// Put a picture (RGBA rows, top first) into a package, as a change there: over the file it came from, else under the
// name of the missing picture that is chosen, else as a new file whose name can be typed at once. from is set to where
// it went. Returns what to tell the user.
pakdin_put_picture :: proc(rgba: []u8, w, h: int, name: string, from: ^Package_File) -> string {
	if !pakdin_show() do return edit_message
	s, v := &pakdin.state, &pakdin.view
	own := pakdin_own_package()
	old, back := package_file_find(from)
	if back {
		own = old.pack if old.pack.locked == "" else nil
		above := false   // a file of the game is only replaced from a package that comes after it
		for p in s.packs {
			if above && p.locked == "" do own = p
			if p == old.pack do above = own == nil
		}
	}
	if own == nil do return pakdin_no_package()
	data := quake3.picture_tga(rgba, w, h)
	defer delete(data)
	missing := false
	for m in s.missing do if s.chosen.kind == .Missing && s.result.files[m.file].name == s.chosen.name do missing = s.result.files[m.file].kind == .Picture
	why: string
	switch {
	case back:
		why = pakview.replace(s, old, ".tga", own if own != old.pack else nil, data)
		if why == "" && own == old.pack do pakview.reveal(s, {kind = .File, pack = own, member = old.member, name = own.members[old.member].key})
	case missing:
		why = pakview.fix(s, own, s.chosen.name, ".tga", data)
	case:
		stem := filepath.stem(own.label)
		base := strings.to_lower(library_file_name(name), context.temp_allocator)
		base, _ = strings.replace_all(base, " ", "_", context.temp_allocator)
		base = base[:min(len(base), max(63 - len("textures//99.tga") - len(stem), 1))]
		file := fmt.tprintf("textures/%s/%s.tga", stem, base)
		for k := 2; package_has(own, file); k += 1 do file = fmt.tprintf("textures/%s/%s%d.tga", stem, base, k)
		why = pakview.add_bytes(s, own, file, data)
		if why == "" do pakview.begin_rename(v)
	}
	v.again = true
	if why != "" {
		pakview.report(v, why)
		return fmt.tprintf("Not put into the package: %s.", why)
	}
	package_file_destroy(from)
	from^ = package_file_of(s.chosen)
	return fmt.tprintf("In %s as %s. Save it in the Pakdin window.", own.label, from.name)
}

@(private = "file")
package_has :: proc(p: ^pakview.Pack, name: string) -> bool {
	key := strings.to_lower(name, context.temp_allocator)
	for m in p.members do if !m.gone && m.key == key do return true
	return false
}

// The picture on a thing's look goes into a package.
pakdin_put_look :: proc(picture: string) {
	tex := texture.texture_lookup(picture)
	if tex == nil || !tex.painted {
		ok: bool
		why: string
		if tex, ok, why = texture.texture_load(picture); !ok {
			edit_message = fmt.bprintf(edit_message_buf[:], "The picture can't be read: %s", why)
			return
		}
	}
	name := picture_short_name(picture)
	from: Package_File
	defer package_file_destroy(&from)
	edit_message = fmt.bprintf(edit_message_buf[:], "%s", pakdin_put_picture(tex.pixels, tex.width, tex.height, filepath.stem(name), &from))
}

// The chosen picture goes into the Texture suite.
@(private = "file")
pakdin_open_picture :: proc(sc: ^scene.Scene, h: ^scene.History) {
	s := &pakdin.state
	if s.chosen.kind != .File do return
	m := s.chosen.pack.members[s.chosen.member]
	data, err := pakview.read(s.chosen.pack, s.chosen.member)
	if err != nil {
		pakview.report(&pakdin.view, "This picture can't be read.")
		return
	}
	defer delete(data)
	tw, th, rgba, ok := texture.decode_image(data, m.name)
	if !ok {
		pakview.report(&pakdin.view, "It is damaged or not a picture OdinRay knows.")
		return
	}
	defer delete(rgba)
	if opened, why := suite_open_from_package(sc, h, package_file_of(s.chosen), rgba, tw, th); !opened do pakview.report(&pakdin.view, why)
}

// Put a thing into a package as an MD3 with its pictures, as one change there: under the name of the missing model that is
// chosen, else under its own. What was there under these names is replaced. Returns what to tell the user.
pakdin_put_model :: proc(s: ^scene.Scene, n: ^scene.Node) -> string {
	m, owned := export_mesh_of(s, n)
	if m == nil do return "This thing can't be a model."
	defer if owned do scene.mesh_destroy(m)
	if !pakdin_show() do return edit_message
	v, st := &pakdin.view, &pakdin.state
	own := pakdin_own_package()
	if own == nil do return pakdin_no_package()
	stem := ""
	if name := st.chosen.name; st.chosen.kind == .Missing && strings.has_suffix(name, ".md3") do stem = strings.clone(name[:len(name) - 4], context.temp_allocator)
	else if own.game && st.chosen.kind == .File && st.chosen.pack == own &&
	        strings.has_suffix(st.chosen.name, ".md3") && filepath.stem(st.chosen.name) == n.name {
		stem = strings.trim_suffix(st.chosen.name, ".md3")
	} else {
		dir := quake3.player_clean_name(filepath.stem(own.label), "package")
		stem = fmt.tprintf("models/%s/%s", dir[:min(len(dir), 24)], quake3.player_clean_name(n.name, "model")[:])
		stem = stem[:min(len(stem), 56)]
	}
	files, ok, why := model_files(s, n, m, stem)
	defer quake3.player_entries_free(&files)
	if ok {
		inputs := make([dynamic]archive.Input, context.temp_allocator)
		over := make([dynamic]string, context.temp_allocator)
		#reverse for f in files do if package_has(own, f.name) do append(&over, f.name)
		for f in files do append(&inputs, archive.Input{name = f.name, data = f.data})
		note := fmt.tprintf(" %s.", why) if why != "" else ""
		if why = pakview.add_files(st, own, inputs[:]); why == "" {
			v.again = true
			said := fmt.tprintf("In %s as %s.md3. Save it in the Pakdin window.%s", own.label, stem, note)
			if len(over) > 0 do said = fmt.tprintf("Replaced in %s: %s. Undo there brings it back.%s", own.label, strings.join(over[:], ", ", context.temp_allocator), note)
			if len(over) > 0 || note != "" do pakview.report(v, said)
			return said
		}
	}
	pakview.report(v, why)
	return fmt.tprintf("Not put into the package: %s.", why)
}

// The chosen model is added to the scene with the pictures its preview shows: copies, the package isn't needed any more.
@(private = "file")
pakdin_open_model :: proc(sc: ^scene.Scene, h: ^scene.History) -> scene.Node_ID {
	s, v := &pakdin.state, &pakdin.view
	if s.chosen.kind != .File do return 0
	if edit.on {
		pakview.report(v, "Leave point editing in the main window first (Tab).")
		return 0
	}
	data, pictures, wears, why := pakview.read_model(s, s.chosen, context.temp_allocator)
	if why != "" {
		pakview.report(v, why)
		return 0
	}
	m, ok, wrong := quake.read_md3(data)
	if !ok || len(m.faces) == 0 {
		pakview.report(v, wrong if !ok else "There is nothing in it to see.")
		scene.mesh_destroy(&m)
		return 0
	}
	names := make([]string, len(pictures), context.temp_allocator)
	unread := 0
	for file, i in pictures do if names[i], ok = picture_inside(file); !ok do unread += 1
	for _, g in m.groups {
		at := wears[g] if g < len(wears) else -1
		if !s.chosen.pack.game && at >= 0 && names[at] != "" do scene.mesh_drop_shader(&m, g)
		quake.model_picture(&m, g, strings.clone(names[at] if at >= 0 else ""))
		if at < 0 do unread += 1
	}
	m.import_scale = 1 / quake.Q1_SCALE
	name := filepath.stem(s.chosen.pack.members[s.chosen.member].name)
	if s.chosen.pack.game do sc.level.game = GAME_BOXER
	id := add_read_model(sc, h, m, name)
	sound.play(.Add)
	edit_message = fmt.bprintf(edit_message_buf[:], "added %s", name)
	if unread > 0 do edit_message = fmt.bprintf(edit_message_buf[:], "added %s, but not all its parts have a picture", name)
	return id
}

// A picture file's contents as a picture inside the scene (temp memory). JPEG and PNG stay as they are, the rest
// becomes a PNG: the scene's model files take no other.
@(private = "file")
picture_inside :: proc(file: []u8) -> (name: string, ok: bool) {
	kind, data := "png", file
	switch {
	case len(file) > 3 && file[0] == 0xff && file[1] == 0xd8: kind = "jpeg"
	case len(file) > 8 && string(file[1:4]) == "PNG":
	case:
		tex: texture.Texture
		tex.width, tex.height, tex.pixels = texture.decode_image(file, "") or_return
		defer delete(tex.pixels)
		data = texture.texture_png(&tex, quick = true) or_return
	}
	text, err := base64.encode(data, allocator = context.temp_allocator)
	return fmt.tprintf("data:image/%s;base64,%s", kind, text), err == nil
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

// One turn of the window in the main loop, like suite_frame. Returns the model it added to the scene, if one was asked
// for. The Texture suite ends its stroke on the scene when it opens another picture. free as in suite_frame.
pakdin_frame :: proc(s: ^scene.Scene, h: ^scene.History, free := true) -> (added: scene.Node_ID) {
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
	if v.want == .Open_Model {
		v.want = .None
		if free do added = pakdin_open_model(s, h)
		else do pakview.report(v, "Answer the question in the main window first.")
	}
	pakdin_wants(s, h)
	package_file_find(&suite.from)
	package_file_find(&suite.next_from)
	if pakdin.open && pakdin.quitting && !pakview.quitting(v) do pakdin.quitting = false   // Cancel: OdinRay stays open too
	return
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
pakdin_wants :: proc(s: ^scene.Scene, h: ^scene.History) {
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
	case .Open_Picture:
		pakdin_open_picture(s, h)
		return
	case .Save, .Replace_Game:
		if want == .Replace_Game do games.close_all()
		pakview.answer(v, want, nil)
		return
	}
	if pakdin.sent != .None do return   // one dialog at a time
	packages := []string{"pk3", "pak"}
	started := false
	#partial switch want {
	case .Open_Packages: started = platform.request_open_files("Open packages or finished games", nil, win)
	case .Save_As: started = platform.request_save_file("Save game as", strings.clone_to_cstring(fmt.tprintf("copy-%s", v.game.label), context.temp_allocator), nil, win)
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
	// An open texture follows the new copy of the game.
	game := v.game if want == .Save_As else nil
	old := strings.clone(game.path, context.temp_allocator) if game != nil else ""
	pakview.answer(v, want, nil if cancelled else paths)
	if game != nil && game.path != old {
		for f in ([2]^Package_File{&suite.from, &suite.next_from}) do if f.pack == old {
			delete(f.pack)
			f.pack = strings.clone(game.path)
		}
	}
	if why := platform.dialog_failure(&pakdin.win); why != "" do pakview.report(v, why)
	else if left_out > 0 do pakview.report(v, "Too many files at once: some were left out. Choose their folder instead.")
	return true
}
