// SPDX-License-Identifier: GPL-2.0-or-later
// The window's frame, driven through draw_panel the way the main loop drives it: a press and a
// release on the tool column, the Things shelf and the tray.
package tests

import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private = "file")
frame_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID, x, y: int) -> scene.Node_ID {
	sel := selected
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
	sel = app.draw_panel(c, s, h, sel)
	c.pointer = ui.Pointer{x = x, y = y, released = true}
	sel = app.draw_panel(c, s, h, sel)
	c.pointer = ui.Pointer{x = -1, y = -1}
	return app.draw_panel(c, s, h, sel)
}

@(test)
frame_tool_column_shelf_and_tray_act :: proc(t: ^testing.T) {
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
	old_tab, old_shelf := app.panel_tab, app.shelf_open
	defer {
		app.panel_tab = old_tab
		app.shelf_open = old_shelf
	}
	app.panel_tab = panellayout.TAB_ADD
	app.shelf_open = true

	// A tool button chooses its tool.
	r := panellayout.tool_rect(panellayout.TAB_LOOK)
	sel := frame_click(&c, &s, &h, a, r.x + r.w / 2, r.y + r.h / 2)
	testing.expect(t, app.panel_tab == panellayout.TAB_LOOK, "the Look button chooses Look")
	testing.expect(t, sel == a, "choosing a tool keeps the selection")

	// A chip on the shelf selects its thing: Crate is the second chip.
	shelf_x := 640 - panellayout.SHELF_W + panellayout.SHELF_W / 2
	chip_y := panellayout.SHELF_ROW_Y + panellayout.SHELF_ROW_STEP + panellayout.SHELF_ROW_H / 2
	sel = frame_click(&c, &s, &h, sel, shelf_x, chip_y)
	testing.expectf(t, sel == b, "clicking the Crate chip selects it, got %d", sel)

	// A material stamp in Look's tray changes the selected thing's material in one undo step.
	at := h.at
	ball := panellayout.stamp_x(3) + panellayout.STAMP_W / 2   // Chrome
	tray := panellayout.tray_y(360) + panellayout.STAMP_Y_IN + panellayout.STAMP_H / 2
	sel = frame_click(&c, &s, &h, sel, ball, tray)
	testing.expectf(t, s.materials[mat].metal == 1, "the Chrome stamp makes it metal, got %v", s.materials[mat].metal)
	testing.expectf(t, h.at == at + 1, "a stamp is one undo step, at %d", h.at)

	// In Add, a shape stamp adds a new thing and selects it.
	app.panel_tab = panellayout.TAB_ADD
	count := len(s.nodes)
	sel = frame_click(&c, &s, &h, sel, panellayout.stamp_x(1) + panellayout.STAMP_W / 2, tray)
	testing.expectf(t, len(s.nodes) == count + 1, "the Box stamp adds a thing, %d -> %d", count, len(s.nodes))
	n := scene.find_node(&s, sel)
	testing.expect(t, n != nil && n.name == "Box", "the new Box is selected")

	// The fold button folds the shelf and gives the picture its room.
	fold_x := 640 - panellayout.SHELF_W + panellayout.SHELF_W - 20 + 7
	_ = frame_click(&c, &s, &h, sel, fold_x, panellayout.TOP_H + 4 + 7)
	testing.expect(t, !app.shelf_open, "the > button folds the shelf")
	testing.expect(t, !app.ui_covers(600, 200, 640, 360), "with the shelf folded its old place is picture")
}

@(test)
frame_covers_only_the_interface :: proc(t: ^testing.T) {
	old := app.shelf_open
	defer app.shelf_open = old
	app.shelf_open = true
	w, h := 640, 360
	v := panellayout.view_rect(w, h, true)
	testing.expect(t, !app.ui_covers(v.x, v.y, w, h), "the picture's top left corner is picture")
	testing.expect(t, !app.ui_covers(v.x + v.w - 1, v.y + v.h - 1, w, h), "the picture's bottom right corner is picture")
	testing.expect(t, app.ui_covers(v.x - 1, v.y + 10, w, h), "left of the picture is the drawer")
	testing.expect(t, app.ui_covers(v.x + v.w, v.y + 10, w, h), "right of the picture is the shelf")
	testing.expect(t, app.ui_covers(v.x + 10, v.y - 1, w, h), "above the picture is the title bar")
	testing.expect(t, app.ui_covers(v.x + 10, v.y + v.h, w, h), "below the picture is the tray")
}
