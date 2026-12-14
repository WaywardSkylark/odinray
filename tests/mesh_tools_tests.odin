// SPDX-License-Identifier: MIT
package tests

import "core:strings"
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
