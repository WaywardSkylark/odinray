// SPDX-License-Identifier: GPL-2.0-or-later
// Editing actions, engine scheduling, file I/O and dialog results.
package shapewindow

import "core:math/rand"
import "core:fmt"
import "core:os"
import "core:strings"
import clock "core:time"
import "src:shapenodes"
import "src:ui"

// ---------------------------------------------------------------------------
// Engine and snapshot bookkeeping.

run_engine :: proc(s: ^State) {
	s.uses_time = has_time_dependent_node(s)
	s.finished_stale = true
	play_engine(s)
}

// The same graph at another time: what the scene gets stays as it is.
play_engine :: proc(s: ^State) {
	s.last_result = shapenodes.engine_run(&s.engine, &s.graph, s.time)
	s.has_result = true
	if s.last_result.error != "" {
		set_status(s, s.last_result.error, true)
	}
	s.needs_present = true
}

has_time_dependent_node :: proc(s: ^State) -> bool {
	for &node in s.graph.nodes {
		entry := shapenodes.get_node_type(node.kind)
		if entry != nil && shapenodes.is_time_dependent(entry, &node, &s.engine.formulas) do return true
	}
	return false
}

needs_animation :: proc(s: ^State) -> bool {
	return s.playing && s.uses_time
}

refresh_dirty :: proc(s: ^State) {
	json := shapenodes.graph_to_json(&s.graph)
	defer delete(json)
	s.dirty = json != s.saved_json
	s.kept = false   // the host says again whether it still has this
}

commit_history :: proc(s: ^State) {
	json := shapenodes.graph_to_json(&s.graph)
	defer delete(json)
	_ = shapenodes.history_commit(&s.history, json)
	s.dirty = json != s.saved_json
	s.kept = false
	s.needs_present = true
}

mark_live_graph_change :: proc(s: ^State) {
	s.dirty = true
	s.kept = false
	s.needs_present = true
}

// ---------------------------------------------------------------------------
// Drag / edit helpers.

cancel_wire_drag :: proc(s: ^State) {
	if s.wire_from_node != "" {
		delete(s.wire_from_node)
		s.wire_from_node = ""
	}
	if s.wire_from_port != "" {
		delete(s.wire_from_port)
		s.wire_from_port = ""
	}
	if s.drag_mode == .Wire do s.drag_mode = .None
}

clear_node_drag_starts :: proc(s: ^State) {
	for d in s.node_drag_starts do delete(d.id)
	clear(&s.node_drag_starts)
}

reset_edit_state :: proc(s: ^State, commit := true) {
	if commit && s.param_edit_active do commit_history(s)
	s.edit_id = 0
	s.edit_node_len = 0
	s.edit_param_len = 0
	s.edit_len = 0
	s.edit_start_len = 0
	s.edit_active = false
	s.edit_changed = false
	s.param_edit_active = false
}

// ---------------------------------------------------------------------------
// History restore.

restore_snapshot :: proc(s: ^State, json: string) -> bool {
	err: shapenodes.Error
	fresh, ok := shapenodes.graph_from_json_text(json, &err)
	if !ok {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not restore that state."), true)
		return false
	}
	shapenodes.graph_destroy(&s.graph)
	s.graph = fresh
	shapenodes.engine_reset(&s.engine)
	s.last_result = {}
	s.has_result = false

	// Keep only selected nodes that still exist; drop any selected wire.
	for i := len(s.selection) - 1; i >= 0; i -= 1 {
		if shapenodes.graph_get_node(&s.graph, s.selection[i]) == nil {
			delete(s.selection[i])
			for j in i ..< len(s.selection) - 1 do s.selection[j] = s.selection[j + 1]
			pop(&s.selection)
		}
	}
	set_selected_edge(s, "")
	reset_edit_state(s, false)
	cancel_wire_drag(s)
	clear_node_drag_starts(s)
	clear_preview_drag(s)
	s.drag_mode = .None
	reset_ctx_interaction(&s.ctx)
	refresh_dirty(s)
	run_engine(s)
	s.needs_present = true
	return true
}

do_undo :: proc(s: ^State) {
	json, ok := shapenodes.history_undo(&s.history)
	if !ok do return
	if restore_snapshot(s, json) do announce(s, "Undid the last change.")
}

do_redo :: proc(s: ^State) {
	json, ok := shapenodes.history_redo(&s.history)
	if !ok do return
	if restore_snapshot(s, json) do announce(s, "Redid the change.")
}

// ---------------------------------------------------------------------------
// File actions.

// Puts another graph in the window; takes it over. With a path it is that file's.
show_graph :: proc(s: ^State, graph: shapenodes.Graph, path, name: string) {
	shapenodes.graph_destroy(&s.graph)
	s.graph = graph
	shapenodes.engine_reset(&s.engine)
	s.last_result = {}
	s.has_result = false
	mark_saved(s)
	shapenodes.history_reset(&s.history, s.saved_json)
	if s.graph.left_out != "" {   // saving it now would lose those nodes: that is a change
		delete(s.saved_json)
		s.saved_json = ""
		s.dirty = true
	}
	s.current_path_len = copy_text(s.current_path_buf[:], path)
	s.name_len = copy_text(s.name_buf[:], name)
	s.linked_len = 0
	s.graph_number += 1
	s.shape_request = .None
	s.time = 0
	s.live_acc = 0
	s.has_last_live = false
	selection_clear(s)
	set_selected_edge(s, "")
	reset_edit_state(s, false)
	cancel_wire_drag(s)
	clear_node_drag_starts(s)
	clear_preview_drag(s)
	clear_preview_press(s)
	clear_preview_views(s)
	s.drag_mode = .None
	s.pending_action = .None
	if s.modal != .None do close_modal(s)
	reset_ctx_interaction(&s.ctx)
	run_engine(s)
	fit_to_content(s)   // after the engine: a node is as tall as what it shows
	if s.graph.left_out != "" do set_status(s, left_out_message(&s.graph), true)
	else do announce(s, fmt.tprintf("Opened %s.", base_name(path) if path != "" else graph_name(s)))
}

mark_saved :: proc(s: ^State) {
	delete(s.saved_json)
	s.saved_json = shapenodes.graph_to_json(&s.graph)
	s.dirty = false
}

start_graph :: proc(s: ^State, example: bool) {
	if !example {
		show_graph(s, shapenodes.graph_init(), "", "")
		announce(s, "Started a new empty graph.")
		return
	}
	err: shapenodes.Error
	graph, ok := shapenodes.graph_from_json_text(shapenodes.SPIRAL_TOWER, &err)
	assert(ok, "the example is part of the program")
	show_graph(s, graph, "", "Spiral tower")
}

request_new_action :: proc(s: ^State) {
	if s.native_pending || s.dialog_pending do return
	if unsaved(s) {
		s.pending_action = .New
		open_modal(s, .Confirm_Unsaved)
		return
	}
	do_pending_action(s, .New)
}

request_open_action :: proc(s: ^State) {
	if s.native_pending || s.dialog_pending do return
	if unsaved(s) {
		s.pending_action = .Open
		open_modal(s, .Confirm_Unsaved)
		return
	}
	s.pending_action = .None
	request_dialog(s, .Open_Document, "")
}

execute_pending_after_save :: proc(s: ^State) {
	action := s.pending_action
	if s.modal != .None do close_modal(s)
	do_pending_action(s, action)
}

// What had to wait for the question about unsaved changes.
do_pending_action :: proc(s: ^State, action: Pending_Action) {
	s.pending_action = .None
	switch action {
	case .None:
	case .Quit:
		s.quit_requested = true
	case .Open:
		request_dialog(s, .Open_Document, "")
	case .New:
		open_modal(s, .New_Graph)
	case .Open_Graph:
		show_pending_graph(s)
	}
}

save_document :: proc(s: ^State, save_as: bool) {
	if save_as || s.current_path_len == 0 {
		request_dialog(s, .Save_Document, DEFAULT_SAVE_NAME)
		return
	}
	save_to_path(s, current_path_string(s))
}

save_to_path :: proc(s: ^State, path: string) -> bool {
	if path == "" {
		s.pending_action = .None
		set_status(s, "Canceled")
		return false
	}
	if len(path) > PATH_CAP {
		s.pending_action = .None
		set_status(s, "The path is too long.", true)
		return false
	}
	err: shapenodes.Error
	if !shapenodes.graph_save_file(&s.graph, path, &err) {
		s.pending_action = .None
		set_status(s, message_or(shapenodes.err_text(&err), "Could not save the graph."), true)
		return false
	}
	s.current_path_len = copy_text(s.current_path_buf[:], path)
	mark_saved(s)
	text := fmt.tprintf("Saved %s.", base_name(path))
	set_status(s, text)
	if s.pending_action != .None do execute_pending_after_save(s)
	return true
}

open_path :: proc(s: ^State, path: string) -> bool {
	err: shapenodes.Error
	loaded, ok := shapenodes.graph_load_file(path, &err)
	if !ok {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not open the file."), true)
		return false
	}
	show_graph(s, loaded, path, "")
	return true
}

// ---------------------------------------------------------------------------
// Dialog results, called by the main loop.

dialog_result :: proc(s: ^State, kind: Dialog_Kind, path: string, cancelled: bool, failure: string) {
	s.dialog_pending = false
	s.native_pending = false
	s.native_kind = .None
	s.needs_present = true
	if kind != .Save_Shape do clear_save_shape_node(s)
	if failure != "" {
		clear_save_shape_node(s)
		s.pending_action = .None
		set_status(s, failure, true)
		return
	}
	if cancelled {
		clear_save_shape_node(s)
		s.pending_action = .None
		set_status(s, "Canceled")
		return
	}
	switch kind {
	case .None:
		return
	case .Open_Document:
		if path == "" {
			s.pending_action = .None
			set_status(s, "Canceled")
			return
		}
		if len(path) > PATH_CAP {
			s.pending_action = .None
			set_status(s, "The path is too long.", true)
			return
		}
		_ = open_path(s, path)
	case .Save_Document, .Save_Shape:
		if path == "" {
			clear_save_shape_node(s)
			s.pending_action = .None
			set_status(s, "Canceled")
			return
		}
		full := with_ending(path, ".obj" if kind == .Save_Shape else ".json")
		// The system dialog asked about the name as typed, not about this one.
		if full != path && len(full) <= PATH_CAP && os.exists(full) {
			s.replace_kind = kind
			s.replace_len = copy_text(s.replace_buf[:], full)
			open_modal(s, .Confirm_Replace)
			return
		}
		save_chosen(s, kind, full)
	case .Open_Texture:
		if path == "" do return
		set_texture_action(s, shapenodes.full_path(path))
	}
}

// A name typed without an ending gets this one.
with_ending :: proc(path, ending: string) -> string {
	name := base_name(path)
	if strings.last_index_byte(name, '.') > 0 do return path   // a dot at the very start only hides the file
	return fmt.tprintf("%s%s", path, ending)
}

save_chosen :: proc(s: ^State, kind: Dialog_Kind, path: string) {
	#partial switch kind {
	case .Save_Document:
		_ = save_to_path(s, path)
	case .Save_Shape:
		node_id := s.save_shape_node
		s.save_shape_node = ""
		defer {
			if node_id != "" do delete(node_id)
		}
		if len(path) > PATH_CAP {
			set_status(s, "The path is too long.", true)
			return
		}
		if node_id == "" || shapenodes.graph_get_node(&s.graph, node_id) == nil {
			set_status(s, "The shape node is no longer available.", true)
			return
		}
		value, has_value := shapenodes.engine_value(&s.engine, node_id)
		if !has_value || value.kind != .Shape {
			set_status(s, "That node no longer has a shape to save.", true)
			return
		}
		err: shapenodes.Error
		if !shapenodes.shape_save_obj(value.shape, path, &err) {
			set_status(s, message_or(shapenodes.err_text(&err), "Could not save the shape."), true)
			return
		}
		set_status(s, fmt.tprintf("Saved %s.", base_name(path)))
	}
}

// ---------------------------------------------------------------------------
// Node adding.

spot_overlaps :: proc(s: ^State, x, y, w, h: f64) -> bool {
	for &node in s.graph.nodes {
		nx := f64(node.x)
		ny := f64(node.y)
		ne := shapenodes.get_node_type(node.kind)
		nw, nh := estimate_node_size(ne)
		if !(x + w + 16.0 <= nx || x >= nx + nw + 16.0 || y + h + 16.0 <= ny || y >= ny + nh + 16.0) {
			return true
		}
	}
	return false
}

find_free_spot :: proc(s: ^State, entry: ^shapenodes.Node_Type) -> (x, y: f64) {
	w, est_h := estimate_node_size(entry)
	cx, cy := view_center_world(s)
	start_x := math_round(cx - w / 2)
	start_y := math_round(cy - est_h / 2)
	margin := 16.0
	step_x := 34.0
	step_y := 30.0

	if !spot_overlaps(s, start_x, start_y, w, est_h) do return start_x, start_y
	for ring in 1 ..= 24 {
		// Spiral-ish: check ring candidates in increasing distance order.
		best_ok := false
		best_dx, best_dy := 0, 0
		best_d := f64(0)
		for dx in -ring ..= ring {
			for dy in -ring ..= ring {
				if max(abs(dx), abs(dy)) != ring do continue
				cx2 := start_x + f64(dx) * step_x
				cy2 := start_y + f64(dy) * step_y
				if spot_overlaps(s, cx2, cy2, w, est_h) do continue
				d := f64(dx * dx + dy * dy)
				if !best_ok || d < best_d {
					best_ok = true
					best_d = d
					best_dx = dx
					best_dy = dy
				}
				if d == 1 do break
			}
			if best_ok && best_d == 1 do break
		}
		if best_ok do return start_x + f64(best_dx) * step_x, start_y + f64(best_dy) * step_y
	}
	return start_x + 24 * step_x, start_y
}

math_round :: proc(v: f64) -> f64 {
	if v >= 0 do return f64(int(v + 0.5))
	return f64(int(v - 0.5))
}

add_node :: proc(s: ^State, kind: string) -> (id: string, ok: bool) {
	entry := shapenodes.get_node_type(kind)
	if entry == nil {
		set_status(s, fmt.tprintf("There is no node kind called \"%s\".", kind), true)
		return "", false
	}
	if s.param_edit_active do reset_edit_state(s, true)
	x, y := find_free_spot(s, entry)
	err: shapenodes.Error
	new_id, added := shapenodes.graph_add_node(&s.graph, kind, "", x, y, &err)
	if !added {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not add the node."), true)
		return "", false
	}
	selection_clear(s)
	set_selected_edge(s, "")
	selection_add(s, new_id)
	reset_edit_state(s, false)
	s.search_len = 0
	s.search_scroll = 0
	run_engine(s)
	commit_history(s)
	announce(s, fmt.tprintf("Added %s.", entry.title if entry.title != "" else entry.kind))
	s.needs_present = true
	return new_id, true
}

add_node_kind :: proc(s: ^State, kind: string) -> (id: string, ok: bool) {
	return add_node(s, kind)
}

// ---------------------------------------------------------------------------
// Deletion.

delete_selection :: proc(s: ^State) {
	if s.modal != .None do return
	if s.selected_edge != "" {
		edge_id := strings.clone(s.selected_edge)
		defer delete(edge_id)
		shapenodes.graph_disconnect(&s.graph, edge_id)
		set_selected_edge(s, "")
		reset_edit_state(s, false)
		run_engine(s)
		commit_history(s)
		announce(s, "Deleted wire.")
		s.needs_present = true
		return
	}
	if len(s.selection) == 0 do return
	if s.param_edit_active do reset_edit_state(s, true)
	removed := 0
	single_title := ""
	for i := len(s.selection) - 1; i >= 0; i -= 1 {
		node_id := s.selection[i]
		node := shapenodes.graph_get_node(&s.graph, node_id)
		if node != nil {
			if removed == 0 do single_title = node_title_of(s, node_id)
			shapenodes.graph_remove_node(&s.graph, node_id)
			removed += 1
		}
	}
	selection_clear(s)
	set_selected_edge(s, "")
	reset_edit_state(s, false)
	if removed == 0 {
		set_status(s, "Nothing was deleted.", true)
		return
	}
	run_engine(s)
	commit_history(s)
	if removed == 1 {
		announce(s, fmt.tprintf("Deleted %s.", single_title))
	} else {
		announce(s, fmt.tprintf("Deleted %d nodes.", removed))
	}
	s.needs_present = true
}

// ---------------------------------------------------------------------------
// Wire connection and selection helpers.

connect_wire :: proc(s: ^State, from_node, from_port, to_node, to_port: string) {
	err: shapenodes.Error
	_, ok := shapenodes.graph_connect(&s.graph, from_node, from_port, to_node, to_port, &err)
	if !ok {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not connect those ports."), true)
		s.needs_present = true
		return
	}
	from_title := node_title_of(s, from_node)
	to_title := node_title_of(s, to_node)
	run_engine(s)
	commit_history(s)
	announce(s, fmt.tprintf("Connected %s to %s.", from_title, to_title))
	s.needs_present = true
}

select_node_by_id :: proc(s: ^State, id: string, additive := false) {
	if shapenodes.graph_get_node(&s.graph, id) == nil do return
	if additive {
		if selection_has(s, id) {
			selection_remove(s, id)
		} else {
			selection_add(s, id)
		}
	} else {
		selection_clear(s)
		selection_add(s, id)
	}
	if len(s.selection) == 0 {
		// keep selected edge cleared below
	}
	reset_edit_state(s, true)
	s.needs_present = true
}

select_edge_by_id :: proc(s: ^State, edge_id: string) {
	selection_clear(s)
	set_selected_edge(s, edge_id)
	reset_edit_state(s, true)
	s.needs_present = true
}

clear_selection :: proc(s: ^State) {
	if len(s.selection) == 0 && s.selected_edge == "" {
		// still clear editing state
		reset_edit_state(s, true)
		return
	}
	selection_clear(s)
	set_selected_edge(s, "")
	reset_edit_state(s, true)
	s.needs_present = true
}

// ---------------------------------------------------------------------------
// Param edits.

set_param_number_action :: proc(s: ^State, node_id, name: string, value: f64) {
	err: shapenodes.Error
	if !shapenodes.graph_set_param_number(&s.graph, node_id, name, value, &err) {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not change that setting."), true)
		return
	}
	mark_live_graph_change(s)
	run_engine(s)
}

set_param_text_action :: proc(s: ^State, node_id, name, text: string) {
	err: shapenodes.Error
	if !shapenodes.graph_set_param_text(&s.graph, node_id, name, text, &err) {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not change that setting."), true)
		return
	}
	mark_live_graph_change(s)
	run_engine(s)
}

// The Random buttons: another formula, or another seed. Each is one undo step.
random_formula_action :: proc(s: ^State, node_id, name: string) {
	set_param_text_action(s, node_id, name, shapenodes.random_formula(rand.uint64(), context.temp_allocator))
	random_done(s)
}

random_seed_action :: proc(s: ^State, node_id, name: string) {
	set_input_action(s, node_id, name, shapenodes.value_number(f64(rand.int_max(10000))))
	random_done(s)
}

@(private = "file")
random_done :: proc(s: ^State) {
	if s.param_edit_active do reset_edit_state(s, false)
	commit_history(s)
	s.param_edit_active = false
}

set_input_action :: proc(s: ^State, node_id, name: string, value: shapenodes.Value) {
	err: shapenodes.Error
	if !shapenodes.graph_set_input(&s.graph, node_id, name, value, &err) {
		set_status(s, message_or(shapenodes.err_text(&err), "Could not change that input."), true)
		return
	}
	mark_live_graph_change(s)
	run_engine(s)
}

// ---------------------------------------------------------------------------
// View helpers.

view_center_world :: proc(s: ^State) -> (x, y: f64) {
	return screen_to_world(s, f32(CANVAS_X) + f32(CANVAS_W) / 2, f32(CANVAS_Y) + f32(CANVAS_H) / 2)
}

world_to_screen :: proc(s: ^State, wx, wy: f64) -> (x, y: f32) {
	return f32(CANVAS_X) + f32(s.pan_x + wx * s.zoom), f32(CANVAS_Y) + f32(s.pan_y + wy * s.zoom)
}

screen_to_world :: proc(s: ^State, sx, sy: f32) -> (x, y: f64) {
	return (f64(sx - CANVAS_X) - s.pan_x) / s.zoom, (f64(sy - CANVAS_Y) - s.pan_y) / s.zoom
}

set_zoom_around :: proc(s: ^State, next_zoom: f64, sx, sy: f32) {
	z := clamp(next_zoom, MIN_ZOOM, MAX_ZOOM)
	if z == s.zoom do return
	wx, wy := screen_to_world(s, sx, sy)
	s.zoom = z
	s.pan_x = f64(sx - CANVAS_X) - wx * z
	s.pan_y = f64(sy - CANVAS_Y) - wy * z
	s.needs_present = true
}

reset_view :: proc(s: ^State) {
	s.zoom = 1
	s.pan_x = 0
	s.pan_y = 0
	s.needs_present = true
}

fit_to_content :: proc(s: ^State, padding := 36.0) {
	scene := build_scene(s)
	if len(scene.nodes) == 0 {
		s.zoom = 1
		s.pan_x = 0
		s.pan_y = 0
		s.needs_present = true
		return
	}
	min_x, min_y := f64(1e30), f64(1e30)
	max_x, max_y := f64(-1e30), f64(-1e30)
	for lay in scene.nodes {
		if lay.x < min_x do min_x = lay.x
		if lay.y < min_y do min_y = lay.y
		if lay.x + lay.w > max_x do max_x = lay.x + lay.w
		if lay.y + lay.h > max_y do max_y = lay.y + lay.h
	}
	content_w := max(1.0, max_x - min_x)
	content_h := max(1.0, max_y - min_y)
	avail_w := max(1.0, f64(CANVAS_W) - padding * 2)
	avail_h := max(1.0, f64(CANVAS_H) - padding * 2)
	z := min(1.0, avail_w / content_w, avail_h / content_h)
	z = clamp(z, MIN_ZOOM, MAX_ZOOM)
	s.zoom = z
	s.pan_x = (f64(CANVAS_W) - content_w * z) / 2 - min_x * z
	s.pan_y = (f64(CANVAS_H) - content_h * z) / 2 - min_y * z
	s.needs_present = true
}

// ---------------------------------------------------------------------------
// Live play toggle.

toggle_play :: proc(s: ^State) {
	s.playing = !s.playing
	s.has_last_live = false
	s.live_acc = 0
	if s.playing {
		if has_time_dependent_node(s) {
			announce(s, "Live time is running.")
		} else {
			announce(s, "Live time is on. Add a Time node or another time-dependent node to see it move.")
		}
	} else {
		announce(s, fmt.tprintf("Live time is paused at %.2f seconds.", s.time))
	}
	s.needs_present = true
}

describe_value_plain :: proc(v: shapenodes.Value) -> string {
	switch v.kind {
	case .None:
		return "No value yet"
	case .Number:
		return format_number(v.number)
	case .Boolean:
		return "true" if v.boolean else "false"
	case .Shape:
		return fmt.tprintf("Shape, %d points, %d faces", len(v.shape.points), len(v.shape.faces))
	case .List:   // never leaves a formula
	}
	return "No value yet"
}

// ---------------------------------------------------------------------------
// The texture all shapes wear.

// One undo step; "" takes the texture off.
set_texture_action :: proc(s: ^State, path: string) {
	if s.param_edit_active do reset_edit_state(s, true)
	shapenodes.graph_set_texture(&s.graph, path)
	commit_history(s)
	announce(s, fmt.tprintf("The shapes wear %s.", base_name(path)) if path != "" else "The shapes have no texture.")
}

// Reads the graph's picture when it is another one, and again when its file has changed: that is
// looked at once a second.
follow_texture :: proc(s: ^State) {
	if !texture_moved(s) do return
	path := s.graph.texture
	same := path == s.texture_path
	s.texture_checked = clock.tick_now()
	info: os.File_Info
	if path != "" do info, _ = os.stat(path, context.temp_allocator)
	if !same {
		delete(s.texture_path)
		s.texture_path = strings.clone(path)
	}
	s.texture_time, s.texture_size = info.modification_time, info.size
	shapenodes.texture_destroy(&s.texture)
	s.texture_number += 1
	was_missing := s.texture_missing
	s.texture_missing = false
	if path != "" {
		tex, ok := shapenodes.texture_load(path)
		s.texture, s.texture_missing = tex, !ok
	}
	if s.texture_missing do set_status(s, texture_problem(s), true)
	else if was_missing && same do set_status(s, fmt.tprintf("The shapes wear %s.", base_name(path)))
	s.needs_present = true
}

// Whether the graph's picture is another one than was read, or its file has changed since.
texture_moved :: proc(s: ^State) -> bool {
	path := s.graph.texture
	if path != s.texture_path do return true
	if path == "" || clock.tick_since(s.texture_checked) < clock.Second do return false
	s.texture_checked = clock.tick_now()
	info, _ := os.stat(path, context.temp_allocator)
	return info.modification_time != s.texture_time || info.size != s.texture_size
}

texture_problem :: proc(s: ^State) -> string {
	return fmt.tprintf("The picture %s is missing or can't be read.", base_name(s.texture_path))
}

// The time at which the graph's shape is taken for the scene.
set_moment_action :: proc(s: ^State, moment: f64) {
	next := clamp(moment, 0, shapenodes.MOMENT_LIMIT)
	if next == s.graph.moment do return
	s.graph.moment = next
	s.finished_stale = true
	mark_live_graph_change(s)
}

// ---------------------------------------------------------------------------
// Save shape action.

// The selected node's current shape value, if exactly one node is selected and it yields a shape.
selected_shape :: proc(s: ^State) -> (shape: shapenodes.Shape, node_id: string, ok: bool) {
	id := selection_single(s)
	if id == "" do return {}, "", false
	if shapenodes.graph_get_node(&s.graph, id) == nil do return {}, "", false
	if shapenodes.engine_error(&s.engine, id) != "" do return {}, "", false
	value, has_value := shapenodes.engine_value(&s.engine, id)
	if !has_value || value.kind != .Shape do return {}, "", false
	return value.shape, id, true
}

can_save_selected_shape :: proc(s: ^State) -> bool {
	_, _, ok := selected_shape(s)
	return ok
}

// Request the native save dialog for the selected node's shape. Does not touch graph/history/dirty.
save_shape_action :: proc(s: ^State) -> bool {
	_, id, ok := selected_shape(s)
	if !ok {
		set_status(s, "Select a node that gives a shape to save.", true)
		return false
	}
	if s.dialog_pending || s.native_pending do return false
	clear_save_shape_node(s)
	s.save_shape_node = strings.clone(id)
	request_dialog(s, .Save_Shape, DEFAULT_SHAPE_SAVE_NAME)
	if !s.dialog_pending {
		clear_save_shape_node(s)
		return false
	}
	s.needs_present = true
	return true
}
