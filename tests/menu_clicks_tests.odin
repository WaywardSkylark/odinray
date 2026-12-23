// SPDX-License-Identifier: GPL-2.0-or-later
// While a list, menu, colour picker or box is open the pointer is its own: nothing lying under it
// takes the press, release, hover, wheel or right click, and a click outside only shuts it.
package tests

import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private = "file")
Kind :: enum { Dropdown, Menu, Picker }

// A page with one thing that opens at the top left, and a button, a slider and a scrolling list
// under what opens. They are drawn both before it and after it: the order must not matter.
@(private = "file")
Page :: struct {
	c:       ui.Context,
	kind:    Kind,
	choice:  int,
	color:   [3]f32,
	clicks:  int,
	value:   f32,
	scroll:  int,
	hovered: bool,
}

@(private = "file")
W :: 300
@(private = "file")
H :: 260

@(private = "file")
under :: proc(p: ^Page, id: int) {
	over := p.c.over
	p.c.over = false
	if ui.button(&p.c, id, 0, 26, W, 40, "Under") do p.clicks += 1
	p.value = ui.slider(&p.c, id + 1, 0, 66, W, 30, "S", p.value, 0, 1)
	rows := []string{"a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p"}
	if ui.list(&p.c, id + 2, 0, 96, W, 60, rows, 0, &p.scroll) >= 0 do p.clicks += 1
	p.hovered |= p.c.over
	p.c.over = over
}

@(private = "file")
page_frame :: proc(p: ^Page, pointer: ui.Pointer) {
	c := &p.c
	c.pointer = pointer
	c.over, p.hovered = false, false
	names := []string{"The first of eight", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"}   // 88 high, wider than 80
	under(p, 100)
	switch p.kind {
	case .Dropdown: p.choice = ui.dropdown(c, 7, 5, 5, 120, 18, names, p.choice)
	case .Menu:
		if c.pointer.right_pressed && !ui.pointer_held(c) do ui.menu_open(c, 7)
		if got := ui.menu(c, 7, 5, 23, names, nil, nil); got >= 0 do p.choice = got
	case .Picker: p.color = ui.color_field(c, 7, 0, 5, 45, "", p.color)
	}
	under(p, 200)
	ui.overlays(c)
}

@(private = "file")
page_click :: proc(p: ^Page, x, y: int) {
	page_frame(p, {x = x, y = y, down = true, pressed = true})
	page_frame(p, {x = x, y = y, down = true})
	page_frame(p, {x = x, y = y, released = true})
	page_frame(p, {x = x, y = y})
}

@(private = "file")
page_open :: proc(p: ^Page) {
	if p.kind == .Menu do page_frame(p, {x = 20, y = 12, right_pressed = true})
	else do page_click(p, 20, 12)
	page_frame(p, {x = 20, y = 12})
}

@(private = "file")
is_open :: proc(p: ^Page) -> bool { return p.c.open_id != 0 || p.c.picker.id != 0 }

@(test)
an_open_list_has_the_pointer :: proc(t: ^testing.T) {
	fb := make([]u32, W * H)
	defer delete(fb)
	for kind in Kind {
		p := Page{kind = kind, value = 0.5, color = {0.5, 0.2, 0.1}}
		p.c = {framebuffer = fb, w = W, h = H}

		// Rows (or the picker's square) over the button, the slider and the list.
		for y in ([3]int{40, 81, 100}) {
			page_open(&p)
			testing.expectf(t, is_open(&p), "%v opens", kind)
			page_frame(&p, {x = 80, y = y})
			testing.expectf(t, !p.hovered, "%v: nothing under it lights up at %d", kind, y)
			page_frame(&p, {x = 80, y = y, wheel = -1})
			page_frame(&p, {x = 80, y = y, right_pressed = true})
			testing.expectf(t, is_open(&p), "%v: a right click on it leaves it open", kind)
			choice, color := p.choice, p.color
			page_click(&p, 80, y)
			testing.expectf(t, p.choice != choice || p.color != color, "%v takes the click at %d", kind, y)
			testing.expectf(t, p.clicks == 0 && p.value == 0.5 && p.scroll == 0 && p.c.active == 0,
				"%v at %d: under it %d clicks, slider %v, scroll %d", kind, y, p.clicks, p.value, p.scroll)
			if kind == .Picker do page_click(&p, W - 5, H - 5)
			testing.expectf(t, !is_open(&p), "%v is shut", kind)
		}

		// Outside: left or right, on each of the three, it only shuts.
		for y in ([3]int{40, 81, 100}) do for right in ([2]bool{false, true}) {
			page_open(&p)
			choice, color := p.choice, p.color
			page_frame(&p, {x = 220, y = y, wheel = -1})
			if right do page_frame(&p, {x = 220, y = y, right_pressed = true})
			else do page_click(&p, 220, y)
			testing.expectf(t, !is_open(&p), "%v: a click outside shuts it", kind)
			testing.expectf(t, p.clicks == 0 && p.value == 0.5 && p.scroll == 0 && p.choice == choice && p.color == color,
				"%v: a click outside at %d does nothing else", kind, y)
			page_frame(&p, {x = 220, y = y})
		}

		// Shut, the pointer is the page's again.
		page_click(&p, 220, 40)
		testing.expectf(t, p.clicks == 1, "%v: the button works once it is shut: %d", kind, p.clicks)
	}
}

// Pressed again, a drop-down's own button shuts it and takes its list off the screen.
@(test)
a_dropdown_shut_by_its_button_leaves_no_list :: proc(t: ^testing.T) {
	fb := make([]u32, W * H)
	defer delete(fb)
	p := Page{value = 0.5}
	p.c = {framebuffer = fb, w = W, h = H}
	page_open(&p)
	page_click(&p, 20, 12)
	testing.expect(t, !is_open(&p) && !p.c.overlay.active, "shut, and its list gone")
	page_click(&p, 80, 40)
	testing.expect(t, p.clicks == 1 && p.choice == 0, "a click where the list was is the button's")
}

// A list whose button is no longer drawn (its tab went) shuts, so it cannot hold the pointer for ever.
@(test)
a_list_without_its_button_shuts :: proc(t: ^testing.T) {
	fb := make([]u32, W * H)
	defer delete(fb)
	p := Page{value = 0.5}
	p.c = {framebuffer = fb, w = W, h = H}
	page_open(&p)
	ui.overlays(&p.c)
	testing.expect(t, !is_open(&p) && !ui.menu_held(&p.c), "the list shut")
}

// An open box takes the pointer from what lies under it; its own controls keep it, and a slider
// already being dragged goes on over it.
@(test)
an_open_box_has_the_pointer_over_it :: proc(t: ^testing.T) {
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H, tip_avoid = {100, 0, 200, 200}}
	c.pointer = {x = 150, y = 20, down = true, pressed = true}
	_ = ui.button(&c, 1, 0, 10, W, 20, "Under")
	testing.expect(t, c.active == 0 && !c.over, "the button under the box is not pressed")
	c.in_box = true
	_ = ui.button(&c, 2, 120, 10, 60, 20, "On it")
	c.in_box = false
	testing.expect_value(t, c.active, 2)
	c.active = 0

	c.pointer = {x = 90, y = 50, down = true, pressed = true}
	v := ui.slider(&c, 3, 0, 40, W, 20, "S", 0, 0, 1)
	c.pointer = {x = 150, y = 50, down = true}
	dragged := ui.slider(&c, 3, 0, 40, W, 20, "S", v, 0, 1)
	testing.expectf(t, dragged > v, "the drag goes on over the box: %v then %v", v, dragged)
}

// The whole window: File, Export and the shelf's menu lie over the view, and none of their clicks
// reach it; a click on the view with one open only shuts it.
@(test)
menus_over_the_view :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	PW, PH :: 1024, 640
	fb := make([]u32, PW * PH)
	defer delete(fb)
	old_shelf, old_picture := app.shelf_open, app.want_save_picture
	defer app.shelf_open, app.want_save_picture = old_shelf, old_picture
	app.shelf_open = true
	c := ui.Context{framebuffer = fb, w = PW, h = PH, pointer = {x = -1, y = -1}}

	// One frame as the main loop runs it: whether the view may use the pointer, then the interface.
	frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, p: ui.Pointer) -> (views: bool) {
		c.pointer = p
		views = !app.not_the_views(c, p.x, p.y, c.w, c.h)
		_ = app.draw_panel(c, s, h, 0)
		return
	}
	click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, x, y: int) -> (views: bool) {
		views |= frame(c, s, h, {x = x, y = y, down = true, pressed = true})
		views |= frame(c, s, h, {x = x, y = y, down = true})
		views |= frame(c, s, h, {x = x, y = y, released = true})
		return
	}
	v := app.view_area(PW, PH)
	vx, vy := v.x + v.w / 2, v.y + v.h / 2
	testing.expect(t, click(&c, &s, &h, vx, vy), "with nothing open the view has the click")

	file_x, file_y := panellayout.TOP_FILE_X + 5, panellayout.TOP_BUTTON_Y + 5
	click(&c, &s, &h, file_x, file_y)
	testing.expect_value(t, c.open_id, app.ID_FILE)
	testing.expect(t, !frame(&c, &s, &h, {x = vx, y = vy, wheel = 1}), "the wheel is not the view's")
	testing.expect(t, !click(&c, &s, &h, vx, vy), "the click that shuts File is not the view's")
	testing.expect_value(t, c.open_id, 0)
	testing.expect(t, frame(&c, &s, &h, {x = vx, y = vy}), "after it the view has the pointer again")

	// File > Export > Picture, whose row lies over the view.
	click(&c, &s, &h, file_x, file_y)
	click(&c, &s, &h, file_x, panellayout.TOP_H + int(app.File_Row.Export) * ui.ROW_H + 4)
	frame(&c, &s, &h, {x = -1, y = -1})
	testing.expect_value(t, c.open_id, app.ID_EXPORT_MENU)
	x, y := app.export_menu_x + 10, app.export_menu_y + int(app.Export_Row.Picture) * ui.ROW_H + 4
	testing.expect(t, !app.ui_covers(x, y, PW, PH), "the row lies over the view")
	app.want_save_picture = false
	testing.expect(t, !click(&c, &s, &h, x, y), "the row's click is not the view's")
	frame(&c, &s, &h, {x = -1, y = -1})
	testing.expect(t, app.want_save_picture && c.open_id == 0, "the row acts and the menu shuts")

	// The shelf's right-click menu, opened low in the shelf, where its list goes up from the pointer.
	// Fold the tray so the last point in the list still forces an upward menu.
	old_tray := app.tray_open
	defer app.tray_open = old_tray
	app.tray_open = false
	sx, sy := 20, panellayout.SHELF_ROW_Y + 5
	for low in ([2]bool{false, true}) {
		yy := panellayout.tray_top(PH, app.tray_open) - app.QUICK_H - 8 if low else sy
		frame(&c, &s, &h, {x = sx, y = yy, right_pressed = true})
		frame(&c, &s, &h, {x = sx, y = yy})
		testing.expectf(t, c.open_id == app.ID_THING_MENU, "a right click on the shelf at %d opens its menu", yy)
		testing.expect(t, !frame(&c, &s, &h, {x = vx, y = vy, right_pressed = true}), "a right click on the view only shuts it")
		testing.expect_value(t, c.open_id, 0)
		frame(&c, &s, &h, {x = -1, y = -1})
	}
}

// The frame that takes a choice draws the drop-down too, with the new name on it.
@(test)
a_dropdown_is_drawn_when_its_choice_arrives :: proc(t: ^testing.T) {
	fb := make([]u32, W * H)
	defer delete(fb)
	p := Page{value = 0.5}
	p.c = {framebuffer = fb, w = W, h = H}
	page_open(&p)
	page_frame(&p, {x = 80, y = 40, down = true, pressed = true})
	page_frame(&p, {x = 80, y = 40, released = true})
	testing.expect_value(t, p.choice, 0)
	for &px in fb do px = 0
	page_frame(&p, {x = 80, y = 40})
	testing.expect(t, p.choice > 0, "the choice arrives")
	testing.expect(t, fb[14 * W + 60] != 0, "and the drop-down is there")
}

// Opened at the bottom edge of a list that scrolls: the page brings it into view a frame later.
@(test)
a_dropdown_without_room_yet_stays_open :: proc(t: ^testing.T) {
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H}
	clip := ui.Rect{0, 0, W, 100}
	names := []string{"One", "Two", "Three"}
	c.pointer = {x = 20, y = 95, down = true, pressed = true}
	ui.dropdown(&c, 7, 5, 82, 120, 18, names, 0, &clip)
	ui.overlays(&c)
	testing.expect_value(t, c.open_id, 7)
	c.pointer = {x = 20, y = 95}
	ui.dropdown(&c, 7, 5, 40, 120, 18, names, 0, &clip)   // scrolled up
	ui.overlays(&c)
	testing.expect(t, c.open_id == 7 && fb[(40 + 18 + 5) * W + 20] != 0, "its list shows")
	for _ in 0 ..< 2 {   // scrolled out again: it shuts and lets the pointer go
		ui.dropdown(&c, 7, 5, 82, 120, 18, names, 0, &clip)
		ui.overlays(&c)
	}
	testing.expect(t, c.open_id == 0 && !ui.menu_held(&c), "shut")
}
