// SPDX-License-Identifier: MIT
package tests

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
	append(&m.groups, "g")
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
