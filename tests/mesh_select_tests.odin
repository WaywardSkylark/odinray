// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:scene"

@(test)
grow_and_shrink_points_edges_and_faces_on_a_box :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	Picked :: [dynamic]int
	grown: Picked
	defer delete(grown)
	shrunk: Picked
	defer delete(shrunk)

	// Points: corner 0 grows along its three edges; shrinking puts the centre back.
	testing.expect(t, scene.mesh_grow_selection(&m, .Point, {0}, &grown), "point grow runs")
	testing.expectf(t, len(grown) == 4, "a box corner grows to 4 points, got %d", len(grown))
	testing.expect(t, scene.mesh_shrink_selection(&m, .Point, grown[:], &shrunk), "point shrink runs")
	testing.expectf(t, len(shrunk) == 1 && shrunk[0] == 0, "shrinking the star keeps corner 0, got %v", shrunk)
	clear(&grown); clear(&shrunk)

	// Edges: the 3 edges at each end of an edge grow to 5; shrinking keeps the middle edge.
	edge := int(m.faces[0].first)
	testing.expect(t, scene.mesh_grow_selection(&m, .Edge, {edge}, &grown), "edge grow runs")
	testing.expectf(t, len(grown) == 5, "an edge grows to 5 touching edges, got %d", len(grown))
	testing.expect(t, scene.mesh_shrink_selection(&m, .Edge, grown[:], &shrunk), "edge shrink runs")
	testing.expectf(t, len(shrunk) == 1 && shrunk[0] == edge, "shrinking the star keeps the middle edge, got %v", shrunk)
	clear(&grown); clear(&shrunk)

	// Faces: face 0 grows to the four faces sharing an edge (not the opposite face).
	testing.expect(t, scene.mesh_grow_selection(&m, .Face, {0}, &grown), "face grow runs")
	testing.expectf(t, len(grown) == 5, "face 0 grows to 5 faces, got %d", len(grown))
	for f in grown do testing.expect(t, f != 1, "the opposite face is not grown")
	testing.expect(t, scene.mesh_shrink_selection(&m, .Face, grown[:], &shrunk), "face shrink runs")
	testing.expectf(t, len(shrunk) == 1 && shrunk[0] == 0, "shrinking the box patch keeps face 0, got %v", shrunk)
}

@(test)
connected_selection_picks_only_the_clicked_piece :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	for p in ([8]scene.Vec3{{0, 0, 0}, {1, 0, 0}, {1, 0, 1}, {0, 0, 1}, {3, 0, 0}, {4, 0, 0}, {4, 0, 1}, {3, 0, 1}}) do append(&m.positions, p)
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	_ = scene.mesh_add_face(&m, {4, 5, 6, 7})
	Picked :: [dynamic]int
	got: Picked
	defer delete(got)

	testing.expect(t, scene.mesh_connected_selection(&m, .Face, 0, &got), "face connected runs")
	testing.expectf(t, len(got) == 1 && got[0] == 0, "only face 0 is connected, got %v", got)
	clear(&got)
	testing.expect(t, scene.mesh_connected_selection(&m, .Point, 5, &got), "point connected runs")
	testing.expectf(t, len(got) == 4 && got[0] == 4 && got[3] == 7, "only the second quad's points connect, got %v", got)
	clear(&got)
	testing.expect(t, scene.mesh_connected_selection(&m, .Edge, 0, &got), "edge connected runs")
	testing.expectf(t, len(got) == 4, "the first quad has four connected edges, got %d", len(got))
	for c in got do testing.expect(t, c < 4, "only edges of the first quad are returned")
}
