// SPDX-License-Identifier: MIT
// Self-tests for the scene and its camera: ./build.sh test
package tests

import "core:math"
import "core:testing"
import "src:maths"
import "src:scene"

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
