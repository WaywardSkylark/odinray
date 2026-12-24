// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:math"
import "src:shapenodes"

shape_expect_counts :: proc(t: ^testing.T, s: shapenodes.Shape, want_points, want_faces: int, label: string) {
	testing.expectf(t, len(s.points) == want_points, "%s point count: got %d want %d", label, len(s.points), want_points)
	testing.expectf(t, len(s.faces) == want_faces, "%s face count: got %d want %d", label, len(s.faces), want_faces)
	testing.expectf(t, shapenodes.is_valid_shape(s), "%s is a valid shape", label)
	testing.expectf(t, shape_all_finite(s), "%s points are finite", label)
}

@(test)
shapenodes_shapes_registry_nodes :: proc(t: ^testing.T) {

	new_kinds := []string{"box", "ball", "tube", "grid", "move", "repeat", "join", "bendFormula"}
	titles := []string{"Box", "Ball", "Tube", "Grid", "Move", "Repeat", "Join", "Bend by formula"}
	for kind, i in new_kinds {
		entry := shapenodes.get_node_type(kind)
		testing.expectf(t, entry != nil, "shape kind %q exists", kind)
		if entry == nil do continue
		testing.expect_value(t, entry.title, titles[i])
		testing.expect_value(t, entry.category, "Shapes")
		testing.expectf(t, len(entry.description) > 0, "%s has a description", kind)
		testing.expectf(t, len(entry.outputs) == 1 && entry.outputs[0].type == .Shape,
			"%s has one output of type Shape", kind)
		testing.expectf(t, entry.compute != nil, "%s has compute", kind)

		num_inputs := 0
		shape_inputs := 0
		for port in entry.inputs {
			testing.expectf(t, len(port.name) > 0, "%s input has a name", kind)
			testing.expectf(t, len(port.label) > 0, "%s.%s input has a label", kind, port.name)
			switch port.type {
			case .Number:
				num_inputs += 1
				testing.expectf(t, port.has_default, "%s.%s numeric control is an input with a default", kind, port.name)
				testing.expectf(t, port.default.kind == .Number && finite_f64(port.default.number),
					"%s.%s numeric default is a finite number", kind, port.name)
			case .Shape:
				shape_inputs += 1
			case .Boolean, .Any:
				testing.expectf(t, false, "%s.%s unexpected input type %v", kind, port.name, port.type)
			}
		}
		if kind != "join" && kind != "bendFormula" {
			testing.expectf(t, num_inputs >= 1, "%s has numeric input ports", kind)
		}
		switch kind {
		case "box":
			testing.expectf(t, num_inputs == 3 && shape_inputs == 0, "box has 3 numeric inputs and no shape input")
			testing.expect_value(t, len(entry.params), 0)
		case "ball":
			testing.expectf(t, num_inputs == 2 && shape_inputs == 0, "ball has 2 numeric inputs and no shape input")
			testing.expect_value(t, len(entry.params), 0)
		case "tube":
			testing.expectf(t, num_inputs == 4 && shape_inputs == 0, "tube has 4 numeric inputs and no shape input")
			testing.expect_value(t, len(entry.params), 0)
		case "grid":
			testing.expectf(t, num_inputs == 4 && shape_inputs == 0, "grid has 4 numeric inputs and no shape input")
			testing.expect_value(t, len(entry.params), 0)
		case "move":
			testing.expectf(t, num_inputs == 9 && shape_inputs == 1, "move has 9 numeric inputs and one shape input")
			testing.expect_value(t, len(entry.params), 0)
		case "repeat":
			testing.expectf(t, num_inputs == 8 && shape_inputs == 1, "repeat has 8 numeric inputs and one shape input")
			testing.expect_value(t, len(entry.params), 0)
		case "join":
			testing.expectf(t, num_inputs == 0 && shape_inputs == 2, "join has 2 shape inputs and no numeric inputs")
			testing.expect_value(t, len(entry.params), 0)
		case "bendFormula":
			testing.expectf(t, num_inputs == 0 && shape_inputs == 1, "bendFormula has one shape input and no numeric inputs")
			testing.expectf(t, len(entry.params) == 1 && entry.params[0].kind == .Formula, "bendFormula has one formula param")
			testing.expect_value(t, entry.params[0].name, "formula")
			testing.expectf(t, len(entry.params[0].default_text) > 0, "bend formula default nonempty")
		}
	}

	bend := shapenodes.get_node_type("bendFormula")
	testing.expect(t, bend != nil && bend.time_dependent != nil, "bendFormula has a time dependence predicate")
	bend_node, _ := make_test_node("bendFormula")
	defer delete(bend_node.params)
	testing.expect(t, !shapenodes.is_time_dependent(bend, &bend_node), "bend default formula without t is static")
	test_node_set_text(&bend_node, "formula", "[x + t, y, z]")
	testing.expect(t, shapenodes.is_time_dependent(bend, &bend_node), "bend formula using t is time dependent")
	test_node_set_text(&bend_node, "formula", "[x + cos(t), y, z]")
	testing.expect(t, shapenodes.is_time_dependent(bend, &bend_node), "bend formula using cos(t) is time dependent")
	test_node_set_text(&bend_node, "formula", "[x * 2, y, z]")
	testing.expect(t, !shapenodes.is_time_dependent(bend, &bend_node), "bend formula without t is static")
	test_node_set_text(&bend_node, "formula", "[theta + tan(x), y, z]")
	testing.expect(t, !shapenodes.is_time_dependent(bend, &bend_node), "bend theta/tan names do not count as t")
	test_node_set_text(&bend_node, "formula", "[x + t, y")
	testing.expect(t, !shapenodes.is_time_dependent(bend, &bend_node), "broken bend formula is static")

	for kind in new_kinds {
		if kind == "bendFormula" do continue
		entry := shapenodes.get_node_type(kind)
		n, _ := make_test_node(kind)
		defer delete(n.params)
		testing.expectf(t, !shapenodes.is_time_dependent(entry, &n), "%s is not time dependent", kind)
	}
}

@(test)
shapenodes_shapes_point_face_counts :: proc(t: ^testing.T) {

	// Box 8 points, 6 faces.
	box := shape_compute_ok(t, "box", []TParam{pnum("width", 2), pnum("height", 4), pnum("depth", 6)})
	defer shapenodes.shape_destroy(&box)
	shape_expect_counts(t, box, 8, 6, "box")
	min_x, max_x := f64(1e30), f64(-1e30)
	for p in box.points {
		if p.x < min_x do min_x = p.x
		if p.x > max_x do max_x = p.x
	}
	expect_f64_close(t, min_x, -1, 1e-12, "box min x")
	expect_f64_close(t, max_x, 1, 1e-12, "box max x")

	// Ball: points detail*(detail-1)+2, faces detail*detail.
	for detail in ([4]int{3, 4, 5, 12}) {
		ball := shape_compute_ok(t, "ball", []TParam{pnum("radius", 1), pnum("detail", f64(detail))})
		shape_expect_counts(t, ball, detail*(detail-1)+2, detail*detail, "ball")
		shapenodes.shape_destroy(&ball)
	}

	// Tube cylinder: 2*sides+2 points and 3*sides faces.
	for sides in ([3]int{3, 5, 12}) {
		cyl := shape_compute_ok(t, "tube", []TParam{
			pnum("bottom_radius", 2), pnum("top_radius", 1), pnum("height", 3), pnum("sides", f64(sides)),
		})
		shape_expect_counts(t, cyl, 2*sides+2, 3*sides, "tube cylinder")
		shapenodes.shape_destroy(&cyl)
	}

	// Cone with a top radius of 0: sides+2 points and 2*sides faces.
	for sides in ([3]int{3, 5, 7}) {
		cone_top := shape_compute_ok(t, "tube", []TParam{
			pnum("bottom_radius", 1), pnum("top_radius", 0), pnum("height", 2), pnum("sides", f64(sides)),
		})
		shape_expect_counts(t, cone_top, sides+2, 2*sides, "cone top radius zero")
		shapenodes.shape_destroy(&cone_top)

		cone_bottom := shape_compute_ok(t, "tube", []TParam{
			pnum("bottom_radius", 0), pnum("top_radius", 2), pnum("height", 2), pnum("sides", f64(sides)),
		})
		shape_expect_counts(t, cone_bottom, sides+2, 2*sides, "cone bottom radius zero")
		shapenodes.shape_destroy(&cone_bottom)
	}

	// Grid (cols+1)*(rows+1) points and cols*rows faces; flat facing up.
	for dims in ([2][2]int{{3, 2}, {4, 4}}) {
		cols, rows := dims[0], dims[1]
		grid := shape_compute_ok(t, "grid", []TParam{
			pnum("width", 2), pnum("depth", 4), pnum("columns", f64(cols)), pnum("rows", f64(rows)),
		})
		shape_expect_counts(t, grid, (cols+1)*(rows+1), cols*rows, "grid")
		for p in grid.points {
			expect_f64_close(t, p.y, 0, 1e-12, "grid point y")
		}
		for f in grid.faces {
			testing.expect_value(t, f.count, 4)
			p0 := grid.points[f.corner[0]]
			p1 := grid.points[f.corner[1]]
			p2 := grid.points[f.corner[2]]
			n := shape_tri_normal(p0, p1, p2)
			testing.expectf(t, n.y > 0, "grid face normal points up: %v", n)
		}
		shapenodes.shape_destroy(&grid)
	}

	// Move and Bend keep the input counts.
	moved := shape_compute_ok(t, "move", []TParam{
		pnum("position_x", 3), pnum("position_y", -1), pnum("position_z", 2),
		pnum("turn_x", 20), pnum("turn_y", 40), pnum("turn_z", 10),
		pnum("size_x", 2), pnum("size_y", 0.5), pnum("size_z", 3),
	}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&moved)
	shape_expect_counts(t, moved, len(box.points), len(box.faces), "move")

	bent := shape_compute_ok(t, "bendFormula", []TParam{ptext("formula", "[x + y, y, z]")}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&bent)
	shape_expect_counts(t, bent, len(box.points), len(box.faces), "bendFormula")

	// Repeat multiplies counts.
	rep := shape_compute_ok(t, "repeat", []TParam{pnum("count", 4), pnum("add_x", 1)}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&rep)
	shape_expect_counts(t, rep, len(box.points)*4, len(box.faces)*4, "repeat")

	// Join sums counts and offsets the second shape's corners.
	grid_small := shape_compute_ok(t, "grid", []TParam{
		pnum("width", 2), pnum("depth", 2), pnum("columns", 2), pnum("rows", 2),
	})
	defer shapenodes.shape_destroy(&grid_small)
	joined := shape_compute_ok(t, "join", nil, []shapenodes.Shape{box, grid_small})
	defer shapenodes.shape_destroy(&joined)
	shape_expect_counts(t, joined, len(box.points)+len(grid_small.points), len(box.faces)+len(grid_small.faces), "join")
	for f, fi in joined.faces {
		if fi < len(box.faces) {
			testing.expect(t, shape_faces_equal([]shapenodes.Face{f}, box.faces[fi:fi+1]), "join copied first shape face unchanged")
		} else {
			for c in 0..<f.count {
				testing.expectf(t, f.corner[c] >= len(box.points), "join second shape corners offset into second shape")
			}
		}
	}
}

@(test)
shapenodes_shapes_closed_manifolds_and_outward_faces :: proc(t: ^testing.T) {

	// Box.
	box := shape_compute_ok(t, "box", []TParam{pnum("width", 2), pnum("height", 3), pnum("depth", 4)})
	defer shapenodes.shape_destroy(&box)
	shape_check_closed(t, box, "box")
	testing.expectf(t, shape_signed_volume(box) > 0, "box signed volume is positive: %v", shape_signed_volume(box))
	expect_f64_close(t, shape_signed_volume(box), 24, 1e-9, "box volume")
	testing.expect(t, shape_normals_outward(box, "box"), "box faces point outwards")

	// Ball: closed, unique poles, no duplicate point coordinates.
	for detail in ([3]int{3, 4, 12}) {
		ball := shape_compute_ok(t, "ball", []TParam{pnum("radius", 2), pnum("detail", f64(detail))})
		shape_check_closed(t, ball, "ball")
		testing.expectf(t, shape_signed_volume(ball) > 0, "ball signed volume is positive: %v", shape_signed_volume(ball))
		testing.expect(t, shape_normals_outward(ball, "ball"), "ball faces point outwards")

		min_y, max_y := f64(1e30), f64(-1e30)
		for p in ball.points {
			if p.y < min_y do min_y = p.y
			if p.y > max_y do max_y = p.y
		}
		max_count, min_count := 0, 0
		max_ok, min_ok := true, true
		for p in ball.points {
			if p.y == max_y {
				max_count += 1
				if p.x != 0 || p.z != 0 do max_ok = false
			}
			if p.y == min_y {
				min_count += 1
				if p.x != 0 || p.z != 0 do min_ok = false
			}
		}
		testing.expectf(t, max_count == 1, "ball detail %d has one max-y pole: %d", detail, max_count)
		testing.expectf(t, min_count == 1, "ball detail %d has one min-y pole: %d", detail, min_count)
		testing.expectf(t, max_ok && min_ok, "ball poles are at x=z=0")
		duplicates := 0
		for i in 0..<len(ball.points) {
			for j in i+1..<len(ball.points) {
				if ball.points[i] == ball.points[j] do duplicates += 1
			}
		}
		testing.expectf(t, duplicates == 0, "ball detail %d has no duplicate point coordinates: %d", detail, duplicates)
		shapenodes.shape_destroy(&ball)
	}

	// Tube cylinder.
	for sides in ([3]int{3, 5, 12}) {
		cyl := shape_compute_ok(t, "tube", []TParam{
			pnum("bottom_radius", 1), pnum("top_radius", 1), pnum("height", 2), pnum("sides", f64(sides)),
		})
		shape_check_closed(t, cyl, "tube cylinder")
		testing.expectf(t, shape_signed_volume(cyl) > 0, "cylinder signed volume positive: %v", shape_signed_volume(cyl))
		testing.expect(t, shape_normals_outward(cyl, "cylinder"), "cylinder faces point outwards")
		shapenodes.shape_destroy(&cyl)
	}

	// Tube cone (top radius zero) and bottom-radius-zero cone.
	for sides in ([3]int{3, 5, 7}) {
		cone_top := shape_compute_ok(t, "tube", []TParam{
			pnum("bottom_radius", 1), pnum("top_radius", 0), pnum("height", 2), pnum("sides", f64(sides)),
		})
		shape_check_closed(t, cone_top, "cone top zero")
		testing.expectf(t, shape_signed_volume(cone_top) > 0, "top cone signed volume positive: %v", shape_signed_volume(cone_top))
		testing.expect(t, shape_normals_outward(cone_top, "cone top zero"), "top cone faces point outwards")
		max_y := f64(-1e30)
		for p in cone_top.points {
			if p.y > max_y do max_y = p.y
		}
		tips := 0
		for p in cone_top.points {
			if p.y == max_y {
				tips += 1
				testing.expect(t, p.x == 0 && p.z == 0, "top cone tip is at x=z=0")
			}
		}
		testing.expectf(t, tips == 1, "top cone has exactly one tip point: %d", tips)
		shapenodes.shape_destroy(&cone_top)

		cone_bottom := shape_compute_ok(t, "tube", []TParam{
			pnum("bottom_radius", 0), pnum("top_radius", 1), pnum("height", 2), pnum("sides", f64(sides)),
		})
		shape_check_closed(t, cone_bottom, "cone bottom zero")
		testing.expectf(t, shape_signed_volume(cone_bottom) > 0, "bottom cone signed volume positive: %v", shape_signed_volume(cone_bottom))
		testing.expect(t, shape_normals_outward(cone_bottom, "cone bottom zero"), "bottom cone faces point outwards")
		min_y := f64(1e30)
		for p in cone_bottom.points {
			if p.y < min_y do min_y = p.y
		}
		tips_b := 0
		for p in cone_bottom.points {
			if p.y == min_y {
				tips_b += 1
				testing.expect(t, p.x == 0 && p.z == 0, "bottom cone tip is at x=z=0")
			}
		}
		testing.expectf(t, tips_b == 1, "bottom cone has exactly one tip point: %d", tips_b)
		shapenodes.shape_destroy(&cone_bottom)
	}
}

@(test)
shapenodes_shapes_move_negative_sizes_keep_faces_outwards :: proc(t: ^testing.T) {

	box := shape_compute_ok(t, "box", []TParam{pnum("width", 1), pnum("height", 1), pnum("depth", 1)})
	defer shapenodes.shape_destroy(&box)
	box_vol := shape_signed_volume(box)
	testing.expectf(t, box_vol > 0, "base box volume positive: %v", box_vol)

	// One negative axis reverses winding.
	neg_x := shape_compute_ok(t, "move", []TParam{pnum("size_x", -1)}, []shapenodes.Shape{box})
	shape_expect_counts(t, neg_x, len(box.points), len(box.faces), "move size_x=-1")
	testing.expectf(t, math.abs(shape_signed_volume(neg_x) - box_vol) < 1e-12, "size_x=-1 keeps positive volume: %v", shape_signed_volume(neg_x))
	testing.expect(t, shape_normals_outward(neg_x, "move size_x=-1"), "size_x=-1 faces outward")
	testing.expect(t, shape_faces_are_reversed(neg_x.faces, box.faces), "size_x=-1 reverses all face windings")
	expect_f64_close(t, neg_x.points[0].x, -box.points[0].x, 1e-12, "size_x=-1 mirrors x")
	expect_f64_close(t, neg_x.points[0].y, box.points[0].y, 1e-12, "size_x=-1 keeps y")
	shapenodes.shape_destroy(&neg_x)

	// All three negative: determinant negative, winding reversed, volume still positive.
	neg_all := shape_compute_ok(t, "move", []TParam{pnum("size_x", -1), pnum("size_y", -1), pnum("size_z", -1)}, []shapenodes.Shape{box})
	shape_expect_counts(t, neg_all, len(box.points), len(box.faces), "move all negative")
	testing.expectf(t, math.abs(shape_signed_volume(neg_all) - box_vol) < 1e-12, "all negative keeps positive volume: %v", shape_signed_volume(neg_all))
	testing.expect(t, shape_normals_outward(neg_all, "move all negative"), "all negative faces outward")
	testing.expect(t, shape_faces_are_reversed(neg_all.faces, box.faces), "all negative reverses face windings")
	shapenodes.shape_destroy(&neg_all)

	// Two negative axes: determinant positive, winding unchanged, volume positive.
	neg_two := shape_compute_ok(t, "move", []TParam{pnum("size_x", -1), pnum("size_y", -1), pnum("size_z", 1)}, []shapenodes.Shape{box})
	shape_expect_counts(t, neg_two, len(box.points), len(box.faces), "move two negative")
	testing.expectf(t, math.abs(shape_signed_volume(neg_two) - box_vol) < 1e-12, "two negative keeps positive volume: %v", shape_signed_volume(neg_two))
	testing.expect(t, shape_normals_outward(neg_two, "move two negative"), "two negative faces outward")
	testing.expect(t, shape_faces_equal(neg_two.faces, box.faces), "two negative keeps face windings")
	shapenodes.shape_destroy(&neg_two)

	// Same on a Ball, with one negative axis and with all three negative.
	ball := shape_compute_ok(t, "ball", []TParam{pnum("radius", 1), pnum("detail", 4)})
	defer shapenodes.shape_destroy(&ball)
	ball_vol := shape_signed_volume(ball)
	testing.expectf(t, ball_vol > 0, "base ball volume positive: %v", ball_vol)
	for scales in ([2][3]f64{{-1, 1, 1}, {-1, -1, -1}}) {
		ball_neg := shape_compute_ok(t, "move", []TParam{
			pnum("size_x", scales[0]), pnum("size_y", scales[1]), pnum("size_z", scales[2]),
		}, []shapenodes.Shape{ball})
		shape_expect_counts(t, ball_neg, len(ball.points), len(ball.faces), "ball negative size")
		testing.expectf(t, math.abs(shape_signed_volume(ball_neg) - ball_vol) < 1e-9,
			"ball negative size keeps positive volume: %v", shape_signed_volume(ball_neg))
		testing.expect(t, shape_normals_outward(ball_neg, "ball negative size"), "ball negative size faces outward")
		shape_check_closed(t, ball_neg, "ball negative size")
		shapenodes.shape_destroy(&ball_neg)
	}

	// Rotation and translation preserve volume and outward faces.
	moved := shape_compute_ok(t, "move", []TParam{
		pnum("position_x", 5), pnum("position_y", -2), pnum("position_z", 3),
		pnum("turn_x", 25), pnum("turn_y", 40), pnum("turn_z", 15),
	}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&moved)
	shape_check_closed(t, moved, "moved box")
	testing.expectf(t, math.abs(shape_signed_volume(moved) - box_vol) < 1e-9, "rotated box keeps volume: %v", shape_signed_volume(moved))
	testing.expect(t, shape_normals_outward(moved, "moved box"), "rotated box faces outward")
}

shape_faces_are_reversed :: proc(actual, original: []shapenodes.Face) -> bool {
	if len(actual) != len(original) do return false
	for f, i in actual {
		o := original[i]
		if f.count != o.count do return false
		for c in 0..<f.count {
			if f.corner[c] != o.corner[o.count - 1 - c] || f.uv[c] != o.uv[o.count - 1 - c] do return false
		}
	}
	return true
}
