// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:strings"
import "core:os"
import "core:mem"
import "src:shapenodes"

file_exists_at :: proc(path: string) -> bool {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return false
	delete(data)
	return true
}

file_text_at :: proc(path: string) -> (text: string, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return "", false
	return string(data), true
}

@(test)
shapenodes_shape_graph_json_roundtrip_and_not_serialized :: proc(t: ^testing.T) {

	err: shapenodes.Error
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	shape_graph_add(t, &g, "box", "box1")
	shape_graph_add(t, &g, "number", "width1")
	shape_graph_add(t, &g, "repeat", "repeat1")
	shape_graph_add(t, &g, "number", "count1")
	shape_graph_add(t, &g, "bendFormula", "bend1")
	shape_graph_add(t, &g, "output", "out1")
	g_set_num(t, &g, "width1", "value", 2)
	g_set_num(t, &g, "count1", "value", 2)
	shape_engine_update_text(t, &g, "bend1", "formula", "[x + 0.25, y, z]")
	_ = g_connect_ok(t, &g, "width1", "value", "box1", "width")
	_ = g_connect_ok(t, &g, "count1", "value", "repeat1", "count")
	_ = g_connect_ok(t, &g, "box1", "shape", "repeat1", "shape")
	_ = g_connect_ok(t, &g, "repeat1", "shape", "bend1", "shape")
	_ = g_connect_ok(t, &g, "bend1", "shape", "out1", "value")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r0 := shapenodes.engine_run(&e, &g, 0)
	testing.expectf(t, r0.ok, "shape graph runs: %s", r0.error)
	v0, has0 := shapenodes.engine_value(&e, "out1")
	testing.expect(t, has0 && v0.kind == .Shape, "shape graph output is a shape")
	if !has0 || v0.kind != .Shape do return
	shape0 := shapenodes.value_clone(v0)
	defer shapenodes.value_destroy(&shape0)
	testing.expect(t, shapenodes.is_valid_shape(shape0.shape), "computed shape is valid")
	shape_test_counts := shape_format_points(shape0.shape)

	json := shapenodes.graph_to_json(&g)
	defer delete(json)
	// Shapes are values computed at runtime, never serialized into graph JSON.
	testing.expect(t, !strings.contains(json, "points"), "graph JSON does not contain shape points")
	testing.expect(t, !strings.contains(json, "corner"), "graph JSON does not contain shape corners")
	testing.expect(t, !strings.contains(json, shape_test_counts), "graph JSON does not contain shape counts")
	testing.expect(t, strings.contains(json, "\"kind\":\"box\""), "graph JSON still has shape node kinds")

	// Parse the JSON text directly and check same values after reload.
	rg, rok := shapenodes.graph_from_json_text(json, &err)
	testing.expectf(t, rok, "shape graph parses from text: %s", shapenodes.err_text(&err))
	if rok {
		re := shapenodes.engine_init()
		rr := shapenodes.engine_run(&re, &rg, 0)
		testing.expectf(t, rr.ok, "reloaded shape graph runs: %s", rr.error)
		rv, rhas := shapenodes.engine_value(&re, "out1")
		testing.expect(t, rhas && rv.kind == .Shape, "reloaded output is a shape")
		if rhas && rv.kind == .Shape {
			testing.expect(t, shapenodes.values_equal(rv, shape0), "reloaded shape value matches original")
		}
		shapenodes.engine_destroy(&re)
		shapenodes.graph_destroy(&rg)
	}

	// Save to a file and load it back.
	path := "tests_tmp_shape_graph.json"
	_ = os.remove(path)
	defer os.remove(path)
	testing.expectf(t, shapenodes.graph_save_file(&g, path, &err), "save shape graph: %s", shapenodes.err_text(&err))
	loaded, lok := shapenodes.graph_load_file(path, &err)
	testing.expectf(t, lok, "load shape graph: %s", shapenodes.err_text(&err))
	if lok {
		le := shapenodes.engine_init()
		lr := shapenodes.engine_run(&le, &loaded, 0)
		testing.expectf(t, lr.ok, "file-loaded shape graph runs: %s", lr.error)
		lv, lhas := shapenodes.engine_value(&le, "out1")
		testing.expect(t, lhas && lv.kind == .Shape, "file-loaded output is a shape")
		if lhas && lv.kind == .Shape {
			testing.expect(t, shapenodes.values_equal(lv, shape0), "file-loaded shape value matches original")
		}
		shapenodes.engine_destroy(&le)
		shapenodes.graph_destroy(&loaded)
	}
}

@(test)
shapenodes_shape_obj_export_reader_and_save :: proc(t: ^testing.T) {

	box := shape_compute_ok(t, "box", []TParam{pnum("width", 2), pnum("height", 3), pnum("depth", 4)})
	defer shapenodes.shape_destroy(&box)
	ball := shape_compute_ok(t, "ball", []TParam{pnum("radius", 1.5), pnum("detail", 4)})
	defer shapenodes.shape_destroy(&ball)
	cone := shape_compute_ok(t, "tube", []TParam{
		pnum("bottom_radius", 1), pnum("top_radius", 0), pnum("height", 2), pnum("sides", 5),
	})
	defer shapenodes.shape_destroy(&cone)

	// Box text: quads only, parses back to the same points and faces.
	box_text := shapenodes.shape_to_obj(box)
	defer delete(box_text)
	tri_count, quad_count := shape_obj_indices_valid(t, box_text, "box OBJ")
	testing.expect_value(t, tri_count, 0)
	testing.expect_value(t, quad_count, len(box.faces))
	box_back := shape_obj_from_text(t, box_text)
	defer shapenodes.shape_destroy(&box_back)
	testing.expect(t, shape_points_equal(box_back.points, box.points), "box OBJ round-trips points")
	testing.expect(t, shape_faces_equal(box_back.faces, box.faces), "box OBJ round-trips faces")
	testing.expect(t, shapenodes.values_equal(shapenodes.value_shape_take(box_back.points, box_back.faces), shapenodes.value_shape_take(box.points, box.faces)),
		"box OBJ round-trip is equal as a Value")

	// Ball text: has both triangle and quad faces and parses back.
	ball_text := shapenodes.shape_to_obj(ball)
	defer delete(ball_text)
	btri, bquad := shape_obj_indices_valid(t, ball_text, "ball OBJ")
	testing.expectf(t, btri > 0 && bquad > 0, "ball OBJ has triangle and quad faces: %d tris, %d quads", btri, bquad)
	testing.expect_value(t, btri + bquad, len(ball.faces))
	ball_back := shape_obj_from_text(t, ball_text)
	defer shapenodes.shape_destroy(&ball_back)
	testing.expect(t, shape_points_equal(ball_back.points, ball.points), "ball OBJ round-trips points")
	testing.expect(t, shape_faces_equal(ball_back.faces, ball.faces), "ball OBJ round-trips faces")

	// Cone text is triangles only and round-trips.
	cone_text := shapenodes.shape_to_obj(cone)
	defer delete(cone_text)
	ctri, cquad := shape_obj_indices_valid(t, cone_text, "cone OBJ")
	testing.expectf(t, ctri > 0 && cquad == 0, "cone OBJ has triangle faces only")
	cone_back := shape_obj_from_text(t, cone_text)
	defer shapenodes.shape_destroy(&cone_back)
	testing.expect(t, shape_points_equal(cone_back.points, cone.points), "cone OBJ round-trips points")
	testing.expect(t, shape_faces_equal(cone_back.faces, cone.faces), "cone OBJ round-trips faces")

	// Plain lines: only comments, v, vt and f records.
	line_start := 0
	for line_start <= len(box_text) {
		line_end := line_start
		for line_end < len(box_text) && box_text[line_end] != '\n' do line_end += 1
		line := obj_trim(box_text[line_start:line_end])
		if len(line) > 0 && line[0] != '#' {
			testing.expectf(t, strings.has_prefix(line, "v ") || strings.has_prefix(line, "vt ") || strings.has_prefix(line, "f "),
				"OBJ line is a plain v, vt or f record: %q", line)
		}
		if line_end >= len(box_text) do break
		line_start = line_end + 1
	}

	// Save writes a file, leaves no temporary file, and reads back equal.
	path := "tests_tmp_shape_export.obj"
	tmp := "tests_tmp_shape_export.obj.tmp"
	_ = os.remove(path)
	_ = os.remove(tmp)
	defer os.remove(path)
	defer os.remove(tmp)
	err: shapenodes.Error
	testing.expectf(t, shapenodes.shape_save_obj(box, path, &err), "save box OBJ: %s", shapenodes.err_text(&err))
	testing.expect(t, file_exists_at(path), "saved OBJ file exists")
	testing.expect(t, !file_exists_at(tmp), "no .tmp file remains after save")
	saved_text, sok := file_text_at(path)
	testing.expect(t, sok, "saved OBJ text reads back")
	if sok {
		back := shape_obj_from_text(t, saved_text)
		defer shapenodes.shape_destroy(&back)
		testing.expect(t, shape_points_equal(back.points, box.points), "saved box points match")
		testing.expect(t, shape_faces_equal(back.faces, box.faces), "saved box faces match")
		testing.expect(t, shapenodes.values_equal(shapenodes.value_shape_take(back.points, back.faces), shapenodes.value_shape_take(box.points, box.faces)),
			"saved box OBJ equals the shape")
		delete(saved_text)
	}

	// Overwriting cleanly with a larger then smaller shape truncates correctly and leaves no temp.
	grid_big := shape_compute_ok(t, "grid", []TParam{pnum("columns", 12), pnum("rows", 12)})
	defer shapenodes.shape_destroy(&grid_big)
	testing.expectf(t, shapenodes.shape_save_obj(grid_big, path, &err), "overwrite with big grid: %s", shapenodes.err_text(&err))
	testing.expect(t, !file_exists_at(tmp), "no .tmp after first overwrite")
	big_size := 0
	if big_text, ok := file_text_at(path); ok {
		big_size = len(big_text)
		delete(big_text)
	}
	testing.expectf(t, shapenodes.shape_save_obj(ball, path, &err), "overwrite with ball: %s", shapenodes.err_text(&err))
	testing.expect(t, !file_exists_at(tmp), "no .tmp after second overwrite")
	if ball_file, ok := file_text_at(path); ok {
		testing.expectf(t, len(ball_file) < big_size, "overwrite replaced the larger file with the smaller one")
		back := shape_obj_from_text(t, ball_file)
		defer shapenodes.shape_destroy(&back)
		testing.expect(t, shape_points_equal(back.points, ball.points), "overwritten file has ball points")
		testing.expect(t, shape_faces_equal(back.faces, ball.faces), "overwritten file has ball faces")
		testing.expect(t, !shapenodes.values_equal(shapenodes.value_shape_take(back.points, back.faces), shapenodes.value_shape_take(box.points, box.faces)),
			"overwritten file is not the old box")
		delete(ball_file)
	}

	// Empty shape (no faces) is refused with a plain error and leaves no file || temp.
	empty_pts := make([]shapenodes.Point3, 3)
	defer delete(empty_pts)
	empty_pts[0] = shapenodes.Point3{0, 0, 0}
	empty_pts[1] = shapenodes.Point3{1, 0, 0}
	empty_pts[2] = shapenodes.Point3{0, 1, 0}
	empty_faces := shape_test_empty_faces()
	defer delete(empty_faces)
	empty_shape := shapenodes.Shape{points = empty_pts, faces = empty_faces}
	empty_path := "tests_tmp_shape_empty.obj"
	empty_tmp := "tests_tmp_shape_empty.obj.tmp"
	_ = os.remove(empty_path)
	_ = os.remove(empty_tmp)
	defer os.remove(empty_path)
	defer os.remove(empty_tmp)
	testing.expect(t, !shapenodes.shape_save_obj(empty_shape, empty_path, &err), "saving an empty shape is refused")
	expect_contains(t, shapenodes.err_text(&err), "empty", "empty shape save error")
	testing.expect(t, !file_exists_at(empty_path), "empty shape creates no file")
	testing.expect(t, !file_exists_at(empty_tmp), "empty shape creates no temp file")

	// Invalid shape is refused too.
	testing.expect(t, !shapenodes.shape_save_obj(shapenodes.Shape{}, empty_path, &err), "saving an invalid shape is refused")
	testing.expect(t, len(shapenodes.err_text(&err)) > 0, "invalid shape save has a plain error")
	testing.expect(t, !file_exists_at(empty_path) && !file_exists_at(empty_tmp), "invalid shape leaves no files")

	// Failure path: a directory that does not exist returns false, a plain message, and no temp.
	missing_dir := "tests_tmp_shape_missing_dir_xyz"
	missing_path := "tests_tmp_shape_missing_dir_xyz/shape.obj"
	missing_tmp := "tests_tmp_shape_missing_dir_xyz/shape.obj.tmp"
	_ = os.remove(missing_tmp)
	ok := shapenodes.shape_save_obj(box, missing_path, &err)
	testing.expect(t, !ok, "saving into a missing directory fails")
	msg := shapenodes.err_text(&err)
	testing.expectf(t, len(msg) > 0 && strings.contains(msg, "write"), "missing directory error is plain: %q", msg)
	testing.expect(t, !file_exists_at(missing_path), "failed save creates no target file")
	testing.expect(t, !file_exists_at(missing_tmp), "failed save leaves no temp file")
	_ = missing_dir
}

@(test)
shapenodes_shape_leaks_tracking_allocator :: proc(t: ^testing.T) {
	old_alloc := context.allocator
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, old_alloc)
	context.allocator = mem.tracking_allocator(&track)

	ops_ok := true
	shape_valid := false
	examples_ok := true
	shape_clone_equal := false

	// Engine graph containing all eight shape node kinds.
	g := shapenodes.graph_init()
	err: shapenodes.Error
	// Avoid helper/testing calls inside the tracked region.
	_, ok_add := shapenodes.graph_add_node(&g, "box", "box1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "move", "move1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "repeat", "repeat1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "bendFormula", "bend1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "ball", "ball1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "tube", "tube1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "grid", "grid1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "join", "join1", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "join", "join2", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "join", "join3", 0, 0, &err)
	if !ok_add do ops_ok = false
	_, ok_add = shapenodes.graph_add_node(&g, "output", "out1", 0, 0, &err)
	if !ok_add do ops_ok = false
	shapenodes.graph_set_param_text(&g, "bend1", "formula", "[x + 0.1 * sin(t), y, z]", &err)
	shapenodes.graph_connect(&g, "box1", "shape", "move1", "shape", &err)
	shapenodes.graph_connect(&g, "move1", "shape", "repeat1", "shape", &err)
	shapenodes.graph_connect(&g, "repeat1", "shape", "bend1", "shape", &err)
	shapenodes.graph_connect(&g, "bend1", "shape", "join1", "a", &err)
	shapenodes.graph_connect(&g, "grid1", "shape", "join1", "b", &err)
	shapenodes.graph_connect(&g, "join1", "shape", "join2", "a", &err)
	shapenodes.graph_connect(&g, "ball1", "shape", "join2", "b", &err)
	shapenodes.graph_connect(&g, "join2", "shape", "join3", "a", &err)
	shapenodes.graph_connect(&g, "tube1", "shape", "join3", "b", &err)
	shapenodes.graph_connect(&g, "join3", "shape", "out1", "value", &err)

	e := shapenodes.engine_init()
	er0 := shapenodes.engine_run(&e, &g, 0)
	if !er0.ok do ops_ok = false
	ov, has_ov := shapenodes.engine_value(&e, "out1")
	if !has_ov || ov.kind != .Shape || !shapenodes.is_valid_shape(ov.shape) || len(ov.shape.points) == 0 {
		ops_ok = false
	} else {
		shape_valid = true
		// Clone, equality and destroy shape values.
		clone := shapenodes.value_clone(ov)
		if clone.kind != .Shape || !shapenodes.values_equal(clone, ov) || !shapenodes.is_valid_shape(clone.shape) {
			ops_ok = false
		} else {
			shape_clone_equal = true
		}
		shapenodes.value_destroy(&clone)
		// Destroying a clone must not disturb the engine value.
		if !shapenodes.is_valid_shape(ov.shape) do ops_ok = false
	}
	er1 := shapenodes.engine_run(&e, &g, 1)
	if !er1.ok do ops_ok = false
	ov1, has_ov1 := shapenodes.engine_value(&e, "out1")
	if !has_ov1 || ov1.kind != .Shape || !shapenodes.is_valid_shape(ov1.shape) do ops_ok = false
	shapenodes.engine_destroy(&e)
	shapenodes.graph_destroy(&g)

	// The example the window opens with.
	eg, eok := shapenodes.graph_from_json_text(shapenodes.SPIRAL_TOWER, &err)
	if eok {
		ee := shapenodes.engine_init()
		if !shapenodes.engine_run(&ee, &eg, 0).ok || !shapenodes.engine_run(&ee, &eg, 1).ok do examples_ok = false
		ev, ehas := shapenodes.engine_value(&ee, "output")
		if !ehas || ev.kind != .Shape || !shapenodes.is_valid_shape(ev.shape) || len(ev.shape.points) == 0 do examples_ok = false
		shapenodes.engine_destroy(&ee)
		shapenodes.graph_destroy(&eg)
	} else {
		examples_ok = false
	}

	leaks := len(track.allocation_map)
	bad_frees := len(track.bad_free_array)
	peak := track.peak_memory_allocated
	context.allocator = old_alloc
	mem.tracking_allocator_destroy(&track)

	testing.expect(t, ops_ok, "tracked shape computations, clone, equality and destroy all succeeded")
	testing.expect(t, shape_valid, "tracked engine produced a valid shape")
	testing.expect(t, shape_clone_equal, "tracked clone equality worked")
	testing.expect(t, examples_ok, "the tracked example ran")
	testing.expectf(t, leaks == 0, "tracked shape test leaks %d allocations (peak %d bytes)", leaks, peak)
	testing.expectf(t, bad_frees == 0, "tracked shape test has %d bad frees", bad_frees)
}
