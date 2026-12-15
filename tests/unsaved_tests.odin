// SPDX-License-Identifier: GPL-2.0-or-later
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

	scene.orbit(&s, 0.3, 0.1, 1)
	testing.expect(t, !unsaved.is_dirty(&s, &h, &m), "turning the camera is not a change to save")

	_ = scene.add_node_step(&s, &h, "Extra", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, 0)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "a history step marks it dirty")
	unsaved.mark_clean(&s, &h, &m)
	scene.undo(&s, &h)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "undo changes the history position")

	unsaved.mark_clean(&s, &h, &m)
	scene.redo(&s, &h)
	scene.undo(&s, &h)
	testing.expect(t, !unsaved.is_dirty(&s, &h, &m), "redo then undo is back where it was saved")
	_ = scene.add_node_step(&s, &h, "Other", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, 0)
	scene.undo(&s, &h)
	scene.redo(&s, &h)
	unsaved.mark_clean(&s, &h, &m)
	scene.undo(&s, &h)
	_ = scene.add_node_step(&s, &h, "Third", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, 0)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "undo then a new edit is a change, at the same position")
}
