// SPDX-License-Identifier: GPL-2.0-or-later
// Many lamps are importance sampled; their mean light must still match the exhaustive sum.
package tests

import "core:math"
import "core:testing"
import "core:time"
import "src:scene"
import "src:trace"

@(private)
lamp_sampling_scene :: proc(lamp_count: int, vary: bool) -> scene.Scene {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	g := int(math.ceil(math.sqrt(f32(lamp_count))))
	for i in 0 ..< lamp_count {
		x := (f32(i % g) - f32(g - 1) * 0.5) * 1.0
		z := (f32(i / g) - f32(g - 1) * 0.5) * 1.0
		bright := f32(0.4)
		if vary {
			bright = 0.1
			if i % 12 == 0 do bright = 4.0
		}
		scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{
			color = {1, 0.9, 0.75}, brightness = bright, radius = 0.08,
		}), {x, 3.2, z}, mat)
	}
	s.sky = scene.Sky{}
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 1.55, distance = 11, fov_y = 1.2}
	return s
}

@(private)
lamp_sampling_render :: proc(s: ^scene.Scene, w, h, passes: int, exhaustive: bool) -> (pixels: []u32, ms: f64) {
	t0 := time.tick_now()
	r := trace.make_renderer(w, h, false, true, passes, 0, false, 1, false, 4, false, 1, exhaustive)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, s)
	pixels = make([]u32, w * h)
	trace.resolve(&r, pixels)
	return pixels, time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
}

@(private)
lamp_sampling_mean :: proc(pixels: []u32) -> f32 {
	sum := f32(0)
	for p in pixels do sum += 0.2126 * f32(p >> 16 & 0xff) + 0.7152 * f32(p >> 8 & 0xff) + 0.0722 * f32(p & 0xff)
	return sum / f32(len(pixels))
}

@(test)
many_lamps_keep_the_exhaustive_mean_brightness :: proc(t: ^testing.T) {
	s := lamp_sampling_scene(24, true)
	defer scene.destroy(&s)
	sampled, _ := lamp_sampling_render(&s, 32, 32, 4, false)
	defer delete(sampled)
	exhaustive, _ := lamp_sampling_render(&s, 32, 32, 4, true)
	defer delete(exhaustive)
	a, b := lamp_sampling_mean(sampled), lamp_sampling_mean(exhaustive)
	testing.expectf(t, abs(a - b) / max(b, 1e-6) < 0.06, "sampled lamp mean %.3f vs exhaustive %.3f", a, b)
}

@(test)
many_lamps_bake_keeps_the_exhaustive_mean_brightness :: proc(t: ^testing.T) {
	s := lamp_sampling_scene(24, true)
	defer scene.destroy(&s)
	p := scene.Vec3{0, 0.0001, 0}
	n := scene.Vec3{0, 1, 0}
	sampled: trace.Vec3
	exhaustive: trace.Vec3
	for seed in 0 ..< 16 {
		bs := trace.bake_prepare(&s, 16, u64(seed) + 1, false)
		sampled += trace.bake_point(bs, p, n, 7)
		trace.bake_free(bs)
		be := trace.bake_prepare(&s, 16, u64(seed) + 1, true)
		exhaustive += trace.bake_point(be, p, n, 7)
		trace.bake_free(be)
	}
	la := 0.2126 * sampled.x + 0.7152 * sampled.y + 0.0722 * sampled.z
	lb := 0.2126 * exhaustive.x + 0.7152 * exhaustive.y + 0.0722 * exhaustive.z
	testing.expectf(t, abs(la - lb) / max(lb, 1e-6) < 0.08, "sampled baked lamp mean %.3f vs exhaustive %.3f", la, lb)
}

@(test)
many_lamps_render_many_times_faster_than_exhaustive :: proc(t: ^testing.T) {
	s := lamp_sampling_scene(100, false)
	defer scene.destroy(&s)
	best_sampled, best_exhaustive := f64(1e9), f64(1e9)
	for _ in 0 ..< 8 {   // retry the whole best-of-3 pair, so load from tests running alongside does not decide it
		best_sampled, best_exhaustive = 1e9, 1e9
		for _ in 0 ..< 3 {
			sampled, ms_s := lamp_sampling_render(&s, 32, 32, 2, false)
			delete(sampled)
			exhaustive, ms_e := lamp_sampling_render(&s, 32, 32, 2, true)
			delete(exhaustive)
			best_sampled = min(best_sampled, ms_s)
			best_exhaustive = min(best_exhaustive, ms_e)
		}
		if best_exhaustive > best_sampled * 3 + 0.5 do break
	}
	testing.expectf(t, best_exhaustive > best_sampled * 3 + 0.5, "100 lamps: sampled %.2f ms vs exhaustive %.2f ms", best_sampled, best_exhaustive)
}

@(test)
a_glowing_boolean_leaves_a_glowing_ball_its_light :: proc(t: ^testing.T) {
	// A red ball and a blue boolean on either side of a point on the floor: together they must light
	// it as each does alone, red from the one and blue from the other.
	light :: proc(ball, boolean: bool) -> (sum: scene.Vec3) {
		s: scene.Scene
		defer scene.destroy(&s)
		red := scene.add_material(&s, {color = {1, 1, 1}, emission = {5, 0, 0}, roughness = 1})
		blue := scene.add_material(&s, {color = {1, 1, 1}, emission = {0, 0, 5}, roughness = 1})
		if ball do scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.4}), {-1.5, 1, 0}, red)
		if boolean {
			op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {1.5, 1, 0}, blue)
			whole := scene.add_node(&s, "Whole", scene.Shape(scene.Sphere{radius = 0.4}), {}, blue)
			hole := scene.add_node(&s, "Hole", scene.Shape(scene.Box{size = {0.3, 0.3, 0.3}}), {0.4, 0.4, 0}, blue)
			for &n in s.nodes do if n.id == whole || n.id == hole do n.parent = op
		}
		b := trace.bake_prepare(&s, 256)
		defer trace.bake_free(b)
		for i in 0 ..< 16 do sum += trace.bake_point(b, {0, 0, 0}, {0, 1, 0}, u64(i)) / 16
		return
	}
	both, ball, boolean := light(true, true), light(true, false), light(false, true)
	testing.expectf(t, ball.x > 0.02 && boolean.z > 0.02, "each lights the floor alone: %v, %v", ball, boolean)
	testing.expectf(t, abs(both.x - ball.x) < 0.1 * ball.x, "the ball's light beside the boolean: %v, alone %v", both.x, ball.x)
	testing.expectf(t, abs(both.z - boolean.z) < 0.1 * boolean.z, "the boolean's light beside the ball: %v, alone %v", both.z, boolean.z)
}

// A lamp made larger by its scale lights as one that was built that large.
@(test)
a_scaled_glowing_box_lights_as_its_true_size :: proc(t: ^testing.T) {
	light :: proc(size, scale: scene.Vec3) -> (sum: f32) {
		s: scene.Scene
		defer scene.destroy(&s)
		glow := scene.add_material(&s, {color = {1, 1, 1}, emission = {5, 5, 5}, roughness = 1})
		id := scene.add_node(&s, "Lamp", scene.Shape(scene.Box{size = size}), {0.5, 3, 0}, glow)
		scene.find_node(&s, id).xform.scale = scale
		b := trace.bake_prepare(&s, 256)
		defer trace.bake_free(b)
		for i in 0 ..< 16 do sum += trace.bake_point(b, {0, 0, 0}, {0, 1, 0}, u64(i)).x / 16
		return
	}
	for scale in ([]scene.Vec3{{2, 2, 2}, {3, 1, 0.5}}) {
		size := scene.Vec3{0.5, 0.5, 0.5}
		built, scaled := light(size * scale, {1, 1, 1}), light(size, scale)
		testing.expectf(t, abs(scaled - built) < 0.03 * built, "scale %v: light %.4f, built that size %.4f", scale, scaled, built)
	}
}
