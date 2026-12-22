// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the Render drawer: its rows fit a 360 px window, and its Exposure slider's range in
// stops, tooltip text, live sky updates and one-step undo while dragging.
package tests

import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(test)
render_rows_fit_above_the_tray_without_overlap :: proc(t: ^testing.T) {
	W := panellayout.CONTENT_W
	ys := [?]int{
		panellayout.RENDER_QUALITY_Y,
		panellayout.RENDER_SIZE_Y,
		panellayout.RENDER_EXPOSURE_Y,
		panellayout.RENDER_CEL_Y,
		panellayout.RENDER_BANDS_Y,
		panellayout.RENDER_OUTLINE_Y,
		panellayout.RENDER_SAVE_Y,
		panellayout.RENDER_FOLDER_Y,
		panellayout.RENDER_HINT_Y,
	}
	hs := [?]int{
		panellayout.RENDER_ROW_H, panellayout.RENDER_ROW_H, panellayout.RENDER_ROW_H, panellayout.RENDER_ROW_H,
		panellayout.RENDER_ROW_H, panellayout.RENDER_ROW_H, panellayout.RENDER_SAVE_H, app.EXPORT_LINE_H, ui.GLYPH_H,
	}
	for y, i in ys {
		testing.expectf(t, y >= panellayout.CONTENT_Y && y + hs[i] <= panellayout.tray_y(360),
			"Render row %d at %d..%d stays in the 360 drawer", i, y, y + hs[i])
		if i > 0 do testing.expectf(t, ys[i - 1] + hs[i - 1] <= y, "Render rows %d and %d do not overlap", i - 1, i)
	}
	testing.expect(t, ys[len(ys) - 1] + hs[len(hs) - 1] == panellayout.RENDER_LAST_ROW_END, "the last row end matches the hint")

	// Range is -3..+5 stops, and the labels and values fit.
	testing.expectf(t, panellayout.RENDER_EXPOSURE_MIN == -3, "Exposure starts at -3 stops, got %v", panellayout.RENDER_EXPOSURE_MIN)
	testing.expectf(t, panellayout.RENDER_EXPOSURE_MAX == 5, "Exposure ends at +5 stops, got %v", panellayout.RENDER_EXPOSURE_MAX)
	name_w := ui.slider_name_width(panellayout.RENDER_EXPOSURE_LABEL)
	testing.expectf(t, W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD >= 8, "the Exposure track has room")
	for name in app.QUALITY_NAMES do testing.expectf(t, ui.text_width(name) + 4 <= W / 3 - 2, "%q fits its third of the row", name)
	list_w := W - panellayout.RENDER_LIST_LABEL_W
	testing.expect(t, ui.text_width(panellayout.RENDER_SIZE_LABEL) + 2 <= panellayout.RENDER_LIST_LABEL_W, "Size fits before its list")
	testing.expect(t, ui.text_width(panellayout.RENDER_BANDS_LABEL) + 2 <= panellayout.RENDER_LIST_LABEL_W, "Bands fits before its list")
	for name in app.RENDER_SIZE_NAMES do testing.expectf(t, ui.text_width(name) + ui.PAD + 14 <= list_w, "%q fits beside the arrow", name)
	for name in app.CEL_BAND_NAMES do testing.expectf(t, ui.text_width(name) + ui.PAD + 14 <= list_w, "%q fits beside the arrow", name)
	for text in ([?]string{panellayout.CEL_LABEL, panellayout.OUTLINE_LABEL}) do testing.expectf(t, ui.text_width(text) + 18 <= W, "%q fits its switch", text)
	testing.expect(t, ui.text_width(panellayout.RENDER_SAVE_LABEL) + 6 <= W, "Save picture fits its button")
	testing.expect(t, ui.text_width(panellayout.RENDER_HINT_LINE) <= W, "the hint fits the drawer")
}

@(test)
exposure_id_does_not_collide_with_other_render_controls :: proc(t: ^testing.T) {
	id := app.RENDER_EXPOSURE_ID
	used := [?]int{app.RENDER_QUALITY_ID, app.RENDER_QUALITY_ID + 1, app.RENDER_QUALITY_ID + 2, app.RENDER_SAVE_ID,
		app.ID_RENDER_SIZE, app.ID_CEL, app.ID_CEL_BANDS, app.ID_OUTLINE, app.SKY_DOME_ID, app.SKY_STRENGTH_ID}
	for other in used do testing.expectf(t, id != other, "Exposure id %d collides with %d", id, other)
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

	_ = app.render_tab(&c, &s, &h, 0, nil)
	original := s.sky
	testing.expectf(t, s.sky.exposure == 0, "a new scene starts at 0 exposure, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 0, "drawing with 0 exposure adds no undo step, at %d", h.at)

	X := panellayout.CONTENT_X
	W := panellayout.CONTENT_W
	name_w := ui.slider_name_width(panellayout.RENDER_EXPOSURE_LABEL)
	tx := X + name_w + ui.PAD
	tw := max(W - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	y := panellayout.RENDER_EXPOSURE_Y + panellayout.RENDER_ROW_H / 2

	// Press at the left end of the track: -3 stops, one sky undo step.
	c.pointer = ui.Pointer{x = tx, y = y, down = true, pressed = true}
	_ = app.render_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure - panellayout.RENDER_EXPOSURE_MIN) < 1e-4,
		"the left end of Exposure is -3 stops, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1 && h.edits[0].is_sky,
		"an Exposure change is one sky undo step, at %d", h.at)
	testing.expectf(t, c.active == app.RENDER_EXPOSURE_ID,
		"the slider holds the active pointer id, got %d", c.active)

	// Drag to the right end: +5 stops, still folded into the same undo step.
	c.pointer = ui.Pointer{x = tx + tw, y = y, down = true}
	_ = app.render_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure - panellayout.RENDER_EXPOSURE_MAX) < 1e-4,
		"the right end of Exposure is +5 stops, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1,
		"dragging Exposure folds into one undo step, at %d", h.at)

	// Drag to the middle: 0..+5 is +1 stop.
	c.pointer = ui.Pointer{x = tx + tw / 2, y = y, down = true}
	_ = app.render_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure - 1) < 0.05,
		"the middle of Exposure is +1 stop, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1,
		"continuing the Exposure drag stays one undo step, at %d", h.at)

	c.pointer = ui.Pointer{x = tx + tw / 2, y = y, released = true}
	_ = app.render_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, c.active == 0, "releasing Exposure clears the active id, got %d", c.active)
	testing.expectf(t, h.at == 1 && len(h.edits) == 1, "releasing adds no undo step, at %d", h.at)

	scene.undo(&s, &h)
	testing.expectf(t, s.sky == original,
		"undo restores the whole sky including exposure 0, got %v", s.sky)

	// 0 stops sits three eighths along the -3..+5 track and changes nothing.
	zero_x := tx + (tw * 3) / 8
	c.pointer = ui.Pointer{x = zero_x, y = y, down = true, pressed = true}
	_ = app.render_tab(&c, &s, &h, 0, nil)
	testing.expectf(t, abs(s.sky.exposure) < 1e-4, "the 0-stop point is three eighths along, got %v", s.sky.exposure)
	testing.expectf(t, h.at == 0, "leaving Exposure at 0 adds no undo step, at %d", h.at)
	c.pointer = ui.Pointer{x = zero_x, y = y, released = true}
	_ = app.render_tab(&c, &s, &h, 0, nil)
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

	_ = app.render_tab(&c, &s, &h, 0, nil)
	c.pointer = ui.Pointer{
		x = panellayout.CONTENT_X + 2,
		y = panellayout.RENDER_EXPOSURE_Y + panellayout.RENDER_ROW_H / 2,
	}
	_ = app.render_tab(&c, &s, &h, 0, nil)
	c.time = 1
	_ = app.render_tab(&c, &s, &h, 0, nil)
	testing.expect(t, c.overlay.tip_active, "the Exposure tooltip appears after the delay")
	testing.expect(t, strings.contains(c.overlay.tip_text, "stops"),
		"the Exposure tooltip mentions stops")
	testing.expect(t, strings.contains(c.overlay.tip_text, "0 normal"),
		"the Exposure tooltip explains 0 is normal")
	testing.expect(t, strings.contains(c.overlay.tip_text, "twice as bright"),
		"the Exposure tooltip explains +1 is twice as bright")
}
