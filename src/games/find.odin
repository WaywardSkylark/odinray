// SPDX-License-Identifier: GPL-2.0-or-later
// Find the games on this computer, to offer their folders: a look into the few places where games are
// usually put, never through a whole disk. A folder found is only offered; it is set when the user
// says so.
package games

import "base:runtime"
import "src:lib/archive"
import "src:games/quake3"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"

@(private = "file")
Search :: struct {
	set:    [len(CORES)]string,   // the folders set when it began
	there:  [len(CORES)]bool,     // and whether the game is in them
	found:  [len(CORES)]string,   // for the others
	usual:  bool,                 // look in the usual places; else in these only
	places: []string,
	home:   string,               // a user's folder, "" for none
	state:  enum u32 { Looking, Done, Dropped },   // atomic; who comes second to it frees the rest
}
@(private = "file")
search: ^Search   // under way
@(private = "file")
last: ^Search     // the last one that was finished

// Look again, on a thread. find_news tells when it is done.
find_start :: proc() {
	context.allocator = runtime.heap_allocator()   // the thread's and ours alike
	if search != nil do find_drop(search)
	search = find_new(nil)
	search.usual = true
	thread.create_and_start_with_data(search, proc(data: rawptr) {
		s := (^Search)(data)
		context.allocator = runtime.heap_allocator()
		find_all(s)
		if _, first := sync.atomic_compare_exchange_strong(&s.state, .Looking, .Done); !first do find_free(s)
	}, self_cleanup = true)
}

// True once, when a search has ended.
find_news :: proc() -> bool {
	if search == nil || sync.atomic_load(&search.state) != .Done do return false
	find_free(last)
	last, search = search, nil
	return true
}

// Look in these places only, and in a user's folder when given, and wait for it.
find_in :: proc(places: []string, home := "") {
	s := find_new(places)
	s.home = home
	find_all(s)
	find_free(last)
	last = s
}

// Forget what was found.
find_end :: proc() {
	if search != nil do find_drop(search)
	find_free(last)
	search, last = nil, nil
}

// Where a game that isn't set was found, or "". Good until the next search ends.
offer :: proc(at: int) -> string {
	if last == nil || last.there[at] || same_folder(last.found[at], places[at].folder) do return ""
	return last.found[at]
}

// Whether a game has no folder it can be read from, as far as the last search knows.
missing :: proc(at: int) -> bool {
	return last != nil && !last.there[at] && (last.found[at] == "" || !same_folder(last.found[at], places[at].folder))
}

// Whether two names are of one folder: on Windows either slash will do, and capitals make no difference.
@(private)
same_folder :: proc(a, b: string) -> bool {
	when ODIN_OS != .Windows do return a == b
	else {
		slashed :: proc(s: string) -> string {
			out, _ := strings.replace_all(s, `\`, "/", context.temp_allocator)
			return out
		}
		return strings.equal_fold(slashed(a), slashed(b))
	}
}

@(private = "file")
find_new :: proc(where_: []string) -> ^Search {
	context.allocator = runtime.heap_allocator()
	s := new(Search)
	s.places = where_
	for p, i in places do s.set[i] = strings.clone(p.folder)
	return s
}

@(private = "file")
find_drop :: proc(s: ^Search) {
	if _, first := sync.atomic_compare_exchange_strong(&s.state, .Looking, .Dropped); !first do find_free(s)
}

@(private = "file")
find_free :: proc(s: ^Search) {
	if s == nil do return
	context.allocator = runtime.heap_allocator()
	for i in 0 ..< len(CORES) {
		delete(s.set[i])
		delete(s.found[i])
	}
	free(s)
}

@(private = "file")
find_all :: proc(s: ^Search) {
	for core, i in CORES do s.there[i] = s.set[i] != "" && is_game(s.set[i], core.mark)
	home := s.home
	when ODIN_OS != .Windows do if s.usual do home = os.get_env("HOME", context.temp_allocator)
	if home != "" do for folder in engine_folders(home) do find_look(s, folder)
	looked := make(map[string]bool, context.temp_allocator)
	for place in usual_places() if s.usual else s.places {
		if looked[place] do continue
		looked[place] = true
		folders, err := os.read_all_directory_by_path(place, context.temp_allocator)
		if err != nil do continue
		for f in folders do if (f.type == .Directory || f.type == .Symlink) && !strings.has_prefix(f.name, ".") do find_look(s, f.fullpath)
	}
}

// See whether a folder is one of the games not found yet.
@(private = "file")
find_look :: proc(s: ^Search, folder: string) {
	for core, i in CORES do if !s.there[i] && s.found[i] == "" && is_game(folder, core.mark) {
		path, _ := strings.replace_all(folder, "\\", "/", context.temp_allocator)
		s.found[i] = strings.clone(path, runtime.heap_allocator())
	}
}

// Whether the game's mark is in the folder, or the folder is the one the mark is in. It asks for the
// few names there can be: listing every program's folder takes many seconds on a slow disk.
@(private = "file")
is_game :: proc(folder, mark: string) -> bool {
	if mark == quake3.CORE_BOXER.mark && os.is_file(folder) do return archive.is_game(folder)
	spelled :: proc(name: string) -> [3]string {   // copies differ, and Linux minds the letters' case
		return {name, strings.to_lower(name, context.temp_allocator), strings.to_upper(name, context.temp_allocator)}
	}
	has :: proc(dir, file: string) -> bool {
		for name in spelled(file) do if os.is_file(strings.concatenate({dir, "/", name}, context.temp_allocator)) do return true
		return false
	}
	slash := strings.index_byte(mark, '/')
	sub, file := mark[:slash], mark[slash + 1:]
	folder := strings.trim_right(folder, `/\`)
	for name in ([4]string{sub, spelled(sub)[1], spelled(sub)[2], strings.to_pascal_case(sub, context.temp_allocator)}) {
		dir := strings.concatenate({folder, "/", name}, context.temp_allocator)
		if os.is_dir(dir) && has(dir, file) do return true
	}
	return strings.equal_fold(folder[strings.last_index_any(folder, `/\`) + 1:], sub) && has(folder, file)
}

// Where the free engines for the Quakes keep a player's files on Linux: a folder of the engine's own,
// or one inside a Flatpak's. Only the list of Flatpaks is read; the rest is asked for by name.
@(private = "file")
engine_folders :: proc(home: string) -> []string {
	OWN :: [?]string{".q3a", ".yq2", ".quakespasm", ".vkquake", ".quake2", ".openarena"}
	DATA :: [?]string{"", "/q3a", "/openarena", "/yq2", "/quake2", "/quakespasm", "/vkquake", "/quake", "/quake3"}
	out := make([dynamic]string, context.temp_allocator)
	for name in OWN do append(&out, strings.concatenate({home, "/", name}, context.temp_allocator))
	apps, err := os.read_all_directory_by_path(strings.concatenate({home, "/.var/app"}, context.temp_allocator), context.temp_allocator)
	if err != nil do return out[:]
	for app in apps {
		for name in OWN do append(&out, strings.concatenate({app.fullpath, "/", name}, context.temp_allocator))
		for name in DATA do append(&out, strings.concatenate({app.fullpath, "/data", name}, context.temp_allocator))
	}
	return out[:]
}

// The folders games are put in, each in a folder of its own (temp memory, as all below).
@(private = "file")
usual_places :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	add :: proc(out: ^[dynamic]string, base: string, subs: ..string) {
		for sub in subs do append(out, strings.concatenate({base, sub}, context.temp_allocator))
	}
	when ODIN_OS == .Windows {
		for disk in ([?]string{"C:/", "D:/", "E:/"}) {
			if !os.is_dir(disk) do continue
			steam_places(&out, strings.concatenate({disk, "Program Files (x86)/Steam"}, context.temp_allocator))
			steam_places(&out, strings.concatenate({disk, "Steam"}, context.temp_allocator))
			add(&out, disk, "SteamLibrary/steamapps/common", "GOG Games", "Program Files (x86)/GOG Galaxy/Games", "Games", "Program Files (x86)", "Program Files", "")
		}
	} else {
		if home := os.get_env("HOME", context.temp_allocator); home != "" {
			add(&out, home, "/.local/share/OldUnreal")   // first: a copy Steam has may be on a disk that isn't always there
			for steam in ([?]string{"/.steam/steam", "/.local/share/Steam", "/.var/app/com.valvesoftware.Steam/.local/share/Steam"}) {
				steam_places(&out, strings.concatenate({home, steam}, context.temp_allocator))
			}
			add(&out, home, "/GOG Games", "/Games", "/games", "/.local/share/games")
			for disk in ([?]string{"/.wine/drive_c", "/Games/drive_c"}) do add(&out, strings.concatenate({home, disk}, context.temp_allocator), "/Games", "/GOG Games", "/Program Files (x86)", "/Program Files", "")
		}
		add(&out, "", "/usr/share/games", "/usr/share", "/usr/local/games", "/opt")
	}
	return out[:]
}

// Where a Steam program folder keeps its games: in itself, and in the libraries its list names.
@(private = "file")
steam_places :: proc(out: ^[dynamic]string, steam: string) {
	apps := strings.concatenate({steam, "/steamapps"}, context.temp_allocator)
	data, err := os.read_entire_file(strings.concatenate({apps, "/libraryfolders.vdf"}, context.temp_allocator), context.temp_allocator)
	if err == nil do for library in steam_libraries(string(data)) do append(out, strings.concatenate({library, "/steamapps/common"}, context.temp_allocator))
	append(out, strings.concatenate({apps, "/common"}, context.temp_allocator))
}

// The folders in Steam's list, which has a line for each: "path" "D:\\Games", or "1" "D:\\Games" in an
// older one.
steam_libraries :: proc(text: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	text := text
	for line in strings.split_lines_iterator(&text) {
		part := strings.split(line, `"`, context.temp_allocator)
		if len(part) < 5 || !strings.contains_any(part[3], `/\`) do continue
		if part[1] != "path" && strings.trim_left(part[1], "0123456789") != "" do continue
		path, _ := strings.replace_all(part[3], `\\`, "/", context.temp_allocator)
		append(&out, path)
	}
	return out[:]
}

