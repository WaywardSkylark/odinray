// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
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
	// A box corner has three faces, so each end's old point is replaced by its two new ones.
	testing.expectf(t, len(m.positions) == points + 2, "four new points, the two old corners gone: %d -> %d", points, len(m.positions))
	testing.expectf(t, len(m.faces) == faces + 1, "one narrow face, no end caps needed: %d -> %d", faces, len(m.faces))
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

@(test)
a_bevelled_box_edge_stays_closed_and_loses_its_corner_wedge :: proc(t: ^testing.T) {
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
	for edge in 0 ..< 24 {
		m := scene.mesh_box({2, 2, 2})
		defer scene.mesh_destroy(&m)
		testing.expect(t, scene.mesh_bevel_edges(&m, {edge}, 0.5), "every box edge bevels")
		// Cutting a 0.5 by 0.5 right-angled wedge off a 2-long edge removes 0.25.
		testing.expectf(t, abs(volume(m) - 7.75) < 1e-3, "edge %d: the box stays closed and loses the wedge, volume %v", edge, volume(m))
	}
}

@(test)
a_bevel_where_four_faces_meet_closes_its_ends_with_triangles :: proc(t: ^testing.T) {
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
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	scene.mesh_subdivide_face(&m, 0)   // face 0 becomes four quads round a middle point where four faces meet
	inner := -1
	mid := u32(len(m.positions) - 1)    // the middle point is the last one added
	for f in m.faces do for k in 0 ..< f.count {
		if inner < 0 && m.corners[f.first + k].vertex == mid do inner = int(f.first + k)
	}
	faces := len(m.faces)
	testing.expect(t, scene.mesh_bevel_edges(&m, {inner}, 0.1), "an edge from the middle point bevels")
	testing.expectf(t, len(m.faces) == faces + 2, "the narrow face and one closing triangle at the middle point: %d -> %d", faces, len(m.faces))
	testing.expectf(t, abs(volume(m) - 8) < 1e-3, "a bevel on a flat face leaves the box closed and its size unchanged: %v", volume(m))
}

@(test)
bevel_all_four_top_edges_mitres_closed :: proc(t: ^testing.T) {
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
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.1)
	append(&m.frames, moved)
	top := -1
	for f, fi in m.faces {
		all := true
		for k in 0 ..< f.count do if m.positions[m.corners[f.first + k].vertex].y < 0.99 do all = false
		if all do top = fi
	}
	testing.expect(t, top >= 0, "top face found")
	f := m.faces[top]
	corners := [4]int{int(f.first), int(f.first) + 1, int(f.first) + 2, int(f.first) + 3}
	testing.expect(t, scene.mesh_bevel_edges(&m, corners[:], 0.25), "touching top edges bevel")
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for g in m.faces {
		for k in 0 ..< g.count {
			a := m.corners[g.first + k].vertex
			b := m.corners[g.first + (k + 1) % g.count].vertex
			uses[Key{min(a,b),max(a,b)}] += 1
		}
	}
	closed := true
	for _, n in uses do if n != 2 do closed = false
	testing.expect(t, closed, "the mitred box stays closed")
	// An even chamfer: 2x2x1.75 below, and a square frustum from 2x2 up to 1.5x1.5 over 0.25.
	testing.expectf(t, abs(volume(m) - 7.770833) < 1e-3, "mitred box volume %v", volume(m))
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "frames stay in step")
}

@(test)
bevel_two_edges_meeting_at_a_corner_stays_closed_at_both_ends :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	// The top front edge (z = 1) and the top right edge (x = 1), meeting at (1, 1, 1).
	picks: [dynamic]int
	defer delete(picks)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.positions[m.corners[f.first + k].vertex]
			b := m.positions[m.corners[f.first + (k + 1) % f.count].vertex]
			on_top := a.y > 0.99 && b.y > 0.99
			if on_top && ((a.z > 0.99 && b.z > 0.99) || (a.x > 0.99 && b.x > 0.99)) do append(&picks, int(f.first + k))
		}
	}
	testing.expect(t, scene.mesh_bevel_edges(&m, picks[:], 0.25), "two touching edges bevel")
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for g in m.faces {
		for k in 0 ..< g.count {
			a := m.corners[g.first + k].vertex
			b := m.corners[g.first + (k + 1) % g.count].vertex
			uses[Key{min(a, b), max(a, b)}] += 1
		}
	}
	closed := true
	for _, n in uses do if n != 2 do closed = false
	testing.expect(t, closed, "no gap at the ends of the chain")
	vol: f32
	tris := scene.mesh_triangles(m, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		vol += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	// Two chamfers of w*w/2 along length 2, less the corner both cut off (w^3/3).
	testing.expectf(t, abs(vol - 7.880208) < 1e-3, "volume %v", vol)
}

@(test)
bevel_a_line_of_edges_across_a_flat_grid_stays_closed :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	for f, fi in m.faces {
		if m.positions[m.corners[f.first].vertex].y > 0.99 && m.positions[m.corners[f.first + 2].vertex].y > 0.99 {
			testing.expect(t, scene.mesh_subdivide_face(&m, fi), "the top splits into four")
			break
		}
	}
	// The two top edges along x = 0: they meet in the middle, where four faces meet.
	picks: [dynamic]int
	defer delete(picks)
	seen := make(map[[2]u32]bool, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			ia, ib := m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex
			a, b := m.positions[ia], m.positions[ib]
			if a.y > 0.99 && b.y > 0.99 && abs(a.x) < 1e-4 && abs(b.x) < 1e-4 && !seen[{min(ia, ib), max(ia, ib)}] {
				seen[{min(ia, ib), max(ia, ib)}] = true
				append(&picks, int(f.first + k))
			}
		}
	}
	testing.expectf(t, len(picks) == 2, "two edges picked, got %d", len(picks))
	testing.expect(t, scene.mesh_bevel_edges(&m, picks[:], 0.2), "they bevel together")
	uses := make(map[[2]u32]int, context.temp_allocator)
	for g in m.faces do for k in 0 ..< g.count {
		a := m.corners[g.first + k].vertex
		b := m.corners[g.first + (k + 1) % g.count].vertex
		uses[{min(a, b), max(a, b)}] += 1
	}
	closed := true
	for _, n in uses do if n != 2 do closed = false
	testing.expect(t, closed, "closed, including where the line ends on the box's edges")
	vol: f32
	tris := scene.mesh_triangles(m, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		vol += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	testing.expectf(t, abs(vol - 8) < 1e-3, "a bevel on a flat face keeps the volume: %v", vol)
}

@(test)
bevel_refuses_an_edge_folded_back_on_one_face :: proc(t: ^testing.T) {
	// The fuzz test reached a quad [1, 2, 0, 2]: edge 1-2 is walked both ways by that one face.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	for v in ([4]u32{1, 2, 0, 2}) do append(&m.corners, scene.Mesh_Corner{vertex = v})
	append(&m.faces, scene.Mesh_Face{first = 0, count = 4})
	testing.expect(t, !scene.mesh_bevel_edges(&m, []int{0}, 0.1), "a folded edge is not beveled")
	testing.expect(t, len(m.faces) == 1 && len(m.positions) == 3, "and nothing changed")
}
