// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the cartoon look: light cut into flat bands in the working view and the
// raytracer, saved with the scene, switched from the Sky tab's tray.
package tests

import "core:math"
import "core:strings"
import "core:testing"
import app "src:."
import "src:maths"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:trace"
import "src:ui"

@(test)
cel_light_rounds_up_to_flat_steps_and_keeps_the_colour :: proc(t: ^testing.T) {
	near :: proc(a, b: f32) -> bool { return abs(a - b) < 1e-4 }
	testing.expect(t, scene.cel_light({0.5, 0.5, 0.5}, 0) == scene.Vec3{0.5, 0.5, 0.5}, "no bands leaves light alone")
	testing.expect(t, scene.cel_light({0, 0, 0}, 3) == scene.Vec3{}, "no light stays dark")
	for l, i in ([?]f32{0.01, 0.2, 0.33, 0.34, 0.6, 0.9, 1.0, 1.2}) {
		want := [?]f32{1.0 / 3, 1.0 / 3, 1.0 / 3, 2.0 / 3, 2.0 / 3, 1, 1, 4.0 / 3}
		got := scene.cel_light({l, l, l}, 3)
		testing.expectf(t, near(got.x, want[i]), "light %v in 3 bands is %v, got %v", l, want[i], got.x)
	}
	warm := scene.cel_light({0.8, 0.4, 0.2}, 2)   // the brightest channel sets the step
	testing.expectf(t, near(warm.x, 1) && near(warm.y, 0.5) && near(warm.z, 0.25), "the light's colour is kept, got %v", warm)
}

@(test)
cel_bands_are_off_by_default_and_clamped :: proc(t: ^testing.T) {
	testing.expect(t, scene.cel_bands({}) == 0, "a new sky has no cartoon look")
	testing.expect(t, scene.cel_bands({cel_bands = 4}) == 0, "bands alone do not turn it on")
	testing.expect(t, scene.cel_bands({cel = true}) == scene.CEL_BANDS_DEFAULT, "on with no number is three bands")
	testing.expect(t, scene.cel_bands({cel = true, cel_bands = 99}) == scene.CEL_BANDS_MAX, "too many is the most")
	testing.expect(t, scene.cel_bands({cel = true, cel_bands = 1}) == scene.CEL_BANDS_MIN, "too few is the least")
}

@(test)
cel_working_view_shades_in_a_few_levels :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	levels :: proc(s: ^scene.Scene) -> int {
		seen: [dynamic]f32
		defer delete(seen)
		for i in 0 ..< 200 {   // normals all round a circle through the sun
			a := f32(i) * 0.0314159
			c := raster.shade_point(s, {1, 1, 1}, maths.normalize(maths.Vec3{math.cos(a), math.sin(a), 0.3}), {})
			found := false
			for v in seen do if abs(v - c.x) < 1e-4 do found = true
			if !found do append(&seen, c.x)
		}
		return len(seen)
	}
	smooth := levels(&s)
	s.sky.cel, s.sky.cel_bands = true, 3
	banded := levels(&s)
	testing.expectf(t, smooth > 50, "smooth light has many levels, got %d", smooth)
	testing.expectf(t, banded >= 2 && banded <= 5, "three bands give a handful of levels, got %d", banded)
	// The look is part of what the working view caches by.
	on := raster.scene_signature(&s)
	s.sky.cel = false
	testing.expect(t, raster.scene_signature(&s) != on, "switching the look redraws the working view")
}

@(test)
cel_render_has_far_fewer_shades_and_off_is_untouched :: proc(t: ^testing.T) {
	W, H :: 48, 48
	render :: proc(s: ^scene.Scene, out: []u32) {
		r := trace.make_renderer(W, H, max_passes = 8)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		trace.resolve(&r, out)
	}
	shades :: proc(p: []u32) -> int {
		seen: map[u32]bool
		defer delete(seen)
		for v in p do seen[v] = true
		return len(seen)
	}
	s := scene.default_scene()
	defer scene.destroy(&s)
	smooth, again, banded: [W * H]u32
	render(&s, smooth[:])
	s.sky.cel_bands = 2   // a number with the look off changes nothing
	scene.touch(&s)
	render(&s, again[:])
	testing.expect(t, smooth == again, "with the look off the render is the same picture")
	s.sky.cel = true
	scene.touch(&s)
	render(&s, banded[:])
	testing.expect(t, banded != smooth, "the cartoon look changes the render")
	testing.expectf(t, shades(banded[:]) * 2 < shades(smooth[:]), "two bands give far fewer shades: %d against %d", shades(banded[:]), shades(smooth[:]))
}

@(test)
cel_is_saved_with_the_scene_and_old_files_open_without_it :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	plain := scenefile.write(&a)
	defer delete(plain)
	testing.expect(t, !strings.contains(plain, "cartoon"), "a scene without the look writes no cartoon line")
	old: scene.Scene
	ok, msg := scenefile.read(plain, &old)
	testing.expectf(t, ok && !old.sky.cel, "a file without the line opens with the look off: %s", msg)
	scene.destroy(&old)

	a.sky.cel, a.sky.cel_bands = true, 4
	text := scenefile.write(&a)
	defer delete(text)
	testing.expect(t, strings.contains(text, "cartoon bands 4"), "the look is one plain line")
	b: scene.Scene
	ok, msg = scenefile.read(text, &b)
	testing.expectf(t, ok && b.sky.cel && b.sky.cel_bands == 4, "the look comes back: %s", msg)
	scene.destroy(&b)

	for bad in ([?]string{"cartoon bands 1\n", "cartoon bands 9\n", "cartoon bands x\n", "cartoon stripes 3\n"}) {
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
cel_controls_fit_the_tray_and_work :: proc(t: ^testing.T) {
	testing.expect(t, panellayout.cel_fits(panellayout.MIN_W), "the cartoon controls fit the smallest window beside the helper")
	testing.expect(t, panellayout.CEL_BANDS_Y_IN + panellayout.CEL_BANDS_H <= panellayout.TRAY_H, "they stay inside the tray")
	testing.expect(t, panellayout.CEL_TOGGLE_Y_IN + panellayout.CEL_TOGGLE_H <= panellayout.CEL_BANDS_Y_IN, "the switch clears the list")
	testing.expect(t, app.ID_CEL != app.ID_RENDER_SIZE && app.ID_CEL_BANDS != app.ID_RENDER_SIZE && app.ID_CEL != app.ID_CEL_BANDS, "the ids are their own")
	names := app.CEL_BAND_NAMES
	for name in names do testing.expectf(t, ui.text_width(name) + ui.PAD + 14 <= panellayout.CEL_BANDS_W, "%q fits beside the arrow", name)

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
	frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, x, y: int, pressed, released: bool) {
		c.pointer = {x = x, y = y, down = pressed, pressed = pressed, released = released}
		_ = app.draw_tray(c, s, h, 0, nil, "", false)
		ui.overlays(c)
	}
	click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, x, y: int) {
		frame(c, s, h, x, y, true, false)
		frame(c, s, h, x, y, false, true)
		frame(c, s, h, -1, -1, false, false)
	}
	x := panellayout.cel_x() + 8
	ty := panellayout.tray_y(360)
	click(&c, &s, &h, x, ty + panellayout.CEL_TOGGLE_Y_IN + 6)
	testing.expect(t, s.sky.cel, "a click on Cartoon look turns it on")
	testing.expectf(t, h.at == 1, "that is one undo step, at %d", h.at)
	scene.undo(&s, &h)
	testing.expect(t, !s.sky.cel, "undo turns it off again")

	// The list opens upwards from the tray; its last row is five bands, and choosing turns the look on.
	click(&c, &s, &h, x, ty + panellayout.CEL_BANDS_Y_IN + 6)
	testing.expect(t, c.open_id == app.ID_CEL_BANDS, "a click opens the list of bands")
	click(&c, &s, &h, x, ty + panellayout.CEL_BANDS_Y_IN - ui.ROW_H / 2)
	testing.expectf(t, s.sky.cel && s.sky.cel_bands == 5, "the last row is five bands and turns the look on, got %v %d", s.sky.cel, s.sky.cel_bands)
}
