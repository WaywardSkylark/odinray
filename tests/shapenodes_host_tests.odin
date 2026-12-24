// SPDX-License-Identifier: GPL-2.0-or-later
// What the shape nodes window tells the program that shows it, and takes from it.
package tests

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import "src:shapenodes"
import shapewindow "src:shapenodes/window"
import "src:ui"

@(private = "file")
Bench :: struct {
	s:  shapewindow.State,
	fb: []u32,
}

@(private = "file")
bench_make :: proc() -> ^Bench {
	b := new(Bench)
	b.s = shapewindow.state_init()
	b.fb = make([]u32, shapewindow.WINDOW_W * shapewindow.WINDOW_H)
	step(b)
	return b
}

@(private = "file")
bench_free :: proc(b: ^Bench) {
	shapewindow.state_destroy(&b.s)
	delete(b.fb)
	free(b)
}

@(private = "file")
step :: proc(b: ^Bench, input := shapewindow.Input{mouse_x = -9, mouse_y = -9}, now := f32(0)) -> bool {
	return shapewindow.frame(&b.s, input, b.fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now)
}

@(private = "file")
click :: proc(b: ^Bench, r: ui.Rect, now := f32(0)) -> bool {
	x, y := f32(r.x + r.w / 2), f32(r.y + r.h / 2)
	step(b, {mouse_x = x, mouse_y = y}, now)
	first := step(b, {mouse_x = x, mouse_y = y, pressed = true, held = true}, now)
	return step(b, {mouse_x = x, mouse_y = y, released = true}, now) || first
}

// Presses a front slider at a part of its row and lets go.
@(private = "file")
pull_slider :: proc(b: ^Bench, index: int, part: f32) {
	r := shapewindow.front_slider_rect(index)
	x, y := f32(r.x) + f32(r.w) * part, f32(r.y + r.h / 2)
	step(b, {mouse_x = x, mouse_y = y, pressed = true, held = true})
	step(b, {mouse_x = x, mouse_y = y, released = true})
}

@(private = "file")
BOX :: `{"version":1,"nodes":[{"id":"b","kind":"box","x":0,"y":0,"inputs":{"width":WIDTH}},{"id":"o","kind":"output","x":300,"y":0}],"edges":[{"from":{"node":"b","port":"shape"},"to":{"node":"o","port":"value"}}]}`

@(private = "file")
box_graph :: proc(width: string) -> string {
	out, _ := strings.replace(BOX, "WIDTH", width, 1, context.temp_allocator)
	return out
}

@(private = "file")
SWAYING :: `{"version":1,"nodes":[{"id":"b","kind":"box","x":0,"y":0},{"id":"f","kind":"bendFormula","x":200,"y":0,"params":{"formula":"[x + t, y, z]"}},{"id":"o","kind":"output","x":400,"y":0}],"edges":[{"from":{"node":"b","port":"shape"},"to":{"node":"f","port":"shape"}},{"from":{"node":"f","port":"shape"},"to":{"node":"o","port":"value"}}]}`

@(test)
shapenodes_host_first_screen_is_the_tower_with_three_sliders :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	shape, error := shapewindow.finished_shape(&b.s)
	testing.expect_value(t, error, "")
	testing.expect(t, len(shape.faces) > 200, "a tower")
	testing.expect_value(t, shapewindow.graph_name(&b.s), "Spiral tower")
	testing.expect(t, !b.s.dirty, "nothing to save yet")
	names := [3]string{"height", "turn", "steps"}
	for id, i in names {
		before := shapenodes.node_param_number(shapenodes.graph_get_node(&b.s.graph, id), "value")
		version := shapewindow.shape_version(&b.s)
		pull_slider(b, i, 0.7)
		after := shapenodes.node_param_number(shapenodes.graph_get_node(&b.s.graph, id), "value")
		testing.expectf(t, after != before, "%s moves from %v", id, before)
		testing.expectf(t, shapewindow.shape_version(&b.s) > version, "%s gives another shape", id)
	}
	testing.expect_value(t, len(b.s.history.entries), 4)   // one undo step for each pull
	testing.expect(t, b.s.dirty, "now there is")
}

@(test)
shapenodes_host_buttons_leave_a_request :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	request, shape, name := shapewindow.take_shape_request(&b.s)
	testing.expect_value(t, request, shapewindow.Shape_Request.None)

	click(b, shapewindow.TOP_UPDATE_RECT)
	request, _, _ = shapewindow.take_shape_request(&b.s)
	testing.expect_value(t, request, shapewindow.Shape_Request.None)
	expect_contains(t, b.s.ctx.tooltip_text, "does not belong to an object yet", "why Update object is grey")

	click(b, shapewindow.TOP_ADD_RECT)
	request, shape, name = shapewindow.take_shape_request(&b.s)
	testing.expect_value(t, request, shapewindow.Shape_Request.Add_To_Scene)
	testing.expect(t, shapenodes.is_valid_shape(shape) && len(shape.faces) > 0, "with its shape")
	testing.expect_value(t, name, "Spiral tower")
	request, _, _ = shapewindow.take_shape_request(&b.s)
	testing.expect_value(t, request, shapewindow.Shape_Request.None)

	shapewindow.set_linked(&b.s, "Tower 1")
	testing.expect(t, shapewindow.needs_redraw(&b.s), "a new link redraws the buttons")
	step(b)
	click(b, shapewindow.TOP_UPDATE_RECT)
	request, shape, _ = shapewindow.take_shape_request(&b.s)
	testing.expect_value(t, request, shapewindow.Shape_Request.Update_Object)
	testing.expect_value(t, shapewindow.linked_name(&b.s), "Tower 1")

	// Without a shape neither button does anything, and both say why.
	shapewindow.start_graph(&b.s, false)
	testing.expect_value(t, shapewindow.linked_name(&b.s), "")
	shapewindow.set_linked(&b.s, "Tower 1")
	step(b)
	for r in ([]ui.Rect{shapewindow.TOP_UPDATE_RECT, shapewindow.TOP_ADD_RECT}) {
		click(b, r)
		request, _, _ = shapewindow.take_shape_request(&b.s)
		testing.expect_value(t, request, shapewindow.Shape_Request.None)
		expect_contains(t, b.s.ctx.tooltip_text, "Add an Output node", "why the button is grey")
	}
}

@(test)
shapenodes_host_version_goes_up_only_with_the_shape :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	v := shapewindow.shape_version(s)
	shapewindow.select_node_by_id(s, "column")
	node := shapenodes.graph_get_node(&s.graph, "column")
	node.x += 5
	shapewindow.commit_history(s)
	step(b)
	testing.expect_value(t, shapewindow.shape_version(s), v)
	shapewindow.add_node(s, "ball")   // not connected to anything
	testing.expect_value(t, shapewindow.shape_version(s), v)
	shapewindow.set_input_action(s, "column", "sides", shapenodes.value_number(5))
	testing.expect_value(t, shapewindow.shape_version(s), v + 1)
	shapewindow.set_input_action(s, "column", "sides", shapenodes.value_number(1))
	testing.expect_value(t, shapewindow.shape_version(s), v + 2)
	shape, error := shapewindow.finished_shape(s)
	testing.expect(t, len(shape.faces) == 0 && error != "", "no shape, and a reason")
	shapewindow.do_undo(s)
	testing.expect_value(t, shapewindow.shape_version(s), v + 3)

	// What a scene could not hold does not leave the window.
	ok, _ := shapewindow.open_graph(s, box_graph("9000000"), "Far")
	testing.expect(t, ok, "it opens")
	click(b, shapewindow.UNSAVED_DONT_SAVE_RECT)
	_, error = shapewindow.finished_shape(s)
	testing.expect_value(t, error, "The shape is too big for a scene.")
}

@(test)
shapenodes_host_graph_goes_out_and_comes_back :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	pull_slider(b, 0, 0.8)
	kept := strings.clone(shapewindow.graph_text(s), context.temp_allocator)
	testing.expect(t, shapewindow.unsaved(s), "not yet kept")
	shapewindow.set_kept(s, true)
	testing.expect(t, !shapewindow.unsaved(s), "kept by the host needs no question")

	number := shapewindow.graph_number(s)
	ok, message := shapewindow.open_graph(s, box_graph("3"), "Crate")
	testing.expect(t, ok && message == "", message)
	testing.expect_value(t, shapewindow.graph_number(s), number + 1)
	testing.expect(t, shapewindow.needs_redraw(s), "another graph is drawn")
	testing.expect_value(t, shapewindow.graph_name(s), "Crate")
	shape, _ := shapewindow.finished_shape(s)
	testing.expect_value(t, len(shape.faces), 6)
	testing.expect_value(t, shape.points[0].x, -1.5)

	ok, _ = shapewindow.open_graph(s, kept, "Tower 1")
	testing.expect(t, ok, "and back")
	testing.expect_value(t, shapewindow.graph_text(s), kept)

	// With changes, the question comes first; Cancel keeps the graph.
	pull_slider(b, 0, 0.5)
	number = shapewindow.graph_number(s)
	for r in ([]ui.Rect{shapewindow.UNSAVED_CANCEL_RECT, shapewindow.UNSAVED_DONT_SAVE_RECT}) {
		ok, _ = shapewindow.open_graph(s, box_graph("2"), "Crate")
		testing.expect(t, ok && s.modal == .Confirm_Unsaved, "it asks")
		testing.expect_value(t, shapewindow.graph_number(s), number)
		again, why := shapewindow.open_graph(s, kept, "Other")
		testing.expect(t, !again && why != "", "one question at a time")
		step(b)
		click(b, r)
		testing.expect_value(t, s.modal, shapewindow.Modal_Kind.None)
	}
	testing.expect_value(t, shapewindow.graph_number(s), number + 1)
	testing.expect_value(t, shapewindow.graph_name(s), "Crate")

	shapewindow.show_message(s, "Tower 1 has its new shape")
	testing.expect(t, shapewindow.needs_redraw(s), "a message is drawn")
	testing.expect_value(t, shapewindow.status_string(s), "Tower 1 has its new shape")
}

// The host asks to close: once the question is answered frame says so, a single time.
@(test)
shapenodes_host_closes_after_the_question :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	QUIT :: shapewindow.Input{mouse_x = -9, mouse_y = -9, quit = true}
	testing.expect(t, step(b, QUIT), "nothing to ask")
	pull_slider(b, 1, 0.7)
	testing.expect(t, !step(b, QUIT), "it asks")
	testing.expect(t, !click(b, shapewindow.UNSAVED_CANCEL_RECT), "Cancel stays")
	testing.expect(t, !step(b, QUIT), "it asks again")
	testing.expect(t, click(b, shapewindow.UNSAVED_DONT_SAVE_RECT), "Don't save closes")
	testing.expect(t, !step(b), "told once")
}

@(test)
shapenodes_host_new_asks_what_to_start_with :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	for c in ([]struct {button: ui.Rect, nodes: int, number: u64}{
		{shapewindow.UNSAVED_CANCEL_RECT, 13, 0}, {shapewindow.UNSAVED_SAVE_RECT, 0, 1}, {shapewindow.UNSAVED_DONT_SAVE_RECT, 13, 1},
	}) {
		number := shapewindow.graph_number(&b.s)
		click(b, shapewindow.TOP_NEW_RECT)
		testing.expect_value(t, b.s.modal, shapewindow.Modal_Kind.New_Graph)
		step(b)
		click(b, c.button)
		testing.expect_value(t, b.s.modal, shapewindow.Modal_Kind.None)
		testing.expect_value(t, len(b.s.graph.nodes), c.nodes)
		testing.expect_value(t, shapewindow.graph_number(&b.s), number + c.number)
	}
}

// The object has the shape of one moment: playing does not change it, choosing another does.
@(test)
shapenodes_host_playing_leaves_the_object_alone :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	ok, _ := shapewindow.open_graph(s, SWAYING, "Swaying")
	testing.expect(t, ok, "opens")
	step(b, now = 1)
	v := shapewindow.shape_version(s)
	for i in 1 ..= 20 do step(b, now = 1 + f32(i) * 0.05)
	testing.expect(t, s.time > 0.8, "it played")
	shown, _ := shapenodes.engine_value(&s.engine, "o")
	testing.expect(t, shown.shape.points[0].x > 0, "the sheet shows it moving")
	shape, _ := shapewindow.finished_shape(s)
	testing.expect_value(t, shape.points[0].x, -0.5)
	testing.expect_value(t, shapewindow.shape_version(s), v)
	testing.expect(t, !s.dirty, "playing changes nothing to save")

	shapewindow.toggle_play(s)
	click(b, shapewindow.MOMENT_NOW_RECT, 2)
	testing.expect(t, s.graph.moment > 0.8 && s.dirty, "the moment shown is chosen")
	shape, _ = shapewindow.finished_shape(s)
	testing.expectf(t, abs(shape.points[0].x - (s.graph.moment - 0.5)) < 1e-9, "the shape at %v starts at %v", s.graph.moment, shape.points[0].x)
	testing.expect(t, shapewindow.shape_version(s) > v, "a new shape")

	// The moment goes into the text with the rest.
	moment := s.graph.moment
	text := strings.clone(shapewindow.graph_text(s), context.temp_allocator)
	shapewindow.set_kept(s, true)
	shapewindow.open_graph(s, text, "Again")
	testing.expect_value(t, s.graph.moment, moment)
	shapewindow.do_undo(s)
	testing.expect_value(t, s.graph.moment, moment)
}

// Nodes this window does not have are named and left out; the rest stays and works.
@(test)
shapenodes_host_left_out_nodes_are_named :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	text := `{"version":1,"nodes":[{"id":"p","kind":"pictureFormula"},{"id":"l","kind":"blur"},{"id":"b","kind":"box"},{"id":"o","kind":"output","x":300}],
		"edges":[{"from":{"node":"p","port":"picture"},"to":{"node":"l","port":"picture"}},{"from":{"node":"b","port":"shape"},"to":{"node":"o","port":"value"}}]}`
	ok, message := shapewindow.open_graph(s, text, "Old")
	testing.expect(t, ok, message)
	expect_contains(t, message, "pictureFormula", "names the first")
	expect_contains(t, message, "blur", "names the second")
	testing.expect_value(t, len(s.graph.nodes), 2)
	testing.expect_value(t, len(s.graph.edges), 1)
	testing.expect(t, s.dirty, "saving it would lose them: it counts as changed")
	_, error := shapewindow.finished_shape(s)
	testing.expect_value(t, error, "")
}

// Whatever the text is: no crash, no hang, a message when it is refused, and the open graph stays.
@(test)
shapenodes_host_damaged_text_is_refused_plainly :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	tower := shapenodes.SPIRAL_TOWER
	try :: proc(t: ^testing.T, b: ^Bench, text, label: string) -> bool {
		number := shapewindow.graph_number(&b.s)
		nodes := len(b.s.graph.nodes)
		ok, message := shapewindow.open_graph(&b.s, text, "Damaged")
		if ok {
			if b.s.modal != .None {
				shapewindow.close_modal(&b.s)
				shapewindow.do_pending_action(&b.s, b.s.pending_action)
			}
			return true
		}
		testing.expectf(t, message != "" && len(message) < 400, "%s: %q", label, message)
		testing.expect_value(t, shapewindow.graph_number(&b.s), number)
		testing.expect_value(t, len(b.s.graph.nodes), nodes)
		return false
	}
	for n := 0; n < len(tower) - 2; n += 7 {
		testing.expectf(t, !try(t, b, tower[:n], "cut short"), "%d bytes of the text opened", n)
		free_all(context.temp_allocator)
	}
	// The same damage every time, so that a failure can be repeated.
	seed := rand.create(7)
	context.random_generator = rand.default_random_generator(&seed)
	bytes := make([]u8, len(tower))
	defer delete(bytes)
	SIGNS := `{}[]":,-.0189eE\` + "\x00\xff"
	opened := 0
	for round in 0 ..< 400 {
		copy(bytes, tower)
		for _ in 0 ..= rand.int_max(4) do bytes[rand.int_max(len(bytes))] = SIGNS[rand.int_max(len(SIGNS))]
		if try(t, b, string(bytes), fmt.tprintf("round %d", round)) {
			opened += 1
			step(b)
		}
		free_all(context.temp_allocator)
	}
	testing.expect(t, opened > 0, "some damage does not matter, and is drawn")
	_ = s
}

@(test)
shapenodes_host_limits_have_plain_messages :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	many :: proc(nodes, wires: int) -> string {
		out := strings.builder_make(context.temp_allocator)
		strings.write_string(&out, `{"version":1,"nodes":[`)
		for i in 0 ..< nodes do fmt.sbprintf(&out, `%s{{"id":"n%d","kind":"number"}}`, "," if i > 0 else "", i)
		strings.write_string(&out, `],"edges":[`)
		for i in 0 ..< wires do fmt.sbprintf(&out, `%s{{"from":{{"node":"n0","port":"value"}},"to":{{"node":"n1","port":"a"}}}}`, "," if i > 0 else "")
		strings.write_string(&out, `]}`)
		return strings.to_string(out)
	}
	big := make([]u8, shapenodes.MAX_GRAPH_TEXT + 1)
	defer delete(big)
	for &c in big do c = ' '
	deep := strings.repeat("[", 100_000, context.temp_allocator)
	for c in ([]struct {text, says: string}{
		{many(301, 0), "limit is 300"},
		{many(2, 1001), "limit is 1000"},
		{string(big), "too big"},
		{deep, ""},
		{"", ""},
		{"null", ""},
		{`{"version":1,"nodes":[{"id":"b","kind":"box"},{"id":"b","kind":"box"}],"edges":[]}`, "b"},
	}) {
		ok, message := shapewindow.open_graph(s, c.text, "Too much")
		testing.expectf(t, !ok && message != "", "%.40s is refused", c.text)
		expect_contains(t, message, c.says, "the message")
	}

	// Shapes that grow past what may be worked out: Repeat of Repeat of Repeat, and long formulas on many points.
	chain := strings.builder_make(context.temp_allocator)
	strings.write_string(&chain, `{"version":1,"nodes":[{"id":"n0","kind":"grid","inputs":{"columns":200,"rows":200}}`)
	for i in 1 ..= 290 do fmt.sbprintf(&chain, `,{{"id":"n%d","kind":"%s","params":{{"formula":"[x+sin(y+t),y+cos(z)*noise(x,y,1),z]"}},"inputs":{{"count":4}}}}`, i, "repeat" if i < 9 else "bendFormula")
	strings.write_string(&chain, `,{"id":"o","kind":"output"}],"edges":[`)
	for i in 1 ..= 290 do fmt.sbprintf(&chain, `{{"from":{{"node":"n%d","port":"shape"}},"to":{{"node":"n%d","port":"shape"}}}},`, i - 1, i)
	strings.write_string(&chain, `{"from":{"node":"n290","port":"shape"},"to":{"node":"o","port":"value"}}]}`)
	start := time.tick_now()
	ok, message := shapewindow.open_graph(s, strings.to_string(chain), "Heavy")
	testing.expect(t, ok, message)
	_, error := shapewindow.finished_shape(s)
	testing.expect(t, error != "", "too much of it, said plainly")
	testing.expectf(t, time.duration_seconds(time.tick_since(start)) < 20, "it took %v", time.tick_since(start))
	step(b)
}

// Every colour the window works out itself can be read in every look.
@(test)
shapenodes_window_contrast_in_every_look :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	old := ui.active_look
	defer ui.set_palette(old)
	for look, i in ui.LOOKS {
		ui.set_palette(i)
		c := ui.COLORS
		p := shapewindow.look_paint(c)
		check :: proc(t: ^testing.T, look, what: string, color, under: u32, least: f64) {
			got := shapewindow.contrast(color, under)
			testing.expectf(t, got >= least, "%s: %s has a contrast of %.2f, not %.1f", look, what, got, least)
		}
		for type in shapenodes.Type {
			check(t, look.name, fmt.tprintf("a %v wire", type), p.port[type], p.canvas, 4.5)
			check(t, look.name, fmt.tprintf("the %v dot in the list", type), p.port_on_panel[type], c.background, 3)
			for other in shapenodes.Type do testing.expectf(t, type == other || p.port[type] != p.port[other], "%s: %v and %v look the same", look.name, type, other)
		}
		check(t, look.name, "an error in a node", p.error_text, p.error_bg, 4.5)
		check(t, look.name, "an error in Settings", p.error_on_panel, c.background, 4.5)
		check(t, look.name, "a wire that fits", p.good, p.canvas, 4.5)
		check(t, look.name, "a wire that does not", p.bad, p.canvas, 4.5)
		check(t, look.name, "a node's text", c.text, c.background, 4.5)
	}
}

// Every button keeps its letters in every look, with each kind of node selected and each question open.
@(test)
shapenodes_window_labels_fit_in_every_look :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	old := ui.active_look
	defer ui.set_palette(old)
	look_at :: proc(t: ^testing.T, b: ^Bench, look, what: string) {
		step(b)
		testing.expectf(t, b.s.ctx.labels_cut == 0 && b.s.modal_ctx.labels_cut == 0, "%s, %s: %q %q is cut", look, what, b.s.ctx.label_cut, b.s.modal_ctx.label_cut)
	}
	shapewindow.open_graph(s, SWAYING, "Swaying")
	for look, i in ui.LOOKS {
		ui.set_palette(i)
		shapewindow.clear_selection(s)
		for playing in ([]bool{true, false}) {
			s.playing = playing
			look_at(t, b, look.name, "nothing selected")
		}
		for kind in ([]shapewindow.Modal_Kind{.Confirm_Unsaved, .Confirm_Replace, .New_Graph}) {
			shapewindow.open_modal(s, kind)
			look_at(t, b, look.name, fmt.tprint(kind))
			shapewindow.close_modal(s)
		}
		if i == 0 do for &entry in shapenodes.NODE_TYPES do shapewindow.add_node(s, entry.kind)
		for node in s.graph.nodes {
			shapewindow.select_node_by_id(s, node.id)
			look_at(t, b, look.name, node.kind)
		}
	}
}

// Nothing moves, nothing is asked for: the host need not call again.
@(test)
shapenodes_window_idle_asks_for_nothing :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	step(b)
	testing.expect(t, !shapewindow.needs_redraw(s), "the first screen")
	pull_slider(b, 2, 0.4)
	step(b)
	testing.expect(t, !shapewindow.needs_redraw(s), "after a slider")
	shapewindow.select_node_by_id(s, "column")
	testing.expect(t, shapewindow.needs_redraw(s), "a selection is drawn")
	step(b)
	testing.expect(t, !shapewindow.needs_redraw(s), "and then nothing")
	shapewindow.request_new_action(s)
	step(b)
	step(b)
	testing.expect(t, !shapewindow.needs_redraw(s), "with a question open")
	click(b, shapewindow.UNSAVED_DONT_SAVE_RECT)
	step(b)
	step(b)
	click(b, shapewindow.UNSAVED_CANCEL_RECT)

	// Time runs only while something uses it and it plays.
	shapewindow.open_graph(s, SWAYING, "Swaying")
	if s.modal != .None do click(b, shapewindow.UNSAVED_DONT_SAVE_RECT)
	step(b)
	time.sleep(50 * time.Millisecond)
	testing.expect(t, shapewindow.needs_redraw(s), "time plays")
	shapewindow.toggle_play(s)
	step(b)
	step(b)
	time.sleep(50 * time.Millisecond)
	testing.expect(t, !shapewindow.needs_redraw(s), "paused, it does not")
}

// The dialogs are the host's: the window asks, and takes the answer. A name with spaces and accents works.
@(test)
shapenodes_host_dialogs_save_and_open :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	path := "test shape-nodes é.json"
	os.remove(path)
	defer os.remove(path)
	pull_slider(b, 0, 0.8)
	click(b, shapewindow.TOP_SAVE_RECT)
	kind, name, serial := shapewindow.dialog_request(s)
	testing.expect_value(t, kind, shapewindow.Dialog_Kind.Save_Document)
	testing.expect_value(t, name, "shape-nodes.json")
	testing.expect(t, shapewindow.dialog_request_ack(s, serial), "the host shows it")
	shapewindow.dialog_result(s, kind, path, false, "")
	testing.expect(t, os.exists(path) && !s.dirty, "saved")
	testing.expect_value(t, shapewindow.graph_name(s), "test shape-nodes é")
	text := strings.clone(shapewindow.graph_text(s), context.temp_allocator)

	// A graph with a file of its own waits for Save, whatever the host keeps.
	pull_slider(b, 0, 0.5)
	shapewindow.set_kept(s, true)
	testing.expect(t, shapewindow.unsaved(s), "the file is older than the graph")
	shapewindow.do_undo(s)
	click(b, shapewindow.TOP_OPEN_RECT)
	if s.modal != .None do click(b, shapewindow.UNSAVED_DONT_SAVE_RECT)
	kind, _, serial = shapewindow.dialog_request(s)
	testing.expect_value(t, kind, shapewindow.Dialog_Kind.Open_Document)
	shapewindow.dialog_request_ack(s, serial)
	shapewindow.dialog_result(s, kind, path, false, "")
	testing.expect_value(t, shapewindow.graph_text(s), text)
}
