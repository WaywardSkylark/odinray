// SPDX-License-Identifier: GPL-2.0-or-later
// The edit-mode Extrude and Inset buttons share a control row below the Points/Edges/Faces tabs;
// their ids used to collide with the tab ids, so a release cleared the button's active id first.
package tests

import "core:testing"
import "src:scene"
import "src:ui"

@(private="file")
edit_button_click :: proc(id, x, y: int, current_faces: int) -> (fired: bool, changed_faces: int) {
	fb := make([]u32, 160 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 160, h = 360}
	// Same order as edit_panel: the three element tabs first (id 120..122), then the tool button.
	press := ui.Pointer{x = x, y = y, down = true, pressed = true}
	c.pointer = press
	_ = ui.tabs(&c, 120, 4, 140, 142, {"Points", "Edges", "Faces"}, 2)
	_ = ui.button(&c, id, x - 20, y - 6, 70, 18, "Extrude" if id == 121 else "Inset")

	// A mesh box stands in for the shape being edited; pressing the button is the user's entry.
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	before := len(m.faces)
	release := ui.Pointer{x = x, y = y, down = false, released = true}
	c.pointer = release
	_ = ui.tabs(&c, 120, 4, 140, 142, {"Points", "Edges", "Faces"}, 2)
	if ui.button(&c, id, x - 20, y - 6, 70, 18, "Extrude" if id == 121 else "Inset") {
		fired = true
		if id == 121 {
			_ = scene.mesh_extrude_face(&m, 0, 0.5)
		} else {
			_ = scene.mesh_inset_face(&m, 0, 0.25)
		}
	}
	return fired, len(m.faces) - before
}

@(test)
edit_extrude_button_fires_and_changes_the_mesh :: proc(t: ^testing.T) {
	fired, delta := edit_button_click(121, 20, 210, 3)
	testing.expect(t, fired, "Extrude button fires even though its id matches an element tab")
	testing.expectf(t, delta > 0, "the clicked Extrude button changes the mesh (faces +%d)", delta)
}

@(test)
edit_inset_button_fires_and_changes_the_mesh :: proc(t: ^testing.T) {
	fired, delta := edit_button_click(122, 100, 210, 3)
	testing.expect(t, fired, "Inset button fires even though its id matches an element tab")
	testing.expectf(t, delta > 0, "the clicked Inset button changes the mesh (faces +%d)", delta)
}
