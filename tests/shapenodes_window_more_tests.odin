// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:sync"
import "core:strings"
import "core:math"
import shapewindow "src:shapenodes/window"
import "src:shapenodes"
import "src:ui"

join_lines :: proc(lines: []string) -> string {
	b := strings.builder_make()
	for line, i in lines {
		if i > 0 do strings.write_byte(&b, ' ')
		strings.write_string(&b, line)
	}
	out := strings.clone(strings.to_string(b))
	strings.builder_destroy(&b)
	return out
}

find_param_index :: proc(entry: ^shapenodes.Node_Type, name: string) -> int {
	if entry == nil do return -1
	for p, i in entry.params {
		if p.name == name do return i
	}
	return -1
}

// Slider track geometry inside a settings number control, mirroring ui.slider.
slider_track :: proc(control: ui.Rect, label: string) -> (tx, tw: int) {
	name_w := ui.slider_name_width(label)
	tx = control.x + name_w + ui.PAD
	tw = max(control.w - name_w - ui.SLIDER_VALUE_W - 2 * ui.PAD, 8)
	return tx, tw
}

expected_slider_value :: proc(px, tx, tw: int, min_v, max_v, step: f64) -> f64 {
	raw := clamp(min_v + (f64(px - tx) / f64(tw)) * (max_v - min_v), min_v, max_v)
	if step > 0 {
		raw = clamp(min_v + math.round((raw - min_v) / step) * step, min_v, max_v)
	}
	return raw
}

@(test)
shapenodes_app_stale_frame_extra_redraw_after_add :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	// Trigger an add entirely from input: focus search, type, press Enter.
	app_click_rect(t, &s, fb, shapewindow.SEARCH_FIELD_RECT, 0.1)
	rt := app_type_text(t, &s, fb, "number", 0.12)
	testing.expect(t, rt.redraw, "typing search redraws")
	ra := app_key(t, &s, fb, "enter", 0.14)
	testing.expect(t, ra.redraw, "add action frame redraws")
	testing.expect_value(t, len(s.graph.nodes), 1)
	if len(s.graph.nodes) == 0 {
		return
	}
	id := strings.clone(s.graph.nodes[0].id)
	defer delete(id)
	testing.expect_value(t, s.graph.nodes[0].kind, "number")

	// The next frame has zero input/activity and must redraw once more to present the new node.
	idle := shapewindow.Input{mouse_x = f32(s.ctx.pointer.x), mouse_y = f32(s.ctx.pointer.y)}
	r_present := shape_frame(&s, idle, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.16)
	testing.expect(t, r_present.redraw, "next idle frame after add redraws to present the new node")
	// The frame after that is truly idle and must not redraw.
	r_idle := shape_frame(&s, idle, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.18)
	testing.expect(t, !r_idle.redraw, "following idle frame does not redraw")

	// Added node exists in the graph and has a visible layout rect inside the canvas.
	testing.expect(t, shapenodes.graph_get_node(&s.graph, id) != nil, "added node exists in graph")
	r, rok := shapewindow.node_screen_rect(&s, id)
	testing.expect(t, rok, "added node has a screen rect")
	testing.expectf(t, r.w > 10 && r.h > 10, "added node rect is non-empty: %v", r)
	testing.expect(t, r.x >= shapewindow.CANVAS_X && r.x < shapewindow.CANVAS_X + shapewindow.CANVAS_W &&
		r.y >= shapewindow.CANVAS_Y && r.y < shapewindow.CANVAS_Y + shapewindow.CANVAS_H,
		"added node is laid out inside the canvas")
}

@(test)
shapenodes_app_f64_param_typing_and_drag :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	raw, ok := shapewindow.add_node(&s, "number")
	testing.expect(t, ok, "add number node")
	id := strings.clone(raw)
	defer delete(id)
	control, cok := shapewindow.settings_param_control_rect(&s, 0)
	testing.expect(t, cok, "number value control rect")

	// Typing 0.1 must store exactly f64(0.1) and serialize as "0.1".
	rx := f32(control.x + 100)
	ry := f32(control.y + control.h / 2)
	app_click_at(t, &s, fb, rx, ry, 0.2)
	app_type_text(t, &s, fb, "0.1", 0.22)
	app_key(t, &s, fb, "enter", 0.24)
	node := shapenodes.graph_get_node(&s.graph, id)
	testing.expect(t, node != nil, "number node exists")
	if node != nil {
		got := shapenodes.node_param_number(node, "value")
		testing.expectf(t, got == 0.1, "typed value is exactly f64(0.1): got %.17g (%v)", got, got == 0.1)
		testing.expect(t, got != f64(f32(0.1)), "typed value is not the f32-rounded double")
	}
	json := shapenodes.graph_to_json(&s.graph)
	defer delete(json)
	expect_contains(t, json, "\"value\":0.1", "JSON value 0.1")
	testing.expect(t, !strings.contains(json, "0.10000000149011612"), "JSON does not contain f32-rounded 0.1")

	// Dragging the number field by a known pixel delta gives round numbers (per_pixel = 0.05).
	shapewindow.set_param_number_action(&s, id, "value", 0)
	start_value := f64(0)
	delta_px := 3
	px := f32(control.x + 10)
	py := f32(control.y + control.h / 2)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = px, mouse_y = py, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.3)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = px + f32(delta_px), mouse_y = py, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.32)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = px + f32(delta_px), mouse_y = py, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.34)
	expected := start_value + f64(delta_px) * f64(0.05)
	expected_f32 := f64(f32(start_value) + f32(delta_px) * f32(0.05))
	got_drag := shapenodes.node_param_number(shapenodes.graph_get_node(&s.graph, id), "value")
	testing.expectf(t, abs(got_drag - expected) < 1e-15, "dragged value is a round number: got %.17g want %.17g", got_drag, expected)
	testing.expect(t, got_drag != expected_f32, "dragged value is not the f32-rounded result")
}

@(test)
shapenodes_app_slider_node_dynamic_min_max_step :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	raw, ok := shapewindow.add_node(&s, "slider")
	testing.expect(t, ok, "add slider node")
	id := strings.clone(raw)
	defer delete(id)
	shapewindow.set_param_number_action(&s, id, "min", 10)
	shapewindow.set_param_number_action(&s, id, "max", 20)
	shapewindow.set_param_number_action(&s, id, "step", 0.5)

	control, cok := shapewindow.settings_param_control_rect(&s, 0)
	testing.expect(t, cok, "slider value control rect")
	tx, tw := slider_track(control, "Value")
	cy := f32(control.y + control.h / 2)
	click_x := tx + tw / 2
	app_click_at(t, &s, fb, f32(click_x), cy, 0.2)
	v1 := shapenodes.node_param_number(shapenodes.graph_get_node(&s.graph, id), "value")
	testing.expect(t, v1 >= 10 && v1 <= 20, "slider value is within the node range [10,20]")
	testing.expectf(t, math.abs(v1 / 0.5 - math.round(v1 / 0.5)) <= 1e-12,
		"slider value %v is a multiple of 0.5", v1)
	expected1 := expected_slider_value(click_x, tx, tw, 10, 20, 0.5)
	expect_f64_close(t, v1, expected1, 1e-12, "first range mapping")
	testing.expect(t, v1 != 0.5, "slider is not stuck at the old 0..1 default")

	// Change min/max/step: the same screen position maps into the new range differently.
	shapewindow.set_param_number_action(&s, id, "min", 20)
	shapewindow.set_param_number_action(&s, id, "max", 40)
	shapewindow.set_param_number_action(&s, id, "step", 0.25)
	control2, cok2 := shapewindow.settings_param_control_rect(&s, 0)
	testing.expect(t, cok2, "slider value control rect after range change")
	tx2, tw2 := slider_track(control2, "Value")
	cy2 := f32(control2.y + control2.h / 2)
	click_x2 := tx2 + tw2 / 2
	app_click_at(t, &s, fb, f32(click_x2), cy2, 0.3)
	v2 := shapenodes.node_param_number(shapenodes.graph_get_node(&s.graph, id), "value")
	testing.expect(t, v2 >= 20 && v2 <= 40, "slider value is within the node range [20,40]")
	testing.expectf(t, math.abs(v2 / 0.25 - math.round(v2 / 0.25)) <= 1e-12,
		"slider value %v is a multiple of 0.25", v2)
	expected2 := expected_slider_value(click_x2, tx2, tw2, 20, 40, 0.25)
	expect_f64_close(t, v2, expected2, 1e-12, "second range mapping")
	testing.expect(t, v2 != v1, "changing min/max changes the mapping")

	// Drag from 20% to 75% of the track.
	x0 := tx2 + (tw2 * 20) / 100
	x1 := tx2 + (tw2 * 75) / 100
	_ = shape_frame(&s, shapewindow.Input{mouse_x = f32(x0), mouse_y = cy2, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.34)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = f32(x1), mouse_y = cy2, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.36)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = f32(x1), mouse_y = cy2, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.38)
	v3 := shapenodes.node_param_number(shapenodes.graph_get_node(&s.graph, id), "value")
	expected3 := expected_slider_value(x1, tx2, tw2, 20, 40, 0.25)
	expect_f64_close(t, v3, expected3, 1e-12, "dragged slider mapping")
	testing.expect(t, v3 >= 20 && v3 <= 40, "dragged slider value in range")
	testing.expectf(t, math.abs(v3 / 0.25 - math.round(v3 / 0.25)) <= 1e-12,
		"dragged slider value %v is a multiple of 0.25", v3)

	// Clicking at the right end of the track reaches max.
	xmax := tx2 + tw2 - 1
	app_click_at(t, &s, fb, f32(xmax), cy2, 0.42)
	v4 := shapenodes.node_param_number(shapenodes.graph_get_node(&s.graph, id), "value")
	expect_f64_close(t, v4, 40.0, 1e-12, "slider right end reaches max")
}

@(test)
shapenodes_app_search_list_scroll_wheel_scrollbar_rows :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)

	matches := shapewindow.filter_node_types("", context.allocator)
	defer delete(matches)
	testing.expect_value(t, len(matches), 19)
	testing.expect_value(t, len(shapenodes.NODE_TYPES), 19)
	testing.expect_value(t, shapewindow.search_visible_rows(), 5)
	testing.expect_value(t, shapewindow.SEARCH_VISIBLE_ROWS, 5)
	last_kind := shapenodes.NODE_TYPES[matches[len(matches) - 1]].kind
	testing.expect_value(t, last_kind, "output")

	cx := f32(shapewindow.SEARCH_LIST_RECT.x + 60)
	cy := f32(shapewindow.SEARCH_LIST_RECT.y + 60)

	// Wheel over the list scrolls down through the matches.
	// Input.wheel is positive away from you, so wheel down is negative.
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, wheel = -1}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.1)
	testing.expect_value(t, s.search_scroll, 1)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, wheel = -2}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.12)
	testing.expect_value(t, s.search_scroll, 3)
	first_kind_before := shapenodes.NODE_TYPES[matches[0]].kind
	first_kind_now := shapenodes.NODE_TYPES[matches[s.search_scroll]].kind
	testing.expect(t, first_kind_now != first_kind_before, "wheel scroll changes the visible rows")

	// Clicking row 1 after scrolling adds matches[scroll + 1].
	expected_click_kind := shapenodes.NODE_TYPES[matches[s.search_scroll + 1]].kind
	n_before := len(s.graph.nodes)
	app_click_rect(t, &s, fb, shapewindow.search_row_rect(1), 0.2)
	testing.expect_value(t, len(s.graph.nodes), n_before + 1)
	if len(s.graph.nodes) == n_before + 1 {
		testing.expect_value(t, s.graph.nodes[len(s.graph.nodes) - 1].kind, expected_click_kind)
	}
	testing.expect_value(t, s.search_scroll, 0)

	// Scroll to the end: the last kind (Output) is the last visible row.
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, wheel = -100}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.3)
	max_scroll := shapewindow.search_max_scroll(len(matches))
	testing.expect_value(t, max_scroll, 14)
	testing.expect_value(t, s.search_scroll, max_scroll)
	last_visible_match := s.search_scroll + shapewindow.search_visible_rows() - 1
	testing.expect(t, last_visible_match >= 0 && last_visible_match < len(matches), "last visible row exists")
	if last_visible_match >= 0 && last_visible_match < len(matches) {
		testing.expect_value(t, shapenodes.NODE_TYPES[matches[last_visible_match]].kind, "output")
	}
	// Clicking the last visible row adds Output.
	n_before_out := len(s.graph.nodes)
	app_click_rect(t, &s, fb, shapewindow.search_row_rect(shapewindow.search_visible_rows() - 1), 0.35)
	testing.expect_value(t, len(s.graph.nodes), n_before_out + 1)
	if len(s.graph.nodes) == n_before_out + 1 {
		testing.expect_value(t, s.graph.nodes[len(s.graph.nodes) - 1].kind, "output")
	}

	// Scrollbar helpers exist; dragging the thumb and clicking the track change scroll.
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, wheel = 100}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.4)
	testing.expect_value(t, s.search_scroll, 0)
	track := shapewindow.search_scrollbar_track_rect()
	thumb0 := shapewindow.search_scrollbar_thumb_rect(&s, len(matches))
	testing.expect(t, track.w > 0 && track.h > 0, "scrollbar track rect is non-empty")
	testing.expect(t, thumb0.w > 0 && thumb0.h > 0, "scrollbar thumb rect is non-empty")
	testing.expect(t, thumb0.x == track.x && thumb0.y >= track.y && thumb0.y + thumb0.h <= track.y + track.h,
		"scrollbar thumb sits inside the track")

	tx := f32(track.x + track.w / 2)
	ty := f32(thumb0.y + thumb0.h / 2)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = tx, mouse_y = ty, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.42)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = tx, mouse_y = ty + 60, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.44)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = tx, mouse_y = ty + 60, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.46)
	scroll_after_drag := s.search_scroll
	testing.expect(t, scroll_after_drag > 0, "dragging scrollbar thumb scrolls down")
	testing.expect(t, scroll_after_drag <= max_scroll, "dragging scrollbar stays within bounds")

	app_click_at(t, &s, fb, tx, f32(track.y + track.h - 4), 0.5)
	testing.expect(t, s.search_scroll > scroll_after_drag, "clicking the scrollbar track scrolls further")
	testing.expect(t, s.search_scroll <= max_scroll, "scrollbar click stays within bounds")

	// Query change clamps/resets scroll back.
	app_click_rect(t, &s, fb, shapewindow.SEARCH_FIELD_RECT, 0.6)
	app_type_text(t, &s, fb, "time", 0.62)
	testing.expect_value(t, s.search_scroll, 0)
	time_matches := shapewindow.filter_node_types("time", context.allocator)
	defer delete(time_matches)
	testing.expect(t, len(time_matches) > 0, "time query matches at least one kind")
	testing.expect(t, s.search_scroll <= shapewindow.search_max_scroll(len(time_matches)), "query change clamps scroll")
}

@(test)
shapenodes_app_formula_settings_layout_and_edit :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	app_settle_idle(t, &s, fb, 400, 500, 0)
	idle := shapewindow.Input{mouse_x = 400, mouse_y = 500}

	// Bend by formula: whole description, formula label above a full-width multi-line box.
	bend_raw, bend_ok := shapewindow.add_node(&s, "bendFormula")
	testing.expect(t, bend_ok, "add bend node")
	bend_id := strings.clone(bend_raw)
	defer delete(bend_id)
	_ = shape_frame(&s, idle, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.1)
	bend_entry := shapenodes.get_node_type("bendFormula")
	bend_lines := shapewindow.settings_description_lines(&s, context.allocator)
	defer delete(bend_lines)
	testing.expectf(t, len(bend_lines) > 2, "bend description wraps to the whole text: %d lines", len(bend_lines))
	bend_joined := join_lines(bend_lines)
	defer delete(bend_joined)
	testing.expect_value(t, bend_joined, bend_entry.description)
	expect_contains(t, bend_joined, "count for the number of points", "bend description keeps its names part")
	bend_fi := find_param_index(bend_entry, "formula")
	testing.expect(t, bend_fi >= 0, "bend has a formula param")
	bend_row, bend_row_ok := shapewindow.settings_param_row_rect(&s, bend_fi)
	bend_box, bend_box_ok := shapewindow.settings_formula_box_rect(&s, bend_fi)
	bend_ctrl, bend_ctrl_ok := shapewindow.settings_param_control_rect(&s, bend_fi)
	testing.expect(t, bend_row_ok && bend_box_ok && bend_ctrl_ok, "bend formula rect helpers")
	testing.expect(t, bend_box == bend_ctrl, "formula box is the param control rect")
	testing.expectf(t, bend_box.y >= bend_row.y + 10, "formula label sits above the box: row.y=%d box.y=%d", bend_row.y, bend_box.y)
	testing.expect_value(t, bend_box.w, shapewindow.SETTINGS_INNER_W)
	testing.expect(t, bend_box.w > shapewindow.PARAM_CONTROL_W, "formula box is full panel width")
	testing.expectf(t, bend_box.h > 20, "formula box is multi-line: height %d", bend_box.h)
	testing.expect_value(t, s.ctx.labels_cut, 0)

	// A long formula wraps completely inside the visible lines.
	{
		formula := "[x + 0.25 * sin(y * 3 + t) * cos(z * 2 + t * 0.5), y + 0.1 * noise(x * 4, z * 4, 7), z + 0.25 * cos(y * 3 + t)]"
		cols := max(1, (bend_box.w - 2 * shapewindow.TEXT_PARAM_BOX_PAD_X) / ui.GLYPH_W)
		visible_lines := max(1, (bend_box.h - 2 * shapewindow.TEXT_PARAM_BOX_PAD_Y) / shapewindow.TEXT_PARAM_LINE_H)
		testing.expect(t, len(formula) > cols, "the formula is long enough to wrap")
		shapewindow.set_param_text_action(&s, bend_id, "formula", formula)
		_ = shape_frame(&s, idle, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.3)
		wrapped := shapewindow.wrap_text(formula, cols, 1000, context.allocator)
		defer delete(wrapped)
		joined := join_lines(wrapped)
		defer delete(joined)
		testing.expect_value(t, joined, formula)
		testing.expectf(t, len(wrapped) > 1 && len(wrapped) <= visible_lines, "%d wrapped lines, %d visible", len(wrapped), visible_lines)
		testing.expect_value(t, s.ctx.labels_cut, 0)
		shapewindow.set_param_text_action(&s, bend_id, "formula", "[x, y, z]")
	}

	// Editing via the multi-line box: type updates live, backspace edits, Escape cancels,
	// Enter commits.
	shapewindow.select_node_by_id(&s, bend_id, false)
	_ = shape_frame(&s, idle, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.4)
	bend := shapenodes.graph_get_node(&s.graph, bend_id)
	testing.expect_value(t, shapenodes.node_param_text(bend, "formula"), "[x, y, z]")
	box, box_ok := shapewindow.settings_formula_box_rect(&s, bend_fi)
	testing.expect(t, box_ok, "bend formula box rect for editing")
	app_click_rect(t, &s, fb, box, 0.42)
	app_type_text(t, &s, fb, "x + 1", 0.44)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + 1")
	app_key(t, &s, fb, "backspace", 0.46)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + ")
	app_key(t, &s, fb, "escape", 0.48)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "[x, y, z]")
	testing.expect(t, !s.edit_active, "escape clears edit state")

	app_click_rect(t, &s, fb, box, 0.5)
	app_type_text(t, &s, fb, "x + 5", 0.52)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + 5")
	app_key(t, &s, fb, "enter", 0.54)
	testing.expect_value(t, shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, bend_id), "formula"), "x + 5")
	testing.expect(t, !s.edit_active, "enter commits and ends the edit")
	testing.expect_value(t, s.ctx.labels_cut, 0)
}

@(test)
shapenodes_app_top_bar_title_gap_and_no_overlap :: proc(t: ^testing.T) {
	title_end := 10 + ui.text_width(shapewindow.TITLE)
	gap := shapewindow.TOP_NEW_RECT.x - title_end
	testing.expectf(t, gap >= 8, "the title has a clear gap before New: end=%d new.x=%d gap=%d",
		title_end, shapewindow.TOP_NEW_RECT.x, gap)

	rects := []ui.Rect{
		shapewindow.TOP_NEW_RECT, shapewindow.TOP_OPEN_RECT, shapewindow.TOP_SAVE_RECT, shapewindow.TOP_SAVE_AS_RECT,
		shapewindow.TOP_UNDO_RECT, shapewindow.TOP_REDO_RECT, shapewindow.TOP_DELETE_RECT, shapewindow.TOP_PLAY_RECT,
		shapewindow.TOP_UPDATE_RECT, shapewindow.TOP_ADD_RECT,
	}
	for r, i in rects {
		testing.expectf(t, r.w > 0 && r.h > 0, "toolbar rect %d non-empty: %v", i, r)
		testing.expectf(t, r.x >= 0 && r.x + r.w <= shapewindow.WINDOW_W, "toolbar rect %d within window: %v", i, r)
		if i + 1 < len(rects) {
			next := rects[i + 1]
			testing.expectf(t, r.x + r.w <= next.x, "toolbar rects %d and %d do not overlap: %v %v", i, i + 1, r, next)
		}
	}
	time_end := shapewindow.TOP_PLAY_RECT.x + shapewindow.TOP_PLAY_RECT.w + 8 + ui.text_width("Time: 99999.00 s")
	testing.expectf(t, time_end <= shapewindow.TOP_UPDATE_RECT.x, "the time ends at %d, Update object starts at %d", time_end, shapewindow.TOP_UPDATE_RECT.x)
}
