// SPDX-License-Identifier: GPL-2.0-or-later
// Find an installed Quake-family engine (on PATH, as a Flatpak, or a path the user chose) and
// start it on an exported level without blocking the interface.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:games/quake3"

Engine_Source :: enum { None, Custom, Path, Flatpak }

Engine_Found :: struct {
	source:    Engine_Source,
	path_buf:  [512]u8,
	path_len:  int,
	flatpak:   [128]u8,
	flatpak_len: int,
}

engine_path :: proc(e: ^Engine_Found) -> string {
	return string(e.path_buf[:e.path_len])
}

engine_flatpak_id :: proc(e: ^Engine_Found) -> string {
	return string(e.flatpak[:e.flatpak_len])
}

ENGINE_NAMES_Q1 := [5]string{"quake", "glquake", "quakespasm", "quakespasm-sdl2", "quakespasm-spiked"}
ENGINE_NAMES_Q2 := [4]string{"quake2", "yamagi-quake2", "yamagiquake2", "quake2-static"}
ENGINE_NAMES_BOXER := [1]string{"boxer"}
ENGINE_NAMES_Q3 := [4]string{"quake3", "ioquake3", "ioq3", "quake3e"}
ENGINE_NAMES_OA := [4]string{"openarena", "openarena-i386", "openarena.x86_64", "ioquake3"}
ENGINE_FLATPAK_Q1 := [1]string{"net.sourceforge.quakespasm.Quakespasm"}
ENGINE_FLATPAK_Q2 := [1]string{"org.yamagi.YamagiQ2"}
ENGINE_FLATPAK_Q3 := [1]string{"org.ioquake3.ioquake3"}
ENGINE_FLATPAK_OA := [2]string{"ws.openarena.OpenArena", "io.github.ec_.Quake3e.OpenArena"}

engine_program_names :: proc(game: string) -> []string {
	switch game {
	case "q2": return ENGINE_NAMES_Q2[:]
	case quake3.BOXER.code: return ENGINE_NAMES_BOXER[:]
	case "q3": return ENGINE_NAMES_Q3[:]
	case "oa": return ENGINE_NAMES_OA[:]
	}
	return ENGINE_NAMES_Q1[:]
}

engine_flatpak_ids :: proc(game: string) -> []string {
	switch game {
	case "q2": return ENGINE_FLATPAK_Q2[:]
	case "q3": return ENGINE_FLATPAK_Q3[:]
	case "oa": return ENGINE_FLATPAK_OA[:]
	}
	return ENGINE_FLATPAK_Q1[:]
}

// Copy a string into a fixed buffer and return the stored slice.
@(private = "file")
store_path :: proc(buf: []u8, s: string) -> int {
	n := min(len(s), len(buf) - 1)
	for i in 0 ..< n do buf[i] = s[i]
	buf[n] = 0
	return n
}

// Locate one executable on PATH. Returns a temp-allocated path when found.
find_on_path :: proc(name: string) -> (string, bool) {
	exe := name
	when ODIN_OS == .Windows {
		if !strings.has_suffix(strings.to_lower(name, context.temp_allocator), ".exe") do exe = strings.concatenate({name, ".exe"}, context.temp_allocator)
	}
	path_env := os.get_env("PATH", context.temp_allocator)
	sep: u8 = ':'
	when ODIN_OS == .Windows do sep = ';'
	start := 0
	for i in 0 ..= len(path_env) {
		if i == len(path_env) || path_env[i] == sep {
			dir := path_env[start:i]
			if dir != "" {
				cand, err := filepath.join({dir, exe}, context.temp_allocator)
				if err == .None && os.exists(cand) do return cand, true
			}
			start = i + 1
		}
	}
	return "", false
}

@(private = "file")
flatpak_app_installed :: proc(id: string) -> bool {
	home := os.get_env("HOME", context.temp_allocator)
	paths: [2]string
	if home != "" {
		p, _ := filepath.join({home, ".local", "share", "flatpak", "app", id}, context.temp_allocator)
		paths[0] = p
	}
	p2, _ := filepath.join({"/var/lib/flatpak/app", id}, context.temp_allocator)
	paths[1] = p2
	for p in paths do if p != "" && os.exists(p) do return true
	return false
}

// Pick an engine for the given game code. A user-set executable wins; then PATH names; then
// installed Flatpak apps. No process is started and no game data is needed.
find_engine :: proc(game: string, custom_path: string) -> Engine_Found {
	found: Engine_Found
	if custom_path != "" && os.exists(custom_path) {
		found.source = .Custom
		found.path_len = store_path(found.path_buf[:], custom_path)
		return found
	}
	for name in engine_program_names(game) {
		if p, ok := find_on_path(name); ok {
			found.source = .Path
			found.path_len = store_path(found.path_buf[:], p)
			return found
		}
	}
	for id in engine_flatpak_ids(game) {
		if flatpak_app_installed(id) {
			found.source = .Flatpak
			found.flatpak_len = store_path(found.flatpak[:], id)
			return found
		}
	}
	return found
}

engine_missing_message :: proc(game: string, buf: []u8) -> string {
	names := engine_program_names(game)
	return fmt.bprintf(buf, "No %s engine found (checked %s on PATH and Flatpak). Set Engine... below.", game_display_name(game), names[0])
}

// Every game started by Play that has not exited yet. A second Play keeps the first game's
// handle here too, so each is reaped (process_wait closes it) when that game exits.
// shortcut: room for 16 games at once; a 17th is not tracked (its handle stays open until quit).
@(private = "file")
engine_processes: [16]os.Process
@(private = "file")
engine_count: int

// Before Play copies a Quake III or OpenArena level into the game's folder: makes the Pakdin window let go of the copy
// there. ask: that copy isn't as odinray left it, so it stays until the user says so (replace). why: Play can't go on now.
play_ready :: proc(place: quake.Play_Place, game, bsp_path: string, replace: bool) -> (ask: bool, why: string) {
	home := quake.q3_home(game, place) if game == "q3" || game == "oa" || game == quake3.BOXER.code else ""
	if home == "" do return
	from := level_package(bsp_path)
	name := filepath.base(from)
	dir, _ := filepath.join({home, quake.play_base(game)}, context.temp_allocator)
	if !quake.play_may_replace(dir, name) do return   // play_setup refuses it
	to, _ := filepath.join({dir, name}, context.temp_allocator)
	if why = pakdin_let_go(to); why != "" || replace || !quake3.pk3_changed(to) do return
	// What was mended beside the scene and copied before is no loss.
	new, _ := os.read_entire_file(from, context.temp_allocator)
	old, _ := os.read_entire_file(to, context.temp_allocator)
	if ask = string(new) != string(old); ask do pakdin_take_back()
	return
}

// Put the level where the engine reads it, then start the engine in the background and keep its
// handle so the main loop can reap it without waiting. game_dir is the Level tab's game folder.
// The message in buf says where the level went, or in one line what is missing. ask and replace: see play_ready.
launch_engine :: proc(found: ^Engine_Found, game, bsp_path, game_dir: string, buf: []u8, replace: bool) -> (ok: bool, message: string, ask: bool) {
	if found.source == .None do return false, fmt.bprintf(buf, "no engine to play"), false
	place := quake.Play_Place{
		game_dir = game_dir,
		home     = os.get_env("HOME", context.temp_allocator),
		appdata  = os.get_env("APPDATA", context.temp_allocator),
		flatpak  = engine_flatpak_id(found) if found.source == .Flatpak else "",
		windows  = ODIN_OS == .Windows,
	}
	question, wait := play_ready(place, game, bsp_path, replace)
	if question do return false, "", true
	if wait != "" do return false, fmt.bprintf(buf, "not started: %s", wait), false
	setup, ready, why := quake.play_setup(game, bsp_path, place)
	pakdin_take_back()
	if !ready do return false, fmt.bprintf(buf, "%s", why), false
	cmd := make([dynamic]string, context.temp_allocator)
	if found.source == .Flatpak {
		append(&cmd, "flatpak", "run", engine_flatpak_id(found))
	} else {
		append(&cmd, engine_path(found))
	}
	append(&cmd, ..setup.args)
	child, err := os.process_start(os.Process_Desc{command = cmd[:]})
	if err != nil {
		return false, fmt.bprintf(buf, "could not start %s: %v", cmd[0], err), false
	}
	track_engine_process(child)
	return true, fmt.bprintf(buf, "Playing: level copied to %s", setup.copied_to), false
}

track_engine_process :: proc(p: os.Process) {
	if engine_count == len(engine_processes) do return
	engine_processes[engine_count] = p
	engine_count += 1
}

// Reap every game that has exited; never waits.
poll_engine_process :: proc() {
	for i := engine_count - 1; i >= 0; i -= 1 {
		_, err := os.process_wait(engine_processes[i], timeout = 0)
		if err == .Timeout do continue
		engine_count -= 1
		engine_processes[i] = engine_processes[engine_count]
	}
}

engine_is_running :: proc() -> bool { return engine_count > 0 }
