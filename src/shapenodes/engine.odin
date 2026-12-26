// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:fmt"
import "core:strings"
import "src:lib/formula"

Engine_Result :: struct {
	ok:          bool,
	error:       string,
	computed:    []string,
	order:       []string,
	error_count: int,
}

// What one graph may hold and work out, over all its nodes.
MAX_GRAPH_POINTS :: 1_000_000
MAX_FORMULA_WORK :: 30_000_000   // points times the parts of the formula

Cache_Entry :: struct {
	id:         string,
	serial:     u64,
	params_key: string,
	conn_key:   string,
	has_value:  bool,
	value:      Value,
	has_error:  bool,
	error:      string,
	points:     int,
	work:       int,
	made:       u64,    // which of all the engine's values this is: another number, another value
	over:       bool,   // refused by the graph's limits, so worked out again each time
}

Engine :: struct {
	cache:          map[string]^Cache_Entry,
	last:           Engine_Result,
	last_time:      f64,
	has_last_time:  bool,
	global_failure: bool,
	formulas:       Formula_Cache,
	made:           u64,
}

engine_init :: proc() -> Engine {
	return Engine{
		cache = make(map[string]^Cache_Entry),
	}
}

free_cache_entry :: proc(entry: ^Cache_Entry) {
	if entry == nil {
		return
	}
	if entry.has_value {
		value_destroy(&entry.value)
	}
	if entry.has_error {
		free_owned_string(entry.error)
	}
	free_owned_string(entry.params_key)
	free_owned_string(entry.conn_key)
	free_owned_string(entry.id)
	free(entry)
}

free_engine_last :: proc(e: ^Engine) {
	if e == nil {
		return
	}
	if len(e.last.error) > 0 {
		free_owned_string(e.last.error)
	}
	for s in e.last.computed {
		free_owned_string(s)
	}
	delete(e.last.computed)
	for s in e.last.order {
		free_owned_string(s)
	}
	delete(e.last.order)
	e.last = Engine_Result{}
}

engine_clear_cache :: proc(e: ^Engine) {
	if e == nil {
		return
	}
	entries := make([dynamic]^Cache_Entry)
	for _, entry in e.cache {
		append(&entries, entry)
	}
	for entry in entries {
		delete_key(&e.cache, entry.id)
		free_cache_entry(entry)
	}
	delete(entries)
	delete(e.cache)
	e.cache = make(map[string]^Cache_Entry)
}

engine_destroy :: proc(e: ^Engine) {
	if e == nil {
		return
	}
	engine_clear_cache(e)
	free_engine_last(e)
	formula.cache_destroy(&e.formulas)
	e^ = Engine{}
}

engine_reset :: proc(e: ^Engine) {
	if e == nil {
		return
	}
	engine_clear_cache(e)
	free_engine_last(e)
	e.last_time = 0
	e.has_last_time = false
	e.global_failure = false
}

is_time_dependent :: proc(entry: ^Node_Type, node: ^Node, data: rawptr = nil) -> bool {
	if entry == nil || entry.time_dependent == nil {
		return false
	}
	if node == nil {
		return false
	}
	return entry.time_dependent(node, data)
}

append_u64_bytes :: proc(buf: ^[dynamic]u8, v: u64) {
	for i in 0..<8 {
		append(buf, u8(v >> (u64(i) * 8)))
	}
}

append_key_string :: proc(buf: ^[dynamic]u8, s: string) {
	append_u64_bytes(buf, u64(len(s)))
	for i in 0..<len(s) {
		append(buf, s[i])
	}
}

node_params_key :: proc(node: ^Node) -> string {
	buf := make([dynamic]u8)
	entry := get_node_type(node.kind)
	if entry != nil {
		for def in entry.params {
			append_key_string(&buf, def.name)
			if pv, ok := node.params[def.name]; ok {
				append(&buf, 1)
				append_u64_bytes(&buf, u64(pv.kind))
				append_u64_bytes(&buf, transmute(u64)pv.number)
				append_key_string(&buf, pv.text)
			} else {
				append(&buf, 0)
			}
		}
	} else {
		keys := make([dynamic]string)
		for k, _ in node.params {
			append(&keys, k)
		}
		for i := 1; i < len(keys); i += 1 {
			j := i
			for j > 0 && keys[j] < keys[j-1] {
				tmp := keys[j]
				keys[j] = keys[j-1]
				keys[j-1] = tmp
				j -= 1
			}
		}
		for k in keys {
			append_key_string(&buf, k)
			pv := node.params[k]
			append(&buf, 1)
			append_u64_bytes(&buf, u64(pv.kind))
			append_u64_bytes(&buf, transmute(u64)pv.number)
			append_key_string(&buf, pv.text)
		}
		delete(keys)
	}
	return json_bytes_to_string(&buf)
}

node_conn_key :: proc(g: ^Graph, node: ^Node, entry: ^Node_Type) -> string {
	if entry == nil {
		return ""
	}
	buf := make([dynamic]u8)
	append(&buf, '[')
	for port in entry.inputs {
		edge, ok := graph_get_input_edge(g, node.id, port.name)
		if ok {
			append(&buf, 'e')
			append_key_string(&buf, edge.id)
			append_key_string(&buf, edge.from_node)
			append_key_string(&buf, edge.from_port)
		} else {
			append(&buf, 'n')
			if port_is_editable(port) {
				value := node_input_value(node, port)
				append(&buf, u8(value.boolean))
				append_u64_bytes(&buf, transmute(u64)value.number)
			}
		}
	}
	append(&buf, ']')
	return json_bytes_to_string(&buf)
}

prefix_error_owned :: proc(title, message: string) -> string {
	if len(message) > len(title) && strings.has_prefix(message, title) && message[len(title)] == ':' {
		return strings.clone(message)
	}
	return fmt.aprintf("%s: %s", title, message)
}

@(private)
too_many_points_error :: proc(title: string) -> string {
	return fmt.aprintf("%s: all shapes of the graph together have too many points (the limit is %d).", title, MAX_GRAPH_POINTS)
}

engine_run :: proc(e: ^Engine, g: ^Graph, time_in: f64) -> Engine_Result {
	if e == nil {
		return Engine_Result{ok = false, error = "No engine.", computed = make([]string, 0), order = make([]string, 0)}
	}
	free_engine_last(e)
	time := time_in
	if !is_finite_f64(time) {
		time = 0
	}

	if g == nil {
		e.global_failure = true
		e.last = Engine_Result{
			ok          = false,
			error       = strings.clone("No graph."),
			computed    = make([]string, 0),
			order       = make([]string, 0),
			error_count = 0,
		}
		return e.last
	}

	order_err: Error
	order, order_ok := graph_nodes_in_order(g, &order_err)
	if !order_ok {
		msg := err_text(&order_err)
		if len(msg) == 0 {
			msg = "Loop refused."
		}
		e.global_failure = true
		e.last = Engine_Result{
			ok          = false,
			error       = strings.clone(msg),
			computed    = make([]string, 0),
			order       = make([]string, 0),
			error_count = 0,
		}
		return e.last
	}
	e.global_failure = false

	present := make(map[string]bool)
	for idx in order {
		if idx >= 0 && idx < len(g.nodes) {
			present[g.nodes[idx].id] = true
		}
	}
	// Drop cache entries for nodes that are no longer in the graph.
	removals := make([dynamic]^Cache_Entry)
	for _, entry in e.cache {
		if !present[entry.id] {
			append(&removals, entry)
		}
	}
	for entry in removals {
		delete_key(&e.cache, entry.id)
		free_cache_entry(entry)
	}
	delete(removals)
	delete(present)

	changed_ids := make(map[string]bool)
	computed_ids := make([dynamic]string)
	time_changed := !e.has_last_time || time != e.last_time
	full := false   // the points ran out: every shape after that is refused before it is made
	used_points, used_work := 0, 0   // by the nodes so far, in order: the same whatever was kept from before

	for idx in order {
		if idx < 0 || idx >= len(g.nodes) {
			continue
		}
		node := &g.nodes[idx]
		entry := get_node_type(node.kind)
		params_key := node_params_key(node)

		if entry == nil {
			message := fmt.aprintf("Unknown node kind '%s'.", node.kind)
			conn_key := ""
			prev, has_prev := e.cache[node.id]
			dirty := !has_prev ||
				prev.serial != node.serial ||
				prev.params_key != params_key ||
				prev.conn_key != conn_key ||
				!prev.has_error ||
				prev.error != message ||
				prev.has_value
			if dirty {
				append(&computed_ids, node.id)
				prev_error := ""
				prev_has_error := false
				prev_has_value := false
				if has_prev {
					prev_error = prev.error
					prev_has_error = prev.has_error
					prev_has_value = prev.has_value
				}
				node_changed := !has_prev || !prev_has_error || prev_error != message || prev_has_value
				if !has_prev {
					ce := new(Cache_Entry)
					ce.id = strings.clone(node.id)
					ce.serial = node.serial
					ce.params_key = params_key
					ce.conn_key = ""
					ce.has_value = false
					ce.has_error = true
					ce.error = message
					e.cache[ce.id] = ce
				} else {
					if prev.has_value {
						value_destroy(&prev.value)
						prev.has_value = false
					}
					free_owned_string(prev.params_key)
					prev.params_key = params_key
					free_owned_string(prev.conn_key)
					prev.conn_key = ""
					if prev.has_error {
						free_owned_string(prev.error)
					}
					prev.has_error = true
					prev.error = message
					prev.has_value = false
					prev.serial = node.serial
				}
				if node_changed {
					changed_ids[node.id] = true
				}
			} else {
				free_owned_string(params_key)
				free_owned_string(message)
			}
			continue
		}

		title := entry.title
		if len(title) == 0 {
			title = node.kind
		}
		conn_key := node_conn_key(g, node, entry)
		prev, has_prev := e.cache[node.id]
		time_dep := is_time_dependent(entry, node, &e.formulas)
		dirty := !has_prev ||
			prev.serial != node.serial ||
			prev.params_key != params_key ||
			prev.conn_key != conn_key ||
			prev.over || full ||
			used_points + prev.points > MAX_GRAPH_POINTS ||
			used_work + prev.work > MAX_FORMULA_WORK ||
			(time_dep && time_changed)
		if !dirty {
			for port in entry.inputs {
				edge, has_edge := graph_get_input_edge(g, node.id, port.name)
				if has_edge && changed_ids[edge.from_node] {
					dirty = true
					break
				}
			}
		}
		if !dirty {
			used_points += prev.points
			used_work += prev.work
			free_owned_string(params_key)
			free_owned_string(conn_key)
			continue
		}

		append(&computed_ids, node.id)

		input_ports := entry.inputs
		inputs := make([]Value, len(input_ports))
		new_has_error := false
		new_error := ""
		input_ok := true
		for i in 0..<len(input_ports) {
			port := input_ports[i]
			label := port.label
			if len(label) == 0 {
				label = port.name
			}
			edge, has_edge := graph_get_input_edge(g, node.id, port.name)
			if has_edge {
				src_id := edge.from_node
				src_entry, src_ok := e.cache[src_id]
				if !src_ok {
					new_error = fmt.aprintf("%s: input '%s' has no value.", title, label)
					new_has_error = true
					input_ok = false
					break
				}
				if src_entry.has_error {
					new_error = fmt.aprintf("%s: input '%s' comes from a node with an error.", title, label)
					new_has_error = true
					input_ok = false
					break
				}
				if !src_entry.has_value {
					new_error = fmt.aprintf("%s: input '%s' has no value.", title, label)
					new_has_error = true
					input_ok = false
					break
				}
				val := src_entry.value
				if !value_matches_type(val, port.type) {
					new_error = fmt.aprintf("%s: input '%s' expects %s, but got %s.",
						title, label, type_label(port.type), describe_value(val))
					new_has_error = true
					input_ok = false
					break
				}
				inputs[i] = val
			} else if port.has_default {
				inputs[i] = node_input_value(node, port)
			} else {
				new_error = fmt.aprintf("%s: input '%s' is not connected.", title, label)
				new_has_error = true
				input_ok = false
				break
			}
		}

		new_value: Value
		work := 0
		over := false
		if input_ok && full {
			makes_shape := entry.outputs[0].type == .Shape
			for v in inputs do if v.kind == .Shape do makes_shape = true
			if makes_shape {
				new_error = too_many_points_error(title)
				new_has_error, over, input_ok = true, true, false
			}
		}
		if input_ok {
			cerr: Error
			result_val, cok := entry.compute(inputs[:], node, Compute_Context{time = time, data = &e.formulas, work = &work, work_left = MAX_FORMULA_WORK - used_work}, &cerr)
			if !cok {
				value_destroy(&result_val)
				new_error = prefix_error_owned(title, err_text(&cerr))
				new_has_error = true
				over = work > MAX_FORMULA_WORK - used_work
				work = 0
			} else if used_points + len(result_val.shape.points) > MAX_GRAPH_POINTS {
				value_destroy(&result_val)
				new_error = too_many_points_error(title)
				new_has_error = true
				over, full = true, true
				work = 0
			} else {
				outputs := entry.outputs
				validate_ok := true
				if len(outputs) > 0 {
					out := outputs[0]
					if out.type != .Any && !value_matches_type(result_val, out.type) {
						label := out.label
						if len(label) == 0 {
							label = out.name
						}
						new_error = fmt.aprintf("%s: output '%s' must be %s, but got %s.",
							title, label, type_label(out.type), describe_value(result_val))
						new_has_error = true
						validate_ok = false
						value_destroy(&result_val)
					}
				}
				if validate_ok {
					new_value = result_val
				}
			}
		}
		delete(inputs)
		new_points := len(new_value.shape.points)
		used_points += new_points
		used_work += work

		prev_error := ""
		prev_has_error := false
		prev_has_value := false
		if has_prev {
			prev_error = prev.error
			prev_has_error = prev.has_error
			prev_has_value = prev.has_value
		}
		error_changed: bool
		if !has_prev {
			error_changed = new_has_error
		} else if prev_has_error != new_has_error {
			error_changed = true
		} else if new_has_error {
			error_changed = prev_error != new_error
		} else {
			error_changed = false
		}
		value_changed: bool
		if !new_has_error {
			if has_prev && prev_has_value {
				value_changed = !values_equal(prev.value, new_value)
			} else {
				value_changed = true
			}
		} else {
			value_changed = prev_has_value
		}
		node_changed := error_changed || value_changed

		if has_prev {
			if prev.has_value {
				value_destroy(&prev.value)
				prev.has_value = false
			}
			if prev.has_error {
				free_owned_string(prev.error)
				prev.has_error = false
				prev.error = ""
			}
			free_owned_string(prev.params_key)
			prev.params_key = params_key
			free_owned_string(prev.conn_key)
			prev.conn_key = conn_key
			prev.serial = node.serial
			prev.points, prev.work, prev.over = new_points, work, over
			if new_has_error {
				prev.has_error = true
				prev.error = new_error
				prev.has_value = false
			} else {
				prev.has_value = true
				prev.value = new_value
			}
		} else {
			ce := new(Cache_Entry)
			ce.id = strings.clone(node.id)
			ce.serial = node.serial
			ce.params_key = params_key
			ce.conn_key = conn_key
			ce.points, ce.work, ce.over = new_points, work, over
			if new_has_error {
				ce.has_error = true
				ce.error = new_error
				ce.has_value = false
			} else {
				ce.has_value = true
				ce.value = new_value
			}
			e.cache[ce.id] = ce
		}
		if node_changed {
			changed_ids[node.id] = true
			e.made += 1
			e.cache[node.id].made = e.made
		}
	}

	error_count := 0
	for idx in order {
		if idx < 0 || idx >= len(g.nodes) {
			continue
		}
		id := g.nodes[idx].id
		if ce, ok := e.cache[id]; ok && ce.has_error {
			error_count += 1
		}
	}
	result_order := make([]string, len(order))
	for i in 0..<len(order) {
		idx := order[i]
		if idx >= 0 && idx < len(g.nodes) {
			result_order[i] = strings.clone(g.nodes[idx].id)
		}
	}
	result_computed := make([]string, len(computed_ids))
	for i in 0..<len(computed_ids) {
		result_computed[i] = strings.clone(computed_ids[i])
	}
	delete(computed_ids)
	delete(changed_ids)
	delete(order)

	e.last = Engine_Result{
		ok          = error_count == 0,
		error       = "",
		computed    = result_computed,
		order       = result_order,
		error_count = error_count,
	}
	e.last_time = time
	e.has_last_time = true
	return e.last
}

engine_value :: proc(e: ^Engine, node_id: string) -> (Value, bool) {
	if e == nil || e.global_failure {
		return Value{}, false
	}
	entry, ok := e.cache[node_id]
	if !ok || entry.has_error || !entry.has_value {
		return Value{}, false
	}
	return entry.value, true
}

engine_error :: proc(e: ^Engine, node_id: string) -> string {
	if e == nil || e.global_failure {
		return ""
	}
	entry, ok := e.cache[node_id]
	if !ok || !entry.has_error {
		return ""
	}
	return entry.error
}

engine_result :: proc(e: ^Engine) -> Engine_Result {
	if e == nil {
		return Engine_Result{}
	}
	return e.last
}

engine_has_error :: proc(e: ^Engine) -> bool {
	if e == nil {
		return false
	}
	return e.last.error_count > 0 || len(e.last.error) > 0
}
