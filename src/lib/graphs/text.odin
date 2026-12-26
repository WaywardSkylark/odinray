// SPDX-License-Identifier: GPL-2.0-or-later
package graphs

import "core:fmt"
import "core:strings"
import "../errortext"

// ---- JSON serialization / parsing ----

// The text of a graph, all on one line; the same graph always gives the same bytes. extra is what the program keeps
// beside the nodes, already as JSON and starting with a comma: `,"title":"x"`. The caller frees the text.
graph_to_json :: proc(g: ^Graph($V, $T), extra := "", allocator := context.allocator) -> string {
	context.allocator = allocator
	sb := strings.Builder{}
	strings.write_string(&sb, "{\"version\":1,\"nodes\":[")
	for i in 0..<len(g.nodes) {
		if i > 0 {
			strings.write_byte(&sb, ',')
		}
		node := &g.nodes[i]
		strings.write_string(&sb, "{\"id\":")
		json_write_escaped_string(&sb, node.id)
		strings.write_string(&sb, ",\"kind\":")
		json_write_escaped_string(&sb, node.kind)
		strings.write_string(&sb, ",\"x\":")
		json_write_number(&sb, node.x)
		strings.write_string(&sb, ",\"y\":")
		json_write_number(&sb, node.y)
		strings.write_string(&sb, ",\"params\":{")
		entry := find_kind(g.kinds, node.kind)
		first := true
		if entry != nil {
			for def in entry.params {
				if !first {
					strings.write_byte(&sb, ',')
				}
				first = false
				json_write_escaped_string(&sb, def.name)
				strings.write_byte(&sb, ':')
				pv, ok := node.params[def.name]
				if !ok {
					pv = default_param_value(def)
					// default text must be freed after writing
					if def.kind == .Number {
						json_write_number(&sb, pv.number)
					} else {
						json_write_escaped_string(&sb, pv.text)
						free_owned_string(pv.text)
					}
				} else if def.kind == .Number {
					json_write_number(&sb, pv.number)
				} else {
					json_write_escaped_string(&sb, pv.text)
				}
			}
		}
		strings.write_string(&sb, "}")
		if entry != nil && len(node.inputs) > 0 {
			strings.write_string(&sb, ",\"inputs\":{")
			first = true
			for port in entry.inputs {
				value, set := node.inputs[port.name]
				if !set {
					continue
				}
				if !first {
					strings.write_byte(&sb, ',')
				}
				first = false
				json_write_escaped_string(&sb, port.name)
				strings.write_byte(&sb, ':')
				switch setting in g.kinds.to_setting(value) {
				case bool:
					strings.write_string(&sb, setting ? "true" : "false")
				case f64:
					json_write_number(&sb, setting)
				}
			}
			strings.write_string(&sb, "}")
		}
		strings.write_string(&sb, "}")
	}
	strings.write_string(&sb, "],\"edges\":[")
	for i in 0..<len(g.edges) {
		if i > 0 {
			strings.write_byte(&sb, ',')
		}
		e := g.edges[i]
		strings.write_string(&sb, "{\"id\":")
		json_write_escaped_string(&sb, e.id)
		strings.write_string(&sb, ",\"from\":{\"node\":")
		json_write_escaped_string(&sb, e.from_node)
		strings.write_string(&sb, ",\"port\":")
		json_write_escaped_string(&sb, e.from_port)
		strings.write_string(&sb, "},\"to\":{\"node\":")
		json_write_escaped_string(&sb, e.to_node)
		strings.write_string(&sb, ",\"port\":")
		json_write_escaped_string(&sb, e.to_port)
		strings.write_string(&sb, "}}")
	}
	strings.write_string(&sb, "]")
	strings.write_string(&sb, extra)
	strings.write_string(&sb, "}")
	return builder_finish(&sb)
}

@(private)
json_value_js_string :: proc(v: ^Json_Value) -> string {
	// Always returns an owned allocation so callers can free it uniformly.
	if v == nil {
		return strings.clone("undefined")
	}
	switch v.kind {
	case .Null:
		return strings.clone("null")
	case .Bool:
		return strings.clone(v.boolean ? "true" : "false")
	case .Number:
		if is_finite(v.number) {
			return fmt.aprintf("%v", v.number)
		}
		if v.number != v.number {
			return strings.clone("NaN")
		}
		return strings.clone(v.number > 0 ? "Infinity" : "-Infinity")
	case .String:
		return strings.clone(v.string)
	case .Array:
		return strings.clone("[object Array]")
	case .Object:
		return strings.clone("[object Object]")
	}
	return strings.clone("")
}

@(private)
Graph_Input_Key :: struct {
	node: string,
	port: string,
}

// The graph in a text read with json_parse_text, which it doesn't need afterwards. Everything is checked: a text that
// is not a sound graph is an error, with nothing to free. Settings of the wrong type or too big for a number keep their
// default; members the package doesn't know are passed over, for the program to read from root.
graph_from_json :: proc(kinds: ^Kinds($V, $T), root: ^Json_Value, err: ^errortext.Error, allocator := context.allocator) -> (Graph(V, T), bool) {
	context.allocator = allocator
	errortext.clear(err)
	if root.kind != .Object {
		errortext.set(err, "A graph file must be a JSON object.")
		return {}, false
	}
	if ver, vok := json_lookup(root, "version"); vok {
		if !(ver.kind == .Number && ver.number == 1) {
			vs := json_value_js_string(ver)
			errortext.set(err, "Unsupported graph file version: %s.", vs)
			free_owned_string(vs)
			return {}, false
		}
	}
	nodes_val, nok := json_lookup(root, "nodes")
	if !nok || nodes_val.kind != .Array {
		errortext.set(err, "The graph file needs a list of nodes.")
		return {}, false
	}
	edges_val: ^Json_Value = nil
	has_edges := false
	if ev, eok := json_lookup(root, "edges"); eok {
		if ev.kind != .Array {
			errortext.set(err, "The graph file needs a list of edges.")
			return {}, false
		}
		edges_val = ev
		has_edges = true
	}

	g := graph_init(kinds)
	success := false
	defer {
		if !success {
			graph_destroy(&g)
		}
	}

	limits := kinds.limits
	if limits.nodes > 0 && len(nodes_val.array) > limits.nodes {
		errortext.set(err, "The graph has %d nodes; the limit is %d.", len(nodes_val.array), limits.nodes)
		return {}, false
	}
	if has_edges && limits.wires > 0 && len(edges_val.array) > limits.wires {
		errortext.set(err, "The graph has %d wires; the limit is %d.", len(edges_val.array), limits.wires)
		return {}, false
	}
	left_out := make(map[string]bool)   // ids of nodes of a kind not known here; the wires to them go too
	defer delete(left_out)

	for raw in nodes_val.array {
		if raw.kind != .Object {
			errortext.set(err, "Each node must be an object.")
			return {}, false
		}
		kind_val, kok := json_lookup(raw, "kind")
		entry: ^Node_Kind(V, T)
		kind_str := ""
		if kok && kind_val.kind == .String {
			kind_str = kind_val.string
			entry = find_kind(kinds, kind_str)
		}
		if entry == nil {
			if !kok {
				errortext.set(err, "Unknown node kind 'undefined'.")
			} else if kind_val.kind == .String {
				if kinds.unknown_nodes == .Refuse {
					errortext.set(err, "Unknown node kind '%s'.", kind_str)
					return {}, false
				}
				if id_val, found := json_lookup(raw, "id"); found && id_val.kind == .String do left_out[id_val.string] = true
				graph_note_left_out(&g, kind_str)
				continue
			} else {
				ks := json_value_js_string(kind_val)
				errortext.set(err, "Unknown node kind '%s'.", ks)
				free_owned_string(ks)
			}
			return {}, false
		}
		id_val, idok := json_lookup(raw, "id")
		if !idok || id_val.kind != .String || len(id_val.string) == 0 {
			errortext.set(err, "Every node needs a non-empty id.")
			return {}, false
		}
		if limits.id_chars > 0 && len(id_val.string) > limits.id_chars {
			errortext.set(err, "The id of a node is too long.")
			return {}, false
		}
		if graph_get_node(&g, id_val.string) != nil {
			errortext.set(err, "Two nodes have the same id '%s'.", id_val.string)
			return {}, false
		}
		x: f64 = 0
		if xv, xok := json_lookup(raw, "x"); xok && xv.kind == .Number && is_finite(xv.number) {
			x = xv.number
		}
		y: f64 = 0
		if yv, yok := json_lookup(raw, "y"); yok && yv.kind == .Number && is_finite(yv.number) {
			y = yv.number
		}
		params_raw: ^Json_Value = nil
		if pv, pok2 := json_lookup(raw, "params"); pok2 {
			if pv.kind != .Object {
				errortext.set(err, "The params of node '%s' must be an object.", id_val.string)
				return {}, false
			}
			params_raw = pv
		}
		inputs_raw, has_inputs := json_lookup(raw, "inputs")
		if has_inputs && inputs_raw.kind != .Object {
			errortext.set(err, "The inputs of node '%s' must be an object.", id_val.string)
			return {}, false
		}
		id_added, aok := graph_add_node(&g, kind_str, id_val.string, x, y, err)
		if !aok {
			return {}, false
		}
		node := graph_get_node(&g, id_added)
		if params_raw != nil && node != nil {
			for def in entry.params {
				pv_json, present := json_lookup(params_raw, def.name)
				if !present {
					continue
				}
				used := false
				new_pv: Param_Value
				if def.kind == .Number {
					if pv_json.kind == .Number && is_finite(pv_json.number) {
						new_pv = Param_Value{kind = .Number, number = pv_json.number}
						used = true
					}
				} else {
					if pv_json.kind == .String {
						if limits.text_chars > 0 && len(pv_json.string) > limits.text_chars {
							errortext.set(err, "The %s of node '%s' is too long.", def.name, id_val.string)
							return {}, false
						}
						new_pv = Param_Value{kind = def.kind, text = strings.clone(pv_json.string)}
						used = true
					}
				}
				if used {
					if old, exists := node.params[def.name]; exists {
						free_owned_string(old.text)
					}
					node.params[def.name] = new_pv
				}
			}
		}
		if has_inputs && node != nil {
			for port in entry.inputs {
				in_json, present := json_lookup(inputs_raw, port.name)
				if !present {
					continue
				}
				setting: Setting
				#partial switch in_json.kind {
				case .Number:
					setting = in_json.number
				case .Bool:
					setting = in_json.boolean
				case:
					continue
				}
				value := kinds.from_setting(setting)
				if port_accepts(kinds, port, value) {
					node_store_input(&g, node, port, value)
				}
			}
		}
	}

	raw_edges: []^Json_Value = nil
	if has_edges && edges_val != nil {
		raw_edges = edges_val.array[:]
	}
	used_edge_ids := make(map[string]bool)
	edge_ids := make([]string, len(raw_edges))
	defer {
		for s in edge_ids {
			free_owned_string(s)
		}
		delete(edge_ids)
		delete(used_edge_ids)
	}
	// Reserve kept edge ids before generating any replacement ids.
	for i in 0..<len(raw_edges) {
		raw := raw_edges[i]
		if raw.kind == .Object {
			if idv, ok := json_lookup(raw, "id"); ok && idv.kind == .String && len(idv.string) > 0 {
				if !used_edge_ids[idv.string] {
					edge_ids[i] = strings.clone(idv.string)
					used_edge_ids[idv.string] = true
				}
			}
		}
	}
	edge_counter := 1
	for i in 0..<len(raw_edges) {
		if len(edge_ids[i]) > 0 {
			continue
		}
		for {
			cand := fmt.aprintf("e%d", edge_counter)
			edge_counter += 1
			if used_edge_ids[cand] {
				free_owned_string(cand)
				continue
			}
			edge_ids[i] = cand
			used_edge_ids[cand] = true
			break
		}
	}

	used_inputs := make(map[Graph_Input_Key]bool)
	defer delete(used_inputs)
	for i in 0..<len(raw_edges) {
		raw := raw_edges[i]
		if raw.kind != .Object {
			errortext.set(err, "Each edge must be an object.")
			return {}, false
		}
		from_val, fok := json_lookup(raw, "from")
		to_val, tok := json_lookup(raw, "to")
		if !fok || !tok || from_val.kind != .Object || to_val.kind != .Object {
			errortext.set(err, "An edge needs a start and an end with a node and a port.")
			return {}, false
		}
		from_node_v, fno := json_lookup(from_val, "node")
		from_port_v, fpo := json_lookup(from_val, "port")
		to_node_v, tno := json_lookup(to_val, "node")
		to_port_v, tpo := json_lookup(to_val, "port")
		if !fno || !fpo || !tno || !tpo ||
			from_node_v.kind != .String || from_port_v.kind != .String ||
			to_node_v.kind != .String || to_port_v.kind != .String {
			errortext.set(err, "An edge needs a start and an end with a node and a port.")
			return {}, false
		}
		from_node_id := from_node_v.string
		from_port := from_port_v.string
		to_node_id := to_node_v.string
		to_port := to_port_v.string
		if left_out[from_node_id] || left_out[to_node_id] {
			continue
		}
		from_node := graph_get_node(&g, from_node_id)
		to_node := graph_get_node(&g, to_node_id)
		if from_node == nil || to_node == nil {
			missing := from_node == nil ? from_node_id : to_node_id
			errortext.set(err, "A wire points to a node that is not there: '%s'.", missing)
			return {}, false
		}
		from_entry := find_kind(g.kinds, from_node.kind)
		to_entry := find_kind(g.kinds, to_node.kind)
		out_port, out_ok := graph_find_port(from_entry.outputs, from_port)
		if !out_ok {
			buf: [256]u8
			errortext.set(err, "%s has no output named '%s'.", node_display_buf(buf[:], from_node, from_entry), from_port)
			return {}, false
		}
		in_port, in_ok := graph_find_port(to_entry.inputs, to_port)
		if !in_ok {
			buf: [256]u8
			errortext.set(err, "%s has no input named '%s'.", node_display_buf(buf[:], to_node, to_entry), to_port)
			return {}, false
		}
		if !types_compatible(kinds, out_port.type, in_port.type) {
			from_buf: [256]u8
			to_buf: [256]u8
			errortext.set(err, "Wrong type: %s gives %s, but %s input '%s' expects %s.",
				node_display_buf(from_buf[:], from_node, from_entry),
				kinds.type_label(out_port.type),
				node_display_buf(to_buf[:], to_node, to_entry),
				port_display_name(in_port),
				kinds.type_label(in_port.type))
			return {}, false
		}
		key := Graph_Input_Key{node = to_node_id, port = to_port}
		if used_inputs[key] {
			buf: [256]u8
			errortext.set(err, "Input '%s' on %s already has a wire.", port_display_name(in_port), node_display_buf(buf[:], to_node, to_entry))
			return {}, false
		}
		used_inputs[key] = true
		edge := Edge{
			id        = edge_ids[i],
			from_node = strings.clone(from_node_id),
			from_port = strings.clone(from_port),
			to_node   = strings.clone(to_node_id),
			to_port   = strings.clone(to_port),
		}
		edge_ids[i] = ""
		append(&g.edges, edge)
	}

	order, ook := graph_nodes_in_order(&g, err)
	if !ook {
		return {}, false
	}
	delete(order)
	success = true
	return g, true
}

@(private)
graph_note_left_out :: proc(g: ^Graph($V, $T), kind: string) {
	SHOWN :: 120   // characters of names, for a message
	name := kind if len(kind) <= 40 else kind[:40]
	if len(g.left_out) + len(name) > SHOWN || strings.contains(g.left_out, name) do return
	old := g.left_out
	g.left_out = strings.concatenate({old, ", " if old != "" else "", name})
	free_owned_string(old)
}
