// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the Sky drawer's Exposure slider: layout in a 360 px window, range in
// stops, menu/tooltip text, live sky updates and one-step undo while dragging.
package tests

import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(test)
exposure_layout_fits_above_the_tray_without_overlap :: proc(t: ^testing.T) {
	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	testing.expectf(t, panellayout.tray_y(360) == 316, "the tray top is 316, got %d", panellayout.tray_y(360))
	testing.expectf(t, panellayout.SKY_DOME_H == 46,
		"the dome is 46 px tall to make room, got %d", panellayout.SKY_DOME_H)
	testing.expectf(t, panellayout.SKY_LAST_ROW_END <= 312,
		"the last Sky row ends at or above 312, got %d", panellayout.SKY_LAST_ROW_END)
	testing.expectf(t, panellayout.SKY_LAST_ROW_END <= panellayout.tray_y(360),
		"the last Sky row stays above the 360 px tray")

	// Exposure sits right under Strength and clears the one-line hint.
	testing.expectf(t, panellayout.SKY_EXPOSURE_Y >= panellayout.SKY_STRENGTH_Y + panellayout.SKY_STRENGTH_H,
		"Strength clears Exposure")
	testing.expectf(t, panellayout.SKY_EXPOSURE_Y - (panellayout.SKY_STRENGTH_Y + panellayout.SKY_STRENGTH_H) <= 2,
		"Exposure is beside Strength")
	testing.expectf(t, panellayout.SKY_EXPOSURE_H == panellayout.SKY_ROW_H,
		"Exposure is a normal sky row, got %d", panellayout.SKY_EXPOSURE_H)
	testing.expectf(t, panellayout.SKY_EXPOSURE_Y + panellayout.SKY_EXPOSURE_H <= panellayout.SKY_HINT_Y,
		"Exposure clears the render-quality hint")
	testing.expectf(t, panellayout.SKY_HINT_Y + ui.GLYPH_H == panellayout.SKY_LAST_ROW_END,
		"the last row end covers the single hint line")
	testing.expectf(t, ui.text_width(panellayout.SKY_HINT_LINE1) <= W,
		"the one-line render-quality hint fits the drawer")

	// Every sky control stays inside the drawer width and above the tray, with no overlap.
	ys := [?]int{
		panellayout.SKY_DOME_Y,
		panellayout.SKY_SUN_DISC_Y,
		panellayout.SKY_GLOW_Y,
		panellayout.SKY_HORIZ_Y,
		panellayout.SKY_HAZE_Y,
		panellayout.SKY_FROM_HERE_Y,
		panellayout.SKY_COLOR_Y,
		panellayout.SKY_STRENGTH_Y,
		panellayout.SKY_EXPOSURE_Y,
		panellayout.SKY_HINT_Y,
	}
	hs := [?]int{
		panellayout.SKY_DOME_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_ROW_H,
		panellayout.SKY_FROM_HERE_H,
		ui.COLOR_FIELD_H,
		panellayout.SKY_STRENGTH_H,
		panellayout.SKY_EXPOSURE_H,
		ui.GLYPH_H,
	}
	for y, i in ys {
		testing.expectf(t, X >= panellayout.CONTENT_X && X + W <= panellayout.CONTENT_X + panellayout.CONTENT_W,
			"Sky row %d fits the drawer width", i)
		testing.expectf(t, y >= panellayout.CONTENT_Y && y + hs[i] <= panellayout.tray_y(360),
			"Sky row %d at %d..%d stays in the 360 drawer", i, y, y + hs[i])
		if i > 0 {
			testing.expectf(t, ys[i - 1] + hs[i - 1] <= y,
				"Sky rows %d and %d do not overlap", i - 1, i)
		}
	}
	testing.expectf(t, ys[len(ys) - 1] + hs[len(hs) - 1] == panellayout.SKY_LAST_ROW_END,
		"the last row end matches the hint")

	// Range is -3..+5 stops, and the slider label and value fit.
	testing.expectf(t, panellayout.SKY_EXPOSURE_MIN == -3, "Exposure starts at -3 stops, got %v", panellayout.SKY_EXPOSURE_MIN)
	testing.expectf(t, panellayout.SKY_EXPOSURE_MAX == 5, "Exposure ends at +5 stops, got %v", panellayout.SKY_EXPOSURE_MAX)
	name_w := ui.slider_name_width(panellayout.SKY_EXPOSURE_LABEL)
	track_w := W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD
	testing.expectf(t, track_w >= 8, "the Exposure track has room, got %d", track_w)
	testing.expectf(t, panellayout.SKY_EXPOSURE_LABEL == "Exposure",
		"the slider is labelled Exposure")
}

@(test)
exposure_id_does_not_collide_with_other_sky_controls :: proc(t: ^testing.T) {
	id := app.SKY_EXPOSURE_ID
	used := [?]int{70, 71, 72, 73, 83, 84, 85, 86, 87}
	for other in used {
		testing.expectf(t, id != other, "Exposure id %d collides with %d", id, other)
	}
	testing.expectf(t, id != app.SKY_DOME_ID, "Exposure id %d collides with the dome", id)
}

@(test)
exposure_slider_covers_stops_and_drag_folds_into_one_sky_undo_step :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}

	_ = app.sky_tab(&c, &s, &h, 0, nil)
	original := s.sky
	testing.expectf(t, s.sky.exposure == 0, "a new scene starts at 0 exposure, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 0, "drawing with 0 exposure adds no undo step, at %d", h.at)

	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	name_w := ui.slider_name_width(panellayout.SKY_EXPOSURE_LABEL)
	tx := X + name_w + ui.PAD
	tw := max(W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	y := panellayout.SKY_EXPOSURE_Y + panellayout.SKY_EXPOSURE_H / 2

	// Press at the left end of the track: -3 stops, one sky undo step.
	c.pointer = ui.Pointer{x = tx, y = y, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure - panellayout.SKY_EXPOSURE_MIN) < 1e-4,
		"the left end of Exposure is -3 stops, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1 && h.edits[0].is_sky,
		"an Exposure change is one sky undo step, at %d", h.at)
	testing.expectf(t, c.active == app.SKY_EXPOSURE_ID,
		"the slider holds the active pointer id, got %d", c.active)

	// Drag to the right end: +5 stops, still folded into the same undo step.
	c.pointer = ui.Pointer{x = tx + tw, y = y, down = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure - panellayout.SKY_EXPOSURE_MAX) < 1e-4,
		"the right end of Exposure is +5 stops, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1,
		"dragging Exposure folds into one undo step, at %d", h.at)

	// Drag to the middle: 0..+5 is +1 stop.
	c.pointer = ui.Pointer{x = tx + tw / 2, y = y, down = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure - 1) < 0.05,
		"the middle of Exposure is +1 stop, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1,
		"continuing the Exposure drag stays one undo step, at %d", h.at)

	c.pointer = ui.Pointer{x = tx + tw / 2, y = y, released = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, c.active == 0, "releasing Exposure clears the active id, got %d", c.active)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1, "releasing adds no undo step, at %d", h.at)

	scene.undo(&s, &h)
	testing.expectf(t, s.sky == original,
		"undo restores the whole sky including exposure 0, got %v", s.sky)

	// 0 stops sits three eighths along the -3..+5 track and changes nothing.
	zero_x := tx + (tw * 3) / 8
	c.pointer = ui.Pointer{x = zero_x, y = y, down = true, pressed = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure) < 1e-4, "the 0-stop point is three eighths along, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 0, "leaving Exposure at 0 adds no undo step, at %d", h.at)
	c.pointer = ui.Pointer{x = zero_x, y = y, released = true}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
}

@(test)
exposure_tooltip_explains_stops :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}

	_ = app.sky_tab(&c, &s, &h, 0, nil)
	c.pointer = ui.Pointer{
		x = panellayout.CONTENT_X + 2,
		y = panellayout.SKY_EXPOSURE_Y + panellayout.SKY_EXPOSURE_H / 2,
	}
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	c.time = 1
	_ = app.sky_tab(&c, &s, &h, 0, nil)
	testing.expect(t, c.overlay.tip_active, "the Exposure tooltip appears after the delay")
	testing.expect(t, strings.contains(c.overlay.tip_text, "stops"),
		"the Exposure tooltip mentions stops")
	testing.expect(t, strings.contains(c.overlay.tip_text, "0 normal"),
		"the Exposure tooltip explains 0 is normal")
	testing.expect(t, strings.contains(c.overlay.tip_text, "twice as bright"),
		"the Exposure tooltip explains +1 is twice as bright")
}
