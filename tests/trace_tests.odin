// SPDX-License-Identifier: MIT
// Self-tests for the raytracer: ./build.sh test
package tests

import "core:math"
import "core:testing"
import "src:maths"
import "src:scene"
import "src:trace"

@(test)
a_ray_hits_the_default_sphere_at_the_expected_distance :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {0, 1, -5}, dir = {0, 0, 1}})
	testing.expect(t, ok, "the ray hits something")
	testing.expectf(t, abs(h.t - 4) < 1e-4, "hit distance is 4, got %v", h.t)
	testing.expectf(t, abs(h.point.z + 1) < 1e-4, "hit is on the near side of the sphere")
}

@(test)
the_same_scene_renders_the_same_twice :: proc(t: ^testing.T) {
	W :: 64
	H :: 64
	s := scene.default_scene()
	defer scene.destroy(&s)
	out: [2][]u32
	for &o in out {
		o = make([]u32, W * H)
		r := trace.make_renderer(W, H)
		for !trace.done(&r) do _ = trace.step(&r, &s)
		trace.resolve(&r, o)
		trace.destroy(&r)
	}
	defer for o in out do delete(o)
	same := true
	for p, i in out[0] do same &&= p == out[1][i]
	testing.expect(t, same, "two 64x64 renders of one scene match pixel for pixel")
}

@(test)
a_moved_camera_restarts_the_render :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(64, 64)
	defer trace.destroy(&r)
	for r.passes < 1 do _ = trace.step(&r, &s)
	testing.expect(t, r.passes >= 1, "a pass completed before the camera moved")
	scene.orbit(&s, 0.2, 0, 1)
	_ = trace.step(&r, &s)
	testing.expect(t, r.passes == 0, "an edit starts the picture again")
	testing.expect(t, r.seen_edit == s.edit_count, "the new picture follows the new edit")
}

@(test)
ground_in_the_spheres_shadow_is_occluded :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	sun := maths.normalize(s.lights[0].dir)

	// The middle of the sphere's shadow on the ground: centre minus dir * (lift / dir.y).
	shadow := scene.Vec3{-sun.x * (1 / sun.y), 0.001, -sun.z * (1 / sun.y)}
	_, in_shadow := trace.hit_scene(&s, scene.Ray{origin = shadow, dir = sun})
	testing.expect(t, in_shadow, "the sphere blocks the sun over its shadow")

	open := scene.Vec3{4, 0.001, 4}
	_, in_light := trace.hit_scene(&s, scene.Ray{origin = open, dir = sun})
	testing.expect(t, !in_light, "open ground sees the sun")

	// A little farther out the shadow ends.
	far := shadow + scene.Vec3{3, 0, 0}
	_, still_shadowed := trace.hit_scene(&s, scene.Ray{origin = far, dir = sun})
	testing.expect(t, !still_shadowed, "the shadow has an edge")
}

@(test)
destroy_frees_its_workers_and_memory :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for _ in 0 ..< 3 {
		r := trace.make_renderer(32, 32)
		_ = trace.step(&r, &s)
		trace.destroy(&r)
	}
}

@(test)
a_scaled_sphere_and_a_lifted_plane_are_hit_where_they_are :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)

	// The default sphere is radius 1 at y=1; twice as wide along x, its near side is at z=-2.
	ball := &s.nodes[1]
	ball.xform.scale = {1, 1, 2}
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {0, 1, -5}, dir = {0, 0, 1}})
	testing.expect(t, ok, "the scaled sphere is hit")
	testing.expectf(t, abs(h.t - 3) < 1e-4, "scaled sphere hit at 3, got %v", h.t)

	// A second ground plane lifted to y=2 is nearer than the floor at y=0.
	_ = scene.add_node(&s, "Lifted", scene.Shape(scene.Plane{}), {0, 2, 0}, 0)
	h2, ok2 := trace.hit_scene(&s, scene.Ray{origin = {0, 3, 0}, dir = {0, -1, 0}})
	testing.expect(t, ok2, "the lifted plane is hit")
	testing.expectf(t, abs(h2.t - 1) < 1e-4, "lifted plane hit at 1, got %v", h2.t)
	testing.expectf(t, abs(h2.point.y - 2) < 1e-4, "hit point is on y=2")
}

@(test)
a_shadowed_ground_point_is_darker_than_open_ground :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	sun := maths.normalize(s.lights[0].dir)

	shadow := scene.Vec3{-sun.x * (1 / sun.y), 0.001, -sun.z * (1 / sun.y)}
	open := scene.Vec3{4, 0.001, 4}
	down := scene.Vec3{0, -1, 0}
	a := trace.sample(&s, scene.Ray{origin = shadow + scene.Vec3{0, 0.01, 0}, dir = down})
	b := trace.sample(&s, scene.Ray{origin = open + scene.Vec3{0, 0.01, 0}, dir = down})
	luma :: proc(c: scene.Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
	testing.expectf(t, luma(a) < luma(b), "shadow %v is darker than open ground %v", luma(a), luma(b))
}

@(test)
the_first_pass_is_coarse_blocks :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	W :: 64
	H :: 64
	r := trace.make_renderer(W, H)
	defer trace.destroy(&r)
	for r.passes < 1 do _ = trace.step(&r, &s)
	out := make([]u32, W * H)
	defer delete(out)
	trace.resolve(&r, out)
	// At 64x64 the first pass is 4-pixel blocks, so the top-left 2x2 pixels share a colour.
	testing.expectf(t, out[0] == out[1] && out[0] == out[W] && out[0] == out[W + 1],
		"the first pass paints blocks, not pixels: %08x %08x %08x %08x", out[0], out[1], out[W], out[W + 1])
}

@(test)
coarse_looks_do_not_change_the_finished_picture :: proc(t: ^testing.T) {
	W :: 64
	H :: 64
	s := scene.default_scene()
	defer scene.destroy(&s)
	normal := make([]u32, W * H)
	full_only := make([]u32, W * H)
	defer delete(normal)
	defer delete(full_only)

	r1 := trace.make_renderer(W, H)
	for !trace.done(&r1) do _ = trace.step(&r1, &s)
	trace.resolve(&r1, normal)
	trace.destroy(&r1)

	r2 := trace.make_renderer(W, H, false)
	for !trace.done(&r2) do _ = trace.step(&r2, &s)
	trace.resolve(&r2, full_only)
	trace.destroy(&r2)

	differ := 0
	for p, i in normal do if p != full_only[i] do differ += 1
	testing.expectf(t, differ == 0, "the coarse looks do not join the 64 sample sum (%d pixels differ)", differ)
}

@(test)
box_is_hit_on_every_face_and_from_inside :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.2, 0.6, 0.9}})
	// A 2x2x2 box at y=3: clear of the default sphere and the ground plane.
	_ = scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 3, 0}, mat)
	s.nodes[0].hidden = true   // the ground would block the bottom-face ray
	s.nodes[1].hidden = true   // and the default sphere sits across the y axis

	Case :: struct {
		origin: scene.Vec3,
		dir:    scene.Vec3,
		want:   scene.Vec3,
	}
	cases := []Case{
		{{0, 3, 5}, {0, 0, -1}, {0, 0, 1}},
		{{0, 3, -5}, {0, 0, 1}, {0, 0, -1}},
		{{5, 3, 0}, {-1, 0, 0}, {1, 0, 0}},
		{{-5, 3, 0}, {1, 0, 0}, {-1, 0, 0}},
		{{0, 8, 0}, {0, -1, 0}, {0, 1, 0}},
		{{0, -2, 0}, {0, 1, 0}, {0, -1, 0}},
	}
	for c in cases {
		h, ok := trace.hit_scene(&s, scene.Ray{origin = c.origin, dir = c.dir})
		testing.expect(t, ok, "a box face is hit")
		testing.expectf(t, abs(h.t - 4) < 1e-4, "box face hit at 4, got %v", h.t)
		testing.expectf(t, maths.dot(h.normal, c.want) > 0.999, "box face normal %v, want %v", h.normal, c.want)
	}

	inside, ok_in := trace.hit_scene(&s, scene.Ray{origin = {0, 3, 0}, dir = {1, 0, 0}})
	testing.expect(t, ok_in, "a ray from inside the box leaves it")
	testing.expectf(t, abs(inside.t - 1) < 1e-4, "inside exit at 1, got %v", inside.t)
	testing.expectf(t, maths.dot(inside.normal, {1, 0, 0}) > 0.999, "inside exit normal is +x")

	_, missed := trace.hit_scene(&s, scene.Ray{origin = {3, 3, 5}, dir = {0, 0, -1}})
	testing.expect(t, !missed, "a ray outside the box's x range misses")
}
