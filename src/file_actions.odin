// SPDX-License-Identifier: GPL-2.0-or-later
// File-menu and dialog decisions, kept apart from the window so they can be tested with fake
// dialog results. The main loop owns the actual buffers, scene and history.
package main

import "core:strings"
import "src:games/quake3"
import "src:games/quake2"
import "src:games/quake"

File_Action :: enum { None, New, Open, Save, Save_As, Import, Sounds, Colours, Level }   // Level: level_to_open

// Which platform dialog a queued result belongs to. The platform reports only the broad kind,
// so the main loop remembers what it asked for.
Dialog_Request :: enum {
	None,
	Open_Scene,
	Save_Scene,
	Save_As_Scene,
	Import_Model,
	Game_File, Core_File,
	Game_Folder,
	Core_Folder,     // for core_asking
	Engine_Path,
	Tile_Sheet,
	Material_Picture,
	Sky_Picture,
	Find_Picture,    // where the picture picked in the Pictures box is now
	Export_Folder,   // for export_folder_asking
	Library_Folder,
	Library_Source,  // where a missing library file is now
}

// What to do after a save succeeds, when the save started from an unsaved-changes prompt.
After_Save :: enum { None, Quit, New, Open, Level }

File_Outcome_Kind :: enum {
	None,
	Cancelled,
	New_Scene,
	Open_Level,
	Load_Scene,
	Save_To,
	Import_Model,
	Set_Game_Folder,
	Set_Core_Folder,
	Set_Engine_Path,
	Set_Tile_Sheet,
	Set_Material_Picture,
	Set_Sky_Picture,
	Set_Found_Picture,
	Set_Export_Folder,
	Add_Library_Folder,
	Set_Library_Source,
	Toggle_Sounds,
	Next_Palette,   // File > Colours: the next panel palette
	Path_Too_Long,  // the picked path does not fit: refused, never cut short
}

File_Outcome :: struct {
	kind: File_Outcome_Kind,
	path: string,
}

// What a File action wants right now: either a confirmation prompt, an immediate action, or a
// native dialog to open.
File_Plan :: struct {
	immediate:    File_Outcome,
	dialog:       Dialog_Request,
	default_name: string,
	needs_confirm: bool,
}

FILE_IMPORT_PATTERNS :: [12]string{"obj", "gltf", "glb", "md3", "md2", "mdl", "sculta", "bsp", "map", "t3d", "unr", "ut2"}

// True when path ends with suffix, ignoring ASCII case.
path_has_suffix_ci :: proc(path, suffix: string) -> bool {
	if len(suffix) > len(path) do return false
	start := len(path) - len(suffix)
	for i in 0 ..< len(suffix) {
		a, b := path[start + i], suffix[i]
		if a >= 'A' && a <= 'Z' do a += 32
		if b >= 'A' && b <= 'Z' do b += 32
		if a != b do return false
	}
	return true
}

// Copy path into buf, adding ".odinray" when it has no scene suffix. Returns the copied slice
// and its length; buf is left with a NUL terminator when there is room.
ensure_scene_suffix :: proc(path: string, buf: []u8) -> (string, int) {
	if len(buf) == 0 do return "", 0
	need_suffix := !path_has_suffix_ci(path, ".odinray")
	room := len(buf) - 1 if need_suffix else len(buf) - 1
	n := min(len(path), room - 8 if need_suffix else room)
	if n < 0 do n = 0
	for i in 0 ..< n do buf[i] = path[i]
	if need_suffix {
		suffix := ".odinray"
		for i in 0 ..< len(suffix) {
			if n >= len(buf) - 1 do break
			buf[n] = suffix[i]
			n += 1
		}
	}
	if n < len(buf) do buf[n] = 0
	return string(buf[:n]), n
}

// The name a Save as dialog starts with: the current file's base name, or "untitled.odinray"
// for a scene that has never been saved. Always ends in .odinray.
save_dialog_default :: proc(current_path: string, buf: []u8) -> string {
	if len(buf) == 0 do return ""
	name := current_path
	if name != "" {
		// Keep only the base name, after the last slash of either kind.
		start := 0
		for i in 0 ..< len(name) {
			if name[i] == '/' || name[i] == '\\' do start = i + 1
		}
		name = name[start:]
		if name == "" do name = "untitled.odinray"
	} else {
		name = "untitled.odinray"
	}
	out, _ := ensure_scene_suffix(name, buf)
	return out
}

// Decide what a File action does given the current save path and whether there are unsaved
// changes. A dirty New/Open returns needs_confirm; the caller asks, then calls again with dirty
// false if the user chooses to discard.
plan_file_action :: proc(action: File_Action, current_path: string, dirty: bool, buf: []u8) -> File_Plan {
	plan: File_Plan
	switch action {
	case .None:
	case .New:
		if dirty {
			plan.needs_confirm = true
		} else {
			plan.immediate = File_Outcome{kind = .New_Scene}
		}
	case .Open:
		if dirty {
			plan.needs_confirm = true
		} else {
			plan.dialog = .Open_Scene
		}
	case .Level:
		if dirty do plan.needs_confirm = true
		else do plan.immediate = File_Outcome{kind = .Open_Level}
	case .Save:
		if current_path != "" {
			plan.immediate = File_Outcome{kind = .Save_To, path = current_path}
		} else {
			plan.dialog = .Save_Scene
			plan.default_name = "untitled.odinray"
		}
	case .Save_As:
		plan.dialog = .Save_As_Scene
		plan.default_name = save_dialog_default(current_path, buf)
	case .Import:
		plan.dialog = .Import_Model
	case .Sounds:
		plan.immediate = File_Outcome{kind = .Toggle_Sounds}
	case .Colours:
		plan.immediate = File_Outcome{kind = .Next_Palette}
	}
	return plan
}

// Turn a finished platform dialog (or a cancel) into what the editor should do. Save paths are
// normalized by adding .odinray when missing into buf.
apply_file_dialog :: proc(request: Dialog_Request, path: string, cancelled: bool, buf: []u8) -> File_Outcome {
	if cancelled || path == "" do return File_Outcome{kind = .Cancelled}
	if len(path) > len(buf) - len(".odinray") - 1 do return File_Outcome{kind = .Path_Too_Long, path = path}
	switch request {
	case .None:
		return File_Outcome{kind = .Cancelled}
	case .Open_Scene:
		return File_Outcome{kind = .Load_Scene, path = path}
	case .Save_Scene, .Save_As_Scene:
		out, _ := ensure_scene_suffix(path, buf)
		return File_Outcome{kind = .Save_To, path = out}
	case .Import_Model:
		return File_Outcome{kind = .Import_Model, path = path}
	case .Game_Folder, .Game_File:
		return File_Outcome{kind = .Set_Game_Folder, path = path}
	case .Core_Folder, .Core_File:
		return File_Outcome{kind = .Set_Core_Folder, path = path}
	case .Engine_Path:
		return File_Outcome{kind = .Set_Engine_Path, path = path}
	case .Tile_Sheet:
		return File_Outcome{kind = .Set_Tile_Sheet, path = path}
	case .Material_Picture:
		return File_Outcome{kind = .Set_Material_Picture, path = path}
	case .Sky_Picture:
		return File_Outcome{kind = .Set_Sky_Picture, path = path}
	case .Find_Picture:
		return File_Outcome{kind = .Set_Found_Picture, path = path}
	case .Export_Folder:
		return File_Outcome{kind = .Set_Export_Folder, path = path}
	case .Library_Folder:
		return File_Outcome{kind = .Add_Library_Folder, path = path}
	case .Library_Source:
		return File_Outcome{kind = .Set_Library_Source, path = path}
	}
	return File_Outcome{kind = .Cancelled}
}

// Why the game folder will not give the picked game its colours, or "" when it will (or the
// game needs no folder): a short line for the drawer and a full one for its tooltip. Without
// the game's palette the level's textures come out grey. Reads the folder: call it when the
// game or folder changes, not every frame.
game_folder_hint :: proc(game: int, folder: string) -> (short, full: string) {
	switch game {
	case GAME_Q1:
		if folder == "" do return "Needs the Quake folder", "Choose the Quake folder (Folder...): without its palette the textures are grey"
		if _, ok := quake.read_quake_palette(folder); !ok do return "No Quake data here", "This folder has no Quake data (id1/pak0.pak): the textures will be grey"
	case GAME_Q2:
		if folder == "" do return "Needs Quake II folder", "Choose the Quake II folder (Folder...): without its palette the textures are grey"
		if _, ok := quake2.read_quake2_palette(folder); !ok do return "No Quake II data here", "This folder has no Quake II data (baseq2/pak0.pak): the textures will be grey"
	}
	return "", ""
}

// The game code used by level export from the picker index.
GAME_Q1 :: 0
GAME_Q2 :: 1
GAME_Q3 :: 2
GAME_OA :: 3
GAME_UT99 :: 4     // Unreal Tournament and UT2004: a .t3d map to import in UnrealEd, and a .unr or .ut2 to play
GAME_UT2004 :: 5
GAME_BOXER :: 6

model_game :: proc(index: int) -> quake3.Game {
	if index == GAME_BOXER do return .Boxer
	if index == GAME_OA do return .OpenArena
	return .Quake3
}

GAME_NAMES := [7]string{"Quake", "Quake II", "Quake III Arena", "OpenArena", "UT99", "UT2004", quake3.BOXER.name}   // UT99: Unreal Tournament

game_is_unreal :: proc(index: int) -> bool { return index == GAME_UT99 || index == GAME_UT2004 }

// How the picked game shows glass, for the viewport's game look: each game keeps its own rule.
game_glass_opacity :: proc(index: int) -> proc(transmission: f32) -> f32 {
	switch index {
	case GAME_Q2:          return quake2.q2_glass_opacity
	case GAME_BOXER, GAME_Q3, GAME_OA, GAME_UT99, GAME_UT2004: return quake3.q3_glass_opacity
	}
	return quake.q1_glass_opacity
}

game_code_for_index :: proc(index: int) -> string {
	switch index {
	case GAME_Q2: return "q2"
	case GAME_Q3: return "q3"
	case GAME_OA: return "oa"
	case GAME_BOXER: return quake3.BOXER.code
	case GAME_UT99: return "ut99"
	case GAME_UT2004: return "ut2004"
	}
	return "q1"
}

game_display_name :: proc(game: string) -> string {
	switch game {
	case "q2": return "Quake II"
	case "q3": return "Quake III Arena"
	case "oa": return "OpenArena"
	case quake3.BOXER.code: return quake3.BOXER.name
	case "ut99": return "Unreal Tournament"
	case "ut2004": return "UT2004"
	}
	return "Quake"
}

_ :: strings
