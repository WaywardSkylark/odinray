// SPDX-License-Identifier: GPL-2.0-or-later
// Find an installed Quake-family engine (on PATH, as a Flatpak, or a path the user chose) and
// start it on an exported level without blocking the interface.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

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
ENGINE_NAMES_Q3 := [4]string{"quake3", "ioquake3", "ioq3", "quake3e"}
ENGINE_NAMES_OA := [4]string{"openarena", "openarena-i386", "openarena.x86_64", "ioquake3"}
ENGINE_FLATPAK_Q1 := [2]string{"io.github.quakespasm.quakespasm", "org.quakespasm.QuakeSpasm"}
ENGINE_FLATPAK_Q2 := [2]string{"com.github.yamagi.YamagiQuake2", "org.yamagi.YamagiQuake2"}
ENGINE_FLATPAK_Q3 := [2]string{"io.github.ioquake3.ioquake3", "org.ioquake3.ioquake3"}
ENGINE_FLATPAK_OA := [2]string{"io.github.openarena.OpenArena", "org.openarena.OpenArena"}

engine_program_names :: proc(game: string) -> []string {
	switch game {
	case "q2": return ENGINE_NAMES_Q2[:]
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

// The argument an engine expects to load an exported level: "+map <stem>".
engine_level_stem :: proc(bsp_path: string) -> string {
	base := filepath.base(bsp_path)
	return filepath.short_stem(base)
}

engine_missing_message :: proc(game: string, buf: []u8) -> string {
	names := engine_program_names(game)
	return fmt.bprintf(buf, "No %s engine found (checked %s on PATH and Flatpak). Set Engine... below.", game_display_name(game), names[0])
}

@(private = "file")
engine_process: os.Process
@(private = "file")
engine_process_active: bool

// Start the engine in the background and keep its handle so the main loop can reap it without
// waiting. Returns a message in buf when it cannot start.
launch_engine :: proc(found: ^Engine_Found, bsp_path: string, buf: []u8) -> (ok: bool, message: string) {
	if found.source == .None do return false, fmt.bprintf(buf, "no engine to play")
	stem := engine_level_stem(bsp_path)
	cmd := make([dynamic]string, context.temp_allocator)
	if found.source == .Flatpak {
		append(&cmd, "flatpak", "run", engine_flatpak_id(found))
	} else {
		append(&cmd, engine_path(found))
	}
	append(&cmd, "+map", stem)
	child, err := os.process_start(os.Process_Desc{command = cmd[:]})
	if err != nil {
		return false, fmt.bprintf(buf, "could not start %s: %v", cmd[0], err)
	}
	engine_process = child
	engine_process_active = true
	return true, fmt.bprintf(buf, "Playing %s with %s", stem, cmd[0])
}

// Reap the engine process when it exits; never waits.
poll_engine_process :: proc() {
	if !engine_process_active do return
	_, err := os.process_wait(engine_process, timeout = 0)
	if err == nil || err != .Timeout {
		engine_process_active = false
	}
}

engine_is_running :: proc() -> bool { return engine_process_active }
