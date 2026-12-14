// SPDX-License-Identifier: MIT
package tests

import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private)
de_volume :: proc(m: scene.Mesh) -> f32 {
	v: f32
	tris := scene.mesh_triangles(m, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		v += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	return v
}

@(test)
dissolve_edge_merges_two_faces_and_keeps_the_box_closed :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.1)
	append(&m.frames, moved)
	before_points := len(m.positions)
	testing.expect(t, scene.mesh_dissolve_edges(&m, {0}), "the box edge dissolves")
	testing.expect(t, len(m.faces) == 5, "two quads merge into one face")
	testing.expect(t, m.faces[0].count == 6, "the merged face is a hexagon")
	testing.expect(t, len(m.positions) == before_points, "points are left in place")
	testing.expectf(t, abs(de_volume(m) - 8) < 1e-3, "dissolved box volume %v", de_volume(m))
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "frames stay in step")
}

@(test)
dissolve_refuses_boundary_and_same_face_edges :: proc(t: ^testing.T) {
	open: scene.Mesh
	append(&open.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1})
	_ = scene.mesh_add_face(&open, {0,1,2,3})
	defer scene.mesh_destroy(&open)
	testing.expect(t, !scene.mesh_dissolve_edges(&open, {0}), "a boundary edge has no second face")
	testing.expect(t, len(open.faces) == 1, "refusal leaves the face alone")

	same: scene.Mesh
	append(&same.positions, {0,0,0}, {1,0,0}, {1,1,0}, {0,1,0})
	_ = scene.mesh_add_face(&same, {0,1,0,2})
	defer scene.mesh_destroy(&same)
	testing.expect(t, !scene.mesh_dissolve_edges(&same, {0}), "an edge used twice by one face is refused")
}
