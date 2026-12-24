// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:sync"
import "core:os"
import shapewindow "src:shapenodes/window"
import "src:shapenodes"
import "src:ui"
import "core:strings"

app_make_fb :: proc() -> []u32 {
	return make([]u32, shapewindow.WINDOW_W * shapewindow.WINDOW_H)
}

app_click_at :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, x, y: f32, now: f32) -> Shape_Frame {
	inp := shapewindow.Input{mouse_x = x, mouse_y = y, pressed = true, held = true}
	_ = shape_frame(s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now)
	rel := shapewindow.Input{mouse_x = x, mouse_y = y, released = true}
	return shape_frame(s, rel, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now + 0.01)
}

app_click_rect :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, r: ui.Rect, now: f32) -> Shape_Frame {
	cx := f32(r.x + r.w / 2)
	cy := f32(r.y + r.h / 2)
	return app_click_at(t, s, fb, cx, cy, now)
}

app_type_text :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, text: string, now: f32) -> Shape_Frame {
	inp := shapewindow.Input{mouse_x = f32(s.ctx.pointer.x), mouse_y = f32(s.ctx.pointer.y)}
	n := min(len(text), len(inp.text))
	for i in 0..<n {
		inp.text[i] = text[i]
	}
	inp.text_len = n
	return shape_frame(s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now)
}

app_key :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, key: string, now: f32) -> Shape_Frame {
	inp := shapewindow.Input{mouse_x = f32(s.ctx.pointer.x), mouse_y = f32(s.ctx.pointer.y)}
	switch key {
	case "enter":
		inp.enter = true
	case "escape":
		inp.escape = true
	case "leave":
		inp.leave = true
	case "delete":
		inp.delete = true
	case "backspace":
		inp.backspace = true
	case:
		testing.expectf(t, false, "unknown test key %q", key)
	}
	return shape_frame(s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now)
}

app_settle_idle :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, x, y: f32, now: f32) -> Shape_Frame {
	inp := shapewindow.Input{mouse_x = x, mouse_y = y}
	_ = shape_frame(s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now)
	return shape_frame(s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now)
}

app_add_via_search :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, query: string, now: f32) -> Shape_Frame {
	app_click_rect(t, s, fb, shapewindow.SEARCH_FIELD_RECT, now)
	app_type_text(t, s, fb, query, now + 0.02)
	return app_key(t, s, fb, "enter", now + 0.04)
}

app_temp_graph :: proc(t: ^testing.T, path: string, kind: string) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	err: shapenodes.Error
	_, ok := shapenodes.graph_add_node(&g, kind, "saved-1", 0, 0, &err)
	testing.expectf(t, ok, "build temp graph: %s", shapenodes.err_text(&err))
	if kind == "number" {
		shapenodes.graph_set_param_number(&g, "saved-1", "value", 99, &err)
	}
	testing.expectf(t, shapenodes.graph_save_file(&g, path, &err), "save temp graph %s: %s", path, shapenodes.err_text(&err))
}

@(test)
shapenodes_app_start_empty_clean_idle_and_clean_quit :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)

	testing.expect_value(t, len(s.graph.nodes), 0)
	testing.expect_value(t, len(s.graph.edges), 0)
	testing.expect(t, !s.dirty, "new state is clean")
	testing.expect(t, s.playing, "live time starts playing")
	testing.expect_value(t, s.time, 0.0)
	testing.expect_value(t, len(s.selection), 0)
	testing.expect(t, !shapenodes.history_can_undo(&s.history), "no undo at start")
	expect_contains(t, shapewindow.status_string(&s), "new empty graph", "startup status")

	// First frame redraws; idle neutral frame with no time-dependent nodes does not.
	inp := shapewindow.Input{mouse_x = 400, mouse_y = 500}
	r1 := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0)
	testing.expect(t, r1.redraw, "first frame redraws")
	testing.expect(t, !r1.quit, "first frame not quit")
	r2 := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0)
	testing.expect(t, !r2.redraw, "idle neutral frame redraw false")
	r3 := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.0)
	testing.expect(t, !r3.redraw, "time passing without time-dependent node does not redraw")
	testing.expect_value(t, s.time, 0.0)

	// Quit on a clean graph returns quit immediately.
	q := shapewindow.Input{mouse_x = 400, mouse_y = 500, quit = true}
	rq := shape_frame(&s, q, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.1)
	testing.expect(t, rq.quit, "clean quit")
}

@(test)
shapenodes_app_search_add_and_param_edit_with_undo_redo :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	// Search field + Enter adds the first matching node kind (Time).
	app_add_via_search(t, &s, fb, "time", 0.1)
	testing.expect_value(t, len(s.graph.nodes), 1)
	if len(s.graph.nodes) > 0 {
		testing.expect_value(t, s.graph.nodes[0].kind, "time")
		testing.expect_value(t, s.graph.nodes[0].id, "time-1")
	}
	testing.expect(t, s.dirty, "adding node marks dirty")
	testing.expect(t, shapenodes.history_can_undo(&s.history), "add is undoable")
	testing.expectf(t, len(s.selection) == 1 && s.selection[0] == "time-1", "new node selected")
	_, has_time := shapenodes.engine_value(&s.engine, "time-1")
	testing.expect(t, has_time, "time node has engine value")

	// Add a Bend node via helper, then edit its formula parameter through the UI.
	bend_raw, ok := shapewindow.add_node(&s, "bendFormula")
	bend_id := strings.clone(bend_raw)
	defer delete(bend_id)
	testing.expect(t, ok && bend_id == "bendFormula-1", "add bend node")
	control, cok := shapewindow.settings_param_control_rect(&s, 0)
	testing.expect(t, cok, "bend formula control rect")
	if cok {
		app_click_rect(t, &s, fb, control, 0.2)
		app_type_text(t, &s, fb, "x + 1", 0.22)
		testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + 1")
		app_key(t, &s, fb, "enter", 0.24)
		testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + 1")
	}
	testing.expect(t, s.dirty, "formula edit marks dirty")
	testing.expect(t, shapenodes.history_can_undo(&s.history), "formula edit committed to history")
	shapewindow.do_undo(&s)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "[x, y, z]")
	shapewindow.do_redo(&s)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + 1")
	testing.expect(t, s.dirty, "redo leaves graph dirty")
}

@(test)
shapenodes_app_select_drag_connect_delete_undo_redo :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	a_raw, aok := shapewindow.add_node(&s, "number")
	b_raw, bok := shapewindow.add_node(&s, "number")
	m_raw, mok := shapewindow.add_node(&s, "maths")
	a_id := strings.clone(a_raw)
	b_id := strings.clone(b_raw)
	m_id := strings.clone(m_raw)
	defer delete(a_id)
	defer delete(b_id)
	defer delete(m_id)
	testing.expect(t, aok && bok && mok, "add nodes via helper")
	shapewindow.set_param_number_action(&s, a_id, "value", 2)
	shapewindow.set_param_number_action(&s, b_id, "value", 3)

	// Click node A body to select it.
	rect_a, ok_a := shapewindow.node_screen_rect(&s, a_id)
	testing.expect(t, ok_a, "node a screen rect")
	app_click_at(t, &s, fb, f32(rect_a.x + rect_a.w/2), f32(rect_a.y + rect_a.h/2), 1.0)
	testing.expectf(t, len(s.selection) == 1 && s.selection[0] == a_id, "click selects node a")

	node_a := shapenodes.graph_get_node(&s.graph, a_id)
	start_x := node_a.x
	start_y := node_a.y

	// Drag node A by +40,+25 pixels.
	cx := f32(rect_a.x + rect_a.w/2)
	cy := f32(rect_a.y + rect_a.h/2)
	press := shapewindow.Input{mouse_x = cx, mouse_y = cy, pressed = true, held = true}
	_ = shape_frame(&s, press, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.02)
	move := shapewindow.Input{mouse_x = cx + 40, mouse_y = cy + 25, held = true}
	_ = shape_frame(&s, move, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.04)
	rel := shapewindow.Input{mouse_x = cx + 40, mouse_y = cy + 25, released = true}
	_ = shape_frame(&s, rel, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.06)
	node_a = shapenodes.graph_get_node(&s.graph, a_id)
	testing.expectf(t, abs(node_a.x - (start_x + 40)) <= 0.11 && abs(node_a.y - (start_y + 25)) <= 0.11, "drag moves node: got (%.2f,%.2f) from (%.2f,%.2f)", node_a.x, node_a.y, start_x, start_y)
	testing.expect(t, s.dirty, "drag marks dirty")
	shapewindow.do_undo(&s)
	node_a = shapenodes.graph_get_node(&s.graph, a_id)
	testing.expectf(t, abs(node_a.x - start_x) <= 0.001 && abs(node_a.y - start_y) <= 0.001, "undo restores position")
	shapewindow.do_redo(&s)
	node_a = shapenodes.graph_get_node(&s.graph, a_id)
	testing.expectf(t, abs(node_a.x - (start_x + 40)) <= 0.11 && abs(node_a.y - (start_y + 25)) <= 0.11, "redo restores dragged position")

	// Connect A.value -> M.a by dragging between port dots.
	out_x, out_y, out_ok := shapewindow.port_screen_pos(&s, a_id, "value", true)
	in_x, in_y, in_ok := shapewindow.port_screen_pos(&s, m_id, "a", false)
	testing.expect(t, out_ok && in_ok, "port screen positions")
	// Wire drag: press on output, move to input, release on input.
	wp := shapewindow.Input{mouse_x = f32(out_x), mouse_y = f32(out_y), pressed = true, held = true}
	_ = shape_frame(&s, wp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.12)
	wm := shapewindow.Input{mouse_x = f32(in_x), mouse_y = f32(in_y), held = true}
	_ = shape_frame(&s, wm, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.14)
	wr := shapewindow.Input{mouse_x = f32(in_x), mouse_y = f32(in_y), released = true}
	_ = shape_frame(&s, wr, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.16)
	edge, has_edge := shapenodes.graph_get_input_edge(&s.graph, m_id, "a")
	testing.expectf(t, has_edge && edge.from_node == a_id && edge.from_port == "value", "wire drag connects a.value -> m.a")
	testing.expect(t, s.dirty, "connect marks dirty")
	shapewindow.do_undo(&s)
	_, still_edge := shapenodes.graph_get_input_edge(&s.graph, m_id, "a")
	testing.expect(t, !still_edge, "undo removes wire")
	shapewindow.do_redo(&s)
	_, back_edge := shapenodes.graph_get_input_edge(&s.graph, m_id, "a")
	testing.expect(t, back_edge, "redo restores wire")

	// Also connect B.value -> M.b via the exported action helper.
	shapewindow.connect_wire(&s, b_id, "value", m_id, "b")
	_, has_b := shapenodes.graph_get_input_edge(&s.graph, m_id, "b")
	testing.expect(t, has_b, "helper connect b -> m.b")

	// Select M and delete via Delete key; attached edges disappear.
	rect_m, ok_m := shapewindow.node_screen_rect(&s, m_id)
	testing.expect(t, ok_m, "maths rect")
	app_click_at(t, &s, fb, f32(rect_m.x + rect_m.w/2), f32(rect_m.y + rect_m.h/2), 1.2)
	testing.expectf(t, len(s.selection) == 1 && s.selection[0] == m_id, "click selects maths")
	app_key(t, &s, fb, "delete", 1.22)
	testing.expect(t, shapenodes.graph_get_node(&s.graph, m_id) == nil, "delete key removes selected node")
	testing.expect_value(t, len(s.graph.edges), 0)
	testing.expect(t, s.dirty, "delete marks dirty")
	shapewindow.do_undo(&s)
	testing.expect(t, shapenodes.graph_get_node(&s.graph, m_id) != nil, "undo restores node")
	_, edge_a_restored := shapenodes.graph_get_input_edge(&s.graph, m_id, "a")
	_, edge_b_restored := shapenodes.graph_get_input_edge(&s.graph, m_id, "b")
	testing.expect(t, edge_a_restored && edge_b_restored, "undo restores attached edges")
	shapewindow.do_redo(&s)
	testing.expect(t, shapenodes.graph_get_node(&s.graph, m_id) == nil, "redo deletes node again")
	testing.expect_value(t, len(s.graph.edges), 0)
}

@(test)
shapenodes_app_multi_select_move :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)
	a_id, _ := shapewindow.add_node(&s, "number")
	b_id, _ := shapewindow.add_node(&s, "number")
	shapewindow.select_node_by_id(&s, a_id, false)
	shapewindow.select_node_by_id(&s, b_id, true)
	testing.expect_value(t, len(s.selection), 2)
	rect_a, ok := shapewindow.node_screen_rect(&s, a_id)
	testing.expect(t, ok, "a rect")
	na := shapenodes.graph_get_node(&s.graph, a_id)
	nb := shapenodes.graph_get_node(&s.graph, b_id)
	ax, ay := na.x, na.y
	bx, by := nb.x, nb.y
	cx := f32(rect_a.x + rect_a.w/2)
	cy := f32(rect_a.y + rect_a.h/2)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.0)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx + 20, mouse_y = cy + 10, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.02)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx + 20, mouse_y = cy + 10, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.04)
	na = shapenodes.graph_get_node(&s.graph, a_id)
	nb = shapenodes.graph_get_node(&s.graph, b_id)
	testing.expectf(t, abs(na.x - (ax + 20)) <= 0.11 && abs(na.y - (ay + 10)) <= 0.11, "multi drag moves first node")
	testing.expectf(t, abs(nb.x - (bx + 20)) <= 0.11 && abs(nb.y - (by + 10)) <= 0.11, "multi drag moves second node")
}

@(test)
shapenodes_app_dirty_save_open_dialog_roundtrip_and_open_failure :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	p1 := "tests_tmp_app_graph_1.json"
	p2 := "tests_tmp_app_graph_2.json"
	_ = os.remove(p1)
	_ = os.remove(p2)
	defer os.remove(p1)
	defer os.remove(p2)

	id, ok := shapewindow.add_node(&s, "number")
	testing.expect(t, ok && id == "number-1", "add number")
	testing.expect(t, s.dirty, "dirty after add")
	shapewindow.set_param_number_action(&s, id, "value", 7)
	testing.expect(t, s.dirty, "dirty after param change")

	// Save As requests a dialog with the default name.
	shapewindow.save_document(&s, true)
	kind, defname, serial := shapewindow.dialog_request(&s)
	testing.expect(t, kind == .Save_Document, "save as dialog kind")
	testing.expect_value(t, defname, shapewindow.DEFAULT_SAVE_NAME)
	testing.expect(t, serial > 0, "dialog serial")
	testing.expect(t, shapewindow.dialog_request_ack(&s, serial), "ack dialog")
	kind2, _, _ := shapewindow.dialog_request(&s)
	testing.expect(t, kind2 == .None, "dialog cleared after ack")

	shapewindow.dialog_result(&s, .Save_Document, p1, false, "")
	testing.expect(t, !s.dirty, "clean after save")
	testing.expect_value(t, shapewindow.current_path_string(&s), p1)
	expect_contains(t, shapewindow.status_string(&s), "Saved", "saved status")
	err: shapenodes.Error
	loaded, lok := shapenodes.graph_load_file(p1, &err)
	testing.expectf(t, lok, "saved file loads: %s", shapenodes.err_text(&err))
	if lok {
		ln := shapenodes.graph_get_node(&loaded, id)
		testing.expect(t, ln != nil && ln.kind == "number" && ln.params["value"].number == 7, "saved file has node value")
		shapenodes.graph_destroy(&loaded)
	}

	// Change param and save to the current path without another dialog.
	shapewindow.set_param_number_action(&s, id, "value", 42)
	testing.expect(t, s.dirty, "dirty after second edit")
	shapewindow.save_document(&s, false)
	kind3, _, _ := shapewindow.dialog_request(&s)
	testing.expect(t, kind3 == .None, "no dialog for save to current path")
	testing.expect(t, !s.dirty, "clean after save to path")
	loaded2, lok2 := shapenodes.graph_load_file(p1, &err)
	testing.expectf(t, lok2, "updated file loads: %s", shapenodes.err_text(&err))
	if lok2 {
		testing.expect_value(t, shapenodes.graph_get_node(&loaded2, id).params["value"].number, 42.0)
		shapenodes.graph_destroy(&loaded2)
	}

	// Failed open keeps the current graph and path, and reports an error.
	shapewindow.dialog_result(&s, .Open_Document, "tests_tmp_missing_open_file.json", false, "")
	testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "failed open keeps graph")
	testing.expect_value(t, shapenodes.graph_get_node(&s.graph, id).params["value"].number, 42.0)
	testing.expect_value(t, shapewindow.current_path_string(&s), p1)
	testing.expect(t, s.status_is_error, "failed open status is error")
	expect_contains(t, shapewindow.status_string(&s), "Could not read", "failed open message")

	// Successful open from another file replaces the graph and clears dirty.
	app_temp_graph(t, p2, "number")
	shapewindow.dialog_result(&s, .Open_Document, p2, false, "")
	testing.expect_value(t, len(s.graph.nodes), 1)
	if len(s.graph.nodes) == 1 {
		testing.expect_value(t, s.graph.nodes[0].id, "saved-1")
		testing.expect_value(t, s.graph.nodes[0].params["value"].number, 99.0)
	}
	testing.expect_value(t, shapewindow.current_path_string(&s), p2)
	testing.expect(t, !s.dirty, "clean after open")
	expect_contains(t, shapewindow.status_string(&s), "Opened", "opened status")
}

@(test)
shapenodes_app_unsaved_modal_new_open_quit_cancel_dontsave_save :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	fb := app_make_fb()
	defer delete(fb)
	p1 := "tests_tmp_app_modal_saved.json"
	_ = os.remove(p1)
	defer os.remove(p1)

	// New -> Cancel stays.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		id, _ := shapewindow.add_node(&s, "number")
		shapewindow.set_param_number_action(&s, id, "value", 5)
		shapewindow.request_new_action(&s)
		testing.expect(t, s.modal == .Confirm_Unsaved, "new dirty opens modal")
		testing.expect(t, s.pending_action == .New, "pending new")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_CANCEL_RECT, 2.0)
		testing.expect(t, s.modal == .None, "cancel closes modal")
		testing.expect(t, s.pending_action == .None, "cancel clears pending")
		expect_contains(t, shapewindow.status_string(&s), "Canceled", "cancel status")
		testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "cancel keeps graph")
	}

	// New -> Escape cancels.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		id, _ := shapewindow.add_node(&s, "number")
		shapewindow.request_new_action(&s)
		testing.expect(t, s.modal == .Confirm_Unsaved, "new opens modal")
		app_key(t, &s, fb, "escape", 2.1)
		testing.expect(t, s.modal == .None, "escape closes modal")
		testing.expect(t, s.pending_action == .None, "escape clears pending")
		testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "escape keeps graph")
		expect_contains(t, shapewindow.status_string(&s), "Canceled", "escape status")
	}

	// New -> Don't save discards and creates an empty graph.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		_, _ = shapewindow.add_node(&s, "number")
		shapewindow.request_new_action(&s)
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_DONT_SAVE_RECT, 2.2)
		testing.expect(t, s.modal == .New_Graph, "then asks what to start with")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.6)   // Empty sheet
		testing.expect(t, s.modal == .None, "dont save closes modal")
		testing.expect(t, s.pending_action == .None, "dont save clears pending")
		testing.expect_value(t, len(s.graph.nodes), 0)
		testing.expect(t, !s.dirty, "new graph clean")
		expect_contains(t, shapewindow.status_string(&s), "new empty graph", "new status")
	}

	// New -> Save with current path saves then creates the new graph.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		raw_id, _ := shapewindow.add_node(&s, "number")
		id := strings.clone(raw_id)
		defer delete(id)
		shapewindow.set_param_number_action(&s, id, "value", 5)
		shapewindow.save_document(&s, true)
		_, _, serial := shapewindow.dialog_request(&s)
		_ = shapewindow.dialog_request_ack(&s, serial)
		shapewindow.dialog_result(&s, .Save_Document, p1, false, "")
		testing.expect(t, !s.dirty, "saved baseline clean")
		shapewindow.set_param_number_action(&s, id, "value", 7)
		testing.expect(t, s.dirty, "dirty again")
		shapewindow.request_new_action(&s)
		testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .New, "new modal pending save")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.3)
		testing.expect(t, s.modal == .New_Graph, "saved, then asks what to start with")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.6)   // Empty sheet
		testing.expect(t, s.modal == .None, "save from modal closes modal")
		testing.expect(t, s.pending_action == .None, "pending new completed")
		testing.expect_value(t, len(s.graph.nodes), 0)
		testing.expect(t, !s.dirty, "new graph clean after save")
		// The file has the modified value 7.
		err: shapenodes.Error
		loaded, lok := shapenodes.graph_load_file(p1, &err)
		testing.expectf(t, lok, "modal saved file loads: %s", shapenodes.err_text(&err))
		if lok {
			testing.expect_value(t, shapenodes.graph_get_node(&loaded, id).params["value"].number, 7.0)
			shapenodes.graph_destroy(&loaded)
		}
	}

	// New -> Save with no current path opens Save dialog; cancel aborts pending action.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		id, _ := shapewindow.add_node(&s, "number")
		shapewindow.request_new_action(&s)
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.4)
		kind, _, serial := shapewindow.dialog_request(&s)
		testing.expect(t, kind == .Save_Document, "save opens save dialog")
		testing.expect(t, s.modal == .None, "modal closed while save dialog pending")
		testing.expect(t, s.pending_action == .New, "pending new preserved through save dialog")
		_ = shapewindow.dialog_request_ack(&s, serial)
		shapewindow.dialog_result(&s, .Save_Document, "", true, "")
		testing.expect(t, s.pending_action == .None, "save dialog cancel aborts pending action")
		testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "graph unchanged after save cancel")
		expect_contains(t, shapewindow.status_string(&s), "Canceled", "save cancel status")
	}

	// New -> Save with no current path succeeds then continues to new graph.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		_, _ = shapewindow.add_node(&s, "number")
		shapewindow.request_new_action(&s)
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.5)
		_, _, serial := shapewindow.dialog_request(&s)
		_ = shapewindow.dialog_request_ack(&s, serial)
		shapewindow.dialog_result(&s, .Save_Document, p1, false, "")
		testing.expect(t, s.pending_action == .None, "pending new executed after save")
		testing.expect(t, s.modal == .New_Graph, "and asks what to start with")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.6)   // Empty sheet
		testing.expect_value(t, len(s.graph.nodes), 0)
		testing.expect(t, !s.dirty, "new graph clean")
		dk, _, _ := shapewindow.dialog_request(&s)
		testing.expect(t, dk == .None, "no dialog after save")
	}

	// Open -> Don't save continues to Open dialog; successful open replaces graph.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		_, _ = shapewindow.add_node(&s, "number")
		shapewindow.request_open_action(&s)
		testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open, "open dirty modal")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_DONT_SAVE_RECT, 2.6)
		kind, _, serial := shapewindow.dialog_request(&s)
		testing.expect(t, kind == .Open_Document, "dont save open requests open dialog")
		testing.expect(t, s.pending_action == .None, "pending cleared after dont save open")
		_ = shapewindow.dialog_request_ack(&s, serial)
		shapewindow.dialog_result(&s, .Open_Document, p1, false, "")
		testing.expect_value(t, len(s.graph.nodes), 1)
		testing.expect(t, !s.dirty, "clean after open")
	}

	// Open -> Cancel stays with graph.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		id, _ := shapewindow.add_node(&s, "number")
		shapewindow.request_open_action(&s)
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_CANCEL_RECT, 2.7)
		testing.expect(t, s.modal == .None && s.pending_action == .None, "open cancel clears modal/pending")
		testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "open cancel keeps graph")
		dk, _, _ := shapewindow.dialog_request(&s)
		testing.expect(t, dk == .None, "open cancel no dialog")
	}

	// Quit -> Cancel stays; Don't save quits; Save saves then quits.
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		id, _ := shapewindow.add_node(&s, "number")
		q := shapewindow.Input{mouse_x = 400, mouse_y = 500, quit = true}
		r := shape_frame(&s, q, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.8)
		testing.expect(t, !r.quit, "dirty quit does not quit immediately")
		testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit, "quit dirty opens modal")
		app_click_rect(t, &s, fb, shapewindow.UNSAVED_CANCEL_RECT, 2.82)
		testing.expect(t, s.modal == .None && s.pending_action == .None && !s.quit_requested, "quit cancel stays")
		testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "quit cancel keeps graph")
	}
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		_, _ = shapewindow.add_node(&s, "number")
		q := shapewindow.Input{mouse_x = 400, mouse_y = 500, quit = true}
		_ = shape_frame(&s, q, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.84)
		r := app_click_rect(t, &s, fb, shapewindow.UNSAVED_DONT_SAVE_RECT, 2.86)
		testing.expect(t, r.quit, "quit dont save returns quit")
		testing.expect(t, s.modal == .None, "quit modal closed")
	}
	{
		s := shape_empty_state()
		defer shapewindow.state_destroy(&s)
		raw_id, _ := shapewindow.add_node(&s, "number")
		id := strings.clone(raw_id)
		defer delete(id)
		shapewindow.set_param_number_action(&s, id, "value", 5)
		shapewindow.save_document(&s, true)
		_, _, serial := shapewindow.dialog_request(&s)
		_ = shapewindow.dialog_request_ack(&s, serial)
		shapewindow.dialog_result(&s, .Save_Document, p1, false, "")
		shapewindow.set_param_number_action(&s, id, "value", 8)
		q := shapewindow.Input{mouse_x = 400, mouse_y = 500, quit = true}
		_ = shape_frame(&s, q, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.9)
		testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit, "quit modal with path")
		r := app_click_rect(t, &s, fb, shapewindow.UNSAVED_SAVE_RECT, 2.92)
		testing.expect(t, r.quit, "quit save saves then quits")
		err: shapenodes.Error
		loaded, lok := shapenodes.graph_load_file(p1, &err)
		testing.expectf(t, lok, "quit saved file loads: %s", shapenodes.err_text(&err))
		if lok {
			testing.expect_value(t, shapenodes.graph_get_node(&loaded, id).params["value"].number, 8.0)
			shapenodes.graph_destroy(&loaded)
		}
	}
}

@(test)
shapenodes_app_live_time_advances_and_pauses :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	inp := shapewindow.Input{mouse_x = 400, mouse_y = 500}
	// No time-dependent node: time does not advance and idle frames do not redraw.
	_ = shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0)
	r_idle := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.0)
	testing.expect(t, !r_idle.redraw, "idle without time node does not redraw")
	testing.expect_value(t, s.time, 0.0)
	testing.expect(t, !shapewindow.needs_animation(&s), "needs_animation false without time node")

	time_id, ok := shapewindow.add_node(&s, "time")
	testing.expect(t, ok, "add time node")
	testing.expect(t, shapewindow.needs_animation(&s), "needs_animation true with time node")

	// First live frame records baseline, second after enough dt advances time and redraws.
	_ = shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.0)
	r_tick := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.05)
	testing.expect(t, r_tick.redraw, "live tick redraws")
	testing.expect(t, s.time > 0 && s.time <= 0.1000001, "live time advanced within cap")
	tval, has_t := shapenodes.engine_value(&s.engine, time_id)
	testing.expect(t, has_t && tval.kind == .Number && tval.number > 0, "time node value advanced")

	// Pause by clicking the top Pause button; use small now steps so no extra tick happens.
	last_now := f32(1.05)
	pressed := shapewindow.Input{mouse_x = f32(shapewindow.TOP_PLAY_RECT.x + shapewindow.TOP_PLAY_RECT.w/2), mouse_y = f32(shapewindow.TOP_PLAY_RECT.y + shapewindow.TOP_PLAY_RECT.h/2), pressed = true, held = true}
	_ = shape_frame(&s, pressed, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, last_now + 0.005)
	released := shapewindow.Input{mouse_x = pressed.mouse_x, mouse_y = pressed.mouse_y, released = true}
	_ = shape_frame(&s, released, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, last_now + 0.01)
	testing.expect(t, !s.playing, "clicking Pause pauses live time")
	time_after_pause := s.time
	// Next frame at a much later time does not advance while paused.
	_ = shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.0)
	testing.expect_value(t, s.time, time_after_pause)
	_ = shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.0)
	r_paused_idle := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.0)
	testing.expect(t, !r_paused_idle.redraw, "idle while paused does not redraw")
	testing.expect_value(t, s.time, time_after_pause)

	// Resume by clicking Play, then live time advances again.
	play_pressed := shapewindow.Input{mouse_x = f32(shapewindow.TOP_PLAY_RECT.x + shapewindow.TOP_PLAY_RECT.w/2), mouse_y = f32(shapewindow.TOP_PLAY_RECT.y + shapewindow.TOP_PLAY_RECT.h/2), pressed = true, held = true}
	_ = shape_frame(&s, play_pressed, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.0)
	play_released := shapewindow.Input{mouse_x = play_pressed.mouse_x, mouse_y = play_pressed.mouse_y, released = true}
	_ = shape_frame(&s, play_released, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.01)
	testing.expect(t, s.playing, "clicking Play resumes live time")
	_ = shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.02) // baseline
	r_resume := shape_frame(&s, inp, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.07)
	testing.expect(t, r_resume.redraw, "resume tick redraws")
	testing.expect(t, s.time > time_after_pause, "live time advances after resume")
}
