// SPDX-License-Identifier: GPL-2.0-or-later
// The noise filter: nearer to the finished picture while tracing, and gone when it is finished.
package tests

import "core:slice"
import "core:testing"
import "core:time"
import "src:scene"
import "src:trace"

@(private = "file") W :: 96
@(private = "file") H :: 64

// A checkered floor under a big lamp, with a soft shadow, a coated ball, a rough and a clear mirror.
@(private = "file")
noisy_scene :: proc() -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0.5, 0}, yaw = 0.3, pitch = 0.5, distance = 6, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.02, 0.03, 0.06}, horizon = {0.05, 0.05, 0.05}, haze = 0.02}
	floor := scene.add_material(&s, scene.Material{color = {0.8, 0.7, 0.6}, roughness = 1, pattern = {kind = .Checker, color_b = {0.1, 0.1, 0.3}, scale = 1}})
	coat := scene.add_material(&s, scene.Material{color = {0.3, 0.05, 0.05}, roughness = 0.4, ior = 1.5})
	metal := scene.add_material(&s, scene.Material{color = {0.9, 0.8, 0.6}, roughness = 0.6, metal = 1})
	mirror := scene.add_material(&s, scene.Material{color = {0.9, 0.9, 0.9}, metal = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 0.3, 8}}), {0, -0.3, 0}, floor)
	scene.add_node(&s, "Coat", scene.Shape(scene.Sphere{radius = 0.6}), {-1.4, 0.6, 0}, coat)
	scene.add_node(&s, "Metal", scene.Shape(scene.Sphere{radius = 0.6}), {0, 0.6, 0}, metal)
	scene.add_node(&s, "Mirror", scene.Shape(scene.Sphere{radius = 0.6}), {1.4, 0.6, 0}, mirror)
	scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 0.9, 0.8}, brightness = 6, radius = 0.8}), {1, 3, 1}, floor)
	return s
}

// The picture after so many passes, of a render of `whole` passes.
@(private = "file")
render_at :: proc(s: ^scene.Scene, passes, whole: int, clean: bool, workers := 0) -> []u32 {
	r := trace.make_renderer(W, H, false, true, whole, 3, settle = false)
	defer trace.destroy(&r)
	if workers > 0 do r.workers = workers
	r.clean = clean
	for r.full_samples < passes do if !trace.step(&r, s) do time.sleep(100 * time.Microsecond)
	out := make([]u32, W * H)
	trace.resolve(&r, out)
	return out
}

@(private = "file")
picture_error :: proc(a, b: []u32) -> (sum: int) {
	for p, i in a do for c in ([3]uint{0, 8, 16}) {
		d := int(p >> c & 255) - int(b[i] >> c & 255)
		sum += d * d
	}
	return
}

@(test)
the_noise_filter_brings_the_first_passes_nearer_to_the_finished_picture :: proc(t: ^testing.T) {
	s := noisy_scene()
	defer scene.destroy(&s)
	done := render_at(&s, 400, 400, false)
	defer delete(done)
	for passes in ([]int{1, 2}) {   // filtered whatever it costs
		plain, clean := render_at(&s, passes, 400, false), render_at(&s, passes, 400, true)
		defer delete(plain)
		defer delete(clean)
		a, b := picture_error(plain, done), picture_error(clean, done)
		testing.expectf(t, b * 2 < a, "after %d passes: error %d filtered, %d as traced", passes, b, a)
	}
}

@(test)
a_finished_picture_is_shown_as_traced :: proc(t: ^testing.T) {
	s := noisy_scene()
	defer scene.destroy(&s)
	plain, clean := render_at(&s, 3, 3, false), render_at(&s, 3, 3, true)
	defer delete(plain)
	defer delete(clean)
	testing.expect(t, slice.equal(plain, clean))
}

@(test)
the_noise_filter_gives_the_same_picture_with_any_number_of_workers :: proc(t: ^testing.T) {
	s := noisy_scene()
	defer scene.destroy(&s)
	one, many := render_at(&s, 2, 8, true, 1), render_at(&s, 2, 8, true)
	defer delete(one)
	defer delete(many)
	testing.expect(t, slice.equal(one, many))
}

// A dark picture, as most game skins are: its squares are detail, not noise.
@(test)
the_noise_filter_keeps_the_detail_of_dark_surfaces :: proc(t: ^testing.T) {
	s := noisy_scene()
	defer scene.destroy(&s)
	s.materials[0].color, s.materials[0].pattern.color_b, s.materials[0].pattern.scale = {0.012, 0.01, 0.008}, {0.003, 0.002, 0.002}, 0.15
	s.nodes[4].kind = scene.Lamp{color = {1, 0.9, 0.8}, brightness = 40, radius = 0.8}
	done := render_at(&s, 400, 400, false)
	defer delete(done)
	for passes in ([]int{1, 2, 3}) {
		plain, clean := render_at(&s, passes, 400, false), render_at(&s, passes, 400, true)
		defer delete(plain)
		defer delete(clean)
		a, b := picture_error(plain, done), picture_error(clean, done)
		testing.expectf(t, f32(b) < f32(a) * 0.9, "after %d passes: error %d filtered, %d as traced", passes, b, a)
	}
}
