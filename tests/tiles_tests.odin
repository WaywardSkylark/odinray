// SPDX-License-Identifier: GPL-2.0-or-later
// Passes go where the noise is, and a finished picture is the one that even passes give.
package tests

import "core:slice"
import "core:testing"
import "core:time"
import "src:scene"
import "src:trace"

// Sky above, a floor under a big lamp below: quiet and noisy tiles.
@(private = "file")
half_noisy_scene :: proc() -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1.6, 0}, yaw = 0.3, pitch = 0.1, distance = 6, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.1, 0.2, 0.4}, horizon = {0.3, 0.3, 0.3}}
	floor := scene.add_material(&s, scene.Material{color = {0.8, 0.7, 0.6}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 0.3, 8}}), {0, -0.3, 0}, floor)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.6}), {0, 0.6, 0}, floor)
	scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 0.9, 0.8}, brightness = 6, radius = 0.8}), {1, 3, 1}, floor)
	return s
}

@(private = "file") W :: 160
@(private = "file") H :: 128

@(private = "file")
render_until :: proc(r: ^trace.Renderer, s: ^scene.Scene, samples: int) {
	for !trace.done(r) && trace.samples(r) < samples do if !trace.step(r, s) do time.sleep(100 * time.Microsecond)
}

@(test)
noisy_tiles_get_more_passes_and_the_finished_picture_is_the_same :: proc(t: ^testing.T) {
	s := half_noisy_scene()
	defer scene.destroy(&s)
	PASSES :: 24
	r := trace.make_renderer(W, H, false, true, PASSES, 3, settle = false)
	defer trace.destroy(&r)
	render_until(&r, &s, 12)
	fewest, most := max(int), 0
	for tile in r.snap.tiles do fewest, most = min(fewest, tile.passes), max(most, tile.passes)
	testing.expectf(t, fewest >= 4 && fewest * 2 < most && most <= PASSES, "tiles have %d to %d passes", fewest, most)
	render_until(&r, &s, max(int))
	testing.expect_value(t, trace.samples(&r), PASSES)
	got := make([]u32, W * H)
	defer delete(got)
	trace.resolve(&r, got)

	// One pass at a time for every tile: below five there is nothing to share out.
	even := trace.make_renderer(W, H, false, true, PASSES, 3, settle = false)
	defer trace.destroy(&even)
	trace.step(&even, &s)
	for !trace.done(&even) {
		if even.snap != nil && even.pass_job == nil do for &tile in even.snap.tiles do tile.noise = 0
		if !trace.step(&even, &s) do time.sleep(100 * time.Microsecond)
	}
	same := make([]u32, W * H)
	defer delete(same)
	trace.resolve(&even, same)
	testing.expect(t, slice.equal(got, same))
	for tile in r.snap.tiles do testing.expect_value(t, tile.passes, PASSES)
}

@(test)
the_same_seed_gives_the_same_tiles_with_any_number_of_workers :: proc(t: ^testing.T) {
	s := half_noisy_scene()
	defer scene.destroy(&s)
	pictures: [2][]u32
	defer for p in pictures do delete(p)
	for &p, i in pictures {
		r := trace.make_renderer(W, H, false, true, 64, 3, settle = false)
		defer trace.destroy(&r)
		if i == 1 do r.workers = 1
		for r.full_samples < 14 do if !trace.step(&r, &s) do time.sleep(100 * time.Microsecond)
		p = make([]u32, W * H)
		trace.resolve(&r, p)
	}
	testing.expect(t, slice.equal(pictures[0], pictures[1]))
}

// Tiles that have settled stop, and what that leaves out can't be seen.
@(test)
quiet_tiles_stop_early_without_a_trace :: proc(t: ^testing.T) {
	s := half_noisy_scene()
	defer scene.destroy(&s)
	pictures: [2][]u32
	defer for p in pictures do delete(p)
	for &p, i in pictures {
		r := trace.make_renderer(W, H, false, true, 128, 3, settle = i == 0)
		defer trace.destroy(&r)
		render_until(&r, &s, max(int))
		if i == 0 do testing.expectf(t, trace.samples(&r) >= 16 && trace.samples(&r) < 110, "%d passes on average", trace.samples(&r))
		p = make([]u32, W * H)
		trace.resolve(&r, p)
	}
	sum: [3]int
	far := 0
	for p, i in pictures[0] do for k in 0 ..< 3 {
		d := int(p >> uint(k * 8) & 255) - int(pictures[1][i] >> uint(k * 8) & 255)
		sum[k] += d
		if abs(d) > 3 do far += 1
	}
	for v in sum do testing.expectf(t, abs(v) * 50 < W * H, "the picture is %v steps brighter over all its %d pixels", sum, W * H)
	testing.expectf(t, far * 1000 < W * H, "%d colours are more than 3 steps off", far)
}
