// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the beginner file flows (dialog results, paths), the export job states and
// cancel with a fake runner, and the seven-tab panel layout. No window, display or game data.
package tests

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
	want := [7]string{"Add", "Shape", "Look", "Paint", "Rig", "Sky", "Level"}
	testing.expect(t, panellayout.PANEL_TAB_NAMES == want, "tabs are Add, Shape, Look, Paint, Rig, Sky, Level")
	testing.expect(t, panellayout.TAB_ADD == 0 && panellayout.TAB_SHAPE == 1 && panellayout.TAB_LOOK == 2 &&
		panellayout.TAB_PAINT == 3 && panellayout.TAB_RIG == 4 && panellayout.TAB_SKY == 5 &&
		panellayout.TAB_LEVEL == 6, "tab indices match the new order")
	inner := panellayout.PANEL_W - 8
	test_w := 360
	x := 4
	y := panellayout.PANEL_TAB_Y
	for name, i in want {
		r := panellayout.panel_tab_rect(i, x, y, inner)
		testing.expectf(t, r.x >= x && r.x + r.w <= x + inner, "tab %s fits the panel width", name)
		testing.expectf(t, r.y >= y && r.y + r.h <= panellayout.PANEL_TAB_CONTENT_Y, "tab %s clears the content row", name)
		testing.expectf(t, r.w >= ui.text_width(name), "tab %s label (%d px) fits %d px", name, ui.text_width(name), r.w)
		testing.expectf(t, r.y + r.h <= test_w && panellayout.PANEL_TAB_CONTENT_Y <= 360, "tab bar stays within the 360 px panel height")
	}
	// Clicking each tab returns its index.
	fb := make([]u32, 180 * 180)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 180}
	for name, i in want {
		_ = name
		r := panellayout.panel_tab_rect(i, x, y, inner)
		cx := r.x + r.w / 2
		cy := r.y + r.h / 2
		c.pointer = ui.Pointer{x = cx, y = cy, down = true, pressed = true}
		_ = panellayout.panel_tabs(&c, 2, x, y, inner, panellayout.PANEL_TAB_NAMES[:], -1)
		c.pointer = ui.Pointer{x = cx, y = cy, down = false, released = true}
		got := panellayout.panel_tabs(&c, 2, x, y, inner, panellayout.PANEL_TAB_NAMES[:], -1)
		testing.expectf(t, got == i, "clicking tab %d (%s) selects %d, got %d", i, want[i], i, got)
	}
	// Every tab's own content returns to 138 px where layout tests expect it.
	testing.expectf(t, panellayout.LEVEL_FOOT_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM, "Level tab content fits above the panel bottom")
	testing.expectf(t, panellayout.ADD_LAST_Y + panellayout.ADD_BUTTON_H <= panellayout.PANEL_BOTTOM, "Add tab rows stay in the panel, Import whole player shown too")
	testing.expectf(t, panellayout.FILE_MENU_Y + panellayout.FILE_MENU_H <= panellayout.SCENE_LIST_Y, "File menu clears the scene list")
}
