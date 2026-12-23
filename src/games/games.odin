// SPDX-License-Identifier: GPL-2.0-or-later
// The games odinray can take pictures and models from, and the names a scene keeps for them. A new
// game is one more line in CORES; nothing else has to know it.
package games

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:sync"
import "src:games/gamecore"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:levels"
import "src:meshio"
import "src:scene"
import "src:texture"

CORES := [?]gamecore.Core{quake.CORE, quake2.CORE, quake3.CORE_Q3, quake3.CORE_OA, unreal.CORE_UT99, unreal.CORE_UT2004}

// A game's folder and its files, opened when first asked for.
@(private = "file")
Place :: struct {
	folder: string,
	files:  rawptr,
	guess:  bool,     // the folder may be another game's
	why:    string,   // why the folder can't be used
	tried:  bool,
}
@(private = "file")
places: [len(CORES)]Place
@(private = "file")
lock: sync.Mutex   // pictures are read on more than one thread

@(init, private = "file")
install :: proc "contextless" () {
	texture.game_picture_read = picture_read
	meshio.game_model_read = model_read
}

// The number of the game with this code, or -1.
index_of :: proc(code: string) -> int {
	for c, i in CORES do if c.code == code do return i
	return -1
}

// Say where a game is; "" for not set. guess: it may be another game's folder, and then this one is
// simply not set.
set_folder :: proc(at: int, folder: string, guess := false) -> (changed: bool) {
	context.allocator = texture.cache_allocator()
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	p := &places[at]
	if p.folder == folder && p.guess == guess do return false
	place_close(at)
	delete(p.folder)
	p.folder, p.guess = strings.clone(folder), guess
	return true
}

folder_of :: proc(at: int) -> string { return places[at].folder }

// Let go of every game's files; the folders stay set.
close_all :: proc() {
	context.allocator = texture.cache_allocator()
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	for i in 0 ..< len(CORES) do place_close(i)
}

@(private = "file")
place_close :: proc(at: int) {
	p := &places[at]
	if p.files != nil do CORES[at].close(p.files)
	delete(p.why)
	p.files, p.why, p.tried = nil, "", false
}

@(private = "file")
place_open :: proc(at: int) -> rawptr {
	p := &places[at]
	if !p.tried && p.folder != "" {
		p.tried = true
		why: string
		p.files, why = CORES[at].open(p.folder)
		p.why = strings.clone(why)
	}
	return p.files
}

// Why a game's files can't be used (temp memory), or "".
trouble :: proc(at: int) -> string {
	context.allocator = texture.cache_allocator()
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	name := CORES[at].name
	files := place_open(at)
	if places[at].folder == "" || (files == nil && places[at].guess) do return fmt.tprintf("%s's folder isn't set", name)
	if files == nil do return fmt.tprintf("%s's folder can't be used: %s", name, places[at].why)
	return ""
}

// List what one more file of the game holds; see gamecore.Core.
list :: proc(at, step: int, found: gamecore.Found, user: rawptr) -> (done: bool) {
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	files: rawptr
	{
		context.allocator = texture.cache_allocator()
		files = place_open(at)
	}
	if files == nil do return true
	caller := context.allocator
	context.allocator = texture.cache_allocator()   // what the game keeps open is its own
	Back :: struct { found: gamecore.Found, user: rawptr, allocator: runtime.Allocator }
	back := Back{found, user, caller}
	return CORES[at].list(files, step, proc(user: rawptr, a: gamecore.Asset) {
		b := (^Back)(user)
		context.allocator = b.allocator
		b.found(b.user, a)
	}, &back)
}

// The name a scene keeps for a thing in a game's files: which game, and where in it.
ref :: proc(code, path: string) -> string {
	return strings.concatenate({texture.GAME_FILE, code, ",", path})
}

is_ref :: proc(name: string) -> bool { return strings.has_prefix(name, texture.GAME_FILE) }

ref_parts :: proc(name: string) -> (at: int, path: string, ok: bool) {
	if !is_ref(name) do return
	rest := name[len(texture.GAME_FILE):]
	comma := strings.index_byte(rest, ',')
	if comma < 0 do return
	at = index_of(rest[:comma])
	return at, rest[comma + 1:], at >= 0
}

// The short name of the thing: a texture's own, or a file's without its ending.
ref_name :: proc(name: string) -> string {
	_, path, ok := ref_parts(name)
	if !ok do return name
	file, part := gamecore.split_part(path)
	if part != "" do return part[strings.last_index_byte(part, '.') + 1:]
	stem, _ := gamecore.split_ending(file)
	return stem[strings.last_index_byte(stem, '/') + 1:]
}

// "Quake II: textures/e1u1/box.wal", to show (temp memory).
ref_text :: proc(name: string) -> string {
	at, path, ok := ref_parts(name)
	if !ok do return name
	return fmt.tprintf("%s: %s", CORES[at].name, path)
}

// The one place that says what becomes of a game's pictures in a level: a level of the same game
// names the game's own texture; for any other the picture is left out and the material's colour
// stays. Nothing of a game's is ever copied. The note (temp memory) says what was left out, or "".
level_pictures :: proc(lvl: ^levels.Level, game: string) -> (note: string) {
	left_out: map[string]int
	left_out.allocator = context.temp_allocator
	for &m in lvl.materials {
		if m.graph.count > 0 {   // nodes are drawn into one picture, so with a game's in it that would be a copy
			for &n in m.graph.nodes[:m.graph.count] do if n.kind == .Picture && is_ref(scene.picture_name(n.pattern.picture)) {
				left_out[ref_game(scene.picture_name(n.pattern.picture))] += 1
				m.graph, m.pattern = {}, {}
				break
			}
			continue
		}
		if m.pattern.kind != .Picture do continue
		name := scene.picture_name(m.pattern.picture)
		at, path, known := ref_parts(name)
		if !is_ref(name) do continue
		scale, picture := levels.tile_scale(m.pattern), m.pattern.picture
		m.pattern = {}
		if known && CORES[at].code == game {
			w, h := scene.picture_size(picture)
			if own := level_name(at, path); own != "" && w > 0 {
				m.own = {own, {w, h}, scale}
				continue
			}
		}
		left_out[ref_game(name)] += 1
	}
	b := strings.builder_make(context.temp_allocator)
	for from, n in left_out {
		if strings.builder_len(b) > 0 do strings.write_string(&b, "; ")
		fmt.sbprintf(&b, "%d picture%s of %s left out, the material's colour used", n, "" if n == 1 else "s", from)
	}
	return strings.to_string(b)
}

@(private = "file")
ref_game :: proc(name: string) -> string {
	at, _, known := ref_parts(name)
	return CORES[at].name if known else "an unknown game"
}

// Kept for the run, as picture names are.
@(private = "file")
level_name :: proc(at: int, path: string) -> string {
	context.allocator = texture.cache_allocator()
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	files := place_open(at)
	if files == nil || CORES[at].level_name == nil do return ""
	name := CORES[at].level_name(files, path)
	@(static) kept: map[string]bool
	if name in kept do for k in kept do if k == name do return k
	if name == "" do return ""
	own := strings.clone(name)
	kept[own] = true
	return own
}

@(private = "file")
picture_read :: proc(name: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool) {
	at, path := ref_parts(name) or_return
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	files := place_open(at)
	if files == nil do return
	return CORES[at].picture(files, path, max_side)
}

// When it can't be read, m is a plain box that keeps the name, so a scene saved again still has it.
@(private = "file")
model_read :: proc(name: string) -> (m: scene.Mesh, ok: bool, message: string) {
	at, path, known := ref_parts(name)
	defer if !ok {
		m = scene.mesh_box(scene.Vec3(CORES[at].model_units if known else 1))
		m.source, m.saved = strings.clone(name), m.version
	}
	if !known do return {}, false, "it names a game odinray doesn't know"
	if why := trouble(at); why != "" do return {}, false, why
	made: scene.Mesh
	{
		sync.mutex_lock(&lock)
		defer sync.mutex_unlock(&lock)
		context.allocator = texture.cache_allocator()
		read: bool
		made, read, message = CORES[at].model(places[at].files, path, ref)
		if !read do return {}, false, fmt.tprintf("%s: %s", CORES[at].name, message)
	}
	defer {
		context.allocator = texture.cache_allocator()
		scene.mesh_destroy(&made)
	}
	m = scene.mesh_clone(made)   // in the caller's memory
	m.source = strings.clone(name)
	m.saved = m.version
	return m, true, ""
}
