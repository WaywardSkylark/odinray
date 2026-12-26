// SPDX-License-Identifier: GPL-2.0-or-later
// Graphs of nodes joined by wires: editing, running, undo, and the text they are saved as. A program registers its
// own kinds of node and types of value in a Kinds; the package knows none of them.
//
// V is the program's value, any type it likes, and T its enum of the types a port can have.
//
//	KINDS := graphs.Kinds(Value, Type){nodes = NODES, any_type = .Any, destroy = value_destroy, ...}
//
//	g := graphs.graph_init(&KINDS)
//	defer graphs.graph_destroy(&g)
//	err: errortext.Error
//	graphs.graph_add_node(&g, "number", "a", 0, 0, &err)
//	graphs.graph_add_node(&g, "double", "b", 100, 0, &err)
//	graphs.graph_connect(&g, "a", "value", "b", "value", &err)
//
//	e := graphs.engine_init(Value, Type)
//	defer graphs.engine_destroy(&e)
//	graphs.engine_run(&e, &g, 0)
//	v, ok := graphs.engine_value(&e, "b")   // or graphs.engine_error(&e, "b")
//
// Memory. A graph, an engine and a history each allocate only with the allocator they were made with and free
// everything in their _destroy. What they return is borrowed unless its comment says otherwise: an id until its node
// or wire is removed, a ^Node until any node is added or removed, results of an engine until its next run, reset or
// destroy, and a text of errortext until that Error is used again. The Kinds and all in it are only read, and must
// outlive every graph, engine result and Json made with them.
//
// Limits. Finding a node or wire walks the whole list, so this is for graphs drawn by hand: hundreds of nodes, not
// hundreds of thousands. A node has one value, that of its first output. One graph or engine is not for several
// threads at once; different ones are.
package graphs

import "core:math"
import "../errortext"

// Everything a program registers. Fields marked optional may stay empty.
Kinds :: struct($V, $T: typeid) {
	nodes:          []Node_Kind(V, T),
	any_type:       T,   // a port of this type takes and gives everything

	destroy:        proc(v: ^V),   // frees with context.allocator, which is the engine's
	equal:          proc(a, b: V) -> bool,
	matches:        proc(v: V, t: T) -> bool,   // the right type, with sound contents
	describe:       proc(v: V) -> string,   // "a number", for messages
	type_label:     proc(t: T) -> string,   // "number"

	to_setting:     proc(v: V) -> Setting,   // nil for a value that can't be set by hand
	from_setting:   proc(s: Setting) -> V,

	amount:         proc(v: V) -> (n: int, counted: bool),   // optional: the size of a value that limits.amount counts
	counted_type:   T,   // the type of those values
	amount_message: string,   // when there are too many: "all shapes together have too many points"

	limits:         Limits,
	unknown_nodes:  Unknown_Nodes,
}

// What an input holds when it is set by hand instead of by a wire.
Setting :: union {
	f64,
	bool,
}

// 0 in any field is no limit.
Limits :: struct {
	nodes, wires: int,
	id_chars:     int,   // of a node, in a text
	text_chars:   int,   // of a text parameter, in a text
	position:     f64,   // furthest from 0; positions past it are moved to it
	amount:       int,   // of all values of a graph together
	work:         int,   // of all nodes of a graph together, in Compute_Context
}

// What reading a text does with a node of a kind that is not registered.
Unknown_Nodes :: enum {
	Refuse,
	Leave_Out,   // with its wires; Graph.left_out names them
}

// One kind of node.
Node_Kind :: struct($V, $T: typeid) {
	kind, title, description, category: string,
	inputs:         []Port(V, T),
	outputs:        []Port(V, T),
	params:         []Param_Def,

	// Optional: whether this node changes with the time. data is the engine's.
	time_dependent: proc(node: ^Node(V), data: rawptr) -> bool,

	// Works out the node's value from its inputs, one for each port and each of the port's type.
	// - The inputs belong to other nodes: read them, never keep, change or return them. Return a copy.
	// - The value returned with true belongs to the engine, which frees it with Kinds.destroy. Its memory must come
	//   from context.allocator, which is the engine's.
	// - With false, put the reason in err. The engine then also calls Kinds.destroy on the value returned: free what
	//   was made halfway and return an empty value, or return the half-made one, but never free it and return it.
	compute:        proc(inputs: []V, node: ^Node(V), ctx: Compute_Context, err: ^errortext.Error) -> (V, bool),
}

Compute_Context :: struct {
	time:      f64,
	work:      ^int,   // what the node adds to the work limits.work counts; nil: not counted
	work_left: int,   // a node that needs more should fail, with work set to what it needs
	data:      rawptr,   // Engine.data
}

Port :: struct($V, $T: typeid) {
	name, label: string,
	type:        T,
	has_default: bool,   // works without a wire
	default:     V,   // never freed
	whole:       bool,   // the node rounds this number itself
}

// The package treats every kind but Number as a text; which editor a program shows is up to the program.
Param_Kind :: enum {
	Number,
	Text,
	Select,
	Formula,
}

Param_Value :: struct {
	kind:   Param_Kind,
	number: f64,
	text:   string,
}

Param_Option :: struct {
	value, label: string,
}

Param_Def :: struct {
	name, label:    string,
	kind:           Param_Kind,
	default_number: f64,
	default_text:   string,
	min, max, step: f64,
	has_range:      bool,
	options:        []Param_Option,
}

Node :: struct($V: typeid) {
	id:     string,
	kind:   string,
	x, y:   f64,
	serial: u64,
	params: map[string]Param_Value,
	inputs: map[string]V,   // set by hand for inputs without a wire; an input at its default is not in here
}

Edge :: struct {
	id:                   string,
	from_node, from_port: string,
	to_node, to_port:     string,
}

find_kind :: proc(kinds: ^Kinds($V, $T), kind: string) -> ^Node_Kind(V, T) {
	for &k in kinds.nodes do if k.kind == kind do return &k
	return nil
}

node_param_value :: proc(node: ^Node($V), name: string) -> (Param_Value, bool) {
	if node == nil do return {}, false
	return node.params[name]
}

node_param_number :: proc(node: ^Node($V), name: string) -> f64 {
	return node_param_number_or(node, name, 0)
}

node_param_text :: proc(node: ^Node($V), name: string) -> string {
	return node_param_text_or(node, name, "")
}

node_param_number_or :: proc(node: ^Node($V), name: string, fallback: f64) -> f64 {
	pv, ok := node_param_value(node, name)
	return pv.number if ok else fallback
}

node_param_text_or :: proc(node: ^Node($V), name: string, fallback: string) -> string {
	pv, ok := node_param_value(node, name)
	return pv.text if ok else fallback
}

@(private)
is_finite :: #force_inline proc(x: f64) -> bool {
	return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(private)
free_owned_string :: proc(s: string) {
	if len(s) > 0 do delete(s)
}
