// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the colour field's picker: open, pick, Escape, a click outside, undo and room.
package tests

import "core:testing"
import "src:scene"
import "src:ui"

// A colour field 140 wide at (5, 5): its swatch is the 40 x 14 box at its top right.
@(private = "file")
CP_SWATCH_X :: 5 + 140 - 20
@(private = "file")
CP_START :: [3]f32{0.5, 0.1, 0.1}

@(private = "file")
cp_field :: proc(c: ^ui.Context, color: [3]f32) -> [3]f32 {
	c.modal = ui.color_picker_open(c)   // as the main loop does: an open picker owns the pointer
	out := ui.color_field(c, 60, 5, 5, 140, "Colour", color)
	ui.overlays(c)
	return out
}

@(private = "file")
cp_open :: proc(c: ^ui.Context, color: [3]f32) -> [3]f32 {
	c.pointer = {x = CP_SWATCH_X, y = 10, down = true, pressed = true}
	out := cp_field(c, color)
	c.pointer = {x = CP_SWATCH_X, y = 10, released = true}
	return cp_field(c, out)
}

// A press then a drag inside the picker's square, at fractions of its width and height.
@(private = "file")
cp_square_at :: proc(c: ^ui.Context, color: [3]f32, fx, fy: f32, pressed: bool) -> [3]f32 {
	b := ui.color_picker_rect(c, c.picker.anchor)
	x := b.x + ui.PAD + int(fx * f32(ui.PICKER_SQUARE - 1))
	y := b.y + ui.PAD + int(fy * f32(ui.PICKER_SQUARE - 1))
	c.pointer = {x = x, y = y, down = true, pressed = pressed}
	return cp_field(c, color)
}

@(test)
colour_swatch_click_opens_the_picker :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 200)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 200}
	color := cp_open(&c, CP_START)
	testing.expect(t, ui.color_picker_open(&c) && c.picker.id == 60, "a click on the swatch opens its picker")
	testing.expect(t, color == CP_START, "opening changes nothing")
	b := ui.color_picker_rect(&c, c.picker.anchor)
	testing.expect(t, b.x >= 0 && b.y >= 0 && b.x + b.w <= 200 && b.y + b.h <= 200, "the picker is on screen")
	testing.expect(t, fb[(b.y + b.h / 2) * 200 + b.x + ui.PAD + 1] != 0, "the overlay drew the square")
}

@(test)
colour_picker_pick_changes_the_colour_and_folds :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 200)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 200}
	color := cp_open(&c, CP_START)
	color = cp_square_at(&c, color, 1, 0, true)   // top right: the hue at full vivid and light
	testing.expect(t, color != CP_START, "a press in the square changes the colour")
	testing.expect(t, color[0] > 0.9 && color[1] < 0.1 && color[2] < 0.1, "it keeps the red hue, fully vivid and light")
	testing.expect(t, !ui.color_picking(&c), "the first change starts its own undo step")
	color = cp_square_at(&c, color, 0, 0.5, false)   // dragged to the left middle: a grey
	testing.expect(t, abs(color[0] - color[1]) < 1e-4 && abs(color[1] - color[2]) < 1e-4, "the left edge is grey")
	testing.expect(t, ui.color_picking(&c), "later changes fold into that step")
	// The strip's bottom is the hue all the way round, back to red; the presets set a colour outright.
	b := ui.color_picker_rect(&c, c.picker.anchor)
	c.pointer = {x = b.x + 2 * ui.PAD + ui.PICKER_SQUARE + 2, y = b.y + b.h - 2 * ui.PAD - ui.PICKER_PRESET_H - 1, down = true, pressed = true}
	color = cp_field(&c, color)
	testing.expect(t, c.picker.hsv[0] > 350, "the strip sets the hue")
	c.pointer = {x = b.x + ui.PAD + 1, y = b.y + b.h - ui.PAD - 2, down = true, pressed = true}
	color = cp_field(&c, color)
	testing.expect(t, ui.linear_rgb_u32(color) == ui.PRESET_SRGB[0], "the first preset is the Paint tray's red")
	testing.expect(t, ui.color_picker_open(&c), "picking keeps the picker open")
}

@(test)
colour_picker_escape_restores :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 200)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 200}
	color := cp_open(&c, CP_START)
	color = cp_square_at(&c, color, 0.3, 0.3, true)
	c.pointer = {}
	c.text_input.cancel = true
	color = cp_field(&c, color)
	c.text_input.cancel = false
	testing.expect(t, color == CP_START, "Escape puts back the colour it opened with")
	testing.expect(t, !ui.color_picker_open(&c), "Escape shuts it")
}

@(test)
colour_picker_outside_click_keeps :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 200)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 200}
	color := cp_open(&c, CP_START)
	color = cp_square_at(&c, color, 0.8, 0.2, true)
	picked := color
	c.pointer = {x = 195, y = 195, down = true, pressed = true}
	color = cp_field(&c, color)
	testing.expect(t, color == picked && !ui.color_picker_open(&c), "a click outside keeps the colour and shuts it")
	// Untouched afterwards: the field gives back exactly what it was given.
	c.pointer = {x = 195, y = 195}
	testing.expect(t, cp_field(&c, picked) == picked, "no drift once shut")
	// Opened and shut without a pick: nothing changes at all.
	color = cp_open(&c, CP_START)
	c.pointer = {x = 195, y = 195, down = true, pressed = true}
	testing.expect(t, cp_field(&c, color) == CP_START, "open and shut leaves the colour exactly")
}

@(test)
colour_picker_shuts_when_its_field_goes :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 200)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 200}
	_ = cp_open(&c, CP_START)
	ui.overlays(&c)   // a frame without the colour field: its tab or thing went
	testing.expect(t, !ui.color_picker_open(&c), "a picker without its field shuts")
}

// Look passes dragging = (down && !pressed) || color_picking: one picker session, one undo step.
@(test)
colour_picker_session_is_one_undo_step :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 200)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 200}
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m := scene.add_material(&s, scene.Material{color = CP_START, roughness = 0.5})
	apply :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, m: scene.Material_ID, color: [3]f32) {
		mat := s.materials[m]
		mat.color = color
		scene.set_material(s, h, m, mat, dragging = c.pointer.down && !c.pointer.pressed || ui.color_picking(c))
	}
	// An earlier change to the same material is a step of its own.
	mat := s.materials[m]
	mat.roughness = 0.9
	scene.set_material(&s, &h, m, mat)
	color := cp_open(&c, s.materials[m].color)
	for fx in ([]f32{0.2, 0.5, 0.9}) {
		color = cp_square_at(&c, color, fx, 0.4, true)   // separate clicks in one session
		apply(&c, &s, &h, m, color)
	}
	c.pointer = {x = 195, y = 195, down = true, pressed = true}
	color = cp_field(&c, color)
	apply(&c, &s, &h, m, color)
	testing.expect_value(t, h.at, 2)
	testing.expect(t, scene.undo(&s, &h) && s.materials[m].color == CP_START && s.materials[m].roughness == 0.9,
		"one undo takes back the whole picker session and nothing before it")
}

@(test)
colour_picker_stays_inside_the_window_at_its_edges :: proc(t: ^testing.T) {
	c := ui.Context{w = 640, h = 360}
	anchors := []ui.Rect{
		{600, 10, 40, 14},    // right edge
		{10, 340, 40, 14},    // bottom edge
		{600, 340, 40, 14},   // bottom right corner
		{-30, 0, 40, 14},     // a swatch partly off the left edge
	}
	for a in anchors {
		b := ui.color_picker_rect(&c, a)
		testing.expectf(t, b.x >= 0 && b.y >= 0 && b.x + b.w <= c.w && b.y + b.h <= c.h, "%v: picker %v is inside", a, b)
		testing.expectf(t, b.w == ui.PICKER_W && b.h == ui.PICKER_H, "%v: whole size", a)
	}
	b := ui.color_picker_rect(&c, {10, 100, 40, 14})
	testing.expect(t, b.x >= 54 && b.y == 100, "with room it opens beside the swatch, clear of it")
}
