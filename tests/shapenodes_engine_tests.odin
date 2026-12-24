// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:math"
import "core:strings"
import "src:shapenodes"

engine_num :: proc(t: ^testing.T, e: ^shapenodes.Engine, id: string) -> f64 {
	v, ok := shapenodes.engine_value(e, id)
	if !ok {
		testing.expectf(t, false, "no value for %s (error: %s)", id, shapenodes.engine_error(e, id))
		return 0
	}
	if v.kind != .Number {
		testing.expectf(t, false, "%s value kind %v, want number", id, v.kind)
		return 0
	}
	return v.number
}

engine_bool :: proc(t: ^testing.T, e: ^shapenodes.Engine, id: string) -> bool {
	v, ok := shapenodes.engine_value(e, id)
	if !ok {
		testing.expectf(t, false, "no value for %s (error: %s)", id, shapenodes.engine_error(e, id))
		return false
	}
	if v.kind != .Boolean {
		testing.expectf(t, false, "%s value kind %v, want boolean", id, v.kind)
		return false
	}
	return v.boolean
}

@(test)
shapenodes_engine_runs_topologically_and_caches_unchanged_run :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "a", 2)
	g_add_number(t, &g, "b", 3)
	g_add_number(t, &g, "c", 4)
	g_add_maths(t, &g, "add", "add")
	g_add_maths(t, &g, "mul", "multiply")
	g_add_node(t, &g, "compare", "cmp")
	g_set_text(t, &g, "cmp", "operation", "greater")
	g_add_node(t, &g, "not", "not1")
	g_add_node(t, &g, "if", "if1")
	g_add_node(t, &g, "noise", "noise1")
	g_add_output(t, &g, "output1")
	g_connect_ok(t, &g, "a", "value", "add", "a")
	g_connect_ok(t, &g, "b", "value", "add", "b")
	g_connect_ok(t, &g, "add", "result", "mul", "a")
	g_connect_ok(t, &g, "c", "value", "mul", "b")
	g_connect_ok(t, &g, "mul", "result", "cmp", "a")
	g_connect_ok(t, &g, "c", "value", "cmp", "b")
	g_connect_ok(t, &g, "cmp", "result", "not1", "value")
	g_connect_ok(t, &g, "cmp", "result", "if1", "condition")
	g_connect_ok(t, &g, "c", "value", "if1", "then")
	g_connect_ok(t, &g, "a", "value", "if1", "else")
	g_connect_ok(t, &g, "if1", "result", "output1", "value")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r.ok, "first run ok")
	testing.expect_value(t, r.error_count, 0)
	testing.expect_value(t, len(r.order), len(g.nodes))
	testing.expect_value(t, len(r.computed), len(g.nodes))
	expect_strings(t, r.order, r.computed, "first run computed all in order")
	order_err: shapenodes.Error
	order_expected_idx, _ := shapenodes.graph_nodes_in_order(&g, &order_err)
	expected_order := make([dynamic]string)
	defer delete(expected_order)
	for idx in order_expected_idx {
		append(&expected_order, g.nodes[idx].id)
	}
	delete(order_expected_idx)
	expect_strings(t, r.order, expected_order[:], "order matches nodes_in_order")

	testing.expect_value(t, engine_num(t, &e, "add"), 5.0)
	testing.expect_value(t, engine_num(t, &e, "mul"), 20.0)
	testing.expect(t, engine_bool(t, &e, "cmp"), "cmp true")
	testing.expect(t, !engine_bool(t, &e, "not1"), "not1 false")
	testing.expect_value(t, engine_num(t, &e, "if1"), 4.0)
	noise_val := engine_num(t, &e, "noise1")
	testing.expect(t, finite_f64(noise_val) && noise_val >= 0 && noise_val <= 1, "noise1 finite and range")
	testing.expect_value(t, engine_num(t, &e, "output1"), 4.0)
	for node in g.nodes {
		_, has := shapenodes.engine_value(&e, node.id)
		testing.expectf(t, has, "%s should have a value", node.id)
	}

	// Topological: every wire from earlier to later.
	pos := proc(order: []string, id: string) -> int {
		for i in 0..<len(order) {
			if order[i] == id { return i }
		}
		return -1
	}
	for edge in g.edges {
		testing.expectf(t, pos(r.order, edge.from_node) < pos(r.order, edge.to_node), "edge %s->%s ordering", edge.from_node, edge.to_node)
	}

	// Second identical run recomputes nothing but still has values.
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r2.ok && r2.error_count == 0, "second run ok")
	testing.expect_value(t, len(r2.computed), 0)
	expect_strings(t, r2.order, expected_order[:], "second order")
	_, has_output := shapenodes.engine_value(&e, "output1")
	testing.expect(t, has_output, "cached output value")
}

@(test)
shapenodes_engine_param_change_incremental_and_stops_on_unchanged :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "a", 2)
	g_add_number(t, &g, "b", 3)
	g_add_maths(t, &g, "sum", "add")
	g_add_node(t, &g, "compare", "cmp")
	g_set_text(t, &g, "cmp", "operation", "greater")
	g_add_node(t, &g, "not", "not1")
	g_add_output(t, &g, "after")
	g_add_number(t, &g, "u", 10)
	g_add_number(t, &g, "v", 20)
	g_add_maths(t, &g, "unrelated", "add")
	g_connect_ok(t, &g, "a", "value", "sum", "a")
	g_connect_ok(t, &g, "b", "value", "sum", "b")
	g_connect_ok(t, &g, "sum", "result", "cmp", "a")
	g_connect_ok(t, &g, "b", "value", "cmp", "b")
	g_connect_ok(t, &g, "cmp", "result", "not1", "value")
	g_connect_ok(t, &g, "not1", "result", "after", "value")
	g_connect_ok(t, &g, "u", "value", "unrelated", "a")
	g_connect_ok(t, &g, "v", "value", "unrelated", "b")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r1 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r1.ok, "first ok")
	testing.expect_value(t, engine_num(t, &e, "sum"), 5.0)
	testing.expect(t, engine_bool(t, &e, "cmp"), "cmp true")
	testing.expect(t, !engine_bool(t, &e, "not1"), "not1 false")
	testing.expect(t, !engine_bool(t, &e, "after"), "after false")
	testing.expect_value(t, engine_num(t, &e, "unrelated"), 30.0)

	g_set_num(t, &g, "a", "value", 4)
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r2.ok && r2.error_count == 0, "second ok")
	expect_strings(t, r2.computed, []string{"a", "sum", "cmp"}, "recomputed a,sum,cmp only")
	testing.expect_value(t, engine_num(t, &e, "a"), 4.0)
	testing.expect_value(t, engine_num(t, &e, "sum"), 7.0)
	testing.expect(t, engine_bool(t, &e, "cmp"), "cmp still true")
	testing.expect(t, !engine_bool(t, &e, "not1"), "not1 still false")
	testing.expect(t, !engine_bool(t, &e, "after"), "after still false")
	testing.expect_value(t, engine_num(t, &e, "unrelated"), 30.0)

	g_set_num(t, &g, "a", "value", 0)
	r3 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r3.ok, "third ok")
	expect_strings(t, r3.computed, []string{"a", "sum", "cmp", "not1", "after"}, "propagation continues")
	testing.expect_value(t, engine_num(t, &e, "sum"), 3.0)
	testing.expect(t, !engine_bool(t, &e, "cmp"), "cmp false")
	testing.expect(t, engine_bool(t, &e, "not1"), "not1 true")
	testing.expect(t, engine_bool(t, &e, "after"), "after true")
	testing.expect_value(t, engine_num(t, &e, "unrelated"), 30.0)
}

@(test)
shapenodes_engine_rewire_disconnect_remove_incremental :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "x", 1)
	g_add_number(t, &g, "y", 2)
	g_add_number(t, &g, "z", 10)
	g_add_maths(t, &g, "m", "add")
	g_add_output(t, &g, "o")
	g_connect_ok(t, &g, "x", "value", "m", "a")
	g_connect_ok(t, &g, "y", "value", "m", "b")
	g_connect_ok(t, &g, "m", "result", "o", "value")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r1 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r1.ok, "r1 ok")
	testing.expect_value(t, engine_num(t, &e, "m"), 3.0)
	testing.expect_value(t, engine_num(t, &e, "o"), 3.0)

	g_connect_ok(t, &g, "z", "value", "m", "b")
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r2.ok, "r2 ok")
	expect_strings(t, r2.computed, []string{"m", "o"}, "rewire recomputes m,o")
	testing.expect_value(t, engine_num(t, &e, "m"), 11.0)
	testing.expect_value(t, engine_num(t, &e, "o"), 11.0)
	testing.expect_value(t, engine_num(t, &e, "y"), 2.0)

	testing.expect(t, shapenodes.graph_disconnect_input(&g, "m", "a"), "disconnect m.a")
	r3 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r3.ok, "r3 ok")
	expect_strings(t, r3.computed, []string{"m", "o"}, "disconnect recomputes m,o")
	testing.expect_value(t, engine_num(t, &e, "m"), 10.0)
	testing.expect_value(t, engine_num(t, &e, "o"), 10.0)

	edge_to_o, has_edge := shapenodes.graph_get_input_edge(&g, "o", "value")
	testing.expect(t, has_edge, "edge to o exists")
	testing.expect(t, shapenodes.graph_disconnect(&g, edge_to_o.id), "disconnect o")
	r4 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r4.ok, "r4 errors")
	expect_strings(t, r4.computed, []string{"o"}, "only o recomputed")
	err_o := shapenodes.engine_error(&e, "o")
	testing.expect(t, strings.contains(err_o, "not connected"), "o not connected message")
	_, has_o := shapenodes.engine_value(&e, "o")
	testing.expect(t, !has_o, "o has no value")
	testing.expect_value(t, engine_num(t, &e, "m"), 10.0)

	// Removing a source node recomputes its dependent and drops the node's value.
	g2 := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g2)
	g_add_number(t, &g2, "src", 5)
	g_add_maths(t, &g2, "m2", "add")
	g_add_output(t, &g2, "out2")
	g_connect_ok(t, &g2, "src", "value", "m2", "a")
	g_connect_ok(t, &g2, "m2", "result", "out2", "value")
	e2 := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e2)
	base := shapenodes.engine_run(&e2, &g2, 0)
	testing.expect(t, base.ok, "base ok")
	testing.expect_value(t, engine_num(t, &e2, "m2"), 5.0)
	testing.expect_value(t, engine_num(t, &e2, "out2"), 5.0)
	testing.expect(t, shapenodes.graph_remove_node(&g2, "src"), "remove src")
	after := shapenodes.engine_run(&e2, &g2, 0)
	testing.expect(t, after.ok, "after remove ok")
	expect_strings(t, after.computed, []string{"m2", "out2"}, "removed source recomputes dependents")
	_, has_src := shapenodes.engine_value(&e2, "src")
	testing.expect(t, !has_src, "removed src value dropped")
	testing.expect_value(t, engine_num(t, &e2, "m2"), 0.0)
	testing.expect_value(t, engine_num(t, &e2, "out2"), 0.0)

	// Removing a leaf node drops its value and recomputes nothing else.
	testing.expect(t, shapenodes.graph_remove_node(&g2, "out2"), "remove leaf")
	after_leaf := shapenodes.engine_run(&e2, &g2, 0)
	testing.expect(t, after_leaf.ok, "after leaf ok")
	testing.expect_value(t, len(after_leaf.computed), 0)
	_, has_out2 := shapenodes.engine_value(&e2, "out2")
	testing.expect(t, !has_out2, "leaf value dropped")
	testing.expect_value(t, engine_num(t, &e2, "m2"), 0.0)
}

@(test)
shapenodes_engine_time_changes_incremental :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node(t, &g, "time", "time1")
	g_set_num(t, &g, "time1", "speed", 2)
	g_add_number(t, &g, "staticA", 5)
	g_add_number(t, &g, "staticB", 2)
	g_add_maths(t, &g, "staticSum", "add")
	g_add_node(t, &g, "box", "box")
	g_add_node(t, &g, "bendFormula", "moving")
	g_set_text(t, &g, "moving", "formula", "[x + t, y, z]")
	g_add_node(t, &g, "bendFormula", "still")
	g_set_text(t, &g, "still", "formula", "[2 * x, y, z]")
	g_add_output(t, &g, "outMoving")
	g_add_output(t, &g, "outStill")
	g_connect_ok(t, &g, "staticA", "value", "staticSum", "a")
	g_connect_ok(t, &g, "staticB", "value", "staticSum", "b")
	g_connect_ok(t, &g, "box", "shape", "moving", "shape")
	g_connect_ok(t, &g, "box", "shape", "still", "shape")
	g_connect_ok(t, &g, "moving", "shape", "outMoving", "value")
	g_connect_ok(t, &g, "still", "shape", "outStill", "value")

	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	first_x :: proc(e: ^shapenodes.Engine, id: string) -> f64 {
		v, ok := shapenodes.engine_value(e, id)
		return v.shape.points[0].x if ok && v.kind == .Shape && len(v.shape.points) > 0 else -99
	}
	r0 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r0.ok && r0.error_count == 0, "t0 ok")
	testing.expect_value(t, engine_num(t, &e, "time1"), 0.0)
	testing.expect_value(t, engine_num(t, &e, "staticSum"), 7.0)
	x0 := first_x(&e, "outMoving")
	still := first_x(&e, "outStill")
	testing.expect_value(t, still, 2 * x0)

	r0_again := shapenodes.engine_run(&e, &g, 0)
	testing.expect_value(t, len(r0_again.computed), 0)

	r1 := shapenodes.engine_run(&e, &g, 1)
	testing.expect(t, r1.ok && r1.error_count == 0, "t1 ok")
	testing.expect_value(t, engine_num(t, &e, "time1"), 2.0)
	testing.expect_value(t, first_x(&e, "outMoving"), x0 + 1)
	testing.expect_value(t, first_x(&e, "outStill"), still)
	expect_strings(t, r1.computed, []string{"time1", "moving", "outMoving"}, "t1 computed set/order")
}

@(test)
shapenodes_engine_time_change_no_time_dependent_recomputes_nothing :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "a", 1)
	g_add_number(t, &g, "b", 2)
	g_add_maths(t, &g, "sum", "add")
	g_add_output(t, &g, "out")
	g_connect_ok(t, &g, "a", "value", "sum", "a")
	g_connect_ok(t, &g, "b", "value", "sum", "b")
	g_connect_ok(t, &g, "sum", "result", "out", "value")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r0 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r0.ok, "t0 ok")
	testing.expect_value(t, engine_num(t, &e, "sum"), 3.0)
	r5 := shapenodes.engine_run(&e, &g, 5)
	testing.expect(t, r5.ok, "t5 ok")
	testing.expect_value(t, len(r5.computed), 0)
	testing.expect_value(t, engine_num(t, &e, "sum"), 3.0)
	testing.expect_value(t, engine_num(t, &e, "out"), 3.0)
}

@(test)
shapenodes_engine_is_time_dependent_predicates :: proc(t: ^testing.T) {
	time_node, time_entry := make_test_node("time")
	defer delete(time_node.params)
	testing.expect(t, shapenodes.is_time_dependent(time_entry, &time_node), "time node true")
	test_node_set_number(&time_node, "speed", 0)
	testing.expect(t, shapenodes.is_time_dependent(time_entry, &time_node), "time node true even speed 0")

	bend_node, bend_entry := make_test_node("bendFormula")
	defer delete(bend_node.params)
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, &bend_node), "the bend a node starts with stands still")
	for c in ([]struct {source: string, uses: bool}{{"[x + t, y, z]", true}, {"[x * 2, y, z]", false}, {"[theta + tan(x), y, z]", false}, {"[x + t, y", false}}) {
		test_node_set_text(&bend_node, "formula", c.source)
		testing.expectf(t, shapenodes.is_time_dependent(bend_entry, &bend_node) == c.uses, "%s", c.source)
	}

	testing.expect(t, !shapenodes.is_time_dependent(nil, &bend_node), "nil entry false")
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, nil), "nil node false")

	for i in 0..<len(shapenodes.NODE_TYPES) {
		entry := &shapenodes.NODE_TYPES[i]
		if entry.kind == "time" || entry.kind == "bendFormula" {
			continue
		}
		n, _ := make_test_node(entry.kind)
		testing.expectf(t, !shapenodes.is_time_dependent(entry, &n), "%s should be static", entry.kind)
		test_node_set_text(&n, "formula", "x + t")
		testing.expectf(t, !shapenodes.is_time_dependent(entry, &n), "%s ignores formula params", entry.kind)
		delete(n.params)
	}
}

@(test)
shapenodes_engine_broken_formula_no_spin_and_recovers_with_t :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node(t, &g, "box", "box")
	g_add_node(t, &g, "bendFormula", "bend")
	g_connect_ok(t, &g, "box", "shape", "bend", "shape")
	g_set_text(t, &g, "bend", "formula", "[x, y,")
	entry := shapenodes.get_node_type("bendFormula")
	testing.expect(t, !shapenodes.is_time_dependent(entry, shapenodes.graph_get_node(&g, "bend")), "broken formula not time dependent")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	broken0 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !broken0.ok, "broken0 not ok")
	testing.expect(t, len(shapenodes.engine_error(&e, "bend")) > 0, "broken0 error present")
	_, has_val := shapenodes.engine_value(&e, "bend")
	testing.expect(t, !has_val, "broken0 has no value")
	broken1 := shapenodes.engine_run(&e, &g, 1)
	testing.expect(t, !broken1.ok, "broken1 not ok")
	testing.expect(t, len(shapenodes.engine_error(&e, "bend")) > 0, "broken1 error still present")
	testing.expect_value(t, len(broken1.computed), 0)

	g_set_text(t, &g, "bend", "formula", "[x + 0.1 * t, y, z]")
	testing.expect(t, shapenodes.is_time_dependent(entry, shapenodes.graph_get_node(&g, "bend")), "fixed formula uses t")
	fixed := shapenodes.engine_run(&e, &g, 1)
	testing.expect(t, fixed.ok, "fixed ok")
	expect_strings(t, fixed.computed, []string{"bend"}, "fixed computed bend")
	before, _ := shapenodes.engine_value(&e, "bend")
	x := before.shape.points[0].x
	next := shapenodes.engine_run(&e, &g, 2)
	testing.expect(t, next.ok, "next ok")
	expect_strings(t, next.computed, []string{"bend"}, "time moves the bend")
	after, _ := shapenodes.engine_value(&e, "bend")
	testing.expect(t, after.shape.points[0].x != x, "the shape changes with time")
}

@(test)
shapenodes_engine_missing_input_error_and_cached_errors :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_output(t, &g, "out")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r1 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r1.ok, "missing input not ok")
	msg := shapenodes.engine_error(&e, "out")
	expect_contains(t, msg, "Output: input 'Value' is not connected", "output missing input message")
	_, has_val := shapenodes.engine_value(&e, "out")
	testing.expect(t, !has_val, "out has no value")
	expect_strings(t, r1.computed, []string{"out"}, "out computed")
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r2.ok, "second error run not ok")
	testing.expect_value(t, len(r2.computed), 0)
	testing.expect_value(t, shapenodes.engine_error(&e, "out"), msg)

	g2 := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g2)
	g_add_node(t, &g2, "move", "m")
	e2 := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e2)
	m1 := shapenodes.engine_run(&e2, &g2, 0)
	testing.expect(t, !m1.ok, "move missing input not ok")
	expect_contains(t, shapenodes.engine_error(&e2, "m"), "Move: input 'Shape' is not connected", "move missing input message")
	_, has_m := shapenodes.engine_value(&e2, "m")
	testing.expect(t, !has_m, "move no value")
}

@(test)
shapenodes_engine_compute_errors_downstream_and_recovery :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "zero", 0)
	g_add_number(t, &g, "ten", 10)
	g_add_maths(t, &g, "divNode", "divide")
	g_add_node(t, &g, "compare", "cmp")
	g_set_text(t, &g, "cmp", "operation", "greater")
	g_add_number(t, &g, "healthy", 42)
	g_add_node(t, &g, "compare", "healthyCmp")
	g_set_text(t, &g, "healthyCmp", "operation", "equal")
	g_connect_ok(t, &g, "ten", "value", "divNode", "a")
	g_connect_ok(t, &g, "zero", "value", "divNode", "b")
	g_connect_ok(t, &g, "divNode", "result", "cmp", "a")
	g_connect_ok(t, &g, "ten", "value", "cmp", "b")
	g_connect_ok(t, &g, "healthy", "value", "healthyCmp", "a")
	g_connect_ok(t, &g, "healthy", "value", "healthyCmp", "b")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r1 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r1.ok, "r1 not ok")
	testing.expect_value(t, r1.error_count, 2)
	div_err := shapenodes.engine_error(&e, "divNode")
	cmp_err := shapenodes.engine_error(&e, "cmp")
	expect_contains(t, div_err, "Maths:", "div error title")
	expect_contains(t, div_err, "cannot divide by zero", "div error message")
	expect_contains(t, cmp_err, "Compare:", "cmp error title")
	expect_contains(t, cmp_err, "comes from a node with an error", "downstream error message")
	_, has_div := shapenodes.engine_value(&e, "divNode")
	_, has_cmp := shapenodes.engine_value(&e, "cmp")
	testing.expect(t, !has_div && !has_cmp, "errored nodes have no value")
	testing.expect_value(t, engine_num(t, &e, "healthy"), 42.0)
	testing.expect(t, engine_bool(t, &e, "healthyCmp"), "unrelated healthy cmp true")
	testing.expect_value(t, engine_num(t, &e, "zero"), 0.0)
	testing.expect_value(t, engine_num(t, &e, "ten"), 10.0)

	g_set_num(t, &g, "zero", "value", 2)
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, r2.ok && r2.error_count == 0, "recovered ok")
	testing.expect_value(t, shapenodes.engine_error(&e, "divNode"), "")
	testing.expect_value(t, shapenodes.engine_error(&e, "cmp"), "")
	testing.expect_value(t, engine_num(t, &e, "divNode"), 5.0)
	testing.expect(t, !engine_bool(t, &e, "cmp"), "cmp false")
	testing.expect(t, engine_bool(t, &e, "healthyCmp"), "healthyCmp cached true")
	expect_strings(t, r2.computed, []string{"zero", "divNode", "cmp"}, "recovery computed set")
}

@(test)
shapenodes_engine_runtime_wrong_type_through_any_port :: proc(t: ^testing.T) {
	for tc in ([][2]string{{"greater", "true"}, {"less", "false"}}) {
		g := shapenodes.graph_init()
		g_add_number(t, &g, "a", 5)
		g_add_number(t, &g, "b", 3)
		g_add_node(t, &g, "compare", "cmp")
		g_set_text(t, &g, "cmp", "operation", tc[0])
		g_add_node(t, &g, "if", "if1")
		g_add_maths(t, &g, "maths1", "add")
		g_connect_ok(t, &g, "a", "value", "cmp", "a")
		g_connect_ok(t, &g, "b", "value", "cmp", "b")
		g_connect_ok(t, &g, "cmp", "result", "if1", "condition")
		g_connect_ok(t, &g, "cmp", "result", "if1", "then")
		g_connect_ok(t, &g, "cmp", "result", "if1", "else")
		// any output -> number input is allowed statically by graph.
		g_connect_ok(t, &g, "if1", "result", "maths1", "a")

		e := shapenodes.engine_init()
		r := shapenodes.engine_run(&e, &g, 0)
		testing.expect(t, !r.ok, "runtime wrong type not ok")
		expect_contains(t, shapenodes.engine_error(&e, "maths1"), "Maths:", "maths1 title")
		msg := shapenodes.engine_error(&e, "maths1")
		expect_contains(t, msg, "input 'A'", "input label")
		expect_contains(t, msg, "expects number", "expects number")
		expect_contains(t, msg, "got true/false", "got true/false")
		testing.expect_value(t, shapenodes.engine_error(&e, "cmp"), "")
		got_bool := engine_bool(t, &e, "if1")
		testing.expect(t, got_bool == (tc[1] == "true"), "if1 bool value")
		_, has_m := shapenodes.engine_value(&e, "maths1")
		testing.expect(t, !has_m, "maths1 has no value")
		testing.expect_value(t, r.error_count, 1)
		shapenodes.engine_destroy(&e)
		shapenodes.graph_destroy(&g)
	}
}

@(test)
shapenodes_engine_errors_cached :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "zero", 0)
	g_add_number(t, &g, "ten", 10)
	g_add_maths(t, &g, "divNode", "divide")
	g_add_node(t, &g, "compare", "cmp")
	g_set_text(t, &g, "cmp", "operation", "greater")
	g_connect_ok(t, &g, "ten", "value", "divNode", "a")
	g_connect_ok(t, &g, "zero", "value", "divNode", "b")
	g_connect_ok(t, &g, "divNode", "result", "cmp", "a")
	g_connect_ok(t, &g, "ten", "value", "cmp", "b")
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r1 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r1.ok && r1.error_count == 2, "r1 errors")
	expect_strings(t, r1.computed, []string{"zero", "ten", "divNode", "cmp"}, "r1 computed all")
	div_err := shapenodes.engine_error(&e, "divNode")
	cmp_err := shapenodes.engine_error(&e, "cmp")
	r2 := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r2.ok, "r2 errors")
	testing.expect_value(t, len(r2.computed), 0)
	testing.expect_value(t, r2.error_count, 2)
	testing.expect_value(t, shapenodes.engine_error(&e, "divNode"), div_err)
	testing.expect_value(t, shapenodes.engine_error(&e, "cmp"), cmp_err)
	_, has_div := shapenodes.engine_value(&e, "divNode")
	_, has_cmp := shapenodes.engine_value(&e, "cmp")
	testing.expect(t, !has_div && !has_cmp, "no error values")
	testing.expect_value(t, engine_num(t, &e, "zero"), 0.0)
	testing.expect_value(t, engine_num(t, &e, "ten"), 10.0)
}

@(test)
shapenodes_engine_loop_returns_global_error_without_crashing :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node(t, &g, "maths", "m1")
	g_add_node(t, &g, "maths", "m2")
	// Inject a cyclic edge directly to exercise the engine global failure path.
	append(&g.edges, shapenodes.Edge{
		id = strings.clone("ce1"),
		from_node = strings.clone("m1"),
		from_port = strings.clone("result"),
		to_node = strings.clone("m2"),
		to_port = strings.clone("a"),
	})
	append(&g.edges, shapenodes.Edge{
		id = strings.clone("ce2"),
		from_node = strings.clone("m2"),
		from_port = strings.clone("result"),
		to_node = strings.clone("m1"),
		to_port = strings.clone("a"),
	})
	e := shapenodes.engine_init()
	defer shapenodes.engine_destroy(&e)
	r := shapenodes.engine_run(&e, &g, 0)
	testing.expect(t, !r.ok, "cycle result not ok")
	expect_contains(t, r.error, "Loop refused", "loop error text")
	testing.expect_value(t, r.error_count, 0)
	testing.expect_value(t, len(r.computed), 0)
	testing.expect_value(t, len(r.order), 0)
	_, has_val := shapenodes.engine_value(&e, "m1")
	testing.expect(t, !has_val, "no value on global failure")
	testing.expect(t, shapenodes.engine_has_error(&e), "engine_has_error true")

	// Nil graph also produces a clean global error.
	r_nil := shapenodes.engine_run(&e, nil, 0)
	testing.expect(t, !r_nil.ok, "nil graph not ok")
	testing.expect(t, len(r_nil.error) > 0, "nil graph error text")
}
