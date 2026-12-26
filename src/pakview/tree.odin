// SPDX-License-Identifier: GPL-2.0-or-later
// The tree over all packages: its rows, the search, the marks and what is chosen.
package pakview

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:strings"
import pak "src:lib/archive"
import "src:lib/needs"

Only :: enum { All, Missing, Damaged, Hidden }

Mark :: enum { Missing, Damaged, Hidden, Changed }

// What a row stands for.
Ref :: struct {
	kind:   enum { None, Package, Folder, File, Missing },
	pack:   ^Pack,
	member: int,      // of a file
	name:   string,   // in lower case. A folder's ends with '/', a missing file's is the one asked for
}

// Rows and their texts live until the next change of what is shown.
Row :: struct {
	ref:   Ref,
	label: string,
	depth: int,
	open:  bool,             // of a package or folder
	marks: bit_set[Mark],    // of a folder: of all that the search finds in it, open or not
}

@(private) Folder :: struct { pack: ^Pack, name: string }
@(private) Item :: struct { key, name: string, member: int, marks: bit_set[Mark] }   // member -1: missing

// Shows only the files with this text in their path, and of those only the ones of a kind.
search :: proc(s: ^State, text: string, only := Only.All, show: ^Pack = nil) {
	s.query_len = copy(s.query[:], text)
	s.only, s.show = only, show
	refresh_rows(s)
}

// Opens or closes a package or folder.
toggle :: proc(s: ^State, ref: Ref) {
	if ref.kind != .Package && ref.kind != .Folder do return
	set_open(s, {ref.pack, ref.name if ref.kind == .Folder else ""}, !is_open(s, {ref.pack, ref.name if ref.kind == .Folder else ""}))
	fill_rows(s)
}

// Chooses it. The rows stay as they are: see reveal.
choose :: proc(s: ^State, ref: Ref) {
	ref := ref
	// The name can be the chosen one's own.
	ref.name = string(s.chosen_name[:copy(s.chosen_name[:], ref.name)])
	s.chosen = ref
	for row, i in s.rows do if same_ref(row.ref, ref) do s.chosen_row = i
}

// Chooses a file of the result, such as the user of another, and opens the tree there. False if it is gone.
go :: proc(s: ^State, file: int) -> bool {
	f := s.result.files[file]
	if p, m, ok := member_of(s, file); ok {
		reveal(s, {.File, p, m, p.members[m].key})
		return true
	}
	for m in s.missing do if m.file == file {
		reveal(s, {.Missing, m.pack, -1, f.name})
		return true
	}
	return false
}

// Chooses it and makes sure that the tree shows it, if need be by leaving the search.
reveal :: proc(s: ^State, ref: Ref) {
	choose(s, ref)
	for try in 0 ..< 2 {
		set_open(s, {ref.pack, ""}, true)
		for c, i in transmute([]u8)s.chosen.name do if c == '/' && i + 1 < len(s.chosen.name) do set_open(s, {ref.pack, s.chosen.name[:i + 1]}, true)
		fill_rows(s)
		for row, i in s.rows do if same_ref(row.ref, s.chosen) {
			s.chosen_row = i
			return
		}
		if try == 0 {
			s.query_len, s.only, s.show = 0, .All, nil
			refresh_rows(s)
		}
	}
}

// The arrow keys. Left closes a folder or goes to the one around it, right opens it or goes into it.
Move :: enum { Up, Down, Left, Right }
move :: proc(s: ^State, by: Move) {
	if len(s.rows) == 0 do return
	at := -1
	for row, i in s.rows do if same_ref(row.ref, s.chosen) do at = i
	if at < 0 {
		choose(s, s.rows[clamp(s.chosen_row, 0, len(s.rows) - 1)].ref)
		return
	}
	row := s.rows[at]
	folder := row.ref.kind == .Package || row.ref.kind == .Folder
	switch by {
	case .Up: at -= 1
	case .Down: at += 1
	case .Right:
		if !folder do return
		if !row.open {
			toggle(s, row.ref)
			return
		}
		at += 1
	case .Left:
		if folder && row.open {
			toggle(s, row.ref)
			return
		}
		for at > 0 && s.rows[at].depth >= row.depth do at -= 1
	}
	if at >= 0 && at < len(s.rows) do choose(s, s.rows[at].ref)
}

same_ref :: proc(a, b: Ref) -> bool {
	return a.kind == b.kind && a.pack == b.pack && a.name == b.name && (a.kind != .File || a.member == b.member)
}

// ---------------------------------------------------------------- after a change

// What is in the packages has changed.
@(private)
refresh :: proc(s: ^State) {
	s.version += 1
	refresh_items(s)
}

// The files of every package in their order, with their marks.
@(private)
refresh_items :: proc(s: ^State) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	Spot :: struct { pack: ^Pack, member: int }
	// The higher package wins. In one package a PK3 gives the last of two, a PAK the first.
	wins := make(map[string]Spot, context.temp_allocator)
	for p in s.packs do for m, i in p.members do if !m.gone {
		if p.format == .PAK && wins[m.key].pack == p do continue
		wins[m.key] = {p, i}
	}
	for p in s.packs {
		p.order.allocator = s.allocator
		clear(&p.order)
		for &m, i in p.members do if !m.gone && !strings.has_suffix(m.key, "/") {
			m.hidden = wins[m.key] != {p, i}
			item := Item{key = m.key, name = m.name, member = i}
			if m.hidden do item.marks += {.Hidden}
			if trouble(p, i) != "" do item.marks += {.Damaged}
			if m.entry < 0 || m.from != {} || m.name != m.on_disk do item.marks += {.Changed}
			append(&p.order, item)
		}
	}
	missing: for m in s.missing {
		// The check may be older than the file that was added.
		f := s.result.files[m.file]
		if f.name in wins do continue
		for ends in ([2][]string{needs.PICTURES[:], needs.SOUNDS[:]}) {
			stem := f.name
			for e in ends do stem = strings.trim_suffix(stem, e)
			if stem == f.name && f.kind != .Picture && f.kind != .Sound do continue
			for e in ends do if fmt.tprintf("%s%s", stem, e) in wins do continue missing
		}
		append(&m.pack.order, Item{f.name, f.name, -1, {.Missing}})
	}
	for p in s.packs do slice.stable_sort_by(p.order[:], in_front)
	lost := !keep_chosen(s)
	fill_rows(s)
	// The row that took its place is next.
	if lost {
		s.chosen = {}
		if len(s.rows) > 0 do choose(s, s.rows[min(s.chosen_row, len(s.rows) - 1)].ref)
	}
}

// Folders before files, then by name.
@(private)
in_front :: proc(a, b: Item) -> bool {
	x, y := a.key, b.key
	for {
		i, j := strings.index_byte(x, '/'), strings.index_byte(y, '/')
		if (i < 0) != (j < 0) do return i >= 0
		if i < 0 do return x < y
		if x[:i] != y[:j] do return x[:i] < y[:j]
		x, y = x[i + 1:], y[j + 1:]
	}
}

// Whether it is still there. After save the places are new.
@(private)
keep_chosen :: proc(s: ^State) -> bool {
	c := s.chosen
	#partial switch c.kind {
	case .None, .Package: return true
	case .Folder:
		for item in c.pack.order do if strings.has_prefix(item.key, c.name) do return true
	case .File:
		if c.member < len(c.pack.members) && !c.pack.members[c.member].gone && c.pack.members[c.member].key == c.name do return true
		for item in c.pack.order do if item.member >= 0 && item.key == c.name {
			s.chosen.member = item.member
			return true
		}
	case .Missing:
		for item in c.pack.order do if item.member < 0 && item.key == c.name do return true
	}
	return false
}

// After another search, filter or choice of package.
refresh_rows :: proc(s: ^State) {
	forget(&s.open_found)
	fill_rows(s)
}

@(private)
fill_rows :: proc(s: ^State) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	clear(&s.rows)
	s.counts = {}
	query := pak.normalize(string(s.query[:s.query_len]), context.temp_allocator)
	own := false
	for p in s.packs do if !game_name(p.label) && len(p.members) > 0 do own = true

	Level :: struct { name: string, row: int, open: bool }   // row -1: in a closed folder
	levels := make([dynamic]Level, context.temp_allocator)
	for p in s.packs do if s.show == nil || s.show == p {
		clear(&levels)
		root := len(s.rows)
		append(&s.rows, Row{ref = {kind = .Package, pack = p}, label = p.label, open = is_open(s, {p, ""})})
		append(&levels, Level{"", root, s.rows[root].open})
		found := false
		for item in p.order {
			// Beside other packages, what the game itself lacks only shows when its package is chosen.
			if item.member < 0 && s.show == nil && own && game_name(p.label) do continue
			if !strings.contains(item.key, query) do continue
			for only in Only do if shows(only, item) do s.counts[only] += 1
			if !shows(s.only, item) do continue
			found = true
			for !strings.has_prefix(item.key, levels[len(levels) - 1].name) do pop(&levels)
			for {
				last := levels[len(levels) - 1]
				slash := strings.index_byte(item.key[len(last.name):], '/')
				if slash < 0 do break
				end := len(last.name) + slash + 1
				next := Level{name = item.key[:end], row = -1}
				if last.open {
					next.row = len(s.rows)
					next.open = is_open(s, {p, next.name})
					append(&s.rows, Row{ref = {kind = .Folder, pack = p, name = next.name}, label = item.name[len(last.name):end - 1], depth = len(levels), open = next.open})
				}
				append(&levels, next)
			}
			for l in levels do if l.row >= 0 do s.rows[l.row].marks += item.marks - {.Hidden}
			last := levels[len(levels) - 1]
			if last.open do append(&s.rows, Row{
				ref   = {.File if item.member >= 0 else .Missing, p, item.member, item.key},
				label = item.name[len(last.name):], depth = len(levels), marks = item.marks,
			})
		}
		if !found && (s.query_len > 0 || s.only != .All) do pop(&s.rows)
	}
	for row, i in s.rows do if same_ref(row.ref, s.chosen) do s.chosen_row = i
}

@(private)
shows :: proc(only: Only, item: Item) -> bool {
	switch only {
	case .All: return true
	case .Missing: return .Missing in item.marks
	case .Damaged: return .Damaged in item.marks
	case .Hidden: return .Hidden in item.marks
	}
	return true
}

// While something is searched all folders are open until they are closed by hand. Else packages that can be
// changed are open, or the only one, and folders are closed.
@(private)
is_open :: proc(s: ^State, f: Folder) -> bool {
	searching := s.query_len > 0 || s.only != .All
	if open, known := (s.open_found if searching else s.open_plain)[f]; known do return open
	return searching || f.name == "" && (f.pack.locked == "" || len(s.packs) == 1)
}

@(private)
set_open :: proc(s: ^State, f: Folder, open: bool) {
	m := &s.open_found if s.query_len > 0 || s.only != .All else &s.open_plain
	if f in m do m[f] = open
	else do m[{f.pack, strings.clone(f.name, s.allocator)}] = open
}

@(private)
forget :: proc(m: ^map[Folder]bool) {
	for f in m do delete(f.name, m.allocator)
	clear(m)
}
