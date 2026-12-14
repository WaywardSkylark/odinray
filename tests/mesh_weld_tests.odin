// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "src:scene"

@(test)
weld_joins_split_seam_points_and_keeps_uvs :: proc(t: ^testing.T) {
	m: scene.Mesh
	// Two quads that should share the x=1 seam, but import left separate points there.
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {1,0,0}, {2,0,0}, {2,0,1}, {1,0,1})
	uvs0 := [4][2]f32{{0,0},{1,0},{1,1},{0,1}}
	uvs1 := [4][2]f32{{0.25,0},{0.75,0},{0.75,1},{0.25,1}}
	_ = scene.mesh_add_face(&m, {0,1,2,3}, uvs0[:])
	_ = scene.mesh_add_face(&m, {4,5,6,7}, uvs1[:])
	defer scene.mesh_destroy(&m)
	gone := scene.mesh_weld(&m, 0.01)
	testing.expectf(t, gone == 2, "two seam points are welded, got %d", gone)
	testing.expect(t, len(m.positions) == 6 && len(m.faces) == 2, "both quads survive with six points")
	testing.expect(t, m.corners[1].uv == [2]f32{1,0} && m.corners[5].uv == [2]f32{0.75,0}, "corner UVs stay per corner")
}

@(test)
weld_keeps_points_that_are_only_close_in_one_frame :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {0.001,0,0}, {0,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	append(&moved, {0,0,0}, {1,0,0}, {0,0,1})
	append(&m.frames, moved)
	testing.expect(t, scene.mesh_weld(&m, 0.01) == 0, "points close in frame 0 but far in frame 1 are not welded")
}

@(test)
weld_removes_a_collapsed_face :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {0.001,0,0}, {0,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_weld(&m, 0.01) == 3, "all unused points go after the face collapses")
	testing.expect(t, len(m.faces) == 0, "the triangle collapses and is removed")
}
