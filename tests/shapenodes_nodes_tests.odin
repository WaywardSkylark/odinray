// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:math"
import "src:shapenodes"

TParam :: struct {
	name:  string,
	text:  string,
	num:   f64,
	is_text: bool,
}

pnum :: proc(name: string, v: f64) -> TParam {
	return TParam{name = name, num = v}
}

ptext :: proc(name: string, v: string) -> TParam {
	return TParam{name = name, text = v, is_text = true}
}

compute_node :: proc(t: ^testing.T, kind: string, inputs: []shapenodes.Value, params: []TParam = nil, time: f64 = 0) -> (v: shapenodes.Value, ok: bool, err: shapenodes.Error) {
	node, entry := make_test_node(kind)
	defer delete(node.params)
	if entry == nil {
		testing.expectf(t, false, "unknown test node kind %q", kind)
		return {}, false, err
	}
	for p in params {
		if p.is_text {
			test_node_set_text(&node, p.name, p.text)
		} else {
			test_node_set_number(&node, p.name, p.num)
		}
	}
	full_inputs := make([]shapenodes.Value, len(entry.inputs))
	defer delete(full_inputs)
	n := min(len(inputs), len(full_inputs))
	if n > 0 {
		copy(full_inputs[:n], inputs[:n])
	}
	for i in n..<len(entry.inputs) {
		port := entry.inputs[i]
		if port.has_default {
			full_inputs[i] = port.default
		}
	}
	v, ok = entry.compute(full_inputs, &node, shapenodes.Compute_Context{time = time}, &err)
	return v, ok, err
}

expect_node_error :: proc(t: ^testing.T, kind: string, inputs: []shapenodes.Value, params: []TParam, time: f64, needle: string) {
	v, ok, err := compute_node(t, kind, inputs, params, time)
	if ok {
		shapenodes.value_destroy(&v)
		testing.expectf(t, false, "%s should have errored with %q", kind, needle)
		return
	}
	msg := shapenodes.err_text(&err)
	testing.expectf(t, strings_contains(msg, needle), "%s error %q should contain %q", kind, msg, needle)
}

// Local alias to avoid importing strings just for one call in some helpers.
strings_contains :: proc(s, sub: string) -> bool {
	if len(sub) == 0 {
		return true
	}
	if len(sub) > len(s) {
		return false
	}
	for i := 0; i <= len(s)-len(sub); i += 1 {
		if s[i:i+len(sub)] == sub {
			return true
		}
	}
	return false
}

node_num :: proc(t: ^testing.T, kind: string, inputs: []shapenodes.Value, params: []TParam = nil, time: f64 = 0) -> f64 {
	v, ok, err := compute_node(t, kind, inputs, params, time)
	defer shapenodes.value_destroy(&v)
	testing.expectf(t, ok, "%s compute failed: %s", kind, shapenodes.err_text(&err))
	if !ok { return 0 }
	testing.expectf(t, v.kind == .Number, "%s returned kind %v, want number", kind, v.kind)
	return v.number
}

node_bool :: proc(t: ^testing.T, kind: string, inputs: []shapenodes.Value, params: []TParam = nil, time: f64 = 0) -> bool {
	v, ok, err := compute_node(t, kind, inputs, params, time)
	defer shapenodes.value_destroy(&v)
	testing.expectf(t, ok, "%s compute failed: %s", kind, shapenodes.err_text(&err))
	if !ok { return false }
	testing.expectf(t, v.kind == .Boolean, "%s returned kind %v, want boolean", kind, v.kind)
	return v.boolean
}

@(test)
shapenodes_nodes_registry_structure :: proc(t: ^testing.T) {
	expected := []string{
		"number", "slider", "time", "maths", "compare", "and", "or", "not", "if",
		"noise", "random", "box", "ball", "tube", "grid", "move", "repeat", "join", "bendFormula",
		"output",
	}
	testing.expect_value(t, len(shapenodes.NODE_TYPES), len(expected))
	seen := make(map[string]bool)
	defer delete(seen)
	for entry in shapenodes.NODE_TYPES {
		testing.expectf(t, len(entry.kind) > 0, "kind nonempty")
		testing.expectf(t, !seen[entry.kind], "duplicate kind %q", entry.kind)
		seen[entry.kind] = true
	}
	for kind in expected {
		entry := shapenodes.get_node_type(kind)
		testing.expectf(t, entry != nil, "missing kind %q", kind)
		if entry != nil {
			testing.expect_value(t, entry.kind, kind)
		}
	}
	testing.expect(t, shapenodes.get_node_type("not-a-kind") == nil, "unknown kind nil")

	allowed_port_types := []shapenodes.Type{.Number, .Boolean, .Shape, .Any}
	allowed_param_kinds := []shapenodes.Param_Kind{.Number, .Select, .Formula, .Text}
	for entry in shapenodes.NODE_TYPES {
		testing.expectf(t, len(entry.title) > 0, "%s title", entry.kind)
		testing.expectf(t, len(entry.description) > 0, "%s description", entry.kind)
		testing.expectf(t, len(entry.category) > 0, "%s category", entry.kind)
		testing.expectf(t, len(entry.outputs) >= 1, "%s needs outputs", entry.kind)
		testing.expectf(t, entry.compute != nil, "%s compute present", entry.kind)

		for side in 0..<2 {
			ports := side == 0 ? entry.inputs : entry.outputs
			side_name := side == 0 ? "inputs" : "outputs"
			names := make(map[string]bool)
			for port in ports {
				testing.expectf(t, len(port.name) > 0, "%s.%s port name", entry.kind, side_name)
				testing.expectf(t, !names[port.name], "%s.%s duplicate %s", entry.kind, side_name, port.name)
				names[port.name] = true
				found := false
				for a in allowed_port_types {
					if port.type == a { found = true; break }
				}
				testing.expectf(t, found, "%s.%s invalid port type %v", entry.kind, port.name, port.type)
				if len(port.label) > 0 {
					// labels are expected nonempty strings
				}
				if port.has_default {
					testing.expectf(t, shapenodes.value_matches_type(port.default, port.type), "%s.%s default does not match %v", entry.kind, port.name, port.type)
				}
			}
			delete(names)
		}

		seen_params := make(map[string]bool)
		for param in entry.params {
			testing.expectf(t, len(param.name) > 0, "%s param name", entry.kind)
			testing.expectf(t, !seen_params[param.name], "%s duplicate param %s", entry.kind, param.name)
			seen_params[param.name] = true
			found := false
			for a in allowed_param_kinds {
				if param.kind == a { found = true; break }
			}
			testing.expectf(t, found, "%s.%s invalid param kind %v", entry.kind, param.name, param.kind)
			switch param.kind {
			case .Number:
				testing.expectf(t, finite_f64(param.default_number), "%s.%s number default finite", entry.kind, param.name)
			case .Formula:
				testing.expectf(t, len(param.default_text) > 0, "%s.%s formula default nonempty", entry.kind, param.name)
			case .Select:
				testing.expectf(t, len(param.default_text) > 0, "%s.%s select default nonempty", entry.kind, param.name)
				testing.expectf(t, len(param.options) > 0, "%s.%s needs options", entry.kind, param.name)
				default_found := false
				for opt in param.options {
					testing.expectf(t, len(opt.value) >= 0 && len(opt.label) > 0, "%s.%s option label", entry.kind, param.name)
					if opt.value == param.default_text {
						default_found = true
					}
				}
				testing.expectf(t, default_found, "%s.%s default not an option", entry.kind, param.name)
			case .Text:
				// text params allowed, default may be empty
			}
		}
		delete(seen_params)
	}
}

@(test)
shapenodes_nodes_registry_time_dependent_settings :: proc(t: ^testing.T) {
	bend_entry := shapenodes.get_node_type("bendFormula")
	time_entry := shapenodes.get_node_type("time")
	testing.expect(t, bend_entry != nil && bend_entry.time_dependent != nil, "bendFormula has predicate")
	testing.expect(t, time_entry != nil && time_entry.time_dependent != nil, "time has predicate")

	time_node, _ := make_test_node("time")
	defer delete(time_node.params)
	testing.expect(t, shapenodes.is_time_dependent(time_entry, &time_node), "time true")
	test_node_set_number(&time_node, "speed", 0)
	testing.expect(t, shapenodes.is_time_dependent(time_entry, &time_node), "time true speed 0")

	bend_node, _ := make_test_node("bendFormula")
	defer delete(bend_node.params)
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, &bend_node), "bend default false")
	test_node_set_text(&bend_node, "formula", "[x + t, y, z]")
	testing.expect(t, shapenodes.is_time_dependent(bend_entry, &bend_node), "bend with t true")
	test_node_set_text(&bend_node, "formula", "[x * 2, y, z]")
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, &bend_node), "bend without t false")
	test_node_set_text(&bend_node, "formula", "[theta + tan(x), y, z]")
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, &bend_node), "bend theta/tan false")
	test_node_set_text(&bend_node, "formula", "[x + t, y")
	testing.expect(t, !shapenodes.is_time_dependent(bend_entry, &bend_node), "bend broken false")

	for i in 0..<len(shapenodes.NODE_TYPES) {
		entry := &shapenodes.NODE_TYPES[i]
		if entry.kind == "time" || entry.kind == "bendFormula" {
			continue
		}
		n, _ := make_test_node(entry.kind)
		testing.expectf(t, !shapenodes.is_time_dependent(entry, &n), "%s static", entry.kind)
		test_node_set_text(&n, "formula", "x + t")
		testing.expectf(t, !shapenodes.is_time_dependent(entry, &n), "%s ignores formula param", entry.kind)
		delete(n.params)
	}
}

@(test)
shapenodes_nodes_number_slider_time_basics :: proc(t: ^testing.T) {
	testing.expect_value(t, node_num(t, "number", nil, []TParam{pnum("value", 7)}), 7.0)
	testing.expect_value(t, node_num(t, "number", nil), 0.0)
	expect_node_error(t, "number", nil, []TParam{ptext("value", "three")}, 0, "value must be a number")

	testing.expect_value(t, node_num(t, "slider", nil, []TParam{pnum("value", 0.5), pnum("min", 0), pnum("max", 1)}), 0.5)
	testing.expect_value(t, node_num(t, "slider", nil, []TParam{pnum("value", 2), pnum("min", 0), pnum("max", 1)}), 1.0)
	testing.expect_value(t, node_num(t, "slider", nil, []TParam{pnum("value", -2), pnum("min", 0), pnum("max", 1)}), 0.0)
	testing.expect_value(t, node_num(t, "slider", nil, []TParam{pnum("value", 20), pnum("min", 10), pnum("max", 0)}), 10.0)
	testing.expect_value(t, node_num(t, "slider", nil), 0.5)
	expect_node_error(t, "slider", nil, []TParam{ptext("value", "bad")}, 0, "slider settings must be numbers")

	testing.expect_value(t, node_num(t, "time", nil, []TParam{pnum("speed", 2)}, 3), 6.0)
	testing.expect_value(t, node_num(t, "time", nil, []TParam{pnum("speed", 1)}, 2.5), 2.5)
	testing.expect_value(t, node_num(t, "time", nil, []TParam{pnum("speed", 0)}, 100), 0.0)
	expect_node_error(t, "time", nil, []TParam{ptext("speed", "fast")}, 0, "speed must be a number")
}

@(test)
shapenodes_nodes_maths_all_operations_and_errors :: proc(t: ^testing.T) {
	check_math := proc(t: ^testing.T, operation: string, a, b, expected: f64) {
		inputs := []shapenodes.Value{shapenodes.value_number(a), shapenodes.value_number(b)}
		got := node_num(t, "maths", inputs, []TParam{ptext("operation", operation)})
		testing.expectf(t, math.abs(got - expected) <= 1e-12, "maths %s %v %v: got %v want %v", operation, a, b, got, expected)
	}
	check_math(t, "add", 2, 3, 5)
	check_math(t, "subtract", 7, 2, 5)
	check_math(t, "multiply", 4, 5, 20)
	check_math(t, "divide", 12, 4, 3)
	check_math(t, "remainder", 7, 3, 1)
	check_math(t, "power", 2, 8, 256)
	check_math(t, "min", 2, 3, 2)
	check_math(t, "max", 2, 3, 3)
	check_math(t, "subtract", 2, 7, -5)

	expect_node_error(t, "maths", []shapenodes.Value{shapenodes.value_number(1), shapenodes.value_number(0)}, []TParam{ptext("operation", "divide")}, 0, "cannot divide by zero")
	expect_node_error(t, "maths", []shapenodes.Value{shapenodes.value_number(1), shapenodes.value_number(0)}, []TParam{ptext("operation", "remainder")}, 0, "cannot divide by zero")
	expect_node_error(t, "maths", []shapenodes.Value{shapenodes.value_number(1), shapenodes.value_number(2)}, []TParam{ptext("operation", "nope")}, 0, "operation is not known")
	expect_node_error(t, "maths", []shapenodes.Value{shapenodes.value_number(math.nan_f64()), shapenodes.value_number(2)}, []TParam{ptext("operation", "add")}, 0, "inputs must be numbers")
	expect_node_error(t, "maths", []shapenodes.Value{shapenodes.value_number(1e308), shapenodes.value_number(2)}, []TParam{ptext("operation", "multiply")}, 0, "result is not a finite number")
}

@(test)
shapenodes_nodes_compare_all_six :: proc(t: ^testing.T) {
	check := proc(t: ^testing.T, op: string, a, b: f64, expected: bool) {
		inputs := []shapenodes.Value{shapenodes.value_number(a), shapenodes.value_number(b)}
		got := node_bool(t, "compare", inputs, []TParam{ptext("operation", op)})
		testing.expectf(t, got == expected, "compare %s %v %v: got %v want %v", op, a, b, got, expected)
	}
	check(t, "greater", 5, 3, true)
	check(t, "greater", 3, 5, false)
	check(t, "less", 3, 5, true)
	check(t, "less", 5, 3, false)
	check(t, "greaterEqual", 5, 5, true)
	check(t, "greaterEqual", 5, 6, false)
	check(t, "lessEqual", 5, 5, true)
	check(t, "lessEqual", 6, 5, false)
	check(t, "equal", 5, 5, true)
	check(t, "equal", 5, 4, false)
	check(t, "notEqual", 5, 4, true)
	check(t, "notEqual", 5, 5, false)
	expect_node_error(t, "compare", []shapenodes.Value{shapenodes.value_number(1), shapenodes.value_number(2)}, []TParam{ptext("operation", "nope")}, 0, "operation is not known")
}

@(test)
shapenodes_nodes_logic_and_if :: proc(t: ^testing.T) {
	bools := [][2]bool{{true, true}, {true, false}, {false, true}, {false, false}}
	and_want := []bool{true, false, false, false}
	or_want := []bool{true, true, true, false}
	for i in 0..<4 {
		a, b := bools[i][0], bools[i][1]
		inputs := []shapenodes.Value{shapenodes.value_boolean(a), shapenodes.value_boolean(b)}
		testing.expect_value(t, node_bool(t, "and", inputs), and_want[i])
		testing.expect_value(t, node_bool(t, "or", inputs), or_want[i])
	}
	testing.expect(t, !node_bool(t, "not", []shapenodes.Value{shapenodes.value_boolean(true)}), "not true false")
	testing.expect(t, node_bool(t, "not", []shapenodes.Value{shapenodes.value_boolean(false)}), "not false true")

	// if passes any types through.
	testing.expect_value(t, node_num(t, "if", []shapenodes.Value{shapenodes.value_boolean(false), shapenodes.value_boolean(true), shapenodes.value_number(7)}), 7.0)
	testing.expect(t, node_bool(t, "if", []shapenodes.Value{shapenodes.value_boolean(true), shapenodes.value_boolean(true), shapenodes.value_boolean(false)}), "if true bool")
	testing.expect(t, !node_bool(t, "if", []shapenodes.Value{shapenodes.value_boolean(false), shapenodes.value_boolean(true), shapenodes.value_boolean(false)}), "if false bool")

	// A shape that is passed on is a copy of its own.
	box, box_ok, _ := compute_node(t, "box", {})
	testing.expect(t, box_ok, "a box")
	defer shapenodes.value_destroy(&box)
	passed, passed_ok, _ := compute_node(t, "if", []shapenodes.Value{shapenodes.value_boolean(true), box, shapenodes.value_number(7)})
	defer shapenodes.value_destroy(&passed)
	testing.expect(t, passed_ok && shapenodes.values_equal(box, passed), "if passes a shape on")
	testing.expect(t, raw_data(passed.shape.points) != raw_data(box.shape.points), "as a copy")
}

@(test)
shapenodes_nodes_noise_deterministic_range :: proc(t: ^testing.T) {
	inputs := []shapenodes.Value{shapenodes.value_number(0.3), shapenodes.value_number(0.7), shapenodes.value_number(5)}
	n := node_num(t, "noise", inputs)
	n2 := node_num(t, "noise", inputs)
	testing.expect_value(t, n, n2)
	testing.expect_value(t, n, shapenodes.noise2(0.3, 0.7, 5))
	testing.expect(t, finite_f64(n) && n >= 0 && n <= 1, "noise finite range")
	for x in ([]f64{-2, 0, 0.25, 1.5, 9.7}) {
		for y in ([]f64{-1, 0, 0.4, 3.3}) {
			for seed in ([]f64{0, 3, 99}) {
				inp := []shapenodes.Value{shapenodes.value_number(x), shapenodes.value_number(y), shapenodes.value_number(seed)}
				v := node_num(t, "noise", inp)
				testing.expectf(t, finite_f64(v) && v >= 0 && v <= 1, "noise(%v,%v,%v) out of range", x, y, seed)
				testing.expect_value(t, v, shapenodes.noise2(x, y, seed))
			}
		}
	}
	expect_node_error(t, "noise", []shapenodes.Value{shapenodes.value_number(math.nan_f64()), shapenodes.value_number(0), shapenodes.value_number(0)}, nil, 0, "inputs must be numbers")
}

@(test)
shapenodes_nodes_compute_errors_plain_without_title_prefix :: proc(t: ^testing.T) {
	// Run a representative set of error cases directly and inspect messages.
	check_plain := proc(t: ^testing.T, kind: string, inputs: []shapenodes.Value, params: []TParam) {
		v, ok, err := compute_node(t, kind, inputs, params, 0)
		if ok {
			shapenodes.value_destroy(&v)
			testing.expectf(t, false, "%s should error", kind)
			return
		}
		msg := shapenodes.err_text(&err)
		testing.expectf(t, len(msg) > 0, "%s error message nonempty", kind)
		// A title-prefixed engine message looks like "Title: ...".
		prefixed := false
		if colon := strings_index_byte(msg, ':'); colon > 0 {
			all_title := true
			for i in 0..<colon {
				c := msg[i]
				if !((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == ' ') {
					all_title = false
					break
				}
			}
			if all_title && colon+1 < len(msg) && msg[colon+1] == ' ' {
				prefixed = true
			}
		}
		testing.expectf(t, !prefixed, "%s compute error should be plain, got: %s", kind, msg)
	}
	check_plain(t, "maths", []shapenodes.Value{shapenodes.value_number(1), shapenodes.value_number(0)}, []TParam{ptext("operation", "divide")})
	check_plain(t, "box", []shapenodes.Value{shapenodes.value_number(math.nan_f64())}, nil)
	check_plain(t, "noise", []shapenodes.Value{shapenodes.value_number(math.nan_f64()), shapenodes.value_number(0), shapenodes.value_number(0)}, nil)
}

strings_index_byte :: proc(s: string, b: byte) -> int {
	for i in 0..<len(s) {
		if s[i] == b {
			return i
		}
	}
	return -1
}
