// SPDX-License-Identifier: GPL-2.0-or-later
// The Shape nodes window tied to the scene: a model keeps the graph that made it, through undo,
// saving and copying, until it is edited by hand.
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:platform"
import "src:scene"
import "src:scenefile"
import "src:shapenodes"
import shapewindow "src:shapenodes/window"

@(private = "file")
Desk :: struct {
	s:      scene.Scene,
	h:      scene.History,
	folder: string,
}

@(private = "file")
desk_begin :: proc(t: ^testing.T, d: ^Desk, name: string) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	d.folder = test_temp_path(t, name)
	_ = os.make_directory_all(d.folder)
	d.s = scene.default_scene()
	app.nodes_begin()
}

@(private = "file")
desk_end :: proc(d: ^Desk) {
	app.nodes_close()
	app.nodes.quit_main = false
	scene.history_destroy(&d.h)
	scene.destroy(&d.s)
	app.path_len, app.safe_len = 0, 0
	_ = os.remove_all(d.folder)
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

@(private = "file")
turn :: proc(d: ^Desk, input := platform.Input{}, free := true) -> (selected: scene.Node_ID, changed: bool) {
	app.nodes.input = input
	app.nodes.settle = 1
	return app.nodes_frame(&d.s, &d.h, 0, free)
}

@(private = "file")
press :: proc(d: ^Desk, request: shapewindow.Shape_Request) -> (scene.Node_ID, bool) {
	app.nodes.state.shape_request = request
	return turn(d)
}

// Another number in the first slider of the open graph.
@(private = "file")
change :: proc(t: ^testing.T, value: f64) {
	st := app.nodes.state
	err: shapenodes.Error
	for &n in st.graph.nodes do if n.kind == "slider" {
		testing.expect(t, shapenodes.graph_set_param_number(&st.graph, n.id, "value", value, &err), shapenodes.err_text(&err))
		break
	}
	shapewindow.run_engine(st)
	shapewindow.commit_history(st)
}

@(private = "file")
mesh_of :: proc(d: ^Desk, id: scene.Node_ID) -> ^scene.Mesh {
	ref, _ := app.mesh_ref_of(scene.find_node(&d.s, id))
	return scene.find_mesh(&d.s, ref.mesh)
}

@(private = "file")
top :: proc(m: ^scene.Mesh) -> (high: f32) {
	for p in m.positions do high = max(high, p.y)
	return
}

@(test)
shape_nodes_add_change_and_undo :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "nodes_add")
	defer desk_end(&d)
	id, changed := press(&d, .Add_To_Scene)
	testing.expect(t, changed && id != 0 && app.nodes_model(&d.s, id) != nil, "a model with its graph")
	added := d.h.at
	testing.expect(t, added > 0 && !d.h.edits[0].with_prev, "undo knows it")
	for i in 1 ..< added do testing.expect(t, d.h.edits[i].with_prev, "as one step")
	turn(&d)
	testing.expect_value(t, shapewindow.linked_name(app.nodes.state), scene.find_node(&d.s, id).name)
	testing.expect(t, !app.nodes_unsaved(&d.s), "the scene keeps it")
	shape, _ := shapewindow.finished_shape(app.nodes.state)
	testing.expect_value(t, len(mesh_of(&d, id).faces), len(shape.faces))
	low := max(f32)
	for p in mesh_of(&d, id).positions do low = min(low, p.y + scene.find_node(&d.s, id).xform.position.y)
	testing.expect(t, abs(low) < 1e-4, "it stands on the ground")

	// Changed in the window, it is asked for with Update object; one undo step.
	before := strings.clone(mesh_of(&d, id).recipe.text, context.temp_allocator)
	_, changed = press(&d, .Update_Object)
	testing.expect(t, !changed && d.h.at == added, "nothing to change yet")
	faces := len(mesh_of(&d, id).faces)
	high := top(mesh_of(&d, id))
	change(t, 9)
	testing.expect(t, app.nodes_unsaved(&d.s), "changed since")
	_, changed = turn(&d, free = false)
	app.nodes.state.shape_request = .Update_Object
	_, changed = turn(&d, free = false)
	testing.expect(t, !changed, "not under a question in the main window")
	_, changed = turn(&d)
	testing.expect(t, changed && d.h.at == added + 1, "afterwards, as one step")
	testing.expect(t, app.nodes_model(&d.s, id) != nil && mesh_of(&d, id).recipe.text != before, "with its new graph")
	testing.expect(t, len(mesh_of(&d, id).faces) != faces || top(mesh_of(&d, id)) != high, "and another shape")
	testing.expect(t, !app.nodes_unsaved(&d.s))

	testing.expect(t, scene.undo(&d.s, &d.h))
	testing.expect_value(t, mesh_of(&d, id).recipe.text, before)
	testing.expect_value(t, len(mesh_of(&d, id).faces), faces)
	testing.expect(t, app.nodes_model(&d.s, id) != nil && app.nodes_unsaved(&d.s), "the window has what the scene let go of")

	// Edited by hand it is a plain model; undo ties it again. Deleted likewise.
	ref, _ := app.mesh_ref_of(scene.find_node(&d.s, id))
	edit := scene.mesh_edit_begin(&d.s, ref.mesh)
	m := mesh_of(&d, id)
	m.positions[0].x += 1
	m.version += 1
	scene.mesh_edit_commit(&d.s, &d.h, ref.mesh, edit)
	testing.expect(t, app.nodes_model(&d.s, id) == nil && !app.thing_action_applies(&d.s, .Nodes, id), "by hand: no graph")
	_, changed = press(&d, .Update_Object)
	testing.expect(t, !changed, "and it is not written over")
	testing.expect(t, scene.undo(&d.s, &d.h))
	testing.expect(t, app.nodes_model(&d.s, id) != nil && app.thing_action_applies(&d.s, .Nodes, id))
	scene.remove_node(&d.s, &d.h, id)
	testing.expect(t, app.nodes_model(&d.s, id) == nil)
}

@(test)
shape_nodes_stay_with_a_saved_scene :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "nodes_saved")
	defer desk_end(&d)
	change(t, 7)
	id, _ := press(&d, .Add_To_Scene)
	text := strings.clone(mesh_of(&d, id).recipe.text, context.temp_allocator)
	name := strings.clone(scene.find_node(&d.s, id).name, context.temp_allocator)
	path := fmt.tprintf("%s/tower.odinray", d.folder)
	app.path_len = copy(app.path_buf[:], path)
	buf: [512]u8
	saved, message := app.try_save(&d.s, buf[:])
	testing.expect(t, saved, message)

	again: scene.Scene
	loaded, why := scenefile.load(path, &again)
	testing.expect(t, loaded, why)
	scene.history_destroy(&d.h)
	d.h = {}
	scene.destroy(&d.s)
	d.s = again
	app.nodes_close()
	app.nodes_begin()
	id = 0
	for &n in d.s.nodes do if n.name == name do id = n.id
	m := app.nodes_model(&d.s, id)
	testing.expect(t, m != nil, "it still has its graph")
	if m == nil do return
	testing.expect_value(t, m.recipe.text, text)

	ok, trouble := app.nodes_edit(&d.s, id)
	testing.expect(t, ok, trouble)
	turn(&d)
	testing.expect_value(t, shapewindow.graph_text(app.nodes.state), text)
	testing.expect(t, app.nodes.at == id && !app.nodes_unsaved(&d.s), "open, and tied to it")
	change(t, 5)
	_, changed := press(&d, .Update_Object)
	testing.expect(t, changed && app.nodes_model(&d.s, id) != nil, "and it can be changed")
}

@(test)
shape_nodes_ask_before_they_close :: proc(t: ^testing.T) {
	d: Desk
	desk_begin(t, &d, "nodes_quit")
	defer desk_end(&d)
	id, _ := press(&d, .Add_To_Scene)
	change(t, 9)

	// OdinRay is asked to close: this window's question first; Cancel keeps both.
	click :: proc(d: ^Desk, x, y: int) {
		turn(d, {mouse_x = f32(x), mouse_y = f32(y), pressed = true, held = true})
		turn(d, {mouse_x = f32(x), mouse_y = f32(y), released = true})
	}
	no, away := shapewindow.UNSAVED_CANCEL_RECT, shapewindow.UNSAVED_DONT_SAVE_RECT
	for cancel in ([2]bool{true, false}) {
		app.nodes.quitting = true   // as suite_poll sets it
		turn(&d, {quit = true})
		testing.expect(t, app.nodes.open && shapewindow.is_asking(app.nodes.state), "it asks")
		r := no if cancel else away
		click(&d, r.x + 5, r.y + 5)
		if cancel do testing.expect(t, app.nodes.open && !app.nodes.quitting && !app.nodes.quit_main, "Cancel keeps both open")
	}
	testing.expect(t, !app.nodes.open && app.nodes.quit_main, "Don't save goes on closing OdinRay")

	// Another graph asked for while this one is changed: Cancel leaves it tied where it was.
	app.nodes_begin()
	other, _ := press(&d, .Add_To_Scene)
	change(t, 4)
	ok, _ := app.nodes_edit(&d.s, id)
	testing.expect(t, ok && app.nodes.next == id)
	turn(&d)
	click(&d, no.x + 5, no.y + 5)
	turn(&d)
	testing.expect(t, app.nodes.at == other && app.nodes.next == 0, "still the other's")
	app.nodes_edit(&d.s, id)
	turn(&d)
	click(&d, away.x + 5, away.y + 5)
	turn(&d)
	testing.expect(t, app.nodes.at == id && !app.nodes_unsaved(&d.s), "now the first one's")
	turn(&d, {quit = true})
	testing.expect(t, !app.nodes.open, "kept by the scene: no question")
}
