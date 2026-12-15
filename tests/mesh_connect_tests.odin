// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:scene"

@(test)
connect_points_splits_a_quad_into_triangles :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {1,0,-1}, {1,0,1}, {-1,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, [][2]f32{{0,0},{1,0},{1,1},{0,1}})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_connect_points(&m, 0, 2), "the quad diagonal is connected")
	testing.expect(t, len(m.faces) == 2, "one face becomes two")
	testing.expect(t, m.faces[0].count == 3 && m.faces[1].count == 3, "both halves are triangles")
	testing.expect(t, m.faces[0].group == 0 && m.faces[1].group == 0, "group kept")
	testing.expect(t, m.corners[0].uv == [2]f32{0,0}, "texture positions kept")
}

@(test)
connect_points_splits_a_pentagon_into_triangle_and_quad :: proc(t: ^testing.T) {
	m: scene.Mesh
	for k in 0 ..< 5 do append(&m.positions, {f32(k), 0, 0})
	_ = scene.mesh_add_face(&m, {0,1,2,3,4})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_connect_points(&m, 0, 2), "pentagon diagonal is connected")
	testing.expect(t, len(m.faces) == 2, "pentagon becomes two faces")
	counts := [2]u32{m.faces[0].count, m.faces[1].count}
	testing.expectf(t, (counts[0] == 3 && counts[1] == 4) || (counts[0] == 4 && counts[1] == 3), "triangle and quad, got %v", counts)
}

@(test)
connect_points_refuses_neighbours_and_other_faces :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {2,0,0}, {3,0,0}, {3,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	_ = scene.mesh_add_face(&m, {4,5,6})
	defer scene.mesh_destroy(&m)
	testing.expect(t, !scene.mesh_connect_points(&m, 0, 1), "neighbouring corners are refused")
	testing.expect(t, !scene.mesh_connect_points(&m, 0, 5), "points on different faces are refused")
}
