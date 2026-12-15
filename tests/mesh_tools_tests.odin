// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:strings"
import "core:math/linalg"
import "core:testing"
import "src:scene"

@(test)
loop_cut_splits_a_ring_and_keeps_frames :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("a"), strings.clone("b"))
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

@(test)
subdivide_face_makes_one_quad_per_corner :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.5)
	append(&m.frames, moved)
	before_faces, before_points := len(m.faces), len(m.positions)
	ok := scene.mesh_subdivide_face(&m, 0)
	testing.expect(t, ok, "the quad is subdivided")
	testing.expectf(t, len(m.faces) == before_faces - 1 + 4, "one quad per corner: %d -> %d", before_faces, len(m.faces))
	testing.expectf(t, len(m.positions) == before_points + 5, "center and four edge points: %d -> %d", before_points, len(m.positions))
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "animation frame follows the new points")
	for f in m.faces do testing.expectf(t, f.count >= 3, "every face keeps three corners")
	for c in m.corners do testing.expectf(t, c.uv.x >= 0 && c.uv.x <= 1 && c.uv.y >= 0 && c.uv.y <= 1, "UVs are sensible")
}

@(test)
a_loop_cut_on_an_open_strip_cuts_it_from_end_to_end :: proc(t: ^testing.T) {
	// Three quads in a row along x; pick the middle one's cross edge: all three must be cut.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	for x in 0 ..= 3 do append(&m.positions, scene.Vec3{f32(x), 0, 0}, scene.Vec3{f32(x), 0, 1})
	for x in 0 ..< 3 {
		a, b := u32(x * 2), u32(x * 2 + 2)
		scene.mesh_add_face(&m, {a, a + 1, b + 1, b})
	}
	// Pick an edge of the middle quad that runs across the strip (along z): the cut runs the
	// length of the strip, through every quad.
	f := m.faces[1]
	cross := -1
	for k in 0 ..< int(f.count) {
		a := m.positions[m.corners[int(f.first) + k].vertex]
		b := m.positions[m.corners[int(f.first) + (k + 1) % 4].vertex]
		if a.x == b.x && cross < 0 do cross = int(f.first) + k
	}
	testing.expect(t, scene.mesh_loop_cut(&m, cross), "the cut is made")
	testing.expectf(t, len(m.faces) == 6, "all three quads are cut in two, got %d faces", len(m.faces))
	for g in m.faces do testing.expect(t, g.count == 4, "every face is still a quad (nothing is left with five corners)")
}

@(test)
subdividing_after_a_loop_cut_keeps_the_box_closed :: proc(t: ^testing.T) {
	volume :: proc(m: scene.Mesh) -> f32 {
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
	for face in 0 ..< 10 {
		m := scene.mesh_box({2, 2, 2})
		defer scene.mesh_destroy(&m)
		// A vertical edge, then the ring through it.
		cut := -1
		for f in m.faces do for k in 0 ..< f.count {
			a := m.positions[m.corners[f.first + k].vertex]
			b := m.positions[m.corners[f.first + (k + 1) % f.count].vertex]
			if cut < 0 && a.x == b.x && a.z == b.z do cut = int(f.first + k)
		}
		scene.mesh_loop_cut(&m, cut)
		testing.expectf(t, abs(volume(m) - 8) < 1e-3, "after the loop cut the box is closed: %v", volume(m))
		scene.mesh_subdivide_face(&m, face)
		testing.expectf(t, abs(volume(m) - 8) < 1e-3, "after subdividing face %d the box is closed: %v", face, volume(m))
	}
}

@(test)
loop_cut_on_a_shared_edge_cuts_both_sides :: proc(t: ^testing.T) {
	// Two quads joined on edge 1-2; cutting that edge must split both, not just one.
	m: scene.Mesh
	append(&m.positions, {-1, 0, -1}, {0, 0, -1}, {0, 0, 1}, {-1, 0, 1}, {1, 0, -1}, {1, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	_ = scene.mesh_add_face(&m, {1, 4, 5, 2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_loop_cut(&m, 1), "the shared edge cuts")
	testing.expectf(t, len(m.faces) == 4, "both quads are split, got %d faces", len(m.faces))
}

@(test)
split_edge_and_subdivide_touch_every_face_on_the_edge :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	// Box edge 0-1 is shared by two faces. Split it and both must name the new point.
	before := len(m.positions)
	mid := scene.mesh_split_edge(&m, 0)
	testing.expect(t, mid == before, "the midpoint is the next point")
	on_edge := 0
	for f in m.faces {
		for k in 0 ..< f.count {
			if int(m.corners[f.first + k].vertex) == mid && m.corners[f.first + (k + 1) % f.count].vertex != u32(mid) do on_edge += 1
		}
	}
	testing.expectf(t, on_edge >= 2, "both faces sharing the edge got the midpoint, found %d", on_edge)

	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	testing.expect(t, scene.mesh_subdivide_face(&box, 0), "the quad is subdivided")
	five := false
	for f in box.faces {
		if f.count == 5 do five = true
	}
	testing.expect(t, five, "a neighbour received the inserted edge point")
}

@(test)
connect_looks_past_a_face_where_the_points_share_an_edge :: proc(t: ^testing.T) {
	// Points 1 and 2 share an edge in the first two faces and lie across the third.
	m2: scene.Mesh
	defer scene.mesh_destroy(&m2)
	append(&m2.positions, scene.Vec3{0, 0, 0}, {1, 0, 0}, {1, 0, 1}, {0, 0, 1}, {2, 0, 0}, {2, 0, 1}, {1.5, 0, 0.5})
	scene.mesh_add_face(&m2, {0, 1, 2, 3})        // 1 and 2 share an edge here
	scene.mesh_add_face(&m2, {1, 4, 6, 5, 2})     // and here (the pentagon closes from 2 back to 1)
	scene.mesh_add_face(&m2, {3, 2, 6, 1, 0})     // here 2 and 1 are across 6
	testing.expect(t, scene.mesh_connect_points(&m2, 2, 1), "the face where they are across is found")
	testing.expect(t, len(m2.faces) == 4, "that face is split in two")
}
