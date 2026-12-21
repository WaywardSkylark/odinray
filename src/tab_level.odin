// SPDX-License-Identifier: GPL-2.0-or-later
// The Level tab: pick a game, choose its palette folder, export off the UI thread and play the
// result with an installed (or chosen) engine.
package main

import "core:path/filepath"
import "src:scene"
import "src:ui"
import "src:panellayout"

// Whether the selected node is a plain shape that can carry a game surface: any Shape other
// than an imported mesh model.
level_surface_shape :: proc(n: ^scene.Node) -> bool {
	if n == nil do return false
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return false
	_, is_mesh := shape.(scene.Mesh_Ref)
	return !is_mesh
}

level_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y

	ui.label(c, X, panellayout.LEVEL_GAME_LABEL_Y, "Game")
	// The game and Light with odinray are saved with the scene; changing them is one undo step.
	level := s.level
	// Under the game: preview glass as that game shows it, or with the full look.
	// Under it, Game light: an imported level in its own baked light. One of the two at a time.
	GAME_X :: panellayout.LEVEL_GAME_LABEL_W
	mode := s.render_mode
	if game_look := ui.toggle(c, 217, X, panellayout.LEVEL_LOOK_Y, W, 18, "Game look", mode == .Game); game_look != (mode == .Game) {
		mode = .Game if game_look else .Artistic
	}
	ui.tooltip(c, X, panellayout.LEVEL_LOOK_Y, W, 18, "Show glass as this game can (flat see-through, or solid in Quake); off: real bending glass")
	if game_light := ui.toggle(c, 218, X, panellayout.LEVEL_LIGHT_Y, W, 18, "Game light", mode == .Game_Light); game_light != (mode == .Game_Light) {
		mode = .Game_Light if game_light else .Artistic
	}
	ui.tooltip(c, X, panellayout.LEVEL_LIGHT_Y, W, 18, "Show imported levels in the light baked into them, as the game draws it (no sun or lamps); others as usual")
	scene.set_render_mode(s, history, mode)
	// Drawn after Game look, so its list opens over it.
	level.game = ui.dropdown(c, 210, X + GAME_X, panellayout.LEVEL_GAME_Y, W - GAME_X, 18, GAME_NAMES[:], level.game)
	ui.tooltip(c, X + GAME_X, panellayout.LEVEL_GAME_Y, W - GAME_X, 18, "Which game to export this level for; UT99 is Unreal Tournament; UT99 gives a .unr map to play and a .t3d for UnrealEd, UT2004 a .t3d")

	// The game folder: the button, and beside it the folder chosen.
	folder_w := panellayout.LEVEL_FOLDER_BTN_W
	if ui.button(c, 211, X, panellayout.LEVEL_FOLDER_Y, folder_w, 18, "Folder...") {
		request_file_dialog(.Game_Folder, "")
	}
	ui.tooltip(c, X, panellayout.LEVEL_FOLDER_Y, folder_w, 18, "Choose the game folder (Quake id1, Quake II baseq2); Q3/OA need none")
	folder_path := ""
	if game_len > 0 {
		folder_path = string(game_buf[:game_len])
	} else {
		folder_path = "(no folder)"
	}
	path_x := X + folder_w + 4
	path_w := W - folder_w - 4
	path_clip := ui.Rect{path_x, panellayout.LEVEL_FOLDER_PATH_Y, path_w, ui.GLYPH_H}
	ui.label(c, path_x, panellayout.LEVEL_FOLDER_PATH_Y, ui.path_end(folder_path, path_w), game_len == 0, &path_clip)

	// Quake III Arena and OpenArena can have their lightmaps lit by odinray's own raytracer.
	q3_family := level.game == GAME_Q3 || level.game == GAME_OA
	if q3_family {
		level.bake = ui.toggle(c, 216, X, panellayout.LEVEL_BAKE_Y, W, panellayout.LEVEL_BAKE_H, "Light with odinray", level.bake)
		ui.tooltip(c, X, panellayout.LEVEL_BAKE_Y, W, panellayout.LEVEL_BAKE_H, "Light the level with odinray's raytracer (sun, sky, glow, bounce) instead of q3map2; slower")
	}

	scene.set_level_settings(s, history, level)

	// Export or Cancel: one button in the same row so the window never freezes.
	if export_job_running(&export_job) {
		if ui.button(c, 213, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Cancel") {
			want_export_cancel = true
		}
		ui.tooltip(c, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Stop after the current tool finishes")
	} else {
		if ui.button(c, 212, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Export level") {
			want_export = true
		}
		tip := "Write this scene as a .t3d map beside the scene file (open it in UnrealEd with File > Import); UT99 also gets a .unr map to play" if game_is_unreal(level.game) else "Compile this scene to a game level beside the scene file"
		ui.tooltip(c, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, tip)
	}
	export_folder_line(c, .Level, X, panellayout.EXPORT_FOLDER_Y, W, game_display_name(game_code_for_index(level.game)))

	status_buf: [256]u8
	status := export_job_status_text(&export_job, status_buf[:])
	status_clip := ui.Rect{X, panellayout.LEVEL_STATUS_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_STATUS_Y, status, true, &status_clip)
	detail := ""
	job_state := export_job_current_state(&export_job)
	detail_buf: [256]u8
	if job_state == .Done {
		detail = export_job_message_copy(&export_job, detail_buf[:])
		if detail == "" do detail = ui.path_end(filepath.dir(export_job_out_path_copy(&export_job, detail_buf[:])), W)
	} else if job_state == .Failed {
		detail = "(see the line below)"
	}
	hint_full := ""
	if detail == "" && job_state != .Running do detail, hint_full = level_folder_hint(level.game, string(game_buf[:game_len]))
	detail_clip := ui.Rect{X, panellayout.LEVEL_DETAIL_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_DETAIL_Y, detail, true, &detail_clip)
	if hint_full != "" do ui.tooltip(c, X, panellayout.LEVEL_DETAIL_Y, W, ui.GLYPH_H, hint_full)

	// Game surface for the selected plain shape; models and marker nodes have none.
	if level_surface_shape(n) {
		ui.label(c, X, panellayout.LEVEL_SURFACE_LABEL_Y, panellayout.LEVEL_SURFACE_LABEL)
		surface_x := X + panellayout.LEVEL_SURFACE_LABEL_W
		surface_w := W - panellayout.LEVEL_SURFACE_LABEL_W
		current := int(n.game_surface)
		choice := ui.dropdown(c, 254, surface_x, panellayout.LEVEL_SURFACE_Y, surface_w,
			panellayout.LEVEL_SURFACE_H, scene.GAME_SURFACE_NAMES[:], current)
		if choice != current {
			scene.set_game_surface(s, history, selected, scene.Game_Surface(choice))
		}
		ui.tooltip(c, X, panellayout.LEVEL_SURFACE_Y, W, panellayout.LEVEL_SURFACE_H,
			"Game surface for this shape in exported levels: solid, no collision, ladder, water or slick. Each game exports what it has.")
	} else {
		surface_clip := ui.Rect{X, panellayout.LEVEL_SURFACE_LABEL_Y, W, ui.GLYPH_H}
		ui.label(c, X, panellayout.LEVEL_SURFACE_LABEL_Y, "Surface: select a shape", true, &surface_clip)
	}

	half := (W - 2) / 2
	can_play := job_state == .Done && !game_is_unreal(level.game)
	if ui.button(c, 214, X, panellayout.LEVEL_PLAY_Y, half, panellayout.LEVEL_PLAY_H, "Play", nil, can_play) {
		want_play = true
	}
	play_tip := "An Unreal map is built and played from UnrealEd" if game_is_unreal(level.game) else "Start an installed engine on the exported level"
	ui.tooltip(c, X, panellayout.LEVEL_PLAY_Y, half, panellayout.LEVEL_PLAY_H, play_tip)
	engine_x := X + half + 2
	engine_w := W - half - 2
	if ui.button(c, 215, engine_x, panellayout.LEVEL_PLAY_Y, engine_w, panellayout.LEVEL_PLAY_H, "Engine...") {
		request_file_dialog(.Engine_Path, "")
	}
	ui.tooltip(c, engine_x, panellayout.LEVEL_PLAY_Y, engine_w, panellayout.LEVEL_PLAY_H, "Choose the engine executable to play with (remembered on this computer)")

	engine_label := "(found automatically)"
	if engine_len > 0 do engine_label = string(engine_buf[:engine_len])
	engine_clip := ui.Rect{X, panellayout.LEVEL_ENGINE_PATH_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_ENGINE_PATH_Y, ui.path_end(engine_label, W), engine_len == 0, &engine_clip)

	play_clip := ui.Rect{X, panellayout.LEVEL_PLAY_MESSAGE_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_PLAY_MESSAGE_Y, level_play_status, true, &play_clip)

	return selected
}

// game_folder_hint, worked out again only when the game or the folder changes.
@(private = "file")
level_folder_hint :: proc(game: int, folder: string) -> (short, full: string) {
	@(static) seen_game := -1
	@(static) seen_folder: [PATH_CAP]u8
	@(static) seen_len := 0
	@(static) hint, hint_full := "", ""
	if game != seen_game || folder != string(seen_folder[:seen_len]) {
		seen_game = game
		seen_len = copy(seen_folder[:], folder)
		hint, hint_full = game_folder_hint(game, folder)
	}
	return hint, hint_full
}
