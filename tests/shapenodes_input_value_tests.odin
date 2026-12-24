// SPDX-License-Identifier: GPL-2.0-or-later
// Inputs without a wire: set by hand in Settings, kept in the graph file, known to undo and the engine.
package tests

import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import shapewindow "src:shapenodes/window"
import "src:shapenodes"
import "src:ui"

input_set :: proc(t: ^testing.T, g: ^shapenodes.Graph, id, name: string, v: shapenodes.Value) {
	err: shapenodes.Error
	testing.expectf(t, shapenodes.graph_set_input(g, id, name, v, &err), "set %s.%s: %s", id, name, shapenodes.err_text(&err))
}

@(test)
shapenodes_input_values_in_engine_and_file :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_maths(t, &g, "m")
	g_add_node(t, &g, "and", "both")
	g_add_node(t, &g, "output", "out")
	g_connect_ok(t, &g, "m", "result", "out", "value")
	untouched := shapenodes.graph_to_json(&g)
	defer delete(untouched)
	testing.expect(t, !strings.contains(untouched, "\"inputs\""), "a graph with nothing set says nothing about inputs")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	shapenodes.engine_run(&e, &g, 0)
	input_set(t, &g, "m", "a", shapenodes.value_number(2.5))
	input_set(t, &g, "m", "b", shapenodes.value_number(4))
	input_set(t, &g, "both", "b", shapenodes.value_boolean(false))
	shapenodes.engine_run(&e, &g, 0)
	v, _ := shapenodes.engine_value(&e, "out")
	testing.expect_value(t, v.number, 6.5)
	v, _ = shapenodes.engine_value(&e, "both")
	testing.expect_value(t, v.boolean, false)
	testing.expect_value(t, len(shapenodes.engine_run(&e, &g, 0).computed), 0)

	// A wire wins over the set value, which is back when the wire goes.
	g_add_number(t, &g, "n", 10)
	wire := strings.clone(g_connect_ok(t, &g, "n", "value", "m", "a"))
	defer delete(wire)
	shapenodes.engine_run(&e, &g, 0)
	v, _ = shapenodes.engine_value(&e, "out")
	testing.expect_value(t, v.number, 14)
	shapenodes.graph_disconnect(&g, wire)
	shapenodes.engine_run(&e, &g, 0)
	v, _ = shapenodes.engine_value(&e, "out")
	testing.expect_value(t, v.number, 6.5)

	// The file keeps them, and reads back the same.
	json := shapenodes.graph_to_json(&g)
	defer delete(json)
	expect_contains(t, json, "\"inputs\":{\"a\":2.5,\"b\":4}")
	expect_contains(t, json, "\"inputs\":{\"b\":false}")
	err: shapenodes.Error
	back, ok := shapenodes.graph_from_json_text(json, &err)
	defer shapenodes.graph_destroy(&back)
	testing.expectf(t, ok, "read back: %s", shapenodes.err_text(&err))
	again := shapenodes.graph_to_json(&back)
	defer delete(again)
	testing.expect_value(t, again, json)

	// Back at the defaults, nothing is left in the file.
	shapenodes.graph_remove_node(&g, "n")
	input_set(t, &g, "m", "a", shapenodes.value_number(0))
	input_set(t, &g, "m", "b", shapenodes.value_number(0))
	input_set(t, &g, "both", "b", shapenodes.value_boolean(true))
	reset := shapenodes.graph_to_json(&g)
	defer delete(reset)
	testing.expect_value(t, reset, untouched)
}

@(test)
shapenodes_input_values_refused_and_bad_files :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node(t, &g, "ball", "b")
	g_add_node(t, &g, "move", "m")
	g_add_node(t, &g, "not", "n")
	err: shapenodes.Error
	nan := transmute(f64)u64(0x7ff8000000000000)
	testing.expect(t, !shapenodes.graph_set_input(&g, "gone", "radius", shapenodes.value_number(1), &err), "no such node")
	testing.expect(t, !shapenodes.graph_set_input(&g, "b", "gone", shapenodes.value_number(1), &err), "no such input")
	testing.expect(t, !shapenodes.graph_set_input(&g, "m", "shape", shapenodes.value_number(1), &err), "an input that needs a wire")
	testing.expect(t, !shapenodes.graph_set_input(&g, "b", "radius", shapenodes.value_boolean(true), &err), "the wrong kind")
	testing.expect(t, !shapenodes.graph_set_input(&g, "b", "radius", shapenodes.value_number(nan), &err), "not a number")
	testing.expect(t, !shapenodes.graph_set_input(&g, "n", "value", shapenodes.value_number(1), &err), "a number for true/false")

	// Values of the wrong kind and unknown names are passed over, as with settings; a list is an error.
	odd, ok := shapenodes.graph_from_json_text(`{"nodes":[{"id":"m","kind":"maths","inputs":{"a":"x","b":true,"c":3}},{"id":"n","kind":"not","inputs":{"value":1}}]}`, &err)
	testing.expectf(t, ok, "odd values: %s", shapenodes.err_text(&err))
	for n in odd.nodes do testing.expect_value(t, len(n.inputs), 0)
	shapenodes.graph_destroy(&odd)
	_, ok = shapenodes.graph_from_json_text(`{"nodes":[{"id":"m","kind":"maths","inputs":[1]}]}`, &err)
	testing.expect(t, !ok, "inputs must be an object")
	expect_contains(t, shapenodes.err_text(&err), "inputs of node 'm'")
}

input_number :: proc(s: ^shapewindow.State, id, name: string) -> f64 {
	node := shapenodes.graph_get_node(&s.graph, id)
	port, _ := shapenodes.graph_find_port(shapenodes.get_node_type(node.kind).inputs, name)
	return shapenodes.node_input_value(node, port).number
}

@(test)
shapenodes_app_inputs_typed_dragged_ticked_and_undone :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	// Type a width: one undo step, and the graph is changed.
	shapewindow.add_node(&s, "box")
	steps := len(s.history.entries)
	r, ok := shapewindow.settings_input_control_rect(&s, "width")
	testing.expect(t, ok, "the width has a field")
	app_click_at(t, &s, fb, f32(r.x + 150), f32(r.y + 10), 0.1)
	app_type_text(t, &s, fb, "2.75", 0.2)
	app_key(t, &s, fb, "enter", 0.3)
	testing.expect_value(t, input_number(&s, "box-1", "width"), 2.75)
	testing.expect_value(t, len(s.history.entries), steps + 1)
	testing.expect(t, s.dirty, "typing marks the graph as changed")
	box, _ := shapenodes.engine_value(&s.engine, "box-1")
	testing.expect_value(t, box.shape.points[0].x, -1.375)
	shapewindow.do_undo(&s)
	testing.expect_value(t, input_number(&s, "box-1", "width"), 1)
	shapewindow.do_redo(&s)
	testing.expect_value(t, input_number(&s, "box-1", "width"), 2.75)

	// Drag, starting on the name: many moves, one undo step, round values.
	for start in ([2]int{10, 40}) {
		before, count := input_number(&s, "box-1", "width"), len(s.history.entries)
		x, y := f32(r.x + start), f32(r.y + 10)
		shape_frame(&s, {mouse_x = x, mouse_y = y, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1)
		for i in 1 ..= 10 do shape_frame(&s, {mouse_x = x + f32(i * 2), mouse_y = y, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1)
		shape_frame(&s, {mouse_x = x + 20, mouse_y = y, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1)
		testing.expect_value(t, input_number(&s, "box-1", "width"), before + 1)
		testing.expect_value(t, len(s.history.entries), count + 1)
		testing.expect(t, !shapewindow.typing(&s), "a drag doesn't start typing")
	}

	// A count goes in whole steps.
	shapewindow.add_node(&s, "repeat")
	r, ok = shapewindow.settings_input_control_rect(&s, "count")
	x, y := f32(r.x + 10), f32(r.y + 10)
	shape_frame(&s, {mouse_x = x, mouse_y = y, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2)
	shape_frame(&s, {mouse_x = x + 24, mouse_y = y, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2)
	shape_frame(&s, {mouse_x = x + 24, mouse_y = y, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2)
	testing.expect_value(t, input_number(&s, "repeat-1", "count"), 5)

	// X, Y and Z beside each other; with a wire the field can't be edited.
	rx, _ := shapewindow.settings_input_control_rect(&s, "turn_x")
	ry, _ := shapewindow.settings_input_control_rect(&s, "turn_y")
	testing.expect(t, rx.y == ry.y && rx.x + rx.w <= ry.x, "X and Y share a row")
	g_add_number(t, &s.graph, "n", 7)
	shapewindow.connect_wire(&s, "n", "value", "repeat-1", "turn_y")
	app_click_rect(t, &s, fb, ry, 3)
	testing.expect(t, !shapewindow.typing(&s), "a wired input takes no typing")

	// True and false tick.
	shapewindow.add_node(&s, "and")
	count := len(s.history.entries)
	r, ok = shapewindow.settings_input_control_rect(&s, "a")
	app_click_at(t, &s, fb, f32(r.x + shapewindow.INPUT_NAME_W + 8), f32(r.y + 10), 4)
	v, _ := shapenodes.engine_value(&s.engine, "and-1")
	testing.expect_value(t, v.boolean, false)
	testing.expect_value(t, len(s.history.entries), count + 1)

	// Saved and opened again.
	path := "test-input-values.json"
	defer os.remove(path)
	testing.expect(t, shapewindow.save_to_path(&s, path) && !s.dirty, "saved")
	testing.expect(t, shapewindow.open_path(&s, path) && !s.dirty, "opened, unchanged")
	testing.expect_value(t, input_number(&s, "repeat-1", "count"), 5)
}

// Every node's settings end above the buttons at the foot of the panel, and no name is cut.
@(test)
shapenodes_app_inputs_fit_for_every_node :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	for &entry in shapenodes.NODE_TYPES {
		shapewindow.add_node(&s, entry.kind)
		rows := shapewindow.settings_input_rows(&entry)
		bottom := shapewindow.settings_inputs_y(&s, &entry) + len(rows) * shapewindow.PARAM_ROW_H
		testing.expectf(t, bottom <= shapewindow.DELETE_NODE_RECT.y - 4, "%s: settings end at %d, the buttons start at %d", entry.title, bottom, shapewindow.DELETE_NODE_RECT.y)
		fields := 0
		for row in rows {
			fields += row.count
			testing.expectf(t, ui.text_width(row.label) + 6 <= (shapewindow.INPUT_NAME_W if row.count == 1 else shapewindow.INPUT_CELLS_X - shapewindow.SETTINGS_INNER_X), "%s: %q is cut", entry.title, row.label)
		}
		want := 0
		for p in entry.inputs do if p.has_default do want += 1
		testing.expect_value(t, fields, want)
	}
}
