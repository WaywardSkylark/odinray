// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for aiming the sun: dome mapping, camera aim and undo.
package tests

import "core:math"
import "core:testing"
import "src:maths"
import "src:scene"

@(private)
SUN_AIM_SQRT_HALF :: f32(0.7071067811865476)

@(private)
sun_aim_near :: proc(a, b, eps: f32) -> bool {
	return abs(a - b) <= eps
}

@(private)
sun_aim_vec_near :: proc(a, b: scene.Vec3, eps: f32) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(private)
sun_aim_u_near :: proc(a, b, eps: f32) -> bool {
	d := abs(a - b)
	if d > 0.5 do d = 1 - d
	return d <= eps
}

@(test)
sun_dome_directions_are_unit_and_hit_cardinals :: proc(t: ^testing.T) {
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(0, 1), {1, 0, 0}, 1e-5), "u=0, v=1 faces +X")
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(0.25, 1), {0, 0, 1}, 1e-5), "u=0.25, v=1 faces +Z")
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(0.5, 1), {-1, 0, 0}, 1e-5), "u=0.5, v=1 faces -X")
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(0.75, 1), {0, 0, -1}, 1e-5), "u=0.75, v=1 faces -Z")
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(1, 1), {1, 0, 0}, 1e-5), "u=1 wraps back to +X")
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(0.37, 0), {0, 1, 0}, 1e-5), "v=0 is the zenith")
	mid := scene.sun_direction_from_dome(0.5, 0.5)
	testing.expect(t, sun_aim_vec_near(mid, {-SUN_AIM_SQRT_HALF, SUN_AIM_SQRT_HALF, 0}, 1e-5), "v=0.5 is 45 degrees up")

	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(-2, 1.5), scene.sun_direction_from_dome(0, 1), 1e-5), "u and v clamp low")
	testing.expect(t, sun_aim_vec_near(scene.sun_direction_from_dome(2, -1), scene.sun_direction_from_dome(1, 0), 1e-5), "u and v clamp high")

	rng := maths.rng_seed(0x5A17)
	unit_ok := true
	for _ in 0 ..< 200 {
		u := maths.rng_f32(&rng) * 2 - 0.5
		v := maths.rng_f32(&rng) * 2 - 0.25
		d := scene.sun_direction_from_dome(u, v)
		l := maths.length(d)
		if !(l > 0.5) || abs(l - 1) > 1e-5 || d.y < -1e-5 do unit_ok = false
	}
	testing.expect(t, unit_ok, "dome directions are unit, non-zero and never point below the horizon")
}

@(test)
sun_dome_direction_round_trips_and_wraps :: proc(t: ^testing.T) {
	cardinals := [?]struct {
		dir:  scene.Vec3,
		u, v: f32,
	}{
		{{0, 1, 0}, 0, 0},
		{{1, 0, 0}, 0, 1},
		{{0, 0, 1}, 0.25, 1},
		{{-1, 0, 0}, 0.5, 1},
		{{0, 0, -1}, 0.75, 1},
	}
	for c in cardinals {
		u, v := scene.sun_dome_from_direction(c.dir)
		testing.expectf(t, sun_aim_u_near(u, c.u, 1e-5) && sun_aim_near(v, c.v, 1e-5),
			"direction %v gives uv (%v, %v), want (%v, %v)", c.dir, u, v, c.u, c.v)
	}
	zu, zv := scene.sun_dome_from_direction({0, 0, 0})
	testing.expect(t, sun_aim_u_near(zu, 0, 1e-5) && sun_aim_near(zv, 0, 1e-5), "zero direction falls back to the zenith")

	// A heading just below 2*pi wraps to near 1, never a negative u.
	wrap_dir := maths.normalize(scene.Vec3{1, 0, -1e-4})
	wu, wv := scene.sun_dome_from_direction(wrap_dir)
	testing.expect(t, wu >= 0 && wu <= 1 && sun_aim_u_near(wu, 1, 1e-2) && sun_aim_near(wv, 1, 1e-5), "heading below zero wraps to near 1")
	testing.expect(t, maths.dot(scene.sun_direction_from_dome(wu, wv), wrap_dir) > 0.9999, "wrapped uv still gives the same direction")
	// u = 1 from the dome is heading 2*pi, which comes back as 0.
	wrap_u, _ := scene.sun_dome_from_direction(scene.sun_direction_from_dome(1, 0.5))
	testing.expect(t, wrap_u >= 0 && wrap_u < 1e-3, "2*pi wraps to 0")

	rng := maths.rng_seed(0xD04E)
	round_trip := true
	for _ in 0 ..< 250 {
		u := maths.rng_f32(&rng)
		v := maths.rng_f32(&rng)
		d := scene.sun_direction_from_dome(u, v)
		gu, gv := scene.sun_dome_from_direction(d)
		if !sun_aim_u_near(gu, u, 5e-4) || !sun_aim_near(gv, v, 5e-4) do round_trip = false
	}
	testing.expect(t, round_trip, "random uv -> direction -> uv round trips")

	known := [?]scene.Vec3{
		{0.3, 0.8, 0.5},
		{-0.4, 0.7, 0.2},
		{0.1, 0.2, -0.9},
		{-0.6, 0.1, -0.6},
	}
	dir_round_trip := true
	for d in known {
		n := maths.normalize(d)
		u, v := scene.sun_dome_from_direction(n)
		if maths.dot(scene.sun_direction_from_dome(u, v), n) < 0.9999 do dir_round_trip = false
		if u < 0 || u > 1 || v < 0 || v > 1 do dir_round_trip = false
	}
	testing.expect(t, dir_round_trip, "known directions -> uv -> direction round trips")
}

@(test)
sun_dome_clamps_below_horizon_elevation :: proc(t: ^testing.T) {
	below := [?]scene.Vec3{
		{1, -1, 0},
		{0, -5, 0},
		{-0.3, -0.1, 0.7},
		{0.2, -100, 0.1},
	}
	for d in below {
		u, v := scene.sun_dome_from_direction(d)
		testing.expectf(t, sun_aim_near(v, 1, 1e-5), "below horizon direction %v clamps v to 1, got %v", d, v)
		testing.expect(t, u >= 0 && u <= 1, "clamped u stays in 0..1")
	}
	hu, hv := scene.sun_dome_from_direction({0.1, 0, -0.2})
	testing.expect(t, sun_aim_near(hv, 1, 1e-5) && hu >= 0 && hu <= 1, "a level direction sits at the horizon")
	zu, zv := scene.sun_dome_from_direction({0, 5, 0})
	testing.expect(t, sun_aim_near(zv, 0, 1e-5) && zu >= 0 && zu <= 1, "straight up is the zenith and v=0 is clamped")
	_, nv := scene.sun_dome_from_direction({0.2, 100, -0.5})
	testing.expect(t, nv >= 0 && nv <= 1, "v never leaves 0..1")
}

@(test)
sun_from_camera_follows_yaw_and_pitch :: proc(t: ^testing.T) {
	cam := scene.Camera{target = {0, 1, 0}, yaw = 0, pitch = 0, distance = 6}
	testing.expect(t, sun_aim_vec_near(scene.sun_from_camera(cam), {0, 0, 1}, 1e-5), "yaw 0, pitch 0 puts the sun behind +Z")
	cam.yaw = math.PI * 0.5
	testing.expect(t, sun_aim_vec_near(scene.sun_from_camera(cam), {1, 0, 0}, 1e-5), "yaw 90 degrees turns the sun to +X")
	cam.yaw = math.PI
	testing.expect(t, sun_aim_vec_near(scene.sun_from_camera(cam), {0, 0, -1}, 1e-5), "yaw 180 degrees flips the sun to -Z")
	cam.yaw = 0
	cam.pitch = math.PI * 0.25
	testing.expect(t, sun_aim_vec_near(scene.sun_from_camera(cam), {0, SUN_AIM_SQRT_HALF, SUN_AIM_SQRT_HALF}, 1e-5), "a raised camera puts the sun up")
	cam.pitch = -0.4
	testing.expect(t, scene.sun_from_camera(cam).y < -0.3, "a lowered camera puts the sun below")

	cam = scene.Camera{target = {1, 2, -3}, yaw = 0.6, pitch = 0.35, distance = 6}
	got := scene.sun_from_camera(cam)
	cp := math.cos(cam.pitch)
	want := maths.normalize(scene.Vec3{math.sin(cam.yaw) * cp, math.sin(cam.pitch), math.cos(cam.yaw) * cp})
	testing.expect(t, maths.dot(got, want) > 0.99999 && abs(maths.length(got) - 1) < 1e-5, "general yaw and pitch match the orbit arm")
	view := maths.normalize(cam.target - scene.camera_eye(cam))
	testing.expect(t, maths.dot(got, view) < -0.99999, "sun lies behind the camera, opposite the view ray")
	cam.distance = 0
	testing.expect(t, sun_aim_vec_near(scene.sun_from_camera(cam), {0, 1, 0}, 1e-5), "zero length orbit arm falls back to the zenith")
}

@(test)
sun_setter_undo_redo_and_noop :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	before := s.lights[0]
	dir := maths.normalize(scene.Vec3{0.2, 0.9, -0.4})
	color := scene.Vec3{1.0, 0.5, 0.25}
	start := s.edit_count
	testing.expect(t, scene.set_sun(&s, &h, dir * 2, color), "a non-zero direction is accepted")
	testing.expect(t, s.edit_count == start + 1, "setting the sun touches the scene")
	testing.expect(t, s.lights[0].color == color && sun_aim_vec_near(s.lights[0].dir, dir, 1e-5), "normalized direction and colour are stored")
	testing.expect(t, abs(maths.length(s.lights[0].dir) - 1) < 1e-5, "stored sun direction is unit length")
	testing.expect(t, len(h.edits) == 1 && h.at == 1 && h.edits[0].is_sun, "one sun undo step is recorded")
	testing.expect(t, h.edits[0].sun_before == before && h.edits[0].sun_after.color == color && sun_aim_vec_near(h.edits[0].sun_after.dir, dir, 1e-5),
		"the step holds dir and colour before and after")

	noop_count := s.edit_count
	serial := h.serial
	testing.expect(t, scene.set_sun(&s, &h, s.lights[0].dir, color), "setting the same sun returns true")
	testing.expect(t, len(h.edits) == 1 && h.at == 1 && s.edit_count == noop_count && h.serial == serial,
		"a no-op adds no step and does not touch the scene")
	testing.expect(t, scene.set_sun(&s, &h, s.lights[0].dir, color, dragging = true), "dragging to the same sun returns true")
	testing.expect(t, len(h.edits) == 1 && s.edit_count == noop_count, "a dragging no-op changes nothing")

	undo_count := s.edit_count
	testing.expect(t, scene.undo(&s, &h), "the sun edit can be undone")
	testing.expect(t, s.lights[0] == before && h.at == 0, "undo restores dir and colour")
	testing.expect(t, s.edit_count > undo_count, "undo touches the scene")
	testing.expect(t, !scene.undo(&s, &h), "there is nothing more to undo")

	redo_count := s.edit_count
	testing.expect(t, scene.redo(&s, &h), "the sun edit can be redone")
	testing.expect(t, s.lights[0].color == color && sun_aim_vec_near(s.lights[0].dir, dir, 1e-5) && h.at == 1, "redo restores the new dir and colour")
	testing.expect(t, s.edit_count > redo_count, "redo touches the scene")
	testing.expect(t, !scene.redo(&s, &h), "there is nothing more to redo")
}

@(test)
sun_setter_drag_folds_and_stays_separate :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	before := s.lights[0]
	d1 := maths.normalize(scene.Vec3{0.1, 0.9, 0.2})
	d2 := maths.normalize(scene.Vec3{-0.3, 0.8, 0.5})
	d3 := maths.normalize(scene.Vec3{0.6, 0.3, -0.7})
	c1 := scene.Vec3{1.0, 0.9, 0.8}
	c2 := scene.Vec3{1.0, 0.7, 0.6}
	c3 := scene.Vec3{0.9, 0.6, 0.5}
	start := s.edit_count
	testing.expect(t, scene.set_sun(&s, &h, d1, c1, dragging = true), "first drag sample applies")
	testing.expect(t, scene.set_sun(&s, &h, d2, c2, dragging = true), "second drag sample applies")
	testing.expect(t, scene.set_sun(&s, &h, d3, c3, dragging = true), "third drag sample applies")
	testing.expect(t, s.edit_count == start + 3, "each drag change touches the scene")
	testing.expect(t, len(h.edits) == 1 && h.at == 1, "three drag samples fold into one undo step")
	testing.expect(t, h.edits[0].is_sun && h.edits[0].sun_before == before, "the folded step keeps the original before")
	testing.expect(t, h.edits[0].sun_after.color == c3 && sun_aim_vec_near(h.edits[0].sun_after.dir, d3, 1e-5), "the folded step holds the latest after")
	testing.expect(t, s.lights[0].color == c3 && sun_aim_vec_near(s.lights[0].dir, d3, 1e-5), "the scene has the last drag sample")
	scene.undo(&s, &h)
	testing.expect(t, s.lights[0] == before, "undoing the drag returns to the start")
	scene.redo(&s, &h)
	testing.expect(t, s.lights[0].color == c3 && sun_aim_vec_near(s.lights[0].dir, d3, 1e-5), "redoing the drag returns to the latest sample")

	// A sun drag after a sky edit is its own step.
	s2 := scene.default_scene()
	defer scene.destroy(&s2)
	h2: scene.History
	defer scene.history_destroy(&h2)
	sky := s2.sky
	sky.haze = 0.05
	scene.set_sky(&s2, &h2, sky)
	before_sun := s2.lights[0]
	testing.expect(t, scene.set_sun(&s2, &h2, d1, c1, dragging = true), "sun drag after a sky edit applies")
	testing.expect(t, len(h2.edits) == 2 && h2.edits[1].is_sun, "a sun drag does not fold into the sky step")

	// A node drag after a sun edit is its own step, and does not overwrite the sun step.
	id := s2.nodes[1].id
	v := scene.node_values(scene.find_node(&s2, id))
	v.xform.position.x += 1
	scene.set_node(&s2, &h2, id, v, dragging = true)
	testing.expect(t, len(h2.edits) == 3 && !h2.edits[2].is_sun && h2.edits[2].node == id, "a node drag does not fold into a sun step")
	testing.expect(t, h2.edits[1].sun_after.color == c1, "the sun step stays intact")
	scene.undo(&s2, &h2)
	scene.undo(&s2, &h2)
	testing.expect(t, s2.lights[0] == before_sun && s2.sky.haze == 0.05, "undoing the sun step leaves the earlier sky edit alone")
}

@(test)
sun_setter_refuses_zero_and_handles_empty_lights :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	start := s.edit_count
	testing.expect(t, !scene.set_sun(&s, &h, {0, 0, 0}, {1, 1, 1}), "a zero direction is refused")
	testing.expect(t, len(s.lights) == 0 && len(h.edits) == 0 && s.edit_count == start, "a refused call changes nothing")
	dir := maths.normalize(scene.Vec3{1, 0, -1})
	color := scene.Vec3{0.9, 0.8, 0.7}
	testing.expect(t, scene.set_sun(&s, &h, dir, color), "an empty scene gets a sun")
	testing.expect(t, len(s.lights) == 1 && s.lights[0].color == color && sun_aim_vec_near(s.lights[0].dir, dir, 1e-5), "the new sun is stored")
	testing.expect(t, len(h.edits) == 1 && h.edits[0].is_sun, "the empty-to-sun change is one undo step")
	before := h.edits[0].sun_before
	scene.undo(&s, &h)
	testing.expect(t, len(s.lights) == 1 && s.lights[0] == before, "undo restores the recorded default sun")
	scene.redo(&s, &h)
	testing.expect(t, s.lights[0].color == color && sun_aim_vec_near(s.lights[0].dir, dir, 1e-5), "redo restores the chosen sun")
}
