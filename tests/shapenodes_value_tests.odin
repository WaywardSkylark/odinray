// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:math"
import "core:strings"
import "core:os"
import "src:shapenodes"

shape_test_tri_value :: proc() -> shapenodes.Value {
	pts := make([]shapenodes.Point3, 3)
	pts[0] = shapenodes.Point3{0, 0, 0}
	pts[1] = shapenodes.Point3{1, 0, 0}
	pts[2] = shapenodes.Point3{0, 1, 0}
	faces := make([]shapenodes.Face, 1)
	faces[0] = shapenodes.Face{count = 3, corner = {0, 1, 2, 0}}
	return shapenodes.value_shape_take(pts, faces)
}

shape_test_empty_valid :: proc() -> shapenodes.Shape {
	return shapenodes.Shape{points = shape_test_empty_points(), faces = shape_test_empty_faces()}
}

@(test)
shapenodes_shape_value_basics_and_type_checks :: proc(t: ^testing.T) {

	testing.expect_value(t, shapenodes.type_label(.Shape), "shape")
	testing.expect_value(t, shapenodes.type_label(.Any), "anything")

	v := shape_test_tri_value()
	defer shapenodes.value_destroy(&v)
	testing.expect_value(t, v.kind, shapenodes.Value_Kind.Shape)
	testing.expect_value(t, shapenodes.describe_value(v), "a shape")
	testing.expect(t, shapenodes.value_matches_type(v, .Shape), "valid shape matches .Shape")
	testing.expect(t, shapenodes.value_matches_type(v, .Any), "valid shape matches .Any")
	testing.expect(t, !shapenodes.value_matches_type(v, .Number), "shape is not a number")
	testing.expect(t, shapenodes.is_valid_shape(v.shape), "triangle shape is valid")

	// Clone is independent of the original.
	clone := shapenodes.value_clone(v)
	defer shapenodes.value_destroy(&clone)
	testing.expect(t, clone.kind == .Shape, "clone kind shape")
	testing.expect(t, shapenodes.values_equal(v, clone), "clone equals original")
	clone.shape.points[0].x = 99
	testing.expect(t, !shapenodes.values_equal(v, clone), "changed clone differs")
	testing.expect_value(t, v.shape.points[0].x, 0.0)
	testing.expect_value(t, clone.shape.points[0].x, 99.0)
	// Changing faces also breaks equality.
	clone.shape.points[0].x = 0
	clone.shape.faces[0].corner[0] = 1
	testing.expect(t, !shapenodes.values_equal(v, clone), "changed face differs")
	clone.shape.faces[0].corner[0] = 0
	testing.expect(t, shapenodes.values_equal(v, clone), "restored clone equals original")
	testing.expect(t, !shapenodes.values_equal(v, shapenodes.value_number(0)), "shape differs from number")
	testing.expect(t, !shapenodes.values_equal(shapenodes.value_number(0), v), "number differs from shape")

	// Empty but allocated shape slices are valid (Repeat 0 produces one).
	empty := shape_test_empty_valid()
	defer shapenodes.shape_destroy(&empty)
	testing.expect(t, shapenodes.is_valid_shape(empty), "empty allocated shape is valid")
	testing.expect(t, shapenodes.value_matches_type(shapenodes.value_shape_take(empty.points, empty.faces), .Shape), "empty shape matches .Shape")
	empty_val := shapenodes.value_shape_take(shape_test_empty_points(), shape_test_empty_faces())
	testing.expect_value(t, shapenodes.describe_value(empty_val), "a shape")
	shapenodes.value_destroy(&empty_val)

	// Invalid shapes are rejected.
	//
	// Nil slices.
	testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{}), "nil slices invalid")
	testing.expect(t, !shapenodes.value_matches_type(shapenodes.Value{kind = .Shape}, .Shape), "nil shape value does not match .Shape")
	testing.expect_value(t, shapenodes.describe_value(shapenodes.Value{kind = .Shape}), "something else")
	pts_ok := make([]shapenodes.Point3, 3)
	pts_ok[0] = shapenodes.Point3{0, 0, 0}
	pts_ok[1] = shapenodes.Point3{1, 0, 0}
	pts_ok[2] = shapenodes.Point3{0, 1, 0}
	defer delete(pts_ok)
	testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = pts_ok, faces = nil}), "nil faces invalid")
	faces_ok := make([]shapenodes.Face, 1)
	faces_ok[0] = shapenodes.Face{count = 3, corner = {0, 1, 2, 0}}
	defer delete(faces_ok)
	testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = nil, faces = faces_ok}), "nil points invalid")

	// Face count not 3 or 4.
	for bad_count in ([3]int{0, 2, 5}) {
		faces := make([]shapenodes.Face, 1)
		defer delete(faces)
		faces[0] = shapenodes.Face{count = bad_count, corner = {0, 1, 2, 0}}
		testing.expectf(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = pts_ok, faces = faces}), "face count %d invalid", bad_count)
	}

	// Corner out of range.
	for bad_corner in ([2]int{-1, 3}) {
		faces := make([]shapenodes.Face, 1)
		defer delete(faces)
		faces[0] = shapenodes.Face{count = 3, corner = {0, 1, bad_corner, 0}}
		testing.expectf(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = pts_ok, faces = faces}), "corner %d invalid", bad_corner)
		testing.expect(t, !shapenodes.value_matches_type(shapenodes.Value{kind = .Shape, shape = shapenodes.Shape{points = pts_ok, faces = faces}}, .Shape),
			"out of range shape value does not match .Shape")
	}

	// Non-finite points.
	bad_pts := make([]shapenodes.Point3, 3)
	defer delete(bad_pts)
	bad_pts[0] = shapenodes.Point3{0, 0, 0}
	bad_pts[1] = shapenodes.Point3{1, 0, 0}
	bad_pts[2] = shapenodes.Point3{0, 1, 0}
	bad_pts[1].x = math.nan_f64()
	testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = bad_pts, faces = faces_ok}), "NaN point invalid")
	bad_pts[1].x = 1
	bad_pts[2].y = math.inf_f64(1)
	testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = bad_pts, faces = faces_ok}), "infinite point invalid")
	for bad in ([]f64{math.nan_f64(), math.inf_f64(1)}) {
		faces_ok[0].uv[2].y = bad
		testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = pts_ok, faces = faces_ok}), "texture coordinate that is not finite invalid")
	}
	faces_ok[0].uv[2].y = 0

	// More than SHAPE_MAX_POINTS points.
	too_many := make([]shapenodes.Point3, shapenodes.SHAPE_MAX_POINTS + 1)
	defer delete(too_many)
	testing.expect(t, !shapenodes.is_valid_shape(shapenodes.Shape{points = too_many, faces = faces_ok}), "over point limit invalid")
	at_limit := make([]shapenodes.Point3, shapenodes.SHAPE_MAX_POINTS)
	defer delete(at_limit)
	empty_faces := shape_test_empty_faces()
	defer delete(empty_faces)
	testing.expect(t, shapenodes.is_valid_shape(shapenodes.Shape{points = at_limit, faces = empty_faces}), "at point limit valid")
}

@(test)
shapenodes_shape_value_if_output_and_engine_cache :: proc(t: ^testing.T) {

	box := shape_compute_ok(t, "box", []TParam{pnum("width", 2), pnum("height", 2), pnum("depth", 2)})
	defer shapenodes.shape_destroy(&box)
	ball := shape_compute_ok(t, "ball", []TParam{pnum("radius", 1), pnum("detail", 3)})
	defer shapenodes.shape_destroy(&ball)

	// If passes shapes through and clones them.
	for cond in ([2]bool{true, false}) {
		v, ok, err := compute_node(t, "if", []shapenodes.Value{shapenodes.value_boolean(cond), shapenodes.value_shape_take(box.points, box.faces), shapenodes.value_shape_take(ball.points, ball.faces)})
		testing.expectf(t, ok, "if shape compute: %s", shapenodes.err_text(&err))
		if ok {
			testing.expect(t, v.kind == .Shape, "if returns shape")
			want := cond ? box : ball
			testing.expect(t, shapenodes.is_valid_shape(v.shape), "if shape valid")
			// values_equal takes Values; compare through a temporary borrowed value.
			want_val := shapenodes.value_shape_take(want.points, want.faces)
			testing.expectf(t, shapenodes.values_equal(v, want_val), "if(%v) selects the right shape", cond)
			shapenodes.value_destroy(&v)
		} else {
			shapenodes.value_destroy(&v)
		}
	}

	// Output passes shapes through.
	box_borrowed := shapenodes.value_shape_take(box.points, box.faces)
	in_val := shapenodes.value_clone(box_borrowed)
	out, ok, err := compute_node(t, "output", []shapenodes.Value{in_val})
	testing.expectf(t, ok, "output shape compute: %s", shapenodes.err_text(&err))
	if ok {
		testing.expect(t, out.kind == .Shape, "output returns shape")
		testing.expect(t, shapenodes.values_equal(out, box_borrowed), "output equals input shape")
		testing.expect(t, out.shape.points != nil && out.shape.faces != nil, "output shape owns slices")
		shapenodes.value_destroy(&in_val)
		testing.expect(t, shapenodes.is_valid_shape(out.shape), "output survives destroying its input copy")
		testing.expect(t, shapenodes.values_equal(out, box_borrowed), "output remains equal after input is freed")
		shapenodes.value_destroy(&out)
	} else {
		shapenodes.value_destroy(&in_val)
		shapenodes.value_destroy(&out)
	}

	// Engine cache stores, reuses and recomputes shape values.
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	shape_graph_add(t, &g, "box", "box1")
	shape_graph_add(t, &g, "number", "width1")
	shape_graph_add(t, &g, "move", "move1")
	shape_graph_add(t, &g, "output", "out1")
	g_set_num(t, &g, "width1", "value", 2)
	_ = g_connect_ok(t, &g, "width1", "value", "box1", "width")
	_ = g_connect_ok(t, &g, "box1", "shape", "move1", "shape")
	_ = g_connect_ok(t, &g, "move1", "shape", "out1", "value")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r0 := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, r0.ok, "shape engine run t0: %s", r0.error)
	testing.expect(t, shape_contains_string(r0.computed, "box1") && shape_contains_string(r0.computed, "move1") && shape_contains_string(r0.computed, "out1"),
		"first engine run computes all shape nodes")
	out_val, has_out := shapenodes.engine_value(&e, "out1")
	testing.expect(t, has_out && out_val.kind == .Shape, "engine output is a shape")
	first_volume: f64 = 0
	if has_out && out_val.kind == .Shape {
		first_volume = shape_signed_volume(out_val.shape)
	}
	testing.expect(t, math.abs(first_volume - 2.0) < 1e-9, "box width 2, height 1, depth 1 has volume 2")

	r1 := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, r1.ok, "shape engine cached run: %s", r1.error)
	testing.expect_value(t, len(r1.computed), 0)
	testing.expect(t, shape_contains_string(r1.order, "move1"), "cache still holds shape node in order")

	// Change the box width number: box and downstream move/output recompute.
	g_set_num(t, &g, "width1", "value", 4)
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, r2.ok, "shape engine recompute: %s", r2.error)
	testing.expect(t, shape_contains_string(r2.computed, "box1") && shape_contains_string(r2.computed, "move1") && shape_contains_string(r2.computed, "out1"),
		"param change recomputes box, move and output")
	out2, has2 := shapenodes.engine_value(&e, "out1")
	if testing.expect(t, has2 && out2.kind == .Shape, "output remains a shape after recompute") {
		testing.expectf(t, math.abs(shape_signed_volume(out2.shape) - 4.0) < 1e-9, "recomputed width 4 volume is 4")
	}

	// Removing a node frees its cached shape and downstream errors.
	testing.expect(t, shapenodes.graph_remove_node(&g, "box1"), "remove box node")
	r3 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r3.ok, "missing shape input errors")
	_, still_cached := e.cache["box1"]
	testing.expect(t, !still_cached, "removed node cache entry freed")
	_, has3 := shapenodes.engine_value(&e, "out1")
	testing.expect(t, !has3, "output has no shape value after input removal")
}

shape_contains_string :: proc(xs: []string, needle: string) -> bool {
	for x in xs {
		if x == needle do return true
	}
	return false
}
