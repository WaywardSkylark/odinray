// SPDX-License-Identifier: GPL-2.0-or-later
// The window's frame, driven through draw_panel the way the main loop drives it: a press and a
// release on the tool column, the Things shelf and the tray.
package tests

import "core:math/linalg"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:trace"
import "src:ui"

@(private = "file")
frame_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID, x, y: int, ctrl := false) -> scene.Node_ID {
	sel := selected
	// Each frame starts unblocked, as the main loop starts it: only an open list blocks.
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true, ctrl = ctrl}
	c.modal = false
	sel = app.draw_panel(c, s, h, sel)
	c.pointer = ui.Pointer{x = x, y = y, released = true, ctrl = ctrl}
	c.modal = false
	sel = app.draw_panel(c, s, h, sel)
	c.pointer = ui.Pointer{x = -1, y = -1}
	c.modal = false
	return app.draw_panel(c, s, h, sel)
}

@(test)
frame_tool_column_shelf_and_tray_act :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.3, 0.2}, roughness = 0.5})
	a := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 1, 0}, mat)
	b := scene.add_node(&s, "Crate", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {2, 1, 0}, mat)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	old_tab, old_shelf, old_part := app.panel_tab, app.shelf_open, app.surface_part
	defer {
		app.panel_tab, app.surface_part = old_tab, old_part
		app.shelf_open = old_shelf
	}
	app.panel_tab = panellayout.TAB_ADD
	app.shelf_open = true

	// A tool button chooses its tool.
	app.surface_part = .Material
	r := panellayout.tool_rect(panellayout.TAB_SURFACE)
	sel := frame_click(&c, &s, &h, a, r.x + r.w / 2, r.y + r.h / 2)
	testing.expect(t, app.panel_tab == panellayout.TAB_SURFACE, "the Surface button chooses Surface")
	testing.expect(t, sel == a, "choosing a tool keeps the selection")

	// A chip on the shelf selects its thing: Crate is the second chip.
	shelf_x := panellayout.SHELF_W / 2
	chip_y := panellayout.SHELF_ROW_Y + panellayout.SHELF_ROW_STEP + panellayout.SHELF_ROW_H / 2
	sel = frame_click(&c, &s, &h, sel, shelf_x, chip_y)
	testing.expectf(t, sel == b, "clicking the Crate chip selects it, got %d", sel)

	// A material stamp in Surface's tray, on Material, changes the selected thing's material in one undo step.
	at := h.at
	ball := panellayout.material_rect(c.w,c.h,3)
	sel = frame_click(&c, &s, &h, sel, ball.x+ball.w/2, ball.y+ball.h/2)
	testing.expectf(t, s.materials[mat].metal == 1, "the Chrome stamp makes it metal, got %v", s.materials[mat].metal)
	testing.expectf(t, h.at == at + 1, "a stamp is one undo step, at %d", h.at)

	// With the look of some faces open, a stamp changes that look, not the model's own.
	box := scene.add_node(&s, "Box of two looks", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))})), {4, 1, 0}, mat)
	spot := scene.add_material(&s, scene.Material{color = {0, 1, 0}, roughness = 0.5})
	scene.look_faces_step(&s, &h, box, {0}, spot)
	was := s.materials[mat]
	app.shelf_look = {what = .Material, node = box, material = spot, group = -1}
	frame_click(&c, &s, &h, box, ball.x+ball.w/2, ball.y+ball.h/2)
	testing.expect(t, s.materials[spot].metal == 1 && s.materials[mat] == was, "a stamp colours the look that is open")
	app.shelf_look = {}
	scene.find_node(&s, box).hidden = true   // the rest counts rows

	// In Add, a shape stamp adds a new thing and selects it.
	app.panel_tab = panellayout.TAB_ADD
	count := len(s.nodes)
	stamp := panellayout.stamp_rect(c.w,c.h,1,3)
	sel = frame_click(&c, &s, &h, sel, stamp.x+stamp.w/2,stamp.y+stamp.h/2)
	testing.expectf(t, len(s.nodes) == count + 1, "the Box stamp adds a thing, %d -> %d", count, len(s.nodes))
	n := scene.find_node(&s, sel)
	testing.expect(t, n != nil && n.name == "Box", "the new Box is selected")

	// With the Shape drawer open, clicking another thing on the shelf selects it and leaves it as
	// it was: the drawer never writes the old selection's shape, place or material onto it.
	app.panel_tab = panellayout.TAB_SHAPE
	at = h.at
	sel = frame_click(&c, &s, &h, sel, shelf_x, chip_y)
	testing.expectf(t, sel == b, "in Shape, the Crate chip selects it, got %d", sel)
	crate := scene.find_node(&s, b)
	_, still_box := crate.kind.(scene.Shape).(scene.Box)
	testing.expectf(t, still_box && crate.xform.position == {2, 1, 0}, "the crate stays a box where it was, got %v at %v", crate.kind, crate.xform.position)
	testing.expectf(t, h.at == at, "selecting is no edit, history %d -> %d", at, h.at)

	// Ctrl+click on the shelf chooses several things; Group puts them under one plain parent,
	// each staying where it is.
	defer {
		// given back, not only emptied: they grew in this test's memory, which the next test gets
		delete(app.selected_also)
		app.selected_also = nil
		delete(app.shelf_unfolded)
		app.shelf_unfolded = nil
		app.shelf_query_len = 0
	}
	ball_y := panellayout.SHELF_ROW_Y + panellayout.SHELF_ROW_H / 2
	sel = frame_click(&c, &s, &h, sel, shelf_x, ball_y)
	testing.expect(t, sel == a, "a click on Ball selects it")
	sel = frame_click(&c, &s, &h, sel, shelf_x, chip_y, ctrl = true)
	testing.expectf(t, sel == a && len(app.selected_also) == 1 && app.selected_also[0] == b, "Ctrl+click adds Crate to the selection, %v", app.selected_also[:])
	ball_at := scene.node_world_xform(&s, scene.find_node(&s, a)).position
	crate_at := scene.node_world_xform(&s, scene.find_node(&s, b)).position
	at = h.at
	sel = frame_click(&c, &s, &h, sel, panellayout.CONTENT_X + 10, panellayout.CONTENT_Y + 40 + 9)   // Group
	group := scene.find_node(&s, sel)
	is_group := false
	if group != nil do _, is_group = group.kind.(scene.Group)
	testing.expect(t, is_group, "Group makes a group and selects it")
	testing.expectf(t, scene.find_node(&s, a).parent == sel && scene.find_node(&s, b).parent == sel, "both are in it")
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, a).parent == 0 && scene.find_node(&s, b).parent == 0 && scene.find_node(&s, sel).hidden, "one undo takes the whole group back")
	testing.expect(t, scene.redo(&s, &h) && scene.find_node(&s, a).parent == sel, "and redo makes it again")
	testing.expect(t, linalg.length(scene.node_world_xform(&s, scene.find_node(&s, a)).position - ball_at) < 1e-4 &&
		linalg.length(scene.node_world_xform(&s, scene.find_node(&s, b)).position - crate_at) < 1e-4, "grouped things stay where they were")
	// On the shelf the group is one row, folded; its + opens it to show what it holds.
	testing.expectf(t, len(app.shelf_rows(&s, "")) == 2, "Box and the folded group, got %d rows", len(app.shelf_rows(&s, "")))
	list_x := 3
	row_fold_x := list_x + 1 + 4   // the fold arrow at the left of a top-level row
	group_y := panellayout.SHELF_ROW_Y + panellayout.SHELF_ROW_STEP + 9
	sel = frame_click(&c, &s, &h, sel, row_fold_x, group_y)
	testing.expectf(t, len(app.shelf_rows(&s, "")) == 4, "opened, it shows Ball and Crate under it, got %d rows", len(app.shelf_rows(&s, "")))
	testing.expect(t, sel == group.id, "the fold button does not change the selection")
	sel = frame_click(&c, &s, &h, sel, row_fold_x, group_y)
	testing.expect(t, len(app.shelf_rows(&s, "")) == 2, "and folds again")
	// The search box above the list: typing shows only the rows whose name holds it, even
	// things inside a folded group, each under its parents.
	search_y := panellayout.SHELF_SEARCH_Y + panellayout.SHELF_SEARCH_H / 2
	sel = frame_click(&c, &s, &h, sel, list_x + 20, search_y)
	c.text_input.bytes = transmute([]u8)string("CRA")
	sel = app.draw_panel(&c, &s, &h, sel)
	c.text_input = {}
	query := string(app.shelf_query_buf[:app.shelf_query_len])
	rows := app.shelf_rows(&s, query)
	testing.expectf(t, query == "CRA" && len(rows) == 2 && rows[0].node.id == group.id && rows[1].node.id == b, "the search finds Crate, under its group, %q gives %d rows", query, len(rows))
	sel = frame_click(&c, &s, &h, sel, list_x + 1 + 30, panellayout.SHELF_ROW_Y + panellayout.SHELF_ROW_STEP + 9)
	testing.expect(t, sel == b, "a found row selects its thing")
	app.shelf_query_len = 0
	c.focus_id = 0
	// Ungroup frees them where they are, as one undo step.
	sel = group.id
	at = h.at
	sel = frame_click(&c, &s, &h, sel, panellayout.CONTENT_X + panellayout.CONTENT_W / 2 + 10, panellayout.CONTENT_Y + 136 + 9)
	testing.expect(t, scene.find_node(&s, a).parent == 0 && scene.find_node(&s, b).parent == 0 && scene.find_node(&s, group.id).hidden, "Ungroup frees them")
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, a).parent == group.id && scene.find_node(&s, b).parent == group.id, "one undo groups them again")
	testing.expect(t, scene.redo(&s, &h), "redo")
	testing.expect(t, linalg.length(scene.find_node(&s, a).xform.position - ball_at) < 1e-4, "Ball stays where it was")

	// The File menu still takes its choice with a box's size fields in the drawer.
	sel = b
	app.want_file_action = {}
	sel = frame_click(&c, &s, &h, sel, panellayout.TOP_FILE_X + 10, panellayout.TOP_BUTTON_Y + 7)   // open it
	row_y := panellayout.TOP_H + ui.ROW_H + ui.ROW_H / 2
	sel = frame_click(&c, &s, &h, sel, panellayout.TOP_FILE_X + 10, row_y)
	testing.expectf(t, app.want_file_action == .Open, "the File menu's second item, Open, is chosen, got %v", app.want_file_action)
	app.want_file_action = {}

	// The fold button folds the shelf and gives the picture its room.
	fold_x := panellayout.SHELF_W - 20 + 7
	_ = frame_click(&c, &s, &h, sel, fold_x, panellayout.TOOLS_BOTTOM + 4 + 7)
	testing.expect(t, !app.shelf_open, "the > button folds the shelf")
	testing.expect(t, !app.ui_covers(60, 200, 640, 360), "with the shelf folded its old place is picture")
}

@(test)
frame_covers_only_the_interface :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old := app.shelf_open
	defer app.shelf_open = old
	app.shelf_open = true
	w, h := 640, 360
	v := panellayout.view_rect(w, h, true)
	testing.expect(t, !app.ui_covers(v.x, v.y, w, h), "the picture's top left corner is picture")
	testing.expect(t, !app.ui_covers(v.x + v.w - 1, v.y + v.h - 1, w, h), "the picture's bottom right corner is picture")
	testing.expect(t, app.ui_covers(v.x - 1, v.y + 10, w, h), "left of the picture is Things")
	testing.expect(t, app.ui_covers(v.x + v.w, v.y + 10, w, h), "right of the picture is the drawer")
	testing.expect(t, app.ui_covers(v.x + 10, v.y - 1, w, h), "above the picture is the title bar")
	testing.expect(t, app.ui_covers(v.x + 10, v.y + v.h, w, h), "below the picture is the tray")
}

@(test)
selection_halo_ring_and_hover_target :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0.2, distance = 6, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.2, 0.3, 0.8}, roughness = 0.5})
	ground := scene.add_node(&s, "Ground", scene.Node_Kind(scene.Shape(scene.Plane{})), {0, -1, 0}, mat)
	ball := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 0, 0}, mat)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)

	raster.draw(&v, &s, ball)
	light, dark := 0, 0
	for p in v.color {
		if p == raster.HALO_LIGHT do light += 1
		if p == raster.HALO_DARK do dark += 1
	}
	testing.expectf(t, light > 40 && dark > 20, "the halo has a lemon band and a dark edge, got %d and %d", light, dark)
	testing.expect(t, v.sel_visible, "the selection's box is noted")
	b := v.sel_box
	testing.expectf(t, b[0] < 80 && b[2] > 80 && b[1] < 45 && b[3] > 45, "the box surrounds the middle, got %v", b)
	// The halo sits outside the shape: the ball's own pixels keep their colour.
	testing.expect(t, v.ids[45 * 160 + 80] == u32(ball) && v.color[45 * 160 + 80] != raster.HALO_LIGHT, "the middle of the ball is not painted over")

	testing.expect(t, app.hover_target(&s, &v, 80, 45) == ball, "the ball is what a click in its middle picks")
	testing.expect(t, app.hover_target(&s, &v, 80, 88) == 0, "the ground is never picked")
	testing.expect(t, app.hover_target(&s, &v, -5, 45) == 0, "outside the picture picks nothing")
	_ = ground

	raster.draw(&v, &s, 0, ball)
	ring := 0
	for p in v.color do if p == raster.HOVER_RING do ring += 1
	testing.expectf(t, ring > 20, "the thing under the pointer gets a white ring, got %d", ring)
	testing.expect(t, !v.sel_visible, "with nothing selected there is no box")
}

@(test)
camera_target_lands_in_the_middle_of_the_view_rect :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.3, 0.2}, roughness = 0.5})
	ball := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 0.3})), {1, 0.5, -2}, mat)
	w, h := 640, 360
	view := raster.target_make(w, h)
	defer raster.target_destroy(&view)
	was_open := app.shelf_open
	defer app.shelf_open = was_open
	for open in ([2]bool{true, false}) {   // folding the shelf moves the middle
		app.shelf_open = open
		v := panellayout.view_rect(w, h, open)
		mx, my := v.x + v.w / 2, v.y + v.h / 2
		s.camera = scene.Camera{target = {1, 0.5, -2}, yaw = 0.4, pitch = 0.3, distance = 6, fov_y = 0.8, lens = app.view_lens(w, h)}

		clip := scene.camera_proj(s.camera, f32(w) / f32(h)) * scene.camera_view(s.camera) * [4]f32{1, 0.5, -2, 1}
		px := (clip.x / clip.w * 0.5 + 0.5) * f32(w)
		py := (0.5 - clip.y / clip.w * 0.5) * f32(h)
		testing.expectf(t, abs(px - f32(v.x) - f32(v.w) / 2) < 0.5 && abs(py - f32(v.y) - f32(v.h) / 2) < 0.5,
			"shelf open %v: the target projects to %v, %v, the view rect's middle is %v, %v", open, px, py, mx, my)

		raster.draw(&view, &s)
		testing.expectf(t, app.hover_target(&s, &view, mx, my) == ball, "shelf open %v: a click in the view rect's middle picks the ball", open)
		testing.expectf(t, app.hover_target(&s, &view, w / 2, h / 2) == 0, "shelf open %v: the window's middle is beside the ball", open)
		id, _ := trace.pick(&s, scene.camera_ray(s.camera, (f32(mx) + 0.5) / f32(w), (f32(my) + 0.5) / f32(h), f32(w) / f32(h)))
		testing.expectf(t, id == ball, "shelf open %v: the ray through the view rect's middle hits the ball, got %v", open, id)
	}
}

