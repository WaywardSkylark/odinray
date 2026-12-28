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

CORES := [?]gamecore.Core{quake.CORE, quake2.CORE, quake3.CORE_Q3, quake3.CORE_OA, unreal.CORE_UT99, unreal.CORE_UT2004, quake3.CORE_BOXER}

// A game's folder and its files, opened when first asked for.
@(private)
Place :: struct {
	folder: string,
	files:  rawptr,
	guess:  bool,     // the folder may be another game's
	why:    string,   // why the folder can't be used
	tried:  bool,
}
@(private)
places: [len(CORES)]Place
@(private)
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

// The folder set for this game alone, or "".
own_folder :: proc(at: int) -> string { return "" if places[at].guess else places[at].folder }

// Let go of every game's files; the folders stay set.
close_all :: proc() {
	context.allocator = texture.cache_allocator()
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	for i in 0 ..< len(CORES) do place_close(i)
	kept_end()
	look_drop()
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

// List what one more file of the game holds; see gamecore.Core. keep: the folder where lists are kept
// between runs (kept.odin), "" for not at all. A game whose list is still right isn't even opened.
list :: proc(at, step: int, found: gamecore.Found, user: rawptr, keep := "") -> (done: bool) {
	sync.mutex_lock(&lock)
	defer sync.mutex_unlock(&lock)
	folder := places[at].folder
	if folder == "" do return true
	if step == 0 {
		kept_end()
		if keep != "" && kept_begin(at, folder, keep) {
			context.allocator = texture.cache_allocator()
			place_close(at)   // it may have been opened before its files changed
		}
	}
	Back :: struct { found: gamecore.Found, user: rawptr, allocator: runtime.Allocator, step: int, kept: bool }
	back := Back{found, user, context.allocator, step, kept_on(at, folder)}
	if back.kept {
		assets, what := kept_step(step)
		for a in assets do found(user, a)
		switch what {
		case .Known: return false
		case .End:
			kept_end()
			return true
		case .Read:
		}
	}
	context.allocator = texture.cache_allocator()   // what the game keeps open is its own
	files := place_open(at)
	if files == nil do return true
	done = CORES[at].list(files, step, proc(user: rawptr, a: gamecore.Asset) {
		b := (^Back)(user)
		if b.kept do kept_add(b.step, a)
		context.allocator = b.allocator
		b.found(b.user, a)
	}, &back)
	if back.kept {
		kept_read_whole(step, done)
		if done do kept_end()
	}
	return
}

// The name a scene keeps for a thing in a game's files: which game, and where in it.
ref :: proc(code, path: string) -> string {
	return strings.concatenate({texture.GAME_FILE, code, ",", path})
}

// Whether a game's picture is a sky, and what to call it: one of Quake's sky textures, or a Quake II or
// III box, which goes by its right side so that it is listed once.
sky_name :: proc(path: string) -> (name: string, ok: bool) {
	lower := strings.to_lower(path, context.temp_allocator)
	if at := strings.last_index(lower, "#sky"); at >= 0 do return path[at + 1:], true
	if !strings.has_prefix(lower, "env/") || strings.has_suffix(lower, ".pcx") do return
	side, before, _ := texture.sky_side_of(path) or_return
	stem := strings.trim_right(before[strings.last_index_byte(before, '/') + 1:], "_")
	return stem, side == .Rt && stem != ""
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

// The one place that says what becomes of a game's pictures in a level. A level of the same game names
// the game's own texture where it can; otherwise the picture is packed into the level, at that game's
// size and colours, as any picture is. One that can't be read leaves the material's colour. The note
// (temp memory) names the pictures from other games and those that were missing, or is "".
level_pictures :: proc(lvl: ^levels.Level, game: string) -> (note: string) {
	context.allocator = context.temp_allocator
	from: [len(CORES)][dynamic]string
	missing: [dynamic]string
	add :: proc(list: ^[dynamic]string, name: string) {
		for have in list do if have == name do return
		append(list, name)
	}
	for &m in lvl.materials {
		if m.graph.count > 0 {
			for &n in m.graph.nodes[:m.graph.count] do if n.kind == .Picture && is_ref(scene.picture_name(n.pattern.picture)) {
				name := scene.picture_name(n.pattern.picture)
				at, _, known := ref_parts(name)
				w, _ := scene.picture_size(n.pattern.picture)
				if !known || w == 0 do add(&missing, ref_text(name))
				else if CORES[at].code != game do add(&from[at], ref_name(name))
			}
			continue
		}
		if m.pattern.kind != .Picture do continue
		name := scene.picture_name(m.pattern.picture)
		if !is_ref(name) do continue
		at, path, known := ref_parts(name)
		w, h := scene.picture_size(m.pattern.picture)
		if !known || w == 0 {
			add(&missing, ref_text(name))
			m.pattern = {}
		} else if CORES[at].code != game {
			add(&from[at], ref_name(name))
		} else if own := level_name(at, path); own != "" {
			m.own = {own, {w, h}, levels.tile_scale(m.pattern)}
			m.pattern = {}
		}
	}
	b := strings.builder_make()
	for names, at in from do note_names(&b, fmt.tprintf("pictures from %s in the level", CORES[at].name), names[:])
	note_names(&b, "pictures that could not be read, left out", missing[:])
	return strings.to_string(b)
}

// "what: a, b and 3 more", after what is there already.
@(private = "file")
note_names :: proc(b: ^strings.Builder, what: string, names: []string) {
	SHOWN :: 8
	if len(names) == 0 do return
	if strings.builder_len(b^) > 0 do strings.write_string(b, "; ")
	fmt.sbprintf(b, "%s: %s", what, strings.join(names[:min(len(names), SHOWN)], ", ", context.temp_allocator))
	if len(names) > SHOWN do fmt.sbprintf(b, " and %d more", len(names) - SHOWN)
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
	m, ok, message = model_open(name)
	if ok do return
	at, _, known := ref_parts(name)
	m = scene.mesh_box(scene.Vec3(CORES[at].model_units if known else 1))
	m.source, m.saved, m.stand_in = strings.clone(name), m.version, true
	return
}

@(private = "file")
model_open :: proc(name: string) -> (m: scene.Mesh, ok: bool, message: string) {
	at, path, known := ref_parts(name)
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
