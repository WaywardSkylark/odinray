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

@(test)
sun_ui_rows_fit_a_360_drawer_without_overlap :: proc(t: ^testing.T) {
	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	testing.expectf(t, panellayout.CONTENT_Y == 58, "content starts at 58, got %d", panellayout.CONTENT_Y)
	testing.expectf(t, panellayout.tray_y(360) == 316, "the tray top is 316, got %d", panellayout.tray_y(360))

	testing.expectf(t, panellayout.SKY_DOME_Y == panellayout.CONTENT_Y, "the dome starts at the content row, got %d", panellayout.SKY_DOME_Y)
	testing.expectf(t, panellayout.SKY_DOME_H >= 40 && panellayout.SKY_DOME_H <= 48,
		"the dome is 40..48 px tall, got %d", panellayout.SKY_DOME_H)
	testing.expectf(t, panellayout.SKY_ROW_H == 16, "sky rows are 16 px tall, got %d", panellayout.SKY_ROW_H)
	testing.expectf(t, panellayout.SKY_DOME_Y + panellayout.SKY_DOME_H <= panellayout.SKY_SUN_DISC_Y, "the dome clears Sun disc")
	testing.expectf(t, panellayout.SKY_SUN_DISC_Y + panellayout.SKY_ROW_H <= panellayout.SKY_GLOW_Y, "Sun disc clears Glow")
	testing.expectf(t, panellayout.SKY_GLOW_Y + panellayout.SKY_ROW_H <= panellayout.SKY_HORIZ_Y, "Glow clears Horiz")
	testing.expectf(t, panellayout.SKY_HORIZ_Y + panellayout.SKY_ROW_H <= panellayout.SKY_HAZE_Y, "Horiz clears Haze")
	testing.expectf(t, panellayout.SKY_HAZE_Y + panellayout.SKY_ROW_H <= panellayout.SKY_FROM_HERE_Y, "Haze clears Sun from here")
	testing.expectf(t, panellayout.SKY_FROM_HERE_Y + panellayout.SKY_FROM_HERE_H <= panellayout.SKY_COLOR_Y,
		"Sun from here clears the colour field")
	testing.expectf(t, panellayout.SKY_COLOR_Y + ui.COLOR_FIELD_H <= panellayout.SKY_STRENGTH_Y,
		"the colour field clears Strength")
	testing.expectf(t, panellayout.SKY_STRENGTH_Y + panellayout.SKY_STRENGTH_H <= panellayout.SKY_EXPOSURE_Y,
		"Strength clears Exposure")
	testing.expectf(t, panellayout.SKY_EXPOSURE_Y + panellayout.SKY_EXPOSURE_H <= panellayout.SKY_HINT_Y,
		"Exposure clears the render-quality hint")
	testing.expectf(t, panellayout.SKY_HINT_Y + ui.GLYPH_H == panellayout.SKY_LAST_ROW_END,
		"the last row end covers the single hint line")
	testing.expectf(t, panellayout.SKY_LAST_ROW_END <= 312,
		"the last Sky row ends at or above 312, got %d", panellayout.SKY_LAST_ROW_END)
	testing.expectf(t, panellayout.SKY_LAST_ROW_END <= panellayout.tray_y(360),
		"the last Sky row stays above the tray")

	// Every control rect is inside the 142 px content width and clears the tray.
	rows := [?]int{
		panellayout.SKY_DOME_Y,
		panellayout.SKY_SUN_DISC_Y,
		panellayout.SKY_GLOW_Y,
		panellayout.SKY_HORIZ_Y,
		panellayout.SKY_HAZE_Y,
		panellayout.SKY_FROM_HERE_Y,
		panellayout.SKY_COLOR_Y,
		panellayout.SKY_STRENGTH_Y,
		panellayout.SKY_EXPOSURE_Y,
	}
	heights := [?]int{
		panellayout.SKY_DOME_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_FROM_HERE_H,
		ui.COLOR_FIELD_H,
		panellayout.SKY_STRENGTH_H,
		panellayout.SKY_EXPOSURE_H,
	}
	for y, i in rows {
		testing.expectf(t, y >= panellayout.CONTENT_Y && y + heights[i] <= panellayout.tray_y(360),
			"Sky control %d at %d..%d stays in the 360 drawer", i, y, y + heights[i])
		if i > 0 {
			testing.expectf(t, rows[i - 1] + heights[i - 1] <= y,
				"Sky controls %d and %d do not overlap", i - 1, i)
		}
	}

	// Slider labels and values fit the 142 px rows, and labels fit their buttons.
	strength_name_w := ui.slider_name_width(panellayout.SKY_STRENGTH_LABEL)
	strength_track_w := W - strength_name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD
	testing.expectf(t, strength_track_w >= 8, "the Strength track has room, got %d", strength_track_w)
	exposure_name_w := ui.slider_name_width(panellayout.SKY_EXPOSURE_LABEL)
	exposure_track_w := W - exposure_name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD
	testing.expectf(t, exposure_track_w >= 8, "the Exposure track has room, got %d", exposure_track_w)
	testing.expectf(t, ui.text_width(panellayout.SKY_FROM_HERE_LABEL) <= W - 6,
		"Sun from here fits its full-width button")
	testing.expectf(t, ui.text_width(panellayout.SKY_COLOR_LABEL) + 40 <= W,
		"the Sun label clears the colour swatch")
	testing.expectf(t, ui.text_width(panellayout.SKY_HINT_LINE1) <= W,
		"the render-quality hint fits the drawer")
	testing.expectf(t, X >= panellayout.CONTENT_X && X + W <= panellayout.CONTENT_X + panellayout.CONTENT_W,
		"the Sky content width is the drawer's inner width")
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
