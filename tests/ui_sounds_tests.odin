// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the Sounds File menu action, settings round trip with a temp path, shared UI
// sound hooks without an audio device, and the export/error sound choices. No real settings
// file and no audio hardware are touched.
package tests

import "core:sync"
import "core:testing"
import "src:panellayout"
import "src:sound"
import "src:ui"
import app "src:."

@(private = "file")
sounds_press :: proc(c: ^ui.Context, x, y: int) {
	c.pointer = {x = x, y = y, down = true, pressed = true}
}

@(private = "file")
sounds_release :: proc(c: ^ui.Context, x, y: int) {
	c.pointer = {x = x, y = y, down = false, released = true}
}

@(private = "file")
sounds_canvas :: proc(w, h: int) -> (all: []u32, canvas: []u32) {
	all = make([]u32, w * h)
	canvas = all
	return
}

@(test)
sounds_file_action_toggles_and_round_trips_a_temp_settings_file :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	// The File menu's Sounds action is immediate whether or not the scene is dirty.
	buf: [8]u8
	plan := app.plan_file_action(.Sounds, "", false, buf[:])
	testing.expectf(t, plan.immediate.kind == .Toggle_Sounds, "Sounds action toggles immediately, got %v", plan.immediate.kind)
	testing.expect(t, plan.dialog == .None && !plan.needs_confirm, "Sounds action opens no dialog and asks nothing")
	plan = app.plan_file_action(.Sounds, "scene.odinray", true, buf[:])
	testing.expect(t, plan.immediate.kind == .Toggle_Sounds && !plan.needs_confirm, "Sounds action ignores unsaved changes")

	// Toggling writes and reads only the temp path given to it, never the real settings file.
	path := test_temp_path(t, "sounds-settings.txt")
	testing.expect(t, path != "", "test temp settings path is available")
	old_enabled := sound.is_enabled()
	defer sound.set_enabled(old_enabled)
	sound.set_enabled(true)

	enabled, saved := app.toggle_sounds_setting(path)
	testing.expect(t, !enabled && saved, "first toggle turns sounds off and saves the temp file")
	testing.expect(t, !sound.is_enabled(), "the live setting follows the toggle")
	loaded := sound.load_settings(path)
	testing.expect(t, !loaded.enabled, "the saved temp settings file remembers sounds off")

	enabled, saved = app.toggle_sounds_setting(path)
	testing.expect(t, enabled && saved, "second toggle turns sounds on and saves the temp file")
	testing.expect(t, sound.is_enabled(), "the live setting returns on")
	loaded = sound.load_settings(path)
	testing.expect(t, loaded.enabled, "the saved temp settings file remembers sounds on")
}


@(test)
shared_ui_sound_hooks_are_safe_without_an_audio_device :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	all, canvas := sounds_canvas(160, 80)
	defer delete(all)
	old_enabled := sound.is_enabled()
	defer sound.set_enabled(old_enabled)

	for enabled in ([2]bool{false, true}) {
		sound.set_enabled(enabled)
		ctx := ui.Context{framebuffer = canvas, w = 160, h = 80, pointer = {x = -1, y = -1}}
		// Button press and release fires the click hook once.
		sounds_press(&ctx, 20, 15)
		testing.expect(t, !ui.button(&ctx, 1, 10, 5, 40, 18, "Go"), "press does not fire yet")
		sounds_release(&ctx, 20, 15)
		testing.expect(t, ui.button(&ctx, 1, 10, 5, 40, 18, "Go"), "release fires the button")
		// Toggle both ways.
		sounds_press(&ctx, 70, 15)
		_ = ui.toggle(&ctx, 2, 60, 5, 40, 18, "On", false)
		sounds_release(&ctx, 70, 15)
		testing.expect(t, ui.toggle(&ctx, 2, 60, 5, 40, 18, "On", false), "toggle turns on")
		sounds_press(&ctx, 70, 15)
		_ = ui.toggle(&ctx, 2, 60, 5, 40, 18, "On", true)
		sounds_release(&ctx, 70, 15)
		testing.expect(t, !ui.toggle(&ctx, 2, 60, 5, 40, 18, "On", true), "toggle turns off")
		// All three tab helpers switch tabs when clicked.
		names := []string{"A", "B", "C"}
		sounds_press(&ctx, 35, 35)
		_ = ui.tabs(&ctx, 10, 5, 30, 60, names, 0)
		sounds_release(&ctx, 35, 35)
		testing.expect(t, ui.tabs(&ctx, 10, 5, 30, 60, names, 0) == 1, "tabs returns the clicked tab")
		sounds_press(&ctx, 35, 35)
		_ = ui.tabs_fit(&ctx, 20, 5, 30, 60, names, 0)
		sounds_release(&ctx, 35, 35)
		testing.expect(t, ui.tabs_fit(&ctx, 20, 5, 30, 60, names, 0) == 2, "tabs_fit returns the clicked tab")
		sounds_press(&ctx, 70, ui.TABS2_Y + 4)
		_ = ui.tabs_fit_2rows(&ctx, 30, 5, ui.TABS2_Y, 150, names, 0)
		sounds_release(&ctx, 70, ui.TABS2_Y + 4)
		testing.expect(t, ui.tabs_fit_2rows(&ctx, 30, 5, ui.TABS2_Y, 150, names, 0) == 1, "tabs_fit_2rows returns the clicked tab")
	}
}

@(test)
sounds_cli_shot_path_and_error_notice_classification :: proc(t: ^testing.T) {
	// Only the real window opens audio; --shot, --level and --save never do.
	testing.expect(t, app.session_opens_audio("", "", ""), "a normal window session opens audio")
	testing.expect(t, !app.session_opens_audio("shot.png", "", ""), "--shot does not open audio")
	testing.expect(t, !app.session_opens_audio("", "q1", ""), "--level does not open audio")
	testing.expect(t, !app.session_opens_audio("", "", "scene.odinray"), "--save does not open audio")

	// Error notices are recognised for the error sound; ordinary status notices are not.
	testing.expect(t, app.notice_is_error("could not open: bad"), "open failure is an error notice")
	testing.expect(t, app.notice_is_error("COULD NOT SAVE scene.odinray"), "save failure is an error notice")
	testing.expect(t, app.notice_is_error("could not import model.obj: missing"), "import failure is an error notice")
	testing.expect(t, app.notice_is_error("Export failed: qbsp"), "export failure is an error notice")
	testing.expect(t, app.notice_is_error("scene.odinray exists: save again to replace it"), "overwrite prompt is an error notice")
	testing.expect(t, !app.notice_is_error("saved scene.odinray"), "save success is not an error")
	testing.expect(t, !app.notice_is_error("new scene"), "new scene is not an error")
	testing.expect(t, !app.notice_is_error("canceled"), "cancel is not an error")

	// Export job state changes pick one sound: done chimes, failure beeps, others stay quiet.
	if name, play := app.export_state_sound(.Done); testing.expect(t, play, "done plays a sound") {
		testing.expect(t, name == .Export_Done, "done plays Export_Done")
	}
	if name, play := app.export_state_sound(.Failed); testing.expect(t, play, "failed plays a sound") {
		testing.expect(t, name == .Error, "failed plays Error")
	}
	for st in ([3]app.Export_State{.Idle, .Running, .Canceled}) {
		_, play := app.export_state_sound(st)
		testing.expectf(t, !play, "state %v stays quiet", st)
	}
}

@(test)
sounds_file_menu_labels_show_state_and_fit_the_open_list :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old_enabled := sound.is_enabled()
	defer sound.set_enabled(old_enabled)
	labels: [8]string
	sound.set_enabled(true)
	app.file_menu_labels(&labels)
	testing.expect(t, labels[0] == "File" && labels[6] == "Sounds: On", "File menu shows Sounds: On when enabled")
	testing.expect(t, app.File_Action(6) == .Sounds, "the Sounds row maps to the Sounds action")
	sound.set_enabled(false)
	app.file_menu_labels(&labels)
	testing.expect(t, labels[6] == "Sounds: Off", "File menu shows Sounds: Off when disabled")
	testing.expectf(t, ui.MAX_DROPDOWN_ROWS >= len(labels), "the File menu has room for all %d rows", len(labels))
	// The title bar's File button is narrow; the open list widens to its longest row.
	w := ui.dropdown_list_width(labels[:], panellayout.TOP_FILE_W)
	for label in labels {
		testing.expectf(t, ui.text_width(label) + 2 * ui.PAD <= w, "File menu row %q fits the open list (%d px)", label, w)
	}
}
