// SPDX-License-Identifier: MIT
// Self-tests for the raytracer: ./build.sh test
package tests

import "core:testing"
import "src:scene"
import "src:trace"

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
