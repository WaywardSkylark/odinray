// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:math"
import "core:strings"
import "core:time"
import "core:mem"
import "core:os"
import "core:fmt"
import "src:shapenodes"

SHAPE_ERROR_MAX_MS :: 1000.0

shape_expect_error_fast :: proc(
	t: ^testing.T, kind: string, overrides: []TParam, shape_inputs: []shapenodes.Shape,
	label, needle: string, also_must_contain := "",
) {
	node, entry := make_test_node(kind)
	defer delete(node.params)
	if entry == nil {
		testing.expectf(t, false, "unknown shape node kind %q", kind)
		return
	}
	eff, _ := shape_defaults(kind)
	defer delete(eff)
	if len(shape_inputs) > 0 {
		si := 0
		for port, i in entry.inputs {
			if port.type == .Shape && si < len(shape_inputs) {
				eff[i] = shapenodes.value_shape_take(shape_inputs[si].points, shape_inputs[si].faces)
				si += 1
			}
		}
	}
	for p in overrides {
		if p.is_text {
			test_node_set_text(&node, p.name, p.text)
		} else {
			test_node_set_number(&node, p.name, p.num)
			for port, i in entry.inputs {
				if port.name == p.name do eff[i] = shapenodes.value_number(p.num)
			}
		}
	}
	err: shapenodes.Error
	sw := time.Stopwatch{}
	time.stopwatch_start(&sw)
	v, cok := entry.compute(eff[:], &node, shapenodes.Compute_Context{time = 0}, &err)
	ms := time.duration_milliseconds(time.stopwatch_duration(sw))
	if cok do shapenodes.value_destroy(&v)
	msg := shapenodes.err_text(&err)
	testing.expectf(t, !cok, "%s should fail (%s)", label, label)
	testing.expectf(t, len(msg) > 0, "%s has a plain error message", label)
	testing.expectf(t, strings.contains(msg, needle), "%s error %q should contain %q", label, msg, needle)
	if len(also_must_contain) > 0 {
		testing.expectf(t, strings.contains(msg, also_must_contain), "%s error %q should also contain %q", label, msg, also_must_contain)
	}
	testing.expectf(t, !strings.contains(msg, "panic"), "%s error is plain: %q", label, msg)
	testing.expectf(t, ms < SHAPE_ERROR_MAX_MS, "%s errors quickly: %.3f ms (limit %.1f ms)", label, ms, SHAPE_ERROR_MAX_MS)
}

@(test)
shapenodes_shapes_limits_checked_before_memory_and_nonfinite_inputs :: proc(t: ^testing.T) {

	box := shape_compute_ok(t, "box", nil)
	defer shapenodes.shape_destroy(&box)

	// Point-limit errors mention the limit and return quickly.
	shape_expect_error_fast(t, "grid", []TParam{pnum("columns", 100000), pnum("rows", 100000)},
		nil, "grid 100000x100000", "too many points", "200000")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("count", 1e9)}, []shapenodes.Shape{box},
		"repeat huge count", "too many points", "200000")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("count", 30000)}, []shapenodes.Shape{box},
		"repeat 30000 boxes", "too many points")
	shape_expect_error_fast(t, "ball", []TParam{pnum("detail", 200000)}, nil,
		"ball huge detail", "too many points")
	shape_expect_error_fast(t, "tube", []TParam{pnum("sides", 200000)}, nil,
		"tube huge sides", "too many points")

	// Join two large valid shapes exceeds the point limit before allocating the result.
	big_grid := shape_compute_ok(t, "grid", []TParam{
		pnum("columns", 300), pnum("rows", 399), pnum("width", 2), pnum("depth", 2),
	})
	defer shapenodes.shape_destroy(&big_grid)
	testing.expectf(t, len(big_grid.points) > shapenodes.SHAPE_MAX_POINTS/2, "big grid has more than half the point limit")
	shape_expect_error_fast(t, "join", nil, []shapenodes.Shape{big_grid, big_grid},
		"join two large shapes", "too many points", "200000")
	// Join checks the point limit before allocating the combined result.
	join_node, join_entry := make_test_node("join")
	defer delete(join_node.params)
	join_eff := make([]shapenodes.Value, 2)
	defer delete(join_eff)
	join_eff[0] = shapenodes.value_shape_take(big_grid.points, big_grid.faces)
	join_eff[1] = shapenodes.value_shape_take(big_grid.points, big_grid.faces)
	old_alloc_j := context.allocator
	track_j: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track_j, old_alloc_j)
	context.allocator = mem.tracking_allocator(&track_j)
	join_err: shapenodes.Error
	join_val, join_ok := join_entry.compute(join_eff[:], &join_node, shapenodes.Compute_Context{}, &join_err)
	if join_ok do shapenodes.value_destroy(&join_val)
	join_allocs := track_j.total_allocation_count
	join_bad := len(track_j.bad_free_array)
	join_leaks := len(track_j.allocation_map)
	context.allocator = old_alloc_j
	mem.tracking_allocator_destroy(&track_j)
	testing.expect(t, !join_ok, "join over point limit fails")
	testing.expectf(t, join_allocs == 0, "join limit check allocates nothing: %d allocations", join_allocs)
	testing.expectf(t, join_leaks == 0 && join_bad == 0, "join limit check leaves no allocator debris")

	// A valid small shape still computes after the limit errors.
	small := shape_compute_ok(t, "grid", []TParam{pnum("columns", 2), pnum("rows", 2)})
	shape_expect_counts(t, small, 9, 4, "small grid after limits")
	shapenodes.shape_destroy(&small)

	// Limit checks must happen before memory is taken: no allocation during the failing calls.
	limit_cases := []struct {
		kind:      string,
		inputs:    [4]f64,
		has_shape: bool,
	} {
		{"grid", {0, 0, 100000, 100000}, false},
		{"ball", {1, 200000, 0, 0}, false},
		{"tube", {1, 1, 2, 200000}, false},
		{"repeat", {0, 1e9, 0, 0}, true},
	}
	for lc in limit_cases {
		node, entry := make_test_node(lc.kind)
		defer delete(node.params)
		eff, _ := shape_defaults(lc.kind)
		defer delete(eff)
		if lc.has_shape {
			eff[0] = shapenodes.value_shape_take(box.points, box.faces)
		}
		// Set overrides in port order for each case.
		switch lc.kind {
		case "grid":
			for port, i in entry.inputs {
				switch port.name {
				case "columns": eff[i] = shapenodes.value_number(lc.inputs[2])
				case "rows": eff[i] = shapenodes.value_number(lc.inputs[3])
				}
			}
		case "ball":
			for port, i in entry.inputs {
				switch port.name {
				case "radius": eff[i] = shapenodes.value_number(lc.inputs[0])
				case "detail": eff[i] = shapenodes.value_number(lc.inputs[1])
				}
			}
		case "tube":
			for port, i in entry.inputs {
				switch port.name {
				case "bottom_radius": eff[i] = shapenodes.value_number(lc.inputs[0])
				case "top_radius": eff[i] = shapenodes.value_number(lc.inputs[1])
				case "height": eff[i] = shapenodes.value_number(lc.inputs[2])
				case "sides": eff[i] = shapenodes.value_number(lc.inputs[3])
				}
			}
		case "repeat":
			for port, i in entry.inputs {
				switch port.name {
				case "count": eff[i] = shapenodes.value_number(lc.inputs[1])
				}
			}
		}
		old_alloc := context.allocator
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, old_alloc)
		context.allocator = mem.tracking_allocator(&track)
		err: shapenodes.Error
		v, cok := entry.compute(eff[:], &node, shapenodes.Compute_Context{}, &err)
		if cok do shapenodes.value_destroy(&v)
		allocs := track.total_allocation_count
		bad_frees := len(track.bad_free_array)
		leaks := len(track.allocation_map)
		context.allocator = old_alloc
		mem.tracking_allocator_destroy(&track)
		testing.expectf(t, !cok, "%s limit fails", lc.kind)
		testing.expectf(t, allocs == 0, "%s limit check allocates nothing before erroring: %d allocations", lc.kind, allocs)
		testing.expectf(t, leaks == 0 && bad_frees == 0, "%s limit check leaves no allocator debris", lc.kind)
	}

	// Non-finite numeric inputs are rejected by each node.
	nan := math.nan_f64()
	inf := math.inf_f64(1)
	shape_expect_error_fast(t, "box", []TParam{pnum("width", nan)}, nil, "box NaN width", "must be numbers")
	shape_expect_error_fast(t, "box", []TParam{pnum("height", inf)}, nil, "box infinite height", "must be numbers")
	shape_expect_error_fast(t, "ball", []TParam{pnum("radius", nan)}, nil, "ball NaN radius", "must be numbers")
	shape_expect_error_fast(t, "ball", []TParam{pnum("detail", inf)}, nil, "ball infinite detail", "must be numbers")
	shape_expect_error_fast(t, "tube", []TParam{pnum("bottom_radius", nan)}, nil, "tube NaN bottom", "must be numbers")
	shape_expect_error_fast(t, "tube", []TParam{pnum("top_radius", inf)}, nil, "tube infinite top", "must be numbers")
	shape_expect_error_fast(t, "tube", []TParam{pnum("height", nan)}, nil, "tube NaN height", "must be numbers")
	shape_expect_error_fast(t, "tube", []TParam{pnum("sides", inf)}, nil, "tube infinite sides", "must be numbers")
	shape_expect_error_fast(t, "grid", []TParam{pnum("width", nan)}, nil, "grid NaN width", "must be numbers")
	shape_expect_error_fast(t, "grid", []TParam{pnum("depth", inf)}, nil, "grid infinite depth", "must be numbers")
	shape_expect_error_fast(t, "grid", []TParam{pnum("columns", nan)}, nil, "grid NaN columns", "must be numbers")
	shape_expect_error_fast(t, "grid", []TParam{pnum("rows", inf)}, nil, "grid infinite rows", "must be numbers")
	shape_expect_error_fast(t, "move", []TParam{pnum("position_x", nan)}, []shapenodes.Shape{box}, "move NaN position", "must be numbers")
	shape_expect_error_fast(t, "move", []TParam{pnum("turn_y", inf)}, []shapenodes.Shape{box}, "move infinite turn", "must be numbers")
	shape_expect_error_fast(t, "move", []TParam{pnum("size_z", nan)}, []shapenodes.Shape{box}, "move NaN size", "must be numbers")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("count", inf)}, []shapenodes.Shape{box}, "repeat infinite count", "must be numbers")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("add_x", nan)}, []shapenodes.Shape{box}, "repeat NaN add", "must be numbers")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("size_factor", nan)}, []shapenodes.Shape{box}, "repeat NaN factor", "must be numbers")

	// Invalid input shape is rejected by nodes that take one.
	invalid := shapenodes.Shape{}
	shape_expect_error_fast(t, "move", nil, []shapenodes.Shape{invalid}, "move invalid shape", "not valid")
	shape_expect_error_fast(t, "repeat", nil, []shapenodes.Shape{invalid}, "repeat invalid shape", "not valid")
	shape_expect_error_fast(t, "bendFormula", nil, []shapenodes.Shape{invalid}, "bend invalid shape", "not valid")
	shape_expect_error_fast(t, "join", nil, []shapenodes.Shape{invalid, box}, "join invalid shape", "not valid")

	// Negative values that are out of domain.
	shape_expect_error_fast(t, "box", []TParam{pnum("width", 0)}, nil, "box zero width", "greater than zero")
	shape_expect_error_fast(t, "ball", []TParam{pnum("detail", 2)}, nil, "ball detail below 3", "at least 3")
	shape_expect_error_fast(t, "tube", []TParam{pnum("bottom_radius", -1)}, nil, "tube negative radius", "cannot be negative")
	shape_expect_error_fast(t, "grid", []TParam{pnum("columns", 0)}, nil, "grid zero columns", "at least 1")

	// Huge sizes overflowing to infinity are rejected instead of producing non-finite points.
	big_box := shape_compute_ok(t, "box", []TParam{pnum("width", 1e308), pnum("height", 1), pnum("depth", 1)})
	defer shapenodes.shape_destroy(&big_box)
	shape_expect_error_fast(t, "move", []TParam{pnum("size_x", 1e308)}, []shapenodes.Shape{big_box},
		"move overflowing size", "not finite")
	shape_expect_error_fast(t, "move", []TParam{pnum("position_x", 1.7e308)}, []shapenodes.Shape{big_box},
		"move huge position", "not finite")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("count", 3), pnum("size_factor", 1e200)}, []shapenodes.Shape{box},
		"repeat overflowing size factor", "not finite")
}

@(test)
shapenodes_shapes_bend_formula_errors_and_finite_points :: proc(t: ^testing.T) {

	box := shape_compute_ok(t, "box", nil)
	defer shapenodes.shape_destroy(&box)

	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "[1/0, y, z]")}, []shapenodes.Shape{box},
		"bend 1/0", "not finite")
	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "[sqrt(-1), y, z]")}, []shapenodes.Shape{box},
		"bend sqrt(-1)", "not finite")
	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "[x, y, 1e308 * 1e308]")}, []shapenodes.Shape{box},
		"bend overflow", "not finite")
	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "x + 1")}, []shapenodes.Shape{box},
		"bend scalar result", "list of 3 numbers")
	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "[x, y]")}, []shapenodes.Shape{box},
		"bend two-item list", "list of 3 numbers")
	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "[x, y, z, 1]")}, []shapenodes.Shape{box},
		"bend four-item list", "list of 3 numbers")

	// Syntax errors give a plain formula error.
	shape_expect_error_fast(t, "bendFormula", []TParam{ptext("formula", "[x, y,")}, []shapenodes.Shape{box},
		"bend broken syntax", "")

	// A good formula still works after errors and produces finite points.
	good := shape_compute_ok(t, "bendFormula", []TParam{ptext("formula", "[x + 0.01 * noise(x, y, 7), y, z]")}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&good)
	shape_expect_counts(t, good, len(box.points), len(box.faces), "bend noise formula")
	testing.expect(t, shape_all_finite(good), "bend noise points are finite")
}

@(test)
shapenodes_shapes_repeat_zero_one_mirror_and_accumulation :: proc(t: ^testing.T) {

	box := shape_compute_ok(t, "box", []TParam{pnum("width", 1), pnum("height", 1), pnum("depth", 1)})
	defer shapenodes.shape_destroy(&box)

	// Count 0 gives a valid empty shape with allocated empty slices.
	zero := shape_compute_ok(t, "repeat", []TParam{pnum("count", 0), pnum("add_x", 5)}, []shapenodes.Shape{box})
	testing.expect_value(t, len(zero.points), 0)
	testing.expect_value(t, len(zero.faces), 0)
	testing.expect(t, shapenodes.is_valid_shape(zero), "repeat count 0 shape is valid")
	testing.expect(t, zero.points != nil && zero.faces != nil, "repeat count 0 shape has allocated empty slices")
	zero_val := shapenodes.value_shape_take(zero.points, zero.faces)
	testing.expect(t, shapenodes.value_matches_type(zero_val, .Shape), "repeat count 0 value matches .Shape")
	testing.expect_value(t, shapenodes.describe_value(zero_val), "a shape")
	shapenodes.value_destroy(&zero_val)

	// Count 1 is identical to the input.
	one := shape_compute_ok(t, "repeat", []TParam{
		pnum("count", 1), pnum("add_x", 5), pnum("turn_y", 30), pnum("size_factor", 2),
	}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&one)
	testing.expect(t, shape_points_equal(one.points, box.points), "repeat count 1 has identical points")
	testing.expect(t, shape_faces_equal(one.faces, box.faces), "repeat count 1 has identical faces")
	one_val := shapenodes.value_shape_take(one.points, one.faces)
	box_val := shapenodes.value_shape_take(box.points, box.faces)
	testing.expect(t, shapenodes.values_equal(one_val, box_val), "repeat count 1 value equals input")

	// Negative counts are refused.
	shape_expect_error_fast(t, "repeat", []TParam{pnum("count", -1)}, []shapenodes.Shape{box}, "repeat count -1", "zero or more")
	shape_expect_error_fast(t, "repeat", []TParam{pnum("count", -7)}, []shapenodes.Shape{box}, "repeat count -7", "zero or more")

	// A negative size factor mirrors the copy and flips its winding so volume stays positive.
	mirror := shape_compute_ok(t, "repeat", []TParam{
		pnum("count", 2), pnum("add_x", 10), pnum("size_factor", -1),
	}, []shapenodes.Shape{box})
	defer shapenodes.shape_destroy(&mirror)
	shape_expect_counts(t, mirror, len(box.points)*2, len(box.faces)*2, "repeat mirror")
	npts := len(box.points)
	nfaces := len(box.faces)
	for i in 0..<npts {
		expect_f64_close(t, mirror.points[i].x, box.points[i].x, 1e-12, "mirror copy 0 x unchanged")
		expect_f64_close(t, mirror.points[npts+i].x, -box.points[i].x + 10, 1e-12, "mirror copy 1 x mirrored and moved")
		expect_f64_close(t, mirror.points[npts+i].y, -box.points[i].y, 1e-12, "mirror copy 1 y mirrored")
		expect_f64_close(t, mirror.points[npts+i].z, -box.points[i].z, 1e-12, "mirror copy 1 z mirrored")
	}
	for i in 0..<nfaces {
		f := mirror.faces[nfaces+i]
		o := box.faces[i]
		testing.expect_value(t, f.count, o.count)
		for c in 0..<f.count {
			testing.expect_value(t, f.corner[c], o.corner[o.count - 1 - c] + npts)
			testing.expect_value(t, f.uv[c], o.uv[o.count - 1 - c])
		}
	}
	testing.expectf(t, shape_signed_volume(mirror) > 0, "mirrored repeat keeps positive signed volume: %v", shape_signed_volume(mirror))
	expect_f64_close(t, shape_signed_volume(mirror), 2.0, 1e-9, "mirror repeat volume")

	// Position and turn accumulate per copy (box points are +/-1 in each axis).
	box2 := shape_compute_ok(t, "box", []TParam{pnum("width", 2), pnum("height", 2), pnum("depth", 2)})
	defer shapenodes.shape_destroy(&box2)
	accum := shape_compute_ok(t, "repeat", []TParam{
		pnum("count", 3), pnum("add_x", 2), pnum("add_y", 3), pnum("add_z", 4),
		pnum("turn_y", 90), pnum("size_factor", 1),
	}, []shapenodes.Shape{box2})
	defer shapenodes.shape_destroy(&accum)
	shape_expect_counts(t, accum, len(box2.points)*3, len(box2.faces)*3, "repeat accumulate")
	// Point 5 of the box is (1, -1, 1); turn_y 90 maps (x,y,z) to (z,y,-x).
	p5_copy0 := accum.points[5]
	testing.expect(t, shape_points_close(p5_copy0, shapenodes.Point3{1, -1, 1}, 1e-9), "repeat copy 0 position")
	p5_copy1 := accum.points[len(box2.points)+5]
	testing.expect(t, shape_points_close(p5_copy1, shapenodes.Point3{3, 2, 3}, 1e-9), "repeat copy 1 accumulates position and turn")
	p5_copy2 := accum.points[2*len(box2.points)+5]
	testing.expect(t, shape_points_close(p5_copy2, shapenodes.Point3{3, 5, 7}, 1e-9), "repeat copy 2 accumulates position and turn")

	// Size factor also accumulates.
	scaled := shape_compute_ok(t, "repeat", []TParam{
		pnum("count", 3), pnum("add_x", 2), pnum("add_y", 3), pnum("add_z", 4),
		pnum("turn_y", 90), pnum("size_factor", 2),
	}, []shapenodes.Shape{box2})
	defer shapenodes.shape_destroy(&scaled)
	p5_s0 := scaled.points[5]
	testing.expect(t, shape_points_close(p5_s0, shapenodes.Point3{1, -1, 1}, 1e-9), "scaled repeat copy 0")
	p5_s1 := scaled.points[len(box2.points)+5]
	testing.expect(t, shape_points_close(p5_s1, shapenodes.Point3{4, 1, 2}, 1e-9), "scaled repeat copy 1")
	p5_s2 := scaled.points[2*len(box2.points)+5]
	testing.expect(t, shape_points_close(p5_s2, shapenodes.Point3{0, 2, 4}, 1e-9), "scaled repeat copy 2")
}

@(test)
shapenodes_shapes_bend_formula_scope_and_engine_time_dependence :: proc(t: ^testing.T) {

	// A small known shape proves the formula scope sees x, y, z, i, count and t.
	pts := make([]shapenodes.Point3, 3)
	pts[0] = shapenodes.Point3{0, 0, 0}
	pts[1] = shapenodes.Point3{1, 2, 3}
	pts[2] = shapenodes.Point3{4, 5, 6}
	faces := make([]shapenodes.Face, 1)
	faces[0] = shapenodes.Face{count = 3, corner = {0, 1, 2, 0}}
	known := shapenodes.Shape{points = pts, faces = faces}
	defer shapenodes.shape_destroy(&known)

	scope_shape := shape_compute_ok(t, "bendFormula", []TParam{
		ptext("formula", "[i + count * 10 + x * 100 + y * 1000 + z * 10000 + t, y, z]"),
	}, []shapenodes.Shape{known}, 1.5)
	defer shapenodes.shape_destroy(&scope_shape)
	shape_expect_counts(t, scope_shape, 3, 1, "bend scope")
	expect_f64_close(t, scope_shape.points[0].x, 31.5, 1e-9, "scope point 0")
	expect_f64_close(t, scope_shape.points[1].x, 32132.5, 1e-9, "scope point 1")
	expect_f64_close(t, scope_shape.points[2].x, 65433.5, 1e-9, "scope point 2")
	expect_f64_close(t, scope_shape.points[1].y, 2, 1e-12, "scope y unchanged")
	expect_f64_close(t, scope_shape.points[1].z, 3, 1e-12, "scope z unchanged")

	// noise is available and deterministic.
	noise_formula := "[noise(x + 0.25, y + 0.5, 9) * 10 + 1, y, z]"
	noise_a := shape_compute_ok(t, "bendFormula", []TParam{ptext("formula", noise_formula)}, []shapenodes.Shape{known}, 0)
	defer shapenodes.shape_destroy(&noise_a)
	noise_b := shape_compute_ok(t, "bendFormula", []TParam{ptext("formula", noise_formula)}, []shapenodes.Shape{known}, 0)
	defer shapenodes.shape_destroy(&noise_b)
	testing.expect(t, shape_points_equal(noise_a.points, noise_b.points), "noise formula is deterministic")
	testing.expect(t, shape_all_finite(noise_a), "noise formula points are finite")
	testing.expect(t, math.abs(noise_a.points[1].x - known.points[1].x) > 1e-6, "noise formula changes x")

	// Engine: Bend without t is static and not recomputed on time change.
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	shape_graph_add(t, &g, "box", "box1")
	shape_graph_add(t, &g, "bendFormula", "bend1")
	shape_graph_add(t, &g, "move", "move1")
	shape_graph_add(t, &g, "output", "out1")
	_ = g_connect_ok(t, &g, "box1", "shape", "bend1", "shape")
	_ = g_connect_ok(t, &g, "bend1", "shape", "move1", "shape")
	_ = g_connect_ok(t, &g, "move1", "shape", "out1", "value")
	shape_engine_update_text(t, &g, "bend1", "formula", "[x + 1, y, z]")
	bend_node := shapenodes.graph_get_node(&g, "bend1")
	bend_entry := shapenodes.get_node_type("bendFormula")
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, bend_node), "static Bend is not time dependent")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r0 := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, r0.ok, "static bend t=0 ok: %s", r0.error)
	testing.expect_value(t, r0.error_count, 0)
	testing.expect(t, shape_contains_string(r0.computed, "bend1") && shape_contains_string(r0.computed, "out1"), "static t=0 computes bend and downstream")
	out0, has0 := shapenodes.engine_value(&e, "out1")
	testing.expect(t, has0 && out0.kind == .Shape, "static bend output is a shape")
	out0_clone := shapenodes.Value{}
	if has0 do out0_clone = shapenodes.value_clone(out0)
	defer shapenodes.value_destroy(&out0_clone)

	r_static_t1 := shapenodes.engine_run(&e, &g, 1)
	testing.expectf(t, r_static_t1.ok, "static bend t=1 ok: %s", r_static_t1.error)
	testing.expect_value(t, len(r_static_t1.computed), 0)
	out_static_t1, _ := shapenodes.engine_value(&e, "out1")
	testing.expect(t, shapenodes.values_equal(out_static_t1, out0_clone), "static bend output unchanged by time")

	// Formula with t becomes time dependent and recomputes Bend and downstream on time change.
	shape_engine_update_text(t, &g, "bend1", "formula", "[x + t, y, z]")
	bend_node = shapenodes.graph_get_node(&g, "bend1")
	testing.expect(t, shapenodes.is_time_dependent(bend_entry, bend_node), "Bend formula with t is time dependent")

	rt0 := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, rt0.ok, "live bend t=0 ok: %s", rt0.error)
	testing.expect(t, shape_contains_string(rt0.computed, "bend1") && shape_contains_string(rt0.computed, "move1") && shape_contains_string(rt0.computed, "out1"),
		"formula edit recomputes bend and downstream")
	t0_val, has_t0 := shapenodes.engine_value(&e, "out1")
	testing.expect(t, has_t0 && t0_val.kind == .Shape, "live bend t0 output is a shape")
	t0_clone := shapenodes.Value{}
	if has_t0 do t0_clone = shapenodes.value_clone(t0_val)
	defer shapenodes.value_destroy(&t0_clone)

	rt1 := shapenodes.engine_run(&e, &g, 1)
	testing.expectf(t, rt1.ok, "live bend t=1 ok: %s", rt1.error)
	testing.expect(t, shape_contains_string(rt1.computed, "bend1"), "time change recomputes Bend")
	testing.expect(t, shape_contains_string(rt1.computed, "move1"), "time change recomputes downstream Move")
	testing.expect(t, shape_contains_string(rt1.computed, "out1"), "time change recomputes downstream Output")
	testing.expect(t, !shape_contains_string(rt1.computed, "box1"), "time change does not recompute static Box")
	t1_val, has_t1 := shapenodes.engine_value(&e, "out1")
	testing.expect(t, has_t1 && t1_val.kind == .Shape, "live bend t1 output is a shape")
	testing.expect(t, !shapenodes.values_equal(t1_val, t0_clone), "live time changes the moved shape")
	if has_t1 && t0_clone.kind == .Shape {
		shape_expect_counts(t, t1_val.shape, len(t0_clone.shape.points), len(t0_clone.shape.faces), "live bend t1 output")
		delta := 0.0
		for i in 0..<len(t0_clone.shape.points) {
			delta += math.abs(t1_val.shape.points[i].x - t0_clone.shape.points[i].x)
		}
		expected_delta := f64(len(t0_clone.shape.points))
		testing.expectf(t, math.abs(delta - expected_delta) < 1e-6 * expected_delta, "every point moved by t=1: delta %v want %v", delta, expected_delta)
	}

	// Returning to t=0 recomputes and matches the earlier shape.
	rt0_again := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, rt0_again.ok, "live bend t=0 again ok: %s", rt0_again.error)
	testing.expect(t, shape_contains_string(rt0_again.computed, "bend1") && shape_contains_string(rt0_again.computed, "out1"), "return to t=0 recomputes")
	t0_again, _ := shapenodes.engine_value(&e, "out1")
	testing.expect(t, shapenodes.values_equal(t0_again, t0_clone), "returning to t=0 restores the shape")
}

// The example the window opens with: every step of it, at the ends of its three sliders too.
@(test)
shapenodes_shape_spiral_tower_example :: proc(t: ^testing.T) {
	err: shapenodes.Error
	g, ok := shapenodes.graph_from_json_text(shapenodes.SPIRAL_TOWER, &err)
	testing.expectf(t, ok, "opens: %s", shapenodes.err_text(&err))
	if !ok do return
	defer shapenodes.graph_destroy(&g)
	testing.expect_value(t, g.left_out, "")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	for id in ([]string{"height", "turn", "steps"}) do for side in ([]string{"min", "max", ""}) {
		node := shapenodes.graph_get_node(&g, id)
		testing.expectf(t, node != nil && node.kind == "slider", "%s is a slider", id)
		if node == nil do return
		usual := shapenodes.node_param_number(node, "value")
		if side != "" do g_set_num(t, &g, id, "value", shapenodes.node_param_number(node, side))
		r := shapenodes.engine_run(&e, &g, 0)
		testing.expectf(t, r.ok, "%s at %s: %s", id, side, r.error)
		v, has := shapenodes.engine_value(&e, "output")
		testing.expectf(t, has && v.kind == .Shape && len(v.shape.faces) > 0 && shapenodes.is_valid_shape(v.shape), "%s at %s gives a shape", id, side)
		g_set_num(t, &g, id, "value", usual)
	}
	low, high := max(f64), min(f64)
	v, _ := shapenodes.engine_value(&e, "output")
	for p in v.shape.points do low, high = min(low, p.y), max(high, p.y)
	testing.expectf(t, abs((high - low) - 6) < 0.5, "a Height of 6 gives a tower of %.2f", high - low)
}
