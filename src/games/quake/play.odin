// SPDX-License-Identifier: GPL-2.0-or-later
// Put an exported level where a game's engine reads it, and say how to start the engine on it.
// Quake and Quake II read maps/<stem>.bsp in the game folder; Quake III Arena and OpenArena read
// <stem>.pk3 in the base folder under the engine's home folder.
package quake

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:levels"

// Where the engine looks for things outside the level itself. home and appdata are the HOME and
// APPDATA environment variables; flatpak is the engine's Flatpak id, "" when it is not one.
Play_Place :: struct {
	game_dir: string,   // the Level tab's game folder: id1 or baseq2 (or the folder holding it)
	home:     string,
	appdata:  string,
	flatpak:  string,
	windows:  bool,
}

Play_Setup :: struct {
	copied_to: string,     // the folder the level was copied into
	args:      []string,   // what follows the engine's program on its command line
}

// The folder a Quake III Arena or OpenArena engine reads its own pk3 files from (with baseq3 or
// baseoa inside it), or "" when it is not known.
q3_home :: proc(game: string, p: Play_Place) -> string {
	if game == "boxer" {
		if p.windows {
			if p.appdata == "" do return ""
			dir, _ := filepath.join({p.appdata, "boxer"}, context.temp_allocator)
			return dir
		}
		if p.home == "" do return ""
		dir, _ := filepath.join({p.home, ".local", "share", "boxer"}, context.temp_allocator)
		return dir
	}
	name := ".openarena" if game == "oa" else ".q3a"
	if p.flatpak != "" {
		if p.home == "" do return ""
		// Flatpaks keep their game files in different places (ioquake3's is data/baseq3, or
		// data/q3a/baseq3 in newer ones): use the one that holds the game's pak0.pk3, since this
		// folder replaces the engine's own.
		base := play_base(game)
		for sub in ([3]string{"data/q3a", "data", name}) {
			dir, _ := filepath.join({p.home, ".var", "app", p.flatpak, sub}, context.temp_allocator)
			pak, _ := filepath.join({dir, base, "pak0.pk3"}, context.temp_allocator)
			if os.exists(pak) do return dir
		}
		dir, _ := filepath.join({p.home, ".var", "app", p.flatpak, name}, context.temp_allocator)
		return dir
	}
	if p.windows {
		if p.appdata == "" do return ""
		dir, _ := filepath.join({p.appdata, "OpenArena" if game == "oa" else "Quake3"}, context.temp_allocator)
		return dir
	}
	if p.home == "" do return ""
	dir, _ := filepath.join({p.home, name}, context.temp_allocator)
	return dir
}

// The id1 or baseq2 folder from the one the user chose: itself, or the one inside it.
game_data_dir :: proc(game, chosen: string) -> string {
	inner, _ := filepath.join({chosen, "baseq2" if game == "q2" else "id1"}, context.temp_allocator)
	if os.is_dir(inner) do return inner
	return chosen
}

// Whether Play may write name into dest: it is not there yet, or it is a level odinray made
// (its .bsp's worldspawn or its .pk3's asset folders carry "odinray").
play_may_replace :: proc(dest, name: string) -> bool {
	path, _ := filepath.join({dest, name}, context.temp_allocator)
	if !os.exists(path) do return true
	if info, serr := os.stat(path, context.temp_allocator); serr != nil || info.size > 256 << 20 do return false   // a game's own pak, not a level
	data, err := os.read_entire_file(path, context.temp_allocator)
	return err == nil && strings.contains(string(data), "odinray")
}

play_base :: proc(game: string) -> string {
	if game == "boxer" do return "base"
	return "baseoa" if game == "oa" else "baseq3"
}

// Copy the level exported to bsp_path where the engine reads it. On failure message is one plain
// line saying what is missing. Everything returned is temp-allocated.
play_setup :: proc(game, bsp_path: string, p: Play_Place) -> (setup: Play_Setup, ok: bool, message: string) {
	out_dir := filepath.dir(bsp_path)
	stem := filepath.short_stem(filepath.base(bsp_path))
	args := make([dynamic]string, context.temp_allocator)
	level, _ := filepath.join({out_dir, strings.concatenate({stem, ".pk3" if game == "q3" || game == "oa" || game == "boxer" else ".bsp"}, context.temp_allocator)}, context.temp_allocator)
	if !os.exists(level) do return {}, false, fmt.tprintf("Export the level first: there is no %s", level)
	switch game {
	case "q3", "oa", "boxer":
		base := play_base(game)
		home := q3_home(game, p)
		if home == "" do return {}, false, fmt.tprintf("Play needs the engine's home folder, and %s is not set", "APPDATA" if p.windows && p.flatpak == "" else "HOME")
		dest, _ := filepath.join({home, base}, context.temp_allocator)
		if !play_may_replace(dest, strings.concatenate({stem, ".pk3"}, context.temp_allocator)) {
			return {}, false, fmt.tprintf("%s.pk3 in %s is not an odinray level: save the scene under another name", stem, dest)
		}
		if !copy_into(out_dir, dest, strings.concatenate({stem, ".pk3"}, context.temp_allocator)) {
			return {}, false, fmt.tprintf("could not copy %s.pk3 into %s", stem, dest)
		}
		append(&args, "+set", "fs_homepath", home, "+set", "sv_pure", "0", "+map" if game == "boxer" else "+devmap", stem)
		return {copied_to = dest, args = args[:]}, true, ""
	case "q1", "q2":
		if p.game_dir == "" {
			return {}, false, fmt.tprintf("Play needs the game folder (%s): choose it with Folder...", "baseq2" if game == "q2" else "id1")
		}
		data := game_data_dir(game, p.game_dir)
		if !os.is_dir(data) do return {}, false, fmt.tprintf("the game folder %s is not there", data)
		maps, _ := filepath.join({data, "maps"}, context.temp_allocator)
		if !play_may_replace(maps, strings.concatenate({stem, ".bsp"}, context.temp_allocator)) {
			return {}, false, fmt.tprintf("maps/%s.bsp in %s is not an odinray level: save the scene under another name", stem, data)
		}
		if !copy_into(out_dir, maps, strings.concatenate({stem, ".bsp"}, context.temp_allocator)) {
			return {}, false, fmt.tprintf("could not copy %s.bsp into %s", stem, maps)
		}
		root := filepath.dir(data)
		if game == "q2" {
			// The level's own textures, written beside it by the export.
			dir := levels.asset_dir_for_stem(stem)
			from, _ := filepath.join({out_dir, "textures", dir}, context.temp_allocator)
			to, _ := filepath.join({data, "textures", dir}, context.temp_allocator)
			if entries, err := os.read_all_directory_by_path(from, context.temp_allocator); err == nil {
				for e in entries do if strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".wal") {
					if !copy_into(from, to, e.name) do return {}, false, fmt.tprintf("could not copy %s into %s", e.name, to)
				}
			}
			append(&args, "+set", "basedir", root, "+map", stem)
		} else {
			append(&args, "-basedir", root, "+map", stem)
		}
		return {copied_to = maps, args = args[:]}, true, ""
	}
	return {}, false, fmt.tprintf("unknown game %s", game)
}

@(private = "file")
copy_into :: proc(from_dir, to_dir, name: string) -> bool {
	from, _ := filepath.join({from_dir, name}, context.temp_allocator)
	to, _ := filepath.join({to_dir, name}, context.temp_allocator)
	if os.make_directory_all(to_dir) != nil && !os.is_dir(to_dir) do return false
	return os.copy_file(to, from) == nil
}
