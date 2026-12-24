// SPDX-License-Identifier: GPL-2.0-or-later
// What a game's files hold, kept in a small file of odinray's own, for reading every package of a game
// takes minutes on a slow disk. The list is good while every file has the size and date it had then;
// only files that changed are read again, where the game's core lists file by file.
package games

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "src:games/gamecore"

@(private = "file") KEPT_HEAD :: "odinray game list 2"   // another number when a core lists other things
@(private = "file") KEPT_END :: "end"                    // the last line, so a file cut short is known

@(private = "file")
Kept_Source :: struct {
	using file: gamecore.Source,
	assets:     [dynamic]gamecore.Asset,
	known:      bool,   // assets is what it holds
}

// The listing under way; everything in it is in the arena. There is one at a time.
@(private = "file")
listing: struct {
	arena:   virtual.Arena,
	folder:  string,
	path:    string,          // the kept file
	sources: []Kept_Source,
	same:    bool,            // the kept file is still right
	at:      int,
	on:      bool,
}

// End the listing and keep what is known by now. A file that wasn't read whole is left out, so the
// next listing takes it for a new one.
@(private)
kept_end :: proc() {
	if listing.on && !listing.same do kept_save()
	virtual.arena_destroy(&listing.arena)
	listing = {}
}

// Start listing the game with its kept list; keep is the folder for these files. changed: that list
// isn't all there is.
@(private)
kept_begin :: proc(at: int, folder, keep: string) -> (changed: bool) {
	kept_end()
	context.allocator = virtual.arena_allocator(&listing.arena)
	now := look.sources[:] if looked(at, folder) else CORES[at].sources(folder)
	if len(now) == 0 {
		look_drop()
		return
	}
	listing.on, listing.at, listing.folder = true, at, strings.clone(folder)
	listing.path, _ = filepath.join({keep, strings.concatenate({CORES[at].code, ".list"})})
	listing.sources = make([]Kept_Source, len(now))
	for s, i in now do listing.sources[i].file = {strings.clone(s.path), s.size, s.time}
	old := kept_read(listing.path)
	by_path := make(map[string]int)
	for s, i in old do by_path[s.path] = i
	listing.same = len(old) == len(now)
	look_drop()
	for &s in listing.sources {
		if i, has := by_path[s.path]; has && old[i].file == s.file do s.assets, s.known = old[i].assets, true
		else do listing.same = false
	}
	if !listing.same && !CORES[at].list_by_source do for &s in listing.sources do s.assets, s.known = {}, false
	return !listing.same
}

// Going through a game's folders takes seconds on a slow disk, so a thread does it before the listing.
@(private = "file")
Look :: struct {
	at:      int,
	folder:  string,
	sources: []gamecore.Source,
	state:   enum u32 { Looking, Done, Dropped },   // atomic; who comes second to it frees the rest
}
@(private = "file")
look: ^Look

// Whether list can start on this game without waiting for the disk. Call it each frame until it can.
list_ready :: proc(at: int, keep: string) -> bool {
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	folder := places[at].folder
	if folder == "" || keep == "" do return true
	if looked(at, folder) do return true
	if look != nil && (look.at != at || look.folder != folder) do look_drop()
	if look != nil do return false
	context.allocator = runtime.heap_allocator()   // the thread's and ours alike
	look = new(Look)
	look.at, look.folder = at, strings.clone(folder)
	thread.create_and_start_with_data(look, proc(data: rawptr) {
		l := (^Look)(data)
		context.allocator = runtime.heap_allocator()
		found := CORES[l.at].sources(l.folder)
		l.sources = make([]gamecore.Source, len(found))
		for s, i in found do l.sources[i] = {strings.clone(s.path), s.size, s.time}
		if _, first := sync.atomic_compare_exchange_strong(&l.state, .Looking, .Done); !first do look_free(l)
	}, self_cleanup = true)
	return false
}

// Leave a listing that isn't finished.
list_stop :: proc() {
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	kept_end()
	look_drop()
}

@(private = "file")
looked :: proc(at: int, folder: string) -> bool {
	return look != nil && look.at == at && look.folder == folder && sync.atomic_load(&look.state) == .Done
}

@(private)
look_drop :: proc() {
	if look == nil do return
	if _, first := sync.atomic_compare_exchange_strong(&look.state, .Looking, .Dropped); !first do look_free(look)
	look = nil
}

@(private = "file")
look_free :: proc(l: ^Look) {
	context.allocator = runtime.heap_allocator()
	for s in l.sources do delete(s.path)
	delete(l.sources)
	delete(l.folder)
	free(l)
}

// Whether the listing under way is this one.
@(private)
kept_on :: proc(at: int, folder: string) -> bool { return listing.on && listing.at == at && listing.folder == folder }

// What to do for a step of the listing: read it from the game, or take what is known of it.
@(private)
kept_step :: proc(step: int) -> (assets: []gamecore.Asset, what: enum { Read, Known, End }) {
	if !listing.same && !CORES[listing.at].list_by_source do return nil, .Read
	if step >= len(listing.sources) do return nil, .End
	s := &listing.sources[step]
	return s.assets[:], .Known if s.known else .Read
}

// Note a thing just read.
@(private)
kept_add :: proc(step: int, a: gamecore.Asset) {
	context.allocator = virtual.arena_allocator(&listing.arena)
	s := &listing.sources[step if CORES[listing.at].list_by_source else 0]
	if s.assets.allocator.procedure == nil do s.assets = make([dynamic]gamecore.Asset)
	append(&s.assets, gamecore.Asset{strings.clone(a.path), a.kind})
}

// A step was read to its end. A game that lists all its files as one is known only when that is done.
@(private)
kept_read_whole :: proc(step: int, done: bool) {
	if CORES[listing.at].list_by_source do listing.sources[step].known = true
	else if done do for &s in listing.sources do s.known = true
}

// Not being able to write it only means that the game is read again next time.
@(private = "file")
kept_save :: proc() {
	context.allocator = virtual.arena_allocator(&listing.arena)
	b := strings.builder_make()
	fmt.sbprintln(&b, KEPT_HEAD)
	for s in listing.sources do if s.known {
		if strings.contains_any(s.path, "\r\n") do return
		fmt.sbprintf(&b, "F %d %d %s\n", s.size, s.time, s.path)
		for a in s.assets {
			if strings.contains_any(a.path, "\r\n") do return
			fmt.sbprintf(&b, "%s %s\n", "M" if a.kind == .Model else "P", a.path)
		}
	}
	fmt.sbprintln(&b, KEPT_END)
	_ = os.make_directory_all(filepath.dir(listing.path))
	_ = os.write_entire_file(listing.path, transmute([]u8)strings.to_string(b))
}

// The kept list, or nothing when there is none or it isn't whole.
@(private = "file")
kept_read :: proc(path: string) -> []Kept_Source {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return nil
	text := string(data)
	if head, _ := strings.split_lines_iterator(&text); head != KEPT_HEAD do return nil
	out := make([dynamic]Kept_Source)
	for line in strings.split_lines_iterator(&text) {
		if line == KEPT_END do return out[:]
		if len(line) < 3 || line[1] != ' ' do return nil
		rest := line[2:]
		switch line[0] {
		case 'F':
			size, ok1 := strconv.parse_i64(strings.split_iterator(&rest, " ") or_else "")
			time, ok2 := strconv.parse_i64(strings.split_iterator(&rest, " ") or_else "")
			if !ok1 || !ok2 do return nil
			append(&out, Kept_Source{file = {rest, size, time}, assets = make([dynamic]gamecore.Asset)})
		case 'P', 'M':
			if len(out) == 0 do return nil
			append(&out[len(out) - 1].assets, gamecore.Asset{rest, .Model if line[0] == 'M' else .Picture})
		case: return nil
		}
	}
	return nil
}
