// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:os"
import "core:strings"
import "src:lib/formula"
import "src:lib/graphs"
import "src:lib/savefile"

// Graphs come from the shared package; here is what shape nodes register in it, what a graph has here beside its nodes,
// and the package's names under those of this one.
Graph :: struct {
	using base: graphs.Graph(Value, Type),
	texture:    string,   // the picture all shapes wear, a full path; "" for none
	moment:     f64,      // the time, in seconds, at which its shape is taken for the scene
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

// What one graph may work out, over all its nodes.
MAX_GRAPH_POINTS :: 1_000_000
MAX_FORMULA_WORK :: 30_000_000   // points times the parts of the formula

Node :: graphs.Node(Value)
Edge :: graphs.Edge
Port :: graphs.Port(Value, Type)
Node_Type :: graphs.Node_Kind(Value, Type)
Param_Kind :: graphs.Param_Kind
Param_Value :: graphs.Param_Value
Param_Option :: graphs.Param_Option
Param_Def :: graphs.Param_Def
Compute_Context :: graphs.Compute_Context
Engine :: graphs.Engine(Value, Type)
Engine_Result :: graphs.Engine_Result
History :: graphs.History

KINDS := graphs.Kinds(Value, Type) {
	nodes        = NODE_TYPES,
	any_type     = .Any,
	destroy      = value_destroy,
	equal        = values_equal,
	matches      = value_matches_type,
	describe     = describe_value,
	type_label   = type_label,
	to_setting   = value_to_setting,
	from_setting = value_from_setting,
	amount       = value_points,
	counted_type = .Shape,
	amount_message = "all shapes of the graph together have too many points (the limit is 1000000).",
	limits = {
		nodes = MAX_NODES, wires = MAX_WIRES, id_chars = MAX_ID_CHARS, text_chars = MAX_FORMULA_CHARS,
		position = POSITION_LIMIT, amount = MAX_GRAPH_POINTS, work = MAX_FORMULA_WORK,
	},
	unknown_nodes = .Leave_Out,
}
#assert(MAX_GRAPH_POINTS == 1000000)   // named in amount_message

value_points :: proc(v: Value) -> (n: int, counted: bool) {
	return len(v.shape.points), v.kind == .Shape
}

value_to_setting :: proc(v: Value) -> graphs.Setting {
	#partial switch v.kind {
	case .Number:
		return v.number
	case .Boolean:
		return v.boolean
	}
	return nil
}

value_from_setting :: proc(s: graphs.Setting) -> Value {
	switch x in s {
	case f64:
		return value_number(x)
	case bool:
		return value_boolean(x)
	}
	return Value{}
}

graph_find_port :: graphs.graph_find_port
port_display_name :: graphs.port_display_name
node_input_value :: graphs.node_input_value
node_param_number :: graphs.node_param_number
node_param_text :: graphs.node_param_text
node_param_value :: graphs.node_param_value
node_param_number_or :: graphs.node_param_number_or
node_param_text_or :: graphs.node_param_text_or

engine_reset :: graphs.engine_reset
engine_value :: graphs.engine_value
engine_error :: graphs.engine_error
engine_has_error :: graphs.engine_has_error

history_init :: graphs.history_init
history_destroy :: graphs.history_destroy
history_reset :: graphs.history_reset
history_current :: graphs.history_current
history_commit :: graphs.history_commit
history_undo :: graphs.history_undo
history_redo :: graphs.history_redo
history_can_undo :: graphs.history_can_undo
history_can_redo :: graphs.history_can_redo

json_parse_text :: graphs.json_parse_text
json_destroy :: graphs.json_destroy

is_time_dependent :: proc(entry: ^Node_Type, node: ^Node, data: rawptr = nil) -> bool {
	return graphs.is_time_dependent(entry, node, data)
}

get_node_type :: proc(kind: string) -> ^Node_Type {
	return graphs.find_kind(&KINDS, kind)
}

port_is_editable :: proc(port: Port) -> bool {
	return graphs.port_is_editable(&KINDS, port)
}

graph_init :: proc() -> Graph {
	return Graph{base = graphs.graph_init(&KINDS)}
}

graph_destroy :: proc(g: ^Graph) {
	if g == nil do return
	graphs.graph_destroy(&g.base)
	free_owned_string(g.texture)
	g^ = Graph{}
}

@(private)
base_of :: proc(g: ^Graph) -> ^graphs.Graph(Value, Type) {
	return &g.base if g != nil else nil
}

graph_get_node :: proc(g: ^Graph, id: string) -> ^Node {
	return graphs.graph_get_node(base_of(g), id)
}

graph_add_node :: proc(g: ^Graph, kind, want_id: string, x, y: f64, err: ^Error) -> (id: string, ok: bool) {
	return graphs.graph_add_node(&g.base, kind, want_id, x, y, err)
}

graph_remove_node :: proc(g: ^Graph, id: string) -> bool {
	return graphs.graph_remove_node(base_of(g), id)
}

graph_connect :: proc(g: ^Graph, from_id, from_port, to_id, to_port: string, err: ^Error) -> (edge_id: string, ok: bool) {
	return graphs.graph_connect(&g.base, from_id, from_port, to_id, to_port, err)
}

graph_disconnect :: proc(g: ^Graph, edge_id: string) -> bool {
	return graphs.graph_disconnect(&g.base, edge_id)
}

graph_disconnect_input :: proc(g: ^Graph, node_id, port: string) -> bool {
	return graphs.graph_disconnect_input(&g.base, node_id, port)
}

graph_get_input_edge :: proc(g: ^Graph, node_id, port: string) -> (edge: Edge, ok: bool) {
	return graphs.graph_get_input_edge(base_of(g), node_id, port)
}

graph_set_param :: proc(g: ^Graph, node_id, name: string, value: Param_Value, err: ^Error) -> bool {
	return graphs.graph_set_param(&g.base, node_id, name, value, err)
}

graph_set_param_number :: proc(g: ^Graph, node_id, name: string, number: f64, err: ^Error) -> bool {
	return graphs.graph_set_param_number(&g.base, node_id, name, number, err)
}

graph_set_param_text :: proc(g: ^Graph, node_id, name, text: string, err: ^Error) -> bool {
	return graphs.graph_set_param_text(&g.base, node_id, name, text, err)
}

graph_set_input :: proc(g: ^Graph, node_id, name: string, value: Value, err: ^Error) -> bool {
	return graphs.graph_set_input(&g.base, node_id, name, value, err)
}

graph_set_position :: proc(g: ^Graph, node_id: string, x, y: f64) -> bool {
	return graphs.graph_set_position(&g.base, node_id, x, y)
}

graph_nodes_in_order :: proc(g: ^Graph, err: ^Error) -> (order: []int, ok: bool) {
	return graphs.graph_nodes_in_order(&g.base, err)
}

engine_run :: proc(e: ^Engine, g: ^Graph, time: f64) -> Engine_Result {
	return graphs.engine_run(e, base_of(g), time)
}

// For a file, give its folder: the texture is then named from there.
graph_to_json :: proc(g: ^Graph, folder := "") -> string {
	extra := strings.Builder{}
	defer delete(extra.buf)
	if g.texture != "" {
		strings.write_string(&extra, ",\"texture\":")
		graphs.json_write_escaped_string(&extra, texture_for_file(g.texture, folder) if folder != "" else g.texture)
	}
	if g.moment != 0 {
		strings.write_string(&extra, ",\"moment\":")
		graphs.json_write_number(&extra, g.moment)
	}
	return graphs.graph_to_json(&g.base, strings.to_string(extra))
}

graph_from_json_text :: proc(text: string, err: ^Error) -> (g: Graph, ok: bool) {
	err_clear(err)
	if len(text) > MAX_GRAPH_TEXT {
		err_set(err, "The graph is too big (the limit is %d KB).", MAX_GRAPH_TEXT / 1024)
		return
	}
	root := graphs.json_parse_text(text, err) or_return
	defer graphs.json_destroy(root)
	made := Graph{base = graphs.graph_from_json(&KINDS, root, err) or_return}
	defer if !ok do graph_destroy(&made)
	if tex, found := graphs.json_lookup(root, "texture"); found {
		if tex.kind != .String {
			err_set(err, "The graph file's texture must be the name of a picture.")
			return
		}
		if len(tex.string) > MAX_PATH_CHARS {
			err_set(err, "The name of the graph's texture is too long.")
			return
		}
		graph_set_texture(&made, tex.string)
	}
	if at, found := graphs.json_lookup(root, "moment"); found && at.kind == .Number && is_finite_f64(at.number) {
		made.moment = clamp(at.number, 0, MOMENT_LIMIT)
	}
	return made, true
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

// The engine's data is a Formula_Cache, so that a graph that moves doesn't read its formulas again each time.
engine_init :: proc() -> Engine {
	e := graphs.engine_init(Value, Type)
	e.data = new(Formula_Cache)
	return e
}

engine_destroy :: proc(e: ^Engine) {
	if e == nil do return
	if e.data != nil {
		formula.cache_destroy((^Formula_Cache)(e.data))
		free(e.data, e.allocator)
	}
	graphs.engine_destroy(e)
}
