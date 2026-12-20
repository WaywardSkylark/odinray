// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for typing a value into a slider's number.
package tests

import "core:testing"
import "src:panellayout"
import "src:scene"
import "src:ui"

// A slider 150 wide at (5, 5): its number field is the last ui.SLIDER_VALUE_W pixels.
@(private = "file")
SF_X :: 5 + 150 - ui.SLIDER_VALUE_W + 10
@(private = "file")
SF_Y :: 14

@(private = "file")
sf_slider :: proc(c: ^ui.Context, v: f32) -> f32 {
	return ui.slider(c, 40, 5, 5, 150, 18, "Size", v, 0, 10)
}

// Click the number, type text, then one more frame with the keys given (Enter, Escape or none).
@(private = "file")
sf_type :: proc(c: ^ui.Context, v: f32, text: string) -> f32 {
	v := v
	c.pointer = {x = SF_X, y = SF_Y, down = true, pressed = true}
	v = sf_slider(c, v)
	c.pointer = {x = SF_X, y = SF_Y, released = true}
	v = sf_slider(c, v)
	c.pointer = {x = SF_X, y = SF_Y}
	c.text_input.bytes = transmute([]u8)text
	v = sf_slider(c, v)
	c.text_input.bytes = nil
	return v
}

@(test)
slider_number_types_and_commits_with_enter :: proc(t: ^testing.T) {
	fb := make([]u32, 180 * 40)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 40}
	v := sf_type(&c, 2, "7.5")
	testing.expect(t, c.focus_id == 40 && v == 2, "typing shows in the field and leaves the value until it commits")
	c.text_input.submit = true
	v = sf_slider(&c, v)
	c.text_input.submit = false
	testing.expect_value(t, v, f32(7.5))
	testing.expect(t, c.focus_id == 0 && !c.number_focus, "Enter ends typing")
}

@(test)
slider_number_commits_on_a_click_elsewhere :: proc(t: ^testing.T) {
	fb := make([]u32, 180 * 60)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 60}
	v := sf_type(&c, 2, "4")
	c.pointer = {x = 20, y = 50, down = true, pressed = true}
	v = sf_slider(&c, v)
	testing.expect_value(t, v, f32(4))
	testing.expect(t, c.focus_id == 0, "a click elsewhere ends typing")
}

@(test)
slider_number_escape_cancels :: proc(t: ^testing.T) {
	fb := make([]u32, 180 * 40)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 40}
	v := sf_type(&c, 2, "9")
	c.text_input.cancel = true
	v = sf_slider(&c, v)
	c.text_input.cancel = false
	testing.expect_value(t, v, f32(2))
	testing.expect(t, c.focus_id == 0, "Escape ends typing")
}

@(test)
slider_number_clamps_to_the_range_and_ignores_nonsense :: proc(t: ^testing.T) {
	fb := make([]u32, 180 * 40)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 40}
	v := sf_type(&c, 2, "250")
	c.text_input.submit = true
	v = sf_slider(&c, v)
	testing.expect_value(t, v, f32(10))
	c.text_input.submit = false
	v = sf_type(&c, v, "-3")
	c.text_input.submit = true
	v = sf_slider(&c, v)
	testing.expect_value(t, v, f32(0))
	c.text_input.submit = false
	v = sf_type(&c, 5, "abc")
	c.text_input.submit = true
	v = sf_slider(&c, v)
	c.text_input.submit = false
	testing.expect_value(t, v, f32(5))
}

@(test)
slider_track_still_drags :: proc(t: ^testing.T) {
	fb := make([]u32, 180 * 40)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 40}
	// The track runs from after the name to before the number field.
	track_end := 5 + 150 - ui.SLIDER_VALUE_W - ui.PAD
	c.pointer = {x = track_end + 5, y = SF_Y, down = true, pressed = true}
	v := sf_slider(&c, 2)
	testing.expect(t, v == 2 && c.active == 0, "a press on the number does not drag")
	c.pointer = {x = track_end - 1, y = SF_Y, down = true, pressed = true}
	v = sf_slider(&c, 2)
	testing.expect(t, v > 9.5 && c.active == 40, "a press at the track's end drags to near the top")
	c.pointer = {x = track_end - 1, y = SF_Y, released = true}
	_ = sf_slider(&c, v)
	testing.expect(t, c.focus_id == 0, "dragging never starts typing")
}

// The tabs pass dragging = down && !pressed to their set_* call: each typed commit is its own step.
@(test)
slider_number_commit_is_one_undo_step :: proc(t: ^testing.T) {
	fb := make([]u32, 180 * 40)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 40}
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m := scene.add_material(&s, scene.Material{roughness = 0.5})
	for text in ([]string{"0.2", "0.9"}) {
		mat := s.materials[m]
		mat.roughness = sf_type(&c, mat.roughness, text)
		c.text_input.submit = true
		mat.roughness = sf_slider(&c, mat.roughness)
		c.text_input.submit = false
		scene.set_material(&s, &h, m, mat, dragging = c.pointer.down && !c.pointer.pressed)
	}
	testing.expect_value(t, h.at, 2)
	testing.expect(t, scene.undo(&s, &h) && s.materials[m].roughness == 0.2, "undo takes back the last typed value only")
}

// The number field takes no room from the track: at the narrowest slider (Rig's Frame beside Play)
// and with the longest names on a full row, the track keeps its width and ends before the field.
@(test)
slider_field_fits_the_narrowest_rows :: proc(t: ^testing.T) {
	Row :: struct { w: int, name: string }
	rows := []Row{
		{panellayout.CONTENT_W - panellayout.RIG_PLAY_W - panellayout.RIG_BTN_GAP, "Frame"},
		{panellayout.CONTENT_W, panellayout.SKY_EXPOSURE_LABEL},
		{panellayout.CONTENT_W, panellayout.SKY_STRENGTH_LABEL},
		{panellayout.CONTENT_W, "Opacity"},
		{panellayout.CONTENT_W - 22, "Hue"},
	}
	for row in rows {
		track := row.w - ui.slider_name_width(row.name) - ui.SLIDER_VALUE_W - 2 * ui.PAD
		testing.expectf(t, track >= 16, "%s: a %d px slider keeps a %d px track", row.name, row.w, track)
	}
}
