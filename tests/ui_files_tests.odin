// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the beginner file flows (dialog results, paths), the export job states and
// cancel with a fake runner, and the seven-tab panel layout. No window, display or game data.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:ui"

@(test)
file_actions_new_open_save_and_import_plans :: proc(t: ^testing.T) {
	buf: [200]u8
	room := test_temp_path(t, "room.odinray")
	other := test_temp_path(t, "other")
	other_scene := strings.concatenate({other, ".odinray"}, context.temp_allocator)
	other_upper := test_temp_path(t, "other.ODINRAY")
	model := test_temp_path(t, "model.obj")
	// New and Open ask first when there are unsaved changes, then act after Discard.
	plan := app.plan_file_action(.New, "", true, buf[:])
	testing.expect(t, plan.needs_confirm, "New with unsaved changes asks before discarding")
	testing.expect(t, plan.immediate.kind == .None, "dirty New does not reset the scene without asking")
	plan = app.plan_file_action(.New, "", false, buf[:])
	testing.expect(t, plan.immediate.kind == .New_Scene, "clean New resets immediately")
	testing.expect(t, !plan.needs_confirm && plan.dialog == .None, "clean New opens no dialog")

	plan = app.plan_file_action(.Open, "", true, buf[:])
	testing.expect(t, plan.needs_confirm, "Open with unsaved changes asks before discarding")
	plan = app.plan_file_action(.Open, "", false, buf[:])
	testing.expect(t, plan.dialog == .Open_Scene, "clean Open requests the open dialog")
	out := app.apply_file_dialog(.Open_Scene, room, false, buf[:])
	testing.expect(t, out.kind == .Load_Scene && out.path == room, "Open result loads the chosen scene")
	out = app.apply_file_dialog(.Open_Scene, room, true, buf[:])
	testing.expect(t, out.kind == .Cancelled, "a cancelled Open changes nothing")

	// Save uses the known path, or asks with untitled.odinray when never saved.
	plan = app.plan_file_action(.Save, "", false, buf[:])
	testing.expect(t, plan.dialog == .Save_Scene, "Save with no path opens a save dialog")
	testing.expect(t, plan.default_name == "untitled.odinray", "empty scene default is untitled.odinray")
	plan = app.plan_file_action(.Save, room, false, buf[:])
	testing.expect(t, plan.immediate.kind == .Save_To && plan.immediate.path == room, "Save with a path writes there directly")
	testing.expect(t, plan.dialog == .None, "known Save opens no dialog")

	// Save as defaults to the current base name and always adds .odinray.
	plan = app.plan_file_action(.Save_As, room, false, buf[:])
	testing.expect(t, plan.dialog == .Save_As_Scene, "Save as opens the save dialog")
	testing.expect(t, plan.default_name == "room.odinray", "Save as default is the current name")
	plan = app.plan_file_action(.Save_As, "", false, buf[:])
	testing.expect(t, plan.default_name == "untitled.odinray", "Save as with no path uses untitled.odinray")
	out = app.apply_file_dialog(.Save_As_Scene, other, false, buf[:])
	testing.expect(t, out.kind == .Save_To && out.path == other_scene, "Save as adds the .odinray suffix")
	out = app.apply_file_dialog(.Save_Scene, other_upper, false, buf[:])
	testing.expect(t, out.path == other_upper, "an existing suffix in any case is kept")
	out = app.apply_file_dialog(.Save_As_Scene, other, true, buf[:])
	testing.expect(t, out.kind == .Cancelled, "a cancelled save changes nothing")

	// Import and folder/engine pickers carry the chosen path.
	plan = app.plan_file_action(.Import, "", false, buf[:])
	testing.expect(t, plan.dialog == .Import_Model, "Import requests an open-file dialog")
	out = app.apply_file_dialog(.Import_Model, model, false, buf[:])
	testing.expect(t, out.kind == .Import_Model && out.path == model, "Import result names the chosen model")
	out = app.apply_file_dialog(.Game_Folder, "/games/quake/id1", false, buf[:])
	testing.expect(t, out.kind == .Set_Game_Folder && out.path == "/games/quake/id1", "folder result sets the game folder")
	out = app.apply_file_dialog(.Engine_Path, "/usr/bin/quakespasm", false, buf[:])
	testing.expect(t, out.kind == .Set_Engine_Path && out.path == "/usr/bin/quakespasm", "engine result sets the engine path")
	out = app.apply_file_dialog(.Import_Model, model, true, buf[:])
	testing.expect(t, out.kind == .Cancelled, "a cancelled Import changes nothing")
}

@(private = "file")
Fake_Export_Mode :: enum { Done, Failed, Cancel }

@(private = "file")
Fake_Export_Data :: struct {
	mode: Fake_Export_Mode,
	late_report_ok: bool,
}

@(private = "file")
fake_export_runner :: proc(job: ^app.Export_Job, data: rawptr) {
	d := cast(^Fake_Export_Data)data
	if !app.export_job_report(job, 1, 3, .Qbsp) do return
	if !app.export_job_report(job, 2, 3, .Vis) do return
	switch d.mode {
	case .Done:
		_ = app.export_job_report(job, 3, 3, .Light)
		app.export_job_complete(job, true, "")
	case .Failed:
		app.export_job_complete(job, false, "qbsp not found in tools/bin")
	case .Cancel:
		app.export_job_request_cancel(job)
		d.late_report_ok = app.export_job_report(job, 3, 3, .Light)
		app.export_job_complete(job, false, "")
	}
}

@(test)
export_job_states_progress_done_failed_and_cancel :: proc(t: ^testing.T) {
	buf: [256]u8
	level := test_temp_path(t, "level.bsp")
	other_level := test_temp_path(t, "other.bsp")
	fake := test_temp_path(t, "fake.bsp")
	st := app.export_job_state_idle()
	testing.expect(t, st.state == .Idle, "a new job starts idle")
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Ready to export", "idle status is plain")

	testing.expect(t, app.export_job_state_start(&st, level), "idle job can start")
	testing.expect(t, st.state == .Running, "started job is running")
	testing.expect(t, !app.export_job_state_start(&st, other_level), "a running job refuses a second start")
	app.export_job_state_progress(&st, 1, 3, .Qbsp)
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Compiling: qbsp 1 of 3", "first step reads qbsp 1 of 3")
	app.export_job_state_progress(&st, 2, 3, .Vis)
	testing.expectf(t, app.export_job_state_text(&st, buf[:]) == "Compiling: vis 2 of 3", "second step reads vis 2 of 3, got %q", app.export_job_state_text(&st, buf[:]))
	app.export_job_state_finish(&st, true, "")
	testing.expect(t, st.state == .Done, "successful finish is done")
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Exported level.bsp", "done status names the output file")
	// an Unreal export leaves a .t3d (and for UT99 a .unr) beside that name, and the status names those
	t3d, unr := test_temp_path(t, "level.t3d"), test_temp_path(t, "level.unr")
	testing.expect(t, os.write_entire_file(t3d, []u8{1}) == nil, "wrote the .t3d")
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Exported level.t3d", "an Unreal export names its .t3d")
	testing.expect(t, os.write_entire_file(unr, []u8{1}) == nil, "wrote the .unr")
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Exported level.unr, .t3d", "a UT99 export names both")
	os.remove(t3d)
	os.remove(unr)

	testing.expect(t, app.export_job_state_start(&st, level), "done job can start again")
	app.export_job_state_progress(&st, 1, 3, .Qbsp)
	app.export_job_state_finish(&st, false, "qbsp failed")
	testing.expect(t, st.state == .Failed, "failed finish is failed")
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Export failed: qbsp failed", "failed status shows the plain error")

	testing.expect(t, app.export_job_state_start(&st, level), "failed job can start again")
	app.export_job_state_progress(&st, 2, 3, .Vis)
	app.export_job_state_request_cancel(&st)
	testing.expect(t, st.state == .Running && st.cancel_requested, "cancel is requested while still running")
	app.export_job_state_finish(&st, false, "", true)
	testing.expect(t, st.state == .Canceled, "finished cancelled job is canceled")
	testing.expect(t, app.export_job_state_text(&st, buf[:]) == "Export canceled", "canceled status is plain")

	// Fake runner drives the real job helpers through done, failed and cancel.
	job: app.Export_Job
	app.export_job_cleanup(&job)
	data := Fake_Export_Data{mode = .Done}
	testing.expect(t, app.export_job_start_fake(&job, fake_export_runner, &data, fake), "fake runner starts")
	testing.expect(t, app.export_job_current_state(&job) == .Done, "fake done transition lands in Done")
	testing.expect(t, app.export_job_status_text(&job, buf[:]) == "Exported fake.bsp", "fake done status names the file")

	data.mode = .Failed
	testing.expect(t, app.export_job_start_fake(&job, fake_export_runner, &data, fake), "fake failed run starts")
	testing.expect(t, app.export_job_current_state(&job) == .Failed, "fake failed transition lands in Failed")
	testing.expect(t, app.export_job_status_text(&job, buf[:]) == "Export failed: qbsp not found in tools/bin", "fake failed status shows error")

	data = Fake_Export_Data{mode = .Cancel}
	testing.expect(t, app.export_job_start_fake(&job, fake_export_runner, &data, fake), "fake cancel run starts")
	testing.expect(t, app.export_job_current_state(&job) == .Canceled, "fake cancel transition lands in Canceled")
	testing.expect(t, !data.late_report_ok, "no further progress is accepted after cancel")
	testing.expect(t, app.export_job_status_text(&job, buf[:]) == "Export canceled", "fake cancel status is plain")
	app.export_job_cleanup(&job)
}

@(test)
panel_tab_order_labels_and_fit_within_360 :: proc(t: ^testing.T) {
	want := [8]string{"Add", "Shape", "Look", "Paint", "Textures", "Rig", "Sky", "Level"}
	testing.expect(t, panellayout.PANEL_TAB_NAMES == want, "tools are Add, Shape, Look, Paint, Textures, Rig, Sky, Level")
	testing.expect(t, panellayout.TAB_ADD == 0 && panellayout.TAB_SHAPE == 1 && panellayout.TAB_LOOK == 2 &&
		panellayout.TAB_PAINT == 3 && panellayout.TAB_TEXTURES == 4 && panellayout.TAB_RIG == 5 && panellayout.TAB_SKY == 6 &&
		panellayout.TAB_LEVEL == 7, "tool indices match the column order")
	tray := panellayout.tray_y(panellayout.MIN_H)
	for name, i in want {
		r := panellayout.tool_rect(i)
		testing.expectf(t, r.x >= 0 && r.x + r.w + ui.SHADOW <= panellayout.TOOL_W, "tool %s fits the column width", name)
		testing.expectf(t, r.y >= panellayout.TOP_H && r.y + r.h + ui.SHADOW <= tray, "tool %s sits between the title bar and the tray", name)
		label := panellayout.PANEL_TAB_LABELS[i]
		testing.expectf(t, r.w - 4 >= ui.text_width(label), "tool %s label (%d px) fits %d px", label, ui.text_width(label), r.w - 4)
		if i > 0 {
			prev := panellayout.tool_rect(i - 1)
			testing.expectf(t, prev.y + prev.h + ui.SHADOW <= r.y, "tool %s clears the one above it", name)
		}
		testing.expectf(t, ui.text_width(panellayout.PANEL_TAB_BLURBS[i]) <= panellayout.CONTENT_W - 2,
			"the %s blurb fits the drawer (%d px)", name, ui.text_width(panellayout.PANEL_TAB_BLURBS[i]))
		testing.expectf(t, ui.text_width(name, 2) <= panellayout.CONTENT_W - 2, "the %s heading fits the drawer", name)
	}
	// Clicking each tool button returns true for that button.
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	for name, i in want {
		r := panellayout.tool_rect(i)
		cx := r.x + r.w / 2
		cy := r.y + r.h / 2
		c.pointer = ui.Pointer{x = cx, y = cy, down = true, pressed = true}
		_ = ui.picture_button(&c, 600 + i, r, panellayout.PANEL_TAB_ICONS[i], name)
		c.pointer = ui.Pointer{x = cx, y = cy, down = false, released = true}
		testing.expectf(t, ui.picture_button(&c, 600 + i, r, panellayout.PANEL_TAB_ICONS[i], name), "clicking tool %s fires it", name)
	}
	testing.expectf(t, panellayout.LEVEL_FOOT_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM, "Level tab content fits above the panel bottom")
	testing.expectf(t, panellayout.ADD_LAST_Y + panellayout.ADD_BUTTON_H <= panellayout.PANEL_BOTTOM, "Add tab rows stay in the panel, Import whole player shown too")
}

@(test)
frame_parts_fit_the_smallest_window :: proc(t: ^testing.T) {
	w, h := panellayout.MIN_W, panellayout.MIN_H
	tray := panellayout.tray_y(h)
	testing.expectf(t, panellayout.PANEL_BOTTOM + 4 <= tray, "the drawer's rows (to %d) end above the tray (%d)", panellayout.PANEL_BOTTOM, tray)
	testing.expectf(t, panellayout.HEADING_Y + 2 * ui.GLYPH_H + 3 + ui.GLYPH_H <= panellayout.CONTENT_Y - 4,
		"the heading and blurb end above the drawer's first row")
	for open in ([2]bool{true, false}) {
		v := panellayout.view_rect(w, h, open)
		testing.expectf(t, v.w >= 300 && v.h >= 240, "the picture keeps a sensible size, got %dx%d", v.w, v.h)
		testing.expectf(t, v.x + v.w + panellayout.shelf_w(open) == w, "the shelf sits on the right edge")
	}
	// The top bar's left buttons clear each other and the right ones.
	testing.expect(t, panellayout.TOP_FILE_X + panellayout.TOP_FILE_W + ui.SHADOW <= panellayout.TOP_UNDO_X, "File clears Undo")
	testing.expect(t, panellayout.TOP_UNDO_X + panellayout.TOP_UNDO_W + ui.SHADOW <= panellayout.TOP_REDO_X, "Undo clears Redo")
	right := panellayout.top_game_x(w)
	testing.expect(t, panellayout.TOP_REDO_X + panellayout.TOP_REDO_W + ui.SHADOW <= right, "Redo clears Game!")
	testing.expect(t, panellayout.TOP_BUTTON_Y + panellayout.TOP_BUTTON_H + ui.SHADOW <= panellayout.TOP_H, "the buttons stay in the title bar")
	// Stamps sit inside the tray and leave the helper its room.
	room := panellayout.stamp_room(w)
	testing.expectf(t, room >= 9, "the tray holds at least nine stamps, got %d", room)
	testing.expect(t, panellayout.stamp_x(room) + panellayout.HELPER_MIN_W <= w, "the helper keeps its room after the last stamp")
	testing.expect(t, panellayout.STAMP_Y_IN + panellayout.STAMP_H + ui.SHADOW <= panellayout.TRAY_H, "stamps fit the tray's height")
	testing.expect(t, panellayout.STAMP_W + ui.SHADOW <= panellayout.STAMP_STEP, "stamps clear each other")
}

@(test)
speech_bubble_wraps_words :: proc(t: ^testing.T) {
	lines: [4]string
	n := ui.wrap_text("Click a stamp to drop it where you're looking.", 20 * ui.GLYPH_W, lines[:])
	testing.expectf(t, n == 3, "three lines, got %d", n)
	for l in lines[:n] do testing.expectf(t, len(l) <= 20, "line %q fits 20 letters", l)
	testing.expect(t, lines[0] == "Click a stamp to", "the first line breaks at a space")
	n = ui.wrap_text("abcdefghijklmnopqrstuvwxyz", 10 * ui.GLYPH_W, lines[:2])
	testing.expectf(t, n == 2 && lines[0] == "abcdefghij", "a long word is cut, got %d %q", n, lines[0])
	testing.expect(t, ui.wrap_text("", 60, lines[:]) == 0, "nothing to say, no lines")
}
