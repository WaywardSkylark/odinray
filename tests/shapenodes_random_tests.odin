// SPDX-License-Identifier: GPL-2.0-or-later
// Random values: the function in formulas, the node, and the Random buttons.
package tests

import "core:math"
import "core:sync"
import "core:testing"
import "src:shapenodes"
import shapewindow "src:shapenodes/window"
import "src:ui"

@(test)
shapenodes_random_in_formulas :: proc(t: ^testing.T) {
	low, high, sum := 1.0, 0.0, 0.0
	for i in 0 ..< 2000 {
		v := shapenodes.random_at(f64(i))
		low, high, sum = min(low, v), max(high, v), sum + v
	}
	testing.expectf(t, low >= 0 && low < 0.01 && high < 1 && high > 0.99 && abs(sum / 2000 - 0.5) < 0.03, "evenly from 0 up to 1, got %v to %v, mean %v", low, high, sum / 2000)
	testing.expect_value(t, formula_num(t, "random(7)"), shapenodes.random_at(7))
	testing.expect(t, formula_num(t, "random(7)") != formula_num(t, "random(8)"), "another number, another value")
	v := formula_num(t, "random(-3, 5, 7)")
	testing.expect_value(t, v, -3 + 8 * shapenodes.random_at(7))
	for source in ([?]string{"random()", "random(1, 2)", "random(1, 2, 3, 4)", "random(true)"}) {
		err: shapenodes.Error
		f, compiled := shapenodes.compile_formula(source, &err)
		defer if compiled do shapenodes.destroy_formula(&f)
		ok := false
		if compiled {
			result: shapenodes.Value
			result, ok = shapenodes.evaluate_formula(&f, nil, &err)
			if ok do shapenodes.value_destroy(&result)
		}
		testing.expectf(t, !ok && shapenodes.err_text(&err) != "", "%s is refused with a reason", source)
	}
}

@(test)
shapenodes_random_node :: proc(t: ^testing.T) {
	number :: shapenodes.value_number
	seen: [4]int
	for seed in 0 ..< 200 {
		v := node_num(t, "random", {number(2.5), number(-1), number(f64(seed))})
		testing.expectf(t, v >= -1 && v <= 2.5, "either way round, got %v", v)
		w := node_num(t, "random", {number(-0.5), number(3.9), number(f64(seed))}, {ptext("numbers", "whole")})
		testing.expectf(t, w == math.floor(w) && w >= 0 && w <= 3, "a whole number inside, got %v", w)
		if w >= 0 && w <= 3 do seen[int(w)] += 1
	}
	for n, i in seen do testing.expectf(t, n > 20, "%d came up %d times in 200", i, n)
	testing.expect_value(t, node_num(t, "random", {number(0), number(1), number(4)}), node_num(t, "random", {number(0), number(1), number(4)}))
	expect_node_error(t, "random", {number(0.2), number(0.8), number(0)}, {ptext("numbers", "whole")}, 0, "no whole number")
}

@(test)
shapenodes_random_formulas_work :: proc(t: ^testing.T) {
	ball := shape_compute_ok(t, "ball")
	defer shapenodes.shape_destroy(&ball)
	kinds := make(map[string]bool, context.temp_allocator)
	for seed in 0 ..< 300 {
		text := shapenodes.random_formula(u64(seed), context.temp_allocator)
		kinds[text] = true
		testing.expectf(t, len(text) < shapenodes.MAX_FORMULA_CHARS, "%d is short enough", len(text))
		testing.expect_value(t, shapenodes.random_formula(u64(seed), context.temp_allocator), text)
		bent := shape_compute_ok(t, "bendFormula", {ptext("formula", text)}, {ball})
		defer shapenodes.shape_destroy(&bent)
		testing.expectf(t, len(bent.points) == len(ball.points), "seed %d: %s", seed, text)
		for p, i in bent.points do for v in ([3]f64{p.x, p.y, p.z}) {
			if !(abs(v) < 5) {
				testing.expectf(t, false, "seed %d moves point %d to %v: %s", seed, i, p, text)
				break
			}
		}
	}
	testing.expectf(t, len(kinds) > 295, "%d different ones of 300", len(kinds))
}

@(test)
shapenodes_random_buttons :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	formula :: proc(s: ^shapewindow.State) -> string {
		return shapenodes.node_param_text(shapenodes.graph_get_node(&s.graph, "bendFormula-1"), "formula")
	}
	seed :: proc(s: ^shapewindow.State) -> f64 {
		node := shapenodes.graph_get_node(&s.graph, "random-1")
		return shapenodes.node_input_value(node, shapenodes.get_node_type("random").inputs[2]).number
	}

	shapewindow.add_node(&s, "bendFormula")
	app_settle_idle(t, &s, fb, 400, 500, 0)
	row, _ := shapewindow.settings_param_row_rect(&s, 0)
	dice := shapewindow.settings_random_rect({row.x, row.y, row.w, shapewindow.TEXT_PARAM_LABEL_H})
	box, _ := shapewindow.settings_formula_box_rect(&s, 0)
	testing.expect(t, dice.y + dice.h + ui.SHADOW <= box.y, "the button is above the formula's box")
	steps := len(s.history.entries)
	app_click_rect(t, &s, fb, dice, 0.2)
	first := formula(&s)
	testing.expect(t, first != "[x, y, z]", "a new formula")
	testing.expect_value(t, len(s.history.entries), steps + 1)
	// While the formula is being typed in, it is replaced all the same.
	app_click_rect(t, &s, fb, box, 0.3)
	app_type_text(t, &s, fb, "[x, y, 0]", 0.35)
	testing.expect_value(t, formula(&s), "[x, y, 0]")
	app_click_rect(t, &s, fb, dice, 0.4)
	app_settle_idle(t, &s, fb, 400, 500, 0.5)
	testing.expect(t, formula(&s) != "[x, y, 0]", "another one")
	shapewindow.do_undo(&s)
	testing.expect_value(t, formula(&s), "[x, y, 0]")

	shapewindow.add_node(&s, "random")
	app_settle_idle(t, &s, fb, 400, 500, 1)
	r, ok := shapewindow.settings_input_control_rect(&s, "seed")
	testing.expect(t, ok && seed(&s) == 0)
	changed := 0
	for i in 0 ..< 3 {
		before := seed(&s)
		steps = len(s.history.entries)
		app_click_rect(t, &s, fb, shapewindow.settings_random_rect(r), 1.2 + f32(i) * 0.1)
		if seed(&s) != before {
			changed += 1
			testing.expect_value(t, len(s.history.entries), steps + 1)
		}
	}
	testing.expectf(t, changed >= 2, "%d new seeds from 3 presses", changed)
}
