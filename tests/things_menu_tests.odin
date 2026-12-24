// SPDX-License-Identifier: GPL-2.0-or-later
// The Things shelf's right-click menu: cut, copy, paste and duplicate as undo steps, and every
// menu item on one thing and on a Ctrl+click selection.
package tests

import "core:math"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:platform"
import "src:scene"
import "src:ui"

@(private = "file")
BOX :: scene.Box{size = {1, 1, 1}}

@(private = "file")
shown_count :: proc(s: ^scene.Scene) -> (count: int) {
	for n in s.nodes do if !n.hidden do count += 1
	return
}

@(private = "file")
near :: proc(a, b: scene.Vec3) -> bool {
	return math.abs(a.x - b.x) < 1e-4 && math.abs(a.y - b.y) < 1e-4 && math.abs(a.z - b.z) < 1e-4
}

@(private = "file")
reset_app :: proc() {
	clear(&app.selected_also)
	app.selected_also_for = 0
	scene.destroy(&app.thing_clip)
	app.thing_clip = {}
	app.shelf_rename = 0
}

@(private = "file")
free_app :: proc() {
	reset_app()
	delete(app.selected_also)
	app.selected_also = nil
	delete(app.shelf_unfolded)
	app.shelf_unfolded = nil
}

@(test)
copy_paste_gives_a_mesh_its_own_mesh :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	cube := scene.mesh_box({1, 1, 1})
	mesh := scene.add_mesh(&s, cube)
	pot := scene.add_node(&s, "Pot", scene.Shape(scene.Mesh_Ref{mesh}), {2, 0, 0}, mat)

	clip := scene.copy_nodes(&s, {pot})
	defer scene.destroy(&clip)
	testing.expect_value(t, len(clip.nodes), 1)
	got := scene.paste_nodes(&s, &h, &clip, 0)
	testing.expect_value(t, len(got), 1)
	n := scene.find_node(&s, got[0])
	testing.expect_value(t, n.name, "Pot")
	testing.expect(t, near(n.xform.position, {2, 0, 0}), "the paste sits where the copy was")
	ref := n.kind.(scene.Shape).(scene.Mesh_Ref)
	testing.expect(t, ref.mesh != mesh, "the paste has a mesh of its own")
	testing.expect_value(t, len(scene.find_mesh(&s, ref.mesh).positions), len(scene.find_mesh(&s, mesh).positions))

	testing.expect(t, scene.undo(&s, &h), "a paste undoes")
	testing.expect(t, scene.find_node(&s, got[0]).hidden, "undo takes the paste away")
	testing.expect(t, !scene.undo(&s, &h), "a paste is one undo step")
	testing.expect(t, scene.redo(&s, &h), "and redoes")
	testing.expect(t, !scene.find_node(&s, got[0]).hidden, "redo brings it back")
}

@(test)
copy_takes_children_and_arrivals :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(BOX), {0, 0, 0}, mat)
	b := scene.add_node(&s, "B", scene.Shape(BOX), {4, 0, 0}, mat)
	group := scene.group_nodes(&s, &h, {a, b})
	landing := scene.add_node(&s, "Landing", scene.Arrival{}, {9, 0, 0}, mat)
	pad := scene.add_node(&s, "Pad", scene.Jump_Pad{landing = landing}, {7, 0, 0}, mat)
	before := shown_count(&s)

	// The group and one of its own children: the child comes once, inside the group copy.
	got := scene.duplicate_nodes(&s, &h, {group, a})
	testing.expect_value(t, len(got), 1)
	testing.expect_value(t, shown_count(&s), before + 3)
	kids := 0
	for n in s.nodes do if n.parent == got[0] && !n.hidden do kids += 1
	testing.expect_value(t, kids, 2)
	testing.expect(t, scene.undo(&s, &h), "duplicate undoes")
	testing.expect_value(t, shown_count(&s), before)

	// A jump pad brings its arrival, and the copy lands on the copied arrival.
	pads := scene.duplicate_nodes(&s, &h, {pad})
	testing.expect_value(t, len(pads), 2)
	new_pad := scene.find_node(&s, pads[0]) if scene.find_node(&s, pads[0]).name == "Pad" else scene.find_node(&s, pads[1])
	jump := new_pad.kind.(scene.Jump_Pad)
	testing.expect(t, jump.landing != landing && jump.landing != 0, "the copy lands on its own arrival")
	testing.expect_value(t, scene.find_node(&s, jump.landing).name, "Landing")
}

@(test)
paste_under_a_group_keeps_the_world_place :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(BOX), {4, 0, 0}, mat)
	b := scene.add_node(&s, "B", scene.Shape(BOX), {6, 0, 0}, mat)
	group := scene.group_nodes(&s, &h, {a, b})
	scene.find_node(&s, group).xform.scale = {2, 2, 2}
	ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {1, 2, 3}, mat)

	clip := scene.copy_nodes(&s, {ball})
	defer scene.destroy(&clip)
	got := scene.paste_nodes(&s, &h, &clip, group)
	n := scene.find_node(&s, got[0])
	testing.expect(t, n.parent == group, "pasted under the group")
	world := scene.node_world_xform(&s, n)
	testing.expect(t, near(world.position, {1, 2, 3}), "and still where it was in the world")
	testing.expect(t, near(world.scale, {1, 1, 1}), "at its own size")
}

@(private = "file")
cut_removes_and_paste_brings_back :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	defer free_app()
	reset_app()
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(BOX), {0, 0, 0}, mat)
	b := scene.add_node(&s, "B", scene.Shape(BOX), {2, 0, 0}, mat)
	c := ui.Context{w = 640, h = 360}

	app.selected_also_for = a
	append(&app.selected_also, b)
	sel := app.thing_do(&c, &s, &h, .Cut, a)
	testing.expect_value(t, sel, scene.Node_ID(0))
	testing.expect_value(t, shown_count(&s), 0)
	testing.expect_value(t, len(app.thing_clip.nodes), 2)
	testing.expect_value(t, h.at, 2)   // two removals, undone together below
	testing.expect(t, scene.undo(&s, &h), "cut undoes")
	testing.expect_value(t, shown_count(&s), 2)
	testing.expect(t, scene.redo(&s, &h), "and redoes")

	sel = app.thing_do(&c, &s, &h, .Paste, 0)
	testing.expect_value(t, shown_count(&s), 2)
	testing.expect(t, sel != 0 && sel != a && sel != b, "the paste is selected")
	testing.expect_value(t, len(app.selected_also), 1)   // with the other pasted thing
	testing.expect(t, near(scene.find_node(&s, sel).xform.position, {0, 0, 0}), "a cut's paste goes back where it was")

	// A copy's paste sits aside, and the next one further, so neither hides the original.
	app.thing_do(&c, &s, &h, .Copy, sel)
	one := app.thing_do(&c, &s, &h, .Paste, 0)
	two := app.thing_do(&c, &s, &h, .Paste, 0)
	testing.expect(t, near(scene.find_node(&s, one).xform.position, scene.DUPLICATE_OFFSET), "a copy's paste sits aside")
	testing.expect(t, near(scene.find_node(&s, two).xform.position, 2 * scene.DUPLICATE_OFFSET), "the next paste further")
}

@(private = "file")
menu_items_apply_where_they_should :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	defer free_app()
	reset_app()
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(BOX), {0, 0, 0}, mat)
	b := scene.add_node(&s, "B", scene.Shape(BOX), {2, 0, 0}, mat)

	// Nothing chosen and nothing copied: everything is grey.
	for act in app.Thing_Action do testing.expectf(t, !app.thing_action_applies(&s, act, 0), "%v with nothing", act)
	// One thing: all but Paste (nothing copied), Group (needs two), Ungroup (not a group) and
	// Nodes (not made with them).
	for act in app.Thing_Action {
		want := act != .Paste && act != .Group && act != .Ungroup && act != .Nodes
		testing.expectf(t, app.thing_action_applies(&s, act, a) == want, "%v on one thing", act)
	}
	// Two things: Rename goes grey, Group lights up.
	app.selected_also_for = a
	append(&app.selected_also, b)
	testing.expect(t, !app.thing_action_applies(&s, .Rename, a), "no Rename for two")
	testing.expect(t, app.thing_action_applies(&s, .Group, a), "Group for two")
	c := ui.Context{w = 640, h = 360}
	g := app.thing_do(&c, &s, &h, .Group, a)
	testing.expect(t, app.is_group(scene.find_node(&s, g)), "Group makes a group and selects it")
	testing.expect(t, app.thing_action_applies(&s, .Ungroup, g), "Ungroup on a group")
	testing.expect_value(t, app.thing_do(&c, &s, &h, .Ungroup, g), scene.Node_ID(0))
	testing.expect(t, scene.find_node(&s, g).hidden && scene.find_node(&s, a).parent == 0, "Ungroup takes it apart")

	// Copy lights Paste; Duplicate on two makes two more; Delete on two is one undo step.
	_ = app.thing_do(&c, &s, &h, .Copy, a)
	testing.expect(t, app.thing_action_applies(&s, .Paste, 0), "Paste once something is copied")
	app.selected_also_for = a
	clear(&app.selected_also)
	append(&app.selected_also, b)
	dup := app.thing_do(&c, &s, &h, .Duplicate, a)
	testing.expect_value(t, shown_count(&s), 4)
	testing.expect(t, dup != a && dup != b && len(app.selected_also) == 1, "the copies are selected")
	_ = app.thing_do(&c, &s, &h, .Delete, dup)
	testing.expect_value(t, shown_count(&s), 2)
	testing.expect(t, scene.undo(&s, &h), "delete undoes")
	testing.expect_value(t, shown_count(&s), 4)

	// Look at starts the camera's glide.
	app.focus_anim = {}
	_ = app.thing_do(&c, &s, &h, .Look_At, a)
	testing.expect(t, app.focus_anim.active, "Look at frames the thing")

	// Paste from a right-click on a group's chip goes inside the group.
	g2 := scene.group_nodes(&s, &h, {a, b})
	pasted := app.thing_do(&c, &s, &h, .Paste, 0, on = g2)
	testing.expect(t, pasted != 0 && scene.find_node(&s, pasted).parent == g2, "pasted into the group")
}

// These share the shelf's selection and clip, so they run one after another, not side by side.
@(test)
things_menu_actions :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	cut_removes_and_paste_brings_back(t)
	menu_items_apply_where_they_should(t)
	shelf_menu_and_rename_by_clicks(t)
}

// The shelf driven by fake clicks: a right-click on a chip of a Ctrl+click selection keeps it
// all and opens the menu; a row picked there acts; F2's rename takes typing and Enter.
@(private = "file")
shelf_menu_and_rename_by_clicks :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	defer free_app()
	reset_app()
	old_open, old_query := app.shelf_open, app.shelf_query_len
	defer app.shelf_open, app.shelf_query_len = old_open, old_query
	app.shelf_open, app.shelf_query_len = true, 0
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(BOX), {0, 0, 0}, mat)
	b := scene.add_node(&s, "B", scene.Shape(BOX), {2, 0, 0}, mat)
	d := scene.add_node(&s, "D", scene.Shape(BOX), {4, 0, 0}, mat)

	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	chip_x := 3 + 10
	row_y :: proc(row: int) -> int { return panellayout.SHELF_ROW_Y + row * panellayout.SHELF_ROW_STEP + 5 }
	frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: scene.Node_ID) -> scene.Node_ID {
		if c.open_id == app.ID_THING_MENU do c.modal = true   // as draw_panel does
		out := app.draw_shelf(c, s, h, sel)
		ui.overlays(c)
		c.modal = false
		c.pointer.pressed, c.pointer.released, c.pointer.right_pressed = false, false, false
		c.text_input = {}
		return out
	}

	// A and B chosen; right-click B: both stay chosen and the menu opens with Rename grey.
	app.selected_also_for = a
	append(&app.selected_also, b)
	c.pointer = {x = chip_x, y = row_y(1), right_pressed = true}
	sel := frame(&c, &s, &h, a)
	testing.expect_value(t, sel, a)
	testing.expect_value(t, len(app.selected_also), 1)
	testing.expect_value(t, c.open_id, app.ID_THING_MENU)
	sel = frame(&c, &s, &h, sel)
	testing.expect(t, c.overlay.active && c.overlay.off[app.Thing_Action.Rename] && !c.overlay.off[app.Thing_Action.Group], "Rename grey, Group not")
	testing.expect_value(t, c.overlay.hints[app.Thing_Action.Copy], "Ctrl+C")

	// Pick Duplicate: press and release on its row.
	list := ui.dropdown_list_rect(&c, c.overlay)
	row := ui.Rect{list.x, list.y + int(app.Thing_Action.Duplicate) * ui.ROW_H, list.w, ui.ROW_H}
	c.pointer = {x = row.x + 4, y = row.y + 4, down = true, pressed = true}
	sel = frame(&c, &s, &h, sel)
	c.pointer = {x = row.x + 4, y = row.y + 4, released = true}
	sel = frame(&c, &s, &h, sel)
	sel = frame(&c, &s, &h, sel)
	testing.expect_value(t, shown_count(&s), 5)
	testing.expect(t, sel != a && sel != b, "the copies are the selection")
	testing.expect_value(t, c.open_id, 0)

	// Right-click D, outside the selection: it alone becomes the selection.
	c.pointer = {x = chip_x, y = row_y(2), right_pressed = true}
	sel = frame(&c, &s, &h, sel)
	testing.expect_value(t, sel, d)
	testing.expect_value(t, len(app.selected_also), 0)
	ui.menu_close(&c)

	// Rename D in place: the chip becomes a field, typing replaces the name, Enter keeps it.
	sel = app.thing_do(&c, &s, &h, .Rename, sel)
	testing.expect_value(t, c.focus_id, app.ID_THING_RENAME)
	sel = frame(&c, &s, &h, sel)
	c.text_input = {bytes = transmute([]u8)string("Door")}
	app_frame_typing(&c, &s, &h, sel)
	c.text_input = {submit = true}
	app_frame_typing(&c, &s, &h, sel)
	testing.expect_value(t, scene.find_node(&s, d).name, "Door")
	testing.expect_value(t, app.shelf_rename, scene.Node_ID(0))
	testing.expect(t, scene.undo(&s, &h), "a rename undoes")
	testing.expect_value(t, scene.find_node(&s, d).name, "D")

	// Esc puts the old name back and changes nothing.
	at := h.at
	sel = app.thing_do(&c, &s, &h, .Rename, d)
	c.text_input = {bytes = transmute([]u8)string("Gate")}
	app_frame_typing(&c, &s, &h, sel)
	c.text_input = {cancel = true}
	app_frame_typing(&c, &s, &h, sel)
	testing.expect_value(t, scene.find_node(&s, d).name, "D")
	testing.expect_value(t, h.at, at)
}

@(private = "file")
app_frame_typing :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: scene.Node_ID) {
	_ = app.draw_shelf(c, s, h, sel)
	c.text_input = {}
}

// The main loop draws the panel only when the pointer did something: a right press alone must
// count, or the shelf never sees it and its menu never opens.
@(test)
right_press_redraws_the_panel :: proc(t: ^testing.T) {
	still := platform.Input{mouse_x = 10, mouse_y = 20}
	testing.expect(t, !app.pointer_changed(still, 10, 20), "a still pointer changes nothing")
	right := still
	right.other_pressed = 3
	testing.expect(t, app.pointer_changed(right, 10, 20), "a right press draws the panel again")
	right.other_pressed, right.other_released = 0, 3
	testing.expect(t, app.pointer_changed(right, 10, 20), "and so does its release")
}

@(test)
duplicate_sits_a_little_aside :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(BOX), {1, 2, 3}, mat)
	got := scene.duplicate_nodes(&s, &h, {a})
	testing.expect(t, near(scene.find_node(&s, got[0]).xform.position, scene.Vec3{1, 2, 3} + scene.DUPLICATE_OFFSET), "the copy sits aside")
	testing.expect(t, scene.DUPLICATE_OFFSET.x != 0 || scene.DUPLICATE_OFFSET.z != 0, "by some distance")
}
