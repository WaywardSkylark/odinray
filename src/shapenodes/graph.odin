// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:fmt"
import "core:os"
import "core:strings"
import "src:lib/savefile"

Graph :: struct {
	nodes:       [dynamic]Node,
	edges:       [dynamic]Edge,
	next_serial: u64,
	texture:     string,   // the picture all shapes wear, a full path; "" for none
	moment:      f64,      // the time, in seconds, at which its shape is taken for the scene
	left_out:    string,   // kinds of node in the text it was read from that are not known here; not written
}

// The example a first screen opens with.
SPIRAL_TOWER := #load("spiral-tower.json", string)

// What a graph, or a text made by hand or damaged, may hold.
MAX_GRAPH_TEXT :: 1 << 20
MAX_NODES :: 300
MAX_WIRES :: 1000
MAX_ID_CHARS :: 100
MAX_PATH_CHARS :: 1024
POSITION_LIMIT :: 1.0e6
MOMENT_LIMIT :: 1.0e6

graph_init :: proc() -> Graph {
	return Graph{
		nodes = make([dynamic]Node),
		edges = make([dynamic]Edge),
	}
}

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

free_node :: proc(n: ^Node) {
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
	n^ = Node{}
}

graph_destroy :: proc(g: ^Graph) {
	if g == nil {
		return
	}
	for i in 0..<len(g.nodes) {
		free_node(&g.nodes[i])
	}
	delete(g.nodes)
	for i in 0..<len(g.edges) {
		free_edge(&g.edges[i])
	}
	delete(g.edges)
	free_owned_string(g.texture)
	free_owned_string(g.left_out)
	g^ = Graph{}
}

graph_find_node_index :: proc(g: ^Graph, id: string) -> int {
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

graph_get_node :: proc(g: ^Graph, id: string) -> ^Node {
	idx := graph_find_node_index(g, id)
	if idx < 0 {
		return nil
	}
	return &g.nodes[idx]
}

graph_generate_node_id :: proc(g: ^Graph, kind: string) -> string {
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

default_param_value :: proc(def: Param_Def) -> Param_Value {
	if def.kind == .Number {
		return Param_Value{kind = .Number, number = def.default_number}
	}
	return Param_Value{kind = def.kind, text = strings.clone(def.default_text)}
}

graph_add_node :: proc(g: ^Graph, kind, want_id: string, x, y: f64, err: ^Error) -> (id: string, ok: bool) {
	err_clear(err)
	entry := get_node_type(kind)
	if entry == nil {
		err_set(err, "Unknown node kind '%s'.", kind)
		return "", false
	}
	if len(g.nodes) >= MAX_NODES {
		err_set(err, "A graph can have up to %d nodes.", MAX_NODES)
		return "", false
	}
	node_id := want_id
	generated := false
	if len(node_id) == 0 {
		node_id = graph_generate_node_id(g, kind)
		generated = true
	}
	if graph_find_node_index(g, node_id) >= 0 {
		err_set(err, "Two nodes have the same id '%s'.", node_id)
		if generated {
			free_owned_string(node_id)
		}
		return "", false
	}
	pos_x := x
	if !is_finite_f64(pos_x) {
		pos_x = 0
	}
	pos_y := y
	if !is_finite_f64(pos_y) {
		pos_y = 0
	}
	g.next_serial += 1
	node := Node{
		id     = strings.clone(node_id),
		kind   = strings.clone(kind),
		x      = clamp(pos_x, -POSITION_LIMIT, POSITION_LIMIT),
		y      = clamp(pos_y, -POSITION_LIMIT, POSITION_LIMIT),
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

graph_remove_node :: proc(g: ^Graph, id: string) -> bool {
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

graph_find_port :: proc(ports: []Port, name: string) -> (Port, bool) {
	for p in ports {
		if p.name == name {
			return p, true
		}
	}
	return Port{}, false
}

port_display_name :: proc(port: Port) -> string {
	if len(port.label) > 0 {
		return port.label
	}
	return port.name
}

types_compatible :: proc(output_type, input_type: Type) -> bool {
	return input_type == .Any || output_type == .Any || output_type == input_type
}

node_display_buf :: proc(buf: []u8, node: ^Node, entry: ^Node_Type) -> string {
	title := node.kind
	if entry != nil && len(entry.title) > 0 {
		title = entry.title
	}
	return fmt.bprintf(buf, "%s (%s)", title, node.id)
}

graph_find_path_dfs :: proc(g: ^Graph, current, goal: string, visited: ^map[string]bool, path: ^[dynamic]string) -> bool {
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

graph_find_path :: proc(g: ^Graph, start_id, goal_id: string) -> ([]string, bool) {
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

graph_next_edge_id :: proc(g: ^Graph) -> string {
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

graph_connect :: proc(g: ^Graph, from_id, from_port, to_id, to_port: string, err: ^Error) -> (edge_id: string, ok: bool) {
	err_clear(err)
	from_idx := graph_find_node_index(g, from_id)
	if from_idx < 0 {
		err_set(err, "Node '%s' does not exist.", from_id)
		return "", false
	}
	to_idx := graph_find_node_index(g, to_id)
	if to_idx < 0 {
		err_set(err, "Node '%s' does not exist.", to_id)
		return "", false
	}
	from_node := &g.nodes[from_idx]
	to_node := &g.nodes[to_idx]
	from_entry := get_node_type(from_node.kind)
	to_entry := get_node_type(to_node.kind)
	out_port, out_ok := graph_find_port(from_entry.outputs, from_port)
	if !out_ok {
		buf: [256]u8
		err_set(err, "%s has no output named '%s'.", node_display_buf(buf[:], from_node, from_entry), from_port)
		return "", false
	}
	in_port, in_ok := graph_find_port(to_entry.inputs, to_port)
	if !in_ok {
		buf: [256]u8
		err_set(err, "%s has no input named '%s'.", node_display_buf(buf[:], to_node, to_entry), to_port)
		return "", false
	}
	if !types_compatible(out_port.type, in_port.type) {
		from_buf: [256]u8
		to_buf: [256]u8
		err_set(err, "Wrong type: %s gives %s, but %s input '%s' expects %s.",
			node_display_buf(from_buf[:], from_node, from_entry),
			type_label(out_port.type),
			node_display_buf(to_buf[:], to_node, to_entry),
			port_display_name(in_port),
			type_label(in_port.type))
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
				entry := get_node_type(n.kind)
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
		err_set(err, "%s", s)
		delete(sb.buf)
		return "", false
	}

	existing, has_existing := graph_get_input_edge(g, to_id, to_port)
	if !has_existing && len(g.edges) >= MAX_WIRES {
		err_set(err, "A graph can have up to %d wires.", MAX_WIRES)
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

graph_remove_edge_at :: proc(g: ^Graph, idx: int) {
	free_edge(&g.edges[idx])
	for i := idx; i < len(g.edges)-1; i += 1 {
		g.edges[i] = g.edges[i+1]
	}
	resize(&g.edges, len(g.edges)-1)
}

graph_disconnect :: proc(g: ^Graph, edge_id: string) -> bool {
	for i in 0..<len(g.edges) {
		if g.edges[i].id == edge_id {
			graph_remove_edge_at(g, i)
			return true
		}
	}
	return false
}

graph_disconnect_input :: proc(g: ^Graph, node_id, port: string) -> bool {
	for i in 0..<len(g.edges) {
		if g.edges[i].to_node == node_id && g.edges[i].to_port == port {
			graph_remove_edge_at(g, i)
			return true
		}
	}
	return false
}

graph_get_input_edge :: proc(g: ^Graph, node_id, port: string) -> (edge: Edge, ok: bool) {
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

graph_set_param :: proc(g: ^Graph, node_id, name: string, value: Param_Value, err: ^Error) -> bool {
	err_clear(err)
	idx := graph_find_node_index(g, node_id)
	if idx < 0 {
		err_set(err, "Node '%s' does not exist.", node_id)
		return false
	}
	node := &g.nodes[idx]
	entry := get_node_type(node.kind)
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
		err_set(err, "Node %s has no parameter '%s'.", node_display_buf(buf[:], node, entry), name)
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

graph_set_param_number :: proc(g: ^Graph, node_id, name: string, number: f64, err: ^Error) -> bool {
	return graph_set_param(g, node_id, name, Param_Value{kind = .Number, number = number}, err)
}

graph_set_param_text :: proc(g: ^Graph, node_id, name, text: string, err: ^Error) -> bool {
	return graph_set_param(g, node_id, name, Param_Value{kind = .Text, text = text}, err)
}

// An input can be set by hand when it works without a wire, with a value of its default's kind.
port_is_editable :: proc(port: Port) -> bool {
	return port.has_default && (port.default.kind == .Number || port.default.kind == .Boolean)
}

port_accepts :: proc(port: Port, value: Value) -> bool {
	return port_is_editable(port) && value.kind == port.default.kind && (value.kind != .Number || is_finite_f64(value.number))
}

// What an input without a wire gives its node.
node_input_value :: proc(node: ^Node, port: Port) -> Value {
	if v, ok := node.inputs[port.name]; ok {
		return v
	}
	return port.default
}

@(private)
node_store_input :: proc(node: ^Node, port: Port, value: Value) {
	if values_equal(value, port.default) {
		delete_key(&node.inputs, port.name)
	} else {
		node.inputs[port.name] = value
	}
}

graph_set_input :: proc(g: ^Graph, node_id, name: string, value: Value, err: ^Error) -> bool {
	err_clear(err)
	node := graph_get_node(g, node_id)
	if node == nil {
		err_set(err, "Node '%s' does not exist.", node_id)
		return false
	}
	entry := get_node_type(node.kind)
	port, found := graph_find_port(entry.inputs, name)
	buf: [256]u8
	if !found {
		err_set(err, "%s has no input named '%s'.", node_display_buf(buf[:], node, entry), name)
		return false
	}
	if !port_accepts(port, value) {
		err_set(err, "Input '%s' on %s can't be set to %s.", port_display_name(port), node_display_buf(buf[:], node, entry), describe_value(value))
		return false
	}
	node_store_input(node, port, value)
	return true
}

graph_set_position :: proc(g: ^Graph, node_id: string, x, y: f64) -> bool {
	idx := graph_find_node_index(g, node_id)
	if idx < 0 {
		return false
	}
	if !is_finite_f64(x) || !is_finite_f64(y) {
		return false
	}
	g.nodes[idx].x = clamp(x, -POSITION_LIMIT, POSITION_LIMIT)
	g.nodes[idx].y = clamp(y, -POSITION_LIMIT, POSITION_LIMIT)
	return true
}

// ---- Stable topological ordering ----

Cycle_Finder :: struct {
	g:        ^Graph,
	outgoing: [][dynamic]int,
	state:    []int,
	path:     [dynamic]int,
	found:    [dynamic]int,
}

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

graph_find_cycle :: proc(g: ^Graph) -> ([]int, bool) {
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
		g        = g,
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

graph_nodes_in_order :: proc(g: ^Graph, err: ^Error) -> (order: []int, ok: bool) {
	err_clear(err)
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
				entry := get_node_type(node.kind)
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
		err_set(err, "%s", s)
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

// ---- JSON serialization / parsing ----

// For a file, give its folder: the texture is then named from there.
graph_to_json :: proc(g: ^Graph, folder := "") -> string {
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
		entry := get_node_type(node.kind)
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
				if value.kind == .Boolean {
					strings.write_string(&sb, value.boolean ? "true" : "false")
				} else {
					json_write_number(&sb, value.number)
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
	if g.texture != "" {
		strings.write_string(&sb, ",\"texture\":")
		json_write_escaped_string(&sb, texture_for_file(g.texture, folder) if folder != "" else g.texture)
	}
	if g.moment != 0 {
		strings.write_string(&sb, ",\"moment\":")
		json_write_number(&sb, g.moment)
	}
	strings.write_string(&sb, "}")
	return builder_finish(&sb)
}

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
		if is_finite_f64(v.number) {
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

Graph_Input_Key :: struct {
	node: string,
	port: string,
}

graph_from_json_text :: proc(text: string, err: ^Error) -> (Graph, bool) {
	err_clear(err)
	if len(text) > MAX_GRAPH_TEXT {
		err_set(err, "The graph is too big (the limit is %d KB).", MAX_GRAPH_TEXT / 1024)
		return Graph{}, false
	}
	root, pok := json_parse_text(text, err)
	if !pok {
		return Graph{}, false
	}
	defer json_destroy(root)

	if root.kind != .Object {
		err_set(err, "A graph file must be a JSON object.")
		return Graph{}, false
	}
	if ver, vok := json_lookup(root, "version"); vok {
		if !(ver.kind == .Number && ver.number == 1) {
			vs := json_value_js_string(ver)
			err_set(err, "Unsupported graph file version: %s.", vs)
			free_owned_string(vs)
			return Graph{}, false
		}
	}
	nodes_val, nok := json_lookup(root, "nodes")
	if !nok || nodes_val.kind != .Array {
		err_set(err, "The graph file needs a list of nodes.")
		return Graph{}, false
	}
	edges_val: ^Json_Value = nil
	has_edges := false
	if ev, eok := json_lookup(root, "edges"); eok {
		if ev.kind != .Array {
			err_set(err, "The graph file needs a list of edges.")
			return Graph{}, false
		}
		edges_val = ev
		has_edges = true
	}

	g := graph_init()
	success := false
	defer {
		if !success {
			graph_destroy(&g)
		}
	}

	if tex, tok := json_lookup(root, "texture"); tok {
		if tex.kind != .String {
			err_set(err, "The graph file's texture must be the name of a picture.")
			return Graph{}, false
		}
		if len(tex.string) > MAX_PATH_CHARS {
			err_set(err, "The name of the graph's texture is too long.")
			return Graph{}, false
		}
		graph_set_texture(&g, tex.string)
	}
	if at, found := json_lookup(root, "moment"); found && at.kind == .Number && is_finite_f64(at.number) {
		g.moment = clamp(at.number, 0, MOMENT_LIMIT)
	}
	if len(nodes_val.array) > MAX_NODES {
		err_set(err, "The graph has %d nodes; the limit is %d.", len(nodes_val.array), MAX_NODES)
		return Graph{}, false
	}
	if has_edges && len(edges_val.array) > MAX_WIRES {
		err_set(err, "The graph has %d wires; the limit is %d.", len(edges_val.array), MAX_WIRES)
		return Graph{}, false
	}
	left_out := make(map[string]bool)   // ids of nodes of a kind not known here; the wires to them go too
	defer delete(left_out)

	for raw in nodes_val.array {
		if raw.kind != .Object {
			err_set(err, "Each node must be an object.")
			return Graph{}, false
		}
		kind_val, kok := json_lookup(raw, "kind")
		entry: ^Node_Type = nil
		kind_str := ""
		if kok && kind_val.kind == .String {
			kind_str = kind_val.string
			entry = get_node_type(kind_str)
		}
		if entry == nil {
			if !kok {
				err_set(err, "Unknown node kind 'undefined'.")
			} else if kind_val.kind == .String {
				if id_val, found := json_lookup(raw, "id"); found && id_val.kind == .String do left_out[id_val.string] = true
				graph_note_left_out(&g, kind_str)
				continue
			} else {
				ks := json_value_js_string(kind_val)
				err_set(err, "Unknown node kind '%s'.", ks)
				free_owned_string(ks)
			}
			return Graph{}, false
		}
		id_val, idok := json_lookup(raw, "id")
		if !idok || id_val.kind != .String || len(id_val.string) == 0 {
			err_set(err, "Every node needs a non-empty id.")
			return Graph{}, false
		}
		if len(id_val.string) > MAX_ID_CHARS {
			err_set(err, "The id of a node is too long.")
			return Graph{}, false
		}
		if graph_get_node(&g, id_val.string) != nil {
			err_set(err, "Two nodes have the same id '%s'.", id_val.string)
			return Graph{}, false
		}
		x: f64 = 0
		if xv, xok := json_lookup(raw, "x"); xok && xv.kind == .Number && is_finite_f64(xv.number) {
			x = xv.number
		}
		y: f64 = 0
		if yv, yok := json_lookup(raw, "y"); yok && yv.kind == .Number && is_finite_f64(yv.number) {
			y = yv.number
		}
		params_raw: ^Json_Value = nil
		if pv, pok2 := json_lookup(raw, "params"); pok2 {
			if pv.kind != .Object {
				err_set(err, "The params of node '%s' must be an object.", id_val.string)
				return Graph{}, false
			}
			params_raw = pv
		}
		inputs_raw, has_inputs := json_lookup(raw, "inputs")
		if has_inputs && inputs_raw.kind != .Object {
			err_set(err, "The inputs of node '%s' must be an object.", id_val.string)
			return Graph{}, false
		}
		id_added, aok := graph_add_node(&g, kind_str, id_val.string, x, y, err)
		if !aok {
			return Graph{}, false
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
					if pv_json.kind == .Number && is_finite_f64(pv_json.number) {
						new_pv = Param_Value{kind = .Number, number = pv_json.number}
						used = true
					}
				} else {
					if pv_json.kind == .String {
						if len(pv_json.string) > MAX_FORMULA_CHARS {
							err_set(err, "The %s of node '%s' is too long.", def.name, id_val.string)
							return Graph{}, false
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
				value: Value
				#partial switch in_json.kind {
				case .Number:
					value = value_number(in_json.number)
				case .Bool:
					value = value_boolean(in_json.boolean)
				}
				if port_accepts(port, value) {
					node_store_input(node, port, value)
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
			err_set(err, "Each edge must be an object.")
			return Graph{}, false
		}
		from_val, fok := json_lookup(raw, "from")
		to_val, tok := json_lookup(raw, "to")
		if !fok || !tok || from_val.kind != .Object || to_val.kind != .Object {
			err_set(err, "An edge needs a start and an end with a node and a port.")
			return Graph{}, false
		}
		from_node_v, fno := json_lookup(from_val, "node")
		from_port_v, fpo := json_lookup(from_val, "port")
		to_node_v, tno := json_lookup(to_val, "node")
		to_port_v, tpo := json_lookup(to_val, "port")
		if !fno || !fpo || !tno || !tpo ||
			from_node_v.kind != .String || from_port_v.kind != .String ||
			to_node_v.kind != .String || to_port_v.kind != .String {
			err_set(err, "An edge needs a start and an end with a node and a port.")
			return Graph{}, false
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
			err_set(err, "A wire points to a node that is not there: '%s'.", missing)
			return Graph{}, false
		}
		from_entry := get_node_type(from_node.kind)
		to_entry := get_node_type(to_node.kind)
		out_port, out_ok := graph_find_port(from_entry.outputs, from_port)
		if !out_ok {
			buf: [256]u8
			err_set(err, "%s has no output named '%s'.", node_display_buf(buf[:], from_node, from_entry), from_port)
			return Graph{}, false
		}
		in_port, in_ok := graph_find_port(to_entry.inputs, to_port)
		if !in_ok {
			buf: [256]u8
			err_set(err, "%s has no input named '%s'.", node_display_buf(buf[:], to_node, to_entry), to_port)
			return Graph{}, false
		}
		if !types_compatible(out_port.type, in_port.type) {
			from_buf: [256]u8
			to_buf: [256]u8
			err_set(err, "Wrong type: %s gives %s, but %s input '%s' expects %s.",
				node_display_buf(from_buf[:], from_node, from_entry),
				type_label(out_port.type),
				node_display_buf(to_buf[:], to_node, to_entry),
				port_display_name(in_port),
				type_label(in_port.type))
			return Graph{}, false
		}
		key := Graph_Input_Key{node = to_node_id, port = to_port}
		if used_inputs[key] {
			buf: [256]u8
			err_set(err, "Input '%s' on %s already has a wire.", port_display_name(in_port), node_display_buf(buf[:], to_node, to_entry))
			return Graph{}, false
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
		return Graph{}, false
	}
	delete(order)
	success = true
	return g, true
}

@(private)
graph_note_left_out :: proc(g: ^Graph, kind: string) {
	SHOWN :: 120   // characters of names, for a message
	name := kind if len(kind) <= 40 else kind[:40]
	if len(g.left_out) + len(name) > SHOWN || strings.contains(g.left_out, name) do return
	old := g.left_out
	g.left_out = strings.concatenate({old, ", " if old != "" else "", name})
	free_owned_string(old)
}

graph_load_file :: proc(path: string, err: ^Error) -> (Graph, bool) {
	err_clear(err)
	info, stat_err := os.stat(path, context.temp_allocator)
	if stat_err == nil && (info.type != .Regular || info.size > MAX_GRAPH_TEXT) {
		err_set(err, "'%s' is not a graph, or too big for one.", path)
		return Graph{}, false
	}
	data, oserr := os.read_entire_file(path, context.allocator)
	if oserr != nil {
		err_set(err, "Could not read '%s'.", path)
		return Graph{}, false
	}
	defer delete(data)
	g, ok := graph_from_json_text(string(data), err)
	if ok && g.texture != "" do graph_set_texture(&g, texture_from_file(g.texture, folder_of(path)))
	return g, ok
}

graph_save_file :: proc(g: ^Graph, path: string, err: ^Error) -> bool {
	err_clear(err)
	text := graph_to_json(g, folder_of(path))
	defer free_owned_string(text)
	if savefile.write(path, transmute([]byte)text) != nil {
		err_set(err, "Could not write '%s'.", path)
		return false
	}
	return true
}
