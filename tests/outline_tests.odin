// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the cartoon outline: the line rule, its storage with the scene, the switch in
// the Sky tab's tray, and that the working view and the raytracer draw it in the same places.
package tests

import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:trace"
import "src:ui"

@(test)
outline_darkens_only_where_the_id_changes :: proc(t: ^testing.T) {
	// A 4x3 picture: a 2x2 thing (id 7) at the top left of the sky (0).
	ids := [12]u32{7, 7, 0, 0,
	               7, 7, 0, 0,
	               0, 0, 0, 0}
	px: [12]u32
	for &p in px do p = 0xABCDEF
	scene.draw_outline(px[:], 4, 3, ids[:], 4, 3)
	L :: scene.OUTLINE_COLOR
	P :: u32(0xABCDEF)
	// The line sits on the pixel left of, or above, each change.
	testing.expectf(t, px == [12]u32{P, L, P, P,  L, L, P, P,  P, P, P, P}, "the line follows the thing's edge, got %x", px)

	// One flat id draws nothing, and wrong sizes are left alone.
	flat: [12]u32
	for &p in px do p = P
	scene.draw_outline(px[:], 4, 3, flat[:], 4, 3)
	for p in px do testing.expect(t, p == P, "no change of id, no line")
	scene.draw_outline(px[:], 4, 4, ids[:], 4, 3)
	scene.draw_outline(px[:], 4, 3, ids[:], 8, 8)
	for p in px do testing.expect(t, p == P, "a picture too small for its size is not touched")

	testing.expect(t, scene.outline_width(360) == 1 && scene.outline_width(720) == 2 && scene.outline_width(2160) == 6 && scene.outline_width(8) == 1,
		"the line grows with the picture")
	// A small id picture stretches over a bigger colour picture: 2x1 ids over 8x720 colours.
	two := [2]u32{1, 2}
	big := make([]u32, 8 * 720)
	defer delete(big)
	scene.draw_outline(big, 8, 720, two[:], 2, 1)
	testing.expectf(t, big[1] == 0 && big[2] == L && big[3] == L && big[4] == 0, "a 720-high picture gets a two-pixel line, got %x", big[:8])
}

@(test)
outline_is_saved_with_the_scene_and_old_files_open_without_it :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	plain := scenefile.write(&a)
	defer delete(plain)
	testing.expect(t, !strings.contains(plain, "outline"), "a scene without the outline writes no line for it")
	old: scene.Scene
	ok, msg := scenefile.read(plain, &old)
	testing.expectf(t, ok && !old.sky.outline, "a file without the line opens with the outline off: %s", msg)
	scene.destroy(&old)

	a.sky.outline = true   // without the Cartoon look
	text := scenefile.write(&a)
	defer delete(text)
	testing.expect(t, strings.contains(text, "outline on") && !strings.contains(text, "cartoon"), "the outline is its own plain line")
	b: scene.Scene
	ok, msg = scenefile.read(text, &b)
	testing.expectf(t, ok && b.sky.outline && !b.sky.cel, "the outline comes back, alone: %s", msg)
	scene.destroy(&b)

	for bad in ([?]string{"outline maybe\n", "outline\n", "outline on twice\n"}) {
		joined := strings.concatenate({plain, bad})
		defer delete(joined)
		c: scene.Scene
		ok, msg = scenefile.read(joined, &c)
		testing.expectf(t, !ok, "%q is refused", bad)
		if msg != "" do delete(msg)
		scene.destroy(&c)
	}
}

@(test)
outline_switch_is_in_the_sky_tray_and_is_one_undo_step :: proc(t: ^testing.T) {
	testing.expect(t, panellayout.cel_fits(panellayout.MIN_W), "the cartoon controls with the outline fit the smallest window")
	testing.expect(t, panellayout.CEL_BANDS_W + 2 <= panellayout.OUTLINE_X_IN, "the switch clears the list of bands")
	testing.expect(t, ui.text_width(panellayout.OUTLINE_LABEL) + 18 <= panellayout.OUTLINE_W, "the word fits its switch")
	testing.expect(t, app.ID_OUTLINE != app.ID_CEL && app.ID_OUTLINE != app.ID_CEL_BANDS && app.ID_OUTLINE != app.ID_RENDER_SIZE, "the id is its own")

	fb := make([]u32, 640 * 360)
	defer delete(fb)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	tab_before := app.panel_tab
	defer app.panel_tab = tab_before
	app.panel_tab = panellayout.TAB_SKY
	x := panellayout.cel_x() + panellayout.OUTLINE_X_IN + 6
	y := panellayout.tray_y(360) + panellayout.CEL_BANDS_Y_IN + 8
	for p in ([?]ui.Pointer{{x = x, y = y, down = true, pressed = true}, {x = x, y = y, released = true}, {x = -1, y = -1}}) {
		c.pointer = p
		_ = app.draw_tray(&c, &s, &h, 0, nil, "", false)
		ui.overlays(&c)
	}
	testing.expect(t, s.sky.outline && !s.sky.cel, "a click turns the outline on and leaves the Cartoon look alone")
	testing.expectf(t, h.at == 1 && h.edits[0].is_sky, "that is one sky undo step, at %d", h.at)
	scene.undo(&s, &h)
	testing.expect(t, !s.sky.outline, "undo turns it off")
}

@(test)
outline_render_differs_from_plain_only_along_silhouettes_and_matches_the_view :: proc(t: ^testing.T) {
	W, H :: 96, 54
	render :: proc(s: ^scene.Scene, out: []u32) {
		r := trace.make_renderer(W, H, max_passes = 4)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		trace.resolve(&r, out)
	}
	s := scene.default_scene()
	defer scene.destroy(&s)
	plain, lined, want: [W * H]u32
	render(&s, plain[:])
	s.sky.outline = true
	scene.touch(&s)
	render(&s, lined[:])

	// The ids the renderer should have found, asked one ray at a time, give the same lines.
	ids: [W * H]u32
	for y in 0 ..< H {
		for x in 0 ..< W {
			ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / W, (f32(y) + 0.5) / H, f32(W) / f32(H))
			if h, ok := trace.hit_scene(&s, ray); ok do ids[y * W + x] = h.node
		}
	}
	want = plain
	scene.draw_outline(want[:], W, H, ids[:], W, H)
	testing.expect(t, lined == want, "the outlined render is the plain render with lines where the thing under a pixel changes")
	changed := 0
	for p, i in lined {
		if p == plain[i] do continue
		changed += 1
		x, y := i % W, i / W
		edge := ids[y * W + min(x + 1, W - 1)] != ids[i] || ids[min(y + 1, H - 1) * W + x] != ids[i]
		testing.expectf(t, p == scene.OUTLINE_COLOR && edge, "pixel %d,%d changed away from a silhouette", x, y)
	}
	testing.expectf(t, changed > 20 && changed < W * H / 10, "a few pixels changed, all on the lines: %d", changed)

	// The working view draws its lines in the same places, give or take a pixel.
	view := raster.target_make(W, H)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	near, view_lines := 0, 0
	for p in view.color do if p == scene.OUTLINE_COLOR do view_lines += 1
	for p, i in lined {
		if p != scene.OUTLINE_COLOR do continue
		x, y := i % W, i / W
		found := false
		for dy in -2 ..= 2 {
			for dx in -2 ..= 2 {
				xx, yy := x + dx, y + dy
				if xx >= 0 && yy >= 0 && xx < W && yy < H && view.color[yy * W + xx] == scene.OUTLINE_COLOR do found = true
			}
		}
		if found do near += 1
	}
	testing.expectf(t, near * 10 >= changed * 9, "nine in ten of the render's line pixels have a view line beside them: %d of %d", near, changed)
	testing.expectf(t, view_lines * 2 >= changed && view_lines <= changed * 2, "the view has about as much line as the render: %d against %d", view_lines, changed)

	// With the outline off the view has no lines.
	s.sky.outline = false
	scene.touch(&s)
	raster.draw(&view, &s)
	for p in view.color do if p == scene.OUTLINE_COLOR { testing.expect(t, false, "no outline, no line colour in the view"); break }
}
