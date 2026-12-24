// SPDX-License-Identifier: GPL-2.0-or-later
// The Things shelf as a tree: each thing under its parent, one level deeper, folded until its
// arrow opens it; Find shows the matches under their parents, opened, without changing the folds.
package tests

import "core:sync"
import "core:testing"
import app "src:."
import "src:scene"

@(private = "file")
tree_scene :: proc(s: ^scene.Scene) -> (car, wheel, hub, lamp: scene.Node_ID) {
	mat := scene.add_material(s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	box := scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}}))
	car = scene.add_node(s, "Car", box, {0, 0, 0}, mat)
	wheel = scene.add_node(s, "Wheel", box, {1, 0, 0}, mat)
	hub = scene.add_node(s, "Hub", box, {1, 0, 0}, mat)
	lamp = scene.add_node(s, "Lamp", box, {3, 0, 0}, mat)
	scene.find_node(s, wheel).parent = car
	scene.find_node(s, hub).parent = wheel
	return
}

@(private = "file")
row_names :: proc(rows: []app.Shelf_Row) -> (names: [8]string, depths: [8]int) {
	for r, i in rows do if i < 8 {
		names[i] = r.node.name
		depths[i] = r.depth
	}
	return
}

@(test)
shelf_tree_rows_indent_and_fold :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	car, wheel, _, _ := tree_scene(&s)
	clear(&app.shelf_unfolded)
	defer { delete(app.shelf_unfolded); app.shelf_unfolded = nil }

	rows := app.shelf_rows(&s, "")
	testing.expectf(t, len(rows) == 2 && rows[0].node.name == "Car" && rows[1].node.name == "Lamp", "folded: Car and Lamp only, got %d rows", len(rows))
	testing.expect(t, rows[0].kids && !rows[0].open && !rows[1].kids, "Car has an arrow, closed; Lamp has none")

	append(&app.shelf_unfolded, car)
	rows = app.shelf_rows(&s, "")
	names, depths := row_names(rows)
	testing.expectf(t, len(rows) == 3 && names[1] == "Wheel" && depths[1] == 1 && names[2] == "Lamp" && depths[2] == 0,
		"Car opened: Wheel one level in under it, then Lamp, got %v %v", names, depths)
	testing.expect(t, rows[0].open && rows[1].kids && !rows[1].open, "Car open, Wheel folded")

	append(&app.shelf_unfolded, wheel)
	rows = app.shelf_rows(&s, "")
	names, depths = row_names(rows)
	testing.expectf(t, len(rows) == 4 && names[2] == "Hub" && depths[2] == 2, "Wheel opened: Hub two levels in, got %v %v", names, depths)

	// Folding a parent hides everything under it, but remembers what was open below.
	clear(&app.shelf_unfolded)
	append(&app.shelf_unfolded, wheel)
	testing.expect(t, len(app.shelf_rows(&s, "")) == 2, "with Car folded, Wheel's being open shows nothing")
}

@(test)
shelf_find_opens_the_way_to_its_matches :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	_, _, hub, _ := tree_scene(&s)
	clear(&app.shelf_unfolded)
	defer { delete(app.shelf_unfolded); app.shelf_unfolded = nil }

	rows := app.shelf_rows(&s, "hu")
	names, depths := row_names(rows)
	testing.expectf(t, len(rows) == 3 && names[0] == "Car" && names[1] == "Wheel" && names[2] == "Hub" && depths[2] == 2,
		"finding Hub shows it under Car and Wheel, got %v %v", names, depths)
	testing.expect(t, rows[0].open && rows[1].open && rows[2].node.id == hub, "its parents are shown opened")
	testing.expect(t, len(app.shelf_unfolded) == 0, "and the folds themselves are left as they were")
	testing.expect(t, len(app.shelf_rows(&s, "")) == 2, "so clearing Find gives the folded tree back")

	rows = app.shelf_rows(&s, "LAMP")
	testing.expect(t, len(rows) == 1 && rows[0].node.name == "Lamp" && !rows[0].kids, "a top-level match stands alone")
	testing.expect(t, len(app.shelf_rows(&s, "nothing")) == 0, "no match, no rows")

	// A removed thing is never found, and its children are not shown under it.
	scene.find_node(&s, hub).hidden = true
	testing.expect(t, len(app.shelf_rows(&s, "hub")) == 0, "a removed Hub is not found")
}

@(test)
shelf_rows_mark_things_that_move :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	_, _, _, _ = tree_scene(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}})
	still := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	keyed := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	framed := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	append(&scene.find_mesh(&s, keyed).keys, scene.Bone_Key{bone = 0, frame = 4})
	fm := scene.find_mesh(&s, framed)
	append(&fm.frames, make([dynamic]scene.Vec3))
	scene.add_node(&s, "Still", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = still})), {}, mat)
	scene.add_node(&s, "Keyed", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = keyed})), {}, mat)
	scene.add_node(&s, "Framed", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = framed})), {}, mat)

	for r in app.shelf_rows(&s, "") {
		want := r.node.name == "Keyed" || r.node.name == "Framed"
		testing.expectf(t, r.animated == want, "%s marked moving: %v", r.node.name, r.animated)
	}
}
