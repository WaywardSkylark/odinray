// SPDX-License-Identifier: GPL-2.0-or-later
// The Light tab's Sky and Lamps parts, a lamp's rows in the Shape tab, and the File menu with its
// Export menu and Settings.
package tests

import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private = "file")
press_release :: proc(c: ^ui.Context, x, y: int, draw: proc(c: ^ui.Context)) {
	c.pointer = {x = x, y = y, down = true, pressed = true}
	draw(c)
	c.pointer = {x = x, y = y, released = true}
	draw(c)
	c.pointer = {x = -1, y = -1}
	draw(c)
}

@(private = "file")
two_lamps :: proc() -> (s: scene.Scene, a, b: scene.Node_ID) {
	s = scene.default_scene()
	for &n in s.nodes do n.hidden = true
	a = scene.add_node(&s, "Hall lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 10, radius = 0.1}), {0, 3, 0}, 0)
	b = scene.add_node(&s, "Desk lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 10, radius = 0.1}), {2, 1, 0}, 0)
	return
}

@(test)
lamps_part_lists_the_lamps_picks_one_and_sets_it :: proc(t: ^testing.T) {
	s, a, b := two_lamps()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	lamps := app.scene_lamps(&s)
	testing.expect(t, len(lamps) == 2 && lamps[0] == a && lamps[1] == b, "both lamps are listed, in order")

	sel := scene.Node_ID(0)
	X := panellayout.CONTENT_X
	row2 := panellayout.LAMP_LIST_Y + 2 + ui.ROW_H + ui.ROW_H / 2
	for p in ([?]ui.Pointer{{x = X + 20, y = row2, down = true, pressed = true}, {x = X + 20, y = row2, released = true}}) {
		c.pointer = p
		sel = app.lamps_part(&c, &s, &h, sel)
	}
	testing.expectf(t, sel == b, "a click on the second row picks the second lamp, got %d", sel)
	testing.expect(t, h.at == 0, "picking a lamp is no edit")

	// Bright: a press on the track, then a drag, is one undo step.
	W := panellayout.CONTENT_W
	name_w := ui.slider_name_width("Bright")
	tx := X + name_w + ui.PAD
	tw := max(W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	y := panellayout.LAMP_BRIGHT_Y + panellayout.LAMP_ROW_H / 2
	c.pointer = {x = tx + tw * 3 / 4, y = y, down = true, pressed = true}
	sel = app.lamps_part(&c, &s, &h, sel)
	c.pointer = {x = tx + tw / 2, y = y, down = true}
	sel = app.lamps_part(&c, &s, &h, sel)
	c.pointer = {x = tx + tw / 2, y = y, released = true}
	sel = app.lamps_part(&c, &s, &h, sel)
	lamp := scene.find_node(&s, b).kind.(scene.Lamp)
	testing.expectf(t, abs(lamp.brightness - 50) < 2, "dragging Bright to the middle gives about 50, got %v", lamp.brightness)
	testing.expect(t, scene.find_node(&s, a).kind.(scene.Lamp).brightness == 10, "the other lamp is left alone")
	testing.expectf(t, h.at == 1, "the drag is one undo step, at %d", h.at)
	scene.undo(&s, &h)
	testing.expect(t, scene.find_node(&s, b).kind.(scene.Lamp).brightness == 10, "undo puts it back")

	// With no lamps there is nothing to pick and no crash.
	for &n in s.nodes do n.hidden = true
	testing.expect(t, len(app.scene_lamps(&s)) == 0, "hidden lamps are not listed")
	_ = app.lamps_part(&c, &s, &h, 0)
}

@(test)
sky_part_sets_the_sky_colours :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	before := s.sky
	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	name_w := ui.slider_name_width("Light")
	tx := X + name_w + ui.PAD
	tw := max(W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	y := panellayout.SKY_HORIZON_Y + ui.COLOR_ROW_Y + 2 * ui.COLOR_ROW_H + ui.COLOR_ROW_H / 2   // Horizon's Light row
	c.pointer = {x = tx + tw * 3 / 4, y = y, down = true, pressed = true}
	app.sky_part(&c, &s, &h)
	c.pointer = {x = tx + tw * 3 / 4, y = y, released = true}
	app.sky_part(&c, &s, &h)
	testing.expectf(t, s.sky.horizon != before.horizon && s.sky.top == before.top, "the Horizon field changes the horizon only, %v", s.sky.horizon)
	testing.expectf(t, h.at == 1 && h.edits[0].is_sky, "that is one sky undo step, at %d", h.at)
	scene.undo(&s, &h)
	testing.expect(t, s.sky == before, "undo puts the sky back")
}

@(test)
lamp_shape_rows_move_it_and_keep_its_light :: proc(t: ^testing.T) {
	s, a, _ := two_lamps()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	before := scene.find_node(&s, a)^
	// Drag the Z field 40 px to the right: the lamp moves along z, its light stays.
	X := panellayout.CONTENT_X
	y := panellayout.CONTENT_Y + 58 + 9
	c.pointer = {x = X + 20, y = y, down = true, pressed = true}
	_ = app.shape_tab(&c, &s, &h, a, scene.find_node(&s, a))
	c.pointer = {x = X + 60, y = y, down = true}
	_ = app.shape_tab(&c, &s, &h, a, scene.find_node(&s, a))
	c.pointer = {x = X + 60, y = y, released = true}
	_ = app.shape_tab(&c, &s, &h, a, scene.find_node(&s, a))
	after := scene.find_node(&s, a)
	testing.expectf(t, after.xform.position.z != before.xform.position.z && after.xform.position.x == before.xform.position.x,
		"dragging Z moves the lamp along z only, %v", after.xform.position)
	testing.expect(t, after.kind.(scene.Lamp) == before.kind.(scene.Lamp), "its colour, brightness and size stay")
	testing.expectf(t, h.at == 1, "the drag is one undo step, at %d", h.at)
}

@(test)
export_rows_apply_to_what_is_selected :: proc(t: ^testing.T) {
	s, lamp, _ := two_lamps()
	defer scene.destroy(&s)
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, 0)
	testing.expect(t, !app.export_row_applies(&s, .Model_OBJ, 0) && !app.export_row_applies(&s, .Model_GLTF, 0), "no model without a selection")
	testing.expect(t, !app.export_row_applies(&s, .Model_OBJ, lamp), "a lamp is no model")
	testing.expect(t, app.export_row_applies(&s, .Model_OBJ, box) && app.export_row_applies(&s, .Model_GLTF, box), "a box exports as a model")
	testing.expect(t, !app.export_row_applies(&s, .Player, box), "a box with no bones is no player")
	testing.expect(t, app.export_row_applies(&s, .Picture, 0) && app.export_row_applies(&s, .Level, 0), "the picture and the level always can")
}

// The File menu opens under the title bar, its Export row opens the Export menu, and Picture
// there asks for a picture as F12 does; Settings opens the Settings box.
@(test)
file_menu_export_and_settings :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	draw :: proc(c: ^ui.Context) {
		@(static) s: scene.Scene
		@(static) h: scene.History
		app.file_menu(c, &s, 0)
		ui.overlays(c)
	}
	settings_before, save_before := app.export_folders_open, app.want_save_picture
	defer app.export_folders_open, app.want_save_picture = settings_before, save_before

	fx := panellayout.TOP_FILE_X + 10
	press_release(&c, fx, panellayout.TOP_BUTTON_Y + 5, draw)
	testing.expect(t, c.open_id == app.ID_FILE, "a click on File opens its menu")
	testing.expect(t, !c.overlay.tip_active, "no tip covers the menu")
	row :: proc(i: int) -> int { return panellayout.TOP_H + i * ui.ROW_H + ui.ROW_H / 2 }
	press_release(&c, fx, row(int(app.File_Row.Export)), draw)
	testing.expect(t, c.open_id == app.ID_EXPORT_MENU, "Export opens the Export menu")
	ex, ey := app.export_menu_x, app.export_menu_y
	testing.expectf(t, ey == row(int(app.File_Row.Export)) - ui.ROW_H / 2 && ex > fx + 60,
		"it opens beside the Export row, right of the File list, at %d,%d", ex, ey)
	press_release(&c, fx, panellayout.TOP_BUTTON_Y + 5, draw)   // shut it (File toggles), then Export again further right
	press_release(&c, fx, panellayout.TOP_BUTTON_Y + 5, draw)
	press_release(&c, fx + 50, row(int(app.File_Row.Export)), draw)
	testing.expectf(t, c.open_id == app.ID_EXPORT_MENU && app.export_menu_x == ex && app.export_menu_y == ey,
		"wherever the row is clicked, the Export menu opens in the same place, %d,%d", app.export_menu_x, app.export_menu_y)
	app.want_save_picture = false
	press_release(&c, app.export_menu_x + 10, app.export_menu_y + int(app.Export_Row.Picture) * ui.ROW_H + ui.ROW_H / 2, draw)
	testing.expect(t, app.want_save_picture && c.open_id == 0, "Picture asks for a picture and closes the menu")
	app.want_save_picture = false

	press_release(&c, fx, panellayout.TOP_BUTTON_Y + 5, draw)
	app.export_folders_open = false
	press_release(&c, fx, row(int(app.File_Row.Settings)), draw)
	testing.expect(t, app.export_folders_open, "Settings... opens the Settings box")
}
