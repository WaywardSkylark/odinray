// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:numeric"
import "src:scene"

@(test)
numeric_middle_and_axis_delta :: proc(t: ^testing.T) {
	mid, ok := numeric.middle([]scene.Vec3{{-1, 0, 2}, {1, 2, -2}})
	testing.expect(t, ok, "two points have a middle")
	testing.expectf(t, abs(mid.x) < 1e-6 && abs(mid.y - 1) < 1e-6 && abs(mid.z) < 1e-6, "middle is the average, got %v", mid)
	d := numeric.delta(mid, 2, 2.5)
	testing.expectf(t, abs(d.x) < 1e-6 && abs(d.y - 1.5) < 1e-6 && abs(d.z) < 1e-6, "only Y moves, got %v", d)
	_, none := numeric.middle(nil)
	testing.expect(t, !none, "no points has no middle")
}

@(test)
numeric_drag_offset_merges_into_one_undo_step :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mesh_id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	points := [1]u32{0}
	start := s.meshes[0].positions[0]
	to1 := [1]scene.Vec3{start + numeric.delta({}, 1, 1)}
	to2 := [1]scene.Vec3{start + numeric.delta({}, 1, 2)}
	scene.move_mesh_points(&s, &h, mesh_id, points[:], to1[:])
	scene.move_mesh_points(&s, &h, mesh_id, points[:], to2[:], dragging = true)
	testing.expectf(t, len(h.edits) == 1, "a drag stays one undo step, got %d", len(h.edits))
	scene.undo(&s, &h)
	testing.expect(t, s.meshes[0].positions[0] == start, "undo restores the dragged point")
}
