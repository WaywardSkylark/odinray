// SPDX-License-Identifier: GPL-2.0-or-later
// The Reference guide UI: the Shape tab's toggle row above the tray, its undo step for every
// selected node kind, and the Things shelf's reference flag, marker and tooltip.
package tests

import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private = "file")
reference_ui_frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID) {
	c.modal = false
	_ = app.shape_tab(c, s, h, id, scene.find_node(s, id))
	ui.overlays(c)
	c.text_input = {}
}

@(private = "file")
reference_ui_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, x, y: int) {
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
	reference_ui_frame(c, s, h, id)
	c.pointer = ui.Pointer{x = x, y = y, released = true}
	reference_ui_frame(c, s, h, id)
	c.pointer = ui.Pointer{x = -1, y = -1}
}

@(private = "file")
reference_ui_clear_fb :: proc(fb: []u32) {
	for i in 0 ..< len(fb) do fb[i] = 0
}

@(private = "file")
reference_ui_count_color :: proc(fb: []u32, w: int, r: ui.Rect, colour: u32) -> int {
	found := 0
	for y in r.y ..< r.y + r.h {
		for x in r.x ..< r.x + r.w {
			if fb[y * w + x] == colour do found += 1
		}
	}
	return found
}

@(test)
reference_toggle_layout_fits_above_tray :: proc(t: ^testing.T) {
	testing.expect_value(t, app.REFERENCE_TOGGLE_ID, 260)
	testing.expect_value(t, panellayout.SHAPE_REFERENCE_LABEL, "Reference")
	testing.expect_value(t, app.SHAPE_REFERENCE_TIP,
		"A guide to snap to: not picked by clicks, not rendered or exported")
	testing.expect_value(t, app.SHELF_REFERENCE_TIP,
		"Reference: a guide to snap to, not picked by clicks, not rendered or exported")

	testing.expect_value(t, panellayout.SHAPE_REFERENCE_Y,
		panellayout.SHAPE_QUALITY_Y + panellayout.SHAPE_QUALITY_H + 2)
	testing.expect_value(t, panellayout.SHAPE_REFERENCE_LAST_ROW_END,
		panellayout.SHAPE_REFERENCE_Y + panellayout.SHAPE_REFERENCE_H)
	testing.expectf(t, panellayout.tray_y(360) == 316, "the tray top is 316, got %d", panellayout.tray_y(360))
	testing.expectf(t, panellayout.SHAPE_REFERENCE_Y >= panellayout.SHAPE_QUALITY_Y + panellayout.SHAPE_QUALITY_H,
		"Reference sits below Sides/About")
	testing.expectf(t, panellayout.SHAPE_REFERENCE_Y >= panellayout.LOOK_Y + panellayout.LOOK_H,
		"Reference sits below Look at it")
	testing.expectf(t, panellayout.SHAPE_REFERENCE_H >= 16 && panellayout.SHAPE_REFERENCE_H <= 18,
		"Reference row is 16-18 px tall, got %d", panellayout.SHAPE_REFERENCE_H)
	testing.expectf(t, panellayout.SHAPE_REFERENCE_LAST_ROW_END <= 302,
		"Reference row ends at or above 302, got %d", panellayout.SHAPE_REFERENCE_LAST_ROW_END)
	testing.expectf(t, panellayout.SHAPE_REFERENCE_LAST_ROW_END <= panellayout.tray_y(360),
		"Reference row stays above the tray in a 360 px window")
	testing.expect_value(t, panellayout.SHAPE_REFERENCE_W, panellayout.CONTENT_W - panellayout.SHAPE_QUALITY_W - panellayout.SHAPE_QUALITY_GAP)
	testing.expectf(t, ui.text_width(panellayout.SHAPE_REFERENCE_LABEL) + 2 * ui.PAD + 12 <= panellayout.SHAPE_REFERENCE_W,
		"Reference label and box fit the row")
}

@(test)
reference_toggle_works_for_every_node_kind_and_undoes :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	ids := [5]scene.Node_ID{
		scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 1, 0}, mat),
		scene.add_node(&s, "Health", scene.Node_Kind(scene.Item{kind = .Health}), {2, 0.5, 0}, mat),
		scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 20, radius = 0.1}), {0, 3, 0}, mat),
		scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 0}, mat),
		scene.add_node(&s, "Group", scene.Node_Kind(scene.Group{}), {0, 0, 0}, mat),
	}
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	x := panellayout.CONTENT_X + panellayout.SHAPE_REFERENCE_W / 2
	y := panellayout.SHAPE_REFERENCE_Y + panellayout.SHAPE_REFERENCE_H / 2
	row := ui.Rect{panellayout.CONTENT_X, panellayout.SHAPE_REFERENCE_Y,
		panellayout.SHAPE_REFERENCE_W, panellayout.SHAPE_REFERENCE_H}

	for id in ids {
		node := scene.find_node(&s, id)
		testing.expect(t, node != nil && !node.reference, "a new node starts as an ordinary thing")
		c.pointer = ui.Pointer{x = -1, y = -1}
		c.focus_id = 0
		reference_ui_clear_fb(fb)
		reference_ui_frame(&c, &s, &h, id)
		testing.expect_value(t, reference_ui_count_color(fb, 640, row, ui.COLORS.accent), 0)

		at := h.at
		reference_ui_click(&c, &s, &h, id, x, y)
		node = scene.find_node(&s, id)
		testing.expectf(t, node.reference, "%s toggles on as a reference", node.name)
		testing.expectf(t, h.at == at + 1, "%s reference toggle is one undo step, at %d -> %d", node.name, at, h.at)

		reference_ui_clear_fb(fb)
		reference_ui_frame(&c, &s, &h, id)
		testing.expectf(t, reference_ui_count_color(fb, 640, row, ui.COLORS.accent) > 0,
			"%s toggle draws on when reference is set", node.name)
		testing.expect(t, scene.undo(&s, &h), "undo reference toggle")
		node = scene.find_node(&s, id)
		testing.expectf(t, !node.reference, "%s undo clears reference", node.name)
		testing.expect_value(t, h.at, at)

		// Set the node directly, then the toggle reads the live flag and turns it off once.
		scene.set_reference(&s, &h, id, true)
		node = scene.find_node(&s, id)
		testing.expect(t, node.reference, "scene.set_reference turns it on")
		at = h.at
		reference_ui_click(&c, &s, &h, id, x, y)
		node = scene.find_node(&s, id)
		testing.expectf(t, !node.reference, "%s toggle reflects n.reference and turns off", node.name)
		testing.expectf(t, h.at == at + 1, "%s turning off is one undo step, at %d -> %d", node.name, at, h.at)
		testing.expect(t, scene.undo(&s, &h), "undo turning reference off")
		node = scene.find_node(&s, id)
		testing.expect(t, node.reference, "undo restores the reference guide")
	}
}

@(test)
reference_toggle_tooltip_matches_exact_text :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	ball := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 1, 0}, mat)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	c.pointer = ui.Pointer{
		x = panellayout.CONTENT_X + 10,
		y = panellayout.SHAPE_REFERENCE_Y + panellayout.SHAPE_REFERENCE_H / 2,
	}
	c.time = 0
	reference_ui_frame(&c, &s, &h, ball)
	c.time = 1
	reference_ui_frame(&c, &s, &h, ball)
	testing.expect(t, c.overlay.tip_active, "the Reference tooltip appears after the delay")
	testing.expect_value(t, c.overlay.tip_text,
		"A guide to snap to: not picked by clicks, not rendered or exported")
}

@(test)
reference_shelf_rows_markers_tooltip_and_selection :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	box := scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}}))
	guide := scene.add_node(&s, "Guide", box, {0, 0, 0}, mat)
	mesh := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	append(&scene.find_mesh(&s, mesh).keys, scene.Bone_Key{bone = 0, frame = 4})
	mover := scene.add_node(&s, "Mover", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = mesh})), {2, 0, 0}, mat)

	rows := app.shelf_rows(&s, "")
	testing.expect_value(t, len(rows), 2)
	testing.expect(t, !rows[0].reference && !rows[1].reference, "new things are not reference guides")
	scene.set_reference(&s, &h, guide, true)
	scene.set_reference(&s, &h, mover, true)
	rows = app.shelf_rows(&s, "")
	testing.expect_value(t, len(rows), 2)
	testing.expect(t, rows[0].node.id == guide && rows[0].reference && !rows[0].animated,
		"Guide is a reference row on the shelf")
	testing.expect(t, rows[1].node.id == mover && rows[1].reference && rows[1].animated,
		"Mover is both a reference guide and animated")
	found := app.shelf_rows(&s, "gui")
	testing.expect_value(t, len(found), 1)
	testing.expect(t, found[0].node.id == guide && found[0].reference,
		"a reference guide is still found by name on the shelf")

	old_open := app.shelf_open
	old_tab := app.panel_tab
	old_query_len := app.shelf_query_len
	defer {
		app.shelf_open = old_open
		app.panel_tab = old_tab
		app.shelf_query_len = old_query_len
	}
	app.shelf_open = true
	app.shelf_query_len = 0

	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	_ = app.draw_shelf(&c, &s, nil, 0)

	list_x := 640 - panellayout.SHELF_W + 3
	list_w := panellayout.SHELF_W - 6
	chip_x := list_x + 1
	chip_w := list_w - 2 - ui.SHADOW
	row0_y := panellayout.SHELF_ROW_Y
	row1_y := row0_y + panellayout.SHELF_ROW_STEP
	ref0 := ui.Rect{chip_x + chip_w - app.SHELF_REFERENCE_DX, row0_y + 3,
		app.SHELF_MARKER_SIZE, app.SHELF_MARKER_SIZE}
	anim0 := ui.Rect{chip_x + chip_w - app.SHELF_ANIMATED_DX, row0_y + 3,
		app.SHELF_MARKER_SIZE, app.SHELF_MARKER_SIZE}
	ref1 := ui.Rect{chip_x + chip_w - app.SHELF_REFERENCE_DX, row1_y + 3,
		app.SHELF_MARKER_SIZE, app.SHELF_MARKER_SIZE}
	anim1 := ui.Rect{chip_x + chip_w - app.SHELF_ANIMATED_DX, row1_y + 3,
		app.SHELF_MARKER_SIZE, app.SHELF_MARKER_SIZE}

	testing.expect(t, ui.COLORS.dim != ui.COLORS.title,
		"the reference outline and animated fill have distinct colours")
	testing.expect(t, ref1.x + ref1.w <= anim1.x,
		"the reference marker sits beside the animated marker without overlap")
	testing.expect(t, ref1.x >= chip_x && anim1.x + anim1.w <= chip_x + chip_w,
		"both markers stay on the chip")
	// A hollow 4x4 outline has 12 outer pixels and leaves the middle untouched.
	testing.expect_value(t, reference_ui_count_color(fb, 640, ref0, ui.COLORS.dim), 12)
	testing.expect_value(t, reference_ui_count_color(fb, 640, anim0, ui.COLORS.title), 0)
	// With both flags, the reference outline and animated fill are both visible side by side.
	testing.expect_value(t, reference_ui_count_color(fb, 640, ref1, ui.COLORS.dim), 12)
	testing.expect_value(t, reference_ui_count_color(fb, 640, anim1, ui.COLORS.title), 16)

	c.pointer = ui.Pointer{x = ref0.x + 1, y = ref0.y + 1}
	c.time = 0
	c.overlay = {}
	c.tooltip_rect = {}
	c.tooltip_text = ""
	_ = app.draw_shelf(&c, &s, nil, 0)
	c.time = 1
	_ = app.draw_shelf(&c, &s, nil, 0)
	testing.expect(t, c.overlay.tip_active, "the reference marker has a tooltip")
	testing.expect_value(t, c.overlay.tip_text,
		"Reference: a guide to snap to, not picked by clicks, not rendered or exported")

	// A reference row stays on the shelf and a click there selects it.
	app.panel_tab = panellayout.TAB_ADD
	app.shelf_open = true
	app.shelf_query_len = 0
	pc := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	shelf_x := 640 - panellayout.SHELF_W + panellayout.SHELF_W / 2
	row_click_y := row0_y + panellayout.SHELF_ROW_H / 2
	pc.pointer = ui.Pointer{x = shelf_x, y = row_click_y, down = true, pressed = true}
	pc.modal = false
	sel := app.draw_panel(&pc, &s, &h, 0)
	pc.pointer = ui.Pointer{x = shelf_x, y = row_click_y, released = true}
	pc.modal = false
	sel = app.draw_panel(&pc, &s, &h, sel)
	pc.pointer = ui.Pointer{x = -1, y = -1}
	pc.modal = false
	sel = app.draw_panel(&pc, &s, &h, sel)
	testing.expectf(t, sel == guide, "clicking the reference row selects it, got %d", sel)
}
