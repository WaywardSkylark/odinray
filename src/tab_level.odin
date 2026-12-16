// SPDX-License-Identifier: GPL-2.0-or-later
// The Level tab: pick a game, choose its palette folder, export off the UI thread and play the
// result with an installed (or chosen) engine.
package main

import "core:path/filepath"
import "src:scene"
import "src:ui"
import "src:panellayout"

level_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: PANEL_X
	W :: PANEL_W - 2 * X

	ui.label(c, X, panellayout.LEVEL_GAME_LABEL_Y, "Game")
	export_game = ui.dropdown(c, 210, X, panellayout.LEVEL_GAME_Y, W, 18, GAME_NAMES[:], export_game)
	ui.tooltip(c, X, panellayout.LEVEL_GAME_Y, W, 18, "Which game format to export this level for")

	ui.label(c, X, panellayout.LEVEL_FOLDER_LABEL_Y, "Game folder")
	folder_w := panellayout.LEVEL_FOLDER_BTN_W
	if ui.button(c, 211, X, panellayout.LEVEL_FOLDER_Y, folder_w, 18, "Folder...") {
		request_file_dialog(.Game_Folder, "")
	}
	ui.tooltip(c, X, panellayout.LEVEL_FOLDER_Y, folder_w, 18, "Choose the game folder (Quake id1, Quake II baseq2); Q3/OA need none")
	folder_buf: [256]u8
	folder_path := ""
	if game_len > 0 {
		folder_path = string(game_buf[:game_len])
	} else {
		folder_path = "(no folder)"
	}
	row_clip := ui.Rect{X + folder_w + 2, panellayout.LEVEL_FOLDER_Y, W - folder_w - 2, 18}
	ui.label(c, X + folder_w + 4, panellayout.LEVEL_FOLDER_Y + 5, folder_path, game_len == 0, &row_clip)
	path_clip := ui.Rect{X, panellayout.LEVEL_FOLDER_PATH_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_FOLDER_PATH_Y, folder_path, game_len == 0, &path_clip)
	_ = folder_buf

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
		ui.tooltip(c, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Compile this scene to a game level beside the scene file")
	}

	status_buf: [256]u8
	status := export_job_status_text(&export_job, status_buf[:])
	status_clip := ui.Rect{X, panellayout.LEVEL_STATUS_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_STATUS_Y, status, true, &status_clip)
	detail := ""
	job_state := export_job_current_state(&export_job)
	detail_buf: [256]u8
	if job_state == .Done {
		detail = export_job_out_path_copy(&export_job, detail_buf[:])
	} else if job_state == .Failed {
		detail = "Check the game folder and tools/bin"
	}
	detail_clip := ui.Rect{X, panellayout.LEVEL_DETAIL_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_DETAIL_Y, detail, true, &detail_clip)

	half := (W - 2) / 2
	can_play := job_state == .Done
	if ui.button(c, 214, X, panellayout.LEVEL_PLAY_Y, half, panellayout.LEVEL_PLAY_H, "Play", nil, can_play) {
		want_play = true
	}
	ui.tooltip(c, X, panellayout.LEVEL_PLAY_Y, half, panellayout.LEVEL_PLAY_H, "Start an installed engine on the exported level")
	engine_x := X + half + 2
	engine_w := W - half - 2
	if ui.button(c, 215, engine_x, panellayout.LEVEL_PLAY_Y, engine_w, panellayout.LEVEL_PLAY_H, "Engine...") {
		request_file_dialog(.Engine_Path, "")
	}
	ui.tooltip(c, engine_x, panellayout.LEVEL_PLAY_Y, engine_w, panellayout.LEVEL_PLAY_H, "Choose the engine executable to play with (kept for this session)")

	engine_label := "(auto engine on PATH or Flatpak)"
	if engine_len > 0 do engine_label = string(engine_buf[:engine_len])
	engine_clip := ui.Rect{X, panellayout.LEVEL_ENGINE_PATH_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_ENGINE_PATH_Y, engine_label, engine_len == 0, &engine_clip)

	play_clip := ui.Rect{X, panellayout.LEVEL_PLAY_MESSAGE_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_PLAY_MESSAGE_Y, level_play_status, true, &play_clip)

	_ = s
	_ = history
	_ = n
	return selected
}
