// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:strings"
import "core:math"
import "src:shapenodes"

expect_contains :: proc(t: ^testing.T, text: string, needle: string, label := "") {
	ok := strings.contains(text, needle)
	if len(label) > 0 {
		testing.expectf(t, ok, "%s: %q should contain %q", label, text, needle)
	} else {
		testing.expectf(t, ok, "%q should contain %q", text, needle)
	}
}

expect_strings :: proc(t: ^testing.T, got: []string, want: []string, label := "") {
	if len(got) != len(want) {
		testing.expectf(t, false, "%s: length mismatch: got %v (%d), want %v (%d)", label, got, len(got), want, len(want))
		return
	}
	for i in 0..<len(got) {
		if got[i] != want[i] {
			testing.expectf(t, false, "%s: index %d: got %q, want %q (got %v, want %v)", label, i, got[i], want[i], got, want)
			return
		}
	}
	testing.expect(t, true, label)
}

close_enough :: proc(actual, expected: f64) -> bool {
	d := math.abs(actual - expected)
	if d <= 1e-9 {
		return true
	}
	scale := math.abs(expected)
	if scale > 1 {
		return d <= 1e-9 * scale
	}
	return false
}

expect_f64_close :: proc(t: ^testing.T, actual, expected, eps: f64, label: string) {
	testing.expectf(t, math.abs(actual - expected) <= eps, "%s: got %.17g, want %.17g", label, actual, expected)
}

g_add_node_at :: proc(t: ^testing.T, g: ^shapenodes.Graph, kind, id: string, x, y: f64) -> bool {
	err: shapenodes.Error
	_, ok := shapenodes.graph_add_node(g, kind, id, x, y, &err)
	testing.expectf(t, ok, "graph_add_node(%s, %s) failed: %s", kind, id, shapenodes.err_text(&err))
	return ok
}

g_add_node :: proc(t: ^testing.T, g: ^shapenodes.Graph, kind, id: string) -> bool {
	return g_add_node_at(t, g, kind, id, 0, 0)
}

g_set_num :: proc(t: ^testing.T, g: ^shapenodes.Graph, id, name: string, v: f64) {
	err: shapenodes.Error
	ok := shapenodes.graph_set_param_number(g, id, name, v, &err)
	testing.expectf(t, ok, "set_param_number(%s.%s=%v) failed: %s", id, name, v, shapenodes.err_text(&err))
}

g_set_text :: proc(t: ^testing.T, g: ^shapenodes.Graph, id, name, v: string) {
	err: shapenodes.Error
	ok := shapenodes.graph_set_param_text(g, id, name, v, &err)
	testing.expectf(t, ok, "set_param_text(%s.%s=%q) failed: %s", id, name, v, shapenodes.err_text(&err))
}

g_add_number :: proc(t: ^testing.T, g: ^shapenodes.Graph, id: string, value := f64(0)) {
	if g_add_node(t, g, "number", id) {
		g_set_num(t, g, id, "value", value)
	}
}

g_add_maths :: proc(t: ^testing.T, g: ^shapenodes.Graph, id: string, operation := "add") {
	if g_add_node(t, g, "maths", id) {
		g_set_text(t, g, id, "operation", operation)
	}
}

g_add_output :: proc(t: ^testing.T, g: ^shapenodes.Graph, id: string) {
	g_add_node(t, g, "output", id)
}

g_connect_ok :: proc(t: ^testing.T, g: ^shapenodes.Graph, from_id, from_port, to_id, to_port: string) -> string {
	err: shapenodes.Error
	id, ok := shapenodes.graph_connect(g, from_id, from_port, to_id, to_port, &err)
	testing.expectf(t, ok, "connect %s.%s -> %s.%s failed: %s", from_id, from_port, to_id, to_port, shapenodes.err_text(&err))
	return id
}

expect_graph_error_text :: proc(t: ^testing.T, text, needle, label: string) {
	testing.expectf(t, strings.contains(text, needle), "%s: error %q should contain %q", label, text, needle)
}

// Build a standalone Node with default params (strings are static defaults, not owned).
make_test_node :: proc(kind: string) -> (node: shapenodes.Node, entry: ^shapenodes.Node_Type) {
	entry = shapenodes.get_node_type(kind)
	node = shapenodes.Node{id = "test", kind = kind}
	node.params = make(map[string]shapenodes.Param_Value)
	if entry != nil {
		for def in entry.params {
			switch def.kind {
			case .Number:
				node.params[def.name] = shapenodes.Param_Value{kind = .Number, number = def.default_number}
			case .Text, .Select, .Formula:
				node.params[def.name] = shapenodes.Param_Value{kind = def.kind, text = def.default_text}
			}
		}
	}
	return node, entry
}

test_node_set_number :: proc(node: ^shapenodes.Node, name: string, v: f64) {
	node.params[name] = shapenodes.Param_Value{kind = .Number, number = v}
}

test_node_set_text :: proc(node: ^shapenodes.Node, name, v: string) {
	node.params[name] = shapenodes.Param_Value{kind = .Text, text = v}
}

finite_f64 :: proc(x: f64) -> bool {
	return !math.is_nan(x) && !math.is_inf(x, 0)
}
