// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:os"
import "src:shapenodes"

graph_json_owned :: proc(g: ^shapenodes.Graph) -> string {
	return shapenodes.graph_to_json(g)
}

expect_graph_json_same :: proc(t: ^testing.T, g: ^shapenodes.Graph, expected_json, label: string) {
	after := graph_json_owned(g)
	defer shapenodes.free_owned_string(after)
	testing.expectf(t, after == expected_json, "%s: graph changed:\nbefore: %s\nafter:  %s", label, expected_json, after)
}

graph_expect_from_json_error :: proc(t: ^testing.T, text, needle, label: string) {
	err: shapenodes.Error
	g, ok := shapenodes.graph_from_json_text(text, &err)
	if ok {
		shapenodes.graph_destroy(&g)
		testing.expectf(t, false, "%s: malformed graph was accepted", label)
		return
	}
	expect_graph_error_text(t, shapenodes.err_text(&err), needle, label)
}

@(test)
shapenodes_graph_add_get_auto_ids_duplicate_unknown :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	err: shapenodes.Error
	id, ok := shapenodes.graph_add_node(&g, "number", "n1", 10, 20, &err)
	testing.expect(t, ok && id == "n1", "add n1")
	node := shapenodes.graph_get_node(&g, "n1")
	testing.expect(t, node != nil, "get n1")
	if node != nil {
		testing.expect_value(t, node.id, "n1")
		testing.expect_value(t, node.kind, "number")
		testing.expect_value(t, node.x, 10.0)
		testing.expect_value(t, node.y, 20.0)
		pv, has := node.params["value"]
		testing.expect(t, has && pv.kind == .Number && pv.number == 0, "default value 0")
	}
	shapenodes.graph_set_param_number(&g, "n1", "value", 3, &err)
	testing.expect(t, shapenodes.graph_get_node(&g, "n1").params["value"].number == 3, "set value 3")

	a_id, aok := shapenodes.graph_add_node(&g, "number", "", 0, 0, &err)
	testing.expect(t, aok && a_id == "number-1", "auto id number-1")
	shapenodes.graph_set_param_number(&g, a_id, "value", 1, &err)
	b_id, bok := shapenodes.graph_add_node(&g, "number", "", 0, 0, &err)
	testing.expect(t, bok && b_id == "number-2", "auto id number-2")
	shapenodes.graph_set_param_number(&g, b_id, "value", 2, &err)
	m_id, mok := shapenodes.graph_add_node(&g, "maths", "", 0, 0, &err)
	testing.expect(t, mok && m_id == "maths-1", "auto id maths-1")
	mnode := shapenodes.graph_get_node(&g, "maths-1")
	testing.expect(t, mnode != nil, "get maths-1")
	if mnode != nil {
		pv, has := mnode.params["operation"]
		testing.expect(t, has && pv.text == "add", "maths default operation add")
	}

	// Auto ids avoid explicitly taken ids.
	g2 := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g2)
	_, ok2 := shapenodes.graph_add_node(&g2, "number", "number-1", 0, 0, &err)
	testing.expect(t, ok2, "explicit number-1")
	c_id, cok := shapenodes.graph_add_node(&g2, "number", "", 0, 0, &err)
	testing.expect(t, cok && c_id == "number-2", "auto skips taken id")

	// Duplicate id.
	_, dupok := shapenodes.graph_add_node(&g, "number", "n1", 0, 0, &err)
	testing.expect(t, !dupok, "duplicate id rejected")
	expect_graph_error_text(t, shapenodes.err_text(&err), "same id 'n1'", "duplicate id")

	// Unknown / missing kind.
	_, badok := shapenodes.graph_add_node(&g, "bogus", "bad1", 0, 0, &err)
	testing.expect(t, !badok, "unknown kind rejected")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Unknown node kind 'bogus'", "unknown kind")
	_, badok2 := shapenodes.graph_add_node(&g, "", "bad2", 0, 0, &err)
	testing.expect(t, !badok2, "empty kind rejected")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Unknown node kind", "empty kind")

	// Undeclared params are refused.
	extra_err: shapenodes.Error
	exok := shapenodes.graph_set_param_number(&g, "n1", "nonsense", 5, &extra_err)
	testing.expect(t, !exok, "unknown param rejected")
	expect_graph_error_text(t, shapenodes.err_text(&extra_err), "has no parameter 'nonsense'", "unknown param")
	testing.expect(t, shapenodes.graph_get_node(&g, "n1").params["value"].number == 3, "value unchanged")
}

@(test)
shapenodes_graph_remove_node_removes_attached_edges :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "a", 1)
	g_add_number(t, &g, "b", 2)
	g_add_node(t, &g, "maths", "m")
	g_add_node(t, &g, "compare", "c")
	g_connect_ok(t, &g, "a", "value", "m", "a")
	g_connect_ok(t, &g, "b", "value", "m", "b")
	g_connect_ok(t, &g, "m", "result", "c", "a")
	// edgesOf equivalent: count edges touching m by JSON or direct edges slice.
	count_touching := proc(g: ^shapenodes.Graph, id: string) -> int {
		n := 0
		for e in g.edges {
			if e.from_node == id || e.to_node == id {
				n += 1
			}
		}
		return n
	}
	testing.expect_value(t, count_touching(&g, "m"), 3)
	testing.expect(t, !shapenodes.graph_remove_node(&g, "does-not-exist"), "remove missing false")
	testing.expect(t, shapenodes.graph_remove_node(&g, "m"), "remove m true")
	testing.expect(t, shapenodes.graph_get_node(&g, "m") == nil, "m gone")
	testing.expect_value(t, count_touching(&g, "m"), 0)
	testing.expect_value(t, len(g.edges), 0)
	testing.expect_value(t, len(g.nodes), 3)

	g_connect_ok(t, &g, "a", "value", "c", "b")
	testing.expect_value(t, len(g.edges), 1)
	testing.expect(t, shapenodes.graph_remove_node(&g, "a"), "remove a true")
	testing.expect_value(t, len(g.edges), 0)
	testing.expect(t, shapenodes.graph_get_node(&g, "b") != nil && shapenodes.graph_get_node(&g, "c") != nil, "b,c remain")
}

@(test)
shapenodes_graph_connect_replaces_input_and_unique_ids :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "x", 1)
	g_add_number(t, &g, "y", 2)
	g_add_node(t, &g, "maths", "m")
	g_add_node(t, &g, "compare", "cmp")

	e1 := g_connect_ok(t, &g, "x", "value", "m", "a")
	edge, has := shapenodes.graph_get_input_edge(&g, "m", "a")
	testing.expect(t, has && edge.from_node == "x" && edge.from_port == "value" && edge.to_node == "m" && edge.to_port == "a", "edge endpoints")
	testing.expect(t, len(e1) > 0, "edge id non-empty")

	e2 := g_connect_ok(t, &g, "y", "value", "m", "a")
	testing.expect(t, e2 != e1, "replacement edge id differs")
	edge2, has2 := shapenodes.graph_get_input_edge(&g, "m", "a")
	testing.expect(t, has2 && edge2.id == e2 && edge2.from_node == "y", "input edge replaced")
	testing.expect_value(t, len(g.edges), 1)
	testing.expect_value(t, g.edges[0].id, e2)

	e3 := g_connect_ok(t, &g, "m", "result", "cmp", "a")
	e4 := g_connect_ok(t, &g, "x", "value", "cmp", "b")
	testing.expect(t, e2 != e3 && e2 != e4 && e3 != e4, "unique edge ids")
	testing.expect_value(t, len(g.edges), 3)
}

@(test)
shapenodes_graph_disconnect_and_disconnect_input :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "x", 1)
	g_add_number(t, &g, "y", 2)
	g_add_node(t, &g, "maths", "m")

	edge_a := g_connect_ok(t, &g, "x", "value", "m", "a")
	edge_b := g_connect_ok(t, &g, "y", "value", "m", "b")
	testing.expect(t, shapenodes.graph_disconnect(&g, edge_a), "disconnect edge A")
	_, has_a := shapenodes.graph_get_input_edge(&g, "m", "a")
	testing.expect(t, !has_a, "m.a disconnected")
	testing.expect(t, !shapenodes.graph_disconnect(&g, "edge-that-does-not-exist"), "disconnect missing false")
	edge_b2, has_b := shapenodes.graph_get_input_edge(&g, "m", "b")
	testing.expect(t, has_b && edge_b2.id == edge_b && edge_b2.from_node == "y", "m.b intact")

	testing.expect(t, shapenodes.graph_disconnect_input(&g, "m", "b"), "disconnect_input m.b")
	_, has_b2 := shapenodes.graph_get_input_edge(&g, "m", "b")
	testing.expect(t, !has_b2, "m.b disconnected")
	testing.expect(t, !shapenodes.graph_disconnect_input(&g, "m", "b"), "disconnect_input missing false")
	testing.expect(t, !shapenodes.graph_disconnect_input(&g, "m", "nope"), "disconnect_input bad port false")
	testing.expect_value(t, len(g.edges), 0)
}

@(test)
shapenodes_graph_wrong_type_connections_refused_unchanged :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node_at(t, &g, "box", "solid", 0, 0)
	g_add_node(t, &g, "maths", "m")
	g_add_node(t, &g, "compare", "cmp")
	g_add_node(t, &g, "and", "and1")
	g_add_number(t, &g, "num", 1)

	before := graph_json_owned(&g)
	defer shapenodes.free_owned_string(before)

	err: shapenodes.Error
	_, ok := shapenodes.graph_connect(&g, "solid", "shape", "m", "a", &err)
	testing.expect(t, !ok, "shape->number refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Wrong type", "shape->number type")
	expect_graph_error_text(t, shapenodes.err_text(&err), "shape", "shape->number shape")
	expect_graph_error_text(t, shapenodes.err_text(&err), "number", "shape->number number")
	expect_graph_error_text(t, shapenodes.err_text(&err), "input", "shape->number input")
	expect_graph_json_same(t, &g, before, "shape->number unchanged")

	_, ok = shapenodes.graph_connect(&g, "cmp", "result", "m", "b", &err)
	testing.expect(t, !ok, "boolean->number refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Wrong type", "bool->number type")
	expect_graph_error_text(t, shapenodes.err_text(&err), "true/false", "bool->number label")
	expect_graph_error_text(t, shapenodes.err_text(&err), "number", "bool->number number")
	expect_graph_json_same(t, &g, before, "bool->number unchanged")

	_, ok = shapenodes.graph_connect(&g, "num", "value", "and1", "a", &err)
	testing.expect(t, !ok, "number->boolean refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Wrong type", "number->bool type")
	expect_graph_error_text(t, shapenodes.err_text(&err), "number", "number->bool number")
	expect_graph_error_text(t, shapenodes.err_text(&err), "true/false", "number->bool label")
	expect_graph_json_same(t, &g, before, "number->bool unchanged")
}

@(test)
shapenodes_graph_loops_refused_unchanged :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node(t, &g, "maths", "m1")
	g_add_node(t, &g, "maths", "m2")
	g_add_node(t, &g, "maths", "m3")
	err: shapenodes.Error

	before := graph_json_owned(&g)
	defer shapenodes.free_owned_string(before)
	_, ok := shapenodes.graph_connect(&g, "m1", "result", "m1", "a", &err)
	testing.expect(t, !ok, "self loop refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "loop", "self loop")
	expect_graph_json_same(t, &g, before, "self loop unchanged")

	g_connect_ok(t, &g, "m1", "result", "m2", "a")
	before2 := graph_json_owned(&g)
	defer shapenodes.free_owned_string(before2)
	_, ok = shapenodes.graph_connect(&g, "m2", "result", "m1", "a", &err)
	testing.expect(t, !ok, "two node loop refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "loop", "two node loop")
	expect_graph_json_same(t, &g, before2, "two node loop unchanged")

	g_connect_ok(t, &g, "m2", "result", "m3", "a")
	before3 := graph_json_owned(&g)
	defer shapenodes.free_owned_string(before3)
	_, ok = shapenodes.graph_connect(&g, "m3", "result", "m1", "a", &err)
	testing.expect(t, !ok, "three node loop refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "loop", "three node loop")
	expect_graph_json_same(t, &g, before3, "three node loop unchanged")
	testing.expect_value(t, len(g.edges), 2)
}

@(test)
shapenodes_graph_missing_nodes_ports_and_known_port_types :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_number(t, &g, "num", 1)
	g_add_node(t, &g, "maths", "m")
	err: shapenodes.Error

	_, ok := shapenodes.graph_connect(&g, "ghost", "value", "m", "a", &err)
	testing.expect(t, !ok, "missing source refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Node 'ghost' does not exist", "missing source msg")
	_, ok = shapenodes.graph_connect(&g, "num", "value", "ghost", "a", &err)
	testing.expect(t, !ok, "missing target refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "Node 'ghost' does not exist", "missing target msg")
	_, ok = shapenodes.graph_connect(&g, "num", "nope", "m", "a", &err)
	testing.expect(t, !ok, "missing output port refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "has no output named 'nope'", "missing output msg")
	_, ok = shapenodes.graph_connect(&g, "num", "value", "m", "nope", &err)
	testing.expect(t, !ok, "missing input port refused")
	expect_graph_error_text(t, shapenodes.err_text(&err), "has no input named 'nope'", "missing input msg")
	testing.expect_value(t, len(g.edges), 0)

	allowed := []shapenodes.Type{.Number, .Boolean, .Shape, .Any}
	seen := make(map[shapenodes.Type]bool)
	defer delete(seen)
	for entry in shapenodes.NODE_TYPES {
		for port in entry.inputs {
			found := false
			for a in allowed {
				if port.type == a { found = true; break }
			}
			testing.expectf(t, found, "%s.%s invalid port type %v", entry.kind, port.name, port.type)
			seen[port.type] = true
		}
		for port in entry.outputs {
			found := false
			for a in allowed {
				if port.type == a { found = true; break }
			}
			testing.expectf(t, found, "%s.%s invalid output type %v", entry.kind, port.name, port.type)
			seen[port.type] = true
		}
	}
	testing.expect_value(t, len(seen), len(allowed))
}

@(test)
shapenodes_graph_json_roundtrip_preserves_and_is_independent :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node_at(t, &g, "number", "n1", 12.5, -4)
	g_set_num(t, &g, "n1", "value", 7)
	g_add_node_at(t, &g, "slider", "s1", 30, 40)
	g_set_num(t, &g, "s1", "value", 0.25)
	g_set_num(t, &g, "s1", "min", 0)
	g_set_num(t, &g, "s1", "max", 2)
	g_set_num(t, &g, "s1", "step", 0.05)
	g_add_node_at(t, &g, "time", "t1", 50, 60)
	g_set_num(t, &g, "t1", "speed", 2.5)
	g_add_node_at(t, &g, "maths", "m1", 70, 80)
	g_set_text(t, &g, "m1", "operation", "multiply")
	g_add_node_at(t, &g, "bendFormula", "bend1", 90, 100)
	g_set_text(t, &g, "bend1", "formula", "[x, 2 * y, z]")
	g_connect_ok(t, &g, "n1", "value", "m1", "b")
	g_connect_ok(t, &g, "s1", "value", "m1", "a")

	doc := graph_json_owned(&g)
	defer shapenodes.free_owned_string(doc)
	expect_contains(t, doc, "\"version\":1", "version in doc")
	testing.expect_value(t, len(g.nodes), 5)
	testing.expect_value(t, len(g.edges), 2)

	err: shapenodes.Error
	g2, ok := shapenodes.graph_from_json_text(doc, &err)
	testing.expectf(t, ok, "roundtrip parse: %s", shapenodes.err_text(&err))
	if !ok { return }
	defer shapenodes.graph_destroy(&g2)
	doc2 := graph_json_owned(&g2)
	defer shapenodes.free_owned_string(doc2)
	testing.expectf(t, doc2 == doc, "roundtrip JSON equal:\n%s\nvs\n%s", doc, doc2)
	n1 := shapenodes.graph_get_node(&g2, "n1")
	testing.expect(t, n1 != nil && n1.x == 12.5 && n1.y == -4 && n1.params["value"].number == 7, "n1 preserved")
	m1 := shapenodes.graph_get_node(&g2, "m1")
	testing.expect(t, m1 != nil && m1.params["operation"].text == "multiply", "m1 operation preserved")
	edge, has := shapenodes.graph_get_input_edge(&g2, "m1", "b")
	testing.expect(t, has && edge.from_node == "n1" && edge.from_port == "value", "edge preserved")

	// Mutating graph does not affect earlier document or another graph.
	g_set_num(t, &g, "n1", "value", 55)
	shapenodes.graph_set_position(&g, "n1", 1000, 2000)
	expect_contains(t, doc, "\"value\":7", "earlier doc value unchanged")
	testing.expect(t, shapenodes.graph_get_node(&g2, "n1").params["value"].number == 7, "g2 independent of g mutation")
	testing.expect(t, shapenodes.graph_get_node(&g2, "n1").x == 12.5, "g2 position independent")

	// Mutating g2 does not affect a new graph loaded from its doc string.
	source := graph_json_owned(&g2)
	defer shapenodes.free_owned_string(source)
	g3, ok3 := shapenodes.graph_from_json_text(source, &err)
	testing.expect(t, ok3, "g3 parse")
	if ok3 {
		defer shapenodes.graph_destroy(&g3)
		g_set_num(t, &g2, "s1", "value", 0.99)
		testing.expect(t, shapenodes.graph_get_node(&g3, "s1").params["value"].number == 0.25, "g3 value independent")
		testing.expect(t, shapenodes.graph_get_node(&g2, "s1").params["value"].number == 0.99, "g2 mutated")
	}
}

@(test)
shapenodes_graph_from_json_empty_and_file_roundtrip :: proc(t: ^testing.T) {
	err: shapenodes.Error
	g, ok := shapenodes.graph_from_json_text("{\"version\":1,\"nodes\":[]}", &err)
	testing.expectf(t, ok, "empty graph parse: %s", shapenodes.err_text(&err))
	if ok {
		order, ook := shapenodes.graph_nodes_in_order(&g, &err)
		testing.expect(t, ook && len(order) == 0, "empty order")
		delete(order)
		doc := graph_json_owned(&g)
		testing.expect_value(t, doc, "{\"version\":1,\"nodes\":[],\"edges\":[]}")
		shapenodes.free_owned_string(doc)
		shapenodes.graph_destroy(&g)
	}

	// graph_save_file / graph_load_file roundtrip with cleanup.
	g2 := shapenodes.graph_init()
	g_add_number(t, &g2, "a", 4.25)
	g_add_node_at(t, &g2, "maths", "m", 10, 20)
	g_set_text(t, &g2, "m", "operation", "multiply")
	g_connect_ok(t, &g2, "a", "value", "m", "a")
	path := "tests_tmp_roundtrip_graph.json"
	testing.expectf(t, shapenodes.graph_save_file(&g2, path, &err), "save file: %s", shapenodes.err_text(&err))
	loaded, lok := shapenodes.graph_load_file(path, &err)
	testing.expectf(t, lok, "load file: %s", shapenodes.err_text(&err))
	_ = os.remove(path)
	if lok {
		ljson := graph_json_owned(&loaded)
		ojson := graph_json_owned(&g2)
		testing.expect_value(t, ljson, ojson)
		shapenodes.free_owned_string(ljson)
		shapenodes.free_owned_string(ojson)
		shapenodes.graph_destroy(&loaded)
	}
	shapenodes.graph_destroy(&g2)
}

@(test)
shapenodes_graph_from_json_rejects_malformed_data :: proc(t: ^testing.T) {
	graph_expect_from_json_error(t, "", "JSON", "empty text syntax")
	graph_expect_from_json_error(t, "{not json", "JSON", "bad JSON syntax")
	graph_expect_from_json_error(t, "null", "JSON object", "null")
	graph_expect_from_json_error(t, "[]", "JSON object", "array")
	graph_expect_from_json_error(t, "\"not json\"", "JSON object", "string")
	graph_expect_from_json_error(t, "{\"version\":2,\"nodes\":[],\"edges\":[]}", "version", "bad version 2")
	graph_expect_from_json_error(t, "{\"version\":\"1\",\"nodes\":[],\"edges\":[]}", "version", "bad version string")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":{},\"edges\":[]}", "nodes", "nodes not array")
	graph_expect_from_json_error(t, "{\"version\":1,\"edges\":[]}", "nodes", "missing nodes")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[],\"edges\":{}}", "edges", "edges not array")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[1],\"edges\":[]}", "node must be an object", "node not object")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"kind\":\"number\"}],\"edges\":[]}", "id", "missing id")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"\",\"kind\":\"number\"}],\"edges\":[]}", "id", "empty id")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"dup\",\"kind\":\"number\"},{\"id\":\"dup\",\"kind\":\"number\"}],\"edges\":[]}", "same id 'dup'", "duplicate node id")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\",\"params\":7}],\"edges\":[]}", "params", "params not object")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"}],\"edges\":[5]}", "edge must be an object", "edge not object")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"},{\"id\":\"m\",\"kind\":\"maths\"}],\"edges\":[{\"from\":{\"node\":\"a\"},\"to\":{\"node\":\"m\",\"port\":\"a\"}}]}", "edge needs a start and an end", "edge missing port")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"}],\"edges\":[{\"from\":{\"node\":\"a\",\"port\":\"value\"},\"to\":{\"node\":\"ghost\",\"port\":\"a\"}}]}", "not there", "edge missing node")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"}],\"edges\":[{\"from\":{\"node\":\"a\",\"port\":\"value\"},\"to\":{\"node\":\"ghost\",\"port\":\"a\"}}]}", "ghost", "edge missing node id")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"},{\"id\":\"m\",\"kind\":\"maths\"}],\"edges\":[{\"from\":{\"node\":\"a\",\"port\":\"nope\"},\"to\":{\"node\":\"m\",\"port\":\"a\"}}]}", "has no output named 'nope'", "edge bad source port")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"},{\"id\":\"m\",\"kind\":\"maths\"}],\"edges\":[{\"from\":{\"node\":\"a\",\"port\":\"value\"},\"to\":{\"node\":\"m\",\"port\":\"nope\"}}]}", "has no input named 'nope'", "edge bad target port")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"p\",\"kind\":\"box\"},{\"id\":\"m\",\"kind\":\"maths\"}],\"edges\":[{\"from\":{\"node\":\"p\",\"port\":\"shape\"},\"to\":{\"node\":\"m\",\"port\":\"a\"}}]}", "Wrong type", "edge wrong type")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"a\",\"kind\":\"number\"},{\"id\":\"b\",\"kind\":\"number\"},{\"id\":\"m\",\"kind\":\"maths\"}],\"edges\":[{\"id\":\"e1\",\"from\":{\"node\":\"a\",\"port\":\"value\"},\"to\":{\"node\":\"m\",\"port\":\"a\"}},{\"id\":\"e2\",\"from\":{\"node\":\"b\",\"port\":\"value\"},\"to\":{\"node\":\"m\",\"port\":\"a\"}}]}", "already has a wire", "duplicate wire into input")
	graph_expect_from_json_error(t, "{\"version\":1,\"nodes\":[{\"id\":\"m1\",\"kind\":\"maths\"},{\"id\":\"m2\",\"kind\":\"maths\"}],\"edges\":[{\"from\":{\"node\":\"m1\",\"port\":\"result\"},\"to\":{\"node\":\"m2\",\"port\":\"a\"}},{\"from\":{\"node\":\"m2\",\"port\":\"result\"},\"to\":{\"node\":\"m1\",\"port\":\"a\"}}]}", "Loop", "edge loop")
}

@(test)
shapenodes_graph_topological_stable_order :: proc(t: ^testing.T) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	g_add_node(t, &g, "output", "out")
	g_add_node(t, &g, "compare", "cmp")
	g_add_node(t, &g, "maths", "m")
	g_add_number(t, &g, "a", 1)
	g_add_number(t, &g, "b", 2)
	g_connect_ok(t, &g, "a", "value", "m", "a")
	g_connect_ok(t, &g, "b", "value", "m", "b")
	g_connect_ok(t, &g, "m", "result", "cmp", "a")
	g_connect_ok(t, &g, "cmp", "result", "out", "value")

	err: shapenodes.Error
	order_idx, ok := shapenodes.graph_nodes_in_order(&g, &err)
	testing.expectf(t, ok, "order ok: %s", shapenodes.err_text(&err))
	order := make([dynamic]string)
	defer delete(order)
	for idx in order_idx {
		append(&order, g.nodes[idx].id)
	}
	delete(order_idx)
	testing.expect_value(t, len(order), 5)
	pos := proc(order: []string, id: string) -> int {
		for i in 0..<len(order) {
			if order[i] == id { return i }
		}
		return -1
	}
	testing.expect(t, pos(order[:], "a") < pos(order[:], "m"), "a before m")
	testing.expect(t, pos(order[:], "b") < pos(order[:], "m"), "b before m")
	testing.expect(t, pos(order[:], "m") < pos(order[:], "cmp"), "m before cmp")
	testing.expect(t, pos(order[:], "cmp") < pos(order[:], "out"), "cmp before out")
	for e in g.edges {
		testing.expectf(t, pos(order[:], e.from_node) < pos(order[:], e.to_node), "%s before %s", e.from_node, e.to_node)
	}
	order2_idx, ok2 := shapenodes.graph_nodes_in_order(&g, &err)
	testing.expect(t, ok2, "second order ok")
	order2 := make([dynamic]string)
	defer delete(order2)
	for idx in order2_idx {
		append(&order2, g.nodes[idx].id)
	}
	delete(order2_idx)
	expect_strings(t, order2[:], order[:], "deterministic order")

	// Independent nodes keep insertion order.
	g2 := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g2)
	g_add_number(t, &g2, "i1")
	g_add_number(t, &g2, "i2")
	g_add_number(t, &g2, "i3")
	o2_idx, o2ok := shapenodes.graph_nodes_in_order(&g2, &err)
	testing.expect(t, o2ok, "g2 order ok")
	o2 := make([dynamic]string)
	defer delete(o2)
	for idx in o2_idx {
		append(&o2, g2.nodes[idx].id)
	}
	delete(o2_idx)
	expect_strings(t, o2[:], []string{"i1", "i2", "i3"}, "independent insertion order")

	// Independent node inserted between dependencies still ordered deterministically.
	g3 := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g3)
	g_add_node(t, &g3, "number", "late")
	g_add_node(t, &g3, "number", "src")
	g_add_node(t, &g3, "output", "sink")
	g_connect_ok(t, &g3, "src", "value", "sink", "value")
	o3_idx, o3ok := shapenodes.graph_nodes_in_order(&g3, &err)
	testing.expect(t, o3ok, "g3 order ok")
	o3 := make([dynamic]string)
	defer delete(o3)
	for idx in o3_idx {
		append(&o3, g3.nodes[idx].id)
	}
	delete(o3_idx)
	testing.expect(t, pos(o3[:], "src") < pos(o3[:], "sink"), "src before sink")
	testing.expect(t, pos(o3[:], "late") < pos(o3[:], "src"), "late before src")

}
