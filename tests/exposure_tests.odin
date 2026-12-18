// SPDX-License-Identifier: GPL-2.0-or-later
// Picture exposure: the tone curve, the scene file, undo, and both final-image paths.
package tests

import "core:strings"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:trace"

@(private)
exposure_near :: proc(a, b: f32, eps := f32(1e-5)) -> bool {
	return abs(a - b) <= eps
}

@(private)
exposure_vec_near :: proc(a, b: scene.Vec3, eps := f32(1e-5)) -> bool {
	return exposure_near(a.x, b.x, eps) && exposure_near(a.y, b.y, eps) && exposure_near(a.z, b.z, eps)
}

@(test)
exposure_zero_is_exact_and_midtones_double_before_toning :: proc(t: ^testing.T) {
	samples := [?]scene.Vec3{
		{0, 0, 0},
		{0.01, 0.02, 0.04},
		{0.2, 0.25, 0.375},
		{0.8, 0.96, 1},
	}
	for c in samples {
		testing.expectf(t, scene.exposure_color(c, 0) == c, "0 stops returns %v exactly", c)
	}

	mid := scene.exposure_color({0.2, 0.25, 0.375}, 1)
	testing.expect(t, exposure_vec_near(mid, {0.4, 0.5, 0.75}), "below the knee +1 doubles midtones")
	testing.expect(t, exposure_vec_near(scene.exposure_color({0.25, 0.25, 0.25}, -1), {0.125, 0.125, 0.125}),
		"-1 stop halves a midtone")

	safe := scene.exposure_color({-0.5, 0, -0.001}, 1)
	testing.expect(t, safe == {0, 0, 0}, "zero and negative light stay zero when exposed")
	neg := scene.Vec3{-0.5, 0, -0.001}
	testing.expect(t, scene.exposure_color(neg, 0) == neg, "zero stops leaves negative values untouched")
}

@(test)
exposure_bright_end_rolls_off_without_clipping :: proc(t: ^testing.T) {
	white := scene.exposure_color({1, 1, 1}, 1)
	testing.expectf(t, white.x > scene.EXPOSURE_KNEE && white.x < 1 && white.x < scene.EXPOSURE_CEIL + 1e-5,
		"1.0 at +1 stop stays below white: %v", white.x)
	more := scene.exposure_color({1, 1, 1}, 5)
	testing.expectf(t, more.x > white.x && more.x < 1, "+5 stops still approaches the ceiling below 1: %v", more.x)
	gentle := scene.exposure_color({0.5, 0.5, 0.5}, 1).x
	testing.expectf(t, gentle > scene.EXPOSURE_KNEE && gentle < 1,
		"0.5 at +1 stop lands past the knee, below white: %v", gentle)
	testing.expect(t, exposure_vec_near(scene.exposure_color({0.3, 0.3, 0.3}, 1), {0.6, 0.6, 0.6}),
		"0.3 is still below the knee")

	// The curve is monotonic and preserves channel order and neutral greys.
	prev: f32 = -1
	monotonic := true
	for i in 0 ..= 400 {
		x := f32(i) / 100
		v := scene.exposure_color({x, x, x}, 1).x
		if v < prev - 1e-6 do monotonic = false
		prev = v
	}
	testing.expect(t, monotonic, "the shoulder is monotonic")

	warm := scene.exposure_color({0.5, 0.2, 0.1}, 1)
	testing.expect(t, warm.x > warm.y && warm.y > warm.z, "channel order is kept")
	testing.expect(t, exposure_near(warm.y / warm.z, 2, 1e-4), "below the knee the hue ratio is kept")
	gray := scene.exposure_color({0.8, 0.8, 0.8}, 1)
	testing.expect(t, exposure_near(gray.x, gray.y) && exposure_near(gray.y, gray.z), "a neutral grey stays neutral")
}

@(test)
exposure_round_trips_through_the_scene_file :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	plain := scenefile.write(&s)
	defer delete(plain)
	testing.expect(t, !strings.contains(plain, "atmosphere") && !strings.contains(plain, "exposure"),
		"exposure 0 writes no atmosphere line")

	s.sky.exposure = 1.5
	text := scenefile.write(&s)
	defer delete(text)
	testing.expectf(t, strings.contains(text, "atmosphere sun 0 glow 0 horizon 0 haze 0 exposure 1.5"),
		"nonzero exposure writes the atmosphere line with its token: %s", text)
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "an exposed scene reads back: %s", msg)
	if msg != "" do delete(msg)
	testing.expect_value(t, back.sky.exposure, f32(1.5))

	s.sky.exposure = 0
	s.sky.haze = 0.1
	no_exp := scenefile.write(&s)
	defer delete(no_exp)
	testing.expect(t, strings.contains(no_exp, "atmosphere") && !strings.contains(no_exp, "exposure"),
		"zero exposure is omitted even when another atmosphere value is set")

	old: scene.Scene
	defer scene.destroy(&old)
	old_ok, old_msg := scenefile.read(
		"odinray scene 1\ncamera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45\natmosphere sun 1 glow 0.25 horizon 0.5 haze 0.125\n",
		&old)
	testing.expectf(t, old_ok, "an old atmosphere line loads: %s", old_msg)
	if old_msg != "" do delete(old_msg)
	testing.expect(t, old.sky.exposure == 0 && old.sky.sun_disc && old.sky.sun_glow == 0.25 &&
		old.sky.horizon_glow == 0.5 && old.sky.haze == 0.125, "missing exposure defaults to 0")

	bad_cases := [?]string{
		"odinray scene 1\natmosphere sun 0 glow 0 horizon 0 haze 0 exposure 5.5\n",
		"odinray scene 1\natmosphere sun 0 glow 0 horizon 0 haze 0 exposure -3.5\n",
		"odinray scene 1\natmosphere sun 0 glow 0 horizon 0 haze 0 exposure nan\n",
		"odinray scene 1\natmosphere sun 0 glow 0 horizon 0 haze 0 exposure inf\n",
		"odinray scene 1\natmosphere sun 0 glow 0 horizon 0 haze 0 exposure nope\n",
	}
	for bad_text in bad_cases {
		bad: scene.Scene
		bad_ok, bad_msg := scenefile.read(bad_text, &bad)
		testing.expectf(t, !bad_ok && strings.contains(bad_msg, "exposure"),
			"bad exposure is refused plainly: %s", bad_msg)
		if bad_msg != "" do delete(bad_msg)
		scene.destroy(&bad)
	}
}

@(test)
sky_exposure_is_one_undo_step_for_a_drag :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	sky := s.sky
	sky.exposure = 1
	testing.expect(t, scene.set_sky(&s, &h, sky, dragging = true), "first exposure value is accepted")
	sky.exposure = 2
	testing.expect(t, scene.set_sky(&s, &h, sky, dragging = true), "second drag value is accepted")
	sky.exposure = 3
	testing.expect(t, scene.set_sky(&s, &h, sky, dragging = true), "third drag value is accepted")
	testing.expect_value(t, s.sky.exposure, f32(3))
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "a drag folds into one undo step")

	testing.expect(t, scene.undo(&s, &h), "undo works")
	testing.expect_value(t, s.sky.exposure, f32(0))
	testing.expect(t, scene.redo(&s, &h), "redo works")
	testing.expect_value(t, s.sky.exposure, f32(3))

	// Setting the same exposure again adds no step.
	steps := h.at
	testing.expect(t, scene.set_sky(&s, &h, s.sky), "a no-op set returns true")
	testing.expect(t, h.at == steps, "a no-op adds no undo step")
}

@(test)
raster_preview_exposes_and_keeps_zero_bytes_identical :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	target := raster.target_make(48, 36)
	defer raster.target_destroy(&target)
	baseline := make([]u32, len(target.color))
	defer delete(baseline)

	raster.draw(&target, &s)
	copy(baseline, target.color)
	raster.draw(&target, &s)
	identical := true
	for p, i in target.color do if p != baseline[i] {
		identical = false
		break
	}
	testing.expect(t, identical, "exposure 0 leaves the preview byte-identical across draws")

	base_sum: u64
	for p in baseline do base_sum += u64((p >> 16) & 0xff) + u64((p >> 8) & 0xff) + u64(p & 0xff)

	s.sky.exposure = 1
	raster.draw(&target, &s)
	exposed_sum: u64
	brighter := 0
	for p, i in target.color {
		exposed_sum += u64((p >> 16) & 0xff) + u64((p >> 8) & 0xff) + u64(p & 0xff)
		old := baseline[i]
		if ((p >> 16) & 0xff) + ((p >> 8) & 0xff) + (p & 0xff) >
		   ((old >> 16) & 0xff) + ((old >> 8) & 0xff) + (old & 0xff) {
			brighter += 1
		}
	}
	testing.expectf(t, exposed_sum > base_sum, "the preview gets brighter at +1 stop: %d -> %d", base_sum, exposed_sum)
	testing.expectf(t, brighter > len(target.color) / 2, "most pixels brighten: %d of %d", brighter, len(target.color))

	// Turning exposure back off on the same target must not have kept a tinted sky cache.
	s.sky.exposure = 0
	raster.draw(&target, &s)
	restored := true
	for p, i in target.color do if p != baseline[i] {
		restored = false
		break
	}
	testing.expect(t, restored, "exposure 0 after an exposed draw restores identical bytes")
}

@(private)
exposure_trace_render :: proc(s: ^scene.Scene, w, h: int, scale := 1) -> []u32 {
	r := trace.make_renderer(w, h, false, true, 1, 0, false, scale)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, s)
	out := make([]u32, w * h)
	trace.resolve(&r, out)
	return out
}

@(test)
trace_final_image_applies_exposure_and_zero_is_unchanged :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.25, 0.25, 0.25}, horizon = {0.25, 0.25, 0.25}}
	linear := scene.Vec3{0.25, 0.25, 0.25}

	base := exposure_trace_render(&s, 8, 8)
	defer delete(base)
	want_base := maths.pack_rgb(linear)
	all_base := true
	for p in base do if p != want_base do all_base = false
	testing.expectf(t, all_base, "exposure 0 resolves the unchanged linear colour: %08x wants %08x", base[0], want_base)

	again := exposure_trace_render(&s, 8, 8)
	defer delete(again)
	same := true
	for p, i in base do if p != again[i] do same = false
	testing.expect(t, same, "exposure 0 renders identically")

	s.sky.exposure = 1
	scene.touch(&s)
	exposed := exposure_trace_render(&s, 8, 8)
	defer delete(exposed)
	want_exposed := maths.pack_rgb(scene.exposure_color(linear, 1))
	all_exposed := true
	for p in exposed do if p != want_exposed do all_exposed = false
	testing.expectf(t, all_exposed, "+1 stop tones the final colour: %08x wants %08x", exposed[0], want_exposed)
	testing.expectf(t, exposed[0] != base[0], "+1 stop changes the resolved pixel: %08x vs %08x", exposed[0], base[0])

	scaled := exposure_trace_render(&s, 8, 8, 2)
	defer delete(scaled)
	all_scaled := true
	for p in scaled do if p != want_exposed do all_scaled = false
	testing.expect(t, all_scaled, "the scaled preview resolve applies exposure too")

	s.sky.exposure = 0
	scene.touch(&s)
	back := exposure_trace_render(&s, 8, 8)
	defer delete(back)
	back_same := true
	for p, i in base do if p != back[i] do back_same = false
	testing.expect(t, back_same, "returning to exposure 0 restores the original bytes")
}
