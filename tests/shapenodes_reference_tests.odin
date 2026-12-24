// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:fmt"
import "core:math"
import "src:shapenodes"

@(test)
shapenodes_formulas_give_the_reference_values :: proc(t: ^testing.T) {
	err: shapenodes.Error
	for c in ref_formula_numbers {
		f, ok := shapenodes.compile_formula(c.source, &err)
		if !ok {
			testing.expectf(t, false, "compile %q failed: %s", c.source, shapenodes.err_text(&err))
			continue
		}
		v, vok := shapenodes.evaluate_formula(&f, nil, &err)
		if !vok {
			testing.expectf(t, false, "eval %q failed: %s", c.source, shapenodes.err_text(&err))
		} else if v.kind != .Number {
			testing.expectf(t, false, "eval %q kind %v want number", c.source, v.kind)
		} else if !close_enough(v.number, c.expected) {
			testing.expectf(t, false, "formula %q: got %.17g want %.17g", c.source, v.number, c.expected)
		}
		shapenodes.value_destroy(&v)
		shapenodes.destroy_formula(&f)
	}
	for c in ref_formula_bools {
		f, ok := shapenodes.compile_formula(c.source, &err)
		if !ok {
			testing.expectf(t, false, "compile %q failed: %s", c.source, shapenodes.err_text(&err))
			continue
		}
		v, vok := shapenodes.evaluate_formula(&f, nil, &err)
		if !vok {
			testing.expectf(t, false, "eval %q failed: %s", c.source, shapenodes.err_text(&err))
		} else if v.kind != .Boolean {
			testing.expectf(t, false, "eval %q kind %v want boolean", c.source, v.kind)
		} else if v.boolean != c.expected {
			testing.expectf(t, false, "formula %q: got %v want %v", c.source, v.boolean, c.expected)
		}
		shapenodes.value_destroy(&v)
		shapenodes.destroy_formula(&f)
	}
	for c in ref_formula_lists {
		f, ok := shapenodes.compile_formula(c.source, &err)
		if !ok {
			testing.expectf(t, false, "compile %q failed: %s", c.source, shapenodes.err_text(&err))
			continue
		}
		v, vok := shapenodes.evaluate_formula(&f, nil, &err)
		if !vok {
			testing.expectf(t, false, "eval %q failed: %s", c.source, shapenodes.err_text(&err))
		} else if v.kind != .List {
			testing.expectf(t, false, "eval %q kind %v want list", c.source, v.kind)
		} else {
			if len(v.list) != len(c.expected) {
				testing.expectf(t, false, "formula %q list length got %d want %d", c.source, len(v.list), len(c.expected))
			} else {
				for i in 0..<len(v.list) {
					if !close_enough(v.list[i], c.expected[i]) {
						testing.expectf(t, false, "formula %q[%d]: got %.17g want %.17g", c.source, i, v.list[i], c.expected[i])
					}
				}
			}
		}
		shapenodes.value_destroy(&v)
		shapenodes.destroy_formula(&f)
	}
	for c in ref_formula_scoped_numbers {
		scope: shapenodes.Scope
		shapenodes.scope_set_number(&scope, "x", c.x)
		shapenodes.scope_set_number(&scope, "i", c.i)
		shapenodes.scope_set_number(&scope, "len", c.len)
		shapenodes.scope_set_number(&scope, "t", c.t)
		shapenodes.scope_set_list(&scope, "values", c.values)
		f, ok := shapenodes.compile_formula(c.source, &err)
		if !ok {
			testing.expectf(t, false, "compile %q failed: %s", c.source, shapenodes.err_text(&err))
			continue
		}
		v, vok := shapenodes.evaluate_formula(&f, &scope, &err)
		if !vok {
			testing.expectf(t, false, "eval %q failed: %s", c.source, shapenodes.err_text(&err))
		} else if v.kind != .Number {
			testing.expectf(t, false, "scoped eval %q kind %v want number", c.source, v.kind)
		} else if !close_enough(v.number, c.expected) {
			testing.expectf(t, false, "scoped formula %q: got %.17g want %.17g", c.source, v.number, c.expected)
		}
		shapenodes.value_destroy(&v)
		shapenodes.destroy_formula(&f)
	}
}

@(test)
shapenodes_nodes_give_the_reference_values :: proc(t: ^testing.T) {
	for c, ci in ref_node_cases {
		entry := shapenodes.get_node_type(c.kind)
		if entry == nil {
			testing.expectf(t, false, "reference case %d unknown kind %q", ci, c.kind)
			continue
		}
		node, _ := make_test_node(c.kind)
		for p in c.params {
			if p.ptype == "number" {
				test_node_set_number(&node, p.name, p.num)
			} else {
				test_node_set_text(&node, p.name, p.text)
			}
		}
		inputs := make([]shapenodes.Value, len(entry.inputs))
		for i in 0..<len(entry.inputs) {
			port := entry.inputs[i]
			if port.has_default {
				inputs[i] = port.default
			}
			for inp in c.inputs {
				if inp.name == port.name {
					switch inp.vtype {
					case "number":
						inputs[i] = shapenodes.value_number(inp.num)
					case "bool":
						inputs[i] = shapenodes.value_boolean(inp.boolean)
					case "list":
						inputs[i] = shapenodes.value_list_take(inp.list)
					case "string":
						// not used in node inputs
					}
				}
			}
		}
		err: shapenodes.Error
		got, ok := entry.compute(inputs, &node, shapenodes.Compute_Context{time = c.time}, &err)
		exp := c.expected
		if exp.kind == "error" {
			if ok {
				testing.expectf(t, false, "reference node case %d %s should fail with %q", ci, c.kind, exp.error)
			} else {
				msg := shapenodes.err_text(&err)
				testing.expectf(t, msg == exp.error, "reference node case %d %s error: got %q want %q", ci, c.kind, msg, exp.error)
			}
			if ok { shapenodes.value_destroy(&got) }
		} else {
			if !ok {
				testing.expectf(t, false, "reference node case %d %s failed: %s", ci, c.kind, shapenodes.err_text(&err))
			} else {
				switch exp.kind {
				case "number":
					if got.kind != .Number {
						testing.expectf(t, false, "reference %d %s kind %v want number", ci, c.kind, got.kind)
					} else if !close_enough(got.number, exp.num) {
						testing.expectf(t, false, "reference %d %s number: got %.17g want %.17g", ci, c.kind, got.number, exp.num)
					}
				case "bool":
					if got.kind != .Boolean {
						testing.expectf(t, false, "reference %d %s kind %v want boolean", ci, c.kind, got.kind)
					} else if got.boolean != exp.boolean {
						testing.expectf(t, false, "reference %d %s bool: got %v want %v", ci, c.kind, got.boolean, exp.boolean)
					}
				case "list":
					if got.kind != .List {
						testing.expectf(t, false, "reference %d %s kind %v want list", ci, c.kind, got.kind)
					} else if len(got.list) != len(exp.list) {
						testing.expectf(t, false, "reference %d %s list length: got %d want %d", ci, c.kind, len(got.list), len(exp.list))
					} else {
						for i in 0..<len(got.list) {
							if !close_enough(got.list[i], exp.list[i]) {
								testing.expectf(t, false, "reference %d %s list[%d]: got %.17g want %.17g", ci, c.kind, i, got.list[i], exp.list[i])
							}
						}
					}
				case:
					testing.expectf(t, false, "reference %d unknown expected kind %q", ci, exp.kind)
				}
				shapenodes.value_destroy(&got)
			}
		}
		delete(inputs)
		delete(node.params)
	}
}

