// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:scene"

@(test)
face_loop_on_a_cylinder_walks_the_side_ring :: proc(t: ^testing.T) {
	m, ok := scene.mesh_from_shape(scene.Cylinder{radius = 1, height = 2})
	testing.expect(t, ok, "the cylinder makes a mesh")
	if !ok do return
	defer scene.mesh_destroy(&m)
	loop: [dynamic]int
	defer delete(loop)
	testing.expect(t, scene.mesh_face_loop(&m, 0, int(m.faces[0].first), &loop), "the side face has a face ring")
	testing.expectf(t, len(loop) == 24, "the side ring has 24 faces, got %d", len(loop))
	for f in loop do testing.expectf(t, f >= 0 && f < 24, "only side faces are in the ring, got %d", f)
}

@(test)
box_face_ring_crosses_the_chosen_edge_and_its_opposite :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	loop: [dynamic]int
	defer delete(loop)
	// Face 3 is the top; its edge 0 is the left edge.
	testing.expect(t, scene.mesh_face_loop(&m, 3, int(m.faces[3].first), &loop), "the box top has a face ring")
	testing.expectf(t, len(loop) == 4, "the ring wraps four faces, got %d", len(loop))
	seen: [6]bool
	for f in loop {
		testing.expectf(t, f >= 0 && f < 6 && !seen[f], "each of the four faces appears once (%d)", f)
		if f >= 0 && f < 6 do seen[f] = true
	}
	testing.expect(t, seen[3] && seen[4] && seen[2] && seen[5], "top, bottom and both side faces are in the ring")
}

@(test)
edge_loop_stops_on_a_box_corner_and_runs_across_a_quad_grid :: proc(t: ^testing.T) {
	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	bloop: [dynamic]int
	defer delete(bloop)
	testing.expect(t, scene.mesh_edge_loop(&box, int(box.faces[0].first), &bloop), "a box edge is an edge")
	testing.expectf(t, len(bloop) == 1, "a box corner has three edges, so the loop stops: %d", len(bloop))

	grid: scene.Mesh
	defer scene.mesh_destroy(&grid)
	for z in 0 ..< 4 do for x in 0 ..< 4 do append(&grid.positions, scene.Vec3{f32(x), 0, f32(z)})
	for z in 0 ..< 3 do for x in 0 ..< 3 {
		a := u32(z * 4 + x)
		b := u32((z + 1) * 4 + x)
		c := u32((z + 1) * 4 + x + 1)
		d := u32(z * 4 + x + 1)
		_ = scene.mesh_add_face(&grid, {a, b, c, d})
	}
	// The edge (1,1)-(2,1) lies in face (x=1,z=0), local edge 1.
	loop: [dynamic]int
	defer delete(loop)
	testing.expect(t, scene.mesh_edge_loop(&grid, int(grid.faces[1].first) + 1, &loop), "the grid middle edge has a loop")
	testing.expectf(t, len(loop) == 3, "the loop crosses the three row edges, got %d", len(loop))
}

@(test)
edge_loop_stops_at_a_four_edge_point_touching_a_triangle :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	for z in 0 ..< 3 do for x in 0 ..< 3 do append(&m.positions, scene.Vec3{f32(x), 0, f32(z)})
	// 2x2 quad grid with the last cell replaced by triangle {4,5,7}: point 4 still has four edges.
	_ = scene.mesh_add_face(&m, {0, 3, 4, 1})
	_ = scene.mesh_add_face(&m, {1, 4, 5, 2})
	_ = scene.mesh_add_face(&m, {3, 6, 7, 4})
	_ = scene.mesh_add_face(&m, {4, 5, 7})
	loop: [dynamic]int
	defer delete(loop)
	testing.expect(t, scene.mesh_edge_loop(&m, int(m.faces[0].first) + 2, &loop), "edge 1-4 is an edge")
	testing.expectf(t, len(loop) == 1, "the triangle stops the loop, got %d edges", len(loop))
}

@(test)
edge_loop_refuses_a_degenerate_corner :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 0, 1, 2})
	loop: [dynamic]int
	defer delete(loop)
	testing.expect(t, !scene.mesh_edge_loop(&m, 0, &loop), "a repeated-point corner is not an edge")
}
