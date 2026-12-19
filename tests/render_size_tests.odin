// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for Render!'s picture size: the sizes each choice gives, the fit into the window,
// and the list in the Sky tab's tray.
package tests

import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(test)
render_size_choices_give_the_view_multiples_and_fixed_sizes :: proc(t: ^testing.T) {
	want := [app.Render_Size][2]int {
		.View = {640, 360}, .View_2x = {1280, 720}, .View_4x = {2560, 1440},
		.HD = {1280, 720}, .Full_HD = {1920, 1080}, .UHD = {3840, 2160},
	}
	for size in app.Render_Size {
		w, h := app.render_size_pixels(size, 640, 360)
		testing.expectf(t, [2]int{w, h} == want[size], "%v in a 640x360 view is %v, got %dx%d", size, want[size], w, h)
	}
	// A new session renders at the view's size, as before.
	testing.expect(t, app.Render_Size{} == .View, "the first choice is the view's own size")
}

@(test)
render_size_multiples_never_pass_the_pixel_limit :: proc(t: ^testing.T) {
	w, h := app.render_size_pixels(.View_4x, 1600, 900)   // 4x would be 6400x3600
	testing.expectf(t, w == 3200 && h == 1800, "4x of a big view falls back to 2x, got %dx%d", w, h)
	w, h = app.render_size_pixels(.View_4x, 4096, 4096)
	testing.expectf(t, w == 4096 && h == 4096, "a huge view stays at its own size, got %dx%d", w, h)
	w, h = app.render_size_pixels(.View_2x, 4096, 4096)
	testing.expectf(t, w == 4096 && h == 4096, "2x of a huge view stays at its own size, got %dx%d", w, h)
	for size in app.Render_Size {
		for view in ([?][2]int{{8, 8}, {640, 360}, {1920, 1080}, {8192, 8192}}) {
			rw, rh := app.render_size_pixels(size, view.x, view.y)
			testing.expectf(t, rw * rh <= max(app.RENDER_MAX_PIXELS, view.x * view.y),
				"%v in %v stays within the limit, got %dx%d", size, view, rw, rh)
		}
	}
}

@(test)
render_fit_rect_keeps_the_shape_and_centres :: proc(t: ^testing.T) {
	x, y, w, h := app.fit_rect(3840, 2160, 640, 360)
	testing.expectf(t, x == 0 && y == 0 && w == 640 && h == 360, "the same shape fills the window, got %d,%d %dx%d", x, y, w, h)
	x, y, w, h = app.fit_rect(1920, 1080, 800, 600)   // wider than the window
	testing.expectf(t, x == 0 && y == 75 && w == 800 && h == 450, "a wide picture gets bars above and below, got %d,%d %dx%d", x, y, w, h)
	x, y, w, h = app.fit_rect(600, 1200, 640, 360)    // taller than the window
	testing.expectf(t, x == 230 && y == 0 && w == 180 && h == 360, "a tall picture gets bars at the sides, got %d,%d %dx%d", x, y, w, h)
	x, y, w, h = app.fit_rect(0, 0, 640, 360)
	testing.expectf(t, w == 0 && h == 0, "an empty picture fits nowhere, got %dx%d", w, h)
}

@(test)
render_fit_picture_averages_blocks_and_blacks_the_bars :: proc(t: ^testing.T) {
	// 4x2 shrunk to 2x1: each pixel is the mean of its 2x2 block.
	src := [8]u32{0x000000, 0xFFFFFF, 0x100000, 0x300000,
	              0xFFFFFF, 0x000000, 0x100000, 0x300000}
	dst := [2]u32{0xDEAD, 0xBEEF}
	app.fit_picture(src[:], 4, 2, dst[:], 2, 1)
	testing.expectf(t, dst[0] == 0x7F7F7F, "black and white average to grey, got %06x", dst[0])
	testing.expectf(t, dst[1] == 0x200000, "each channel is averaged alone, got %06x", dst[1])

	// A 2x2 white picture in a 4x2 window: bars at the sides, white in the middle.
	white := [4]u32{0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF}
	wide: [8]u32
	for &p in wide do p = 0x123456
	app.fit_picture(white[:], 2, 2, wide[:], 4, 2)
	testing.expectf(t, wide == [8]u32{0, 0xFFFFFF, 0xFFFFFF, 0, 0, 0xFFFFFF, 0xFFFFFF, 0}, "bars are black, got %x", wide)

	// A buffer too small for its size is left alone, not read past its end.
	small := [1]u32{0x42}
	app.fit_picture(white[:], 4, 4, small[:], 1, 1)
	testing.expectf(t, small[0] == 0x42, "a short picture is not read, got %x", small[0])

	// The same size copies the picture.
	same: [4]u32
	app.fit_picture(src[:4], 2, 2, same[:], 2, 2)
	testing.expectf(t, same == [4]u32{0x000000, 0xFFFFFF, 0x100000, 0x300000}, "the same size is a copy, got %x", same)
}

@(test)
render_size_list_fits_the_tray_and_its_names_fit_the_list :: proc(t: ^testing.T) {
	testing.expect(t, panellayout.render_size_fits(panellayout.MIN_W), "the list fits the smallest window beside the helper")
	testing.expect(t, panellayout.RENDER_SIZE_Y_IN + panellayout.RENDER_SIZE_H <= panellayout.TRAY_H, "the list stays inside the tray")
	testing.expect(t, panellayout.RENDER_SIZE_LABEL_Y_IN + ui.GLYPH_H <= panellayout.RENDER_SIZE_Y_IN, "the label clears the list")
	testing.expect(t, ui.text_width(panellayout.RENDER_SIZE_LABEL) <= panellayout.RENDER_SIZE_W, "the label is no wider than the list")
	names := app.RENDER_SIZE_NAMES
	for name in names {
		testing.expectf(t, ui.text_width(name) + ui.PAD + 14 <= panellayout.RENDER_SIZE_W, "%q fits beside the arrow", name)
	}
}

@(test)
render_size_is_chosen_from_the_sky_tray :: proc(t: ^testing.T) {
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	tab_before, size_before := app.panel_tab, app.render_size
	defer app.panel_tab, app.render_size = tab_before, size_before
	app.panel_tab = panellayout.TAB_SKY
	app.render_size = .View
	frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, p: ui.Pointer) {
		c.pointer = p
		_ = app.draw_tray(c, s, h, 0, nil, "", false)
		ui.overlays(c)
	}

	bx := panellayout.stamp_x(3) + 2 + 10
	by := panellayout.tray_y(360) + panellayout.RENDER_SIZE_Y_IN + 5
	frame(&c, &s, &h, {x = bx, y = by, down = true, pressed = true})
	testing.expect(t, c.open_id == app.ID_RENDER_SIZE, "a press opens the picture-size list")
	frame(&c, &s, &h, {x = bx, y = by, released = true})

	// The tray is at the window's bottom, so the list opens upwards: its last row is just above.
	row_y := panellayout.tray_y(360) + panellayout.RENDER_SIZE_Y_IN - ui.ROW_H / 2
	frame(&c, &s, &h, {x = bx, y = row_y, down = true, pressed = true})
	frame(&c, &s, &h, {x = bx, y = row_y, released = true})
	frame(&c, &s, &h, {x = -1, y = -1})
	testing.expectf(t, app.render_size == .UHD, "the last row is 3840 x 2160, got %v", app.render_size)
	testing.expect(t, c.open_id == 0, "choosing closes the list")

	// On another tab the tray has no size list.
	app.panel_tab = panellayout.TAB_ADD
	frame(&c, &s, &h, {x = bx, y = by, down = true, pressed = true})
	testing.expect(t, c.open_id != app.ID_RENDER_SIZE, "the list belongs to the Sky tab")
	frame(&c, &s, &h, {x = bx, y = by, released = true})
}
