// SPDX-License-Identifier: GPL-2.0-or-later
// Every setting of the program itself: what it is called, what it does, where it is read and
// changed, and what it is when nobody has touched it. settings_page.odin draws this list and knows
// nothing else about them, so a new setting is one more entry here. What belongs to the scene is
// not here: it is in the drawers, and saved with the scene.
package main

import "core:fmt"
import "core:strings"
import "src:games"
import "src:games/quake"
import "src:sound"
import "src:trace"
import "src:ui"

Setting_Group :: enum { Display, View, Files, Library, Games, Autosave, Speed }
SETTING_GROUP_NAMES := [Setting_Group]string{
	.Display  = "Display and render",
	.View     = "View and controls",
	.Files    = "Files and export folders",
	.Library  = "Library folders",
	.Games    = "Games and compilers",
	.Autosave = "Autosave",
	.Speed    = "Speed",
}

// One of three kinds. A choice has get and set: with `choices` a list to pick from, without them on
// or off. A path has `path`, choose and clear, for each of its `places`. A fact has only `path`.
Setting :: struct {
	name, help: string,
	group:      Setting_Group,
	choices:    []string,
	get:        proc() -> int,
	set:        proc(to: int),
	standard:   int,                   // what get gives by default
	places:     int,                   // how many paths it holds; 0 is one
	place_name: proc(at: int) -> string,   // what each is called; without it they are numbered
	path:       proc(at: int) -> string,
	game_file:  proc(at: int, click: bool) -> bool,
	choose:     proc(at: int),         // opens the file dialog
	clear:      proc(at: int),
	empty:      string,                // shown when there is no path
	offer:      proc(at: int) -> string,   // a path found for it, "" for none; nothing takes it but `take`
	take:       proc(at: int),
}

SETTINGS := [?]Setting{
	{name = "Look", help = "Panel colours, buttons and spacing.", group = .Display,
		choices = ui.PALETTE_NAMES[:], get = proc() -> int { return ui.current_palette() }, set = set_palette_choice},
	{name = "Render quality", help = "Draft is quick and blocky, Fine is slow and clean.", group = .Display,
		choices = {"Draft", "Normal", "Fine"}, standard = int(trace.Quality.Normal), get = proc() -> int { return int(quality) }, set = set_render_quality},
	{name = "Render size", help = "How big Render! makes the picture. Bigger is slower.", group = .Display,
		choices = {"Same as view", "2x the view", "4x the view", "1280 x 720", "1920 x 1080", "3840 x 2160"},
		get = proc() -> int { return int(render_size) }, set = set_render_size},

	{name = "Tool drawer", help = "The panel at the right with the chosen tool in it.", group = .View, standard = 1,
		get = proc() -> int { return int(drawer_open) }, set = proc(to: int) { set_folds(to != 0, tray_open, shelf_open) }},
	{name = "Tray", help = "The strip at the bottom: ready shapes and the helper.", group = .View, standard = 1,
		get = proc() -> int { return int(tray_open) }, set = proc(to: int) { set_folds(drawer_open, to != 0, shelf_open) }},
	{name = "Things shelf", help = "The list at the left of all that is in the scene.", group = .View, standard = 1,
		get = proc() -> int { return int(shelf_open) }, set = proc(to: int) { set_folds(drawer_open, tray_open, to != 0) }},
	{name = "Things as a tree", help = "Each thing's material and pictures, under it.", group = .View,
		get = proc() -> int { return int(shelf_tree) }, set = proc(to: int) { set_shelf_tree(to != 0) }},
	{name = "Sounds", help = "Clicks, chimes and the sound of a mistake.", group = .View, standard = 1,
		get = proc() -> int { return int(sound.is_enabled()) },
		set = proc(to: int) { if sound.is_enabled() != (to != 0) do toggle_sounds_setting(folds_settings_path) }},

	{name = "Pictures folder", help = "Where F12 and Save picture put pictures.", group = .Files, empty = "beside the scene file",
		path = proc(at: int) -> string { return export_folder(.Pictures) },
		choose = proc(at: int) { choose_export_folder(.Pictures) }, clear = proc(at: int) { set_export_folder(.Pictures, "") }},
	{name = "odinray folder", help = "Where exports go, sorted by game. The library too.", group = .Files, empty = "beside the scene file",
		path = proc(at: int) -> string { return export_folder(.Odinray) },
		choose = proc(at: int) { choose_export_folder(.Odinray) }, clear = proc(at: int) { set_export_folder(.Odinray, "") }},

	{name = "Library folder", help = "Models, pictures and scenes for Add > Library.", group = .Library, empty = "none",
		places = sound.LIBRARY_FOLDERS_MAX, path = proc(at: int) -> string { return library_folder(at + 1) },
		choose = proc(at: int) {
			library_asking = at + 1
			request_file_dialog(.Library_Folder, "")
		},
		clear = proc(at: int) { set_library_folder("", at + 1) }},

	{name = "Game folder", help = "For the Level drawer: the game's colours and pictures.", group = .Games, empty = "none",
		path = proc(at: int) -> string { return string(game_buf[:game_len]) },
		choose = proc(at: int) { request_file_dialog(.Game_Folder, "") },
		game_file = proc(at: int, click: bool) -> bool {
			if click do request_file_dialog(.Game_File, "")
			return true
		},
		clear = proc(at: int) {
			game_len = 0
			save_level_paths_to(folds_settings_path, "", string(engine_buf[:engine_len]))
			settings := sound.load_settings(folds_settings_path)
			set_game_folders(&settings, "")
		}},
	{name = "Each game", help = "Its pictures and models show in Add > Library.", group = .Games, empty = "the game folder above, if it is this game's",
		places = len(games.CORES), place_name = proc(at: int) -> string { return games.CORES[at].name },
		path = proc(at: int) -> string { return games.own_folder(at) },
		choose = proc(at: int) {
			core_asking = at
			request_file_dialog(.Core_Folder, "")
		},
		game_file = proc(at: int, click: bool) -> bool {
			if games.CORES[at].code != "boxer" do return false
			if click {
				core_asking = at
				request_file_dialog(.Core_File, "")
			}
			return true
		},
		clear = proc(at: int) { set_core_folder(at, "") },
		offer = games.offer, take = proc(at: int) { take_found_game(at) }},
	{name = "Game engine", help = "The program Play starts an exported level with.", group = .Games, empty = "found by itself",
		path = proc(at: int) -> string { return string(engine_buf[:engine_len]) },
		choose = proc(at: int) { request_file_dialog(.Engine_Path, "") },
		clear = proc(at: int) {
			engine_len = 0
			save_level_paths_to(folds_settings_path, string(game_buf[:game_len]), "")
		}},
	{name = "Level compilers", help = "The tools in tools/bin that build Quake levels.", group = .Games, empty = "not found",
		path = proc(at: int) -> string { return string(compilers_buf[:compilers_len]) }},

	{name = "Autosave", help = "Keeps a copy of unsaved work, in case of a crash.", group = .Autosave,
		choices = {"Off", "Every minute", "Every 5 min", "Every 10 min"}, standard = 2, get = autosave_choice, set = set_autosave_choice},

	{name = "Speed box", help = "Shows how long the picture takes to draw (F3).", group = .Speed,
		get = proc() -> int { return int(show_speed) }, set = proc(to: int) { set_show_speed(to != 0) }},
}

core_asking:    int   // the game in games.CORES the open folder dialog is for
library_asking: int   // the place in the library the open folder dialog is for; 0: a free one

// Where the level compilers were when the page was opened: looking for them reads the disk.
compilers_buf: [PATH_CAP]u8
compilers_len: int

settings_look_up :: proc() {
	compilers_len = copy(compilers_buf[:], quake.find_tools_bin())
	find_games()
}

look_for_games: bool   // only the real window does: what is on the computer must not change a test

// Look for games in the usual places, on a thread.
find_games :: proc() { if look_for_games do games.find_start() }

// Set the folder found for a game as its own. What to say about it is temp memory.
take_found_game :: proc(at: int) -> (message: string, ok: bool) {
	folder := strings.clone(games.offer(at), context.temp_allocator)
	if folder == "" do return
	kept := set_core_folder(at, folder)
	if why := games.trouble(at); why != "" do return why, false
	return fmt.tprintf("%s: %s%s", games.CORES[at].name, folder, "" if kept else " (not remembered: could not save the settings file)"), true
}

// Whether a setting (for a path, one of its places) is not what it is by default.
setting_changed :: proc(s: Setting, at := 0) -> bool {
	if s.get != nil do return s.get() != s.standard
	return s.clear != nil && s.path(at) != ""
}

setting_reset :: proc(s: Setting, at := 0) {
	if s.set != nil do s.set(s.standard)
	else if s.clear != nil do s.clear(at)
}

// What it is by default, in words.
setting_standard_text :: proc(s: Setting) -> string {
	if s.get == nil do return s.empty
	if s.choices != nil do return s.choices[s.standard]
	return "on" if s.standard != 0 else "off"
}

setting_name :: proc(s: Setting, at: int) -> string {
	if s.place_name != nil do return s.place_name(at)
	return s.name if s.places <= 1 else fmt.tprintf("%s %d", s.name, at + 1)
}

// Change one thing in the settings file, leaving the rest as it is. Not remembered when there is
// no file (as in tests), or when it can't be read: defaults are never written over it.
settings_remember :: proc(change: proc(s: ^sound.Settings)) -> bool {
	if folds_settings_path == "" do return false
	settings, ok := sound.read_settings(folds_settings_path)
	if !ok do return false
	change(&settings)
	return sound.save_settings(folds_settings_path, settings)
}

set_palette_choice :: proc(to: int) {
	ui.set_palette(to)
	save_palette_setting(folds_settings_path, ui.PALETTE_KEYS[to])
}

set_render_quality :: proc(to: int) {
	if trace.Quality(to) == quality do return
	quality = trace.Quality(to)
	settings_remember(proc(s: ^sound.Settings) { s.render_quality = int(quality) })
}

set_render_size :: proc(to: int) {
	if Render_Size(to) == render_size do return
	render_size = Render_Size(to)
	settings_remember(proc(s: ^sound.Settings) { s.render_size = int(render_size) })
}

autosave_minutes: int = 5   // how often unsaved work is copied; 0 is off

AUTOSAVE_CHOICES := [4]int{0, 1, 5, 10}

autosave_choice :: proc() -> int {
	for m, i in AUTOSAVE_CHOICES do if m == autosave_minutes do return i
	return 0
}

set_autosave_choice :: proc(to: int) {
	autosave_minutes = AUTOSAVE_CHOICES[to]
	settings_remember(proc(s: ^sound.Settings) { s.autosave_minutes = autosave_minutes })
}

choose_export_folder :: proc(f: Export_Folder) {
	export_folder_asking = f
	request_file_dialog(.Export_Folder, "")
}
