// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:strings"
import "core:testing"
import "src:panellayout"
import "src:scene"
import "src:ui"

@(test)
shape_attach_and_look_row_fits_the_panel :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.SHAPE_LAST_ROW_END <= panellayout.LOOK_Y,
		"the Shape tab bottom row clears the row above")
	testing.expectf(t, panellayout.LOOK_Y + panellayout.LOOK_H <= panellayout.PANEL_BOTTOM,
		"the Shape tab bottom row stays inside the panel")
	total := panellayout.ATTACH_W + panellayout.SHAPE_ROW_GAP + panellayout.LOOK_W
	inner := panellayout.PANEL_W - 8
	testing.expectf(t, total <= inner, "Attach at / Look at it row is %d px, panel inner is %d", total, inner)
	testing.expectf(t, panellayout.LOOK_W >= ui.text_width("Look at it"), "Look at it label fits its button")
	testing.expectf(t, panellayout.ATTACH_W >= ui.text_width("None") + 2 * ui.PAD + ui.GLYPH_W,
		"the Attach at choice fits its label and arrow")
	testing.expectf(t, panellayout.ADD_PLAYER_Y >= panellayout.ADD_IMPORT_Y + panellayout.ADD_BUTTON_H, "Import whole player sits below Import")
	testing.expectf(t, panellayout.ADD_PLAYER_Y + panellayout.ADD_BUTTON_H <= panellayout.PANEL_BOTTOM,
		"Import whole player stays inside the panel")
}

@(test)
choosing_a_tag_is_one_undo_step :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mesh := scene.mesh_box({1, 1, 1})
	tag := scene.Mesh_Tag{name = strings.clone("tag_torso")}
	append(&tag.frames, scene.Mesh_Tag_Frame{axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}})
	append(&mesh.tags, tag)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	mid := scene.add_mesh(&s, mesh)
	legs := scene.add_node(&s, "Legs", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	body := scene.add_node(&s, "Body", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
	h: scene.History
	defer scene.history_destroy(&h)
	scene.set_tag(&s, &h, body, "tag_torso")
	testing.expect(t, scene.find_node(&s, body).tag == "tag_torso" && h.at == 1, "choosing a tag is one undo step")
	scene.set_tag(&s, &h, body, "")
	testing.expect(t, scene.find_node(&s, body).tag == "" && h.at == 2, "choosing None is one undo step")
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, body).tag == "tag_torso", "undo restores the tag")
	_ = legs
}
