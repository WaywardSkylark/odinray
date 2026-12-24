// SPDX-License-Identifier: GPL-2.0-or-later
// The Delete key in edit mode (picked faces deleted, edges dissolved, points kept), and controls
// moved beside the things they belong to.
package tests

import "core:sync"
import "core:testing"
import "src:panellayout"
import "src:scene"
import "src:ui"
import app "src:."

@(test)
delete_in_edit_mode_removes_the_picks_as_one_step :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // edit mode is program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.6, 0.5}})
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	id := scene.add_node(&s, "Box", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer {   // the picks are program-wide: a later test must not write to this one's memory
		delete(app.edit.selected)
		app.edit.selected = {}
	}
	app.edit_enter(&s, id)
	defer if app.edit.on do app.edit_leave()

	app.edit.kind = .Point
	append(&app.edit.selected, 0, 1)
	app.edit_delete_picks(&s, &h)
	testing.expect_value(t, h.at, 0)
	testing.expect_value(t, len(scene.find_mesh(&s, mid).positions), 8)
	clear(&app.edit.selected)

	app.edit.kind = .Face
	append(&app.edit.selected, 0, 1)
	app.edit_delete_picks(&s, &h)
	testing.expect_value(t, len(scene.find_mesh(&s, mid).faces), 4)
	testing.expect_value(t, h.at, 1)
	testing.expect_value(t, len(app.edit.selected), 0)
	scene.undo(&s, &h)
	testing.expect_value(t, len(scene.find_mesh(&s, mid).faces), 6)

	// An edge between two faces dissolves, joining them.
	app.edit.kind = .Edge
	append(&app.edit.selected, 0)
	app.edit_delete_picks(&s, &h)
	testing.expect_value(t, len(scene.find_mesh(&s, mid).faces), 5)
	testing.expect_value(t, h.at, 1)
}

// Panel colours live in the File menu beside Sounds, as settings of the program, not the sky.
@(test)
file_menu_colours_row_names_the_palette_and_plans_the_switch :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old := ui.current_palette()
	defer ui.set_palette(old)
	labels: [8]string
	ui.set_palette(0)
	app.file_menu_labels(&labels)
	testing.expect_value(t, labels[7], "Look: Pop")
	ui.set_palette(1)
	app.file_menu_labels(&labels)
	testing.expect_value(t, labels[7], "Look: Plotter")
	testing.expect(t, app.File_Action(7) == .Colours, "the last File menu row is Colours")
	buf: [256]u8
	plan := app.plan_file_action(.Colours, "", true, buf[:])
	testing.expect(t, plan.immediate.kind == .Next_Palette && !plan.needs_confirm, "Colours switches at once, unsaved work or not")
}

// Add > Game item adds the pickup chosen beside it.
@(test)
add_game_item_uses_the_chosen_kind :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	kinds := app.ITEM_KINDS
	id := app.add_game_item(&s, &h, kinds[5], {0, 0.5, 0})
	item, ok := scene.find_node(&s, id).kind.(scene.Item)
	testing.expect(t, ok && item.kind == kinds[5], "the node is the chosen pickup")
}
