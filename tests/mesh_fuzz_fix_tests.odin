// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:scene"

@(test)
join_points_drops_a_face_left_with_two_distinct_points :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,1})   // a quad using point 1 twice
	defer scene.mesh_destroy(&m)
	_ = scene.mesh_join_points(&m, []u32{0, 2})
	testing.expectf(t, len(m.faces) == 0, "the collapsed face is removed, %d left", len(m.faces))
}

@(test)
failed_hole_walks_do_not_leak_or_change_the_mesh :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {0,0,2})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	_ = scene.mesh_add_face(&m, {1,2,4})
	defer scene.mesh_destroy(&m)
	faces := len(m.faces)
	// Edge 0->1 is boundary, but point 1 has no outgoing boundary edge (1->2 is shared by
	// both faces). The walk fails after the loop buffers have started filling.
	for _ in 0 ..< 100 {
		testing.expect(t, !scene.mesh_fill_hole(&m, 0), "an incomplete boundary walk is refused")
		testing.expect(t, !scene.mesh_bridge(&m, 0, 5), "bridge refuses the incomplete walk")
	}
	testing.expectf(t, len(m.faces) == faces, "refusals leave the faces alone, %d", len(m.faces))
}
