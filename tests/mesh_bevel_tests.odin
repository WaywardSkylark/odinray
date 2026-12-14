// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "src:scene"

@(test)
bevel_cuts_a_quad_edge_into_a_narrow_face :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.2)
	append(&m.frames, moved)
	faces, points := len(m.faces), len(m.positions)
	testing.expect(t, scene.mesh_bevel_edges(&m, {0}, 0.15), "a box edge is bevelled")
	testing.expectf(t, len(m.positions) == points + 4, "four inset points: %d -> %d", points, len(m.positions))
	testing.expectf(t, len(m.faces) == faces + 3, "narrow face plus two end caps: %d -> %d", faces, len(m.faces))
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "frames stay in step")
}

@(test)
bevel_refuses_a_boundary_or_non_quad_edge :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {0,0,2})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	defer scene.mesh_destroy(&m)
	testing.expect(t, !scene.mesh_bevel_edges(&m, {0}, 0.1), "a boundary edge has no second quad")

	n: scene.Mesh
	append(&n.positions, {0,0,0}, {1,0,0}, {0,0,1})
	_ = scene.mesh_add_face(&n, {0,1,2})
	defer scene.mesh_destroy(&n)
	testing.expect(t, !scene.mesh_bevel_edges(&n, {0}, 0.1), "a triangle edge is refused")
}
