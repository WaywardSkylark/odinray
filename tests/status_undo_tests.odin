// SPDX-License-Identifier: GPL-2.0-or-later
// After undo removes a shape, nothing may stay selected on it (the status line names the selection).
package tests

import "core:testing"
import "src:scene"

@(test)
undo_of_an_add_drops_the_selection :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_node_step(&s, &h, "Terrain", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, 0)
	testing.expect_value(t, scene.live_selection(&s, id), id)
	scene.undo(&s, &h)
	testing.expect_value(t, scene.live_selection(&s, id), scene.Node_ID(0))
	scene.redo(&s, &h)
	testing.expect_value(t, scene.live_selection(&s, id), id)
	testing.expect_value(t, scene.live_selection(&s, 0), scene.Node_ID(0))
	testing.expect_value(t, scene.live_selection(&s, 9999), scene.Node_ID(0))
}
