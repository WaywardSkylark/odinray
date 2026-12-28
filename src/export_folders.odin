// SPDX-License-Identifier: GPL-2.0-or-later
// Where exports go. Two settings, kept in odinray's settings file (not the scene): the Pictures
// folder for rendered pictures, and the odinray folder for everything else, laid out inside it:
// Games/<game>/Maps (levels), Games/<game>/Models (player models) and Models (OBJ). Unset, an
// export goes beside the scene file, as it always did. Folders inside are made on first export.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "src:sound"
import "src:ui"

Export_Kind :: enum { Level, Player, Model, Picture }
Export_Folder :: enum { Pictures, Odinray }   // the order of sound.EXPORT_FOLDER_KEYS

EXPORT_FOLDER_NAMES := [Export_Folder]string{.Pictures = "Pictures", .Odinray = "odinray folder"}
EXPORT_LINE_ID :: 311   // 311 ..< 315: the folder line under each kind's export button
EXPORT_LINE_H :: 14

export_folder_bufs: [Export_Folder][PATH_CAP]u8
export_folder_lens: [Export_Folder]int
export_folder_asking: Export_Folder   // which setting the open folder dialog is for

export_folder :: proc(f: Export_Folder) -> string {
	return string(export_folder_bufs[f][:export_folder_lens[f]])
}

// Choose (or with "" clear) a folder, and remember it in the settings file when there is one.
set_export_folder :: proc(f: Export_Folder, path: string) -> (remembered: bool) {
	export_folder_lens[f] = copy(export_folder_bufs[f][:], path)
	if folds_settings_path == "" do return false   // set only for the real window, never in tests
	settings, ok := sound.read_settings(folds_settings_path)
	if !ok do return false   // a file that can't be read is not written over with defaults
	sound.set_settings_export_folder(&settings, int(f), path)
	return sound.save_settings(folds_settings_path, settings)
}

// The game a player model is for: OpenArena when that is the Level drawer's game, else Quake III Arena.
player_game :: proc(level_game: int) -> string {
	if level_game == GAME_BOXER do return GAME_NAMES[level_game]
	return "OpenArena" if level_game == GAME_OA else "Quake III Arena"
}

// The folder an export of this kind writes into. With no folder set: the scene file's folder
// ("" for a scene not saved yet: the current folder). With one: its place inside, made when
// create is set. A chosen folder that is gone is an error, never a quiet fall back elsewhere.
// game names the game's folder for levels and player models.
export_dir :: proc(kind: Export_Kind, game := "", create := true) -> (dir: string, ok: bool, message: string) {
	setting := Export_Folder.Pictures if kind == .Picture else .Odinray
	root := export_folder(setting)
	if root == "" {
		scene_path := string(path_buf[:path_len])
		return filepath.dir(scene_path) if scene_path != "" else "", true, ""
	}
	if !os.is_dir(root) {
		return "", false, fmt.tprintf("the %s %s is missing: choose another, or clear it to go back to beside the scene", EXPORT_FOLDER_NAMES[setting], root)
	}
	parts: []string
	switch kind {
	case .Picture: parts = {root}
	case .Model:   parts = {root, "Models"}
	case .Level:   parts = {root, "Games", game, "Maps"}
	case .Player:  parts = {root, "Games", game, "Models"}
	}
	dir, _ = filepath.join(parts, context.temp_allocator)
	if create && !os.is_dir(dir) {
		if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) {
			return "", false, fmt.tprintf("could not make the folder %s", dir)
		}
	}
	return dir, true, ""
}

// name inside the kind's folder, making the folder when needed.
export_path :: proc(kind: Export_Kind, name: string, game := "") -> (path: string, ok: bool, message: string) {
	dir, dir_ok, why := export_dir(kind, game)
	if !dir_ok do return "", false, why
	if dir == "" do return name, true, ""
	joined, _ := filepath.join({dir, name}, context.temp_allocator)
	return joined, true, ""
}

// Where F12 saves its next picture: odinray-NNN.png with the next number that has no file yet,
// so a picture is never saved over one.
next_picture_path :: proc(shots: ^int) -> (path: string, ok: bool, message: string) {
	for {
		shots^ += 1
		path, ok, message = export_path(.Picture, fmt.tprintf("odinray-%03d.png", shots^))
		if !ok || !os.exists(path) do return
	}
}

// The line under an export button: the folder it writes to (shortened in the middle, whole in
// the tip). A click opens the settings at the folders.
export_folder_line :: proc(c: ^ui.Context, kind: Export_Kind, x, y, w: int, game := "") {
	dir, ok, why := export_dir(kind, game, create = false)
	text, tip: string
	switch {
	case !ok:     text, tip = "To: folder missing", why
	case export_folder(.Pictures if kind == .Picture else .Odinray) == "":
		text, tip = "To: beside the scene", "Saved beside the scene file. Click to choose export folders."
	case:         text, tip = fmt.tprintf("To: %s", middle_cut(dir, w - 4 - 4 * ui.GLYPH_W)), fmt.tprintf("Saved in %s. Click to choose export folders.", dir)
	}
	if ui.button(c, EXPORT_LINE_ID + int(kind), x, y, w, EXPORT_LINE_H, text) do settings_open_at(.Files)
	ui.tooltip(c, x, y, w, EXPORT_LINE_H, tip)
}

// text cut in the middle with "..." so it fits w pixels; its start and end stay readable.
middle_cut :: proc(text: string, w: int) -> string {
	if ui.text_width(text) <= w do return text
	keep := max(w / ui.GLYPH_W - 3, 2)
	head := min(keep / 2, len(text))
	tail := min(keep - head, len(text) - head)
	for head > 0 && text[head] & 0xC0 == 0x80 do head -= 1   // not inside a UTF-8 letter
	start := len(text) - tail
	for start < len(text) && text[start] & 0xC0 == 0x80 do start += 1
	return fmt.tprintf("%s...%s", text[:head], text[start:])
}
