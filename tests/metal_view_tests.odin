// SPDX-License-Identifier: GPL-2.0-or-later
// Metal in the working view: about as light or dark as the raytracer makes it, from wherever it is seen.
package tests

import "core:slice"
import "core:testing"
import "core:time"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:trace"

@(private = "file") W :: 96
@(private = "file") H :: 72

// A ball that fills the middle of the picture, under a bright sky or in a closed dark room.
@(private = "file")
ball_scene :: proc(metal: f32, room: bool) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.4, pitch = 0.2, distance = 3, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.35, 0.5, 0.8}, horizon = {0.8, 0.8, 0.8}}
	append(&s.lights, scene.Light{dir = maths.normalize(scene.Vec3{0.4, 1, 0.3}), color = {0.9, 0.9, 0.85}})
	ball := scene.add_material(&s, scene.Material{color = {0.8, 0.7, 0.5}, metal = metal})
	wall := scene.add_material(&s, scene.Material{color = {0.2, 0.2, 0.2}, roughness = 1})
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.8}), {0, 1, 0}, ball)
	if room do scene.add_node(&s, "Room", scene.Shape(scene.Box{size = {9, 6, 9}}), {0, 2.9, 0}, wall)
	return s
}

// The mean brightness of the picture's middle, where the ball is, 0 to 1 in linear light.
@(private = "file")
middle :: proc(p: []u32) -> (mean: f32) {
	n := 0
	for y in H / 2 - 12 ..< H / 2 + 12 do for x in W / 2 - 12 ..< W / 2 + 12 {
		c := p[y * W + x]
		mean += (raster.srgb_to_linear(f32(c >> 16 & 255)) + raster.srgb_to_linear(f32(c >> 8 & 255)) + raster.srgb_to_linear(f32(c & 255))) / 3
		n += 1
	}
	return mean / f32(n)
}

@(private = "file")
viewed :: proc(s: ^scene.Scene) -> f32 {
	v := raster.target_make(W, H)
	defer raster.target_destroy(&v)
	raster.draw(&v, s)
	return middle(v.color)
}

@(private = "file")
traced :: proc(s: ^scene.Scene, passes := 64) -> f32 {
	r := trace.make_renderer(W, H, false, true, passes, 3, settle = false)
	defer trace.destroy(&r)
	for !trace.done(&r) do if !trace.step(&r, s) do time.sleep(100 * time.Microsecond)
	out := make([]u32, W * H)
	defer delete(out)
	trace.resolve(&r, out)
	return middle(out)
}

@(test)
metal_is_as_dark_in_the_view_as_in_the_render :: proc(t: ^testing.T) {
	for room in ([]bool{false, true}) {
		s := ball_scene(1, room)
		defer scene.destroy(&s)
		view, render := viewed(&s), traced(&s)
		testing.expectf(t, view > render * 0.7 && view < render * 1.4, "%s: %v in the view, %v in the render", "in a dark room" if room else "under the sky", view, render)
	}
}

@(test)
some_metal_mixes_the_matte_and_the_mirror :: proc(t: ^testing.T) {
	light: [3]f32
	for metal, i in ([]f32{0, 0.25, 1}) {
		s := ball_scene(metal, true)
		defer scene.destroy(&s)
		light[i] = traced(&s)
	}
	want := light[0] * 0.75 + light[2] * 0.25
	testing.expectf(t, abs(light[1] - want) < 0.05 * light[0], "matte %v, a quarter metal %v, all metal %v", light[0], light[1], light[2])
}

// The view keeps its triangles while only the camera moves; metal is coloured anew for each eye.
@(test)
metal_seen_from_a_new_side_is_as_drawn_afresh :: proc(t: ^testing.T) {
	s := ball_scene(1, true)
	defer scene.destroy(&s)
	kept, fresh := raster.target_make(W, H), raster.target_make(W, H)
	defer raster.target_destroy(&kept)
	defer raster.target_destroy(&fresh)
	raster.draw(&kept, &s)
	before := slice.clone(kept.color)
	defer delete(before)
	s.camera.yaw += 1
	raster.draw(&kept, &s)
	raster.draw(&fresh, &s)
	testing.expect(t, slice.equal(kept.color, fresh.color), "turned, then drawn afresh")
	testing.expect(t, !slice.equal(kept.color, before), "it mirrors another side")
	// and when something it mirrors changes, though the ball itself did not
	s.materials[1].color = {0.9, 0.1, 0.1}
	s.edit_count += 1
	turned := middle(kept.color)
	raster.draw(&kept, &s)
	testing.expectf(t, middle(kept.color) > turned * 1.1, "red walls show in it: %v, before %v", middle(kept.color), turned)
}

// While a thing is dragged, metal keeps mirroring what was there; when the drag ends it looks again.
@(test)
metal_looks_around_again_when_a_drag_ends :: proc(t: ^testing.T) {
	s := ball_scene(1, true)
	defer scene.destroy(&s)
	kept, fresh := raster.target_make(W, H), raster.target_make(W, H)
	defer raster.target_destroy(&kept)
	defer raster.target_destroy(&fresh)
	raster.draw(&kept, &s)
	before := middle(kept.color)
	kept.metal_hold = true
	s.materials[1].color = {0.9, 0.1, 0.1}
	s.nodes[0].xform.position.x += 0.01   // the ball itself is coloured anew, still from the old walls
	s.edit_count += 1
	raster.draw(&kept, &s)
	testing.expectf(t, kept.metal_late && abs(middle(kept.color) - before) < before * 0.1, "held: %v, before %v", middle(kept.color), before)
	kept.metal_hold = false
	raster.draw(&kept, &s)
	raster.draw(&fresh, &s)
	testing.expect(t, !kept.metal_late && slice.equal(kept.color, fresh.color), "let go: as drawn afresh")

	// Metal dragged down to none: nothing is left to look at again.
	kept.metal_hold = true
	s.nodes[0].xform.position.x += 0.01
	s.edit_count += 1
	raster.draw(&kept, &s)
	testing.expect(t, kept.metal_late, "held again")
	for &m in s.materials do m.metal = 0
	s.edit_count += 1
	raster.draw(&kept, &s)
	testing.expect(t, !kept.metal_late, "no metal, nothing late")
}
