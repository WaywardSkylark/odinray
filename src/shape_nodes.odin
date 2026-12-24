// SPDX-License-Identifier: GPL-2.0-or-later
// The Shape nodes window beside OdinRay's own: opened from the top row and the right-click menus, drawn by
// the main loop. A model made there keeps its graph (a recipe, see scene/recipe.odin), so it can be
// opened again and changed until the model is edited by hand.
package main

import "core:fmt"
import "core:strings"
import "core:time"
import "src:platform"
import "src:scene"
import "src:shapenodes"
import shapewindow "src:shapenodes/window"
import "src:sound"
import "src:ui"

Shape_Window :: struct {
	open:         bool,
	win:          platform.Window,
	state:        ^shapewindow.State,
	fb:           []u32,
	input, last:  platform.Input,
	settle:       int,          // frames still to draw: a change made while drawing shows in the next one
	look:         int,
	began:        time.Tick,
	sent:         shapewindow.Dialog_Kind,
	at:           scene.Node_ID,   // the thing the open graph belongs to, 0 for none
	next:         scene.Node_ID,   // the one of the graph that waits for an answer about unsaved changes
	number:       u64,             // the open graph
	quitting:     bool,            // OdinRay was asked to close, and this window has a question first
	quit_main:    bool,            // it was answered: OdinRay goes on closing
}
nodes: Shape_Window

nodes_show :: proc() -> bool {
	if nodes.open {
		platform.raise(&nodes.win)
		return true
	}
	win, ok := platform.open(shapewindow.TITLE, shapewindow.WINDOW_W, shapewindow.WINDOW_H, shapewindow.WINDOW_W, shapewindow.WINDOW_H)
	if !ok {
		edit_message = "could not open the Shape nodes window"
		return false
	}
	nodes_begin()
	nodes.win = win
	return true
}

// Everything but the window, which is all a test needs.
nodes_begin :: proc() {
	nodes = {open = true, state = new(shapewindow.State), settle = 3, began = time.tick_now(), look = ui.current_palette()}
	nodes.state^ = shapewindow.state_init()
	nodes.fb = make([]u32, shapewindow.WINDOW_W * shapewindow.WINDOW_H)
	nodes.number = shapewindow.graph_number(nodes.state)
}

nodes_close :: proc() {
	if !nodes.open do return
	shapewindow.state_destroy(nodes.state)
	free(nodes.state)
	delete(nodes.fb)
	platform.close(&nodes.win)
	nodes = {quit_main = nodes.quitting}
}

// The model a thing was made into by a graph, while it is still just that; nil for anything else.
nodes_model :: proc(s: ^scene.Scene, id: scene.Node_ID) -> ^scene.Mesh {
	n := scene.find_node(s, id)
	if n == nil || n.hidden do return nil
	ref, is_mesh := mesh_ref_of(n)
	if !is_mesh do return nil
	m := scene.find_mesh(s, ref.mesh)
	return m if m != nil && m.recipe.kind == .Nodes && scene.recipe_live(m) else nil
}

// Tell the window which thing its graph belongs to, and whether that thing keeps it just as it is.
@(private = "file")
nodes_link :: proc(s: ^scene.Scene) {
	m := nodes_model(s, nodes.at)
	shapewindow.set_linked(nodes.state, scene.find_node(s, nodes.at).name if m != nil else "")
	shapewindow.set_kept(nodes.state, m != nil && m.recipe.text == shapewindow.graph_text(nodes.state))
}

// Whether closing the window would lose something.
nodes_unsaved :: proc(s: ^scene.Scene) -> bool {
	nodes_link(s)
	return shapewindow.unsaved(nodes.state)
}

// Closing does not wait for a file dialog: some desktops never answer one.
nodes_drop_dialog :: proc() {
	if !shapewindow.dialog_out(nodes.state) do return
	platform.dialog_forget(&nodes.win)
	shapewindow.dialog_result(nodes.state, nodes.sent, "", true, "")
	nodes.sent = .None
}

// Open the graph a thing was made with. The window is open already.
nodes_edit :: proc(s: ^scene.Scene, id: scene.Node_ID) -> (ok: bool, message: string) {
	m := nodes_model(s, id)
	if m == nil do return false, "It was edited by hand, or not made with nodes."
	nodes_link(s)
	if nodes.at == id && nodes.state.kept do return true, ""   // open already
	ok, message = shapewindow.open_graph(nodes.state, m.recipe.text, scene.find_node(s, id).name)
	if ok do nodes.next = id
	return
}

nodes_edit_shown :: proc(s: ^scene.Scene, id: scene.Node_ID) {
	if !nodes_show() do return
	if _, message := nodes_edit(s, id); message != "" do shapewindow.show_message(nodes.state, message)
}

// Add to scene: a new model where the camera looks, standing on the ground, as one undo step.
nodes_add :: proc(s: ^scene.Scene, h: ^scene.History, shape: shapenodes.Shape, name: string) -> scene.Node_ID {
	m: scene.Mesh
	append(&m.groups, strings.clone("shape"))
	scene.recipe_put(&m, {kind = .Nodes, text = strings.clone(shapewindow.graph_text(nodes.state))}, shapenodes.shape_mesh(shape))
	low := m.positions[0].y
	for p in m.positions do low = min(low, p.y)
	id := scene.add_mesh(s, m)
	return scene.add_node_with_look(s, h, name, scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id})), {s.camera.target.x, -low, s.camera.target.z}, {color = {0.78, 0.74, 0.68}, roughness = 0.6})
}

// Update object: the thing the graph belongs to gets its shape as it is now. One undo step; its
// look and place stay.
nodes_update :: proc(s: ^scene.Scene, h: ^scene.History, shape: shapenodes.Shape) -> bool {
	m := nodes_model(s, nodes.at)
	if m == nil || m.recipe.text == shapewindow.graph_text(nodes.state) do return false
	ref, _ := mesh_ref_of(scene.find_node(s, nodes.at))
	before := scene.mesh_edit_begin(s, ref.mesh)
	scene.recipe_put(m, {kind = .Nodes, text = strings.clone(shapewindow.graph_text(nodes.state))}, shapenodes.shape_mesh(shape))
	delete(m.lightmap)   // light baked for the old shape
	m.lightmap = ""
	scene.mesh_edit_commit(s, h, ref.mesh, before)
	return true
}

// One turn of the window in the main loop, like suite_frame. Returns the selection: the new thing
// when one was made.
nodes_frame :: proc(s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID, free: bool) -> (selection: scene.Node_ID, changed: bool) {
	selection = selected
	if !nodes.open do return
	st := nodes.state
	redraw := window_input_moves(nodes.input, nodes.last) || nodes.look != ui.current_palette()
	nodes.last, nodes.look = nodes.input, ui.current_palette()
	if nodes.input.quit do nodes_drop_dialog()
	if nodes_dialogs() do redraw = true
	if redraw do nodes.settle = 3
	if nodes.settle > 0 || shapewindow.needs_redraw(st) {
		nodes.settle = max(nodes.settle - 1, 0)
		nodes_link(s)
		closed := shapewindow.frame(st, nodes_input(nodes.input), nodes.fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, f32(time.duration_seconds(time.tick_since(nodes.began))))
		if nodes.win.window != nil {
			platform.present(&nodes.win, nodes.fb)
			platform.set_pointer(&nodes.win, platform.choose_pointer({
				over_panel = st.ctx.over || st.modal != .None,
				over_text  = st.ctx.over_text || st.modal_ctx.over_text,
				dragging   = st.drag_mode == .Pan || st.drag_mode == .Preview,
			}))
		}
		if closed {
			nodes_close()
			return
		}
		if nodes.quitting && !shapewindow.is_asking(st) do nodes.quitting = false   // Cancel: OdinRay stays open too
	}
	if number := shapewindow.graph_number(st); number != nodes.number {
		nodes.number, nodes.at, nodes.next = number, nodes.next, 0
		nodes.settle = max(nodes.settle, 1)   // it names its thing
	} else if nodes.next != 0 && !shapewindow.graph_waiting(st) {
		nodes.next = 0   // the question was answered with Cancel
	}
	if !free do return
	request, shape, name := shapewindow.take_shape_request(st)
	if request != .None && edit.on {
		shapewindow.show_message(st, "Leave point editing in the main window first (Tab).")
		return
	}
	switch request {
	case .None: return
	case .Add_To_Scene:
		nodes.at = nodes_add(s, h, shape, name)
		selection, changed = nodes.at, true
		shapewindow.show_message(st, fmt.tprintf("%s is in the scene, and keeps this graph.", scene.find_node(s, nodes.at).name))
		sound.play(.Add)
	case .Update_Object:
		changed = nodes_update(s, h, shape)
		if changed do shapewindow.show_message(st, fmt.tprintf("%s has this shape now.", scene.find_node(s, nodes.at).name))
		else if nodes_model(s, nodes.at) == nil do shapewindow.show_message(st, "Its object is gone or was edited by hand: use Add to scene.")
		else do shapewindow.show_message(st, "It has this shape already.")
	}
	nodes.settle = max(nodes.settle, 1)
	return
}

@(private = "file")
nodes_input :: proc(raw: platform.Input) -> shapewindow.Input {
	return {
		mouse_x = raw.mouse_x, mouse_y = raw.mouse_y,
		pressed = raw.pressed, released = raw.released, held = raw.held,
		drag_x = raw.drag_x, drag_y = raw.drag_y, wheel = raw.wheel,
		other_pressed = raw.other_pressed, other_released = raw.other_released, other_held = raw.other_held,
		undo = raw.undo, redo = raw.redo,
		open = raw.open_scene, save = raw.save_scene, save_as = raw.save_scene_as,
		quit = raw.quit, leave = raw.leave, shift = raw.shift, ctrl = raw.ctrl,
		text = raw.text, text_len = raw.text_len,
		backspace = raw.backspace, enter = raw.enter, escape = raw.escape, delete = raw.delete,
	}
}

// Start the file dialog the window asks for, and hand it the answer.
@(private = "file")
nodes_dialogs :: proc() -> (redraw: bool) {
	st, win := nodes.state, &nodes.win
	if kind, name, serial := shapewindow.dialog_request(st); kind != .None && shapewindow.dialog_request_ack(st, serial) {
		file := strings.clone_to_cstring(name, context.temp_allocator)
		started := false
		switch kind {
		case .None:
		case .Open_Document: started = platform.request_open_file("Open graph", {"json"}, win)
		case .Save_Document: started = platform.request_save_file("Save graph", file, {"json"}, win)
		case .Save_Shape:    started = platform.request_save_file("Save shape", file, {"obj"}, win)
		case .Open_Texture:  started = platform.request_open_file("Choose texture", {"png", "jpg", "jpeg", "tga", "bmp"}, win)
		}
		nodes.sent = kind if started else .None
		if !started do shapewindow.dialog_result(st, kind, "", false, "Could not open the file dialog.")
		redraw = true
	}
	_, path, cancelled, ready := platform.poll_dialog_result(win)
	if !ready do return
	if nodes.sent != .None do shapewindow.dialog_result(st, nodes.sent, path, cancelled, platform.dialog_failure(win))
	nodes.sent = .None
	return true
}
