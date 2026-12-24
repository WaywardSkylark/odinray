// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import app "src:."
import "core:math"
import "core:sync"
import "core:testing"
import "src:games/quake3"
import "src:scene"
import "src:ui"

// A box from (0,0,0) to (1,1,1), every face looking out.
@(private = "file")
made_box :: proc() -> (m: scene.Mesh) {
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{0, 1, 0}, scene.Vec3{0, 0, 1}, scene.Vec3{1, 0, 1}, scene.Vec3{1, 1, 1}, scene.Vec3{0, 1, 1})
	for f in ([6][4]u32{{0, 3, 2, 1}, {4, 5, 6, 7}, {0, 1, 5, 4}, {3, 7, 6, 2}, {0, 4, 7, 3}, {1, 2, 6, 5}}) {
		f := f
		_ = scene.mesh_add_face(&m, f[:])
	}
	return
}

// Exactly these numbers of problems, in Mesh_Problem's order, and no others.
@(private = "file")
expect_problems :: proc(t: ^testing.T, m: ^scene.Mesh, what: string, want: [scene.Mesh_Problem]int = {}, loc := #caller_location) {
	for list, p in scene.mesh_check(m) do testing.expectf(t, len(list) == want[p], "%s: %v is %d, want %d", what, p, len(list), want[p], loc = loc)
}

@(private = "file")
expect_fixed :: proc(t: ^testing.T, m: ^scene.Mesh, problem: scene.Mesh_Problem, faces, points: int, loc := #caller_location) {
	testing.expectf(t, scene.mesh_fix(m, problem), "%v is mended", problem, loc = loc)
	expect_problems(t, m, "after the fix", loc = loc)
	testing.expectf(t, len(m.faces) == faces && len(m.positions) == points, "%v leaves %d faces and %d points", problem, len(m.faces), len(m.positions), loc = loc)
}

@(test)
a_sound_mesh_has_no_problems :: proc(t: ^testing.T) {
	box := made_box()
	defer scene.mesh_destroy(&box)
	expect_problems(t, &box, "a box")
	for shape in ([4]scene.Shape{scene.Sphere{radius = 1}, scene.Cylinder{radius = 1, height = 2}, scene.Cone{radius = 1, height = 2}, scene.Torus{major = 1, minor = 0.3}}) {
		m, ok := scene.mesh_from_shape(shape)
		defer scene.mesh_destroy(&m)
		testing.expect(t, ok, "the shape has a mesh")
		expect_problems(t, &m, "a plain shape")
	}
	// A sheet is open on purpose, and a room looks inwards on purpose.
	sheet: scene.Mesh
	defer scene.mesh_destroy(&sheet)
	for y in 0 ..= 4 do for x in 0 ..= 4 do append(&sheet.positions, scene.Vec3{f32(x), 0.3 * math.sin(f32(x)), f32(y)})
	for y in u32(0) ..< 4 do for x in u32(0) ..< 4 {
		a := y * 5 + x
		_ = scene.mesh_add_face(&sheet, {a, a + 5, a + 6, a + 1})
	}
	expect_problems(t, &sheet, "a sheet")
	for fi in 0 ..< len(box.faces) do _ = scene.mesh_flip_face(&box, fi)
	expect_problems(t, &box, "a room")
}

@(test)
broken_faces_are_found_and_taken_out :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	first := u32(len(m.corners))
	append(&m.corners, scene.Mesh_Corner{vertex = 0}, scene.Mesh_Corner{vertex = 1}, scene.Mesh_Corner{vertex = 99})
	append(&m.faces, scene.Mesh_Face{first = first, count = 3}, scene.Mesh_Face{first = first + 1, count = 9}, scene.Mesh_Face{first = 0, count = 2})
	expect_problems(t, &m, "three broken faces", {.Bad_Index = 3, .Not_A_Number = 0, .Doubled = 0, .Flat = 0, .Wrong_Way = 0, .Crowded_Edge = 0, .Hole = 0})
	expect_fixed(t, &m, .Bad_Index, 6, 8)
}

@(test)
points_that_are_no_number_go_between_their_neighbours :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	frame: [dynamic]scene.Vec3
	append(&frame, ..m.positions[:])
	frame[2].x = math.inf_f32(1)
	append(&m.frames, frame)
	m.positions[6].y = math.nan_f32()
	m.corners[0].uv.x = math.nan_f32()   // point 0
	expect_problems(t, &m, "two places and a picture place", #partial {.Not_A_Number = 3})
	expect_fixed(t, &m, .Not_A_Number, 6, 8)
	want := (m.positions[5] + m.positions[2] + m.positions[7]) / 3
	testing.expectf(t, abs(m.positions[6].y - want.y) < 1e-5, "it sits between its neighbours, got %v", m.positions[6])
}

@(test)
doubled_points_are_found_and_joined :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	// The top face on points of its own, as an import split at a seam leaves it: no hole, only doubles.
	for k in 0 ..< 4 {
		c := &m.corners[m.faces[1].first + u32(k)]
		append(&m.positions, m.positions[c.vertex])
		c.vertex = u32(len(m.positions) - 1)
	}
	expect_problems(t, &m, "a split seam", #partial {.Doubled = 8})
	expect_fixed(t, &m, .Doubled, 6, 8)
}

@(test)
faces_without_area_go_and_leave_no_crack :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	// A point halfway along the edge 4-5, in one of its two faces only, and a sliver between.
	append(&m.positions, scene.Vec3{0.5, 0, 1})
	resize(&m.corners, 0)
	resize(&m.faces, 0)
	for f in ([5][4]u32{{0, 3, 2, 1}, {0, 1, 5, 4}, {3, 7, 6, 2}, {0, 4, 7, 3}, {1, 2, 6, 5}}) {
		f := f
		_ = scene.mesh_add_face(&m, f[:])
	}
	_ = scene.mesh_add_face(&m, {4, 8, 5, 6, 7})
	_ = scene.mesh_add_face(&m, {4, 5, 8})
	expect_problems(t, &m, "a sliver", #partial {.Flat = 1})
	expect_fixed(t, &m, .Flat, 6, 9)
	// One whose corners share a place.
	_ = scene.mesh_add_face(&m, {0, 1, 1})
	expect_problems(t, &m, "a face folded to a line", #partial {.Flat = 1})
	expect_fixed(t, &m, .Flat, 6, 9)
}

@(test)
faces_turned_against_the_rest_are_turned_back :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	_ = scene.mesh_flip_face(&m, 1)
	_ = scene.mesh_flip_face(&m, 4)
	expect_problems(t, &m, "two turned faces", #partial {.Wrong_Way = 2})
	expect_fixed(t, &m, .Wrong_Way, 6, 8)
	testing.expect(t, scene.mesh_face_normal(m, 1).z > 0.99 && scene.mesh_face_normal(m, 4).x < -0.99, "they look out again")
	// Half and half: the ones looking in are the wrong ones.
	for fi in 0 ..< 3 do _ = scene.mesh_flip_face(&m, fi)
	expect_problems(t, &m, "half turned", #partial {.Wrong_Way = 3})
	expect_fixed(t, &m, .Wrong_Way, 6, 8)
	testing.expect(t, scene.mesh_face_normal(m, 1).z > 0.99 && scene.mesh_face_normal(m, 5).x > 0.99, "outwards, not inwards")
}

@(test)
an_edge_with_three_faces_is_found_and_left :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, -1, 2}, scene.Vec3{1, -1, 2})
	_ = scene.mesh_add_face(&m, {4, 8, 9, 5})
	found := scene.mesh_check(&m)
	testing.expectf(t, len(found[.Crowded_Edge]) == 1, "one edge, got %d", len(found[.Crowded_Edge]))
	testing.expect(t, !scene.mesh_fix(&m, .Crowded_Edge) && len(m.faces) == 7, "nothing is guessed")
	_ = scene.mesh_delete_faces(&m, {6})
	expect_problems(t, &m, "the extra face deleted")
}

@(test)
holes_are_found_and_filled :: proc(t: ^testing.T) {
	m := made_box()
	defer scene.mesh_destroy(&m)
	_ = scene.mesh_delete_faces(&m, {3})
	expect_problems(t, &m, "a box without its lid", #partial {.Hole = 4})
	expect_fixed(t, &m, .Hole, 6, 8)
	testing.expect(t, scene.mesh_face_normal(m, 5).y > 0.99, "the lid looks out")
	// Two holes, in a mesh split into a face of its own points each.
	_ = scene.mesh_delete_faces(&m, {0, 1})
	split: scene.Mesh
	defer scene.mesh_destroy(&split)
	for f in m.faces {
		at := u32(len(split.positions))
		for c in m.corners[f.first:][:f.count] do append(&split.positions, m.positions[c.vertex])
		_ = scene.mesh_add_face(&split, {at, at + 1, at + 2, at + 3})
	}
	expect_problems(t, &split, "a split tube", #partial {.Doubled = 16, .Hole = 8})
	expect_fixed(t, &split, .Hole, 6, 8)
}

@(test)
fix_all_is_one_undo_step_and_an_export_waits_for_an_answer :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	app.check_box, app.check_left, app.check_passed = {}, {}, {}
	defer app.check_box, app.check_left, app.check_passed = {}, {}, {}
	defer app.edit_message = ""
	s := scene.default_scene()
	defer scene.destroy(&s)
	history: scene.History
	defer scene.history_destroy(&history)
	m := made_box()
	_ = scene.mesh_delete_faces(&m, {3})
	_ = scene.mesh_flip_face(&m, 0)
	mesh := scene.add_mesh(&s, m)
	node := scene.add_node(&s, "Crate", scene.Shape(scene.Mesh_Ref{mesh = mesh}), {0, 0, 0}, 0)

	testing.expect(t, app.export_held(&s, .Model_OBJ, node) && app.check_box.open && app.check_box.exporting, "a broken model's export waits")
	app.check_fix(&s, &history, mesh, ~scene.Mesh_Problems{})
	expect_problems(t, scene.find_mesh(&s, mesh), "after Fix all")
	testing.expect(t, !app.export_held(&s, .Model_OBJ, node), "a sound one goes straight out")
	testing.expect(t, history.at == 1 && scene.undo(&s, &history), "one step")
	back := scene.find_mesh(&s, mesh)
	expect_problems(t, back, "after undo", #partial {.Wrong_Way = 1, .Hole = 4})
	testing.expect(t, len(back.faces) == 5, "the lid is off again")

	app.check_left_for(mesh, add = true).problems = {.Wrong_Way, .Hole}
	testing.expect(t, !app.export_held(&s, .Model_OBJ, node), "what was left on purpose stops nothing")

	// The box fits the smallest window, all its rows and every word.
	app.check_box.rows = len(scene.Mesh_Problem) + 1   // and parts too big for the game
	r := app.check_box_rect(640, 360)
	v := app.view_area(640, 360)
	testing.expectf(t, r.x + r.w <= v.x + v.w && r.y + r.h <= v.y + v.h, "the box %v fits the picture %v", r, v)
	for over in ([?]quake3.Player_Over{{99, .Head, 99999, 99999, true}, {99, .Head, 1500, 1500, true}, {1, .Legs, 99999, 99999, false}}) {
		what, about := app.check_over_text(over)
		testing.expectf(t, ui.text_width(what) <= r.w - 84 && ui.text_width(about) <= r.w - 12, "%q and %q fit", what, about)
	}
	one, many, why := app.CHECK_ONE, app.CHECK_MANY, app.CHECK_WHY
	for p in scene.Mesh_Problem {
		testing.expectf(t, ui.text_width(why[p]) <= r.w - 12, "%v: why fits (%d in %d)", p, ui.text_width(why[p]), r.w - 12)
		testing.expectf(t, ui.text_width(many[p]) + ui.text_width("999 ") <= r.w - 134 && ui.text_width(one[p]) <= r.w - 134, "%v: what fits (%d in %d)", p, ui.text_width(many[p]), r.w - 134)
	}
}
