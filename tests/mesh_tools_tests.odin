// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "src:scene"

@(test)
loop_cut_splits_a_ring_and_keeps_frames :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	append(&m.frame_names, "a", "b")
	before_faces := len(m.faces)
	ok := scene.mesh_loop_cut(&m, 0)
	testing.expect(t, ok, "the box edge ring is cut")
	testing.expectf(t, len(m.faces) > before_faces, "cut added faces: %d -> %d", before_faces, len(m.faces))
	testing.expectf(t, len(m.positions) > 8, "cut added edge points: %d", len(m.positions))
	for f in m.frames do testing.expectf(t, len(f) == len(m.positions), "animation frame follows the new points")
	for c in m.corners do testing.expectf(t, int(c.vertex) < len(m.positions), "corner point exists")
	testing.expectf(t, m.frame_names[1] == "b", "frame names stay")
}

@(test)
loop_cut_refuses_a_non_quad :: proc(t: ^testing.T) {
	m: scene.Mesh
	_ = scene.mesh_add_face(&m, {0, 1, 2})
	append(&m.positions, {0, 0, 0}, {1, 0, 0}, {0, 1, 0})
	defer scene.mesh_destroy(&m)
	testing.expect(t, !scene.mesh_loop_cut(&m, 0), "a triangle has no quad ring to cut")
}
