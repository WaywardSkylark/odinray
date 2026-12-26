// SPDX-License-Identifier: GPL-2.0-or-later

// What the files of Quake III packages need: which files a map, model, skin, player, shader or whole
// package uses, which are missing, where each comes from and what hides what. Names are found as the
// engine finds them.
//
//	files: needs.Files
//	needs.open(&files, archives)          // from low to high priority, see archive.load_order
//	defer needs.close(&files)
//	result, bad := needs.find(&files, {"maps/x.bsp"})   // bad < 0: every start is there
//	defer needs.destroy(&result)
//	for f, i in result.files do if f.state == .Missing do show(f, needs.why(&result, i))
//
// Limits: files outside packages are not seen. What only the game's code names (weapon and item models,
// menu pictures, a player's own sounds) is in no file, so it can't be found here: see GAME_CODE. A picture
// or sound counts as found when it is there; what is in it is not read. archive.check does that.
package needs

import "core:mem"
import "core:slice"
import "../archive"
import "../material/q3shader"

// To be shown once beside a result.
GAME_CODE :: "Files that only the game's code names, such as weapon and item models and menu pictures, are not listed."

Kind :: enum {
	Map, Model, Skin, Player, Shader, Script, Picture, Sound, Video,
	Animation,    // a player's animation.cfg
	Navigation,   // a map's .aas for bots
	Arena,        // a map's entry in a .arena file or arenas.txt
}

State :: enum {
	Found,
	Missing,   // asked for and not there
	Absent,    // not there, and nothing that is used misses it: .aas, levelshot, arena entry, or see Link.optional
	Damaged,   // there, but it can't be read, so what it needs is not known. A problem says why
}

// Which of the archives given to open, and which of its entries. {-1, -1} is none.
Place :: struct { archive, entry: int }

// One thing that is used. A shader is one too, though it is only a part of a script. A shader name without
// a definition stands for a picture, as in the engine, and is listed as that picture.
File :: struct {
	kind:  Kind,
	state: State,
	start: bool,     // find was asked for this one
	name:  string,   // as asked for, in lower case with '/'
	path:  string,   // the file that serves: x.jpg when x.tga was asked, the script of a shader. "" if none
	at:    Place,    // of path
	size:  int,      // of path, unpacked. 0 for a shader
	why:   int,      // the link that starts the shortest way back to a start. -1 for a start
}

How :: enum {
	Surface, Fog, Sky, Entity,         // from a map
	Beside,                            // .aas, levelshot, arena entry
	Part,                              // a model's shader, a player's model
	Detail,                            // _1 and _2 of a model
	Friend,                            // _hand, _flash, _barrel: named by the game's code, listed only when there
	Skin,                              // a skin's shader, a player's skin
	Icon, Animation,
	Stage, Frame,                      // map or clampmap, one picture of an animmap
	Video,
	Defined,                           // a shader's script
}

// from needs to. Each pair with the same `how` is there once.
Link :: struct {
	from, to: int,      // places in Result.files
	how:      How,
	times:    int,      // surfaces, entities, stages
	detail:   string,   // the first entity's class and key ("target_speaker noise"), the model's part, the sky's side
	optional: bool,     // the game does without: what lies beside a map, a sky's box
	                    // when it has clouds, a player model's own shaders since skins replace them
}

Problem :: struct {
	file:  int,      // -1 if the file is not part of the result, such as a damaged script
	path:  string,
	at:    Place,
	text:  string,   // "the script has a section without an end, so the engine drops all of it"
	note:  bool,     // worth knowing, but nothing is broken
}

// Everything in it lives until destroy, also after close.
Result :: struct {
	files:    []File,      // starts first, then by distance from them, unused shaders last. A file is there once
	links:    []Link,      // by from, then to
	problems: []Problem,

	// Not for callers.
	list:     [dynamic]File,
	joins:    [dynamic]Link,
	trouble:  [dynamic]Problem,
	names:    mem.Dynamic_Arena,
}

// The names in the archives and the shader definitions, made once for many calls of find.
// It borrows the archives, which must be open in mode .Strict or .Inspect until close.
Files :: struct {
	// Not for callers.
	archives: []^archive.Archive,
	scripts:  [dynamic]Script,
	shaders:  q3shader.Library,
	read:      Read,
	user:      rawptr,
	allocator: mem.Allocator,
}

// Gives the contents of an entry, for archives with changes that are not saved yet: their entries and index
// are what the caller made them. An entry that is not in the index doesn't count. The bytes come from
// context.allocator.
Read :: proc(user: rawptr, at: Place) -> ([]byte, archive.Error)

open :: proc(f: ^Files, archives: []^archive.Archive, allocator := context.allocator, read: Read = nil, user: rawptr = nil) {
	f^ = {allocator = allocator, archives = slice.clone(archives, allocator), read = read, user = user}
	f.scripts.allocator = allocator
	load_scripts(f)
}

close :: proc(f: ^Files) {
	context.allocator = f.allocator
	q3shader.destroy(&f.shaders)
	delete(f.scripts)
	delete(f.archives)
	f^ = {}
}

// What the starts need, all the way down. A start is a file ("maps/x.bsp"), a shader's name or a player's
// folder ("models/players/x"). bad is the place of the first start that is none of these, else -1, and then
// the result is empty. Damaged files become problems and the rest goes on.
//
// Of each archive in `whole`, every map, player, model, skin and shader that isn't hidden is a start too.
// Shaders that nothing else uses come last, and what only they miss is Absent: many name pictures that
// were never shipped.
find :: proc(f: ^Files, starts: []string, whole: []int = nil, allocator := context.allocator) -> (r: Result, bad: int) {
	return walk(f, starts, whole, allocator)
}

destroy :: proc(r: ^Result) {
	delete(r.list)
	delete(r.joins)
	delete(r.trouble)
	mem.dynamic_arena_destroy(&r.names)
	r^ = {}
}

// The shortest way from a start to a file, as places in r.links. Empty for a start. The caller deletes it.
why :: proc(r: ^Result, file: int, allocator := context.allocator) -> []int {
	way := make([dynamic]int, allocator)
	for i := r.files[file].why; i >= 0; i = r.files[r.links[i].from].why do append(&way, i)
	slice.reverse(way[:])
	return way[:]
}

// All that use one of the files, directly or through others, nearest first, as places in r.files. The files
// themselves are left out.
users :: proc(r: ^Result, files: []int, allocator := context.allocator) -> []int {
	// The links by what they lead to: those to n are at by[first[n]:first[n + 1]].
	first := make([]int, len(r.files) + 2, allocator)
	defer delete(first, allocator)
	by := make([]int, len(r.links), allocator)
	defer delete(by, allocator)
	for l in r.links do first[l.to + 2] += 1
	for i in 2 ..< len(first) do first[i] += first[i - 1]
	for l, i in r.links {
		by[first[l.to + 1]] = i
		first[l.to + 1] += 1
	}
	out := make([dynamic]int, allocator)
	seen := make([]bool, len(r.files), allocator)
	defer delete(seen, allocator)
	for f in files do if !seen[f] {
		seen[f] = true
		append(&out, f)
	}
	own := len(out)
	for at := 0; at < len(out); at += 1 do for i in by[first[out[at]]:first[out[at] + 1]] {
		if from := r.links[i].from; !seen[from] {
			seen[from] = true
			append(&out, from)
		}
	}
	remove_range(&out, 0, own)
	return out[:]
}

// Files with one name in several places, and shaders defined more than once.
Hidden :: struct {
	kind:   enum { File, Shader },
	name:   string,
	winner: Place,     // of the file, or the script with the definition the engine takes
	losers: []Place,   // in the order they would step in
	same:   bool,      // all have the same bytes, so nothing changes
}

// By name. The caller frees it with delete_hidden. The names belong to f and its archives.
//
// Files and shaders go opposite ways: of two files the one in the higher archive wins, of two shaders in
// scripts with different names the one in the LOWER archive. The engine reads the scripts from the highest
// archive down and then searches them from the back.
hidden :: proc(f: ^Files, allocator := context.allocator) -> []Hidden {
	return find_hidden(f, allocator)
}

delete_hidden :: proc(list: []Hidden, allocator := context.allocator) {
	for h in list do delete(h.losers, allocator)
	delete(list, allocator)
}
