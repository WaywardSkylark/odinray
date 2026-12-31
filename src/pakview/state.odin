// SPDX-License-Identifier: GPL-2.0-or-later

// What Pakdin's window shows and does, without drawing and without a window: the open packages,
// the tree over them with its search and marks, what needs what, and the changes that wait for Save.
//
//	s: pakview.State
//	pakview.init(&s)
//	defer pakview.destroy(&s)
//	why := pakview.open(&s, path)                 // "" when all went well, here and below
//	if c := pakview.check_begin(&s); c != nil {   // what is missing and why
//		pakview.check_run(c)                      // takes seconds: on any thread
//		pakview.check_end(&s, c)
//	}
//	for row in s.rows do draw(row)
//	why = pakview.fix(&s, s.packs[0], missing, "fan.tga")
//	why = pakview.save(&s)
//
// Nothing is written to a package until save. All calls but check_run belong to one thread. A reason that is
// given back lives until the next one.
package pakview

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import pak "src:lib/archive"
import "src:lib/needs"

State :: struct {
	packs:   [dynamic]^Pack,   // from low to high priority
	steps:   [dynamic]Step,    // what undo takes back
	version: int,              // goes up with every change to what is in the packages

	// What the tree shows. Set the first three with search, or call refresh_rows after changing them.
	show:   ^Pack,             // nil: all packages
	only:   Only,
	query:  [128]u8,
	query_len: int,
	rows:   [dynamic]Row,
	counts: [Only]int,         // of the files that the search finds
	chosen: Ref,               // its name lies in chosen_name

	// What needs what, as of the last check. The places in it are for `checked`.
	result:   needs.Result,
	checked:  []^Pack,
	missing:  []Missing,
	checking: ^Check,          // at work now: no save, no closing
	reading:  int,             // previews at work: the same
	checked_version: int,      // the version it answers for

	// Not for callers.
	allocator:   mem.Allocator,
	open_plain, open_found: map[Folder]bool,
	chosen_name: [256]u8,
	chosen_row:  int,
	message:     [400]u8,
}

// One package. Its members keep their places until it is saved: those of the file on disk come first, in its order.
Pack :: struct {
	path:    string,
	label:   string,          // the file's name
	game:    bool,
	locked:  string,          // why it can't be changed, "" if it can
	fresh:   bool,            // not on disk yet
	group:   string,          // the game folder it was opened with, "" if by itself
	format:  pak.Format,
	members: [dynamic]Member,

	// Not for callers.
	archive: pak.Archive,
	damage:  map[int]string,  // by place in the file on disk
	verified: bool,
	away:     bool,           // see let_go
	was_locked: string,
	order:   [dynamic]Item,   // the files by folder and name, and the missing ones
	names:   mem.Dynamic_Arena,
}

Member :: struct {
	name:   string,   // as in the package
	key:    string,   // in lower case with '/'
	entry:  int,      // its place in the file on disk, -1 when it was added
	on_disk: string,  // the name it has there
	bad:    string,   // why the last check could not use it, "" if it could. See also trouble
	from:   From,
	size:   int,
	gone:   bool,     // deleted
	hidden: bool,     // another file of this name counts
}

// Where the contents of a file are. {}: in its package. The bytes lie in the memory of the package.
From :: struct {
	kind: enum { Package, Disk, Bytes },
	path: string,
	data: [^]byte,
	size: int,
}

GAME :: "it belongs to the game"

init :: proc(s: ^State, allocator := context.allocator) {
	s^ = {allocator = allocator, checked_version = -1}
	s.packs.allocator, s.steps.allocator, s.rows.allocator = allocator, allocator, allocator
	s.open_plain.allocator, s.open_found.allocator = allocator, allocator
}

// Not while a check is at work. Changes that are not saved are lost: see changes.
destroy :: proc(s: ^State) {
	context.allocator = s.allocator
	assert(s.checking == nil && s.reading == 0)
	drop_result(s)
	for p in s.packs {
		unload(p)
		delete(p.path)
		delete(p.group)
		free(p)
	}
	delete(s.packs)
	delete(s.steps)
	delete(s.rows)
	forget(&s.open_plain)
	forget(&s.open_found)
	delete(s.open_plain)
	delete(s.open_found)
	s^ = {}
}

// A package, or a game folder: its PK3 files in Quake III's order. It goes above those that are open.
// What can't be read is left out and named in the reason. A package that is open already and is named by
// itself can be changed from then on, unless its name is one of the game's.
open :: proc(s: ^State, path: string) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = s.allocator
	full, err := os.get_absolute_path(path, context.temp_allocator)
	if err != nil do return say(s, "%s can't be found", path)
	if !os.is_dir(full) {
		why := open_file(s, full, "")
		refresh(s)
		return why
	}
	items, io := os.read_all_directory_by_path(full, context.temp_allocator)
	if io != nil do return say(s, "The folder %s can't be read", path)
	names := make([dynamic]string, context.temp_allocator)
	for item in items do if item.type != .Directory && has_end(item.name, ".pk3") do append(&names, item.fullpath)
	if len(names) == 0 do return say(s, "%s has no PK3 packages", path)
	why := ""
	first := len(s.packs)
	for name in names do if bad := open_file(s, name, full); bad != "" do why = bad
	sort_group(s.packs[first:])
	refresh(s)
	return why
}

// A new, empty package for changes that can't go into the ones that are open. It is written with the first
// save. Beside a game folder's packages it takes the place its name gives it, else it goes on top.
new_package :: proc(s: ^State, path: string) -> (p: ^Pack, why: string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = s.allocator
	is_pk3 := has_end(path, ".pk3")
	if !is_pk3 && !has_end(path, ".pak") do return nil, say(s, "A package's name ends with .pk3 or .pak")
	if game_name(filepath.base(path)) do return nil, say(s, "%s is a name of the game's own packages", filepath.base(path))
	dir, err := os.get_absolute_path(os.dir(path), context.temp_allocator)
	if err != nil do return nil, say(s, "There is no folder %s", os.dir(path))
	full := strings.concatenate({strings.trim_right(dir, "/\\"), filepath.SEPARATOR_STRING, filepath.base(path)})
	if os.exists(full) || find_pack(s, full) != nil {
		defer delete(full)
		return nil, say(s, "%s is there already. Open it instead", filepath.base(path))
	}
	p = new(Pack)
	p.path, p.fresh, p.format = full, true, .PK3 if is_pk3 else .PAK
	p.label = filepath.base(p.path)
	mem.dynamic_arena_init(&p.names)
	first, count := 0, 0
	for q, i in s.packs do if q.group != "" && strings.equal_fold(q.group, dir) {
		if count == 0 do first = i
		count += 1
	}
	if count > 0 {
		p.group = strings.clone(dir)
		inject_at(&s.packs, first + count, p)
		sort_group(s.packs[first:][:count + 1])
	} else {
		append(&s.packs, p)
	}
	refresh(s)
	return p, ""
}

// ---------------------------------------------------------------- reading

@(private)
open_file :: proc(s: ^State, full, group: string) -> string {
	if old := find_pack(s, full); old != nil {
		if group == "" && old.locked == GAME && !game_name(old.label) do old.locked = ""
		return ""
	}
	p := new(Pack)
	p.path = strings.clone(full)
	if why := load(p); why != "" {
		defer free(p)
		defer delete(p.path)
		return say(s, "%s can't be opened: %s", filepath.base(full), why)
	}
	p.group = strings.clone(group)
	folder := filepath.base(group)
	if p.locked == "" && !p.game && (game_name(p.label) || strings.equal_fold(folder, "baseq3") || strings.equal_fold(folder, "missionpack")) do p.locked = GAME
	append(&s.packs, p)
	return ""
}

// Reads the directory of p.path. On failure p holds nothing but its path.
@(private)
load :: proc(p: ^Pack) -> string {
	a, err := pak.open(p.path, mode = .Inspect)
	if f, bad := err.(pak.Failure); bad do return f.reason
	p.archive, p.format, p.fresh, p.verified = a, a.format, false, false
	p.label = filepath.base(p.path)
	mem.dynamic_arena_init(&p.names)
	arena := mem.dynamic_arena_allocator(&p.names)
	p.members = make([dynamic]Member, len(a.entries))
	for e, i in a.entries {
		p.members[i] = {name = strings.clone(e.name, arena), key = strings.clone(e.key, arena), entry = i, size = e.size}
		p.members[i].on_disk = p.members[i].name
		if e.unsafe != "" do p.damage[i] = e.unsafe
		if e.unsupported do p.damage[i] = "unsupported compression method"
	}
	for i, reason in a.issues do p.damage[i] = reason
	p.game = a.prefix > 0 && pak.is_game(p.path)
	if a.prefix > 0 && !p.game do p.locked = "only finished Pakdin games can be saved with a program attached"
	// Such a package can't be written anew without losing what can't be read.
	if a.directory_error != "" || len(a.issues) > 0 do p.locked = "its list of files is damaged"
	return ""
}

@(private)
unload :: proc(p: ^Pack) {
	pak.close(&p.archive)
	delete(p.members)
	delete(p.damage)
	delete(p.order)
	mem.dynamic_arena_destroy(&p.names)
	p.members, p.damage, p.order = nil, nil, nil
}

// The contents of a member as it is now, saved or not. The caller deletes them.
read :: proc(p: ^Pack, member: int, allocator := context.allocator) -> ([]byte, pak.Error) {
	m := p.members[member]
	return read_member(&p.archive, m.entry, m.from, allocator)
}

@(private)
read_member :: proc(a: ^pak.Archive, entry: int, from: From, allocator := context.allocator) -> ([]byte, pak.Error) {
	if from.kind == .Package do return pak.read(a, entry, allocator)
	if from.kind == .Bytes do return slice.clone(from.data[:from.size], allocator), nil
	data, err := os.read_entire_file(from.path, allocator)
	if err != nil do return nil, pak.Failure{reason = "the file it was taken from can't be read"}
	return data, nil
}

// ---------------------------------------------------------------- helpers

@(private)
say :: proc(s: ^State, format: string, args: ..any) -> string {
	// A reason can hold an earlier one, which lies in the same place.
	return fmt.bprint(s.message[:], fmt.tprintf(format, ..args))
}

@(private)
has_end :: proc(name, end: string) -> bool {
	return len(name) >= len(end) && strings.equal_fold(name[len(name) - len(end):], end)
}

// pak0 to pak8, as the game and Team Arena name theirs.
game_name :: proc(name: string) -> bool {
	return len(name) == 8 && strings.equal_fold(name[:3], "pak") && '0' <= name[3] && name[3] <= '8' && (has_end(name, ".pk3") || has_end(name, ".pak"))
}

@(private)
find_pack :: proc(s: ^State, full: string) -> ^Pack {
	for p in s.packs do if p.path == full || ODIN_OS == .Windows && strings.equal_fold(p.path, full) do return p
	return nil
}

// The engine's order, as pak.load_order has it for archives. That one is asked, so there is only one rule.
@(private)
sort_group :: proc(packs: []^Pack) {
	slice.stable_sort_by(packs, proc(a, b: ^Pack) -> bool {
		x, y := pak.Archive{path = a.path}, pak.Archive{path = b.path}
		// Given the wrong way round, so x only gets to the front if it belongs before y.
		pair := [2]^pak.Archive{&y, &x}
		pak.load_order(pair[:], .Quake_III)
		return pair[0] == &x
	})
}
