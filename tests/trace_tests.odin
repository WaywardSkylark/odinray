// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the raytracer: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:slice"
import "core:testing"
import "core:time"
import "src:maths"
import "src:scene"
import "src:scenefile"
import "src:trace"

@(private)
load_scene :: proc(t: ^testing.T, text: string) -> scene.Scene {
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	testing.expectf(t, ok, "scene text did not parse: %s", msg)
	return s
}

@(private)
flat :: proc(kind: trace.Shape_Kind, center: scene.Vec3) -> trace.Flat_Shape {
	sh := trace.Flat_Shape{
		kind = kind,
		center = center,
		params = {1, 0, 0},
		scale = {1, 1, 1},
		rot = quaternion(w = 1, x = 0, y = 0, z = 0),
		inv_rot = quaternion(w = 1, x = 0, y = 0, z = 0),
		color = {1, 1, 1},
	}
	if kind == .Box do sh.params = {2, 2, 2}
	return sh
}

@(test)
a_ray_hits_the_default_sphere_at_the_expected_distance :: proc(t: ^testing.T) {
	sh := flat(.Sphere, {0, 1, 0})
	sp := trace.span_sphere(sh, scene.Ray{origin = {0, 1, -5}, dir = {0, 0, 1}})
	testing.expect(t, sp.ok, "the ray hits the sphere")
	testing.expectf(t, abs(sp.t0 - 4) < 1e-4, "entry at 4, got %v", sp.t0)
	testing.expectf(t, abs(sp.t1 - 6) < 1e-4, "exit at 6, got %v", sp.t1)
	testing.expectf(t, maths.dot(sp.n0, {0, 0, -1}) > 0.999, "entry normal faces the ray")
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
	restarted := trace.step(&r, &s)
	testing.expect(t, restarted, "the edit is reported as a change")
	testing.expect(t, r.passes == 0, "an edit starts the picture again")
	testing.expect(t, trace.samples(&r) == 0, "the new picture has no full samples yet")
	testing.expect(t, r.seen_edit == s.edit_count, "the new picture follows the new edit")
	testing.expect(t, r.snap != nil && r.snap.edit == s.edit_count, "the copy is for the new edit")
	testing.expect(t, r.pass_job != nil && r.pass_job.edit == s.edit_count && r.pass_job.pass == 0,
		"the first pass of the new picture is running")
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
	ball := flat(.Sphere, {0, 1, 0})
	ball.scale = {1, 1, 2}
	sp := trace.span_sphere(ball, scene.Ray{origin = {0, 1, -5}, dir = {0, 0, 1}})
	testing.expect(t, sp.ok, "the scaled sphere is hit")
	testing.expectf(t, abs(sp.t0 - 3) < 1e-4, "scaled sphere entry at 3, got %v", sp.t0)

	// A plane lifted to y=2: one crossing, entering the half-space below.
	ps := trace.span_plane(flat(.Plane, {0, 2, 0}), scene.Ray{origin = {0, 3, 0}, dir = {0, -1, 0}})
	testing.expect(t, ps.ok, "the lifted plane is crossed")
	testing.expectf(t, abs(ps.t - 1) < 1e-4, "lifted plane crossing at 1, got %v", ps.t)
	testing.expect(t, ps.enters, "the downward ray enters the half-space")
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
	box := flat(.Box, {0, 3, 0})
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
		sp := trace.span_box(box, scene.Ray{origin = c.origin, dir = c.dir})
		testing.expect(t, sp.ok, "a box face is hit")
		testing.expectf(t, abs(sp.t0 - 4) < 1e-4, "box face entry at 4, got %v", sp.t0)
		testing.expectf(t, maths.dot(sp.n0, c.want) > 0.999, "box face normal %v, want %v", sp.n0, c.want)
	}

	sp := trace.span_box(box, scene.Ray{origin = {0, 3, 0}, dir = {1, 0, 0}})
	testing.expect(t, sp.ok, "a ray from inside the box leaves it")
	testing.expectf(t, abs(sp.t0 + 1) < 1e-4, "inside entry is behind the ray at -1, got %v", sp.t0)
	testing.expectf(t, abs(sp.t1 - 1) < 1e-4, "inside exit at 1, got %v", sp.t1)
	testing.expectf(t, maths.dot(sp.n1, {1, 0, 0}) > 0.999, "inside exit normal is +x")

	miss := trace.span_box(box, scene.Ray{origin = {3, 3, 5}, dir = {0, 0, -1}})
	testing.expect(t, !miss.ok, "a ray outside the box's x range misses")
}

@(test)
spans_cover_inside_and_plane_leave :: proc(t: ^testing.T) {
	ball := flat(.Sphere, {0, 1, 0})
	sp := trace.span_sphere(ball, scene.Ray{origin = {0, 1, 0}, dir = {1, 0, 0}})
	testing.expect(t, sp.ok, "a sphere around the ray origin still has a span")
	testing.expectf(t, abs(sp.t0 + 1) < 1e-4, "entry is behind the ray at -1, got %v", sp.t0)
	testing.expectf(t, abs(sp.t1 - 1) < 1e-4, "exit at 1, got %v", sp.t1)
	testing.expectf(t, maths.dot(sp.n1, {1, 0, 0}) > 0.999, "exit normal is +x")

	up := trace.span_plane(flat(.Plane, {0, 0, 0}), scene.Ray{origin = {0, -1, 0}, dir = {0, 1, 0}})
	testing.expect(t, up.ok, "the upward ray crosses the plane")
	testing.expectf(t, abs(up.t - 1) < 1e-4, "plane crossing at 1, got %v", up.t)
	testing.expect(t, !up.enters, "the upward ray leaves the half-space")
}

@(test)
a_click_picks_the_sphere_and_not_the_ground_or_sky :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	id, point := trace.pick(&s, scene.camera_ray(s.camera, 0.5, 0.5, 16.0 / 9.0))
	testing.expect(t, id == 2, "the middle of the picture is the sphere")
	testing.expect(t, abs(maths.length(point - maths.Vec3{0, 1, 0}) - 1) < 1e-3, "the picked point is on its surface")
	id, _ = trace.pick(&s, scene.camera_ray(s.camera, 0.5, 0.95, 16.0 / 9.0))
	testing.expect(t, id == 0, "the ground is not picked")
	id, _ = trace.pick(&s, scene.camera_ray(s.camera, 0.5, 0.01, 16.0 / 9.0))
	testing.expect(t, id == 0, "the sky is not picked")
}

@(test)
cylinder_side_cap_and_inside_spans :: proc(t: ^testing.T) {
	cyl := flat(.Cylinder, {0, 0, 0})
	cyl.params = {1, 2, 0}

	side := trace.span_cylinder(cyl, scene.Ray{origin = {5, 0, 0}, dir = {-1, 0, 0}})
	testing.expect(t, side.ok, "the side is hit")
	testing.expectf(t, abs(side.t0 - 4) < 1e-4, "side entry at 4, got %v", side.t0)
	testing.expectf(t, abs(side.t1 - 6) < 1e-4, "side exit at 6, got %v", side.t1)
	testing.expectf(t, maths.dot(side.n0, {1, 0, 0}) > 0.999, "side entry normal is +x")

	cap := trace.span_cylinder(cyl, scene.Ray{origin = {0, 5, 0}, dir = {0, -1, 0}})
	testing.expect(t, cap.ok, "the top cap is hit")
	testing.expectf(t, abs(cap.t0 - 4) < 1e-4, "cap entry at 4, got %v", cap.t0)
	testing.expectf(t, maths.dot(cap.n0, {0, 1, 0}) > 0.999, "cap entry normal is +y")

	inside := trace.span_cylinder(cyl, scene.Ray{origin = {0, 0, 0}, dir = {1, 0, 0}})
	testing.expect(t, inside.ok, "a ray from inside the cylinder leaves it")
	testing.expectf(t, abs(inside.t0 + 1) < 1e-4, "inside entry is -1, got %v", inside.t0)
	testing.expectf(t, abs(inside.t1 - 1) < 1e-4, "inside exit is 1, got %v", inside.t1)

	miss := trace.span_cylinder(cyl, scene.Ray{origin = {2, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, !miss.ok, "a ray outside the radius misses")
}

@(test)
torus_has_two_pieces_through_the_tube_and_none_through_the_hole :: proc(t: ^testing.T) {
	tor := flat(.Torus, {0, 0, 0})
	tor.params = {1, 0.3, 0}

	sp := trace.span_torus(tor, scene.Ray{origin = {5, 0, 0}, dir = {-1, 0, 0}})
	testing.expect(t, sp.a.ok, "the torus tube is hit")
	testing.expectf(t, abs(sp.a.t0 - 3.7) < 1e-3, "outer entry at 3.7, got %v", sp.a.t0)
	testing.expectf(t, abs(sp.a.t1 - 4.3) < 1e-3, "inner exit at 4.3, got %v", sp.a.t1)
	testing.expect(t, sp.two, "the far side of the ring is a second span")
	testing.expectf(t, abs(sp.b.t0 - 5.7) < 1e-3, "far entry at 5.7, got %v", sp.b.t0)
	testing.expectf(t, abs(sp.b.t1 - 6.3) < 1e-3, "far exit at 6.3, got %v", sp.b.t1)

	hole := trace.span_torus(tor, scene.Ray{origin = {0, 5, 0}, dir = {0, -1, 0}})
	testing.expect(t, !hole.a.ok, "a ray down the axis passes through the hole")

	grazing := trace.span_torus(tor, scene.Ray{origin = {5, 0.3, 0}, dir = {-1, 0, 0}})
	testing.expect(t, grazing.a.ok, "a grazing ray touches the outer tube")
	testing.expectf(t, abs(grazing.a.t0 - 4) < 0.05, "grazing contact near 4, got %v", grazing.a.t0)
}

@(test)
bvh_and_brute_force_render_the_same_pixels :: proc(t: ^testing.T) {
	W :: 32
	H :: 32
	s := scene.default_scene()
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.35, 0.5, 0.8}})
	rng := maths.rng_seed(7)
	for _ in 0 ..< 200 {
		p := scene.Vec3{
			-4 + maths.rng_f32(&rng) * 8,
			0.2 + maths.rng_f32(&rng) * 4,
			-2 + maths.rng_f32(&rng) * 8,
		}
		_ = scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.06 + maths.rng_f32(&rng) * 0.18}), p, mat)
	}

	out_bvh := make([]u32, W * H)
	out_brute := make([]u32, W * H)
	defer delete(out_bvh)
	defer delete(out_brute)
	r1 := trace.make_renderer(W, H, true, true)
	for !trace.done(&r1) do _ = trace.step(&r1, &s)
	trace.resolve(&r1, out_bvh)
	trace.destroy(&r1)
	r2 := trace.make_renderer(W, H, true, false)
	for !trace.done(&r2) do _ = trace.step(&r2, &s)
	trace.resolve(&r2, out_brute)
	trace.destroy(&r2)

	differ := 0
	for p, i in out_bvh do if p != out_brute[i] do differ += 1
	testing.expectf(t, differ == 0, "BVH and brute force differ on %d pixels", differ)
}

// A scene with enough shapes for the box tree lost its terrain, and the tree's box for a terrain
// was half as high as the terrain.
@(test)
a_terrain_among_many_shapes_is_hit_up_to_its_top :: proc(t: ^testing.T) {
	W :: 24
	H :: 24
	s := scene.default_scene()
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.35, 0.5, 0.8}})
	samples := make([]f32, 9)
	for &h in samples do h = 1
	_ = scene.add_node(&s, "Hill", scene.Shape(scene.Heightfield{res = {3, 3}, size = {4, 3, 4}, samples = samples}), {0, 0, 0}, mat)
	for i in 0 ..< 6 do _ = scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.1}), {f32(i) - 3, 0.1, 5}, mat)
	s.camera.target, s.camera.pitch, s.camera.distance = {0, 3, 0}, 0.1, 9

	out: [2][W * H]u32
	for use_tree, k in ([2]bool{true, false}) {
		r := trace.make_renderer(W, H, true, use_tree)
		for !trace.done(&r) do _ = trace.step(&r, &s)
		trace.resolve(&r, out[k][:])
		trace.destroy(&r)
	}
	differ := 0
	for p, i in out[0] do if p != out[1][i] do differ += 1
	testing.expectf(t, differ == 0, "with and without the box tree %d pixels differ", differ)
}

@(test)
far_and_near_tiny_spheres_cast_a_shadow_without_acne :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.9, 0.3, 0.2}})
	// A tiny ball on the ground, one at the origin and one 5000 units away.
	_ = scene.add_node(&s, "Near", scene.Shape(scene.Sphere{radius = 0.01}), {0, 0.01, 0}, mat)
	_ = scene.add_node(&s, "Far", scene.Shape(scene.Sphere{radius = 0.01}), {5000, 0.01, 0}, mat)
	down := scene.Vec3{0, -1, 0}

	sample_ground :: proc(s: ^scene.Scene, p: scene.Vec3, down: scene.Vec3) -> f32 {
		c := trace.sample(s, scene.Ray{origin = p + scene.Vec3{0, 0.001, 0}, dir = down})
		return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
	}
	near_shadow := sample_ground(&s, {0, 0, 0}, down)
	near_open := sample_ground(&s, {0.5, 0, 0}, down)
	far_shadow := sample_ground(&s, {5000, 0, 0}, down)
	far_open := sample_ground(&s, {5000.5, 0, 0}, down)
	testing.expectf(t, near_shadow < near_open * 0.95, "near ball shadows the ground (%v < %v)", near_shadow, near_open)
	testing.expectf(t, far_shadow < far_open * 0.95, "far ball shadows the ground (%v < %v)", far_shadow, far_open)
	testing.expectf(t, far_open > 0.3, "open far ground is lit, not acne-black (%v)", far_open)
}

@(test)
bvh_bounds_cover_box_cylinder_and_torus :: proc(t: ^testing.T) {
	W :: 32
	H :: 32
	s := scene.default_scene()
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.7, 0.3}})
	_ = scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {0.8, 0.8, 0.8}}), {0.6, 1.4, 1.0}, mat)
	_ = scene.add_node(&s, "Cyl", scene.Shape(scene.Cylinder{radius = 0.35, height = 1.2}), {-0.8, 1.0, 1.2}, mat)
	_ = scene.add_node(&s, "Tor", scene.Shape(scene.Torus{major = 0.5, minor = 0.18}), {0, 1.3, 2.0}, mat)
	// Rotate and scale them so the world AABBs have to be real AABBs, not the local box.
	s.nodes[2].xform.rotation = linalg.quaternion_from_euler_angle_x_f32(0.7)
	s.nodes[2].xform.scale = {1.2, 0.8, 1.0}
	s.nodes[3].xform.rotation = linalg.quaternion_from_euler_angle_y_f32(0.4)
	s.nodes[4].xform.rotation = linalg.quaternion_from_euler_angle_z_f32(0.9)

	a := make([]u32, W * H)
	b := make([]u32, W * H)
	defer delete(a)
	defer delete(b)
	r1 := trace.make_renderer(W, H, true, true)
	for !trace.done(&r1) do _ = trace.step(&r1, &s)
	trace.resolve(&r1, a)
	trace.destroy(&r1)
	r2 := trace.make_renderer(W, H, true, false)
	for !trace.done(&r2) do _ = trace.step(&r2, &s)
	trace.resolve(&r2, b)
	trace.destroy(&r2)
	differ := 0
	for p, i in a do if p != b[i] do differ += 1
	testing.expectf(t, differ == 0, "BVH bounds for box/cylinder/torus differ on %d pixels", differ)
}

@(test)
surface_offsets_stay_small_far_from_the_origin :: proc(t: ^testing.T) {
	near := trace.surface_offset({0, 0, 0})
	far := trace.surface_offset({5000, 0, 0})
	testing.expectf(t, near >= 1e-4, "near offset is not zero (%v)", near)
	testing.expectf(t, far > near, "offset grows with distance (%v > %v)", far, near)
	testing.expectf(t, far < 0.005, "far offset is smaller than the 0.01 test sphere (%v)", far)
}

@(test)
sunny_torus_points_are_not_self_shadowed :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.7, 0.4}})
	_ = scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 0.35}), {0, 0, 0}, mat)

	// The top of the tube is directly sunlit. A self-shadowing hit (from a root that
	// is not on the surface) makes these pixels ambient-only and much darker.
	for i in 0 ..< 24 {
		u := f32(i) / 24 * 2 * math.PI
		p := scene.Vec3{math.cos(u), 0.35, math.sin(u)}
		n := scene.Vec3{0, 1, 0}
		c := trace.sample(&s, scene.Ray{origin = p + n * 2, dir = -n})
		l := c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
		testing.expectf(t, l > 0.3, "sunny torus point %d is self-shadowed (luma %v)", i, l)
	}
}

@(test)
emission_is_visible_as_light :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	mat := scene.add_material(&s, scene.Material{emission = {2, 0.5, 0.2}})
	_ = scene.add_node(&s, "Lamp", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
	c := trace.sample(&s, scene.Ray{origin = {0, 0, 5}, dir = {0, 0, -1}})
	testing.expectf(t, c.r > 1.5 && c.r > c.b * 4, "emission comes back as light (%v)", c)
}

@(test)
renderer_stops_at_the_requested_pass_count :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(32, 32, true, true, 3)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expectf(t, trace.samples(&r) == 3, "stopped after %d samples, wanted 3", trace.samples(&r))
	testing.expect(t, trace.done(&r), "the renderer reports itself done")
}

@(test)
csg_sphere_minus_sphere_shows_the_cut_material :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.25 0.55 0.85 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Cut" difference
  material 0
node "Ball" sphere radius 1
  parent 1
  material 1
node "Bite" sphere radius 0.55
  parent 1
  position 0.55 0.2 0
  material 2`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {5, 0, 0}, dir = {-1, 0, 0}})
	testing.expect(t, ok, "the cut sphere is hit from the cavity side")
	testing.expectf(t, h.color.b > h.color.r, "the cut face uses the subtracted sphere's blue (%v)", h.color)
}

@(test)
csg_intersection_and_touching_union :: proc(t: ^testing.T) {
	inter := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.25 0.55 0.85 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Both" intersection
  material 0
node "Box" box size 2.4 2.4 2.4
  parent 1
  material 1
node "Ball" sphere radius 1
  parent 1
  material 2`)
	defer scene.destroy(&inter)
	h, ok := trace.hit_scene(&inter, scene.Ray{origin = {-5, 0, 0}, dir = {1, 0, 0}})
	testing.expect(t, ok, "the intersection is hit")
	testing.expectf(t, abs(h.t - 4) < 1e-4, "intersection starts on the sphere at 4, got %v", h.t)
	testing.expectf(t, h.color.b > h.color.r, "the sphere surface is the entry")

	touch := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Touch" union
  material 0
node "Left" box size 2 2 2
  parent 1
  position -1 0 0
  material 1
node "Right" box size 2 2 2
  parent 1
  position 1 0 0
  material 1`)
	defer scene.destroy(&touch)
	ht, okt := trace.hit_scene(&touch, scene.Ray{origin = {-5, 0, 0}, dir = {1, 0, 0}})
	testing.expect(t, okt, "the touching boxes are hit")
	testing.expectf(t, abs(ht.t - 3) < 1e-4, "the shared face is not a visible inner surface, got %v", ht.t)
}

@(test)
csg_union_has_no_inner_surface_and_plane_cuts :: proc(t: ^testing.T) {
	glass := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.9 0.9 0.9 roughness 0 metal 0 ior 1.5 transmission 1 emission 0 0 0
node "Glass" union
  material 0
node "A" sphere radius 1
  parent 1
  position -0.5 0 0
  material 1
node "B" sphere radius 1
  parent 1
  position 0.5 0 0
  material 1`)
	defer scene.destroy(&glass)
	hg, okg := trace.hit_scene(&glass, scene.Ray{origin = {0, 0, 0}, dir = {1, 0, 0}})
	testing.expect(t, okg, "the glass union is hit from inside")
	testing.expectf(t, abs(hg.t - 1.5) < 1e-4, "the union exits at 1.5, not an inner face at 0.5: got %v", hg.t)

	cut := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.25 0.55 0.85 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Half" difference
  material 0
node "Ball" sphere radius 1
  parent 1
  material 1
node "Floor" plane
  parent 1
  material 2`)
	defer scene.destroy(&cut)
	hc, okc := trace.hit_scene(&cut, scene.Ray{origin = {0, -5, 0}, dir = {0, 1, 0}})
	testing.expect(t, okc, "the cut hemisphere is hit from below")
	testing.expectf(t, abs(hc.t - 5) < 1e-4, "the cut plane is at y=0, got %v", hc.t)
	testing.expectf(t, hc.color.b > hc.color.r, "the cut face uses the plane's blue")
}

@(test)
csg_three_levels_nest :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.25 0.55 0.85 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.3 0.7 0.35 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Outer" union
  material 0
node "Cut" difference
  parent 1
  material 0
node "Ball" sphere radius 1
  parent 2
  material 1
node "Bite" box size 1 1 1
  parent 2
  position 0.6 0.6 0.6
  material 2
node "Extra" sphere radius 0.5
  parent 1
  position -1.2 0 0
  material 3`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {-5, 0, 0}, dir = {1, 0, 0}})
	testing.expect(t, ok, "the three-level CSG tree is hit")
	testing.expectf(t, abs(h.t - 3.3) < 1e-4, "the extra sphere starts at 3.3, got %v", h.t)
}

@(test)
csg_object_casts_a_shadow :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 1 0 yaw 0.6 pitch 0.35 distance 8 fov 45
sky top 0.30 0.50 0.80 horizon 0.85 0.88 0.90
light sun dir 0.45 0.80 0.30 color 1 0.97 0.90
material color 0.52 0.50 0.46 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.82 0.35 0.26 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.24 0.55 0.82 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Ground" plane
  material 0
node "Bowl" difference
  material 0
node "Ball" sphere radius 1
  parent 2
  position 0 1 0
  material 1
node "Bite" sphere radius 0.55
  parent 2
  position 0.55 1.2 0.2
  material 2`)
	defer scene.destroy(&s)
	shadow := trace.sample(&s, scene.Ray{origin = {-0.56, 0.001, -0.38}, dir = {0, 1, 0}})
	open := trace.sample(&s, scene.Ray{origin = {3, 0.001, 0}, dir = {0, 1, 0}})
	luma :: proc(c: scene.Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
	testing.expectf(t, luma(shadow) < luma(open) * 0.9, "CSG shadow %v is darker than open ground %v", luma(shadow), luma(open))
}

@(test)
heightfield_ray_hits_a_sample_height_and_a_valley_is_empty :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.6, 0.3}})
	samples := make([]f32, 9)
	copy(samples, []f32{0, 0, 0, 1, 0, 1, 0, 0, 0})
	hf := scene.Heightfield{res = {3, 3}, samples = samples, size = {2, 1, 2}}
	_ = scene.add_node(&s, "Hill", scene.Shape(hf), {0, 0, 0}, mat)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {-1, 5, 0}, dir = {0, -1, 0}})
	testing.expect(t, ok, "the top sample is hit")
	testing.expectf(t, abs(h.t - 4) < 1e-4, "top at y=1 gives t=4, got %v", h.t)

	_, miss := trace.hit_scene(&s, scene.Ray{origin = {0, 0.1, -5}, dir = {0, 0, 1}})
	testing.expect(t, !miss, "a horizontal ray through the valley misses")
}

@(test)
a_lamp_brightens_the_ground_next_to_it :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0.8 0 yaw 0.6 pitch 0.35 distance 8 fov 45
sky top 0.2 0.3 0.5 horizon 0.5 0.55 0.6
light sun dir 0.4 0.8 0.3 color 0.1 0.1 0.1
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 1 0.9 0.7 roughness 0.5 metal 0 ior 0 transmission 0 emission 8 6 3
node "Ground" plane
  material 0
node "Lamp" sphere radius 0.3
  position 0 1 0
  material 1`)
	defer scene.destroy(&s)
	luma :: proc(c: scene.Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
	near, far: f32
	for i in 0 ..< 16 {
		near += luma(trace.sample_seed(&s, scene.Ray{origin = {0.5, 2, 0}, dir = {0, -1, 0}}, u64(i)))
		far += luma(trace.sample_seed(&s, scene.Ray{origin = {5, 2, 0}, dir = {0, -1, 0}}, u64(i)))
	}
	testing.expectf(t, near > far * 1.5, "lamp ground %v is brighter than far %v", near, far)
}

@(test)
materials_lamp_lights_the_ground_next_to_it :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/materials.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "examples/materials.odinray did not load: %s", msg)
	luma :: proc(c: scene.Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
	near, far: f32
	for i in 0 ..< 8 {
		near += luma(trace.sample_seed(&s, scene.Ray{origin = {0, 2, 2.2}, dir = {0, -1, 0}}, u64(i)))
		far += luma(trace.sample_seed(&s, scene.Ray{origin = {5, 2, 0}, dir = {0, -1, 0}}, u64(i)))
	}
	testing.expectf(t, near > far * 1.2, "materials lamp ground %.3f is brighter than far %.3f", near, far)
}

@(test)
csg_roots_use_the_bvh_when_there_are_many :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	ball_mat := scene.add_material(&s, scene.Material{color = {0.85, 0.3, 0.25}})
	bite_mat := scene.add_material(&s, scene.Material{color = {0.25, 0.55, 0.85}})
	for i in 0 ..< 9 {
		op := scene.add_node(&s, "Bowl", scene.CSG_Op.Difference, {f32(i) * 1.2, 0, 0}, 0)
		ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.3}), {0, 0.3, 0}, ball_mat)
		bite := scene.add_node(&s, "Bite", scene.Shape(scene.Sphere{radius = 0.16}), {0.1, 0.37, 0}, bite_mat)
		s.nodes[int(ball) - 1].parent = op
		s.nodes[int(bite) - 1].parent = op
	}
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {0, 0.3, 5}, dir = {0, 0, -1}})
	testing.expect(t, ok, "a bowl in the CSG BVH is hit")
	testing.expectf(t, abs(h.t - 4.7) < 1e-3, "the first bowl is at 4.7, got %v", h.t)
	testing.expectf(t, h.color.r > h.color.b, "the outer sphere's colour is hit")
}

@(test)
glass_casts_a_tinted_shadow_not_a_solid_one :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	ground := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}})
	glass := scene.add_material(&s, scene.Material{color = {0.9, 0.9, 0.9}, transmission = 1, ior = 1.5})
	opaque := scene.add_material(&s, scene.Material{color = {0.05, 0.05, 0.05}})
	_ = scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, ground)
	_ = scene.add_node(&s, "Glass", scene.Shape(scene.Sphere{radius = 1}), {-2, 1, 0}, glass)
	_ = scene.add_node(&s, "Opaque", scene.Shape(scene.Sphere{radius = 1}), {2, 1, 0}, opaque)
	luma :: proc(c: scene.Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
	gs, os: f32
	for i in 0 ..< 16 {
		gs += luma(trace.sample_seed(&s, scene.Ray{origin = {-2.6, 2, -0.37}, dir = {0, -1, 0}}, u64(i)))
		os += luma(trace.sample_seed(&s, scene.Ray{origin = {2.6, 2, -0.37}, dir = {0, -1, 0}}, u64(i)))
	}
	testing.expectf(t, gs > os * 1.2, "glass shadow %.3f is lighter than opaque %.3f", gs, os)
}

@(test)
glass_reflects_a_red_sphere :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	glass := scene.add_material(&s, scene.Material{color = {1, 1, 1}, transmission = 1, ior = 1.5})
	red := scene.add_material(&s, scene.Material{color = {0.9, 0.05, 0.02}})
	_ = scene.add_node(&s, "Glass", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, glass)
	_ = scene.add_node(&s, "Red", scene.Shape(scene.Sphere{radius = 0.5}), {2, 0, 2}, red)
	ray := scene.Ray{origin = {3, 0, 3}, dir = maths.normalize(scene.Vec3{-1, 0, -1})}
	c := trace.sample_seed(&s, ray, 0)
	for i in 1 ..< 8 {
		c += trace.sample_seed(&s, ray, u64(i))
	}
	testing.expectf(t, c.r > c.g * 1.5 && c.r > c.b * 1.5, "glass reflection is red (%v)", c)
}

@(test)
glowing_box_lights_the_ground :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0.8 0 yaw 0.6 pitch 0.35 distance 8 fov 45
sky top 0.1 0.15 0.25 horizon 0.25 0.3 0.35
light sun dir 0.4 0.8 0.3 color 0.05 0.05 0.05
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 1 0.8 0.5 roughness 0.5 metal 0 ior 0 transmission 0 emission 8 5 2
node "Ground" plane
  material 0
node "Lamp" box size 0.5 0.5 0.5
  position 0 0.6 0
  rotation 0 0.382683 0 0.92388
  material 1`)
	defer scene.destroy(&s)
	luma :: proc(c: scene.Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
	near, far: f32
	for i in 0 ..< 16 {
		near += luma(trace.sample_seed(&s, scene.Ray{origin = {0, 2, 0}, dir = {0, -1, 0}}, u64(i)))
		far += luma(trace.sample_seed(&s, scene.Ray{origin = {5, 2, 0}, dir = {0, -1, 0}}, u64(i)))
	}
	testing.expectf(t, near > far * 1.5, "glowing box ground %.3f is brighter than far %.3f", near, far)
}

@(test)
csg_op_transform_rotates_and_scales_children :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 8 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.25 0.55 0.85 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Both" union
  rotation 0 0.707107 0 0.707107
  scale 2 1 1
  material 0
node "Ball" sphere radius 1
  parent 1
  material 1
node "Extra" sphere radius 0.5
  parent 1
  position 0 0 2
  material 2`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {5, 0, 0}, dir = {-1, 0, 0}})
	testing.expect(t, ok, "the transformed CSG is hit")
	testing.expectf(t, abs(h.t - 2.5) < 1e-4, "rotated+scaled extra sphere starts at x=2.5 (t=2.5), got %v", h.t)
	testing.expectf(t, h.color.b > h.color.r, "the extra sphere is the nearest surface")
}

@(test)
csg_child_can_be_rotated :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 2 yaw 0.5 pitch 0.3 distance 8 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "One" union
  material 0
node "Box" box size 1 1 1
  parent 1
  position 0 0 2
  rotation 0 0.382683 0 0.92388
  material 1`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {0, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, ok, "the rotated child is hit")
	testing.expectf(t, abs(h.t - 2.292893) < 1e-3, "rotated box near face at t=2.293, got %v", h.t)
}

@(test)
patterns_have_two_colours_and_do_not_swim :: proc(t: ^testing.T) {
	a := scene.Vec3{0.2, 0.7, 0.2}
	b := scene.Vec3{0.9, 0.2, 0.1}
	chk := trace.Material_Pattern{kind = .Checker, color_b = b, scale = 1}
	c0 := trace.pattern_at(chk, a, {0.2, 0.2, 0.2}, {0, 1, 0})
	c1 := trace.pattern_at(chk, a, {1.2, 0.2, 0.2}, {0, 1, 0})
	testing.expectf(t, (c0 == a && c1 == b) || (c0 == b && c1 == a), "checker colours %v %v", c0, c1)
	// The same local point gives the same pattern regardless of camera: call twice.
	again := trace.pattern_at(chk, a, {1.2, 0.2, 0.2}, {0, 1, 0})
	testing.expect(t, again == c1, "pattern is evaluated in shape space, not camera space")

	stripe := trace.Material_Pattern{kind = .Stripes, color_b = b, scale = 1}
	s0 := trace.pattern_at(stripe, a, {0.2, 0, 0}, {0, 1, 0})
	s1 := trace.pattern_at(stripe, a, {1.2, 0, 0}, {0, 1, 0})
	testing.expect(t, s0 != s1, "stripes alternate")

	noise := trace.Material_Pattern{kind = .Noise, color_b = b, scale = 0.5}
	n0 := trace.pattern_at(noise, a, {0.1, 0.2, 0.3}, {0, 1, 0})
	n1 := trace.pattern_at(noise, a, {1.7, 0.2, 0.3}, {0, 1, 0})
	testing.expect(t, n0 != n1, "noise varies across the surface")
}

@(test)
terrain_pattern_has_low_rock_and_high_colours :: proc(t: ^testing.T) {
	low := scene.Vec3{0.2, 0.45, 0.2}
	rock := scene.Vec3{0.4, 0.4, 0.4}
	high := scene.Vec3{0.95, 0.95, 0.95}
	p := trace.Material_Pattern{kind = .Terrain, color_b = rock, color_c = high, low = 0, high = 1, slope = 0.2}
	c_low := trace.pattern_at(p, low, {0, 0.1, 0}, {0, 1, 0})
	c_rock := trace.pattern_at(p, low, {0, 0.5, 0}, {1, 0.05, 0})
	c_high := trace.pattern_at(p, low, {0, 0.95, 0}, {0, 1, 0})
	testing.expectf(t, c_low.g > c_low.r && c_low.g > c_low.b, "low is green %v", c_low)
	testing.expectf(t, abs(c_rock.r - c_rock.g) < 0.1 && abs(c_rock.g - c_rock.b) < 0.1, "steep is grey %v", c_rock)
	testing.expectf(t, c_high.r > 0.8 && c_high.g > 0.8 && c_high.b > 0.8, "high is white %v", c_high)
}

@(test)
sun_disc_and_haze_are_optional :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	off := s.sky
	off.sun_disc = false
	off.haze = 0
	on := s.sky
	on.sun_disc = true
	on.sun_glow = 1
	on.horizon_glow = 0.3
	on.haze = 0.01
	plain := trace.sky_at(&s, s.lights[0].dir, off)
	bright := trace.sky_at(&s, s.lights[0].dir, on)
	testing.expectf(t, bright.r + bright.g + bright.b > plain.r + plain.g + plain.b + 1, "sun disc brightens the sky")
	near := trace.haze_at({0.2, 0.4, 0.2}, s.sky.horizon, 0.02, 10)
	far := trace.haze_at({0.2, 0.4, 0.2}, s.sky.horizon, 0.02, 200)
	testing.expectf(t, far.r > near.r && far.g > near.g, "far colour moves toward the horizon")
	zero := trace.haze_at({0.2, 0.4, 0.2}, s.sky.horizon, 0, 200)
	testing.expect(t, zero == scene.Vec3{0.2, 0.4, 0.2}, "haze 0 is pixel-identical")
}

@(test)
renderer_pattern_table_paints_a_checker :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.materials[0].color = {0.10, 0.75, 0.20}
	r := trace.make_renderer(32, 32)
	defer trace.destroy(&r)
	s.materials[0].pattern = scene.Pattern{kind = .Checker, color_b = {0.9, 0.1, 0.1}, scale = 0.8}
	for !trace.done(&r) do _ = trace.step(&r, &s)
	out := make([]u32, 32 * 32)
	defer delete(out)
	trace.resolve(&r, out)
	red, green := 0, 0
	for p in out {
		rr := int(p >> 16 & 0xff)
		gg := int(p >> 8 & 0xff)
		if rr > gg + 30 do red += 1
		if gg > rr + 10 do green += 1
	}
	testing.expectf(t, red > 20 && green > 20, "checker shows both colours (red=%d green=%d)", red, green)
}

@(test)
sun_glow_stays_blue_sixty_degrees_away :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	k := s.sky
	k.sun_disc = true
	k.sun_glow = 1
	k.horizon_glow = 0
	// Exactly 60 degrees from the sun direction.
	sun := maths.normalize(s.lights[0].dir)
	side := maths.normalize(maths.cross(sun, {0, 1, 0}))
	dir := sun * math.cos(math.to_radians_f32(60)) + side * math.sin(math.to_radians_f32(60))
	c := trace.sky_at(&s, dir, k)
	testing.expectf(t, c.b > c.r, "60 degrees away, glow 1 is still blue (%v)", c)
}

@(test)
checker_edges_are_antialiased_by_jitter :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	s.materials[0].color = {0.02, 0.02, 0.02}
	s.materials[0].pattern = scene.Pattern{kind = .Checker, color_b = {0.98, 0.05, 0.05}, scale = 0.8}
	s.camera = scene.Camera{target = {0, 0.4, 0}, yaw = 0.4, pitch = 0.12, distance = 5, fov_y = math.to_radians_f32(50)}
	count_mixed :: proc(s: ^scene.Scene) -> int {
		r := trace.make_renderer(64, 64)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		out := make([]u32, 64 * 64)
		defer delete(out)
		trace.resolve(&r, out)
		n := 0
		for y in 32 ..< 64 {
			for x in 0 ..< 64 {
				p := out[y * 64 + x]
				rr := int(p >> 16 & 0xff)
				gg := int(p >> 8 & 0xff)
				bb := int(p & 0xff)
				if rr > 30 && rr < 220 && gg < 60 && bb < 60 do n += 1
			}
		}
		return n
	}
	with_checker := count_mixed(&s)
	testing.expectf(t, with_checker > 5, "checker edges have in-between pixels (%d)", with_checker)
}

@(test)
heightfield_block_max_includes_the_next_vertex :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[0].hidden = true
	s.nodes[1].hidden = true
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.6, 0.3}})
	samples := make([]f32, 17 * 17)
	for z in 0 ..< 17 {
		for x in 8 ..< 17 do samples[z * 17 + x] = 1
	}
	hf := scene.Heightfield{res = {17, 17}, samples = samples, size = {16, 2, 16}}
	_ = scene.add_node(&s, "Step", scene.Shape(hf), {0, 0, 0}, mat)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {-5, 1.5, 0}, dir = {1, 0, 0}})
	testing.expect(t, ok, "the slope at the block seam is hit")
	testing.expectf(t, h.point.x > -0.6 && h.point.x < 0.1, "hit is on the block-seam slope, got x=%v", h.point.x)
}

@(test)
haze_fades_a_plain_diffuse_hit :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := scene.camera_ray(s.camera, 0.5, 0.5, 16.0 / 9.0)
	clear := trace.sample(&s, r)
	s.sky.haze = 0.5
	scene.touch(&s)
	hazy := trace.sample(&s, r)
	testing.expect(t, abs(hazy.x - clear.x) + abs(hazy.y - clear.y) + abs(hazy.z - clear.z) > 0.05)
}

@(test)
hills_render_has_no_isolated_terrain_specks :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/hills.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "hills did not load: %s", msg)
	r := trace.make_renderer(64, 64)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	out := make([]u32, 64 * 64)
	defer delete(out)
	trace.resolve(&r, out)
	luma :: proc(p: u32) -> f32 {
		return 0.2126 * f32(p >> 16 & 0xff) + 0.7152 * f32(p >> 8 & 0xff) + 0.0722 * f32(p & 0xff)
	}
	bad := 0
	for y in 1 ..< 63 {
		for x in 1 ..< 63 {
			vals: [9]f32
			k := 0
			for yy in y - 1 ..= y + 1 {
				for xx in x - 1 ..= x + 1 {
					vals[k] = luma(out[yy * 64 + xx])
					k += 1
				}
			}
			// insertion sort the nine values
			for i in 1 ..< 9 {
				j := i
				for j > 0 && vals[j - 1] > vals[j] {
					vals[j - 1], vals[j] = vals[j], vals[j - 1]
					j -= 1
				}
			}
			m := vals[4]
			if m > 5 && abs(luma(out[y * 64 + x]) - m) / m > 0.35 do bad += 1
		}
	}
	testing.expectf(t, bad < 8, "terrain has %d isolated specks", bad)
}

@(test)
terrain_block_max_is_reused_on_camera_edits :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/hills.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "hills did not load: %s", msg)
	r := trace.make_renderer(32, 32)
	defer trace.destroy(&r)
	_ = trace.step(&r, &s)
	first: rawptr
	for sh in r.snap.scene.shapes {
		if sh.kind == .Heightfield { first = rawptr(&sh.hf.block_max[0]); break }
	}
	testing.expect(t, first != nil, "the first snapshot has terrain blocks")
	scene.orbit(&s, 0.01, 0, 1)
	_ = trace.step(&r, &s)
	second: rawptr
	for sh in r.snap.scene.shapes {
		if sh.kind == .Heightfield { second = rawptr(&sh.hf.block_max[0]); break }
	}
	testing.expect(t, first == second, "camera edit reused the terrain blocks")
}

@(test)
draft_scale_resolves_bilinear :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(4, 4, true, true, 1, 0, false, 2)
	defer trace.destroy(&r)
	testing.expect(t, r.w == 2 && r.h == 2, "draft traces at half resolution")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	r.snap.accum[0] = {0, 0, 0}
	r.snap.accum[1] = {1, 0, 0}
	r.snap.accum[2] = {0, 1, 0}
	r.snap.accum[3] = {1, 1, 0}
	r.passes = 1
	out := make([]u32, 16)
	defer delete(out)
	trace.resolve(&r, out)
	mid := out[1 * 4 + 1]
	testing.expectf(t, mid == maths.pack_rgb({0.25, 0.25, 0}), "bilinear midpoint is 0.25, got %08x", mid)
}

@(test)
height_cache_is_bounded_when_terrains_change :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/hills.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "hills did not load: %s", msg)
	r := trace.make_renderer(32, 32)
	defer trace.destroy(&r)
	for i in 0 ..< 21 {
		if i == 20 {
			// Old snapshots are freed once the render threads let go of them, and the cache is
			// pruned on the next build; give a slow machine a second before that last edit.
			for _ in 0 ..< 100 { _ = trace.step(&r, &s); time.sleep(10 * time.Millisecond) }
		}
		for &n in s.nodes {
			if hf, ok := scene.as_heightfield(n); ok {
				hf.samples[100] = f32(i) / 20
				break
			}
		}
		scene.touch(&s)
		_ = trace.step(&r, &s)
	}
	testing.expectf(t, len(r.height_cache) <= 4, "height cache grew to %d entries", len(r.height_cache))
}

@(test)
draft_scale_handles_odd_sizes_and_short_buffers :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(33, 18, true, true, 1, 0, false, 4)
	defer trace.destroy(&r)
	testing.expect(t, r.w == 8 && r.h == 4, "odd 33x18 at scale 4 traces 8x4")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	out := make([]u32, 33 * 18)
	defer delete(out)
	trace.resolve(&r, out)
	testing.expectf(t, out[32 * 18 + 17] == maths.pack_rgb(r.snap.accum[3 * 8 + 7] / f32(r.passes)), "edge draft pixel maps to the last trace pixel")
	short := make([]u32, 10)
	defer delete(short)
	trace.resolve(&r, short)   // must not write past the short buffer
}

@(test)
draft_can_refine_to_full_size :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(16, 16, true, true, 1, 0, false, 2, true)
	defer trace.destroy(&r)
	testing.expect(t, r.w == 8 && r.h == 8, "starts at half resolution")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expect(t, r.refined, "the draft refined")
	testing.expect(t, r.scale == 1 && r.w == 16 && r.h == 16, "refined at full resolution")
	testing.expect(t, r.snap != nil && r.snap.w == 16 && r.snap.h == 16, "the full-size snapshot replaced the draft")
	testing.expect(t, r.retired == nil && r.spare == nil, "the draft snapshot and spare were released")
	testing.expect(t, trace.samples(&r) == 1, "the full picture starts from zero and takes one sample")
}

@(test)
draft_bilinear_uses_the_actual_trace_ratio :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(5, 3, true, true, 1, 0, false, 2)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expect(t, r.w == 2 && r.h == 1, "5x3 at scale 2 traces 2x1")
	r.snap.accum[0] = {0, 0, 0}
	r.snap.accum[1] = {1, 0, 0}
	r.passes = 1
	out := make([]u32, 5 * 3)
	defer delete(out)
	trace.resolve(&r, out)
	// x=3 maps to 0.9 of the right trace pixel: (3.5*2/5 - 0.5) = 0.9.
	testing.expectf(t, out[1 * 5 + 3] == maths.pack_rgb({0.9, 0, 0}), "odd-width bilinear blend is 0.9, got %08x", out[1 * 5 + 3])
}

@(test)
refine_preview_is_the_draft_picture :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	draft := trace.make_renderer(16, 16, true, true, 1, 0, false, 2)
	for !trace.done(&draft) do _ = trace.step(&draft, &s)
	draft_pic := make([]u32, 16 * 16)
	defer delete(draft_pic)
	trace.resolve(&draft, draft_pic)
	trace.destroy(&draft)

	r := trace.make_renderer(16, 16, true, true, 1, 0, false, 2, true)
	defer trace.destroy(&r)
	for !r.refined do _ = trace.step(&r, &s)
	shown := make([]u32, 16 * 16)
	defer delete(shown)
	trace.resolve(&r, shown)
	differ := 0
	for p, i in draft_pic do if p != shown[i] do differ += 1
	testing.expectf(t, differ == 0, "the refine preview equals the draft (%d pixels differ)", differ)
}

@(test)
refine_restarts_at_draft_after_an_edit :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(16, 16, true, true, 1, 0, false, 2, true)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expect(t, r.scale == 1 && r.refined, "full picture after refinement")
	scene.orbit(&s, 0.1, 0, 1)
	_ = trace.step(&r, &s)
	testing.expect(t, r.scale == 2 && r.w == 8 && r.h == 8, "an edit returns to the draft size")
	testing.expect(t, !r.refined, "the edit clears refined")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expect(t, r.scale == 1 && r.refined, "it refined again after the edit")
}

@(test)
refine_draft_stops_after_draft_passes :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(16, 16, true, true, 8, 0, false, 2, true, 3)
	defer trace.destroy(&r)
	for !r.refined do _ = trace.step(&r, &s)
	testing.expectf(t, r.draft_samples == 3, "draft stopped after %d samples, wanted 3", r.draft_samples)
	testing.expect(t, r.scale == 1 && r.full_samples == 0, "full pass starts from zero")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expect(t, trace.samples(&r) == 8, "full phase still runs max_passes")
}

@(test)
flat_scene_settles_before_max_passes :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	r := trace.make_renderer(64, 64, true, true, 64)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expectf(t, trace.samples(&r) < 64, "flat scene stopped at %d samples", trace.samples(&r))
	testing.expectf(t, abs(trace.progress(&r) - 1) < 1e-6, "settled progress is 1")
}

@(test)
lamp_noise_does_not_settle_too_early :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/materials.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "materials did not load: %s", msg)
	r := trace.make_renderer(64, 64, true, true, 64)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expectf(t, trace.samples(&r) > 8, "lamp scene settled at only %d samples", trace.samples(&r))
}

@(test)
progress_covers_draft_and_full_phases :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := trace.make_renderer(16, 16, true, true, 4, 0, false, 2, true, 2, false)
	defer trace.destroy(&r)
	testing.expect(t, trace.progress(&r) == 0, "progress starts at 0")
	prev := f32(0)
	for !r.refined {
		_ = trace.step(&r, &s)
		p := trace.progress(&r)
		testing.expectf(t, p >= prev && p <= 0.5 + 1e-6, "draft progress is monotone: %v then %v", prev, p)
		prev = p
	}
	testing.expectf(t, abs(trace.progress(&r) - 0.5) < 1e-6, "draft end is 0.5")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expect(t, trace.progress(&r) == 1, "finished progress is 1")
}

@(test)
cone_hits_side_cap_and_apex :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.8 0.5 0.2 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Cone" cone radius 1 height 2
  material 0`)
	defer scene.destroy(&s)

	side, side_ok := trace.hit_scene(&s, scene.Ray{origin = {2, 0, 0}, dir = {-1, 0, 0}})
	testing.expect(t, side_ok, "the cone side is hit")
	testing.expectf(t, abs(side.t - 1.5) < 1e-4, "side hit at t=1.5, got %v", side.t)
	testing.expectf(t, abs(side.normal.x - 0.8944272) < 1e-4 && abs(side.normal.y - 0.4472136) < 1e-4, "side normal points out: %v", side.normal)

	base, base_ok := trace.hit_scene(&s, scene.Ray{origin = {0, -2, 0}, dir = {0, 1, 0}})
	testing.expect(t, base_ok, "the base cap is hit")
	testing.expectf(t, abs(base.t - 1) < 1e-4, "base hit at t=1, got %v", base.t)
	testing.expectf(t, base.normal.y < -0.99, "base normal points down: %v", base.normal)

	apex, apex_ok := trace.hit_scene(&s, scene.Ray{origin = {0, 2, 0}, dir = {0, -1, 0}})
	testing.expect(t, apex_ok, "an apex ray is hit")
	testing.expectf(t, abs(apex.t - 1) < 1e-3, "apex hit at t=1, got %v", apex.t)
	testing.expectf(t, abs(apex.point.y - 1) < 1e-3, "apex is at y=1")
}

@(test)
cone_works_in_a_boolean :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Cut" difference
node "Cone" cone radius 1 height 2
  parent 1
  material 0
node "Bite" sphere radius 0.4
  parent 1
  position 0 0 0
  material 1`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {2, 0, 0}, dir = {-1, 0, 0}})
	testing.expect(t, ok, "a cone boolean is hit")
	testing.expectf(t, abs(h.point.x - 0.5) < 1e-3, "the boolean entry is on the cone side, got x=%v", h.point.x)
}

@(test)
csg_scene_keeps_top_level_ground_pattern :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
pattern 0 checker color 0.2 0.2 0.22 scale 1
node "Ground" plane
  material 0
node "Cut" difference
node "Ball" sphere radius 1
  parent 2
  material 1
node "Bite" sphere radius 0.4
  parent 2
  position 0.5 0 0
  material 1`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {5, 5, 5}, dir = {0, -1, 0}})
	testing.expect(t, ok, "the patterned ground is hit")
	testing.expectf(t, h.pattern.kind == .Checker, "the top-level ground keeps its checker, got %v", h.pattern.kind)
}

@(test)
csg_child_keeps_its_pattern :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
pattern 1 checker color 0.1 0.1 0.1 scale 0.5
node "Cut" difference
node "Ball" sphere radius 1
  parent 1
  material 0
node "Bite" sphere radius 0.4
  parent 1
  position 0.5 0 0
  material 1`)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {-0.5, 0, 0}, dir = {1, 0, 0}})
	testing.expect(t, ok, "the boolean cut surface is hit")
	testing.expectf(t, h.pattern.kind == .Checker, "the boolean child keeps its checker, got %v", h.pattern.kind)
}

@(test)
emissive_cone_lights_the_ground :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	s.lights[0].color = {0, 0, 0}
	mat := scene.add_material(&s, scene.Material{emission = {4, 1, 0.4}})
	cone := scene.add_node(&s, "Lamp Cone", scene.Shape(scene.Cone{radius = 0.7, height = 1.4}), {0, 1.5, 0}, mat)
	ray := scene.Ray{origin = {2, 2, 2}, dir = maths.normalize({-1, -1, -1})}
	lit: scene.Vec3
	for seed in 0 ..< 32 do lit += trace.sample_seed(&s, ray, u64(seed))
	lit /= 32
	s.nodes[cone - 1].hidden = true
	dark: scene.Vec3
	for seed in 0 ..< 32 do dark += trace.sample_seed(&s, ray, u64(seed))
	dark /= 32
	testing.expectf(t, lit.r > dark.r + 0.02 && lit.r > lit.b, "the cone lights the ground (%v vs %v)", lit, dark)
}

@(test)
lamp_in_a_boolean_scene_lights_the_table :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/lamp.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "lamp example did not load: %s", msg)
	ray := scene.Ray{origin = {-0.7, 1.3, -0.18}, dir = {0, -1, 0}}
	lit: scene.Vec3
	for seed in 0 ..< 32 do lit += trace.sample_seed(&s, ray, u64(seed))
	for i in 1 ..< 7 do s.nodes[i].hidden = true
	dark: scene.Vec3
	for seed in 0 ..< 32 do dark += trace.sample_seed(&s, ray, u64(seed))
	testing.expectf(t, lit.r > dark.r * 1.1, "the lamp adds light through the boolean scene (%v vs %v)", lit, dark)
}

@(test)
lamp_samples_keep_the_mean_within_two_percent :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/lamp.odinray", &s)
	defer scene.destroy(&s)
	testing.expectf(t, ok, "lamp example did not load: %s", msg)
	render_mean :: proc(s: ^scene.Scene, samples: int) -> f32 {
		r := trace.make_renderer(64, 64, true, true, 8, 0, false, 1, false, 4, false, samples)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		out := make([]u32, 64 * 64)
		defer delete(out)
		trace.resolve(&r, out)
		sum := f32(0)
		for p in out do sum += 0.2126 * f32(p >> 16 & 0xff) + 0.7152 * f32(p >> 8 & 0xff) + 0.0722 * f32(p & 0xff)
		return sum / f32(len(out))
	}
	one := render_mean(&s, 1)
	four := render_mean(&s, 4)
	testing.expectf(t, abs(four - one) / max(one, 1e-6) < 0.02, "lamp mean changed from %v to %v", one, four)
}

@(test)
quality_presets_have_the_expected_options :: proc(t: ^testing.T) {
	scale, refine, passes, lamps, diffuse := trace.quality_options(.Draft)
	testing.expect(t, scale == 2 && !refine && passes == 16 && lamps == 1 && !diffuse, "draft preset")
	scale, refine, passes, lamps, diffuse = trace.quality_options(.Normal)
	testing.expect(t, scale == 1 && !refine && passes == trace.MAX_PASSES && lamps == 1 && !diffuse, "normal preset")
	scale, refine, passes, lamps, diffuse = trace.quality_options(.Fine)
	testing.expect(t, scale == 1 && !refine && passes == 128 && lamps == 2 && !diffuse, "fine preset")
	r := trace.make_renderer_quality(16, 16, .Draft)
	defer trace.destroy(&r)
	testing.expect(t, r.scale == 2 && r.max_passes == 16 && r.lamp_samples == 1 && !r.diffuse_bounce, "quality renderer fields")
	f := trace.make_renderer_quality(16, 16, .Fine)
	defer trace.destroy(&f)
	testing.expect(t, f.scale == 1 && f.max_passes == 128 && f.lamp_samples == 2 && !f.settle, "fine runs all 128 passes")
}

@(test)
pick_inside_a_boolean_selects_the_boolean_root :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Cut" difference
node "Ball" sphere radius 1
  parent 1
  material 0
node "Bite" sphere radius 0.4
  parent 1
  position 0.5 0 0
  material 1`)
	defer scene.destroy(&s)
	id, _ := trace.pick(&s, scene.Ray{origin = {2, 0, 0}, dir = {-1, 0, 0}})
	testing.expectf(t, id == s.nodes[0].id, "pick returns the boolean root id %d, got %d", s.nodes[0].id, id)
}

@(test)
many_boolean_roots_use_a_bvh_and_match_the_direct_path :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0.8, 0}, yaw = 0.5, pitch = 0.4, distance = 12, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.85}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 0.97, 0.9}})
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}, roughness = 0.8})
	inner := scene.add_material(&s, scene.Material{color = {0.2, 0.4, 0.8}, roughness = 0.6})
	for i in 0 ..< 50 {
		x := f32(i % 10 - 5) * 1.2
		z := f32(i / 10 - 2) * 1.2
		op := scene.add_node(&s, "Cut", scene.Node_Kind(scene.CSG_Op.Difference), {x, 0.7, z}, mat)
		outer := scene.add_node(&s, "Outer", scene.Shape(scene.Sphere{radius = 0.45}), {0, 0, 0}, mat)
		s.nodes[outer - 1].parent = op
		bite := scene.add_node(&s, "Bite", scene.Shape(scene.Sphere{radius = 0.22}), {0.2, 0.1, 0}, inner)
		s.nodes[bite - 1].parent = op
	}
	render_pixels :: proc(s: ^scene.Scene, bvh: bool) -> ([]u32, bool) {
		r := trace.make_renderer(24, 16, true, bvh, 1, 0, false, 1, false, 4, false)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		out := make([]u32, 24 * 16)
		trace.resolve(&r, out)
		return out, len(r.snap.scene.csg_bvh) > 0
	}
	with_bvh, has_bvh := render_pixels(&s, true)
	defer delete(with_bvh)
	direct, direct_has := render_pixels(&s, false)
	defer delete(direct)
	testing.expect(t, has_bvh && !direct_has, "boolean roots are only in the BVH when enabled")
	for p, i in with_bvh do testing.expectf(t, p == direct[i], "pixel %d differs with and without the CSG BVH", i)
}

// Lamp brightness against the exact answer. Straight below a small flat lamp face of area A at
// distance d, a white matte floor reflects emission * A / (pi * d * d); below a disc of radius R
// the exact value is emission * R*R / (d*d + R*R).
@(test)
box_cylinder_and_cone_lamps_have_the_right_brightness :: proc(t: ^testing.T) {
	Case :: struct { name: string, shape: scene.Shape, y: f32, expect: f32 }
	cases := [3]Case{
		{"cylinder", scene.Cylinder{radius = 0.5, height = 1}, 2, 5 * 0.25 / (1.5 * 1.5 + 0.25)},
		{"box", scene.Box{size = {1, 1, 1}}, 10.5, 5 * 1 / (math.PI * 100)},
		{"cone", scene.Cone{radius = 0.5, height = 1}, 10.5, 5 * 0.25 / (100 + 0.25)},
	}
	for c in cases {
		s: scene.Scene
		floor := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
		glow := scene.add_material(&s, scene.Material{color = {1, 1, 1}, emission = {5, 5, 5}})
		scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, floor)
		scene.add_node(&s, "Lamp", c.shape, {0, c.y, 0}, glow)
		ray := scene.Ray{origin = {0, 1, 0}, dir = {0, -1, 0}}
		sum: f32
		N :: 20000
		for seed in 0 ..< N do sum += trace.sample_seed(&s, ray, u64(seed)).x
		got := sum / N
		testing.expectf(t, abs(got - c.expect) < c.expect * 0.07, "%s lamp: floor brightness %.4f, exact %.4f", c.name, got, c.expect)
		scene.destroy(&s)
	}
}

@(test)
sphere_lamp_brightness_matches_the_projected_area :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	s.lights[0].color = {0, 0, 0}
	s.sky.top = {0, 0, 0}
	s.sky.horizon = {0, 0, 0}
	s.materials[0].color = {1, 1, 1}
	mat := scene.add_material(&s, scene.Material{emission = {4, 4, 4}})
	_ = scene.add_node(&s, "Lamp", scene.Shape(scene.Sphere{radius = 0.5}), {0, 1.5, 0}, mat)
	ray := scene.Ray{origin = {0.6, 5, 0}, dir = {0, -1, 0}}
	sum: scene.Vec3
	for seed in 0 ..< 128 do sum += trace.sample_seed(&s, ray, u64(seed))
	sum /= 128
	d := math.sqrt(f32(0.6 * 0.6 + 1.5 * 1.5))
	cos_s := 1.5 / d
	want := f32(4 * 0.5 * 0.5 * cos_s / (d * d))
	testing.expectf(t, abs(sum.r - want) / want < 0.08, "sphere lamp %v, want %v", sum.r, want)
}

@(test)
torus_lamp_brightness_matches_quadrature :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	s.lights[0].color = {0, 0, 0}
	s.sky.top = {0, 0, 0}
	s.sky.horizon = {0, 0, 0}
	s.materials[0].color = {1, 1, 1}
	mat := scene.add_material(&s, scene.Material{emission = {2, 2, 2}})
	_ = scene.add_node(&s, "Lamp", scene.Shape(scene.Torus{major = 0.6, minor = 0.2}), {0, 1.5, 0}, mat)
	ray := scene.Ray{origin = {0, 5, 0}, dir = {0, -1, 0}}
	sum: scene.Vec3
	for seed in 0 ..< 256 do sum += trace.sample_seed(&s, ray, u64(seed))
	sum /= 256
	// Numerical reference: integrate the torus area at the origin.
	R, r, cy, L := f32(0.6), f32(0.2), f32(1.5), f32(2)
	want := f32(0)
	N :: 180
	for i in 0 ..< N {
		u := (f32(i) + 0.5) / N * 2 * math.PI
		for j in 0 ..< N {
			v := (f32(j) + 0.5) / N * 2 * math.PI
			rad := R + r * math.cos(v)
			px := rad * math.cos(u); py := cy + r * math.sin(v); pz := rad * math.sin(u)
			nx := math.cos(v) * math.cos(u); ny := math.sin(v); nz := math.cos(v) * math.sin(u)
			dx, dy, dz := -px, -py, -pz
			d2 := dx * dx + dy * dy + dz * dz
			d := math.sqrt(d2)
			cos_s := -dy / d
			cos_l := -(nx * dx + ny * dy + nz * dz) / d
			if cos_s > 0 && cos_l > 0 do want += L * cos_s * cos_l / (math.PI * d2) * (r * rad) * (2 * math.PI / N) * (2 * math.PI / N)
		}
	}
	testing.expectf(t, abs(sum.r - want) / want < 0.08, "torus lamp %v, quadrature %v", sum.r, want)
}

@(test)
sun_samples_average_the_sun_direction :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	s.sky.top = {0, 0, 0}
	s.sky.horizon = {0, 0, 0}
	s.lights[0].dir = maths.normalize({0.4, 0.8, 0.3})
	s.lights[0].color = {1, 1, 1}
	s.materials[0].color = {1, 1, 1}
	ray := scene.Ray{origin = {0, 5, 0}, dir = {0, -1, 0}}
	sum: f32
	for seed in 0 ..< 128 do sum += trace.sample_seed(&s, ray, u64(seed)).r
	sum /= 128
	testing.expectf(t, abs(sum - s.lights[0].dir.y) < 0.03, "sun average %v, want %v", sum, s.lights[0].dir.y)
}

@(test)
white_metal_and_glass_keep_all_light :: proc(t: ^testing.T) {
	for kind in 0 ..< 2 {
		s := scene.default_scene()
		defer scene.destroy(&s)
		s.nodes[1].hidden = true
		s.lights[0].color = {0, 0, 0}
		s.sky.top = {1, 1, 1}
		s.sky.horizon = {1, 1, 1}
		s.sky.haze = 0
		s.materials[0] = {color = {1, 1, 1}, roughness = 0}
		if kind == 0 do s.materials[0] = {color = {1, 1, 1}, metal = 1, roughness = 0}
		if kind == 1 do s.materials[0] = {color = {1, 1, 1}, transmission = 1, ior = 1.5, roughness = 0}
		c := trace.sample_seed(&s, scene.Ray{origin = {0, 5, 0}, dir = {0, -1, 0}}, 0)
		testing.expectf(t, abs(c.r - 1) < 0.02, "white %s returned %v", "metal" if kind == 0 else "glass", c.r)
	}
}

@(test)
pick_part_returns_the_child_and_the_boolean_root :: proc(t: ^testing.T) {
	s := load_scene(t, `odinray scene 1
camera target 0 0 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
light sun dir 0.4 0.8 0.3 color 1 0.97 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.85 0.3 0.25 roughness 0.7 metal 0 ior 0 transmission 0 emission 0 0 0
node "Cut" difference
node "Ball" sphere radius 1
  parent 1
  material 0
node "Bite" sphere radius 0.4
  parent 1
  position 0.5 0 0
  material 1`)
	defer scene.destroy(&s)
	root, child, _ := trace.pick_part(&s, scene.Ray{origin = {2, 0, 0}, dir = {-1, 0, 0}})
	testing.expectf(t, root == s.nodes[0].id, "root id %d, got %d", s.nodes[0].id, root)
	testing.expectf(t, child == s.nodes[1].id, "child id %d, got %d", s.nodes[1].id, child)
}

@(test)
picking_finds_a_shape_inside_a_moved_boolean :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {5, 1, 0}, m)
	ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, m)
	scene.find_node(&s, ball).parent = op
	id, part, _ := trace.pick_part(&s, scene.Ray{origin = {5, 1, 10}, dir = {0, 0, -1}})
	testing.expect(t, id == op && part == ball, "a ray at where the boolean is finds the ball inside it")
	miss, _, _ := trace.pick_part(&s, scene.Ray{origin = {0, 0, 10}, dir = {0, 0, -1}})
	testing.expect(t, miss == 0, "and nothing where the ball would be without its parent")
}

@(test)
pick_through_a_boolean_hole_does_not_hit_the_cutter :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.2, pitch = 0.1, distance = 6, fov_y = 0.7}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}, roughness = 0.8})
	op := scene.add_node(&s, "Cut", scene.Node_Kind(scene.CSG_Op.Difference), {0, 0, 0}, mat)
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, mat)
	s.nodes[box - 1].parent = op
	hole := scene.add_node(&s, "Hole", scene.Shape(scene.Cylinder{radius = 0.3, height = 3}), {0, 0, 0}, mat)
	s.nodes[hole - 1].parent = op
	defer scene.destroy(&s)
	id, child, _ := trace.pick_part(&s, scene.Ray{origin = {0, 5, 0}, dir = {0, -1, 0}})
	testing.expectf(t, id == 0 && child == 0, "the hole picks nothing, got root %d child %d", id, child)
}

@(test)
pick_on_an_overlap_returns_the_surface_child :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.2, pitch = 0.1, distance = 6, fov_y = 0.7}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}, roughness = 0.8})
	op := scene.add_node(&s, "Intersection", scene.Node_Kind(scene.CSG_Op.Intersection), {0, 0, 0}, mat)
	a := scene.add_node(&s, "A", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
	s.nodes[a - 1].parent = op
	b := scene.add_node(&s, "B", scene.Shape(scene.Sphere{radius = 1}), {1, 0, 0}, mat)
	s.nodes[b - 1].parent = op
	defer scene.destroy(&s)
	root, child, point := trace.pick_part(&s, scene.Ray{origin = {3, 0.5, 0}, dir = {-1, 0, 0}})
	testing.expectf(t, root == op && child == a, "picked root %d child %d, want %d/%d", root, child, op, a)
	testing.expectf(t, abs(point.x - math.sqrt(f32(0.75))) < 1e-3, "surface point x=%v, want 0.866", point.x)
}

@(test)
rotated_scaled_boolean_matches_world_placed_shapes :: proc(t: ^testing.T) {
	make_scene :: proc(with_parent: bool) -> scene.Scene {
		s: scene.Scene
		s.camera = scene.Camera{target = {1, 2, 0}, yaw = 0.5, pitch = 0.25, distance = 7, fov_y = 0.8}
		s.sky = scene.Sky{top = {0.3, 0.5, 0.85}, horizon = {0.8, 0.87, 0.95}}
		append(&s.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 0.97, 0.9}})
		mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}, roughness = 0.8})
		x := scene.Transform{
			position = {1, 2, 0},
			rotation = linalg.quaternion_from_euler_angle_y_f32(0.6),
			scale = {1.5, 1, 0.8},
		}
		op := scene.add_node(&s, "Cut", scene.Node_Kind(scene.CSG_Op.Difference), {0, 0, 0}, mat)
		outer := scene.add_node(&s, "Outer", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
		s.nodes[outer - 1].parent = op
		inner := scene.add_node(&s, "Inner", scene.Shape(scene.Sphere{radius = 0.7}), {0.5, 0, 0}, mat)
		s.nodes[inner - 1].parent = op
		if with_parent {
			s.nodes[op - 1].xform = x
		} else {
			// Same shapes with the parent transform folded into the children.
			s.nodes[outer - 1].xform = x
			p := x.position + linalg.quaternion_mul_vector3(x.rotation, {0.5, 0, 0} * x.scale)
			s.nodes[inner - 1].xform = scene.Transform{position = p, rotation = x.rotation, scale = x.scale}
		}
		return s
	}
	a := make_scene(true)
	defer scene.destroy(&a)
	b := make_scene(false)
	defer scene.destroy(&b)
	render :: proc(s: ^scene.Scene) -> []u32 {
		r := trace.make_renderer(32, 32, true, true, 2, 0, false, 1, false, 4, false)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		out := make([]u32, 32 * 32)
		trace.resolve(&r, out)
		return out
	}
	pa := render(&a)
	defer delete(pa)
	pb := render(&b)
	defer delete(pb)
	diff := 0
	for p, i in pa {
		q := pb[i]
		if abs(int(p >> 16 & 255) - int(q >> 16 & 255)) > 2 ||
		   abs(int(p >> 8 & 255) - int(q >> 8 & 255)) > 2 ||
		   abs(int(p & 255) - int(q & 255)) > 2 {
			diff += 1
		}
	}
	testing.expectf(t, diff <= 32 * 32 / 200, "parent and world transforms differ in %d pixels", diff)
	ra, ca, point_a := trace.pick_part(&a, scene.Ray{origin = {3, 2, 0}, dir = {-1, 0, 0}})
	rb, cb, point_b := trace.pick_part(&b, scene.Ray{origin = {3, 2, 0}, dir = {-1, 0, 0}})
	testing.expect(t, ra == rb && ca == cb, "parent and world transforms pick the same part")
	testing.expectf(t, abs(point_a.x - point_b.x) < 1e-4 && abs(point_a.y - point_b.y) < 1e-4 && abs(point_a.z - point_b.z) < 1e-4, "picked points differ: %v vs %v", point_a, point_b)
}

@(test)
pick_on_a_boolean_plane_cut_face_selects_it :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.2, pitch = 0.1, distance = 6, fov_y = 0.7}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}, roughness = 0.8})
	op := scene.add_node(&s, "Cut", scene.Node_Kind(scene.CSG_Op.Difference), {0, 0, 0}, mat)
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, mat)
	s.nodes[box - 1].parent = op
	plane := scene.add_node(&s, "Cut Plane", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	s.nodes[plane - 1].parent = op
	defer scene.destroy(&s)
	root, child, point := trace.pick_part(&s, scene.Ray{origin = {0, -5, 0}, dir = {0, 1, 0}})
	testing.expectf(t, root == op && child == plane, "plane cut picked root %d child %d, want %d/%d", root, child, op, plane)
	testing.expectf(t, abs(point.y) < 1e-3, "cut face is at y=0, got %v", point.y)
}

@(test)
plain_shapes_are_still_picked_in_a_scene_that_has_a_boolean :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {0, 0, 0}, m)
	ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, m)
	scene.find_node(&s, ball).parent = op
	front := scene.add_node(&s, "Front", scene.Shape(scene.Sphere{radius = 0.5}), {0, 0, 4}, m)
	aside := scene.add_node(&s, "Aside", scene.Shape(scene.Box{size = {1, 1, 1}}), {6, 0, 0}, m)
	id, _, _ := trace.pick_part(&s, scene.Ray{origin = {0, 0, 10}, dir = {0, 0, -1}})
	testing.expect(t, id == front, "a plain shape in front of a boolean is the one picked")
	id2, _, _ := trace.pick_part(&s, scene.Ray{origin = {6, 0, 10}, dir = {0, 0, -1}})
	testing.expect(t, id2 == aside, "a plain shape away from the boolean is picked")
	scene.find_node(&s, front).hidden = true
	id3, part, _ := trace.pick_part(&s, scene.Ray{origin = {0, 0, 10}, dir = {0, 0, -1}})
	testing.expect(t, id3 == op && part == ball, "and the boolean when nothing is in front")
}

@(test)
a_group_places_its_shapes_without_any_boolean_in_the_scene :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.sky = scene.Sky{top = {1, 1, 1}, horizon = {1, 1, 1}}
	m := scene.add_material(&s, scene.Material{color = {1, 0, 0}, roughness = 1})
	g := scene.add_node(&s, "Group", scene.Group{}, {5, 0, 0}, m)
	ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, m)
	scene.find_node(&s, ball).parent = g
	at_group := trace.sample(&s, scene.Ray{origin = {5, 0, 10}, dir = {0, 0, -1}})
	at_origin := trace.sample(&s, scene.Ray{origin = {0, 0, 10}, dir = {0, 0, -1}})
	testing.expect(t, at_group.y < 0.5 * at_group.x, "the ball is drawn where its group is")
	testing.expect(t, at_origin.y > 0.5, "and not at the origin, where the sky shows")
}

@(test)
mesh_cube_hits_like_a_box :: proc(t: ^testing.T) {
	mat := scene.Material{color = {0.7, 0.5, 0.3}, roughness = 0.8}
	box_scene: scene.Scene
	box_scene.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.3, distance = 6, fov_y = 0.7}
	box_scene.sky = scene.Sky{top = {0.3, 0.5, 0.85}, horizon = {0.8, 0.87, 0.95}}
	append(&box_scene.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 0.97, 0.9}})
	box_mat := scene.add_material(&box_scene, mat)
	_ = scene.add_node(&box_scene, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, box_mat)
	defer scene.destroy(&box_scene)

	mesh_scene: scene.Scene
	mesh_scene.camera = box_scene.camera
	mesh_scene.sky = box_scene.sky
	append(&mesh_scene.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 0.97, 0.9}})
	mesh_mat := scene.add_material(&mesh_scene, mat)
	mid := scene.add_mesh(&mesh_scene, scene.mesh_box({2, 2, 2}))
	_ = scene.add_node(&mesh_scene, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mesh_mat)
	defer scene.destroy(&mesh_scene)

	dirs := [6]scene.Vec3{{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}}
	for dir in dirs {
		ha, oka := trace.hit_scene(&box_scene, scene.Ray{origin = dir * 3, dir = -dir})
		hb, okb := trace.hit_scene(&mesh_scene, scene.Ray{origin = dir * 3, dir = -dir})
		testing.expect(t, oka == okb, "mesh and box hit agree")
		testing.expectf(t, abs(ha.t - hb.t) < 1e-4, "mesh t=%v box t=%v", hb.t, ha.t)
	}
	render :: proc(s: ^scene.Scene) -> f32 {
		r := trace.make_renderer(24, 24, true, true, 2, 0, false, 1, false, 4, false)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		out := make([]u32, 24 * 24)
		defer delete(out)
		trace.resolve(&r, out)
		sum := f32(0)
		for p in out do sum += 0.2126 * f32(p >> 16 & 255) + 0.7152 * f32(p >> 8 & 255) + 0.0722 * f32(p & 255)
		return sum / f32(len(out))
	}
	testing.expectf(t, abs(render(&box_scene) - render(&mesh_scene)) < 2, "mesh and box render differ")

	// Enough things for the renderer to sort them into a tree: the meshes must still show
	// (their boxes were once taken before their data was attached, and all of them vanished).
	for k in 0 ..< 4 do _ = scene.add_node(&mesh_scene, "Far", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, -60 - 4 * f32(k), 0}, mesh_mat)
	testing.expectf(t, abs(render(&box_scene) - render(&mesh_scene)) < 2, "meshes vanish once there are enough for a tree")
}

@(test)
mesh_sphere_has_smooth_normals_and_uv :: proc(t: ^testing.T) {
	m: scene.Mesh
	rings, segs := 16, 32
	for iy in 0 ..< rings + 1 {
		theta := math.PI * f32(iy) / f32(rings)
		for ix in 0 ..< segs {
			phi := 2 * math.PI * f32(ix) / f32(segs)
			append(&m.positions, {math.sin(theta) * math.cos(phi), math.cos(theta), math.sin(theta) * math.sin(phi)})
		}
	}
	for iy in 0 ..< rings {
		for ix in 0 ..< segs {
			a := u32(iy * segs + ix)
			b := u32(iy * segs + (ix + 1) % segs)
			c := u32((iy + 1) * segs + (ix + 1) % segs)
			d := u32((iy + 1) * segs + ix)
			uv := [4][2]f32{{f32(ix)/f32(segs), f32(iy)/f32(rings)}, {f32(ix+1)/f32(segs), f32(iy)/f32(rings)}, {f32(ix+1)/f32(segs), f32(iy+1)/f32(rings)}, {f32(ix)/f32(segs), f32(iy+1)/f32(rings)}}
			_ = scene.mesh_add_face(&m, {a, b, c, d}, uv[:], 0, true)
		}
	}
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.5, 0.3}})
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Sphere", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 1, 0}, mat)
	defer scene.destroy(&s)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {2, 1, 0}, dir = {-1, 0, 0}})
	testing.expect(t, ok, "mesh sphere is hit")
	testing.expectf(t, abs(h.point.x - 1) < 0.03, "mesh sphere surface x=%v", h.point.x)
	testing.expectf(t, h.normal.x > 0.8, "smooth mesh normal points outward: %v", h.normal)
	testing.expectf(t, h.uv.x >= 0 && h.uv.x <= 1 && h.uv.y >= 0 && h.uv.y <= 1, "mesh uv is in range: %v", h.uv)
	// Compare direct light at the same camera ray with a real Sphere.
	sphere_scene: scene.Scene
	sphere_scene.camera = s.camera
	sphere_scene.sky = s.sky
	append(&sphere_scene.lights, scene.Light{dir = {0, 1, 0}, color = {1, 1, 1}})
	sm := scene.add_material(&sphere_scene, scene.Material{color = {0.7, 0.5, 0.3}})
	_ = scene.add_node(&sphere_scene, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, sm)
	defer scene.destroy(&sphere_scene)
	s.sky = sphere_scene.sky
	append(&s.lights, scene.Light{dir = {0, 1, 0}, color = {1, 1, 1}})
	ray := scene.Ray{origin = {2, 1, 0}, dir = {-1, 0, 0}}
	mesh_color := trace.sample_seed(&s, ray, 0)
	sphere_color := trace.sample_seed(&sphere_scene, ray, 0)
	testing.expectf(t, abs(mesh_color.r - sphere_color.r) < 0.1, "mesh sphere %v vs real sphere %v", mesh_color, sphere_color)
}

@(test)
mesh_quad_lamp_has_the_expected_brightness :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {-0.5, 0, -0.5}, {0.5, 0, -0.5}, {0.5, 0, 0.5}, {-0.5, 0, 0.5})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3}, nil, 0, false)
	s: scene.Scene
	floor := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	glow := scene.add_material(&s, scene.Material{emission = {5, 5, 5}})
	_ = scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, floor)
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Lamp", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 2, 0}, glow)
	defer scene.destroy(&s)
	ray := scene.Ray{origin = {0, 1, 0}, dir = {0, -1, 0}}
	sum: f32
	for seed in 0 ..< 20000 do sum += trace.sample_seed(&s, ray, u64(seed)).r
	got := sum / 20000
	// Quadrature of a 1x1 quad at y=2 over the floor point.
	want := f32(0)
	N := 128
	for i in 0 ..< N {
		x := (f32(i) + 0.5) / f32(N) - 0.5
		for j in 0 ..< N {
			z := (f32(j) + 0.5) / f32(N) - 0.5
			r2 := f32(x * x + z * z + 4)
			want += 2 / (math.PI * r2 * math.sqrt(r2)) * (1 / f32(N * N))
		}
	}
	want *= 5
	testing.expectf(t, abs(got - want) / want < 0.08, "mesh lamp %v, quadrature %v", got, want)
}

@(test)
mesh_bvh_is_reused_and_rebuilt_only_on_version_change :: proc(t: ^testing.T) {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.5, 0.3}})
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	_ = scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	r := trace.make_renderer(16, 16, true, true, 1, 0, false, 1, false, 4, false)
	defer trace.destroy(&r)
	_ = trace.step(&r, &s)
	first: ^trace.Mesh_Geometry
	for sh in r.snap.scene.shapes do if sh.kind == .Mesh { first = sh.mesh; break }
	testing.expect(t, first != nil, "mesh geometry is attached")
	scene.touch(&s)
	_ = trace.step(&r, &s)
	second: ^trace.Mesh_Geometry
	for sh in r.snap.scene.shapes do if sh.kind == .Mesh { second = sh.mesh; break }
	testing.expect(t, first == second, "camera/scene edit reused the mesh BVH")
	m := scene.find_mesh(&s, mid)
	m.positions[0].x += 0.1
	m.version += 1
	scene.touch(&s)
	_ = trace.step(&r, &s)
	third: ^trace.Mesh_Geometry
	for sh in r.snap.scene.shapes do if sh.kind == .Mesh { third = sh.mesh; break }
	testing.expectf(t, third != first, "mesh version change rebuilt the BVH")
}

@(test)
pick_part_hits_a_mesh :: proc(t: ^testing.T) {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.5, 0.3}})
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	id := scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	root, child, point := trace.pick_part(&s, scene.Ray{origin = {3, 0, 0}, dir = {-1, 0, 0}})
	testing.expectf(t, root == id && child == id, "mesh pick root %d child %d, want %d", root, child, id)
	testing.expectf(t, abs(point.x - 1) < 1e-3, "mesh pick point x=%v", point.x)
}


@(test)
plain_group_flattens_all_children :: proc(t: ^testing.T) {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}})
	group := scene.add_node(&s, "Many", scene.Group{}, {0, 0, 0}, mat)
	for i in 0 ..< 40 {
		id := scene.add_node(&s, "Child", scene.Shape(scene.Sphere{radius = 0.2}), {f32(i) * 0.6, 0, 0}, mat)
		s.nodes[id - 1].parent = group
	}
	defer scene.destroy(&s)
	for i in 0 ..< 40 {
		x := f32(i) * 0.6
		_, ok := trace.hit_scene(&s, scene.Ray{origin = {x, 0, 5}, dir = {0, 0, -1}})
		testing.expectf(t, ok, "group child %d is rendered", i)
	}
}

@(test)
plain_group_applies_parent_transform :: proc(t: ^testing.T) {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.4, 0.3}})
	group := scene.add_node(&s, "Moved", scene.Group{}, {4, 2, 0}, mat)
	s.nodes[group - 1].xform.rotation = linalg.quaternion_from_euler_angle_y_f32(0.6)
	s.nodes[group - 1].xform.scale = {2, 2, 2}
	child := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.5}), {1, 0, 0}, mat)
	s.nodes[child - 1].parent = group
	defer scene.destroy(&s)
	center := scene.Vec3{4, 2, 0} + linalg.quaternion_mul_vector3(s.nodes[group - 1].xform.rotation, scene.Vec3{1, 0, 0} * 2)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = center + scene.Vec3{0, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, ok, "child of a moved group is hit")
	testing.expectf(t, abs(h.point.z - (center.z + 1)) < 0.3, "child is placed by the group transform, got %v", h.point)
}

@(test)
mesh_draws_beside_a_boolean_and_inside_a_group :: proc(t: ^testing.T) {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.5, 0.3}})
	op := scene.add_node(&s, "Cut", scene.Node_Kind(scene.CSG_Op.Difference), {0, 0, 0}, mat)
	a := scene.add_node(&s, "Outer", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
	s.nodes[a - 1].parent = op
	b := scene.add_node(&s, "Bite", scene.Shape(scene.Sphere{radius = 0.4}), {0.5, 0, 0}, mat)
	s.nodes[b - 1].parent = op
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	_ = scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {4, 0, 0}, mat)
	grp := scene.add_node(&s, "Group", scene.Group{}, {8, 0, 0}, mat)
	gm := scene.add_node(&s, "Group Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	s.nodes[gm - 1].parent = grp
	bm := scene.add_node(&s, "Boolean Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {6, 0, 0}, mat)
	s.nodes[bm - 1].parent = op
	defer scene.destroy(&s)
	_, ok1 := trace.hit_scene(&s, scene.Ray{origin = {4, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, ok1, "mesh beside the boolean is drawn")
	_, ok2 := trace.hit_scene(&s, scene.Ray{origin = {8, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, ok2, "mesh inside the group is drawn")
	_, ok3 := trace.hit_scene(&s, scene.Ray{origin = {6, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, !ok3, "a mesh under a boolean is skipped, not drawn uncut")
}

@(test)
pick_part_reuses_a_renderer_snapshot :: proc(t: ^testing.T) {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.5, 0.3}})
	op := scene.add_node(&s, "Cut", scene.Node_Kind(scene.CSG_Op.Difference), {0, 0, 0}, mat)
	a := scene.add_node(&s, "Outer", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
	s.nodes[a - 1].parent = op
	b := scene.add_node(&s, "Bite", scene.Shape(scene.Sphere{radius = 0.4}), {0.5, 0, 0}, mat)
	s.nodes[b - 1].parent = op
	defer scene.destroy(&s)
	r := trace.make_renderer(16, 16, true, true, 1, 0, false, 1, false, 4, false)
	defer trace.destroy(&r)
	_ = trace.step(&r, &s)
	before := rawptr(r.snap)
	root, _, _ := trace.pick_part(&s, scene.Ray{origin = {2, 0, 0}, dir = {-1, 0, 0}}, &r)
	testing.expectf(t, root == op, "reuse pick returns the boolean root, got %d", root)
	testing.expect(t, rawptr(r.snap) == before, "pick reused the renderer snapshot")
}

@(test)
lamp_occlusion_blocks_with_the_bvh :: proc(t: ^testing.T) {
	s: scene.Scene
	floor := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	glow := scene.add_material(&s, scene.Material{emission = {5, 5, 5}})
	block := scene.add_material(&s, scene.Material{color = {0, 0, 0}, roughness = 1})
	_ = scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, floor)
	_ = scene.add_node(&s, "Lamp", scene.Shape(scene.Cylinder{radius = 0.5, height = 1}), {0, 2, 0}, glow)
	ray := scene.Ray{origin = {0, 1, 0}, dir = {0, -1, 0}}
	clear: f32
	for seed in 0 ..< 200 do clear += trace.sample_seed(&s, ray, u64(seed)).r
	_ = scene.add_node(&s, "Blocker", scene.Shape(scene.Box{size = {2, 0.2, 2}}), {0, 1.2, 0}, block)
	blocked: f32
	for seed in 0 ..< 200 do blocked += trace.sample_seed(&s, ray, u64(seed)).r
	testing.expectf(t, blocked < clear * 0.5, "blocker cuts the lamp (%v vs %v)", blocked, clear)
	defer scene.destroy(&s)
}

@(test)
an_empty_mesh_does_not_blank_the_render :: proc(t: ^testing.T) {
	// An imported level's trigger brush can be a mesh with no faces; it once spoiled the scene's
	// bounds tree so every ray missed everything.
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.2, 0.4, 0.9}, horizon = {0.2, 0.4, 0.9}}
	red := scene.add_material(&s, scene.Material{color = {0.9, 0.1, 0.1}, roughness = 1})
	scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 0, 0}, red)
	empty := scene.add_mesh(&s, scene.Mesh{})
	scene.add_node(&s, "trigger", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = empty})), {5, 1, -3}, red)
	r := trace.make_renderer(32, 32, true, true, 2, 0, false, 1, false, 4, false)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	out := make([]u32, 32 * 32)
	defer delete(out)
	trace.resolve(&r, out)
	mid := out[16 * 32 + 16]
	testing.expectf(t, (mid >> 16 & 255) > (mid & 255), "the middle pixel shows the red ball, got %x", mid)
}

@(test)
a_boolean_leaves_the_other_shapes_as_they_are :: proc(t: ^testing.T) {
	// Terrain once vanished from the raytraced picture when the scene had a boolean anywhere.
	add_things :: proc(s: ^scene.Scene) {
		m := scene.add_material(s, {color = {0.5, 0.5, 0.5}, roughness = 1})
		samples := make([]f32, 9 * 9)
		for &v in samples do v = 1
		scene.add_node(s, "Terrain", scene.Shape(scene.Heightfield{res = {9, 9}, samples = samples, size = {8, 1, 8}}), {0, 0, 0}, m)
		for i in 0 ..< 6 do scene.add_node(s, "Ball", scene.Shape(scene.Sphere{radius = 0.4}), {f32(i) - 2.5, 2, 0}, m)
		group := scene.add_node(s, "Group", scene.Group{}, {0, 0, 2}, m)
		scene.add_node(s, "In group", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 2, 0}, m)
		s.nodes[len(s.nodes) - 1].parent = group
		scene.add_node(s, "Ground", scene.Shape(scene.Plane{}), {0, -1, 0}, m)
	}
	plain, cut: scene.Scene
	defer scene.destroy(&plain)
	defer scene.destroy(&cut)
	add_things(&plain)
	add_things(&cut)
	// The boolean stands aside, in a group moved there: a block with a hole down the middle.
	group := scene.add_node(&cut, "Moved", scene.Group{}, {20, 0, 0}, 0)
	op := scene.add_node(&cut, "Cut", scene.CSG_Op.Difference, {0, 1, 0}, 0)
	block := scene.add_node(&cut, "Block", scene.Shape(scene.Box{size = {2, 2, 2}}), {}, 0)
	hole := scene.add_node(&cut, "Hole", scene.Shape(scene.Cylinder{radius = 0.5, height = 3}), {}, 0)
	for &n in cut.nodes {
		if n.id == op do n.parent = group
		if n.id == block || n.id == hole do n.parent = op
	}
	down := scene.Vec3{0, -1, 0}
	terrain := 0
	for i in 0 ..< 60 {
		from := scene.Vec3{f32(i % 12) - 5.5, 6, f32(i / 12) - 1.3}
		a, aok := trace.hit_scene(&plain, {from, down})
		b, bok := trace.hit_scene(&cut, {from, down})
		testing.expectf(t, aok && bok && a.t == b.t && a.node == b.node && a.normal == b.normal && a.shadow_normal == b.shadow_normal, "from %v: %v at %v, with a boolean elsewhere %v at %v", from, a.node, a.t, b.node, b.t)
		if a.node == 1 do terrain += 1
	}
	testing.expectf(t, terrain > 10, "some of them met the terrain: %d", terrain)
	rim, _ := trace.hit_scene(&cut, {{20.8, 6, 0}, down})
	through, _ := trace.hit_scene(&cut, {{20, 6, 0}, down})
	testing.expectf(t, abs(rim.t - 4) < 1e-3 && abs(through.t - 7) < 1e-3, "the block is met at 4, through its hole the ground at 7: %v, %v", rim.t, through.t)
}

@(test)
the_tree_finds_what_testing_everything_finds :: proc(t: ^testing.T) {
	// A bumpy model of a few thousand triangles, against each of its triangles in turn; some rays
	// run exactly along an axis, where a box test divides by nothing.
	m: scene.Mesh
	AROUND :: 48
	UP :: 24
	append(&m.groups, strings.clone("bumpy"))
	for y in 0 ..= UP do for x in 0 ..< AROUND {
		a, b := f32(x) / AROUND * math.TAU, (f32(y) + 0.5) / (UP + 1) * math.PI
		append(&m.positions, scene.Vec3{math.cos(a) * math.sin(b), math.cos(b), math.sin(a) * math.sin(b)} * (1 + 0.2 * math.sin(a * 5) * math.sin(b * 7)))
	}
	for y in 0 ..< UP do for x in 0 ..< AROUND {
		p, q := u32(y * AROUND + x), u32(y * AROUND + (x + 1) % AROUND)
		scene.mesh_add_face(&m, {p, q, q + AROUND})
		scene.mesh_add_face(&m, {p, q + AROUND, p + AROUND})
	}
	s: scene.Scene
	defer scene.destroy(&s)
	grey := scene.add_material(&s, {color = {0.5, 0.5, 0.5}, roughness = 1})
	id := scene.add_mesh(&s, m)
	scene.add_node(&s, "Bumpy", scene.Shape(scene.Mesh_Ref{mesh = id}), {}, grey)
	rng := maths.rng_seed(7)
	met := 0
	for i in 0 ..< 300 {
		to := scene.Vec3{maths.rng_f32(&rng) - 0.5, maths.rng_f32(&rng) - 0.5, maths.rng_f32(&rng) - 0.5} * 1.8
		from := scene.Vec3{maths.rng_f32(&rng) - 0.5, maths.rng_f32(&rng) - 0.5, maths.rng_f32(&rng) - 0.5} * 8
		dir := maths.normalize(to - from)
		if i % 4 == 0 {   // along an axis
			dir = {}
			dir[i / 4 % 3] = 1 if i % 8 == 0 else -1
			from = to - dir * 4
		}
		nearest := f32(1e30)
		for f in s.meshes[0].faces {
			p: [3]scene.Vec3
			for k in 0 ..< 3 do p[k] = s.meshes[0].positions[s.meshes[0].corners[int(f.first) + k].vertex]
			e1, e2 := p[1] - p[0], p[2] - p[0]
			pv := maths.cross(dir, e2)
			det := maths.dot(e1, pv)
			if abs(det) < 1e-12 do continue
			tv := from - p[0]
			u := maths.dot(tv, pv) / det
			qv := maths.cross(tv, e1)
			v := maths.dot(dir, qv) / det
			d := maths.dot(e2, qv) / det
			if u >= -1e-4 && v >= -1e-4 && u + v <= 1 + 1e-4 && d >= 1e-4 do nearest = min(nearest, d)
		}
		h, ok := trace.hit_scene(&s, {from, dir})
		testing.expectf(t, ok == (nearest < 1e30) && (!ok || abs(h.t - nearest) < 1e-3), "ray %d: the tree says %v at %v, all triangles %v", i, ok, h.t, nearest)
		if ok do met += 1
	}
	testing.expectf(t, met > 100, "enough of them met it: %d", met)
}

@(test)
shadows_that_stop_early_are_the_same_shadows :: proc(t: ^testing.T) {
	// A speck of glass out of sight sends every shadow the long way round, the nearest thing first.
	// The picture must not change: sun, a lamp close to a wall, a glowing ball, a model and a boolean.
	render :: proc(glass, boolean: bool) -> []u32 {
		s := scene.default_scene()
		defer scene.destroy(&s)
		red := scene.Material_ID(1)
		glow := scene.add_material(&s, {color = {1, 1, 1}, emission = {4, 3, 2}})
		clear := scene.add_material(&s, {color = {1, 1, 1}, ior = 1.5, transmission = 1})
		box := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
		scene.add_node(&s, "Model", scene.Shape(scene.Mesh_Ref{mesh = box}), {1.8, 0.5, 0.4}, red)
		scene.add_node(&s, "Wall", scene.Shape(scene.Box{size = {0.2, 2, 3}}), {-2, 1, 0}, red)
		scene.add_node(&s, "Tube", scene.Shape(scene.Cylinder{radius = 0.3, height = 1}), {0.8, 0.5, 1.6}, red)
		scene.add_node(&s, "Glow", scene.Shape(scene.Sphere{radius = 0.25}), {0.9, 2.2, 0.8}, glow)
		scene.add_node(&s, "Lamp", scene.Lamp{color = {1, 1, 1}, brightness = 3, radius = 0.1}, {-1.7, 1.5, 0.5}, red)
		if boolean {
			op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {-0.6, 0.4, 1.7}, red)
			a := scene.add_node(&s, "Block", scene.Shape(scene.Box{size = {0.8, 0.8, 0.8}}), {}, red)
			b := scene.add_node(&s, "Hole", scene.Shape(scene.Sphere{radius = 0.45}), {}, red)
			for &n in s.nodes do if n.id == a || n.id == b do n.parent = op
		}
		if glass do scene.add_node(&s, "Speck", scene.Shape(scene.Sphere{radius = 0.001}), {900, -900, 900}, clear)
		scene.touch(&s)
		r := trace.make_renderer(96, 54, false, max_passes = 4, diffuse_bounce = true, settle = false)
		defer trace.destroy(&r)
		for !trace.done(&r) do if !trace.step(&r, &s) do time.sleep(time.Millisecond)
		out := make([]u32, 96 * 54)
		trace.resolve(&r, out)
		return out
	}
	for boolean in ([]bool{false, true}) {
		quick, long := render(false, boolean), render(true, boolean)
		defer delete(quick)
		defer delete(long)
		differ := 0
		for p, i in quick do if p != long[i] do differ += 1
		testing.expectf(t, differ == 0, "boolean %v: %d of %d pixels differ", boolean, differ, len(quick))
	}
}

@(test)
a_lopsided_tree_still_finds_everything :: proc(t: ^testing.T) {
	// Balls each a half bigger and farther than the last split off one at a time, the deepest tree there
	// is; and a heap of balls in one spot, which nothing can split.
	s: scene.Scene
	defer scene.destroy(&s)
	grey := scene.add_material(&s, {color = {0.5, 0.5, 0.5}, roughness = 1})
	x := f32(0.05)
	ids: [44]scene.Node_ID
	for &id in ids {
		id = scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = x * 0.1}), {x, 0, 0}, grey)
		x *= 1.5
	}
	for _ in 0 ..< 50 do scene.add_node(&s, "Heap", scene.Shape(scene.Sphere{radius = 0.01}), {-1, 0, 0}, grey)
	x = 0.05
	for id, i in ids {
		h, ok := trace.hit_scene(&s, {{x, x, 0}, {0, -1, 0}})
		testing.expectf(t, ok && h.node == u32(id), "ball %d at %v: hit %v, node %v of %v", i, x, ok, h.node, id)
		x *= 1.5
	}
	_, ok := trace.hit_scene(&s, {{-1, 1, 0}, {0, -1, 0}})
	testing.expect(t, ok, "the heap is hit")
}

@(test)
random_booleans_are_hit_where_their_surface_is :: proc(t: ^testing.T) {
	// Trees of balls. Along a ray the inside can only change where it crosses a ball, so the first
	// crossing with inside on one side only is the answer, whatever way the pieces are kept.
	Ball :: struct { id: scene.Node_ID, at: scene.Vec3, r: f32 }
	Tree :: struct { op: scene.CSG_Op, balls: [3]Ball }
	inside :: proc(trees: []Tree, ops: scene.CSG_Op, p: scene.Vec3) -> (all: bool) {
		for tree, i in trees {
			one: bool
			for b, k in tree.balls {
				d := p - b.at
				join(&one, maths.dot(d, d) < b.r * b.r, tree.op, k == 0)
			}
			join(&all, one, ops, i == 0)
		}
		return
	}
	join :: proc(acc: ^bool, b: bool, op: scene.CSG_Op, first: bool) {
		if first { acc^ = b; return }
		switch op {
		case .Union:        acc^ = acc^ || b
		case .Difference:   acc^ = acc^ && !b
		case .Intersection: acc^ = acc^ && b
		}
	}
	rng := maths.rng_seed(11)
	near :: proc(rng: ^maths.Rng, k: f32) -> scene.Vec3 { return scene.Vec3{maths.rng_f32(rng) - 0.5, maths.rng_f32(rng) - 0.5, maths.rng_f32(rng) - 0.5} * k }
	met := 0
	for round in 0 ..< 60 {
		s: scene.Scene
		defer scene.destroy(&s)
		grey := scene.add_material(&s, {color = {0.5, 0.5, 0.5}, roughness = 1})
		top_op := scene.CSG_Op(round % 3)
		top := scene.add_node(&s, "Top", scene.Node_Kind(top_op), {}, grey)
		trees: [3]Tree
		for &tree, i in trees {
			tree.op = scene.CSG_Op((round / 3 + i) % 3)
			op := scene.add_node(&s, "Part", scene.Node_Kind(tree.op), {}, grey)
			scene.find_node(&s, op).parent = top
			for &b in tree.balls {
				b.at, b.r = near(&rng, 1.4), 0.5 + 0.6 * maths.rng_f32(&rng)
				b.id = scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = b.r}), b.at, grey)
				scene.find_node(&s, b.id).parent = op
			}
		}
		for _ in 0 ..< 12 {
			from := maths.normalize(near(&rng, 1)) * 6
			dir := maths.normalize(near(&rng, 1.5) - from)
			cross: [18]f32
			n := 0
			for tree in trees do for b in tree.balls {
				o := from - b.at
				h := maths.dot(o, dir)
				disc := h * h - maths.dot(o, o) + b.r * b.r
				if disc <= 0 do continue
				cross[n], cross[n + 1] = -h - math.sqrt(disc), -h + math.sqrt(disc)
				n += 2
			}
			slice.sort(cross[:n])
			close := false   // two crossings in one spot: which comes first is down to rounding
			for k in 1 ..< n do if cross[k] - cross[k - 1] < 4e-3 do close = true
			if close do continue
			want := f32(-1)
			for c in cross[:n] do if inside(trees[:], top_op, from + dir * (c + 1e-3)) { want = c; break }
			h, ok := trace.hit_scene(&s, {from, dir})
			testing.expectf(t, ok == (want >= 0) && (!ok || abs(h.t - want) < 1e-3), "round %d: hit %v at %v, the surface is at %v", round, ok, h.t, want)
			if ok do met += 1
		}
	}
	testing.expectf(t, met > 100, "enough of them met something: %d", met)
}

@(test)
a_boolean_keeps_its_first_256_pieces :: proc(t: ^testing.T) {
	// Balls in a row, looked at from the far end: the last one is seen first, up to the most a ray
	// can hold; the ones over that are left out and nothing else changes.
	for count in ([]int{255, 256, 257, 300}) {
		s: scene.Scene
		defer scene.destroy(&s)
		grey := scene.add_material(&s, {color = {0.5, 0.5, 0.5}, roughness = 1})
		row := scene.add_node(&s, "Row", scene.Node_Kind(scene.CSG_Op.Union), {}, grey)
		for i in 0 ..< count {
			id := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.4}), {f32(i) * 2, 0, 0}, grey)
			scene.find_node(&s, id).parent = row
		}
		h, ok := trace.hit_scene(&s, {{1000, 0, 0}, {-1, 0, 0}})
		want := 1000 - (f32(min(count, 256) - 1) * 2 + 0.4)
		testing.expectf(t, ok && abs(h.t - want) < 1e-2, "%d balls: hit %v at %v, want %v", count, ok, h.t, want)
	}
}
