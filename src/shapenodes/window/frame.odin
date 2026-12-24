// SPDX-License-Identifier: GPL-2.0-or-later
// Per-frame UI drawing, immediate-mode input handling, canvas interaction and modals.
package shapewindow

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strings"
import clock "core:time"
import "src:shapenodes"
import "src:ui"

pointer_from_input :: proc(input: ^Input) -> ui.Pointer {
	return ui.Pointer{
		x = int(math.floor(input.mouse_x)),
		y = int(math.floor(input.mouse_y)),
		down = input.held,
		pressed = input.pressed,
		released = input.released,
		wheel = int(math.round(input.wheel)),
		ctrl = input.ctrl,
		middle = input.other_held == 2,
		right_pressed = input.other_pressed == 3,
	}
}

text_input_from :: proc(input: ^Input) -> ui.Text_Input {
	n := clamp(input.text_len, 0, len(input.text))
	return ui.Text_Input{
		bytes     = input.text[:n],
		backspace = input.backspace,
		submit    = input.enter,
		cancel    = input.escape || input.leave,
	}
}

iround :: proc(v: f64) -> int {
	return int(math.round(v))
}

// ---------------------------------------------------------------------------
// Frame entry point.

frame :: proc(s: ^State, raw: Input, fb: []u32, w, h: int, now: f32) -> bool {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD() // the host has temp memory of its own in use
	input := raw
	s.host_changed = false
	s.needs_present = false
	s.last_frame = clock.tick_now()
	s.paint = look_paint(ui.COLORS)
	follow_texture(s)

	if input.quit {
		if s.param_edit_active do reset_edit_state(s, true) // text still being typed counts as unsaved
		if s.modal != .None || s.native_pending || s.dialog_pending {
			input.quit = false
		} else if unsaved(s) {
			input.quit = false
			s.pending_action = .Quit
			open_modal(s, .Confirm_Unsaved)
		} else {
			return true
		}
	}

	mc := &s.ctx
	mc.framebuffer = fb
	mc.w = w
	mc.h = h
	mc.time = now
	mc.over_text = false
	mc.changed = false
	s.modal_ctx.framebuffer = fb
	s.modal_ctx.w = w
	s.modal_ctx.h = h
	s.modal_ctx.time = now
	s.modal_ctx.over_text = false
	s.modal_ctx.changed = false

	mc.modal = s.modal != .None
	mc.modal_all = mc.modal
	if mc.modal && (mc.focus_id != 0 || mc.open_id != 0 || mc.number_focus) do reset_ctx_interaction(mc)

	advance_time(s, now)

	// Keyboard shortcuts and global keys while no modal blocks them.
	if s.modal == .None {
		if !typing(s) {
			esc := input.escape || input.leave
			if esc && mc.open_id != 0 {
				ui.menu_close(mc)
			} else if esc {
				if s.drag_mode == .Wire {
					cancel_wire_drag(s)
				} else if s.drag_mode == .Preview {
					clear_preview_drag(s)
					s.drag_mode = .None
				} else if s.drag_mode != .Node && s.drag_mode != .Pan {
					clear_selection(s)
				}
			}
			if input.delete && s.drag_mode != .Wire {
				delete_selection(s)
			}
			if s.drag_mode != .Node && s.drag_mode != .Pan && s.drag_mode != .Preview {
				if input.undo do do_undo(s)
				if input.redo do do_redo(s)
			}
			if input.open do request_open_action(s)
			if input.save do save_document(s, false)
			if input.save_as do save_document(s, true)
		}
		if s.modal != .None {
			mc.modal = true
			mc.modal_all = true
			reset_ctx_interaction(mc)
		}
	}

	mc.pointer = pointer_from_input(&input)
	mc.text_input = text_input_from(&input)
	defer mc.text_input = {}

	s.needs_present = false // what changed up to here is in this picture
	draw_ui(s, mc, &input, now)
	ui.overlays(mc)
	if s.modal != .None {
		draw_modal(s, &input, fb, w, h, now)
	}
	// A choice from a drop-down list is handed on when its button is next drawn.
	if mc.pending_id != 0 do s.needs_present = true
	defer s.quit_requested = false // told once: a window shown again starts afresh
	return s.quit_requested
}

// Live time goes on in steps of about 1/30 second while something in the graph uses it.
advance_time :: proc(s: ^State, now: f32) {
	if !needs_animation(s) {
		s.has_last_live = false
		s.live_acc = 0
		return
	}
	if !s.has_last_live {
		s.last_live_now = f64(now)
		s.has_last_live = true
		s.live_acc = 0
		return
	}
	s.live_acc += max(f64(now) - s.last_live_now, 0)
	s.last_live_now = f64(now)
	if s.live_acc >= LIVE_MIN_STEP {
		s.time += min(s.live_acc, LIVE_MAX_STEP)
		s.live_acc = 0
		play_engine(s)
	}
}

// Whether the picture would be another one without any input: something was changed, a hint is due,
// time plays, or the texture's file was painted on. That file is looked at once a second.
needs_redraw :: proc(s: ^State) -> bool {
	if s.host_changed || s.needs_present do return true
	c := &s.ctx if s.modal == .None else &s.modal_ctx
	if c.tooltip_rect.w > 0 && c.time - c.tooltip_start < ui.TOOLTIP_DELAY do return true
	if needs_animation(s) && clock.duration_seconds(clock.tick_since(s.last_frame)) >= LIVE_MIN_STEP do return true
	return texture_moved(s)
}

// ---------------------------------------------------------------------------
// Main layout.

draw_ui :: proc(s: ^State, c: ^ui.Context, input: ^Input, now: f32) {
	ui.fill_at(c, ui.viewport(c), 0, 0, c.w, c.h, ui.COLORS.background)
	draw_top_bar(s, c)
	draw_canvas_panel(s, c, input, now)
	draw_sidebar(s, c, input)
	draw_status_bar(s, c)
}

draw_top_bar :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	ui.draw_bevel(c, view, ui.Rect{0, 0, c.w, TOP_H}, ui.COLORS.background, true)
	ui.text_at(c, view, 8, (TOP_H - ui.GLYPH_H) / 2, TITLE, ui.COLORS.text)

	if ui.button(c, ID_NEW, TOP_NEW_RECT.x, TOP_NEW_RECT.y, TOP_NEW_RECT.w, TOP_NEW_RECT.h, "New") do request_new_action(s)
	if ui.button(c, ID_OPEN, TOP_OPEN_RECT.x, TOP_OPEN_RECT.y, TOP_OPEN_RECT.w, TOP_OPEN_RECT.h, "Open") do request_open_action(s)
	if ui.button(c, ID_SAVE, TOP_SAVE_RECT.x, TOP_SAVE_RECT.y, TOP_SAVE_RECT.w, TOP_SAVE_RECT.h, "Save") do save_document(s, false)
	if ui.button(c, ID_SAVE_AS, TOP_SAVE_AS_RECT.x, TOP_SAVE_AS_RECT.y, TOP_SAVE_AS_RECT.w, TOP_SAVE_AS_RECT.h, "Save as...") do save_document(s, true)

	can_undo := shapenodes.history_can_undo(&s.history)
	if ui.button(c, ID_UNDO, TOP_UNDO_RECT.x, TOP_UNDO_RECT.y, TOP_UNDO_RECT.w, TOP_UNDO_RECT.h, "Undo", nil, can_undo) do do_undo(s)
	can_redo := shapenodes.history_can_redo(&s.history)
	if ui.button(c, ID_REDO, TOP_REDO_RECT.x, TOP_REDO_RECT.y, TOP_REDO_RECT.w, TOP_REDO_RECT.h, "Redo", nil, can_redo) do do_redo(s)
	ui.tooltip(c, TOP_UNDO_RECT.x, TOP_UNDO_RECT.y, TOP_UNDO_RECT.w, TOP_UNDO_RECT.h, "Undo the last change (Ctrl+Z)")
	ui.tooltip(c, TOP_REDO_RECT.x, TOP_REDO_RECT.y, TOP_REDO_RECT.w, TOP_REDO_RECT.h, "Redo the change (Ctrl+Y)")

	play_label := "Pause" if s.playing else "Play"
	if ui.button(c, ID_PLAY, TOP_PLAY_RECT.x, TOP_PLAY_RECT.y, TOP_PLAY_RECT.w, TOP_PLAY_RECT.h, play_label, nil, s.uses_time) do toggle_play(s)
	ui.text_at(c, view, TOP_PLAY_RECT.x + TOP_PLAY_RECT.w + 8, TOP_PLAY_RECT.y + (TOP_PLAY_RECT.h - ui.GLYPH_H) / 2, fmt.tprintf("Time: %.2f s", s.time), ui.COLORS.text if needs_animation(s) else ui.COLORS.dim)
	ui.tooltip(c, TOP_PLAY_RECT.x, TOP_PLAY_RECT.y, TOP_PLAY_RECT.w, TOP_PLAY_RECT.h, "Pause or resume live time" if s.uses_time else "Nothing in this graph uses time")

	has_del := len(s.selection) > 0 || s.selected_edge != ""
	if ui.button(c, ID_DELETE, TOP_DELETE_RECT.x, TOP_DELETE_RECT.y, TOP_DELETE_RECT.w, TOP_DELETE_RECT.h, "Delete", nil, has_del) {
		delete_selection(s)
	}
	ui.tooltip(c, TOP_DELETE_RECT.x, TOP_DELETE_RECT.y, TOP_DELETE_RECT.w, TOP_DELETE_RECT.h, "Delete the selected node or wire")

	_, problem := finished_shape(s)
	draw_shape_request(s, c, ID_UPDATE_OBJECT, TOP_UPDATE_RECT, "Update object", .Update_Object, problem if linked_name(s) != "" else "This graph does not belong to an object yet: use Add to scene.", fmt.tprintf("Give %s this shape", linked_name(s)))
	draw_shape_request(s, c, ID_ADD_TO_SCENE, TOP_ADD_RECT, "Add to scene", .Add_To_Scene, problem, "Make a new object with this shape")
}

// The button only leaves a note for the host; greyed out, its tip says why.
draw_shape_request :: proc(s: ^State, c: ^ui.Context, id: int, r: ui.Rect, text: string, request: Shape_Request, problem, tip: string) {
	if ui.button(c, id, r.x, r.y, r.w, r.h, text, nil, problem == "") {
		if s.param_edit_active do reset_edit_state(s, true)
		s.shape_request = request
	}
	ui.tooltip(c, r.x, r.y, r.w, r.h, tip if problem == "" else problem)
}

// ---------------------------------------------------------------------------
// Canvas input and drawing.

Port_Hit :: struct {
	ok:      bool,
	node_id: string,
	port:    Port_Layout,
}

ports_compatible :: proc(from, to: shapenodes.Type) -> bool {
	if from == .Any || to == .Any do return true
	return from == to
}

hit_port :: proc(scene: ^Scene, wx, wy: f64, output: bool) -> Port_Hit {
	res: Port_Hit
	best := f64(1e30)
	for i := len(scene.nodes) - 1; i >= 0; i -= 1 {
		lay := &scene.nodes[i]
		ports := lay.outputs if output else lay.inputs
		for p in ports {
			dx := wx - p.x
			dy := wy - p.y
			d := math.hypot(dx, dy)
			if d <= PORT_HIT_RADIUS && d < best {
				best = d
				res = Port_Hit{ok = true, node_id = lay.id, port = p}
			}
		}
	}
	return res
}

hit_node :: proc(scene: ^Scene, wx, wy: f64) -> ^Node_Layout {
	for i := len(scene.nodes) - 1; i >= 0; i -= 1 {
		if node_layout_contains(&scene.nodes[i], wx, wy) do return &scene.nodes[i]
	}
	return nil
}

hit_shape_preview :: proc(scene: ^Scene, wx, wy: f64) -> ^Node_Layout {
	for i := len(scene.nodes) - 1; i >= 0; i -= 1 {
		lay := &scene.nodes[i]
		if lay.preview_kind != .Shape do continue
		if wx >= lay.preview_x && wx <= lay.preview_x + lay.preview_w &&
			wy >= lay.preview_y && wy <= lay.preview_y + lay.preview_h {
			return lay
		}
	}
	return nil
}

edge_curve :: proc(s: ^State, scene: ^Scene, edge: Edge_Layout) -> (curve: Wire_Curve, color: u32, ok: bool) {
	from := scene_find_node(scene, edge.from_node)
	to := scene_find_node(scene, edge.to_node)
	if from == nil || to == nil do return curve, 0, false
	fp := scene_find_port(from, edge.from_port, true)
	tp := scene_find_port(to, edge.to_port, false)
	if fp == nil || tp == nil do return curve, 0, false
	return wire_curve(fp.x, fp.y, tp.x, tp.y), s.paint.port[fp.type], true
}

distance_to_segment :: proc(px, py, ax, ay, bx, by: f64) -> f64 {
	abx := bx - ax
	aby := by - ay
	len_sq := abx * abx + aby * aby
	t := f64(0)
	if len_sq > 0 do t = ((px - ax) * abx + (py - ay) * aby) / len_sq
	t = clamp(t, 0.0, 1.0)
	cx := ax + abx * t
	cy := ay + aby * t
	return math.hypot(px - cx, py - cy)
}

hit_wire :: proc(s: ^State, scene: ^Scene, wx, wy: f64) -> (edge_index: int, ok: bool) {
	tolerance := 7.0 / s.zoom
	best := tolerance
	edge_index = -1
	for i := len(scene.edges) - 1; i >= 0; i -= 1 {
		curve, _, cok := edge_curve(s, scene, scene.edges[i])
		if !cok do continue
		prev_x, prev_y := point_on_curve(curve, 0)
		dist := f64(1e30)
		for step in 1 ..= 28 {
			t := f64(step) / 28.0
			cx, cy := point_on_curve(curve, t)
			d := distance_to_segment(wx, wy, prev_x, prev_y, cx, cy)
			if d < dist do dist = d
			prev_x, prev_y = cx, cy
		}
		if dist <= best {
			best = dist
			edge_index = i
			ok = true
		}
	}
	return
}

prepare_node_drag :: proc(s: ^State, wx, wy: f64, mx, my: f32) {
	clear_node_drag_starts(s)
	for id in s.selection {
		node := shapenodes.graph_get_node(&s.graph, id)
		if node == nil do continue
		append(&s.node_drag_starts, Drag_Node{id = strings.clone(id), x = node.x, y = node.y})
	}
	if len(s.node_drag_starts) == 0 do return
	s.drag_mode = .Node
	s.node_drag_start_wx = wx
	s.node_drag_start_wy = wy
	s.node_drag_start_mx = mx
	s.node_drag_start_my = my
	s.node_drag_moved = false
	s.needs_present = true
}

begin_preview_press :: proc(s: ^State, input: ^Input, id: string, now: f32) {
	// Select the node as usual without committing any graph change.
	set_selected_edge(s, "")
	if input.shift {
		if selection_has(s, id) {
			selection_remove(s, id)
			reset_edit_state(s, true)
			s.needs_present = true
			return
		}
		selection_add(s, id)
	} else if !selection_has(s, id) {
		selection_clear(s)
		selection_add(s, id)
	}
	reset_edit_state(s, true)

	now_f := f64(now)
	is_double := false
	if s.has_last_preview_press && s.last_preview_press_id == id {
		dt := now_f - s.last_preview_press_time
		dx := f64(input.mouse_x - s.last_preview_press_x)
		dy := f64(input.mouse_y - s.last_preview_press_y)
		if dt >= 0 && dt <= PREVIEW_DOUBLE_CLICK_TIME && math.hypot(dx, dy) <= PREVIEW_DOUBLE_CLICK_DIST {
			is_double = true
		}
	}
	if is_double {
		preview_view_reset(s, id)
		clear_preview_press(s)
		clear_preview_drag(s)
		s.drag_mode = .None
		s.needs_present = true
		return
	}
	set_preview_press(s, id, now_f, input.mouse_x, input.mouse_y)
	clear_preview_drag(s)
	s.drag_mode = .Preview
	s.preview_drag_id = strings.clone(id)
	s.preview_drag_last_mx = input.mouse_x
	s.preview_drag_last_my = input.mouse_y
	s.preview_drag_start_mx = input.mouse_x
	s.preview_drag_start_my = input.mouse_y
	s.preview_drag_moved = false
	s.needs_present = true
}

process_canvas_input :: proc(s: ^State, input: ^Input, c: ^ui.Context, now: f32) {
	if s.modal != .None do return
	mx := int(math.floor(input.mouse_x))
	my := int(math.floor(input.mouse_y))
	inside_canvas := ui.inside(CANVAS_RECT, mx, my)
	menu := ui.menu_held(c)
	scene := build_scene(s)

	// Middle or right button pan anywhere over the canvas.
	if (input.other_pressed == 2 || input.other_pressed == 3) && inside_canvas && !menu && s.drag_mode == .None {
		s.drag_mode = .Pan
		s.pan_left = false
		s.pan_last_mx = input.mouse_x
		s.pan_last_my = input.mouse_y
		s.needs_present = true
	}

	if s.drag_mode == .Pan {
		if s.pan_left {
			if !input.held {
				s.drag_mode = .None
			} else {
				dx := input.mouse_x - s.pan_last_mx
				dy := input.mouse_y - s.pan_last_my
				s.pan_x += f64(dx)
				s.pan_y += f64(dy)
				s.pan_last_mx = input.mouse_x
				s.pan_last_my = input.mouse_y
				if dx != 0 || dy != 0 do s.needs_present = true
			}
		} else {
			if input.other_held == 0 {
				s.drag_mode = .None
			} else {
				dx := input.mouse_x - s.pan_last_mx
				dy := input.mouse_y - s.pan_last_my
				s.pan_x += f64(dx)
				s.pan_y += f64(dy)
				s.pan_last_mx = input.mouse_x
				s.pan_last_my = input.mouse_y
				if dx != 0 || dy != 0 do s.needs_present = true
			}
		}
	} else if s.drag_mode == .Preview {
		if !input.held {
			clear_preview_drag(s)
			s.drag_mode = .None
		} else if s.preview_drag_id != "" {
			dx := input.mouse_x - s.preview_drag_last_mx
			dy := input.mouse_y - s.preview_drag_last_my
			s.preview_drag_last_mx = input.mouse_x
			s.preview_drag_last_my = input.mouse_y
			if dx != 0 || dy != 0 {
				if math.hypot(f64(dx), f64(dy)) >= 2.0 do s.preview_drag_moved = true
				yaw, pitch := preview_view_get(s, s.preview_drag_id)
				yaw += f64(dx) * PREVIEW_ROTATE_SPEED
				pitch = clamp(pitch + f64(dy) * PREVIEW_ROTATE_SPEED, PREVIEW_PITCH_MIN, PREVIEW_PITCH_MAX)
				preview_view_set(s, s.preview_drag_id, yaw, pitch)
				s.needs_present = true
			}
		}
	} else if s.drag_mode == .Node {
		wx, wy := screen_to_world(s, input.mouse_x, input.mouse_y)
		if !s.node_drag_moved {
			mdx := f64(input.mouse_x - s.node_drag_start_mx)
			mdy := f64(input.mouse_y - s.node_drag_start_my)
			if math.hypot(mdx, mdy) >= 2.0 do s.node_drag_moved = true
		}
		if s.node_drag_moved {
			dx := wx - s.node_drag_start_wx
			dy := wy - s.node_drag_start_wy
			for d in s.node_drag_starts {
				nx := math.round((d.x + dx) * 10.0) / 10.0
				ny := math.round((d.y + dy) * 10.0) / 10.0
				shapenodes.graph_set_position(&s.graph, d.id, nx, ny)
			}
			s.dirty = true
			s.needs_present = true
		}
		if !input.held {
			moved := s.node_drag_moved
			s.drag_mode = .None
			s.node_drag_moved = false
			clear_node_drag_starts(s)
			if moved {
				commit_history(s)
				run_engine(s)
			}
		}
	} else if s.drag_mode == .Wire {
		wx, wy := screen_to_world(s, input.mouse_x, input.mouse_y)
		s.wire_cur_x = wx
		s.wire_cur_y = wy
		s.needs_present = true
		if !input.held {
			hit := hit_port(&scene, wx, wy, false)
			from_node := strings.clone(s.wire_from_node)
			from_port := strings.clone(s.wire_from_port)
			hit_ok := hit.ok
			to_node := hit.node_id if hit.ok else ""
			to_port := hit.port.name if hit.ok else ""
			if hit.ok {
				to_node = strings.clone(hit.node_id)
				to_port = strings.clone(hit.port.name)
			}
			cancel_wire_drag(s)
			if hit_ok {
				connect_wire(s, from_node, from_port, to_node, to_port)
				delete(to_node)
				delete(to_port)
			}
			delete(from_node)
			delete(from_port)
			s.needs_present = true
		}
	}

	// Wheel zoom around the pointer.
	if inside_canvas && !menu && input.wheel != 0 && s.drag_mode != .Node && s.drag_mode != .Wire && s.drag_mode != .Preview {
		factor := math.pow(1.15, f64(input.wheel))
		set_zoom_around(s, s.zoom * factor, input.mouse_x, input.mouse_y)
	}

	// Left press begins a wire, node drag, edge selection, or background pan.
	if s.drag_mode == .None && !menu && input.pressed && inside_canvas {
		if c.focus_id != 0 || c.number_focus {
			ui.clear_number_focus(c)
			c.focus_id = 0
			c.text_fresh = false
		}
		if s.param_edit_active do reset_edit_state(s, true)
		wx, wy := screen_to_world(s, input.mouse_x, input.mouse_y)
		out_hit := hit_port(&scene, wx, wy, true)
		if out_hit.ok {
			s.drag_mode = .Wire
			s.wire_from_node = strings.clone(out_hit.node_id)
			s.wire_from_port = strings.clone(out_hit.port.name)
			s.wire_from_type = out_hit.port.type
			s.wire_from_x = out_hit.port.x
			s.wire_from_y = out_hit.port.y
			s.wire_cur_x = wx
			s.wire_cur_y = wy
			s.needs_present = true
		} else {
			node_lay := hit_node(&scene, wx, wy)
			preview_lay := hit_shape_preview(&scene, wx, wy)
			if node_lay != nil && preview_lay != nil && preview_lay.id == node_lay.id {
				begin_preview_press(s, input, node_lay.id, now)
			} else if node_lay != nil {
				id := strings.clone(node_lay.id)
				defer delete(id)
				if input.shift {
					if selection_has(s, id) {
						set_selected_edge(s, "")
						selection_remove(s, id)
						reset_edit_state(s, true)
						s.needs_present = true
					} else {
						set_selected_edge(s, "")
						selection_add(s, id)
						reset_edit_state(s, true)
						prepare_node_drag(s, wx, wy, input.mouse_x, input.mouse_y)
					}
				} else {
					set_selected_edge(s, "")
					if !selection_has(s, id) {
						selection_clear(s)
						selection_add(s, id)
					}
					reset_edit_state(s, true)
					prepare_node_drag(s, wx, wy, input.mouse_x, input.mouse_y)
				}
				s.needs_present = true
			} else {
				edge_idx, edge_ok := hit_wire(s, &scene, wx, wy)
				if edge_ok {
					select_edge_by_id(s, scene.edges[edge_idx].id)
				} else {
					clear_selection(s)
					s.drag_mode = .Pan
					s.pan_left = true
					s.pan_last_mx = input.mouse_x
					s.pan_last_my = input.mouse_y
					s.needs_present = true
				}
			}
		}
	}
}

draw_canvas_panel :: proc(s: ^State, c: ^ui.Context, input: ^Input, now: f32) {
	process_canvas_input(s, input, c, now)
	draw_canvas(s, c)
}

fill_circle :: proc(c: ^ui.Context, clip: ui.Rect, cx, cy, r: int, color: u32) {
	if r < 0 do return
	r2 := r * r
	for dy in -r ..= r {
		rem := r2 - dy * dy
		if rem < 0 do continue
		dx := int(math.sqrt(f64(rem)))
		ui.fill_at(c, clip, cx - dx, cy + dy, 2 * dx + 1, 1, color)
	}
}

draw_circle_outline :: proc(c: ^ui.Context, clip: ui.Rect, cx, cy, r: int, color: u32, thickness := 1) {
	if r <= 0 do return
	steps := max(32, r * 6)
	for i in 0 ..< steps {
		ang := f64(i) / f64(steps) * 2.0 * math.PI
		px := cx + iround(math.cos(ang) * f64(r))
		py := cy + iround(math.sin(ang) * f64(r))
		ui.fill_at(c, clip, px, py, thickness, thickness, color)
	}
}

draw_thick_line :: proc(c: ^ui.Context, clip: ui.Rect, x1, y1, x2, y2, thickness: int, color: u32) {
	dx := x2 - x1
	dy := y2 - y1
	steps := max(abs(dx), abs(dy))
	if steps <= 0 {
		ui.fill_at(c, clip, x1, y1, thickness, thickness, color)
		return
	}
	half := (thickness - 1) / 2 if thickness > 1 else 0
	for i in 0 ..= steps {
		t := f64(i) / f64(steps)
		px := iround(f64(x1) + f64(dx) * t)
		py := iround(f64(y1) + f64(dy) * t)
		ui.fill_at(c, clip, px - half, py - half, thickness, thickness, color)
	}
}

screen_curve :: proc(s: ^State, curve: Wire_Curve) -> Wire_Curve {
	x1, y1 := world_to_screen(s, curve.x1, curve.y1)
	c1x, c1y := world_to_screen(s, curve.c1x, curve.c1y)
	c2x, c2y := world_to_screen(s, curve.c2x, curve.c2y)
	x2, y2 := world_to_screen(s, curve.x2, curve.y2)
	return Wire_Curve{
		x1 = f64(x1), y1 = f64(y1),
		c1x = f64(c1x), c1y = f64(c1y),
		c2x = f64(c2x), c2y = f64(c2y),
		x2 = f64(x2), y2 = f64(y2),
	}
}

draw_wire_curve :: proc(c: ^ui.Context, clip: ui.Rect, screen: Wire_Curve, color: u32, thickness: int) {
	prev_x := iround(screen.x1)
	prev_y := iround(screen.y1)
	for step in 1 ..= 28 {
		t := f64(step) / 28.0
		cx, cy := point_on_curve(screen, t)
		ix, iy := iround(cx), iround(cy)
		draw_thick_line(c, clip, prev_x, prev_y, ix, iy, thickness, color)
		prev_x, prev_y = ix, iy
	}
}

draw_dashed_curve :: proc(c: ^ui.Context, clip: ui.Rect, screen: Wire_Curve, color: u32, thickness: int) {
	prev_x := iround(screen.x1)
	prev_y := iround(screen.y1)
	for step in 1 ..= 40 {
		t := f64(step) / 40.0
		cx, cy := point_on_curve(screen, t)
		ix, iy := iround(cx), iround(cy)
		if (step / 3) % 2 == 0 do draw_thick_line(c, clip, prev_x, prev_y, ix, iy, thickness, color)
		prev_x, prev_y = ix, iy
	}
}

draw_canvas :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	clip := ui.intersect(view, CANVAS_RECT)
	ui.fill_at(c, view, CANVAS_X, CANVAS_Y, CANVAS_W, CANVAS_H, s.paint.canvas)

	// Subtle dotted grid.
	step := 24.0 * s.zoom
	for step < 14.0 do step *= 2.0
	if step > 120.0 do step = 120.0
	if step > 0 {
		ox := math.mod(s.pan_x, step)
		if ox < 0 do ox += step
		oy := math.mod(s.pan_y, step)
		if oy < 0 do oy += step
		y := f64(CANVAS_Y) + oy
		for y < f64(CANVAS_Y + CANVAS_H) {
			x := f64(CANVAS_X) + ox
			for x < f64(CANVAS_X + CANVAS_W) {
				ui.fill_at(c, clip, iround(x), iround(y), 2, 2, s.paint.dot)
				x += step
			}
			y += step
		}
	}

	scene := build_scene(s)

	// Wires: unselected first, selected on top with a halo.
	for edge in scene.edges {
		if edge.id == s.selected_edge do continue
		curve, color, ok := edge_curve(s, &scene, edge)
		if !ok do continue
		draw_wire_curve(c, clip, screen_curve(s, curve), color, 2)
	}
	if s.selected_edge != "" {
		for edge in scene.edges {
			if edge.id != s.selected_edge do continue
			curve, color, ok := edge_curve(s, &scene, edge)
			if !ok do continue
			sc := screen_curve(s, curve)
			draw_wire_curve(c, clip, sc, s.paint.halo, 6)
			draw_wire_curve(c, clip, sc, color, 4)
		}
	}

	target_hit := Port_Hit{}
	if s.drag_mode == .Wire {
		target_hit = hit_port(&scene, s.wire_cur_x, s.wire_cur_y, false)
	}

	// Nodes, topmost last (scene.nodes is in order; draw in order as the browser does).
	for &lay in scene.nodes {
		sx0 := iround(f64(CANVAS_X) + s.pan_x + lay.x * s.zoom)
		sy0 := iround(f64(CANVAS_Y) + s.pan_y + lay.y * s.zoom)
		sx1 := iround(f64(CANVAS_X) + s.pan_x + (lay.x + lay.w) * s.zoom)
		sy1 := iround(f64(CANVAS_Y) + s.pan_y + (lay.y + lay.h) * s.zoom)
		sw := max(1, sx1 - sx0)
		sh := max(1, sy1 - sy0)
		node_rect := ui.Rect{sx0, sy0, sw, sh}
		if ui.intersect(clip, node_rect).w <= 0 do continue
		selected := selection_has(s, lay.id)

		// Shadow, body, bevel edge and selection border.
		look := ui.COLORS
		ui.fill_at(c, clip, sx0 + 2, sy0 + 3, sw, sh, s.paint.shadow)
		ui.draw_bevel(c, clip, node_rect, look.background, true)
		head := ui.Rect{sx0 + 2, sy0 + 2, sw - 4, min(max(iround(NODE_HEAD_H * s.zoom), 12), sh) - 2}
		ui.fill_at(c, clip, head.x, head.y, head.w, head.h, look.title)
		// A line in the colour of what it gives, as on a track.
		kind := lay.outputs[0].type if len(lay.outputs) > 0 else shapenodes.Type.Any
		ui.fill_at(c, clip, head.x, head.y + head.h - 2, head.w, 2, s.paint.port[kind])
		if selected {
			ui.draw_border(c, clip, {sx0 - 1, sy0 - 1, sw + 2, sh + 2}, look.accent)
			ui.draw_border(c, clip, {sx0 - 2, sy0 - 2, sw + 4, sh + 4}, look.accent)
		}

		// Title.
		title_clip := ui.intersect(clip, node_rect)
		title := text_fitted(lay.title, sw - 8)
		ui.text_at(c, title_clip, sx0 + (sw - ui.text_width(title)) / 2, head.y + (head.h - 2 - ui.GLYPH_H) / 2 + 1, title, look.title_text)

		// Preview box.
		px0 := iround(f64(CANVAS_X) + s.pan_x + lay.preview_x * s.zoom)
		py0 := iround(f64(CANVAS_Y) + s.pan_y + lay.preview_y * s.zoom)
		px1 := iround(f64(CANVAS_X) + s.pan_x + (lay.preview_x + lay.preview_w) * s.zoom)
		py1 := iround(f64(CANVAS_Y) + s.pan_y + (lay.preview_y + lay.preview_h) * s.zoom)
		prect := ui.Rect{px0, py0, max(1, px1 - px0), max(1, py1 - py0)}
		preview_clip := ui.intersect(clip, prect)
		preview_bg, preview_border := look.field, look.border
		if lay.preview_kind == .Error do preview_bg, preview_border = s.paint.error_bg, s.paint.error_border
		if lay.preview_kind == .Shape {
			yaw, pitch := preview_view_get(s, lay.id)
			draw_shape_preview(s, c, prect, preview_clip, lay.id, lay.value.shape, yaw, pitch, preview_bg)
			ui.draw_border(c, clip, prect, preview_border)
			for line in lay.lines {
				lx := iround(f64(CANVAS_X) + s.pan_x + line.x * s.zoom)
				ly := iround(f64(CANVAS_Y) + s.pan_y + line.y * s.zoom)
				ui.text_at(c, preview_clip, lx, ly, line.text, line.color)
			}
		} else {
			ui.fill_at(c, clip, prect.x, prect.y, prect.w, prect.h, preview_bg)
			ui.draw_border(c, clip, prect, preview_border)

			for line in lay.lines {
				lx := iround(f64(CANVAS_X) + s.pan_x + line.x * s.zoom)
				ly := iround(f64(CANVAS_Y) + s.pan_y + line.y * s.zoom)
				ui.text_at(c, preview_clip, lx, ly, line.text, line.color)
			}
		}

		// Ports and labels. An input's name goes before an output's where there is no room for both.
		inset := iround(LABEL_INSET * s.zoom)
		labels := PORT_ROW_H * s.zoom >= ui.GLYPH_H
		for p in lay.inputs {
			cx := iround(f64(CANVAS_X) + s.pan_x + p.x * s.zoom)
			cy := iround(f64(CANVAS_Y) + s.pan_y + p.y * s.zoom)
			r := max(3, iround(PORT_RADIUS * s.zoom))
			color := s.paint.port[p.type]
			alpha_dim := false
			ring := u32(0)
			ring_r := r + 4
			if s.drag_mode == .Wire {
				compatible := ports_compatible(s.wire_from_type, p.type)
				if !compatible {
					alpha_dim = true
				} else {
					ring = s.paint.good
					if target_hit.ok && target_hit.node_id == lay.id && target_hit.port.name == p.name {
						ring_r = r + 5
					}
				}
				if target_hit.ok && target_hit.node_id == lay.id && target_hit.port.name == p.name && !compatible {
					ring = s.paint.bad
					ring_r = r + 5
				}
			}
			if alpha_dim {
				// Dim the port and its label while a wire drag cannot use it.
				fill_circle(c, clip, cx, cy, r + 1, s.paint.rim)
				fill_circle(c, clip, cx, cy, r, blend(color, look.background, 0.65))
			} else {
				if ring != 0 do draw_circle_outline(c, clip, cx, cy, ring_r, ring, 2)
				fill_circle(c, clip, cx, cy, r + 1, s.paint.rim)
				fill_circle(c, clip, cx, cy, r, color)
			}
			lx := iround(f64(CANVAS_X) + s.pan_x + p.label_x * s.zoom)
			ly := cy - ui.GLYPH_H / 2
			label_color := look.dim if alpha_dim else look.text
			if labels do ui.text_at(c, title_clip, lx, ly, text_fitted(p.label, sw - 2 * inset), label_color)
		}
		for p, i in lay.outputs {
			cx := iround(f64(CANVAS_X) + s.pan_x + p.x * s.zoom)
			cy := iround(f64(CANVAS_Y) + s.pan_y + p.y * s.zoom)
			r := max(3, iround(PORT_RADIUS * s.zoom))
			color := s.paint.port[p.type]
			fill_circle(c, clip, cx, cy, r + 1, s.paint.rim)
			fill_circle(c, clip, cx, cy, r, color)
			beside := ui.text_width(lay.inputs[i].label) + ui.GLYPH_W if i < len(lay.inputs) else 0
			lx := iround(f64(CANVAS_X) + s.pan_x + p.label_x * s.zoom) - ui.text_width(p.label)
			ly := cy - ui.GLYPH_H / 2
			if labels && ui.text_width(p.label) + beside <= sw - 2 * inset do ui.text_at(c, title_clip, lx, ly, p.label, look.text)
		}
	}

	// Temporary wire during a drag.
	if s.drag_mode == .Wire && s.wire_from_node != "" {
		tx, ty := s.wire_cur_x, s.wire_cur_y
		target := target_hit
		if target_hit.ok {
			tx = target_hit.port.x
			ty = target_hit.port.y
		}
		curve := wire_curve(s.wire_from_x, s.wire_from_y, tx, ty)
		color := s.paint.port[s.wire_from_type]
		draw_dashed_curve(c, clip, screen_curve(s, curve), color, 2)

		fx, fy := world_to_screen(s, s.wire_from_x, s.wire_from_y)
		fill_circle(c, clip, iround(f64(fx)), iround(f64(fy)), 4, color)
		ex, ey := world_to_screen(s, tx, ty)
		end_color := color
		if target_hit.ok {
			if ports_compatible(s.wire_from_type, target_hit.port.type) {
				end_color = s.paint.good
			} else {
				end_color = s.paint.bad
			}
		}
		fill_circle(c, clip, iround(f64(ex)), iround(f64(ey)), 4 if target_hit.ok else 3, end_color)
	}

	ui.draw_border(c, view, CANVAS_RECT, ui.COLORS.border)
}

// ---------------------------------------------------------------------------
// Sidebar: search, settings, legend.

query_matches :: proc(entry: ^shapenodes.Node_Type, query: string) -> bool {
	i := 0
	for i < len(query) {
		for i < len(query) && (query[i] == ' ' || query[i] == '\t' || query[i] == '\n' || query[i] == '\r') do i += 1
		if i >= len(query) do break
		start := i
		for i < len(query) && query[i] != ' ' && query[i] != '\t' && query[i] != '\n' && query[i] != '\r' do i += 1
		token := query[start:i]
		found := contains_fold(entry.title, token) ||
			contains_fold(entry.description, token) ||
			contains_fold(entry.category, token) ||
			contains_fold(entry.kind, token)
		if !found do return false
	}
	return true
}

// How well a title answers the search: the title itself, its start, a part of it, or only its
// category or description.
Match_Rank :: enum { Title, Title_Start, Title_Part, Other }

match_rank :: proc(title, query: string) -> Match_Rank {
	switch {
	case len(query) <= len(title) && contains_fold(title[:len(query)], query):
		return .Title if len(query) == len(title) else .Title_Start
	case contains_fold(title, query):
		return .Title_Part
	}
	return .Other
}

// The node kinds that match, best first; in list order when they match equally well.
filter_node_types :: proc(query: string, allocator := context.temp_allocator) -> []int {
	out := make([dynamic]int, 0, len(shapenodes.NODE_TYPES), allocator)
	text := strings.trim_space(query)
	for rank in Match_Rank {
		for &entry, i in shapenodes.NODE_TYPES {
			if match_rank(entry.title, text) == rank && query_matches(&entry, text) do append(&out, i)
		}
	}
	return out[:]
}

draw_sidebar :: proc(s: ^State, c: ^ui.Context, input: ^Input) {
	draw_search_panel(s, c, input)
	draw_settings_panel(s, c, input)
	draw_legend_panel(s, c)
}

draw_search_panel :: proc(s: ^State, c: ^ui.Context, input: ^Input) {
	ui.panel(c, RIGHT_X, SEARCH_PANEL_Y, RIGHT_W, SEARCH_PANEL_H, "Add a node")
	prev_buf: [SEARCH_CAP]u8
	prev_len := copy_text(prev_buf[:], buf_string(s.search_buf[:], s.search_len))
	prev_query := string(prev_buf[:prev_len])
	committed := ui.text_field(c, ID_SEARCH, SEARCH_FIELD_X, SEARCH_FIELD_Y, SEARCH_FIELD_W, SEARCH_FIELD_H, s.search_buf[:], &s.search_len)
	if s.search_len == 0 && c.focus_id != ID_SEARCH {
		ui.text_at(c, SEARCH_FIELD_RECT, SEARCH_FIELD_X + 4, SEARCH_FIELD_Y + (SEARCH_FIELD_H - ui.GLYPH_H) / 2, "Add a node...", ui.COLORS.dim)
	}
	query := string(s.search_buf[:clamp(s.search_len, 0, SEARCH_CAP)])
	if query != prev_query {
		s.search_scroll = 0
		s.needs_present = true
	}
	matches := filter_node_types(query)
	visible := search_visible_rows()
	max_scroll := search_max_scroll(len(matches))
	s.search_scroll = clamp(s.search_scroll, 0, max_scroll)

	ui.draw_bevel(c, ui.viewport(c), SEARCH_LIST_RECT, ui.COLORS.field, false)
	list_clip := ui.Rect{SEARCH_LIST_RECT.x + 2, SEARCH_LIST_RECT.y + 2, SEARCH_LIST_RECT.w - 4, SEARCH_LIST_RECT.h - 4}
	view := ui.viewport(c)
	clip := ui.intersect(view, list_clip)
	if len(matches) == 0 {
		ui.text_at(c, clip, list_clip.x + 4, list_clip.y + (list_clip.h - ui.GLYPH_H) / 2, "No node matches that search.", ui.COLORS.dim)
		return
	}

	// Wheel over the list, and scrollbar track/thumb interaction. Open menus and modals block both.
	blocked := ui.menu_held(c)
	if !blocked && ui.inside(SEARCH_LIST_RECT, c.pointer.x, c.pointer.y) && c.pointer.wheel != 0 {
		next := clamp(s.search_scroll - c.pointer.wheel, 0, max_scroll)
		if next != s.search_scroll {
			s.search_scroll = next
			s.needs_present = true
			c.changed = true
		}
	}
	if max_scroll > 0 {
		track := search_scrollbar_track_rect()
		thumb := search_scrollbar_thumb_rect(s, len(matches))
		if c.active != ID_SEARCH_SCROLLBAR do s.search_scroll_drag_offset = 0
		if !blocked && c.pointer.pressed {
			if ui.inside(thumb, c.pointer.x, c.pointer.y) {
				c.active = ID_SEARCH_SCROLLBAR
				c.changed = true
				s.search_scroll_drag_offset = c.pointer.y - thumb.y
			} else if ui.inside(track, c.pointer.x, c.pointer.y) {
				travel := track.h - thumb.h
				target_y := c.pointer.y - thumb.h / 2
				if travel > 0 do target_y = clamp(target_y, track.y, track.y + travel)
				else do target_y = track.y
				s.search_scroll_drag_offset = c.pointer.y - target_y
				if travel > 0 {
					ratio := f64(target_y - track.y) / f64(travel)
					next := clamp(int(math.round(ratio * f64(max_scroll))), 0, max_scroll)
					if next != s.search_scroll {
						s.search_scroll = next
						s.needs_present = true
					}
				}
				c.active = ID_SEARCH_SCROLLBAR
				c.changed = true
			}
		}
		if !blocked && c.active == ID_SEARCH_SCROLLBAR && c.pointer.down {
			travel := track.h - thumb.h
			if travel > 0 {
				target_y := clamp(c.pointer.y - s.search_scroll_drag_offset, track.y, track.y + travel)
				ratio := f64(target_y - track.y) / f64(travel)
				next := clamp(int(math.round(ratio * f64(max_scroll))), 0, max_scroll)
				if next != s.search_scroll {
					s.search_scroll = next
					s.needs_present = true
					c.changed = true
				}
			}
		}
		if c.active == ID_SEARCH_SCROLLBAR && c.pointer.released {
			c.active = 0
			s.search_scroll_drag_offset = 0
			c.changed = true
		}
	} else if c.active == ID_SEARCH_SCROLLBAR {
		c.active = 0
		s.search_scroll_drag_offset = 0
	}
	s.search_scroll = clamp(s.search_scroll, 0, max_scroll)

	added := false
	if committed && len(matches) > 0 {
		idx := clamp(s.search_scroll, 0, len(matches) - 1)
		entry := &shapenodes.NODE_TYPES[matches[idx]]
		add_node(s, entry.kind)
		added = true
		s.search_scroll = 0
	}

	visible_count := min(visible, max(0, len(matches) - s.search_scroll))
	for row in 0 ..< visible_count {
		match_index := s.search_scroll + row
		entry := &shapenodes.NODE_TYPES[matches[match_index]]
		rr := search_row_rect(row)
		rclip := ui.intersect(clip, rr)
		if rclip.w <= 0 || rclip.h <= 0 do continue
		hover := ui.inside(rclip, c.pointer.x, c.pointer.y) && !ui.menu_held(c)
		if hover do ui.fill_at(c, rclip, rclip.x, rclip.y, rclip.w, rclip.h, ui.COLORS.hover)
		title := entry.title if entry.title != "" else entry.kind
		ui.text_at(c, rclip, rr.x + 4, rr.y + 3, title, ui.COLORS.text)
		if entry.category != "" {
			cw := ui.text_width(entry.category)
			ui.text_at(c, rclip, rr.x + rr.w - 4 - cw, rr.y + 3, entry.category, ui.COLORS.dim)
		}
		desc := entry.description
		ui.text_at(c, rclip, rr.x + 4, rr.y + 15, desc, ui.COLORS.dim)
		if !added && c.pointer.pressed && !ui.pointer_held(c) && ui.inside(rclip, c.pointer.x, c.pointer.y) {
			add_node(s, entry.kind)
			added = true
			s.search_scroll = 0
			break
		}
	}

	if max_scroll > 0 {
		track := search_scrollbar_track_rect()
		thumb := search_scrollbar_thumb_rect(s, len(matches))
		ui.fill_at(c, view, track.x, track.y, track.w, track.h, ui.COLORS.background)
		active := c.active == ID_SEARCH_SCROLLBAR
		hover := !blocked && ui.inside(thumb, c.pointer.x, c.pointer.y)
		ui.draw_bevel(c, view, thumb, ui.COLORS.hover if active || hover else ui.COLORS.button, true)
	}
}

// A multi-line text field for formula and text parameters. It wraps the text at the box width,
// shows the caret at the end, scrolls its wrapped lines to keep the end visible, and has the same
// focus, typing, backspace, Enter/Escape and first-key-replaces behaviour as ui.text_field.
settings_multiline_field :: proc(
	s: ^State, c: ^ui.Context, field_id, x, y, w, h: int, clip: ^ui.Rect,
	buf: []u8, length: ^int,
) {
	r := ui.intersect(ui.clip_rect(c, clip), {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	blocked := ui.menu_held(c)
	hit := !ui.pointer_held(c) && ui.inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over, c.over_text = true, true
	if !blocked && c.pointer.pressed {
		if hit {
			if c.focus_id != field_id {
				c.focus_id = field_id
				c.text_fresh = true
				s.edit_start_len = min(length^, len(s.edit_start_buf))
				for i in 0 ..< s.edit_start_len do s.edit_start_buf[i] = buf[i]
			}
		} else if c.focus_id == field_id {
			c.focus_id = 0
		}
	}
	if !blocked && c.focus_id == field_id {
		if c.text_input.cancel {
			for i in 0 ..< s.edit_start_len do buf[i] = s.edit_start_buf[i]
			length^ = s.edit_start_len
			c.focus_id = 0
			c.changed = true
		} else if c.text_input.submit {
			c.focus_id = 0
			c.changed = true
		} else {
			if c.text_input.backspace && length^ > 0 {
				length^ = 0 if c.text_fresh else length^ - 1
				c.text_fresh = false
				c.changed = true
			}
			for b in c.text_input.bytes {
				if b < 32 || b >= 127 do continue
				if c.text_fresh do length^ = 0
				c.text_fresh = false
				if length^ < len(buf) {
					buf[length^] = b
					length^ += 1
					c.changed = true
				}
			}
		}
	}

	editing := c.focus_id == field_id
	ui.draw_bevel(c, r, r, ui.COLORS.editing if editing else ui.COLORS.field, !editing)
	if editing do ui.draw_border(c, r, r, ui.COLORS.accent)
	text := string(buf[:clamp(length^, 0, len(buf))])
	cols := max(1, (w - 2 * TEXT_PARAM_BOX_PAD_X) / ui.GLYPH_W)
	lines := wrap_text(text, cols, 1000)
	visible := max(1, (h - 2 * TEXT_PARAM_BOX_PAD_Y) / TEXT_PARAM_LINE_H)
	first := max(0, len(lines) - visible)
	inner := ui.intersect(ui.clip_rect(c, clip), ui.Rect{r.x + 2, r.y + 2, r.w - 4, r.h - 4})
	for line, i in lines[first:] {
		ly := r.y + TEXT_PARAM_BOX_PAD_Y + i * TEXT_PARAM_LINE_H
		ui.text_at(c, inner, r.x + TEXT_PARAM_BOX_PAD_X, ly, line, ui.COLORS.text)
	}
	if editing {
		caret_col := 0
		if len(lines) > 0 do caret_col = len(lines[len(lines) - 1])
		caret_col = min(caret_col, cols)
		caret_line := len(lines) - 1 - first
		if caret_line < 0 do caret_line = 0
		cx := r.x + TEXT_PARAM_BOX_PAD_X + caret_col * ui.GLYPH_W
		cy := r.y + TEXT_PARAM_BOX_PAD_Y + caret_line * TEXT_PARAM_LINE_H
		ui.fill_at(c, r, cx, cy, 1, ui.GLYPH_H, ui.COLORS.accent)
	}
}

settings_text_param :: proc(s: ^State, c: ^ui.Context, node: ^shapenodes.Node, p: shapenodes.Param_Def, field_id, x, y, w, h: int, clip: ^ui.Rect) {
	current := shapenodes.node_param_text(node, p.name)
	persistent := c.focus_id == field_id && s.edit_id == field_id && s.edit_active
	if persistent {
		settings_multiline_field(s, c, field_id, x, y, w, h, clip, s.edit_buf[:], &s.edit_len)
		text := string(s.edit_buf[:clamp(s.edit_len, 0, TEXT_PARAM_CAP)])
		if text != current {
			set_param_text_action(s, node.id, p.name, text)
			s.param_edit_active = true
			s.edit_changed = true
		}
		return
	}
	local: [TEXT_PARAM_CAP]u8
	local_len := copy_text(local[:], current)
	settings_multiline_field(s, c, field_id, x, y, w, h, clip, local[:], &local_len)
	if c.focus_id == field_id {
		// The field just took focus: adopt the buffer for later frames.
		if s.edit_active && s.edit_id != 0 && s.edit_id != field_id {
			if s.param_edit_active do commit_history(s)
			s.param_edit_active = false
			s.edit_active = false
		}
		s.edit_id = field_id
		s.edit_node_len = copy_text(s.edit_node_buf[:], node.id)
		s.edit_param_len = copy_text(s.edit_param_buf[:], p.name)
		s.edit_len = local_len
		if local_len > 0 do copy(s.edit_buf[:local_len], local[:local_len])
		s.edit_active = true
		s.edit_changed = false
		text := string(local[:clamp(local_len, 0, TEXT_PARAM_CAP)])
		if text != current {
			set_param_text_action(s, node.id, p.name, text)
			s.param_edit_active = true
			s.edit_changed = true
		}
	}
}

// A field for every input that works without a wire. One that has a wire says where it comes from.
draw_settings_inputs :: proc(s: ^State, c: ^ui.Context, node: ^shapenodes.Node, entry: ^shapenodes.Node_Type, top: int, clip: ^ui.Rect) {
	y := top
	for row in settings_input_rows(entry) {
		if row.count > 1 do ui.text_at(c, clip^, SETTINGS_INNER_X, y + 8, row.label, ui.COLORS.dim)
		for cell in 0 ..< row.count {
			port := entry.inputs[row.first + cell]
			id := ID_INPUT_BASE + row.first + cell
			r := settings_input_rect(row, cell, y)
			name, name_w := row.label, INPUT_NAME_W
			if row.count > 1 do name, name_w = port.label[len(port.label) - 1:], 14
			value := shapenodes.node_input_value(node, port)
			if edge, wired := shapenodes.graph_get_input_edge(&s.graph, node.id, port.name); wired {
				from := fmt.tprintf("from %s", node_title_of(s, edge.from_node))
				cell_clip := ui.intersect(clip^, r)
				ui.text_at(c, cell_clip, r.x + 4, r.y + 6, name, ui.COLORS.dim)
				ui.text_at(c, cell_clip, r.x + name_w, r.y + 6, from, ui.COLORS.text)
				ui.tooltip(c, r.x, r.y, r.w, r.h, fmt.tprintf("%s comes %s (%s)", shapenodes.port_display_name(port), from, edge.from_node), clip)
			} else if value.kind == .Boolean {
				ui.text_at(c, clip^, r.x + 4, r.y + 6, name, ui.COLORS.dim)
				on := ui.toggle(c, id, r.x + name_w, r.y, 60, r.h, "true" if value.boolean else "false", value.boolean, clip)
				if on != value.boolean {
					set_input_action(s, node.id, port.name, shapenodes.value_boolean(on))
					commit_history(s)
				}
			} else {
				per_pixel, parts := 0.05, 100.0
				if port.whole do per_pixel, parts = 0.1, 1
				if strings.has_prefix(port.name, "turn_") do per_pixel, parts = 0.5, 2   // degrees
				if port.name == "seed" {
					dice := settings_random_rect(r)
					r.w -= RANDOM_BUTTON_W + 2
					if ui.button(c, ID_RANDOM, dice.x, dice.y, dice.w, dice.h, "Random", clip) do random_seed_action(s, node.id, port.name)
					ui.tooltip(c, dice.x, dice.y, dice.w, dice.h, "Another seed, and so another value", clip)
					value = shapenodes.node_input_value(node, port)
				}
				number := number_drag(c, id, r.x, r.y, r.w, r.h, name, value.number, -NUMBER_LIMIT, NUMBER_LIMIT, per_pixel, clip, parts)
				if number != value.number {
					set_input_action(s, node.id, port.name, shapenodes.value_number(number))
					s.param_edit_active = true
				}
			}
		}
		y += PARAM_ROW_H
	}
}

slider_range :: proc(node: ^shapenodes.Node) -> (low, high, step: f64) {
	a := shapenodes.node_param_number_or(node, "min", 0)
	b := shapenodes.node_param_number_or(node, "max", 1)
	return min(a, b), max(a, b), max(shapenodes.node_param_number_or(node, "step", 0.01), 0)
}

// The graph's own settings, shown while nothing is selected.
draw_graph_settings :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	entry := shapenodes.get_node_type("slider")
	names := 0   // the longest, so that all tracks start in line
	for &node in s.graph.nodes do if node.kind == "slider" do names = max(names, len(text_fitted(node_title(&node, entry), 96)))
	count := 0
	for &node in s.graph.nodes {
		if node.kind != "slider" do continue
		if count < FRONT_SLIDERS {
			r := front_slider_rect(count)
			low, high, step := slider_range(&node)
			value := shapenodes.node_param_number(&node, "value")
			next := number_slider(c, ID_FRONT_BASE + count, r.x, r.y, r.w, r.h, fmt.tprintf("%-*s", names, text_fitted(node_title(&node, entry), 96)), value, low, high, step)
			if next != value {
				set_param_number_action(s, node.id, "value", next)
				s.param_edit_active = true
			}
		}
		count += 1
	}
	hint := "Its Slider nodes would show here." if count == 0 else "The sliders of this graph:"
	ui.label(c, SETTINGS_INNER_X, SETTINGS_PANEL_Y + 32, hint, true)
	if count > FRONT_SLIDERS do ui.label(c, SETTINGS_INNER_X, FRONT_SLIDER_Y + FRONT_SLIDERS * 22 + 4, fmt.tprintf("%d more: select them on the sheet.", count - FRONT_SLIDERS), true)

	r, n := TEXTURE_RECT, NO_TEXTURE_RECT
	if ui.button(c, ID_TEXTURE, r.x, r.y, r.w, r.h, "Texture...") do request_dialog(s, .Open_Texture)
	ui.tooltip(c, r.x, r.y, r.w, r.h, "Choose a picture that all shapes wear here (PNG, TGA or JPG)")
	if ui.button(c, ID_NO_TEXTURE, n.x, n.y, n.w, n.h, "None", nil, s.graph.texture != "") do set_texture_action(s, "")
	ui.tooltip(c, n.x, n.y, n.w, n.h, "Take the texture off")
	name := base_name(s.graph.texture) if s.graph.texture != "" else "No texture: shapes have a plain colour."
	ui.label(c, r.x, r.y + r.h + 8, ui.path_end(name, SETTINGS_INNER_W), s.graph.texture == "")
	if s.texture_missing do for line, i in wrap_text(texture_problem(s), SETTINGS_INNER_W / ui.GLYPH_W, 3) {
		ui.text_at(c, view, r.x, r.y + r.h + 20 + i * SETTINGS_DESC_LINE_H, line, s.paint.error_on_panel)
	}

	if !s.uses_time do return
	m, b := MOMENT_RECT, MOMENT_NOW_RECT
	next := number_drag(c, ID_MOMENT, m.x, m.y, m.w, m.h, "Object at", s.graph.moment, 0, shapenodes.MOMENT_LIMIT, 0.05, nil, 100)
	if next != s.graph.moment {
		set_moment_action(s, next)
		s.param_edit_active = true
	}
	ui.tooltip(c, m.x, m.y, m.w, m.h, "The object gets the shape of this second; playing does not change it")
	if ui.button(c, ID_MOMENT_NOW, b.x, b.y, b.w, b.h, "Use time shown") {
		set_moment_action(s, math.round(s.time * 100) / 100)
		s.param_edit_active = true
	}
	ui.tooltip(c, b.x, b.y, b.w, b.h, "Give the object the shape you see now")
}

draw_settings_panel :: proc(s: ^State, c: ^ui.Context, input: ^Input) {
	ui.panel(c, RIGHT_X, SETTINGS_PANEL_Y, RIGHT_W, SETTINGS_PANEL_H, "Settings")
	defer commit_finished_edit(s, input)
	view := ui.viewport(c)
	x := SETTINGS_INNER_X

	// Drop stale selected node ids first.
	for i := len(s.selection) - 1; i >= 0; i -= 1 {
		if shapenodes.graph_get_node(&s.graph, s.selection[i]) == nil {
			delete(s.selection[i])
			for j in i ..< len(s.selection) - 1 do s.selection[j] = s.selection[j + 1]
			pop(&s.selection)
		}
	}

	count := len(s.selection)
	if count == 0 {
		if s.selected_edge == "" do draw_graph_settings(s, c)
		else do ui.label(c, x, SETTINGS_PANEL_Y + 34, "A wire is selected. Press Delete to remove it.", true)
		return
	}
	if count > 1 {
		ui.label(c, x, SETTINGS_PANEL_Y + 34, fmt.tprintf("%d nodes selected.", count), false)
		if ui.button(c, ID_DELETE_NODE, DELETE_NODE_RECT.x, DELETE_NODE_RECT.y, DELETE_NODE_RECT.w, DELETE_NODE_RECT.h, "Delete nodes") {
			delete_selection(s)
		}
		return
	}
	id := s.selection[0]
	node := shapenodes.graph_get_node(&s.graph, id)
	if node == nil do return
	entry := shapenodes.get_node_type(node.kind)

	content_clip := ui.Rect{x - 2, SETTINGS_PANEL_Y + 26, SETTINGS_INNER_W + 4, DELETE_NODE_RECT.y - 4 - (SETTINGS_PANEL_Y + 26)}
	clip := ui.intersect(view, content_clip)

	title := node.kind
	if title == "" do title = "Node"
	if entry != nil {
		title = node_title(node, entry)
	}
	ui.display_text_at(c, clip, x, SETTINGS_TITLE_Y, text_fitted(title, 220), ui.COLORS.text, 1)
	if entry != nil && entry.category != "" {
		cw := ui.text_width(entry.category)
		ui.text_at(c, clip, x + SETTINGS_INNER_W - cw, SETTINGS_TITLE_Y, entry.category, ui.COLORS.dim)
	}
	desc_lines := settings_description_lines(s)
	ty := SETTINGS_DESC_Y
	for line, i in desc_lines {
		ui.text_at(c, clip, x, ty + i * SETTINGS_DESC_LINE_H, line, ui.COLORS.dim)
	}
	value_y := settings_value_y_from_lines(len(desc_lines))
	err_text := shapenodes.engine_error(&s.engine, node.id)
	if err_text != "" {
		ui.text_at(c, clip, x, value_y, "Error: ", s.paint.error_on_panel)
		ui.text_at(c, clip, x + ui.text_width("Error: "), value_y, err_text, s.paint.error_on_panel)
	} else if value, ok := shapenodes.engine_value(&s.engine, node.id); ok && value.kind != .None {
		ui.text_at(c, clip, x, value_y, "Current value: ", ui.COLORS.dim)
		ui.text_at(c, clip, x + ui.text_width("Current value: "), value_y, describe_value_plain(value), ui.COLORS.text)
	} else {
		ui.text_at(c, clip, x, value_y, "No value yet", ui.COLORS.dim)
	}

	if entry != nil {
		py := value_y + 14
		for p, i in entry.params {
			field_id := ID_PARAM_BASE + i
			row_h := settings_param_row_height(p)
			row_clip := ui.intersect(clip, ui.Rect{x, py, SETTINGS_INNER_W, row_h})
			if row_clip.w > 0 && row_clip.h > 0 {
				#partial switch p.kind {
				case .Number:
					old_value := shapenodes.node_param_number(node, p.name)
					if p.has_range {
						label := p.label if p.label != "" else p.name
						min_v := p.min
						max_v := p.max
						step := p.step
						if node.kind == "slider" && p.name == "value" do min_v, max_v, step = slider_range(node)
						if step < 0 do step = 0
						new_value := number_slider(c, field_id, x, py + 2, SETTINGS_INNER_W, 18, label, old_value, min_v, max_v, step, &clip)
						if new_value != old_value {
							set_param_number_action(s, node.id, p.name, new_value)
							s.param_edit_active = true
						}
					} else {
						label := p.label if p.label != "" else p.name
						per_pixel := p.step if p.step > 0 else 0.05
						new_value := number_drag(c, field_id, x, py + 2, SETTINGS_INNER_W, 20, label, old_value, -NUMBER_LIMIT, NUMBER_LIMIT, per_pixel, &clip, 100)
						if new_value != old_value {
							set_param_number_action(s, node.id, p.name, new_value)
							s.param_edit_active = true
						}
					}
				case .Select:
					label := p.label if p.label != "" else p.name
					ui.text_at(c, row_clip, x, py + 8, label, ui.COLORS.dim)
					current := shapenodes.node_param_text(node, p.name)
					labels := make([dynamic]string, 0, len(p.options) + 1, context.temp_allocator)
					cur_idx := -1
					for opt, oi in p.options {
						olabel := opt.label if opt.label != "" else opt.value
						append(&labels, olabel)
						if opt.value == current do cur_idx = oi
					}
					if cur_idx < 0 && current != "" {
						cur_idx = len(labels)
						append(&labels, current)
					}
					new_idx := ui.dropdown(c, field_id, PARAM_CONTROL_X, py + 2, PARAM_CONTROL_W, 20, labels[:], cur_idx, &clip)
					if new_idx != cur_idx && new_idx >= 0 && new_idx < len(labels) {
						new_value := current
						if new_idx < len(p.options) do new_value = p.options[new_idx].value
						set_param_text_action(s, node.id, p.name, new_value)
						if s.param_edit_active do reset_edit_state(s, false)
						commit_history(s)
						s.param_edit_active = false
					}
				case .Text:
					ui.text_at(c, row_clip, x, py + 8, p.label, ui.COLORS.dim)
					settings_text_param(s, c, node, p, field_id, PARAM_CONTROL_X, py + 2, PARAM_CONTROL_W, 20, &clip)
				case .Formula:
					label := p.label if p.label != "" else p.name
					ui.text_at(c, row_clip, x, py + 6, label, ui.COLORS.dim)
					dice := settings_random_rect({x, py, SETTINGS_INNER_W, TEXT_PARAM_LABEL_H})
					if ui.button(c, ID_RANDOM, dice.x, dice.y, dice.w, dice.h, "Random", &clip) do random_formula_action(s, node.id, p.name)
					ui.tooltip(c, dice.x, dice.y, dice.w, dice.h, "Make up a formula; press again for another. Undo brings yours back", &clip)
					settings_text_param(s, c, node, p, field_id, x, py + TEXT_PARAM_LABEL_H, SETTINGS_INNER_W, TEXT_PARAM_BOX_H, &clip)
				}
			}
			py += row_h
		}
		draw_settings_inputs(s, c, node, entry, py, &clip)
	}

	can_save_shape := can_save_selected_shape(s)
	if ui.button(c, ID_SAVE_SHAPE, SAVE_SHAPE_RECT.x, SAVE_SHAPE_RECT.y, SAVE_SHAPE_RECT.w, SAVE_SHAPE_RECT.h, "Save shape...", nil, can_save_shape) {
		if can_save_shape do save_shape_action(s)
	}
	ui.tooltip(c, SAVE_SHAPE_RECT.x, SAVE_SHAPE_RECT.y, SAVE_SHAPE_RECT.w, SAVE_SHAPE_RECT.h, "Save the selected shape as a Wavefront .obj file")
	if ui.button(c, ID_DELETE_NODE, DELETE_NODE_RECT.x, DELETE_NODE_RECT.y, DELETE_NODE_RECT.w, DELETE_NODE_RECT.h, "Delete node") {
		delete_selection(s)
	}

}

// An edit in progress becomes one undo step when the button or the field is let go.
commit_finished_edit :: proc(s: ^State, input: ^Input) {
	if s.edit_active && s.edit_id != 0 {
		if s.ctx.focus_id != s.edit_id {
			if s.param_edit_active do commit_history(s)
			s.param_edit_active = false
			s.edit_active = false
			s.edit_id = 0
			s.edit_changed = false
		}
	} else if s.param_edit_active {
		if !input.held && !s.ctx.number_focus {
			commit_history(s)
			s.param_edit_active = false
		}
	}
}

draw_legend_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, RIGHT_X, LEGEND_PANEL_Y, RIGHT_W, LEGEND_PANEL_H, "Wire colours")
	types := [4]shapenodes.Type{.Number, .Boolean, .Shape, .Any}
	view := ui.viewport(c)
	for t, i in types {
		y := LEGEND_PANEL_Y + 30 + i * 15
		fill_circle(c, view, RIGHT_X + 16, y + 3, 4, s.paint.port_on_panel[t])
		ui.label(c, RIGHT_X + 28, y, port_type_label(t), false)
	}
}

// ---------------------------------------------------------------------------
// Status bar.

draw_status_bar :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	r := ui.Rect{STATUS_X, STATUS_Y, STATUS_W, STATUS_H}
	ui.draw_bevel(c, view, r, ui.COLORS.field, false)
	y := STATUS_Y + (STATUS_H - ui.GLYPH_H) / 2
	right_x := STATUS_X + STATUS_W - 8

	if unsaved(s) {
		dirty_text := "Unsaved changes"
		right_x -= ui.text_width(dirty_text)
		ui.text_at(c, view, right_x, y, dirty_text, ui.COLORS.text)
		right_x -= 12
	}
	if linked_name(s) != "" {
		display := ui.path_end(fmt.tprintf("Object: %s", linked_name(s)), 180)
		right_x -= ui.text_width(display)
		ui.text_at(c, view, right_x, y, display, ui.COLORS.dim)
		right_x -= 12
	}
	if s.current_path_len > 0 {
		name := base_name(current_path_string(s))
		display := ui.path_end(name, 180)
		right_x -= ui.text_width(display)
		ui.text_at(c, view, right_x, y, display, ui.COLORS.dim)
		right_x -= 12
	}

	text := status_string(s)
	if text == "" do text = DEFAULT_HINT
	status_clip := ui.Rect{STATUS_X + 6, STATUS_Y + 4, max(right_x - (STATUS_X + 12), 40), STATUS_H - 8}
	color := ui.COLORS.text
	if s.status_is_error do color = readable(s.paint.error_text, ui.COLORS.field, READABLE)
	ui.text_at(c, status_clip, STATUS_X + 6, y, text, color)
}

// ---------------------------------------------------------------------------
// Modal dialogs.

Modal_Ui_Result :: struct {
	save_clicked:      bool,
	dont_save_clicked: bool,
	cancel_clicked:    bool,
	escape_pressed:    bool,
}

dim_framebuffer :: proc(fb: []u32, w, h: int) {
	limit := min(len(fb), w * h)
	for i in 0 ..< limit {
		px := fb[i]
		fb[i] = (px >> 1) & 0x007F7F7F
	}
}

draw_modal :: proc(s: ^State, input: ^Input, fb: []u32, w, h: int, now: f32) {
	if s.modal == .None do return
	mc := &s.modal_ctx
	mc.framebuffer = fb
	mc.w = w
	mc.h = h
	mc.time = now
	mc.pointer = pointer_from_input(input)
	mc.text_input = text_input_from(input)
	defer mc.text_input = {}
	mc.modal = false
	mc.modal_all = false
	mc.over_text = false
	mc.changed = false

	dim_framebuffer(fb, w, h)

	switch s.modal {
	case .Confirm_Unsaved:
		res := draw_unsaved_modal(mc, input)
		ui.overlays(mc)
		handle_unsaved_result(s, res)
	case .Confirm_Replace:
		answer := draw_replace_modal(s, mc, input)
		ui.overlays(mc)
		if answer != .None {
			close_modal(s)
			if answer == .Yes {
				save_chosen(s, s.replace_kind, strings.clone(buf_string(s.replace_buf[:], s.replace_len), context.temp_allocator))
			} else {
				clear_save_shape_node(s)
				s.pending_action = .None
				set_status(s, "Canceled")
			}
		}
	case .New_Graph:
		answer := draw_new_modal(mc, input)
		ui.overlays(mc)
		if answer != .None do close_modal(s)
		switch answer {
		case .None:
		case .Empty:   start_graph(s, false)
		case .Example: start_graph(s, true)
		case .Cancel:  set_status(s, "Canceled")
		}
	case .None:
	}
	if s.modal == .None {
		reset_ctx_interaction(mc)
	}
}

draw_new_modal :: proc(c: ^ui.Context, input: ^Input) -> (answer: enum { None, Empty, Example, Cancel }) {
	ui.panel(c, UNSAVED_MODAL_X, UNSAVED_MODAL_Y, UNSAVED_MODAL_W, UNSAVED_MODAL_H, "New graph")
	msg := "What do you want to start with?"
	ui.label(c, UNSAVED_MODAL_X + (UNSAVED_MODAL_W - ui.text_width(msg)) / 2, UNSAVED_MODAL_Y + 58, msg)
	e, x, n := UNSAVED_SAVE_RECT, UNSAVED_DONT_SAVE_RECT, UNSAVED_CANCEL_RECT
	if ui.button(c, ID_NEW_EMPTY, e.x, e.y, e.w, e.h, "Empty sheet") do return .Empty
	if ui.button(c, ID_NEW_EXAMPLE, x.x, x.y, x.w, x.h, "Spiral tower") do return .Example
	if ui.button(c, ID_NEW_CANCEL, n.x, n.y, n.w, n.h, "Cancel") || input.escape || input.leave do return .Cancel
	return .None
}

draw_replace_modal :: proc(s: ^State, c: ^ui.Context, input: ^Input) -> (answer: enum { None, Yes, Cancel }) {
	ui.panel(c, UNSAVED_MODAL_X, UNSAVED_MODAL_Y, UNSAVED_MODAL_W, UNSAVED_MODAL_H, "Replace file?")
	name := ui.path_end(base_name(buf_string(s.replace_buf[:], s.replace_len)), UNSAVED_MODAL_W - 40)
	for line, i in ([2]string{name, "is there already. Replace it?"}) {
		ui.label(c, UNSAVED_MODAL_X + (UNSAVED_MODAL_W - ui.text_width(line)) / 2, UNSAVED_MODAL_Y + 52 + i * 14, line)
	}
	if ui.button(c, ID_REPLACE_YES, REPLACE_YES_RECT.x, REPLACE_YES_RECT.y, REPLACE_YES_RECT.w, REPLACE_YES_RECT.h, "Replace") do return .Yes
	if ui.button(c, ID_REPLACE_CANCEL, REPLACE_CANCEL_RECT.x, REPLACE_CANCEL_RECT.y, REPLACE_CANCEL_RECT.w, REPLACE_CANCEL_RECT.h, "Cancel") || input.escape || input.leave do return .Cancel
	return .None
}

draw_unsaved_modal :: proc(c: ^ui.Context, input: ^Input) -> Modal_Ui_Result {
	res: Modal_Ui_Result
	focus_before := c.focus_id != 0
	ui.panel(c, UNSAVED_MODAL_X, UNSAVED_MODAL_Y, UNSAVED_MODAL_W, UNSAVED_MODAL_H, "Unsaved changes")
	msg := "You have unsaved changes."
	tw := ui.text_width(msg)
	mx := UNSAVED_MODAL_X + max((UNSAVED_MODAL_W - tw) / 2, 8)
	ui.label(c, mx, UNSAVED_MODAL_Y + 58, msg, false)
	if ui.button(c, ID_UNSAVED_SAVE, UNSAVED_SAVE_RECT.x, UNSAVED_SAVE_RECT.y, UNSAVED_SAVE_RECT.w, UNSAVED_SAVE_RECT.h, "Save") {
		res.save_clicked = true
	}
	if ui.button(c, ID_UNSAVED_DONT_SAVE, UNSAVED_DONT_SAVE_RECT.x, UNSAVED_DONT_SAVE_RECT.y, UNSAVED_DONT_SAVE_RECT.w, UNSAVED_DONT_SAVE_RECT.h, "Don't save") {
		res.dont_save_clicked = true
	}
	if ui.button(c, ID_UNSAVED_CANCEL, UNSAVED_CANCEL_RECT.x, UNSAVED_CANCEL_RECT.y, UNSAVED_CANCEL_RECT.w, UNSAVED_CANCEL_RECT.h, "Cancel") {
		res.cancel_clicked = true
	}
	res.escape_pressed = (input.escape || input.leave) && !focus_before
	return res
}

handle_unsaved_result :: proc(s: ^State, res: Modal_Ui_Result) {
	if res.escape_pressed || res.cancel_clicked {
		s.pending_action = .None
		set_status(s, "Canceled")
		close_modal(s)
		return
	}
	if res.save_clicked {
		// Keep the pending action alive through the save dialog.
		close_modal(s)
		save_document(s, false)
		return
	}
	if res.dont_save_clicked {
		execute_pending_after_save(s)
	}
}
