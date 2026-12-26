// SPDX-License-Identifier: GPL-2.0-or-later
package graphs

import "base:runtime"
import "core:fmt"
import "core:strings"
import "../errortext"

Graph :: struct($V, $T: typeid) {
	kinds:       ^Kinds(V, T),
	nodes:       [dynamic]Node(V),
	edges:       [dynamic]Edge,
	next_serial: u64,
	left_out:    string,   // kinds of node in the text it was read from that are not known; never written
	allocator:   runtime.Allocator,
}

// An empty graph. Free it with graph_destroy.
graph_init :: proc(kinds: ^Kinds($V, $T), allocator := context.allocator) -> Graph(V, T) {
	context.allocator = allocator
	return Graph(V, T){
		kinds = kinds,
		allocator = allocator,
		nodes = make([dynamic]Node(V)),
		edges = make([dynamic]Edge),
	}
}

@(private)
free_edge :: proc(e: ^Edge) {
	if e == nil {
		return
	}
	free_owned_string(e.id)
	free_owned_string(e.from_node)
	free_owned_string(e.from_port)
	free_owned_string(e.to_node)
	free_owned_string(e.to_port)
	e^ = Edge{}
}

@(private)
free_node :: proc(n: ^Node($V)) {
	if n == nil {
		return
	}
	free_owned_string(n.id)
	free_owned_string(n.kind)
	for _, pv in n.params {
		free_owned_string(pv.text)
	}
	delete(n.params)
	delete(n.inputs)
	n^ = {}
}

graph_destroy :: proc(g: ^Graph($V, $T)) {
	if g == nil {
		return
	}
	context.allocator = graph_allocator(g)
	for i in 0..<len(g.nodes) {
		free_node(&g.nodes[i])
	}
	delete(g.nodes)
	for i in 0..<len(g.edges) {
		free_edge(&g.edges[i])
	}
	delete(g.edges)
	free_owned_string(g.left_out)
	g^ = {}
}

@(private)
graph_find_node_index :: proc(g: ^Graph($V, $T), id: string) -> int {
	if g == nil {
		return -1
	}
	for i in 0..<len(g.nodes) {
		if g.nodes[i].id == id {
			return i
		}
	}
	return -1
}

// nil when there is none. Valid until a node is added or removed.
graph_get_node :: proc(g: ^Graph($V, $T), id: string) -> ^Node(V) {
	idx := graph_find_node_index(g, id)
	if idx < 0 {
		return nil
	}
	return &g.nodes[idx]
}

@(private)
graph_generate_node_id :: proc(g: ^Graph($V, $T), kind: string) -> string {
	counter := 1
	for {
		cand := fmt.aprintf("%s-%d", kind, counter)
		if graph_find_node_index(g, cand) < 0 {
			return cand
		}
		free_owned_string(cand)
		counter += 1
	}
}

@(private)
default_param_value :: proc(def: Param_Def) -> Param_Value {
	if def.kind == .Number {
		return Param_Value{kind = .Number, number = def.default_number}
	}
	return Param_Value{kind = def.kind, text = strings.clone(def.default_text)}
}

// Adds a node at its defaults; without want_id it gets an id of its own. The id is the graph's.
graph_add_node :: proc(g: ^Graph($V, $T), kind, want_id: string, x, y: f64, err: ^errortext.Error) -> (id: string, ok: bool) {
	context.allocator = graph_allocator(g)
	errortext.clear(err)
	entry := find_kind(g.kinds, kind)
	if entry == nil {
		errortext.set(err, "Unknown node kind '%s'.", kind)
		return "", false
	}
	limits := g.kinds.limits
	if limits.nodes > 0 && len(g.nodes) >= limits.nodes {
		errortext.set(err, "A graph can have up to %d nodes.", limits.nodes)
		return "", false
	}
	node_id := want_id
	generated := false
	if len(node_id) == 0 {
		node_id = graph_generate_node_id(g, kind)
		generated = true
	}
	if graph_find_node_index(g, node_id) >= 0 {
		errortext.set(err, "Two nodes have the same id '%s'.", node_id)
		if generated {
			free_owned_string(node_id)
		}
		return "", false
	}
	pos_x := x
	if !is_finite(pos_x) {
		pos_x = 0
	}
	pos_y := y
	if !is_finite(pos_y) {
		pos_y = 0
	}
	g.next_serial += 1
	node := Node(V){
		id     = strings.clone(node_id),
		kind   = strings.clone(kind),
		x      = within(pos_x, limits.position),
		y      = within(pos_y, limits.position),
		serial = g.next_serial,
		params = make(map[string]Param_Value),
	}
	if generated {
		free_owned_string(node_id)
	}
	for def in entry.params {
		node.params[def.name] = default_param_value(def)
	}
	append(&g.nodes, node)
	return g.nodes[len(g.nodes)-1].id, true
}

// Removes a node with its wires.
graph_remove_node :: proc(g: ^Graph($V, $T), id: string) -> bool {
	context.allocator = graph_allocator(g)
	idx := graph_find_node_index(g, id)
	if idx < 0 {
		return false
	}
	removed_id := g.nodes[idx].id
	new_len := 0
	for i in 0..<len(g.edges) {
		e := &g.edges[i]
		if e.from_node == removed_id || e.to_node == removed_id {
			free_edge(e)
		} else {
			if new_len != i {
				g.edges[new_len] = g.edges[i]
			}
			new_len += 1
		}
	}
	resize(&g.edges, new_len)
	free_node(&g.nodes[idx])
	for i := idx; i < len(g.nodes)-1; i += 1 {
		g.nodes[i] = g.nodes[i+1]
	}
	resize(&g.nodes, len(g.nodes)-1)
	return true
}

graph_find_port :: proc(ports: []Port($V, $T), name: string) -> (Port(V, T), bool) {
	for p in ports {
		if p.name == name {
			return p, true
		}
	}
	return {}, false
}

port_display_name :: proc(port: Port($V, $T)) -> string {
	if len(port.label) > 0 {
		return port.label
	}
	return port.name
}

@(private)
types_compatible :: proc(kinds: ^Kinds($V, $T), output_type, input_type: T) -> bool {
	return input_type == kinds.any_type || output_type == kinds.any_type || output_type == input_type
}

@(private)
node_display_buf :: proc(buf: []u8, node: ^Node($V), entry: ^Node_Kind(V, $T)) -> string {
	title := node.kind
	if entry != nil && len(entry.title) > 0 {
		title = entry.title
	}
	return fmt.bprintf(buf, "%s (%s)", title, node.id)
}

@(private)
graph_find_path_dfs :: proc(g: ^Graph($V, $T), current, goal: string, visited: ^map[string]bool, path: ^[dynamic]string) -> bool {
	if current == goal {
		return true
	}
	if visited[current] {
		return false
	}
	visited[current] = true
	for e in g.edges {
		if e.from_node != current {
			continue
		}
		append(path, e.to_node)
		if graph_find_path_dfs(g, e.to_node, goal, visited, path) {
			return true
		}
		pop(path)
	}
	return false
}

@(private)
graph_find_path :: proc(g: ^Graph($V, $T), start_id, goal_id: string) -> ([]string, bool) {
	if start_id == goal_id {
		p := make([]string, 1)
		p[0] = start_id
		return p, true
	}
	visited := make(map[string]bool)
	path := make([dynamic]string)
	append(&path, start_id)
	found := graph_find_path_dfs(g, start_id, goal_id, &visited, &path)
	delete(visited)
	if !found {
		delete(path)
		return nil, false
	}
	res := make([]string, len(path))
	copy(res, path[:])
	delete(path)
	return res, true
}

@(private)
graph_next_edge_id :: proc(g: ^Graph($V, $T)) -> string {
	counter := 1
	for {
		cand := fmt.aprintf("e%d", counter)
		exists := false
		for e in g.edges {
			if e.id == cand {
				exists = true
				break
			}
		}
		if !exists {
			return cand
		}
		free_owned_string(cand)
		counter += 1
	}
}

// Joins an output to an input, in place of the wire that was there. A wire of the wrong type or one that makes a loop
// is refused and changes nothing. The id is the graph's.
graph_connect :: proc(g: ^Graph($V, $T), from_id, from_port, to_id, to_port: string, err: ^errortext.Error) -> (edge_id: string, ok: bool) {
	context.allocator = graph_allocator(g)
	errortext.clear(err)
	from_idx := graph_find_node_index(g, from_id)
	if from_idx < 0 {
		errortext.set(err, "Node '%s' does not exist.", from_id)
		return "", false
	}
	to_idx := graph_find_node_index(g, to_id)
	if to_idx < 0 {
		errortext.set(err, "Node '%s' does not exist.", to_id)
		return "", false
	}
	from_node := &g.nodes[from_idx]
	to_node := &g.nodes[to_idx]
	from_entry := find_kind(g.kinds, from_node.kind)
	to_entry := find_kind(g.kinds, to_node.kind)
	out_port, out_ok := graph_find_port(from_entry.outputs, from_port)
	if !out_ok {
		buf: [256]u8
		errortext.set(err, "%s has no output named '%s'.", node_display_buf(buf[:], from_node, from_entry), from_port)
		return "", false
	}
	in_port, in_ok := graph_find_port(to_entry.inputs, to_port)
	if !in_ok {
		buf: [256]u8
		errortext.set(err, "%s has no input named '%s'.", node_display_buf(buf[:], to_node, to_entry), to_port)
		return "", false
	}
	if !types_compatible(g.kinds, out_port.type, in_port.type) {
		from_buf: [256]u8
		to_buf: [256]u8
		errortext.set(err, "Wrong type: %s gives %s, but %s input '%s' expects %s.",
			node_display_buf(from_buf[:], from_node, from_entry),
			g.kinds.type_label(out_port.type),
			node_display_buf(to_buf[:], to_node, to_entry),
			port_display_name(in_port),
			g.kinds.type_label(in_port.type))
		return "", false
	}

	path, path_ok := graph_find_path(g, to_id, from_id)
	if path_ok {
		sb := strings.Builder{}
		strings.write_string(&sb, "Cannot connect: that would make a loop (")
		// fromId followed by path
		ids := make([dynamic]string)
		append(&ids, from_id)
		for p in path {
			append(&ids, p)
		}
		for i in 0..<len(ids) {
			if i > 0 {
				strings.write_string(&sb, " -> ")
			}
			n := graph_get_node(g, ids[i])
			if n != nil {
				entry := find_kind(g.kinds, n.kind)
				title := n.kind
				if entry != nil && len(entry.title) > 0 {
					title = entry.title
				}
				strings.write_string(&sb, title)
				strings.write_string(&sb, " (")
				strings.write_string(&sb, n.id)
				strings.write_string(&sb, ")")
			} else {
				strings.write_string(&sb, ids[i])
			}
		}
		delete(ids)
		delete(path)
		strings.write_string(&sb, ").")
		s := strings.to_string(sb)
		errortext.set(err, "%s", s)
		delete(sb.buf)
		return "", false
	}

	existing, has_existing := graph_get_input_edge(g, to_id, to_port)
	if limit := g.kinds.limits.wires; limit > 0 && !has_existing && len(g.edges) >= limit {
		errortext.set(err, "A graph can have up to %d wires.", limit)
		return "", false
	}
	new_edge_id := graph_next_edge_id(g)
	if has_existing {
		graph_disconnect(g, existing.id)
	}
	edge := Edge{
		id        = new_edge_id,
		from_node = strings.clone(from_id),
		from_port = strings.clone(from_port),
		to_node   = strings.clone(to_id),
		to_port   = strings.clone(to_port),
	}
	append(&g.edges, edge)
	return g.edges[len(g.edges)-1].id, true
}

@(private)
graph_remove_edge_at :: proc(g: ^Graph($V, $T), idx: int) {
	free_edge(&g.edges[idx])
	for i := idx; i < len(g.edges)-1; i += 1 {
		g.edges[i] = g.edges[i+1]
	}
	resize(&g.edges, len(g.edges)-1)
}

graph_disconnect :: proc(g: ^Graph($V, $T), edge_id: string) -> bool {
	context.allocator = graph_allocator(g)
	for i in 0..<len(g.edges) {
		if g.edges[i].id == edge_id {
			graph_remove_edge_at(g, i)
			return true
		}
	}
	return false
}

graph_disconnect_input :: proc(g: ^Graph($V, $T), node_id, port: string) -> bool {
	context.allocator = graph_allocator(g)
	for i in 0..<len(g.edges) {
		if g.edges[i].to_node == node_id && g.edges[i].to_port == port {
			graph_remove_edge_at(g, i)
			return true
		}
	}
	return false
}

graph_get_input_edge :: proc(g: ^Graph($V, $T), node_id, port: string) -> (edge: Edge, ok: bool) {
	if g == nil {
		return Edge{}, false
	}
	for i in 0..<len(g.edges) {
		e := g.edges[i]
		if e.to_node == node_id && e.to_port == port {
			return e, true
		}
	}
	return Edge{}, false
}

// Sets a parameter by the kind it has: a number, or a copy of the text.
graph_set_param :: proc(g: ^Graph($V, $T), node_id, name: string, value: Param_Value, err: ^errortext.Error) -> bool {
	context.allocator = graph_allocator(g)
	errortext.clear(err)
	idx := graph_find_node_index(g, node_id)
	if idx < 0 {
		errortext.set(err, "Node '%s' does not exist.", node_id)
		return false
	}
	node := &g.nodes[idx]
	entry := find_kind(g.kinds, node.kind)
	found_def: Param_Def
	found := false
	if entry != nil {
		for def in entry.params {
			if def.name == name {
				found_def = def
				found = true
				break
			}
		}
	}
	if !found {
		buf: [256]u8
		errortext.set(err, "Node %s has no parameter '%s'.", node_display_buf(buf[:], node, entry), name)
		return false
	}
	old, exists := node.params[found_def.name]
	new_pv: Param_Value
	if found_def.kind == .Number {
		new_pv = Param_Value{kind = .Number, number = value.number, text = ""}
	} else {
		new_pv = Param_Value{kind = found_def.kind, number = value.number, text = strings.clone(value.text)}
	}
	if exists {
		free_owned_string(old.text)
	}
	node.params[found_def.name] = new_pv
	return true
}

graph_set_param_number :: proc(g: ^Graph($V, $T), node_id, name: string, number: f64, err: ^errortext.Error) -> bool {
	return graph_set_param(g, node_id, name, Param_Value{kind = .Number, number = number}, err)
}

graph_set_param_text :: proc(g: ^Graph($V, $T), node_id, name, text: string, err: ^errortext.Error) -> bool {
	return graph_set_param(g, node_id, name, Param_Value{kind = .Text, text = text}, err)
}

// An input can be set by hand when it works without a wire and its default is a number or true/false.
port_is_editable :: proc(kinds: ^Kinds($V, $T), port: Port(V, T)) -> bool {
	return port.has_default && kinds.to_setting(port.default) != nil
}

@(private)
port_accepts :: proc(kinds: ^Kinds($V, $T), port: Port(V, T), value: V) -> bool {
	if !port_is_editable(kinds, port) do return false
	switch s in kinds.to_setting(value) {
	case f64:
		_, same := kinds.to_setting(port.default).(f64)
		return same && is_finite(s)
	case bool:
		_, same := kinds.to_setting(port.default).(bool)
		return same
	}
	return false
}

// What an input without a wire gives its node.
node_input_value :: proc(node: ^Node($V), port: Port(V, $T)) -> V {
	return node.inputs[port.name] or_else port.default
}

@(private)
node_store_input :: proc(g: ^Graph($V, $T), node: ^Node(V), port: Port(V, T), value: V) {
	if g.kinds.equal(value, port.default) {
		delete_key(&node.inputs, port.name)
	} else {
		if node.inputs == nil do node.inputs = make(map[string]V, graph_allocator(g))
		node.inputs[port.name] = value
	}
}

// Sets an input that has no wire. value must be of the kind its default is.
graph_set_input :: proc(g: ^Graph($V, $T), node_id, name: string, value: V, err: ^errortext.Error) -> bool {
	errortext.clear(err)
	node := graph_get_node(g, node_id)
	if node == nil {
		errortext.set(err, "Node '%s' does not exist.", node_id)
		return false
	}
	entry := find_kind(g.kinds, node.kind)
	port, found := graph_find_port(entry.inputs, name)
	buf: [256]u8
	if !found {
		errortext.set(err, "%s has no input named '%s'.", node_display_buf(buf[:], node, entry), name)
		return false
	}
	if !port_accepts(g.kinds, port, value) {
		errortext.set(err, "Input '%s' on %s can't be set to %s.", port_display_name(port), node_display_buf(buf[:], node, entry), g.kinds.describe(value))
		return false
	}
	node_store_input(g, node, port, value)
	return true
}

graph_set_position :: proc(g: ^Graph($V, $T), node_id: string, x, y: f64) -> bool {
	idx := graph_find_node_index(g, node_id)
	if idx < 0 {
		return false
	}
	if !is_finite(x) || !is_finite(y) {
		return false
	}
	g.nodes[idx].x = within(x, g.kinds.limits.position)
	g.nodes[idx].y = within(y, g.kinds.limits.position)
	return true
}

// ---- Stable topological ordering ----

@(private)
Cycle_Finder :: struct {
	outgoing: [][dynamic]int,
	state:    []int,
	path:     [dynamic]int,
	found:    [dynamic]int,
}

@(private)
cycle_finder_dfs :: proc(cf: ^Cycle_Finder, idx: int) -> bool {
	cf.state[idx] = 1
	append(&cf.path, idx)
	for next in cf.outgoing[idx] {
		if cf.state[next] == 1 {
			start := 0
			for i in 0..<len(cf.path) {
				if cf.path[i] == next {
					start = i
					break
				}
			}
			for i in start..<len(cf.path) {
				append(&cf.found, cf.path[i])
			}
			append(&cf.found, next)
			return true
		}
		if cf.state[next] == 0 {
			if cycle_finder_dfs(cf, next) {
				return true
			}
		}
	}
	pop(&cf.path)
	cf.state[idx] = 2
	return false
}

@(private)
graph_find_cycle :: proc(g: ^Graph($V, $T)) -> ([]int, bool) {
	n := len(g.nodes)
	index := make(map[string]int)
	for i in 0..<n {
		index[g.nodes[i].id] = i
	}
	outgoing := make([][dynamic]int, n)
	for e in g.edges {
		fi, fok := index[e.from_node]
		ti, tok := index[e.to_node]
		if !fok || !tok {
			continue
		}
		append(&outgoing[fi], ti)
	}
	delete(index)
	cf := Cycle_Finder{
		outgoing = outgoing,
		state    = make([]int, n),
		path     = make([dynamic]int),
		found    = make([dynamic]int),
	}
	for i in 0..<n {
		if cf.state[i] == 0 {
			if cycle_finder_dfs(&cf, i) {
				break
			}
		}
	}
	if len(cf.found) == 0 {
		for i in 0..<n {
			delete(cf.outgoing[i])
		}
		delete(cf.outgoing)
		delete(cf.state)
		delete(cf.path)
		delete(cf.found)
		return nil, false
	}
	res := make([]int, len(cf.found))
	copy(res, cf.found[:])
	for i in 0..<n {
		delete(cf.outgoing[i])
	}
	delete(cf.outgoing)
	delete(cf.state)
	delete(cf.path)
	delete(cf.found)
	return res, true
}

// The nodes as numbers in g.nodes, each after those it takes values from, and otherwise in the order they were added.
// The caller frees order. With a loop: false, and err names it.
graph_nodes_in_order :: proc(g: ^Graph($V, $T), err: ^errortext.Error, allocator := context.allocator) -> (order: []int, ok: bool) {
	errortext.clear(err)
	context.allocator = allocator
	n := len(g.nodes)
	if n == 0 {
		return make([]int, 0), true
	}
	index := make(map[string]int)
	for i in 0..<n {
		index[g.nodes[i].id] = i
	}
	indegree := make([]int, n)
	outgoing := make([][dynamic]int, n)
	for e in g.edges {
		fi, fok := index[e.from_node]
		ti, tok := index[e.to_node]
		if !fok || !tok {
			continue
		}
		indegree[ti] += 1
		append(&outgoing[fi], ti)
	}
	ready := make([dynamic]int)
	for i in 0..<n {
		if indegree[i] == 0 {
			append(&ready, i)
		}
	}
	ordered := make([dynamic]int)
	for len(ready) > 0 {
		idx := ready[0]
		for i := 0; i < len(ready)-1; i += 1 {
			ready[i] = ready[i+1]
		}
		resize(&ready, len(ready)-1)
		append(&ordered, idx)
		for next in outgoing[idx] {
			indegree[next] -= 1
			if indegree[next] == 0 {
				lo := 0
				hi := len(ready)
				for lo < hi {
					mid := (lo + hi) / 2
					if ready[mid] < next {
						lo = mid + 1
					} else {
						hi = mid
					}
				}
				append(&ready, 0)
				for j := len(ready)-1; j > lo; j -= 1 {
					ready[j] = ready[j-1]
				}
				ready[lo] = next
			}
		}
	}
	if len(ordered) != n {
		cycle, _ := graph_find_cycle(g)
		sb := strings.Builder{}
		strings.write_string(&sb, "Loop refused: ")
		for i in 0..<len(cycle) {
			if i > 0 {
				strings.write_string(&sb, " -> ")
			}
			idx := cycle[i]
			if idx >= 0 && idx < n {
				node := &g.nodes[idx]
				entry := find_kind(g.kinds, node.kind)
				title := node.kind
				if entry != nil && len(entry.title) > 0 {
					title = entry.title
				}
				strings.write_string(&sb, title)
				strings.write_string(&sb, " (")
				strings.write_string(&sb, node.id)
				strings.write_string(&sb, ")")
			}
		}
		strings.write_string(&sb, ".")
		s := strings.to_string(sb)
		errortext.set(err, "%s", s)
		delete(sb.buf)
		delete(cycle)
		delete(index)
		delete(indegree)
		delete(ready)
		delete(ordered)
		for i in 0..<n {
			delete(outgoing[i])
		}
		delete(outgoing)
		return nil, false
	}
	res := make([]int, n)
	for i in 0..<n {
		res[i] = ordered[i]
	}
	delete(index)
	delete(indegree)
	delete(ready)
	delete(ordered)
	for i in 0..<n {
		delete(outgoing[i])
	}
	delete(outgoing)
	return res, true
}

// A graph that was never made with graph_init is empty and uses the caller's.
@(private)
graph_allocator :: proc(g: ^Graph($V, $T)) -> runtime.Allocator {
	return g.allocator if g != nil && g.allocator.procedure != nil else context.allocator
}

@(private)
within :: proc(v, limit: f64) -> f64 {
	return clamp(v, -limit, limit) if limit > 0 else v
}
