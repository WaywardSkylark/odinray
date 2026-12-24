// SPDX-License-Identifier: GPL-2.0-or-later
// Faults seen in the real window, and what the window's look promises.
package tests

import "core:math"
import "core:os"
import "core:sync"
import "core:testing"
import shapewindow "src:shapenodes/window"
import "src:shapenodes"
import "src:ui"

@(test)
shapenodes_app_search_puts_titles_first :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	first :: proc(query: string) -> string {
		m := shapewindow.filter_node_types(query)
		return shapenodes.NODE_TYPES[m[0]].title if len(m) > 0 else ""
	}
	for want in ([?][2]string{{"and", "And"}, {"or", "Or"}, {"not", "Not"}, {"if", "If"}, {"b", "Box"}, {"form", "Bend by formula"}, {"BALL", "Ball"}, {" and ", "And"}}) {
		testing.expectf(t, first(want[0]) == want[1], "%q finds %q first, not %q", want[0], want[1], first(want[0]))
	}
	testing.expect_value(t, len(shapewindow.filter_node_types("")), len(shapenodes.NODE_TYPES))
	all := shapewindow.filter_node_types("")
	for m, i in all do testing.expect_value(t, m, i)
	// Categories and descriptions still match, after the titles.
	testing.expect(t, len(shapewindow.filter_node_types("shapes")) >= 8, "a category still matches")
}

// Drag from one x to another over a field, with that many moves between.
drag_field :: proc(s: ^shapewindow.State, fb: []u32, x0, x1, y: int, moves: int) {
	shape_frame(s, {mouse_x = f32(x0), mouse_y = f32(y), pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1)
	for i in 1 ..= moves do shape_frame(s, {mouse_x = f32(x0 + (x1 - x0) * i / moves), mouse_y = f32(y), held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1)
	shape_frame(s, {mouse_x = f32(x1), mouse_y = f32(y), released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1)
}

@(test)
shapenodes_app_drags_are_one_step :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	shapewindow.add_node(&s, "slider")
	app_settle_idle(t, &s, fb, 400, 500, 0)
	r, _ := shapewindow.settings_param_control_rect(&s, 0)
	x, w := slider_track(r, "Value")
	value :: proc(s: ^shapewindow.State, name: string) -> f64 { return shapenodes.node_param_number(shapenodes.graph_get_node(&s.graph, "slider-1"), name) }
	for step in ([2]f64{1, 0.01}) {
		shapewindow.set_param_number_action(&s, "slider-1", "step", step)
		for moves in ([2]int{8, 1}) {
			shapewindow.set_param_number_action(&s, "slider-1", "value", 0)
			shapewindow.commit_history(&s)
			steps := len(s.history.entries)
			drag_field(&s, fb, x + 3, x + w - 1, r.y + r.h / 2, moves)
			testing.expectf(t, value(&s, "value") == 1, "step %v, %d moves seen: let go at the right end gives %v", step, moves, value(&s, "value"))
			testing.expectf(t, len(s.history.entries) == steps + 1, "step %v, %d moves: %d undo steps", step, moves, len(s.history.entries) - steps)
		}
	}
	r, _ = shapewindow.settings_param_control_rect(&s, 2)   // the maximum, a number that is dragged
	for moves in ([2]int{8, 1}) {
		shapewindow.set_param_number_action(&s, "slider-1", "max", 1)
		shapewindow.commit_history(&s)
		steps := len(s.history.entries)
		drag_field(&s, fb, r.x + 10, r.x + 50, r.y + 10, moves)
		testing.expectf(t, value(&s, "max") == 3, "%d moves seen: dragged 40 pixels gives %v", moves, value(&s, "max"))
		testing.expect_value(t, len(s.history.entries), steps + 1)
	}
}

// Of a box's three visible sides, the one facing right and down is the darkest.
@(test)
shapenodes_app_shape_side_away_from_the_light_is_dark :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	box := shape_compute_ok(t, "box")
	defer shapenodes.shape_destroy(&box)
	W :: 120
	fb := make([]u32, W * W)
	defer delete(fb)
	normals := [6][3]f64{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}
	for turn in ([?][2]f64{{-35, -30}, {-50, -40}, {-55, -25}, {55, -45}, {125, -30}, {-40, -60}}) {
		shapewindow.render_shape_preview(fb, W, W, {0, 0, W, W}, box, turn[0], turn[1])
		cy, sy := math.cos(turn[0] * math.PI / 180), math.sin(turn[0] * math.PI / 180)
		cp, sp := math.cos(turn[1] * math.PI / 180), math.sin(turn[1] * math.PI / 180)
		view :: proc(n: [3]f64, cy, sy, cp, sp: f64) -> [3]f64 {
			z := -n.x * sy + n.z * cy
			return {n.x * cy + n.z * sy, n.y * cp - z * sp, n.y * sp + z * cp}
		}
		span: [2]f64
		for x in ([2]f64{-.5, .5}) do for y in ([2]f64{-.5, .5}) do for z in ([2]f64{-.5, .5}) {
			p := view({x, y, z}, cy, sy, cp, sp)
			span = {max(span.x, abs(p.x)), max(span.y, abs(p.y))}
		}
		scale := (W - 2 * W * 0.06) / (2 * max(span.x, span.y))
		best, dark, darkest := f64(-9), u32(0), u32(255)
		for n in normals {
			v := view(n, cy, sy, cp, sp)
			if v.z < 0.05 do continue
			g := fb[int(W / 2 - v.y / 2 * scale) * W + int(W / 2 + v.x / 2 * scale)] >> 8 & 255
			darkest = min(darkest, g)
			if v.x - v.y > best do best, dark = v.x - v.y, g
		}
		testing.expectf(t, dark == darkest, "turned %v: the side facing right and down is %d, the darkest %d", turn, dark, darkest)
	}
}

// At full size each title fits its node, and no input's name runs into an output's.
@(test)
shapenodes_app_titles_and_labels_fit_their_nodes :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	for &entry in shapenodes.NODE_TYPES do shapewindow.add_node(&s, entry.kind)
	for lay in shapewindow.build_scene(&s).nodes {
		testing.expectf(t, f64(ui.text_width(lay.title)) + 8 <= lay.w, "%s: the title is cut", lay.title)
		for i in 0 ..< min(len(lay.inputs), len(lay.outputs)) {
			used := 28 + ui.text_width(lay.inputs[i].label) + 8 + ui.text_width(lay.outputs[i].label)
			testing.expectf(t, f64(used) <= lay.w, "%s: %q runs into %q", lay.title, lay.inputs[i].label, lay.outputs[i].label)
		}
	}
}

@(test)
shapenodes_app_saving_adds_a_missing_ending :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	shapewindow.add_node(&s, "box")
	app_settle_idle(t, &s, fb, 400, 500, 0)
	files := [?]string{"test-ending.json", "test-ending.obj", "test-ending", "test-ending.other"}
	for f in files do os.remove(f)
	defer for f in files do os.remove(f)

	shapewindow.dialog_result(&s, .Save_Document, "test-ending", false, "")
	testing.expect(t, os.exists("test-ending.json") && !os.exists("test-ending"), "a graph gets .json")
	testing.expect_value(t, shapewindow.current_path_string(&s), "test-ending.json")
	shapewindow.save_shape_action(&s)
	shapewindow.dialog_result(&s, .Save_Shape, "test-ending", false, "")
	testing.expect(t, os.exists("test-ending.obj"), "a shape gets .obj")
	shapewindow.dialog_result(&s, .Save_Document, "test-ending.other", false, "")
	testing.expect(t, os.exists("test-ending.other"), "an ending that was typed stays")

	// The added ending hits a file: it is left alone until the answer.
	for button in ([2]ui.Rect{shapewindow.REPLACE_CANCEL_RECT, shapewindow.REPLACE_YES_RECT}) {
		testing.expect(t, os.write_entire_file("test-ending.obj", "mine") == nil, "a file in the way")
		shapewindow.save_shape_action(&s)
		shapewindow.dialog_result(&s, .Save_Shape, "test-ending", false, "")
		testing.expect_value(t, s.modal, shapewindow.Modal_Kind.Confirm_Replace)
		info, _ := os.read_entire_file("test-ending.obj", context.temp_allocator)
		testing.expect_value(t, string(info), "mine")
		app_settle_idle(t, &s, fb, 5, 5, 1)
		app_click_rect(t, &s, fb, button, 2)
		testing.expect_value(t, s.modal, shapewindow.Modal_Kind.None)
		info, _ = os.read_entire_file("test-ending.obj", context.temp_allocator)
		testing.expectf(t, (string(info) == "mine") == (button == shapewindow.REPLACE_CANCEL_RECT), "after the answer: %d bytes", len(info))
	}
	testing.expect_value(t, s.save_shape_node, "")

	// A quit that waits for the save goes on after Replace.
	shapewindow.set_input_action(&s, "box-1", "width", shapenodes.value_number(3))
	s.pending_action = .Quit
	shapewindow.dialog_result(&s, .Save_Document, "test-ending", false, "")
	testing.expect_value(t, s.modal, shapewindow.Modal_Kind.Confirm_Replace)
	app_settle_idle(t, &s, fb, 5, 5, 3)
	shape_frame(&s, {mouse_x = f32(shapewindow.REPLACE_YES_RECT.x + 5), mouse_y = f32(shapewindow.REPLACE_YES_RECT.y + 5), pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 4)
	res := shape_frame(&s, {mouse_x = f32(shapewindow.REPLACE_YES_RECT.x + 5), mouse_y = f32(shapewindow.REPLACE_YES_RECT.y + 5), released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 4)
	testing.expect(t, res.quit && !s.dirty, "saved, then quit")
}

// The example is all in view, working, and no node lies on another.
@(test)
shapenodes_app_spiral_tower_opens_uncovered :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shapewindow.state_init()
	defer shapewindow.state_destroy(&s)
	testing.expect(t, s.last_result.ok && !s.dirty, "without errors, and nothing to save")
	nodes := shapewindow.build_scene(&s).nodes
	testing.expect_value(t, len(nodes), 13)
	for a, i in nodes {
		r, _ := shapewindow.node_screen_rect(&s, a.id)
		testing.expectf(t, ui.intersect(r, shapewindow.CANVAS_RECT) == r, "%s is in view when opened: %v", a.id, r)
		for b in nodes[i + 1:] do testing.expectf(t, a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y, "%s covers %s", a.id, b.id)
	}
}
