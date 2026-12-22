// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the Sky tab's sun aim dome, colour/strength controls, Sun from here
// and the compact layout that fits a 640 x 360 window.
package tests

import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private)
sun_ui_vec_near :: proc(a, b: scene.Vec3, eps: f32) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

// Each part of the Light tab (Sun, Sky, Lamps) fits a 640 x 360 drawer under the row of parts,
// with no two controls overlapping and every label fitting.
@(test)
light_parts_fit_a_360_drawer_without_overlap :: proc(t: ^testing.T) {
	W := panellayout.CONTENT_W
	testing.expectf(t, panellayout.tray_y(360) == 316, "the tray top is 316, got %d", panellayout.tray_y(360))
	testing.expect(t, panellayout.LIGHT_PART_Y + panellayout.LIGHT_PART_H <= panellayout.LIGHT_BODY_Y, "the parts row clears the part's rows")
	for name in panellayout.LIGHT_PART_NAMES do testing.expectf(t, ui.text_width(name) + 4 <= W / 3 - 2, "%q fits its third of the row", name)
	Row :: struct { y, h: int }
	parts := [3][]Row{
		{{panellayout.SKY_DOME_Y, panellayout.SKY_DOME_H}, {panellayout.SKY_SUN_DISC_Y, panellayout.SKY_ROW_H},
		 {panellayout.SKY_GLOW_Y, panellayout.SKY_ROW_H}, {panellayout.SKY_FROM_HERE_Y, panellayout.SKY_FROM_HERE_H},
		 {panellayout.SKY_COLOR_Y, ui.COLOR_FIELD_H}, {panellayout.SKY_STRENGTH_Y, panellayout.SKY_STRENGTH_H}},
		{{panellayout.SKY_TOP_Y, ui.COLOR_FIELD_H}, {panellayout.SKY_HORIZON_Y, ui.COLOR_FIELD_H},
		 {panellayout.SKY_HORIZ_Y, panellayout.SKY_ROW_H}, {panellayout.SKY_HAZE_Y, panellayout.SKY_ROW_H}},
		{{panellayout.LAMP_LIST_Y, panellayout.LAMP_LIST_H}, {panellayout.LAMP_HUE_Y, panellayout.LAMP_ROW_H},
		 {panellayout.LAMP_VIVID_Y, panellayout.LAMP_ROW_H}, {panellayout.LAMP_BRIGHT_Y, panellayout.LAMP_ROW_H},
		 {panellayout.LAMP_SIZE_Y, panellayout.LAMP_ROW_H}, {panellayout.LAMP_SPOT_Y, panellayout.LAMP_ROW_H}},
	}
	ends := [3]int{panellayout.SUN_LAST_ROW_END, panellayout.SKY_LAST_ROW_END, panellayout.LAMPS_LAST_ROW_END}
	for rows, p in parts {
		for r, i in rows {
			testing.expectf(t, r.y >= panellayout.LIGHT_BODY_Y && r.y + r.h <= panellayout.tray_y(360),
				"Light part %d row %d at %d..%d stays in the 360 drawer", p, i, r.y, r.y + r.h)
			if i > 0 do testing.expectf(t, rows[i - 1].y + rows[i - 1].h <= r.y, "Light part %d rows %d and %d do not overlap", p, i - 1, i)
		}
		last := rows[len(rows) - 1]
		testing.expectf(t, last.y + last.h == ends[p], "Light part %d's last row end is right", p)
	}

	// Slider labels and values fit the 142 px rows, and labels fit their buttons.
	for name in ([?]string{panellayout.SKY_STRENGTH_LABEL, panellayout.SKY_GLOW_LABEL, panellayout.SKY_HORIZ_LABEL, panellayout.SKY_HAZE_LABEL, "Bright", "Vivid", "Size", "Spot"}) {
		testing.expectf(t, W - ui.slider_name_width(name) - ui.SLIDER_VALUE_W - 2 * ui.PAD >= 8, "the %s track has room", name)
	}
	testing.expectf(t, ui.text_width(panellayout.SKY_FROM_HERE_LABEL) <= W - 6, "Sun from here fits its full-width button")
	for name in ([?]string{panellayout.SKY_COLOR_LABEL, panellayout.SKY_TOP_LABEL, panellayout.SKY_HORIZON_LABEL}) {
		testing.expectf(t, ui.text_width(name) + 40 <= W, "the %s label clears the colour swatch", name)
	}
	testing.expect(t, ui.text_width(panellayout.LAMPS_NONE_LINE) <= W, "the no-lamps line fits the drawer")
}

@(private)
sun_ui_fb :: proc() -> []u32 {
	return make([]u32, 640 * 360)
}

@(test)
sun_ui_dome_drags_heading_height_and_folds_undo :: proc(t: ^testing.T) {
	fb := sun_ui_fb()
	defer delete(fb)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	n := scene.find_node(&s, s.nodes[1].id)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	_ = app.sky_tab(&c, &s, &h, 0, n)

	original := s.lights[0]
	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	y := panellayout.SKY_DOME_Y
	cx := X + W / 2
	cy := y + panellayout.SKY_DOME_H / 2
	c.pointer = ui.Pointer{x = cx, y = cy, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, n)
	want_u := f32(cx - X) / f32(W - 1)
	want_v := f32(cy - y) / f32(panellayout.SKY_DOME_H - 1)
	want := scene.sun_direction_from_dome(want_u, want_v)
	testing.expectf(t, sun_ui_vec_near(s.lights[0].dir, want, 1e-4),
		"pressing the dome aims at the pointer, got %v want %v", s.lights[0].dir, want)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1 && h.edits[0].is_sun, "a dome press is one sun undo step, at %d", h.at)
	testing.expectf(t, c.active == app.SKY_DOME_ID, "the dome holds the active pointer id, got %d", c.active)

	// Dragging to another point updates the sun live and folds into the same step.
	dx := X + W / 4
	dy := y + panellayout.SKY_DOME_H / 4
	c.pointer = ui.Pointer{x = dx, y = dy, down = true}
	_ = app.sky_tab(&c, &s, &h, 0, n)
	want2 := scene.sun_direction_from_dome(f32(dx - X) / f32(W - 1), f32(dy - y) / f32(panellayout.SKY_DOME_H - 1))
	testing.expectf(t, sun_ui_vec_near(s.lights[0].dir, want2, 1e-4),
		"dragging the dome updates the sun, got %v want %v", s.lights[0].dir, want2)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1, "the dome drag folds into one undo step, at %d", h.at)

	// Dragging outside the dome clamps to its edge and keeps the same step.
	c.pointer = ui.Pointer{x = X + W + 40, y = y - 40, down = true}
	_ = app.sky_tab(&c, &s, &h, 0, n)
	testing.expectf(t, sun_ui_vec_near(s.lights[0].dir, scene.sun_direction_from_dome(1, 0), 1e-4),
		"dragging outside clamps to the dome corner, got %v", s.lights[0].dir)
	testing.expectf(t, h.at == 1, "clamped dragging stays one step, at %d", h.at)

	c.pointer = ui.Pointer{x = dx, y = dy, released = true}
	_ = app.sky_tab(&c, &s, &h, 0, n)
	testing.expectf(t, c.active == 0, "releasing the dome clears the active id, got %d", c.active)
	scene.undo(&s, &h)
	testing.expectf(t, s.lights[0] == original, "undo puts the old sun back")
}

@(test)
sun_ui_colour_strength_and_from_here_are_live_with_undo :: proc(t: ^testing.T) {
	fb := sun_ui_fb()
	defer delete(fb)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	original := s.lights[0]

	// Hue slider of the Sun colour field.
	hue_name_w := ui.slider_name_width("Hue")
	hue_tx := X + hue_name_w + ui.PAD
	hue_tw := max(W - hue_name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	hue_y := panellayout.SKY_COLOR_Y + ui.COLOR_ROW_Y + ui.COLOR_ROW_H / 2
	c.pointer = ui.Pointer{x = hue_tx + hue_tw * 3 / 4, y = hue_y, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, s.lights[0].color != original.color, "editing the colour field changes the sun colour: %v", s.lights[0].color)
	testing.expectf(t, h.at == 1 && h.edits[0].is_sun, "the colour edit is one sun undo step, at %d", h.at)
	c.pointer = ui.Pointer{x = hue_tx + hue_tw * 3 / 4, y = hue_y, released = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	scene.undo(&s, &h)
	testing.expectf(t, s.lights[0] == original, "undo restores the sun after a colour edit")

	// Strength slider: starting at 1, drag to about 1.5, then down to about 0.5.
	name_w := ui.slider_name_width(panellayout.SKY_STRENGTH_LABEL)
	stx := X + name_w + ui.PAD
	stw := max(W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	sy := panellayout.SKY_STRENGTH_Y + panellayout.SKY_STRENGTH_H / 2
	c.pointer = ui.Pointer{x = stx + stw * 3 / 4, y = sy, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	first := s.lights[0].color
	testing.expectf(t, abs(max(first.r, first.g, first.b) - 1.5) < 0.05,
		"dragging Strength up sets max colour near 1.5, got %v", first)
	testing.expectf(t, h.at == 1, "the Strength press starts one sun step, at %d", h.at)
	// The hue ratios stay the same while brightness scales.
	testing.expectf(t, abs(first.g / first.r - original.color.g / original.color.r) < 1e-3,
		"Strength keeps the sun's hue, got %v from %v", first, original.color)

	c.pointer = ui.Pointer{x = stx + stw / 4, y = sy, down = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	second := s.lights[0].color
	testing.expectf(t, abs(max(second.r, second.g, second.b) - 0.5) < 0.05,
		"dragging Strength down sets max colour near 0.5, got %v", second)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1, "the Strength drag folds into one undo step, at %d", h.at)
	c.pointer = ui.Pointer{x = stx + stw / 4, y = sy, released = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	scene.undo(&s, &h)
	testing.expectf(t, s.lights[0] == original, "undo restores the sun after a Strength drag")

	// Sun from here: press does nothing, release puts the sun behind the camera, colour kept.
	cam_dir := scene.sun_from_camera(s.camera)
	before_color := s.lights[0].color
	btn_x := X + W / 2
	btn_y := panellayout.SKY_FROM_HERE_Y + panellayout.SKY_FROM_HERE_H / 2
	c.pointer = ui.Pointer{x = btn_x, y = btn_y, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, h.at == 0 && s.lights[0].dir == original.dir, "pressing Sun from here has not fired yet")
	c.pointer = ui.Pointer{x = btn_x, y = btn_y, released = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, sun_ui_vec_near(s.lights[0].dir, cam_dir, 1e-4),
		"Sun from here aims the sun behind the camera, got %v want %v", s.lights[0].dir, cam_dir)
	testing.expectf(t, s.lights[0].color == before_color, "Sun from here keeps the sun colour")
	testing.expectf(t, h.at == 1 && len(h.edits) == 1 && h.edits[0].is_sun, "Sun from here is one sun undo step, at %d", h.at)
	scene.undo(&s, &h)
	testing.expectf(t, s.lights[0] == original, "undo restores the sun after Sun from here")
}

@(test)
sun_ui_empty_lights_uses_white_and_creates_a_sun :: proc(t: ^testing.T) {
	fb := sun_ui_fb()
	defer delete(fb)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	// Drawing with no lights must not crash: it shows the default white sun at the dome centre.
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	cy := panellayout.SKY_DOME_Y + panellayout.SKY_DOME_H / 2
	c.pointer = ui.Pointer{x = X + W / 2, y = cy, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, len(s.lights) == 1, "aiming the dome gives an empty scene its sun")
	if len(s.lights) == 1 {
		testing.expectf(t, s.lights[0].color == {1, 1, 1}, "a scene with no light starts with a white sun, got %v", s.lights[0].color)
		want := scene.sun_direction_from_dome(f32(W / 2) / f32(W - 1), f32(panellayout.SKY_DOME_H / 2) / f32(panellayout.SKY_DOME_H - 1))
		testing.expectf(t, sun_ui_vec_near(s.lights[0].dir, want, 1e-4),
			"the created sun takes the dome direction, got %v want %v", s.lights[0].dir, want)
	}
	testing.expectf(t, h.at == 1 && len(h.edits) == 1 && h.edits[0].is_sun, "creating the sun is one undo step, at %d", h.at)
}
