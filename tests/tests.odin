// SPDX-License-Identifier: MIT
// The self-tests: ./build.sh test
package tests

import "core:math"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:trace"

@(test)
camera_looks_at_its_target :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := scene.camera_ray(s.camera, 0.5, 0.5, 16.0 / 9.0)
	to_target := maths.normalize(s.camera.target - r.origin)
	testing.expect(t, maths.dot(r.dir, to_target) > 0.9999, "the centre ray points at the camera's target")
	testing.expect(t, math.abs(maths.length(s.camera.target - r.origin) - s.camera.distance) < 1e-4,
		"the eye is `distance` away from the target")
}

@(test)
every_edit_bumps_the_counter :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	before := s.edit_count
	scene.orbit(&s, 0.1, 0, 1)
	testing.expect(t, s.edit_count == before + 1, "orbiting counts as an edit")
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
		for !trace.done(&r) do trace.step(&r, &s)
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
	r := trace.make_renderer(32, 32)
	defer trace.destroy(&r)
	trace.step(&r, &s)
	trace.step(&r, &s)
	testing.expect(t, r.passes == 2, "passes add up while nothing changes")
	scene.orbit(&s, 0.2, 0, 1)
	trace.step(&r, &s)
	testing.expect(t, r.passes == 1, "an edit starts the picture again")
}

@(test)
the_viewport_fills_its_target :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(64, 36)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.color[0] != 0 && v.color[len(v.color) - 1] != 0, "the sky is painted top to bottom")
}
