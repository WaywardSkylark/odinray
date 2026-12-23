// SPDX-License-Identifier: GPL-2.0-or-later
// Defects seen in the 1.2.0 window: cut labels, cut names on the shelf, black back faces in the
// working view, and the camera going under the ground.
package tests

import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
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

// A shelf row one level into a group: a name like "Ceiling" shows whole (it takes the icon's room
// when it must), and a name too long even so shows whole in a tooltip.
@(test)
shelf_names_fit_or_tip :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 100)
	defer delete(fb)
	list_w := panellayout.SHELF_W - 6
	w := list_w - 2 - ui.SHADOW - (app.SHELF_ARROW_W + app.SHELF_INDENT)   // one level in, as the shelf draws it
	r := ui.Rect{10, 10, w, panellayout.SHELF_ROW_H}
	tip :: proc(fb: []u32, r: ui.Rect, name: string) -> string {
		c := ui.Context{framebuffer = fb, w = 200, h = 100}
		c.pointer = {x = r.x + 5, y = r.y + 5}
		ui.thing_chip(&c, 1, r, {0, 0, 200, 100}, .None, 0, name, false)
		return strings.clone(c.tooltip_text, context.temp_allocator)   // the tip's text lives in c
	}
	testing.expectf(t, r.w - 7 >= ui.text_width("Ceiling"), "Ceiling fits a %d px row", r.w)
	testing.expect(t, tip(fb, r, "Ceiling") == "", "a name that fits needs no tooltip")
	testing.expect(t, tip(fb, r, "Wall - north side with a number 17") == "Wall - north side with a number 17", "a cut name shows whole in a tooltip")
	testing.expect(t, tip(fb, r, "Box") == "", "a short name keeps its icon and needs no tooltip")
}

// Dragging the view down stops the eye 0.05 above a shown Ground while the target is above it;
// with no Ground, a hidden one, or the target below it, the full range is kept.
@(test)
camera_stays_above_the_ground :: proc(t: ^testing.T) {
	low :: proc(s: ^scene.Scene, target_y: f32) -> f32 {
		s.camera = scene.Camera{target = {0, target_y, 0}, yaw = 0, pitch = 0.3, distance = 5, fov_y = 0.8}
		for _ in 0 ..< 40 do scene.orbit(s, 0, -0.1, 1)
		scene.orbit(s, 0, 0, 1.5)   // zooming out, pointing down, must not take it under either
		return scene.camera_eye(s.camera).y
	}
	s: scene.Scene
	defer scene.destroy(&s)
	testing.expect(t, low(&s, 1) < -1, "no Ground: the eye goes as low as the view turns")
	ground := scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0.5, 0}, 0)
	y := low(&s, 1)
	testing.expectf(t, y >= 0.5 + scene.GROUND_CLEARANCE - 1e-4 && y < 0.6, "over a Ground at 0.5 the eye stops just above it, got %v", y)
	testing.expect(t, low(&s, 0) < -1, "a target under the Ground keeps the full range")
	scene.find_node(&s, ground).hidden = true
	testing.expect(t, low(&s, 1) < -1, "a hidden Ground does not hold the eye")
}
