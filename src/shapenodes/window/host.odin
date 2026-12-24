// SPDX-License-Identifier: GPL-2.0-or-later
// What the program that shows this window calls, beside frame, needs_redraw, typing and the dialog requests.
//
// frame returns true, once, when the window may close: the question about unsaved changes is
// answered. What was not saved is still in the state, so destroy it, or the next close asks again.
package shapewindow

import "core:fmt"
import "core:strings"
import "src:shapenodes"

Shape_Request :: enum {
	None,
	Add_To_Scene,    // as a new object
	Update_Object,   // the one named with set_linked
}

// A scene keeps its places as f32; further out a shape falls apart.
FAR_LIMIT :: 1.0e6

// The button pressed since the last call, with the shape and a name for it; ask after each frame.
// There is always a shape with a request. Shape and name are lent until the next call into this package.
take_shape_request :: proc(s: ^State) -> (request: Shape_Request, shape: shapenodes.Shape, name: string) {
	request = s.shape_request
	if request == .None do return
	s.shape_request = .None
	error: string
	shape, error = finished_shape(s)
	if error != "" do return .None, {}, ""
	return request, shape, graph_name(s)
}

// Which object the open graph belongs to, for Update object; "" for none. Opening or making another
// graph takes the link away, so set it when graph_number has gone up.
set_linked :: proc(s: ^State, name: string) {
	if name == linked_name(s) do return
	s.linked_len = copy_text(s.linked_buf[:], name)
	s.host_changed = true
}

linked_name :: proc(s: ^State) -> string {
	return buf_string(s.linked_buf[:], s.linked_len)
}

// The shape that arrives at the Output node, at the graph's own moment and not at the time that
// plays; without one, why not. Lent until the next call into this package. With several Output
// nodes it is the first that was made.
finished_shape :: proc(s: ^State) -> (shape: shapenodes.Shape, error: string) {
	update_finished(s)
	return s.finished, s.finished_error
}

// Goes up only when that shape changes, or comes or goes.
shape_version :: proc(s: ^State) -> u64 {
	update_finished(s)
	return s.shape_version
}

// Goes up when another graph is opened or made new.
graph_number :: proc(s: ^State) -> u64 {
	return s.graph_number
}

// The graph as text, to be kept with its object; lent until the next call.
graph_text :: proc(s: ^State) -> string {
	delete(s.text_out)
	s.text_out = shapenodes.graph_to_json(&s.graph)
	return s.text_out
}

// Whether the host keeps graph_text with an object just as it is: closing then need not ask about
// it. A graph with a file of its own still waits for Save.
set_kept :: proc(s: ^State, kept: bool) { s.kept = kept }

// Whether closing would ask, and whether a question or file dialog is open.
unsaved :: proc(s: ^State) -> bool { return s.dirty && !(s.kept && s.current_path_len == 0) }
is_asking :: proc(s: ^State) -> bool { return s.modal != .None || s.native_pending || s.dialog_pending }

// Whether only a file dialog keeps the window busy, and whether a graph waits for the answer about
// unsaved changes.
dialog_out :: proc(s: ^State) -> bool { return s.modal == .None && (s.native_pending || s.dialog_pending) }
graph_waiting :: proc(s: ^State) -> bool { return s.pending_action == .Open_Graph }

// Opens a graph from its text. Unsaved changes are asked about first, so it may come a few frames
// later: graph_number tells when. A message with ok is about nodes that had to be left out.
open_graph :: proc(s: ^State, text, name: string) -> (ok: bool, message: string) {
	if is_asking(s) {
		return false, "Answer the question in the Shape nodes window first."
	}
	err: shapenodes.Error
	graph, read := shapenodes.graph_from_json_text(text, &err)
	if !read do return false, fmt.tprint(message_or(shapenodes.err_text(&err), "The graph cannot be read."))
	message = left_out_message(&graph)
	shapenodes.graph_destroy(&s.pending_graph)
	s.pending_graph = graph
	s.pending_name_len = copy_text(s.pending_name_buf[:], name)
	s.host_changed = true
	if s.param_edit_active do reset_edit_state(s, true)
	if unsaved(s) {
		s.pending_action = .Open_Graph
		open_modal(s, .Confirm_Unsaved)
		return true, message
	}
	show_pending_graph(s)
	return true, message
}

// Shows a message in the status line.
show_message :: proc(s: ^State, text: string) {
	set_status(s, text)
	s.host_changed = true
}

// The open graph's name: its file's without the ending, or the one it was opened with.
graph_name :: proc(s: ^State) -> string {
	if s.current_path_len > 0 {
		name := base_name(current_path_string(s))
		#reverse for ch, i in name do if ch == '.' && i > 0 do return name[:i]
		return name
	}
	return buf_string(s.name_buf[:], s.name_len) if s.name_len > 0 else "Shape"
}

@(private)
show_pending_graph :: proc(s: ^State) {
	graph := s.pending_graph
	s.pending_graph = {}
	show_graph(s, graph, "", buf_string(s.pending_name_buf[:], s.pending_name_len))
}

@(private)
left_out_message :: proc(g: ^shapenodes.Graph) -> string {
	if g.left_out == "" do return ""
	return fmt.tprintf("Left out, with their wires, as there are no such nodes here: %s.", g.left_out)
}

@(private)
update_finished :: proc(s: ^State) {
	if !s.finished_stale do return
	s.finished_stale = false
	shape, error := work_out_finished(s)
	if error != s.finished_error {
		delete(s.finished_error)
		s.finished_error = strings.clone(error)
	}
	if shapenodes.shapes_equal(shape, s.finished) do return
	shapenodes.shape_destroy(&s.finished)
	if len(shape.faces) > 0 do s.finished = shapenodes.shape_clone(shape)
	s.shape_version += 1
}

// Lent by the engine it comes from.
@(private)
work_out_finished :: proc(s: ^State) -> (shape: shapenodes.Shape, error: string) {
	output := ""
	for node in s.graph.nodes do if node.kind == "output" {
		output = node.id
		break
	}
	if output == "" do return {}, "Add an Output node and connect a shape to it."
	engine := &s.engine
	if s.uses_time && s.time != s.graph.moment {
		engine = &s.still
		shapenodes.engine_run(engine, &s.graph, s.graph.moment)
	} else {
		shapenodes.engine_reset(&s.still)
	}
	if e := shapenodes.engine_error(engine, output); e != "" do return {}, e
	value, has := shapenodes.engine_value(engine, output)
	if !has do return {}, message_or(engine.last.error, "The graph has no shape yet.")
	if value.kind != .Shape do return {}, "What arrives at the Output node is not a shape."
	if len(value.shape.faces) == 0 do return {}, "The shape at the Output node is empty."
	for p in value.shape.points do if max(abs(p.x), abs(p.y), abs(p.z)) > FAR_LIMIT do return {}, "The shape is too big for a scene."
	for f in value.shape.faces do for uv, i in f.uv do if i < f.count && max(abs(uv.x), abs(uv.y)) > FAR_LIMIT do return {}, "The shape's texture repeats too often for a scene."
	return value.shape, ""
}
