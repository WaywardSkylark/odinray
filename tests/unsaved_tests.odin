// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "src:scene"
import "src:unsaved"

@(test)
unsaved_mark_tracks_scene_history_and_mesh_versions :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: unsaved.Mark
	defer unsaved.mark_destroy(&m)

	unsaved.mark_clean(&s, &h, &m)
	testing.expect(t, !unsaved.is_dirty(&s, &h, &m), "a fresh scene is clean")

	scene.touch(&s)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "a scene edit marks it dirty")
	unsaved.mark_clean(&s, &h, &m)
	testing.expect(t, !unsaved.is_dirty(&s, &h, &m), "saving clears it")

	_ = scene.add_node_step(&s, &h, "Extra", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, 0)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "a history step marks it dirty")
	unsaved.mark_clean(&s, &h, &m)
	scene.undo(&s, &h)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "undo changes the history position")

	unsaved.mark_clean(&s, &h, &m)
	mesh_id := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	unsaved.mark_clean(&s, &h, &m)
	s.meshes[int(mesh_id) - 1].version += 1
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "a mesh version bump marks it dirty")
}
