// SPDX-License-Identifier: GPL-2.0-or-later
// Bugs seen on screen before 1.4: tooltips that turned to garbage or covered controls, keys and
// edit-panel text over other text, cut labels, number labels that did not take typing, and the
// sphere without a Radius.
package tests

import "core:fmt"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

// A hint made with the frame's temp memory still reads the same after that memory is reused.
@(test)
tooltip_keeps_its_text_past_the_frame :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = 10, y = 10}}
	ui.tooltip(&c, 0, 0, 40, 40, fmt.tprintf("Open the drawer on %s", "Textures"))
	free_all(context.temp_allocator)
	_ = fmt.tprintf("%s", "something else that takes the same memory")
	testing.expect_value(t, c.tooltip_text, "Open the drawer on Textures")
}

// Wherever its control is, the hint stays whole on screen and off the control; beside a tool
// button it starts where it is told, level with the button.
@(test)
tooltip_box_stays_on_screen_and_off_its_control :: proc(t: ^testing.T) {
	c := ui.Context{w = 640, h = 360}
	long := "Textures: click again to fold the drawer away for a bigger picture"
	controls := []ui.Rect{{4, 20, 36, 34}, {4, 300, 36, 34}, {600, 0, 40, 18}, {0, 0, 640, 360 - 4}, {300, 170, 40, 18}}
	for r in controls {
		for beside in ([]int{-1, 198}) {
			box := ui.tooltip_box(&c, r, long, beside)
			testing.expectf(t, box.x >= 0 && box.y >= 0 && box.x + box.w <= c.w && box.y + box.h <= c.h, "%v: %v leaves the screen", r, box)
			overlap := box.x < r.x + r.w && r.x < box.x + box.w && box.y < r.y + r.h && r.y < box.y + box.h
			if r.w < c.w do testing.expectf(t, !overlap, "%v: %v covers it", r, box)
		}
	}
	box := ui.tooltip_box(&c, {4, 100, 36, 34}, long, 198)
	testing.expectf(t, box.x == 198 && box.y < 134 && box.y + box.h > 100, "beside the drawer, level with the button: %v", box)
	// Too long for the screen: it wraps, every line inside the box.
	narrow := ui.Context{w = 200, h = 360}
	box = ui.tooltip_box(&narrow, {0, 100, 30, 30}, long)
	for line in ui.tooltip_lines(long, box.w - 2 * ui.PAD) do testing.expectf(t, ui.text_width(line) <= box.w - 2 * ui.PAD, "%q sticks out of %v", line, box)
	testing.expect(t, box.x + box.w <= 200, "the wrapped hint fits the narrow screen")
}

// The keys list's longest key and its description do not run into each other: the description
// column starts past the widest key.
@(test)
keys_list_text_does_not_overlap :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	pairs := []ui.Help_Pair{{"Type a number", "while dragging: that exact distance"}, {"Double-click", "editing: pick an edge or face loop"}}
	scroll := 0
	ui.help_panel(&c, 1, 0, 0, 330, 100, "Keys", pairs, &scroll)
	// the pixel column just past "Type a number" holds no text on its row
	x := ui.PAD + 1 + ui.text_width("Type a number")
	row_y := 18 + 3
	for y in row_y ..< row_y + ui.GLYPH_H do testing.expectf(t, fb[y * 640 + x] != ui.COLORS.dim && fb[y * 640 + x] != ui.COLORS.key, "text at %d,%d", x, y)
}

// A click on a number field's label starts typing, as a click on its number does; a drag on the
// label still drags.
@(test)
number_label_click_types_and_drag_drags :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	v := f32(1)
	frame :: proc(c: ^ui.Context, v: ^f32, x: int, pressed, down, released: bool) {
		c.pointer = {x = x, y = 19, pressed = pressed, down = down, released = released}
		v^ = ui.drag_number(c, 7, 10, 10, 120, 18, "X", v^, -100, 100, 0.1)
	}
	frame(&c, &v, 14, true, true, false)
	frame(&c, &v, 14, false, false, true)
	testing.expect(t, c.focus_id == 7, "a click on the label types")
	ui.clear_number_focus(&c)
	frame(&c, &v, 14, true, true, false)
	frame(&c, &v, 34, false, true, false)
	frame(&c, &v, 34, false, false, true)
	testing.expectf(t, c.focus_id == 0 && abs(v - 3) < 1e-4, "a drag on the label moves the value (%v) and does not type", v)
}

// The sphere's size row has a Radius, which sets its radius at the size it shows.
@(test)
sphere_has_a_radius_field :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	v := scene.Node_Values{kind = scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), xform = {scale = {2, 2, 2}}}
	y := 100
	x := panellayout.CONTENT_X + 4
	c.pointer = {x = x, y = y + 9, pressed = true, down = true}
	app.shape_size_row(&c, &v, y)
	c.pointer = {x = x + 10, y = y + 9, down = true}
	app.shape_size_row(&c, &v, y)
	r := v.kind.(scene.Shape).(scene.Sphere).radius
	testing.expectf(t, abs(r - 1.1) < 1e-4, "dragging Radius 10 px grows the shown radius 0.2: radius %v", r)
}

// The edit panel's labels fit (X-ray among them) with nothing over its first lines.
@(test)
edit_panel_labels_fit :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // edit mode is program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mid := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	id := scene.add_node(&s, "Box", scene.Shape(scene.Mesh_Ref{mesh = mid}), {}, 0)
	app.edit_enter(&s, id)
	defer app.edit_leave()
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	_ = app.edit_panel(&c, &s, &h, panellayout.CONTENT_X, panellayout.CONTENT_W)
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
}

// With a box open, a control under it shows no tip, and a tip of a control beside it is laid
// clear of the box when there is room.
@(test)
tooltip_keeps_off_an_open_box :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	c.tip_avoid = {200, 30, 300, 110}
	c.pointer = {x = 250, y = 60}
	ui.tooltip(&c, 240, 50, 40, 20, "under the box")
	testing.expect(t, c.tooltip_text == "", "a control under the box shows no tip")
	c.in_box = true   // the box's own control
	ui.tooltip(&c, 240, 50, 40, 20, "on the box")
	c.in_box = false
	testing.expect(t, c.tooltip_text == "on the box", "a control of the box itself keeps its tip")
	// A drawer button at the box's left: the hint above would run over the box, so it goes elsewhere.
	r := ui.Rect{100, 100, 90, 18}
	box := ui.tooltip_box(&c, r, "Export the level, its game folder, and play it")
	overlaps := box.x < c.tip_avoid.x + c.tip_avoid.w && c.tip_avoid.x < box.x + box.w && box.y < c.tip_avoid.y + c.tip_avoid.h && c.tip_avoid.y < box.y + box.h
	testing.expectf(t, !overlaps, "the tip %v keeps off the box %v", box, c.tip_avoid)
	testing.expectf(t, box.w == 0 || box.y >= c.tip_avoid.y + c.tip_avoid.h || box.y + box.h <= c.tip_avoid.y || box.x + box.w <= c.tip_avoid.x,
		"it is clear of the box, or not shown: %v", box)
}

// Behind the close-confirm box (which holds everything) a dropdown still draws, dimmed, and takes
// no click.
@(test)
dropdown_behind_a_holding_box_draws_dimmed :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 100)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 100, modal_all = true, modal = true}
	c.pointer = {x = 20, y = 15, pressed = true, down = true}
	got := ui.dropdown(&c, 9, 10, 10, 120, 18, []string{"Quake", "UT99"}, 1)
	testing.expect(t, got == 1 && c.open_id == 0, "it keeps its choice and does not open")
	drawn := false
	for v in fb[15 * 200 + 12:][:100] do if v != 0 do drawn = true
	testing.expect(t, drawn, "it is drawn, not gone")
}
