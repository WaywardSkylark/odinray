// SPDX-License-Identifier: MIT
package tests

import "core:strings"
import "core:testing"
import "src:scene"

@(test)
duplicate_faces_copies_faces_with_shared_new_points :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	faces, points := len(m.faces), len(m.positions)
	got, ok := scene.mesh_duplicate_faces(&m, {0, 2})
	testing.expect(t, ok, "two adjacent faces duplicate")
	testing.expect(t, len(got) == 2, "two new face numbers returned")
	testing.expect(t, len(m.faces) == faces + 2 && len(m.positions) == points + 6, "two quads, six shared new points")
	testing.expect(t, got[0] == faces && got[1] == faces + 1, "new face numbers are appended")
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "animation frame follows the copies")
	// The two copies share the two points of their common edge, and none of the old points.
	shared := 0
	f0, f1 := m.faces[got[0]], m.faces[got[1]]
	for a in 0 ..< f0.count {
		for b in 0 ..< f1.count {
			if m.corners[f0.first + a].vertex == m.corners[f1.first + b].vertex && m.corners[f0.first + a].vertex >= u32(points) do shared += 1
		}
	}
	testing.expectf(t, shared == 2, "copies share their common edge points, saw %d", shared)
}

@(test)
duplicate_faces_refuses_bad_indices_atomically :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	faces, points := len(m.faces), len(m.positions)
	got, ok := scene.mesh_duplicate_faces(&m, {0, 99})
	testing.expect(t, !ok && len(got) == 0, "a bad index refuses the whole call")
	testing.expect(t, len(m.faces) == faces && len(m.positions) == points, "nothing changed on refusal")
}
