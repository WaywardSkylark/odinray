// SPDX-License-Identifier: GPL-2.0-or-later
// A game folder seen as the Quake family sees it: the loose files, and every archive's, under one
// set of names. A loose file wins over an archive's, and a later archive over an earlier one.
package gamecore

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"

// An archive a game opened: its entries by number, and how to read one (the caller owns the bytes).
Archive :: struct {
	data:  rawptr,
	names: proc(data: rawptr, user: rawptr, add: proc(user: rawptr, name: string, index: int)),
	read:  proc(data: rawptr, index: int) -> (bytes: []u8, ok: bool),
	close: proc(data: rawptr),
}

Entry :: struct {
	name:    string,   // lower case, with /
	disk:    string,   // a loose file's path; "" for one in an archive
	archive: int,
	index:   int,
}

Files :: struct {
	archives: [dynamic]Archive,
	entries:  [dynamic]Entry,
	by_name:  map[string]int,
}

LOOSE_FILES_MAX :: 100_000
LOOSE_DEPTH_MAX :: 12

// Open the archives and loose files of one folder of the game (its id1, baseq3...).
files_add_dir :: proc(f: ^Files, dir, ending: string, open_archive: proc(path: string) -> (Archive, bool)) {
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	paths := make([dynamic]string, context.temp_allocator)
	for i in infos do if i.type != .Directory && strings.has_suffix(strings.to_lower(i.name, context.temp_allocator), ending) do append(&paths, i.fullpath)
	slice.sort_by(paths[:], proc(a, b: string) -> bool {
		return strings.to_lower(a, context.temp_allocator) < strings.to_lower(b, context.temp_allocator)
	})
	for p in paths do files_add_archive(f, p, open_archive)
	files_add_loose(f, dir, "", 0)
}

files_add_archive :: proc(f: ^Files, path: string, open_archive: proc(path: string) -> (Archive, bool)) -> bool {
	a := open_archive(path) or_return
	append(&f.archives, a)
	a.names(a.data, f, proc(user: rawptr, name: string, index: int) {
		f := (^Files)(user)
		files_put(f, name, "", len(f.archives) - 1, index)
	})
	return true
}

@(private)
files_add_loose :: proc(f: ^Files, dir, prefix: string, depth: int) {
	if depth > LOOSE_DEPTH_MAX do return
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	for i in infos {
		if len(f.entries) >= LOOSE_FILES_MAX do return
		name := strings.concatenate({prefix, i.name}, context.temp_allocator)
		if i.type == .Directory do files_add_loose(f, i.fullpath, strings.concatenate({name, "/"}, context.temp_allocator), depth + 1)
		else if i.type == .Regular do files_put(f, name, i.fullpath, -1, 0)
	}
}

@(private)
files_put :: proc(f: ^Files, name, disk: string, archive, index: int) {
	clean, _ := strings.replace_all(name, "\\", "/", context.temp_allocator)
	key := strings.to_lower(clean, context.temp_allocator)
	if at, has := f.by_name[key]; has {
		e := &f.entries[at]
		delete(e.disk)
		e.disk, e.archive, e.index = strings.clone(disk), archive, index
		return
	}
	e := Entry{name = strings.clone(key), disk = strings.clone(disk), archive = archive, index = index}
	f.by_name[e.name] = len(f.entries)
	append(&f.entries, e)
}

files_has :: proc(f: ^Files, name: string) -> bool {
	return strings.to_lower(name, context.temp_allocator) in f.by_name
}

// A file's bytes, whatever the letters' case; the caller owns them.
files_read :: proc(f: ^Files, name: string) -> (bytes: []u8, ok: bool) {
	at := f.by_name[strings.to_lower(name, context.temp_allocator)] or_return
	e := f.entries[at]
	if e.disk != "" {
		data, err := os.read_entire_file(e.disk, context.allocator)
		return data, err == nil
	}
	a := f.archives[e.archive]
	return a.read(a.data, e.index)
}

files_destroy :: proc(f: ^Files) {
	for a in f.archives do a.close(a.data)
	delete(f.archives)
	for e in f.entries {
		delete(e.name)
		delete(e.disk)
	}
	delete(f.entries)
	delete(f.by_name)
	f^ = {}
}

// The files with these endings in a data folder and the folders in it, for Core.sources.
folder_sources :: proc(dir: string, endings: []string) -> []Source {
	walk :: proc(out: ^[dynamic]Source, dir: string, endings: []string, depth: int) {
		if depth > LOOSE_DEPTH_MAX do return
		infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil do return
		for i in infos {
			if len(out) >= LOOSE_FILES_MAX do return
			if i.type == .Directory {
				walk(out, i.fullpath, endings, depth + 1)
				continue
			}
			_, ending := split_ending(i.name)
			if slice.contains(endings, ending) do append(out, Source{i.fullpath, i.size, time.to_unix_nanoseconds(i.modification_time)})
		}
	}
	out := make([dynamic]Source, context.temp_allocator)
	if dir != "" do walk(&out, dir, endings, 0)
	return out[:]
}

// The game's data folder `sub` inside the chosen folder, or the chosen folder itself when it is
// that one; "" when neither has an archive with that ending.
data_folder :: proc(folder, sub, ending: string) -> string {
	has :: proc(dir, ending: string) -> bool {
		infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil do return false
		for i in infos do if strings.has_suffix(strings.to_lower(i.name, context.temp_allocator), ending) do return true
		return false
	}
	folder := strings.trim_space(folder)
	if folder == "" do return ""
	infos, err := os.read_all_directory_by_path(folder, context.temp_allocator)
	if err != nil do return ""
	for i in infos do if i.type == .Directory && strings.equal_fold(i.name, sub) && has(i.fullpath, ending) do return i.fullpath
	if strings.equal_fold(filepath.base(folder), sub) && has(folder, ending) do return folder
	return ""
}

// A path's ending in lower case (temp memory), and the path without it.
split_ending :: proc(path: string) -> (stem, ending: string) {
	dot := strings.last_index_byte(path, '.')
	if dot < 0 || strings.index_byte(path[dot:], '/') >= 0 do return path, ""
	return path[:dot], strings.to_lower(path[dot:], context.temp_allocator)
}

// "file#part" in two; part is "" when there is no #.
split_part :: proc(path: string) -> (file, part: string) {
	at := strings.index_byte(path, '#')
	if at < 0 do return path, ""
	return path[:at], path[at + 1:]
}
