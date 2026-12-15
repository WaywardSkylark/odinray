// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:strings"
import "core:testing"
import "src:scene"

@(test)
triangle_grid_becomes_quads_deterministically :: proc(t: ^testing.T) {
	m: scene.Mesh
	for z in 0 ..< 3 do for x in 0 ..< 3 do append(&m.positions, {f32(x), 0, f32(z)})
	for z in 0 ..< 2 do for x in 0 ..< 2 {
		a := u32(z * 3 + x); d := a + 3; c := a + 4; b := a + 1
		_ = scene.mesh_add_face(&m, {a, d, c})
		_ = scene.mesh_add_face(&m, {a, c, b})
	}
	append(&m.groups, strings.clone("g"))
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_tris_to_quads(&m, {}) == 4, "eight triangles pair into four quads")
	testing.expect(t, len(m.faces) == 4, "four faces left")
	for f in m.faces do testing.expectf(t, f.count == 4 && f.group == 0, "every merged face is a quad in group 0")
	testing.expect(t, len(m.positions) == 9 && len(m.frames[0]) == 9, "points and frames untouched")
	testing.expect(t, scene.mesh_tris_to_quads(&m, {}) == 0, "a second pass makes nothing")
}

@(test)
tris_to_quads_refuses_a_folded_pair_and_bad_indices :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {0,1,0}, {0,0.5,0.5})
	_ = scene.mesh_add_face(&m, {0,1,2})
	_ = scene.mesh_add_face(&m, {1,0,3})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_tris_to_quads(&m, {}) == 0, "a 45-degree fold does not become a quad")

	n := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&n)
	faces := len(n.faces)
	testing.expect(t, scene.mesh_tris_to_quads(&n, {99}) == 0, "bad face index is refused")
	testing.expect(t, len(n.faces) == faces, "bad index changes nothing")
}

@(test)
triangulate_handles_a_concave_l_shape :: proc(t: ^testing.T) {
	m: scene.Mesh
	// Counter-clockwise L in the xy plane, area 3.
	append(&m.positions, {0,0,0}, {2,0,0}, {2,1,0}, {1,1,0}, {1,2,0}, {0,2,0})
	uvs := [6][2]f32{{0,0},{1,0},{1,0.5},{0.5,0.5},{0.5,1},{0,1}}
	_ = scene.mesh_add_face(&m, {0,1,2,3,4,5}, uvs[:])
	append(&m.groups, strings.clone("g"))
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 0, 1})
	append(&m.frames, moved)
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_triangulate(&m, {}), "the concave face triangulates")
	testing.expect(t, len(m.faces) == 4, "six corners make four triangles")
	area: f32
	for f in m.faces {
		testing.expectf(t, f.count == 3, "every output face is a triangle")
		a := m.positions[m.corners[f.first].vertex]
		b := m.positions[m.corners[f.first + 1].vertex]
		c := m.positions[m.corners[f.first + 2].vertex]
		area += (((b.x - a.x) * (c.y - a.y)) - ((b.y - a.y) * (c.x - a.x))) * 0.5
	}
	testing.expectf(t, abs(area - 3) < 1e-4, "triangulated area is the L area, got %v", area)
	testing.expect(t, len(m.positions) == 6 && len(m.frames[0]) == 6, "points and frames untouched")
	testing.expect(t, m.corners[0].uv == [2]f32{0, 0}, "UVs start unchanged")
}

@(test)
triangulate_refuses_bad_indices_atomically :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	faces := len(m.faces)
	testing.expect(t, !scene.mesh_triangulate(&m, {99}), "bad face index is refused")
	testing.expect(t, len(m.faces) == faces, "refusal leaves the mesh alone")
}

@(test)
triangulate_cuts_a_flat_folded_face_as_a_fan_instead_of_giving_up :: proc(t: ^testing.T) {
	// A face with no area (all points on a line) next to a normal quad: both come out triangles.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, {1, 0, 0}, {2, 0, 0}, {3, 0, 0}, {0, 1, 0}, {1, 1, 0})
	for v in ([4]u32{0, 1, 2, 3}) do append(&m.corners, scene.Mesh_Corner{vertex = v})
	append(&m.faces, scene.Mesh_Face{first = 0, count = 4})
	_ = scene.mesh_add_face(&m, {0, 1, 5, 4})
	testing.expect(t, scene.mesh_triangulate(&m, nil), "the whole model triangulates")
	all3 := true
	for f in m.faces do if f.count != 3 do all3 = false
	testing.expectf(t, all3 && len(m.faces) == 4, "every face is a triangle: %d faces", len(m.faces))
}
