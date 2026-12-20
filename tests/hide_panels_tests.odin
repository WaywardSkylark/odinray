// SPDX-License-Identifier: GPL-2.0-or-later
// Folding the drawer and the tray (and the shelf) away for a bigger picture: the view takes the
// room, folded panels take no clicks and show no tips, and the folds are remembered.
package tests

import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:sound"
import "src:ui"

// Tests that draw the whole panel or ask what it covers take this: the tool, the folds and the
// shelf are program-wide.
PANEL_TEST_LOCK: sync.Mutex

// Every fold, in one test: they are program-wide, so they change one at a time and go back.
@(test)
panels_fold_and_the_view_takes_their_room :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	W, H :: 1024, 600
	tab, drawer, tray, shelf, path := app.panel_tab, app.drawer_open, app.tray_open, app.shelf_open, app.folds_settings_path
	defer app.panel_tab, app.drawer_open, app.tray_open, app.shelf_open, app.folds_settings_path = tab, drawer, tray, shelf, path
	app.panel_tab, app.drawer_open, app.tray_open, app.shelf_open = panellayout.TAB_ADD, true, true, true
	settings := strings.concatenate({test_temp_path(t, "folds"), ".ini"}, context.temp_allocator)
	app.folds_settings_path = settings
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H}
	sel: scene.Node_ID
	open := app.view_area(W, H)
	testing.expect(t, open == panellayout.view_rect(W, H, true), "all open: the view is where it always was")

	// The drawer: the tool already on, clicked again, folds it; the view starts at the tool column.
	add := panellayout.tool_rect(panellayout.TAB_ADD)
	sel = fold_click(&c, &s, &h, sel, add.x + add.w / 2, add.y + add.h / 2)
	testing.expect(t, !app.drawer_open && app.panel_tab == panellayout.TAB_ADD, "a click on Add, already on, folds the drawer")
	v := app.view_area(W, H)
	testing.expect(t, v.x == panellayout.TOOL_W && v.w == open.w + panellayout.PANEL_W, "the view takes the drawer's room")
	lens := app.view_lens(W, H)
	testing.expectf(t, abs(lens[0] - f32(panellayout.TOOL_W) / W) < 1e-6, "and so does the camera's lens: %v", lens)
	inside := [2]int{panellayout.TOOL_W + 30, panellayout.CONTENT_Y + 20}
	testing.expect(t, !app.ui_covers(inside.x, inside.y, W, H), "where the drawer was is picture: a click there goes to the view")
	c.pointer = {x = inside.x, y = inside.y}
	c.time = 100
	c.over, c.tooltip_text = false, ""
	_ = app.draw_panel(&c, &s, &h, sel)
	testing.expect(t, !c.over && c.tooltip_text == "", "the folded drawer takes no pointer and shows no tip")
	s1, _ := sound.read_settings(settings)
	testing.expect(t, s1.drawer_folded, "the fold is remembered in the settings file")

	// Any tool opens it, on that tool.
	look := panellayout.tool_rect(panellayout.TAB_LOOK)
	sel = fold_click(&c, &s, &h, sel, look.x + look.w / 2, look.y + look.h / 2)
	testing.expect(t, app.drawer_open && app.panel_tab == panellayout.TAB_LOOK, "a click on Look opens the drawer on Look")
	testing.expect(t, app.view_area(W, H) == open, "and the view gives the room back")

	// The tray: its v folds it to a strip; ^ on the strip brings it back.
	sel = fold_click(&c, &s, &h, sel, W - 11, panellayout.tray_y(H) + 9)
	testing.expect(t, !app.tray_open, "v folds the tray")
	v = app.view_area(W, H)
	testing.expect(t, v.y + v.h == H - panellayout.TRAY_FOLDED_H, "the view reaches down to the strip")
	testing.expect(t, !app.ui_covers(W / 2, H - 20, W, H), "where the tray was is picture")
	testing.expect(t, app.ui_covers(W / 2, H - 4, W, H), "the strip is interface")
	s2, _ := sound.read_settings(settings)
	testing.expect(t, s2.tray_folded && !s2.drawer_folded, "the settings follow")
	sel = fold_click(&c, &s, &h, sel, W - 11, H - panellayout.TRAY_FOLDED_H + 6)
	testing.expect(t, app.tray_open, "^ on the strip brings the tray back")

	// Labels fit with the panels open and folded, at both window sizes.
	for size in ([2][2]int{{1024, 600}, {1536, 864}}) {
		big := make([]u32, size.x * size.y)
		defer delete(big)
		for folded in ([2]bool{false, true}) {
			app.drawer_open, app.tray_open = true, !folded
			d := ui.Context{framebuffer = big, w = size.x, h = size.y}
			for tool in 0 ..< len(panellayout.PANEL_TAB_NAMES) {
				app.panel_tab = tool
				d.labels_cut = 0
				_ = app.draw_panel(&d, &s, &h, sel)
				testing.expectf(t, d.labels_cut == 0, "%v tray folded %v, %s: %q is cut", size, folded, panellayout.PANEL_TAB_NAMES[tool], d.label_cut)
			}
		}
	}
	app.drawer_open, app.tray_open = true, true

	// What needs the drawer opens it: Draw... on Look switches to Paint, edit mode, a tool.
	app.set_folds(drawer = false, tray = true, shelf = true)
	app.show_tool(panellayout.TAB_PAINT)
	testing.expect(t, app.drawer_open && app.panel_tab == panellayout.TAB_PAINT, "show_tool opens the drawer on its tool")

	// No settings file (as in every other test): folds change but nothing is written.
	app.folds_settings_path = ""
	before, _ := os.read_entire_file(settings, context.temp_allocator)
	app.set_folds(drawer = false, tray = false, shelf = false)
	after, _ := os.read_entire_file(settings, context.temp_allocator)
	testing.expect(t, string(before) == string(after), "without a settings path nothing is written")
	testing.expect(t, app.view_area(W, H) == panellayout.view_rect(W, H, false, false, false), "all folded: one place says where the view is")
}

@(test)
fold_settings_read_back :: proc(t: ^testing.T) {
	path := strings.concatenate({test_temp_path(t, "fold-settings"), ".ini"}, context.temp_allocator)
	s := sound.default_settings()
	s.drawer_folded, s.shelf_folded = true, true
	testing.expect(t, sound.save_settings(path, s), "written")
	back, ok := sound.read_settings(path)
	testing.expect(t, ok && back.drawer_folded && !back.tray_folded && back.shelf_folded && back.enabled, "read back as written")
	plain, _ := sound.read_settings("")
	testing.expect(t, !plain.drawer_folded && !plain.tray_folded && !plain.shelf_folded, "no file: everything open")
}

// A press and a release at x, y, then a frame with the pointer away, as the program draws them.
@(private = "file")
fold_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID, x, y: int) -> scene.Node_ID {
	sel := selected
	c.pointer, c.modal = {x = x, y = y, down = true, pressed = true}, false
	sel = app.draw_panel(c, s, h, sel)
	c.pointer, c.modal = {x = x, y = y, released = true}, false
	sel = app.draw_panel(c, s, h, sel)
	c.pointer, c.modal = {x = -1, y = -1}, false
	return app.draw_panel(c, s, h, sel)
}
