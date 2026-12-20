// SPDX-License-Identifier: GPL-2.0-or-later
// Defects seen in the 1.2.0 window: cut labels, cut names on the shelf, black back faces in the
// working view, and the camera going under the ground.
package tests

import "core:testing"
import app "src:."
import "src:scene"
import "src:ui"

// Every label in the Rig drawer fits its button, in each of the drawer's modes, at the drawer's
// usual width.
@(test)
rig_labels_fit_their_buttons :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mid := scene.add_mesh(&s, scene.mesh_box({1, 2, 1}))
	id := scene.add_node(&s, "Figure", scene.Shape(scene.Mesh_Ref{mesh = mid}), {}, 0)
	fb := make([]u32, 800 * 600)
	defer delete(fb)
	draw :: proc(t: ^testing.T, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, fb: []u32, what: string) {
		c := ui.Context{framebuffer = fb, w = 800, h = 600}
		app.rig_tab(&c, s, h, id, scene.find_node(s, id))
		testing.expectf(t, c.labels_cut == 0, "%s: %d labels are cut, the last %q", what, c.labels_cut, c.label_cut)
	}
	draw(t, &s, &h, id, fb, "no bones")
	scene.mesh_add_bone(&s, &h, mid, -1, {0, 0, 0}, "waist")
	scene.mesh_add_bone(&s, &h, mid, 0, {0, 1, 0}, "head")
	app.rig_selected_bone = 0
	draw(t, &s, &h, id, fb, "bones")
	for _ in 0 ..< 4 {   // every kind of key: Smooth, Linear, Step, Flat
		scene.mesh_set_key(&s, &h, mid, app.rig_frame)
		draw(t, &s, &h, id, fb, "a key")
		scene.mesh_cycle_key_kind(&s, &h, mid, app.rig_frame)
	}
	app.rig_weights_on = true
	draw(t, &s, &h, id, fb, "weights")
	app.rig_weights_on, app.rig_player_on = false, true
	draw(t, &s, &h, id, fb, "player")
	app.rig_player_on, app.rig_selected_bone = false, -1
}
