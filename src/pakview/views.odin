// SPDX-License-Identifier: GPL-2.0-or-later

// Draws the state into plain memory and turns clicks and keys into calls. It owns no window: whoever has one
// gives the input, shows the pixels and asks the person for files when `want` says so.
//
//	pakview.frame(&v, pixels, w, h, input)
//	if v.want != .None do ask(v.want)        // then pakview.answer(&v, want, paths)
//	if v.again do draw(another frame)
package pakview

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "src:lib/needs"
import pak "src:lib/archive"
import "src:ui"

Key :: enum { Up, Down, Left, Right, Page_Up, Page_Down, Enter, Delete, Escape, Find, Undo, Save, Open, Help }

Input :: struct {
	pointer:   ui.Pointer,
	text:      []u8,             // typed letters
	backspace: bool,
	keys:      bit_set[Key],
	dropped:   []string,         // files and folders let go over the window
}

// What the views can't do themselves.
Want :: enum {
	None,
	Open_Packages, Open_Folder,   // packages, or a game folder
	Add_Files, Add_Folder,
	One_File,                     // the contents for a file: v.ends has the endings that fit
	Take_Out,                     // a folder to copy to
	Save_As, Replace_Game,
	New_Package,                  // a place and name for it
	Open_Map,                     // the chosen map is to be shown by the program itself: only with View.takes_maps
	Open_Picture,                 // the chosen picture is to be opened for painting: only with View.takes_pictures
	Open_Model,                   // the chosen model is to be added to the program's scene: only with View.takes_models
	Save,                         // nothing to ask: show the frame, then call answer
	Quit,                         // nothing to ask: the window can go
}

View :: struct {
	s:       ^State,
	c:       ui.Context,
	want:    Want,
	again:   bool,        // something changed while this frame was drawn
	ends:    []string,
	preview: ^Preview,    // set by the owner of the threads: see preview_begin
	preview_box: [2]int,  // the space it has, after a frame
	play:    bool,        // the preview's sound shall be heard. The owner of the sound card turns it off at its end
	played:  f32,         // seconds of it, told by that owner
	look:    Look_At,
	takes_maps: bool,     // the program can show a map in its own scene: there is a button for it
	takes_pictures: bool, // and paint on a picture
	takes_models: bool,   // and add a model to its scene

	// Not for callers.
	message:     [400]u8,
	message_len: int,
	message_bad: bool,
	last_query:  string,
	last_buf:    [128]u8,
	tree_at:     int,         // the first row that shows
	follow:      bool,        // scroll to the chosen row
	seen_row:    int,
	text_at, side_at, list_at: int,
	seen:        Ref,         // what the scrolled places belong to
	seen_name:   [256]u8,
	box:         enum { None, Keys, Into, Quit, Game },
	game:        ^Pack,
	quit_after:  bool,
	turning:     bool,        // the model is held by the mouse
	hold:        [2]int,
	save_waits:  bool,
	naming:      bool,
	name:        [256]u8,
	name_len:    int,
	todo:        struct { kind: enum { None, Add, Fix, Replace }, ref: Ref, name: [256]u8, paths: [dynamic]string },
}

// Colours with a meaning: the first on dark ground, the second on bright.
@(private) RED :: [2]u32{0xff7a6b, 0xa01810}
@(private) GREEN :: [2]u32{0x8fe39a, 0x0b5a22}
@(private) BLUE :: [2]u32{0x8fd3ff, 0x123f9c}
@(private) UNDER :: [2]u32{0x4d6f88, 0x5a78b8}   // under a name that can be clicked

@(private)
on :: proc(ground: u32, color: [2]u32) -> u32 { return color[1] if bright(ground) else color[0] }

@(private)
bright :: proc(c: u32) -> bool { return (c >> 16 & 255) * 3 + (c >> 8 & 255) * 6 + (c & 255) > 1280 }
@(private) TOP :: 22
@(private) BOTTOM :: 16
@(private) LEFT :: 206
@(private) RIGHT :: 203
@(private) ROW :: 13

@(private) ID :: enum int { None, Open, Open_Menu, Add, Add_Menu, Take, Undo, Save, Show, Keys, Search, Clear, Only, Fix = 20, Replace, Rename, Delete, Name, Name_Ok, Name_No, Play, Scene, Box = 40 }

// The program's own colours. OdinRay keeps its look, so there this is not called.
dark :: proc() {
	l := &ui.LOOKS[0]
	l.bevel, l.finish, l.paper = 1, .Candy, 0x5c5c7c
	ui.COLORS = {
		background = 0x2a2a3c, border = 0x101018, text = 0xf2eedd, dim = 0xaaa8bd, hover = 0x565679, pressed = 0xa8502a, accent = 0xa8502a,
		bevel_light = 0x5c5c7c, bevel_dark = 0x1a1a26, title = 0x3a3a55, title_left = 0x543193, title_right = 0x25336a, title_text = 0xf2eedd,
		button = 0x43435f, field = 0x1c1c29, key = 0xf2eedd, editing = 0x101018,
	}
}

view_destroy :: proc(v: ^View) {
	drop_todo(v)
	delete(v.todo.paths)
	preview_free(v.preview)
	v^ = {}
}

frame :: proc(v: ^View, pixels: []u32, w, h: int, input: Input) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	c := &v.c
	c.framebuffer, c.w, c.h, c.pointer = pixels, w, h, input.pointer
	c.changed, v.again = false, false
	// A box takes all clicks. Its own buttons are drawn after this is taken off.
	c.modal = v.box != .None
	c.text_input = {bytes = input.text, backspace = input.backspace, submit = .Enter in input.keys, cancel = .Escape in input.keys}
	if c.focus_id != 0 do for b in input.text do if b >= 128 {
		tell(v, "Only English letters can be typed here", true)
		break
	}
	if len(input.dropped) > 0 do drop(v, input.dropped)
	keys(v, input.keys)
	see(v)

	fill(c, {0, 0, w, h}, ui.COLORS.background)
	draw_top(v)
	draw_tree(v, {0, TOP, LEFT, h - TOP - BOTTOM})
	fill(c, {LEFT, TOP, 1, h - TOP - BOTTOM}, ui.COLORS.title)
	draw_middle(v, {LEFT + 1, TOP, w - LEFT - RIGHT - 2, h - TOP - BOTTOM})
	fill(c, {w - RIGHT - 1, TOP, 1, h - TOP - BOTTOM}, ui.COLORS.title)
	draw_side(v, {w - RIGHT, TOP, RIGHT, h - TOP - BOTTOM})
	draw_bottom(v, {0, h - BOTTOM, w, BOTTOM})
	ui.overlays(c)
	if v.box != .None {
		c.modal = false
		draw_box(v)
	}
	if c.changed do v.again = true
}

// The paths the person chose for a want, none if they changed their mind.
answer :: proc(v: ^View, want: Want, paths: []string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	s := v.s
	#partial switch want {
	case .Save_As, .Replace_Game:
		p := v.game
		v.game, v.box = nil, .None
		if p == nil || want == .Save_As && len(paths) == 0 {
			v.quit_after = false
			return
		}
		path := ""
		if want == .Save_As {
			path = paths[0]
			if path == "" || find_pack(s, full_path(path, context.temp_allocator)) != nil {
				tell(v, "Choose an unused name for the game.", true)
				v.quit_after = false
				return
			}
		}
		if why := save(s, p, path); why != "" {
			v.quit_after = false
			tell(v, why, true)
		} else if unsaved(v) do answer(v, .Save, nil)
		else {
			tell(v, fmt.tprintf("Saved %s.", p.label))
			if v.quit_after do v.want = .Quit
		}
		return
	case .Save:
		if s.checking != nil || s.reading > 0 {
			v.save_waits = true
			return
		}
		v.save_waits = false
		list := changes(s, context.temp_allocator)
		for change in list do if change.pack.game {
			v.box, v.game, v.again = .Game, change.pack, true
			return
		}
		n := len(list)
		if why := save(s); why != "" {
			v.quit_after = false
			tell(v, why, true)
		} else {
			tell(v, fmt.tprintf("Saved %s.", plural(n, "change", "changes")))
			if v.quit_after do v.want = .Quit
		}
		return
	case .None, .Quit: return
	}
	if len(paths) == 0 {
		if want == .One_File || want == .New_Package do drop_todo(v)
		return
	}
	#partial switch want {
	case .Open_Packages, .Open_Folder:
		why := ""
		for p in paths do if bad := open(s, p); bad != "" do why = bad
		tell(v, why, true)
	case .Add_Files, .Add_Folder: plan(v, .Add, paths)
	case .One_File: plan(v, .Fix if s.chosen.kind == .Missing else .Replace, paths[:1])
	case .Take_Out:
		why := take_out(s, s.chosen, paths[0])
		tell(v, why if why != "" else "Copied. The package stays as it is.", why != "")
	case .New_Package:
		path := paths[0]
		if !has_end(path, ".pk3") && !has_end(path, ".pak") do path = fmt.tprintf("%s.pk3", path)
		p, why := new_package(s, path)
		if why != "" {
			drop_todo(v)
			tell(v, why, true)
			return
		}
		carry_out(v, p)
	}
}

// Something went wrong outside the views.
report :: proc(v: ^View, why: string) { tell(v, why, true) }

// The window is asked to close.
quit :: proc(v: ^View) {
	if len(changes(v.s, context.temp_allocator)) == 0 do v.want = .Quit
	else do v.box, v.again = .Quit, true
}

// Whether the question of quit is still open, or its Save not done. When it ends without want = .Quit, the window stays.
quitting :: proc(v: ^View) -> bool { return v.box == .Quit || v.quit_after }

unsaved :: proc(v: ^View) -> bool { return len(changes(v.s, context.temp_allocator)) > 0 }

// ---------------------------------------------------------------- what is to be done

@(private)
tell :: proc(v: ^View, text: string, bad := false) {
	v.message_len, v.message_bad = copy(v.message[:], text), bad
	v.again = true
}

@(private)
drop_todo :: proc(v: ^View) {
	for p in v.todo.paths do delete(p, v.s.allocator)
	clear(&v.todo.paths)
	v.todo.kind = .None
}

// Keeps what is to be done, and asks for the package first when the file's own can't be changed.
@(private)
plan :: proc(v: ^View, kind: type_of(v.todo.kind), paths: []string) {
	s := v.s
	drop_todo(v)
	v.todo.kind, v.todo.ref = kind, s.chosen
	v.todo.ref.name = string(v.todo.name[:copy(v.todo.name[:], s.chosen.name)])
	v.todo.paths.allocator = s.allocator
	for p in paths do append(&v.todo.paths, strings.clone(p, s.allocator))
	p := s.chosen.pack
	if p == nil && len(s.packs) == 1 do p = s.packs[0]
	if p != nil && p.locked == "" do carry_out(v, p)
	else do v.box = .Into
	v.again = true
}

@(private)
carry_out :: proc(v: ^View, p: ^Pack) {
	s, t := v.s, &v.todo
	n, before := len(t.paths), len(s.steps)
	why := ""
	switch t.kind {
	case .None:
	case .Add:
		into := ""
		if t.ref.kind == .Folder do into = t.ref.name
		if t.ref.kind == .File || t.ref.kind == .Missing do into = t.ref.name[:strings.last_index_byte(t.ref.name, '/') + 1]
		// The folder as it is written in the package, not in lower case.
		if t.ref.kind == .Folder || t.ref.kind == .File do for m, i in t.ref.pack.members do if !m.gone && below(t.ref, m, i) {
			into = m.name[:len(into)]
			break
		}
		why = add(s, p, into, t.paths[:])
	case .Fix: why = fix(s, p, t.ref.name, t.paths[0])
	case .Replace: why = replace(s, t.ref, t.paths[0], p if p != t.ref.pack else nil)
	}
	if why != "" do tell(v, why, true)
	else if len(s.steps) > before {
		tell(v, "")
		if n > 0 do reveal_quietly(v)
	}
	drop_todo(v)
}

// Opens the folders around the chosen file, but leaves the search as it is.
@(private)
reveal_quietly :: proc(v: ^View) {
	s := v.s
	if s.query_len == 0 && s.only == .All do reveal(s, s.chosen)
	v.follow = true
}

// Dropping an installer opens its directory for inspection too.
attached :: proc(path: string) -> bool {
	a, err := pak.open(path, mode = .Inspect)
	if err != nil do return false
	defer pak.close(&a)
	return a.prefix > 0
}

@(private)
drop :: proc(v: ^View, paths: []string) {
	s := v.s
	if v.box != .None do return
	packages := true
	for p in paths do if !has_end(p, ".pk3") && !has_end(p, ".pak") && !attached(p) do packages = false
	if packages || len(s.packs) == 0 do answer(v, .Open_Packages, paths)
	else if s.chosen.kind == .Missing && len(paths) == 1 do plan(v, .Fix, paths)
	else do plan(v, .Add, paths)
}

@(private)
ask_file :: proc(v: ^View) {
	s := v.s
	v.ends = nil
	name := s.chosen.name
	if s.chosen.kind != .Missing && s.chosen.kind != .File do return
	kind := needs.Kind.Script
	if s.chosen.kind == .Missing do for m in s.missing do if s.result.files[m.file].name == name do kind = s.result.files[m.file].kind
	for e in needs.PICTURES do if kind == .Picture || strings.has_suffix(name, e) do v.ends = needs.PICTURES[:]
	for e in needs.SOUNDS do if kind == .Sound || strings.has_suffix(name, e) do v.ends = needs.SOUNDS[:]
	v.want = .One_File
}

@(private)
delete_chosen :: proc(v: ^View) {
	why := remove(v.s, v.s.chosen)
	tell(v, why, true)
	v.follow = true
}

@(private)
keys :: proc(v: ^View, all: bit_set[Key]) {
	c, s := &v.c, v.s
	if all == {} do return
	if v.box != .None {
		if .Escape in all && v.box == .Game do v.game, v.quit_after = nil, false
		if .Escape in all && v.box != .Into || .Help in all && v.box == .Keys do v.box = .None
		else if .Escape in all {
			v.box = .None
			drop_todo(v)
		}
		if v.box == .None do c.text_input = {}
		return
	}
	if c.open_id != 0 {
		if .Escape in all do ui.menu_close(c)
		return
	}
	typing := c.focus_id != 0
	switch {
	case .Help in all: v.box = .Keys
	case .Open in all: v.want = .Open_Packages
	case .Save in all: if len(changes(s, context.temp_allocator)) > 0 do v.want = .Save
	case .Undo in all: undo_one(v)
	case .Find in all:
		c.focus_id, c.text_fresh = int(ID.Search), true
		c.text_start_len = copy(c.text_start[:], s.query[:s.query_len])
	}
	if v.naming do return   // the field takes the rest
	page := max((c.h - TOP - BOTTOM - 45) / ROW - 1, 1)
	if .Up in all do move(s, .Up)
	if .Down in all do move(s, .Down)
	if .Left in all do move(s, .Left)
	if .Right in all do move(s, .Right)
	if .Page_Up in all do for _ in 0 ..< page do move(s, .Up)
	if .Page_Down in all do for _ in 0 ..< page do move(s, .Down)
	if all & {.Up, .Down, .Left, .Right, .Page_Up, .Page_Down} != {} do v.follow = true
	if typing do return
	if .Enter in all {
		if s.chosen.kind == .Missing do ask_file(v)
		else if v.preview != nil && len(v.preview.sound.pcm) > 0 && shows_chosen(v) do v.play = !v.play
		else do toggle(s, s.chosen)
	}
	if .Delete in all && (s.chosen.kind == .File || s.chosen.kind == .Folder) do delete_chosen(v)
	if .Escape in all && (s.query_len > 0 || s.only != .All) {
		search(s, "", .All, s.show)
		reveal_chosen(v)
	}
}

@(private)
undo_one :: proc(v: ^View) {
	if undo(v.s) do tell(v, "The last change is taken back.")
	v.follow = true
}

@(private)
reveal_chosen :: proc(v: ^View) {
	if v.s.chosen.kind != .None do reveal(v.s, v.s.chosen)
	v.follow = true
}

// ---------------------------------------------------------------- the bars

@(private)
draw_top :: proc(v: ^View) {
	c, s := &v.c, v.s
	fill(c, {0, 0, c.w, TOP}, ui.COLORS.title)
	n := len(changes(s, context.temp_allocator))
	if ui.button(c, int(ID.Open), 4, 3, 52, 16, "Open...") do ui.menu_open(c, int(ID.Open_Menu))
	switch ui.menu(c, int(ID.Open_Menu), 4, 19, {"Packages or games", "Game folder"}, {"Ctrl+O"}, nil) {
	case 0: v.want = .Open_Packages
	case 1: v.want = .Open_Folder
	}
	if ui.button(c, int(ID.Add), 60, 3, 46, 16, "Add...", nil, len(s.packs) > 0) do ui.menu_open(c, int(ID.Add_Menu))
	switch ui.menu(c, int(ID.Add_Menu), 60, 19, {"Files", "A folder"}, nil, nil) {
	case 0: v.want = .Add_Files
	case 1: v.want = .Add_Folder
	}
	if ui.button(c, int(ID.Take), 110, 3, 74, 16, "Take out...", nil, s.chosen.kind != .None && s.chosen.kind != .Missing) do v.want = .Take_Out
	if ui.button(c, int(ID.Undo), 198, 3, 40, 16, "Undo", nil, len(s.steps) > 0) do undo_one(v)
	if main_button(c, .Save, {242, 3, 62, 16}, fmt.tprintf("Save (%d)", n) if n > 0 else "Save", n > 0) do v.want = .Save

	x := c.w - RIGHT - 72
	text(c, {0, 0, c.w, TOP}, x - 28, 7, "Show", bar_dim())
	// shortcut: a list holds 32 rows, so of more packages only the highest 31 can be shown alone. Until a folder has more.
	names := make([dynamic]string, context.temp_allocator)
	append(&names, "all packages" if len(s.packs) != 1 else "1 package")
	if len(s.packs) == 2 do names[0] = "both packages"
	if len(s.packs) > 2 do names[0] = fmt.tprintf("all %d packages", len(s.packs))
	first := max(len(s.packs) - (ui.MAX_DROPDOWN_ROWS - 1), 0)
	now := 0
	for p, i in s.packs[first:] {
		append(&names, p.label)
		if p == s.show do now = i + 1
	}
	if picked := ui.dropdown(c, int(ID.Show), x, 3, c.w - 64 - x, 16, names[:], now); picked != now {
		s.show = nil if picked == 0 else s.packs[first + picked - 1]
		refresh_rows(s)
		v.follow, v.again = true, true
	}
	if ui.button(c, int(ID.Keys), c.w - 60, 3, 56, 16, "Keys F1") do v.box = .Keys
}

@(private)
draw_bottom :: proc(v: ^View, r: ui.Rect) {
	c, s := &v.c, v.s
	fill(c, r, ui.COLORS.title)
	missing := s.counts[.Missing]
	n := len(changes(s, context.temp_allocator))
	line, col := "", bar_dim()
	switch {
	case v.want == .Save || v.save_waits: line = "Saving..."
	case v.message_len > 0: line, col = string(v.message[:v.message_len]), on(ui.COLORS.title, RED) if v.message_bad else on(ui.COLORS.title, GREEN)
	case len(s.packs) == 0: line = "Open a package or a game folder, or drag it onto the window."
	case s.checking != nil || s.checked_version < 0: line = fmt.tprintf("Reading %s to see what is missing...", plural(len(s.packs), "package", "packages"))
	case:
		waits := fmt.tprintf("%s for Save (Ctrl+S).", plural(n, "change waits", "changes wait")) if n > 0 else "No changes yet."
		what := "files that are found" if s.query_len > 0 else "files"
		if missing > 0 do line, col = fmt.tprintf("%s missing. %s", plural(missing, "file is", "files are"), waits), on(ui.COLORS.title, RED)
		else do line, col = fmt.tprintf("Nothing is missing. %s", waits), on(ui.COLORS.title, GREEN)
		if s.query_len > 0 && missing == 0 do line, col = fmt.tprintf("None of the %s is missing. %s", what, waits), bar_dim()
	}
	text(c, r, 6, r.y + 4, fit(line, r.w - 12), col)
}

// Less important words on a bar.
@(private)
bar_dim :: proc() -> u32 { return ui.COLORS.dim if bright(ui.COLORS.title) == bright(ui.COLORS.background) else ui.COLORS.title_text }

// ---------------------------------------------------------------- left: the tree

@(private)
draw_tree :: proc(v: ^View, r: ui.Rect) {
	c, s := &v.c, v.s
	if ui.text_field(c, int(ID.Search), 4, r.y + 4, r.w - 8, 18, s.query[:], &s.query_len) {}
	if s.query_len == 0 && c.focus_id != int(ID.Search) do text(c, r, 9, r.y + 9, "Search a name or path (Ctrl+F)", ui.COLORS.dim)
	if s.query_len > 0 && ui.button(c, int(ID.Clear), r.w - 20, r.y + 6, 14, 14, "x") {
		s.query_len = 0
		c.focus_id = 0
	}
	if now := string(s.query[:s.query_len]); now != v.last_query {
		v.last_query = string(v.last_buf[:copy(v.last_buf[:], now)])
		refresh_rows(s)
		v.follow, v.again = true, true
	}
	y := r.y + 25
	x := 4
	for only in Only {
		if only == .Damaged && s.counts[only] == 0 && s.only != only do continue
		label := fmt.tprintf("%v %d", only, s.counts[only])
		wide := ui.text_width(label) + 10
		if x + wide > r.w - 4 do x, y = 4, y + 17
		plain := ui.COLORS
		if only == s.only do ui.COLORS.button, ui.COLORS.hover = plain.accent, plain.accent
		clicked := ui.button(c, int(ID.Only) + int(only), x, y, wide, 15, label)
		ui.COLORS = plain
		if clicked && s.only != only {
			s.only = only
			refresh_rows(s)
			v.follow, v.again = true, true
		}
		x += wide + 3
	}
	list := ui.Rect{4, y + 18, r.w - 8, r.y + r.h - y - 21}
	ui.draw_bevel(c, list, list, ui.COLORS.field, false)
	fits := max((list.h - 4) / ROW, 1)
	if v.follow || s.chosen_row != v.seen_row {
		if s.chosen_row < v.tree_at do v.tree_at = s.chosen_row
		if s.chosen_row >= v.tree_at + fits do v.tree_at = s.chosen_row - fits + 1
	}
	v.follow, v.seen_row = false, s.chosen_row
	scroll(c, list, &v.tree_at, len(s.rows), fits, 3)
	inner := ui.Rect{list.x + 2, list.y + 2, list.w - (11 if len(s.rows) > fits else 4), list.h - 4}
	clicked := -1
	for i in v.tree_at ..< min(v.tree_at + fits, len(s.rows)) {
		row := s.rows[i]
		ry := inner.y + 1 + (i - v.tree_at) * ROW
		line := ui.Rect{inner.x, ry - 2, inner.w, 12}
		if same_ref(row.ref, s.chosen) do fill(c, line, ui.COLORS.accent)
		else if over(c, line) do fill(c, line, ui.COLORS.hover)
		if over(c, line) && c.pointer.pressed do clicked = i
		rx := inner.x + 3 + row.depth * 9
		folder := row.ref.kind == .Package || row.ref.kind == .Folder
		if folder {
			if row.open do ui.triangle(c, inner, {rx, ry + 2}, {rx + 6, ry + 2}, {rx + 3, ry + 6}, ui.COLORS.dim)
			else do ui.triangle(c, inner, {rx + 1, ry}, {rx + 1, ry + 7}, {rx + 5, ry + 3}, ui.COLORS.dim)
		}
		end := inner.x + inner.w
		if .Hidden in row.marks && !folder {
			end -= 38
			text(c, inner, end, ry, "hidden", ui.COLORS.dim)
		}
		if row.marks - {.Hidden} != {} {
			end -= 11
			broken := row.marks & {.Missing, .Damaged} != {}
			if folder do fill(c, {end + 3, ry + 2, 4, 4}, 0xff5a4a if broken else 0x4fae68)
			else {
				fill(c, {end, ry - 1, 9, 10}, 0xc23b30 if broken else 0x2f7d45)
				text(c, inner, end + 2, ry, "!" if .Missing in row.marks else ("x" if .Damaged in row.marks else "+"), 0xffffff)
			}
		}
		label := row.label
		if row.ref.kind == .Package do label = fmt.tprintf("%s%s", label, " (new)" if row.ref.pack.fresh else (" (read only)" if row.ref.pack.locked != "" else ""))
		text(c, inner, rx + 10, ry, fit(label, end - rx - 12), ui.COLORS.dim if .Hidden in row.marks && !folder else ui.COLORS.text)
	}
	if len(s.rows) == 0 && len(s.packs) > 0 do text(c, inner, inner.x + 6, inner.y + 6, "Nothing like it is here." if s.query_len > 0 || s.only == .All else "There are none.", ui.COLORS.dim)
	if clicked >= 0 {
		c.focus_id = 0
		tell(v, "")
		choose(s, s.rows[clicked].ref)
		v.seen_row = s.chosen_row
		toggle(s, s.chosen)
	}
}

// ---------------------------------------------------------------- middle: the file and the changes

@(private)
draw_middle :: proc(v: ^View, all: ui.Rect) {
	c, s := &v.c, v.s
	list := changes(s, context.temp_allocator)
	r := all
	r.h -= draw_changes(v, all, list)
	x, y, wide := r.x + 7, r.y + 20, r.w - 14
	ref := s.chosen
	title := "Nothing is chosen"
	#partial switch ref.kind {
	case .Package: title = ref.pack.label
	case .Folder: title = last_part(ref.name)
	case .File: title = last_part(ref.pack.members[ref.member].name)
	case .Missing: title = last_part(ref.name)
	}
	head(c, {r.x, r.y, r.w, 14}, fit(title, r.w - 12))
	if v.naming {
		text(c, r, x, y, "New name:", ui.COLORS.dim)
		// The field takes away one byte at a time: the others of a letter go first.
		if c.text_input.backspace && !c.text_fresh do for v.name_len > 1 && v.name[v.name_len - 1] & 0xc0 == 0x80 do v.name_len -= 1
		if c.focus_id == int(ID.Name) && c.pointer.pressed && over(c, {x, y + 12, wide, 18}) do c.text_fresh = false
		done := ui.text_field(c, int(ID.Name), x, y + 12, wide, 18, v.name[:], &v.name_len)
		ok := main_button(c, .Name_Ok, {x, y + 36, 60, 16}, "Rename")
		no := ui.button(c, int(ID.Name_No), x + 64, y + 36, 60, 16, "Cancel")
		text(c, r, x, y + 60, fit(fmt.tprintf("It stays in %s", folder_of(ref)), wide) if strings.last_index_any(string(v.name[:v.name_len]), "/\\") < 0 else "The folders count from the package.", ui.COLORS.dim)
		text(c, r, x, y + 72, "To move it, type its folders too.", ui.COLORS.dim)
		if c.text_fresh do text(c, r, x, y + 90, "Click the name to change its end.", ui.COLORS.dim)
		if done || ok {
			why := rename(s, ref, new_name(ref, string(v.name[:v.name_len])))
			if why != "" {
				tell(v, why, true)
				c.focus_id = int(ID.Name)
			} else {
				tell(v, "")
				reveal_quietly(v)
				v.naming, c.focus_id = false, 0
			}
		} else if no || c.focus_id != int(ID.Name) && c.pointer.released && !over(c, {x, y, wide, 60}) || c.text_input.cancel {
			v.naming, c.focus_id = false, 0
			v.again = true
		}
		return
	}
	buttons := ui.Rect{x, r.y + r.h - 22, wide, 16}
	box := ui.Rect{x, y + 14, wide, buttons.y - y - 20}
	v.preview_box = {box.w - 4, box.h - 4}
	switch ref.kind {
	case .None:
		for t, i in ([?]string{"Open a package or a game folder,", "or drag it onto the window.", "", "Then click a file in the tree."} if len(s.packs) == 0 else {"Click a file in the tree.", "", "", ""}) {
			text(c, r, x, y + i * 11, t, ui.COLORS.dim)
		}
	case .Package, .Folder:
		n, size := 0, 0
		for m, i in ref.pack.members do if !m.gone && !strings.has_suffix(m.key, "/") && below(ref, m, i) {
			n += 1
			size += m.size
		}
		text(c, r, x, y, fmt.tprintf("%s, %s unpacked", plural(n, "file", "files"), bytes(size)))
		if ref.kind == .Package {
			text(c, r, x, y + 12, ui.path_end(ref.pack.path, wide), ui.COLORS.dim)
			if ref.pack.locked != "" do paragraph(c, {x, y + 30, wide, 60}, fmt.tprintf("It is read only: %s. Changes to its files go into another package.", ref.pack.locked), ui.COLORS.dim)
			if ref.pack.fresh do paragraph(c, {x, y + 30, wide, 60}, "It is new. The first Save writes it.", ui.COLORS.dim)
		} else do change_buttons(v, {x, y + 18, wide, 16}, false)
	case .Missing:
		text(c, r, x, y, ui.path_end(ref.name, wide))
		draw_missing(v, box)
		text(c, r, x, buttons.y + 4, "Or drag it here.", ui.COLORS.dim)
	case .File:
		m := ref.pack.members[ref.member]
		p := v.preview if shows_chosen(v) else nil
		facts := bytes(m.size)
		if p != nil && p.picture.w > 0 && !p.is_map do facts = fmt.tprintf("%d x %d, %s", p.picture.w, p.picture.h, fmt.tprintf("with alpha, %s", facts) if p.picture.alpha else facts)
		if p != nil && len(p.sound.pcm) > 0 do facts = fmt.tprintf("%s, %d Hz, %s", length(seconds(p.sound)), p.sound.rate, "stereo" if p.sound.channels == 2 else "mono")
		if p != nil && len(p.shape.paint) > 0 do facts = fmt.tprintf("%s, %s", plural(len(p.shape.paint), "triangle", "triangles"), plural(p.shape.frames, "frame", "frames"))
		if m.hidden do facts = fmt.tprintf("%s, hidden by %s", facts, hidden_by(s, m.key))
		text(c, r, x, y, fit(facts, wide))
		if v.takes_maps && strings.has_suffix(m.key, ".bsp") {
			box.h -= 34
			v.preview_box.y = box.h - 4
			open_map := main_button(c, .Scene, {x, box.y + box.h + 5, 130, 16}, "Open in the scene")
			text(c, r, x, box.y + box.h + 24, "It comes as plain shapes only.", ui.COLORS.dim)
			if open_map {
				if len(list) > 0 do tell(v, "Save first: the scene reads the packages from the disk.", true)
				else do v.want = .Open_Map
			}
		}
		if v.takes_pictures && kind_of(m.key) == .Picture {
			box.h -= 22
			v.preview_box.y = box.h - 4
			if main_button(c, .Scene, {x, box.y + box.h + 5, 180, 16}, "Open in the Texture suite") do v.want = .Open_Picture
		}
		if v.takes_models && kind_of(m.key) == .Model {
			box.h -= 22
			v.preview_box.y = box.h - 4
			if main_button(c, .Scene, {x, box.y + box.h + 5, 130, 16}, "Add to the scene") do v.want = .Open_Model
		}
		draw_preview(v, box, p, trouble(ref.pack, ref.member))
		change_buttons(v, buttons, true)
	}
}

@(private)
folder_of :: proc(ref: Ref) -> string {
	name := strings.trim_suffix(ref.name, "/")
	return name[:strings.last_index_byte(name, '/') + 1] if strings.contains(name, "/") else ref.pack.label
}

// What was typed, with the folders and the ending that it leaves out.
@(private)
new_name :: proc(ref: Ref, typed: string) -> string {
	old := ref.pack.members[ref.member].name if ref.kind == .File else strings.trim_suffix(ref.name, "/")
	to := strings.trim_space(typed)
	if to == "" do return to
	if strings.last_index_any(to, "/\\") < 0 do to = strings.concatenate({old[:strings.last_index_byte(old, '/') + 1], to}, context.temp_allocator)
	if ref.kind == .File && os.ext(to) == "" do to = strings.concatenate({to, os.ext(old)}, context.temp_allocator)
	return to
}

@(private)
change_buttons :: proc(v: ^View, r: ui.Rect, file: bool) {
	c, s := &v.c, v.s
	x := r.x
	if file {
		if ui.button(c, int(ID.Replace), x, r.y, 66, 16, "Replace...") do ask_file(v)
		x += 70
	}
	own := s.chosen.pack.locked == ""
	if ui.button(c, int(ID.Rename), x, r.y, 60, 16, "Rename", nil, own) do begin_rename(v)
	if ui.button(c, int(ID.Delete), x + 64, r.y, 50, 16, "Delete", nil, own) do delete_chosen(v)
}

// Another file was chosen since the last look: nothing of the old one stays.
@(private)
see :: proc(v: ^View) {
	s := v.s
	if same_ref(v.seen, s.chosen) do return
	v.text_at, v.side_at, v.naming = 0, 0, false
	v.play, v.look, v.turning = false, FRONT, false
	v.seen = s.chosen
	v.seen.name = string(v.seen_name[:copy(v.seen_name[:], s.chosen.name)])
}

// Opens the field for a new name of the chosen file or folder.
begin_rename :: proc(v: ^View) {
	c, s := &v.c, v.s
	if s.chosen.kind != .File && s.chosen.kind != .Folder do return
	see(v)
	v.naming = true
	name := s.chosen.name
	for m, i in s.chosen.pack.members do if !m.gone && below(s.chosen, m, i) {
		name = m.name[:len(name)]
		break
	}
	// Typing replaces it. A click into the field keeps it, to change its end.
	v.name_len = copy(v.name[:], last_part(name))
	c.focus_id, c.text_fresh = int(ID.Name), true
	c.text_start_len = copy(c.text_start[:], v.name[:v.name_len])
	v.again = true
}

@(private)
draw_missing :: proc(v: ^View, r: ui.Rect) {
	c, s := &v.c, v.s
	kind := needs.Kind.Script
	name := s.chosen.name
	for m in s.missing do if f := s.result.files[m.file]; f.name == name do kind = f.kind
	ui.draw_bevel(c, r, r, ui.COLORS.field, false)
	mid := r.x + r.w / 2
	y := r.y + max(r.h / 2 - 50, 8)
	t := "This file is missing"
	ui.display_text_at(c, r, mid - ui.display_width(t) / 2, y, t, on(ui.COLORS.field, RED))
	stem := last_part(name)
	other, effect, what := "No package has it.", "", "file"
	#partial switch kind {
	case .Picture:
		if dot := strings.last_index_byte(stem, '.'); dot > 0 do stem = stem[:dot]
		other, effect, what = fmt.tprintf("No package has %s as .tga, .jpg, .jpeg or .png.", stem), "The game shows a grey grid in its place.", "picture"
	case .Sound:
		if dot := strings.last_index_byte(stem, '.'); dot > 0 do stem = stem[:dot]
		other, effect, what = fmt.tprintf("No package has %s as .wav or .ogg.", stem), "The game stays silent there.", "sound"
	case .Model: other, effect, what = "No package has it.", "The game shows three crossed lines in its place, or nothing.", "model"
	case .Shader: other = "No script defines it."
	}
	y += 18
	y += paragraph(c, {r.x + 12, y, r.w - 24, r.h}, other) + 6
	if effect != "" do y += paragraph(c, {r.x + 12, y, r.w - 24, r.h}, effect, ui.COLORS.dim) + 6
	if kind != .Shader && main_button(c, .Fix, {mid - 70, y + 4, 140, 20}, fmt.tprintf("Add this %s...", what)) do ask_file(v)
}

@(private)
draw_preview :: proc(v: ^View, r: ui.Rect, p: ^Preview, bad: string) {
	c := &v.c
	ui.draw_bevel(c, r, r, ui.COLORS.field, false)
	in_ := ui.Rect{r.x + 2, r.y + 2, r.w - 4, r.h - 4}
	switch {
	case p == nil: text(c, in_, in_.x + 6, in_.y + 6, "Reading...", ui.COLORS.dim)
	case p.why != "" || bad != "" && len(p.lines) == 0 && p.picture.pw == 0:
		paragraph(c, {in_.x + 10, in_.y + in_.h / 2 - 16, in_.w - 20, in_.h / 2}, p.why if p.why != "" else bad, on(ui.COLORS.field, RED) if bad != "" else ui.COLORS.dim)
	case p.is_map:
		draw_picture(c, in_, p.picture, in_.h - 60)
		if p.picture.pw == 0 do text(c, in_, in_.x + 6, in_.y + 6, "It has no levelshot.", ui.COLORS.dim)
		for l, i in p.lines do text(c, in_, in_.x + 6, in_.y + in_.h - 48 + i * 12, fit(l, in_.w - 12))
	case p.picture.pw > 0: draw_picture(c, in_, p.picture, in_.h)
	case len(p.shape.paint) > 0: draw_model(v, in_, p)
	case len(p.sound.pcm) > 0: draw_sound(v, in_, p.sound)
	case:
		fits := max((in_.h - 4) / 10, 1)
		scroll(c, in_, &v.text_at, len(p.lines), fits, 3)
		for i in v.text_at ..< min(v.text_at + fits, len(p.lines)) do text(c, {in_.x, in_.y, in_.w - 8, in_.h}, in_.x + 4, in_.y + 3 + (i - v.text_at) * 10, p.lines[i])
		if len(p.lines) == 0 do text(c, in_, in_.x + 6, in_.y + 6, "It is empty.", ui.COLORS.dim)
	}
}

@(private)
draw_model :: proc(v: ^View, r: ui.Rect, p: ^Preview) {
	c := &v.c
	if over(c, r) {
		if c.pointer.pressed do v.turning, v.hold = true, {c.pointer.x, c.pointer.y}
		if c.pointer.wheel != 0 do v.look.near = clamp(v.look.near * (1 + 0.15 * f32(clamp(c.pointer.wheel, -4, 4))), 0.4, 2.6)
	}
	if v.turning {
		v.look.yaw += f32(c.pointer.x - v.hold.x) * 0.02
		v.look.pitch = clamp(v.look.pitch + f32(c.pointer.y - v.hold.y) * 0.02, -1.5, 1.5)
		v.hold = {c.pointer.x, c.pointer.y}
		if !c.pointer.down do v.turning = false
	}
	draw_shape(c, r, &p.shape, v.look)
	text(c, r, r.x + 5, r.y + r.h - 11, "Drag to turn, wheel to zoom", ui.COLORS.dim)
	if p.shape.lacking > 0 do text(c, r, r.x + 5, r.y + 5, fmt.tprintf("%s without a picture", plural(p.shape.lacking, "part", "parts")), ui.COLORS.dim)
}

@(private)
draw_sound :: proc(v: ^View, r: ui.Rect, s: Sound) {
	c := &v.c
	y := r.y + r.h / 2 - 20
	if main_button(c, .Play, {r.x + r.w / 2 - 35, y, 70, 20}, "Stop" if v.play else "Play") do v.play = !v.play
	bar := ui.Rect{r.x + 12, y + 30, r.w - 24, 6}
	ui.draw_bevel(c, bar, bar, ui.COLORS.background, false)
	all := seconds(s)
	now := min(v.played, all) if v.play else 0
	fill(c, {bar.x + 1, bar.y + 1, int(f32(bar.w - 2) * now / max(all, 0.001)), 4}, ui.COLORS.accent)
	t := fmt.tprintf("%s of %s", length(now), length(all))
	text(c, r, r.x + (r.w - ui.text_width(t)) / 2, y + 42, t, ui.COLORS.dim)
}

@(private)
length :: proc(s: f32) -> string {
	if s < 10 do return fmt.tprintf("%.1f s", s)
	return fmt.tprintf("%d:%02d", int(s) / 60, int(s) % 60)
}

@(private)
shows_chosen :: proc(v: ^View) -> bool {
	return v.preview != nil && v.s.chosen.kind == .File && v.preview.pack == v.s.chosen.pack && v.preview.member == v.s.chosen.member
}

@(private)
draw_picture :: proc(c: ^ui.Context, r: ui.Rect, p: Picture, h: int) {
	x0, y0 := r.x + (r.w - p.pw) / 2, r.y + (h - p.ph) / 2
	for y in 0 ..< p.ph do for x in 0 ..< p.pw {
		sx, sy := x0 + x, y0 + y
		if !ui.inside(ui.intersect(r, ui.viewport(c)), sx, sy) do continue
		px := p.pixels[y * p.pw + x]
		a := px >> 24
		if a < 255 {
			// Over a checkerboard, so that what is see-through shows.
			back: u32 = 0x6a6a78 if (x / 8 + y / 8) % 2 == 0 else 0x50505e
			mix: u32
			for k in ([3]uint{16, 8, 0}) do mix |= (((px >> k & 255) * a + (back >> k & 255) * (255 - a)) / 255) << k
			px = mix
		}
		c.framebuffer[sy * c.w + sx] = px & 0xffffff
	}
}

// The changes that wait, at the bottom of the middle. Gives back their height.
@(private)
draw_changes :: proc(v: ^View, r: ui.Rect, list: []Change) -> int {
	if len(list) == 0 do return 0
	c, s := &v.c, v.s
	fits := min(len(list), 4)
	h := 18 + fits * 12 + 4 + 22
	y := r.y + r.h - h
	head(c, {r.x, y, r.w, 14}, fmt.tprintf("Changes, not saved yet (%d)", len(list)))
	area := ui.Rect{r.x, y + 16, r.w, fits * 12 + 2}
	scroll(c, area, &v.list_at, len(list), fits, 1)
	go_to := -1
	for i in v.list_at ..< min(v.list_at + fits, len(list)) {
		ch := list[i]
		ly := area.y + 2 + (i - v.list_at) * 12
		line := ui.Rect{r.x + 4, ly - 2, r.w - 14, 12}
		if over(c, line) {
			fill(c, line, ui.COLORS.hover)
			if c.pointer.pressed do go_to = i
		}
		words := [?]string{"added", "replaced", "renamed", "deleted"}
		text(c, area, r.x + 7, ly, "-" if ch.kind == .Deleted else "+", on(ui.COLORS.background, RED if ch.kind == .Deleted else GREEN))
		text(c, area, r.x + 17, ly, words[int(ch.kind)])
		text(c, area, r.x + 71, ly, fit(last_part(ch.pack.members[ch.member].name), r.w - 84))
	}
	into, several := list[0].pack, false
	for ch in list do if ch.pack != into do several = true
	paragraph(c, {r.x + 7, area.y + area.h + 2, r.w - 14, 22}, fmt.tprintf("Save writes %s anew. Until then nothing on the disk changes.", "the packages" if several else into.label), ui.COLORS.dim)
	if go_to >= 0 && list[go_to].kind != .Deleted {
		ch := list[go_to]
		reveal(s, {.File, ch.pack, ch.member, ch.pack.members[ch.member].key})
		v.follow, v.again = true, true
	}
	return h + 2
}

// ---------------------------------------------------------------- right: why, users, needs

@(private)
draw_side :: proc(v: ^View, all: ui.Rect) {
	c, s := &v.c, v.s
	if s.chosen.kind != .File && s.chosen.kind != .Missing do return
	Pen :: struct { v: ^View, r: ui.Rect, y, go: int }
	heading :: proc(p: ^Pen, title: string) {
		if p.y + 14 > p.r.y && p.y < p.r.y + p.r.h do head(&p.v.c, ui.intersect({p.r.x, p.y, RIGHT, 14}, {p.r.x, p.r.y, RIGHT, p.r.h}), title)
		p.y += 20
	}
	say_line :: proc(p: ^Pen, x: int, t: string, col: u32) {
		text(&p.v.c, p.r, p.r.x + 7 + x, p.y, fit(t, p.r.w - 14 - x), col)
		p.y += 11
	}
	// The kind, and below it the name to click.
	entry :: proc(p: ^Pen, file: int) {
		c := &p.v.c
		f := p.v.s.result.files[file]
		kinds := [needs.Kind]string{.Map = "map", .Model = "model", .Skin = "skin", .Player = "player", .Shader = "shader", .Script = "script", .Picture = "picture",
			.Sound = "sound", .Video = "video", .Animation = "animations", .Navigation = "for bots", .Arena = "arena entry"}
		states := [needs.State]string{.Found = "", .Missing = ", missing", .Absent = ", none, not needed", .Damaged = ", damaged"}
		say_line(p, 0, fmt.tprintf("%s%s", kinds[f.kind], states[f.state]), ui.COLORS.dim)
		name := ui.path_end(f.name if f.kind == .Shader || f.path == "" else f.path, p.r.w - 14)
		line := ui.Rect{p.r.x + 5, p.y - 1, p.r.w - 10, 11}
		self := false
		if q, m, ok := member_of(p.v.s, file); ok do self = p.v.s.chosen.kind == .File && p.v.s.chosen.pack == q && p.v.s.chosen.member == m
		if p.v.s.chosen.kind == .Missing && f.state != .Found && f.name == p.v.s.chosen.name do self = true
		col := on(ui.COLORS.background, RED) if f.state == .Missing || f.state == .Damaged else (ui.COLORS.dim if f.state == .Absent else on(ui.COLORS.background, BLUE))
		if self && f.state == .Found do col = on(ui.COLORS.background, GREEN)
		if !self && f.state != .Absent {
			if over(c, ui.intersect(line, p.r)) {
				fill(c, ui.intersect(line, p.r), ui.COLORS.hover)
				if c.pointer.pressed do p.go = file
			}
			ui.fill_at(c, p.r, p.r.x + 7, p.y + 8, ui.text_width(name) - 1, 1, on(ui.COLORS.background, UNDER))
		}
		say_line(p, 0, name, col)
		p.y += 2
	}

	p := Pen{v = v, r = {all.x, all.y, all.w - 6, all.h}, go = -1}
	p.y = all.y - v.side_at
	r := &s.result
	heading(&p, "Why is this needed?")
	a := about(s, s.chosen)
	switch {
	case len(a.files) == 0 && (s.checking != nil || s.checked_version < 0): say_line(&p, 0, "Reading the packages...", ui.COLORS.dim)
	case len(a.files) == 0:
		p.y += paragraph(c, {all.x + 7, p.y, all.w - 14, 60}, "Nothing in these packages asks for it.", ui.COLORS.dim)
	case len(a.why) == 0 && r.files[a.files[0]].start:
		p.y += paragraph(c, {all.x + 7, p.y, all.w - 14, 60}, "It is used by itself: nothing has to ask for it.", ui.COLORS.dim)
	case:
		if len(a.why) > 0 do entry(&p, r.links[a.why[0]].from)
		for l in a.why {
			say_line(&p, 6, fmt.tprintf("| %s", how_text(r.links[l])), ui.COLORS.dim)
			p.y += 2
			entry(&p, r.links[l].to)
		}
	}
	// shortcut: 200 of each are listed. Enough to click through; the command lists all.
	if len(a.used_by) > 0 {
		p.y += 4
		heading(&p, fmt.tprintf("Also used by (%d)" if len(a.why) > 0 else "Used by (%d)", len(a.used_by)))
		for f in a.used_by[:min(len(a.used_by), 200)] do entry(&p, f)
	}
	if len(a.needs) > 0 {
		p.y += 4
		heading(&p, fmt.tprintf("Needs (%d)", len(a.needs)))
		for l in a.needs[:min(len(a.needs), 200)] do entry(&p, r.links[l].to)
	}
	total := p.y + v.side_at - all.y
	scroll(c, all, &v.side_at, total, all.h, 33)
	if p.go >= 0 {
		tell(v, "")
		if !go(s, p.go) do tell(v, "That file is no longer there.", true)
		v.follow, v.again = true, true
	}
}

@(private)
how_text :: proc(l: needs.Link) -> string {
	t := ""
	switch l.how {
	case .Surface: t = fmt.tprintf("%s", plural(l.times, "surface shows", "surfaces show"))
	case .Fog: t = "its fog is"
	case .Sky: t = "its sky shows"
	case .Entity: t = fmt.tprintf("%s names", l.detail if l.detail != "" else "a thing in it")
	case .Beside: t = "beside it belongs"
	case .Part: t = "a part of it is"
	case .Detail: t = "from far away it is"
	case .Friend: t = "with it goes"
	case .Skin: t = "its skin is"
	case .Icon: t = "its icon is"
	case .Animation: t = "it moves by"
	case .Stage: t = "it draws"
	case .Frame: t = "it draws, among others,"
	case .Video: t = "it plays"
	case .Defined: t = "it is defined in"
	}
	return t
}

// ---------------------------------------------------------------- the boxes over it

@(private)
draw_box :: proc(v: ^View) {
	c, s := &v.c, v.s
	place :: proc(c: ^ui.Context, w, h: int, title: string) -> ui.Rect {
		r := ui.Rect{(c.w - w) / 2, (c.h - h) / 2, w, h}
		ui.draw_bevel(c, r, r, ui.COLORS.background, true)
		head(c, {r.x + 2, r.y + 2, r.w - 4, 14}, title)
		return {r.x + 10, r.y + 24, r.w - 20, r.h - 30}
	}
	switch v.box {
	case .None:
	case .Game:
		r := place(c, 430, 96, "Save finished game")
		text(c, r, r.x, r.y, ui.path_end(v.game.path, r.w))
		text(c, r, r.x, r.y+16, "Updates from the makers may refuse a changed game.")
		y := r.y + 39
		if main_button(c, .Box, {r.x, y, 108, 16}, "Save as...") do v.box, v.want = .None, .Save_As
		if ui.button(c, int(ID.Box)+1, r.x+112, y, 130, 16, "Replace original") do v.box, v.want = .None, .Replace_Game
		if ui.button(c, int(ID.Box)+2, r.x+246, y, 70, 16, "Cancel") do v.box, v.game, v.quit_after = .None, nil, false
	case .Keys:
		r := place(c, 380, 262, "Keys")
		for row, i in ([?][2]string{
			{"Arrows", "move in the tree, open and close folders"}, {"Page up, down", "move a page"},
			{"Enter", "open a folder, add a missing file, play a sound"}, {"Delete", "take the file out of its package"},
			{"Ctrl+F", "search"}, {"Ctrl+Z", "take back the last change"}, {"Ctrl+S", "save"}, {"Ctrl+O", "open packages"}, {"F11", "the whole screen, and back"}, {"Escape", "leave the search or this box"},
		}) {
			text(c, r, r.x, r.y + i * 13, row[0])
			text(c, r, r.x + 92, r.y + i * 13, row[1], ui.COLORS.dim)
		}
		text(c, r, r.x, r.y + 137, "In the tree", ui.COLORS.text)
		text(c, r, r.x, r.y + 150, "! missing   x damaged   + changed   hidden: another counts", ui.COLORS.dim)
		paragraph(c, {r.x, r.y + 169, r.w, 40}, needs.GAME_CODE, ui.COLORS.dim)
		if main_button(c, .Box, {r.x, r.y + r.h - 18, 60, 16}, "Close") do v.box = .None
	case .Quit:
		n := len(changes(s, context.temp_allocator))
		r := place(c, 300, 84, "Close the window?")
		text(c, r, r.x, r.y, fmt.tprintf("%s not saved.", plural(n, "change is", "changes are")))
		y := r.y + r.h - 18
		if main_button(c, .Box, {r.x, y, 60, 16}, "Save") {
			v.box, v.quit_after, v.want = .None, true, .Save
		}
		if ui.button(c, int(ID.Box) + 1, r.x + 64, y, 110, 16, "Don't save") do v.want = .Quit
		if ui.button(c, int(ID.Box) + 2, r.x + 178, y, 60, 16, "Cancel") do v.box = .None
	case .Into:
		// The packages above the one it is in, or all when it is in none.
		open_ := make([dynamic]^Pack, context.temp_allocator)
		#reverse for p in s.packs {
			if p == v.todo.ref.pack && v.todo.kind == .Replace do break
			if p.locked == "" && len(open_) < 8 do append(&open_, p)
		}
		r := place(c, 340, 88 + len(open_) * 20, "Which package shall have it?")
		p := v.todo.ref.pack
		paragraph(c, {r.x, r.y, r.w, 24}, fmt.tprintf("%s can't be changed: %s.", p.label, p.locked) if p != nil else "Several packages are open.")
		y := r.y + 26
		for q, i in open_ {
			if ui.button(c, int(ID.Box) + 3 + i, r.x, y, r.w, 16, q.label) {
				v.box = .None
				carry_out(v, q)
				return
			}
			y += 20
		}
		if main_button(c, .Box, {r.x, y + 4, 110, 16}, "New package...") do v.box, v.want = .None, .New_Package
		if ui.button(c, int(ID.Box) + 1, r.x + 114, y + 4, 60, 16, "Cancel") {
			v.box = .None
			drop_todo(v)
		}
	}
	if v.box == .None do v.again = true
}

// ---------------------------------------------------------------- small things

@(private)
fill :: proc(c: ^ui.Context, r: ui.Rect, color: u32) { ui.fill_at(c, ui.viewport(c), r.x, r.y, r.w, r.h, color) }

@(private)
text :: proc(c: ^ui.Context, clip: ui.Rect, x, y: int, t: string, color: u32 = 0) {
	ui.text_at(c, clip, x, y, t, color if color != 0 else ui.COLORS.text)
}

@(private)
head :: proc(c: ^ui.Context, r: ui.Rect, title: string) {
	fill(c, r, ui.COLORS.title)
	ui.display_text_at(c, r, r.x + 5, r.y + 3, title, ui.COLORS.title_text)
}

// The one button that goes on with the work.
@(private)
main_button :: proc(c: ^ui.Context, id: ID, r: ui.Rect, label: string, enabled := true) -> bool {
	plain := ui.COLORS.button
	defer ui.COLORS.button = plain
	if enabled do ui.COLORS.button = ui.COLORS.accent
	return ui.button(c, int(id), r.x, r.y, r.w, r.h, label, nil, enabled)
}

@(private)
over :: proc(c: ^ui.Context, r: ui.Rect) -> bool { return !ui.pointer_held(c) && ui.inside(r, c.pointer.x, c.pointer.y) }

// The wheel, and a bar at the right that can be dragged. `at` is the first of `count` that shows.
@(private)
scroll :: proc(c: ^ui.Context, r: ui.Rect, at: ^int, count, fits, step: int) {
	most := max(count - fits, 0)
	if over(c, r) do at^ -= c.pointer.wheel * step
	if most > 0 {
		bar := ui.Rect{r.x + r.w - 7, r.y + 2, 5, r.h - 4}
		size := clamp(bar.h * fits / count, 12, bar.h)
		// Its place on the screen tells the bars apart.
		id := 100000 + r.x * 1000 + r.y
		if over(c, {bar.x - 2, bar.y, 9, bar.h}) && c.pointer.pressed do c.active = id
		if c.active == id {
			if c.pointer.down do at^ = (c.pointer.y - bar.y - size / 2) * most / max(bar.h - size, 1)
			else do c.active = 0
		}
		at^ = clamp(at^, 0, most)
		fill(c, bar, ui.COLORS.background)
		fill(c, {bar.x + 1, bar.y + (bar.h - size) * at^ / most, 3, size}, ui.COLORS.dim)
	}
	at^ = clamp(at^, 0, most)
}

// Cut at the end when it is too wide.
@(private)
fit :: proc(t: string, w: int) -> string {
	if ui.text_width(t) <= w do return t
	keep, n := 0, max(w / ui.GLYPH_W - 3, 0)
	for _, i in t {
		if n == 0 do break
		n -= 1
		keep = i
	}
	return fmt.tprintf("%s...", t[:keep])
}

// Text over several lines. Gives back its height.
@(private)
paragraph :: proc(c: ^ui.Context, r: ui.Rect, t: string, color: u32 = 0) -> int {
	lines := ui.tooltip_lines(t, r.w)
	for l, i in lines do text(c, r, r.x, r.y + i * 11, l, color)
	return len(lines) * 11
}

@(private)
last_part :: proc(name: string) -> string {
	t := strings.trim_right(name, "/\\")
	return t[strings.last_index_any(t, "/\\") + 1:]
}

@(private)
hidden_by :: proc(s: ^State, key: string) -> string {
	#reverse for p in s.packs do for m in p.members do if !m.gone && !m.hidden && m.key == key do return p.label
	return "another"
}

@(private)
plural :: proc(n: int, one, many: string) -> string { return fmt.tprintf("%d %s", n, one if n == 1 else many) }

@(private)
bytes :: proc(n: int) -> string {
	if n < 1024 do return fmt.tprintf("%d bytes", n)
	if n < 1024 * 1024 do return fmt.tprintf("%d KB", (n + 512) / 1024)
	return fmt.tprintf("%.1f MB", f64(n) / (1024 * 1024))
}
