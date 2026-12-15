// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:scene"

@(private)
batch_same :: proc(a, b: ^scene.Mesh) -> bool {
	if len(a.positions) != len(b.positions) || len(a.faces) != len(b.faces) || len(a.corners) != len(b.corners) do return false
	for p, i in a.positions do if p != b.positions[i] do return false
	for c, i in a.corners do if c != b.corners[i] do return false
	for f, i in a.faces do if f.first != b.faces[i].first || f.count != b.faces[i].count do return false
	return true
}

@(test)
batch_subdivide_matches_single_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	one := scene.mesh_clone(m)
	defer scene.mesh_destroy(&one)
	testing.expect(t, scene.mesh_subdivide_faces(&m, {0, 1}), "batch subdivide succeeds")
	testing.expect(t, scene.mesh_subdivide_face(&one, 1), "single face 1")
	testing.expect(t, scene.mesh_subdivide_face(&one, 0), "single face 0")
	testing.expect(t, batch_same(&m, &one), "batch subdivision matches the single calls")
}

@(test)
batch_delete_matches_single_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	one := scene.mesh_clone(m)
	defer scene.mesh_destroy(&one)
	testing.expect(t, scene.mesh_delete_faces(&m, {0}), "batch delete succeeds")
	testing.expect(t, scene.mesh_delete_face(&one, 0), "single delete")
	testing.expect(t, batch_same(&m, &one), "batch deletion matches the single call")
}
