// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the scene and its camera: ./build.sh test
package tests

import "core:math"
import "core:strings"
import "core:testing"
import "src:maths"
import "src:scene"

@(test)
camera_looks_at_its_target :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	r := scene.camera_ray(s.camera, 0.5, 0.5, 16.0 / 9.0)
	to_target := maths.normalize(s.camera.target - r.origin)
	testing.expect(t, maths.dot(r.dir, to_target) > 0.9999, "the centre ray points at the camera's target")
	testing.expect(t, math.abs(maths.length(s.camera.target - r.origin) - s.camera.distance) < 1e-4,
		"the eye is `distance` away from the target")
}

@(test)
every_edit_bumps_the_counter :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	before := s.edit_count
	scene.orbit(&s, 0.1, 0, 1)
	testing.expect(t, s.edit_count == before + 1, "orbiting counts as an edit")
}

@(test)
undo_and_redo_restore_a_moved_node :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	ball := scene.Node_ID(2)
	was := scene.node_values(scene.find_node(&s, ball))
	moved := was
	moved.xform.position = {3, 1, -2}
	count := s.edit_count
	testing.expect(t, scene.set_node(&s, &h, ball, moved), "a node can be changed")
	testing.expect(t, s.edit_count == count + 1, "a change is an edit")
	testing.expect(t, scene.undo(&s, &h) && scene.same_values(scene.node_values(scene.find_node(&s, ball)), was), "undo puts it back")
	testing.expect(t, scene.redo(&s, &h) && scene.same_values(scene.node_values(scene.find_node(&s, ball)), moved), "redo moves it again")
	testing.expect(t, !scene.redo(&s, &h), "there is nothing more to redo")
	testing.expect(t, !scene.set_node(&s, &h, scene.Node_ID(99), moved), "a missing node is refused")
}

@(test)
a_drag_is_one_undo_step_and_a_new_edit_drops_the_redo :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	ball := scene.Node_ID(2)
	was := scene.node_values(scene.find_node(&s, ball))
	v := was
	for i in 1 ..= 5 {
		v.xform.position.x = f32(i)
		scene.set_node(&s, &h, ball, v, dragging = i > 1)
	}
	testing.expect(t, len(h.edits) == 1, "five moves in one drag are one step")
	scene.undo(&s, &h)
	testing.expect(t, scene.same_values(scene.node_values(scene.find_node(&s, ball)), was), "undoing the drag goes back to the start")
	v.hidden = true
	scene.set_node(&s, &h, ball, v)
	testing.expect(t, len(h.edits) == 1 && !scene.redo(&s, &h), "a new edit replaces what was undone")
	same := s.edit_count
	scene.set_node(&s, &h, ball, v)
	testing.expect(t, s.edit_count == same && len(h.edits) == 1, "setting the same values is not an edit")
}

@(test)
a_drag_ray_lands_on_the_plane_at_the_grabbed_height :: proc(t: ^testing.T) {
	p, ok := scene.ray_at_height({{0, 5, 0}, maths.normalize(maths.Vec3{1, -1, 0})}, 1)
	testing.expect(t, ok && abs(p.x - 4) < 1e-4 && abs(p.y - 1) < 1e-4 && p.z == 0, "down and across lands 4 along")
	_, ok = scene.ray_at_height({{0, 5, 0}, {0, 1, 0}}, 1)
	testing.expect(t, !ok, "a ray going up never reaches a plane below it")
	_, ok = scene.ray_at_height({{0, 5, 0}, {1, 0, 0}}, 1)
	testing.expect(t, !ok, "a level ray never reaches it either")
}

@(test)
adding_and_removing_a_node_can_be_undone :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_node_step(&s, &h, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 1, 0}, 1)
	testing.expect(t, id == 3 && !scene.find_node(&s, id).hidden, "the new node is there")
	scene.undo(&s, &h)
	testing.expect(t, scene.find_node(&s, id).hidden, "undoing the add hides it")
	scene.redo(&s, &h)
	testing.expect(t, scene.remove_node(&s, &h, id) && scene.find_node(&s, id).hidden, "removing hides it")
	scene.undo(&s, &h)
	testing.expect(t, !scene.find_node(&s, id).hidden, "undoing the removal brings it back")
	testing.expect(t, !scene.remove_node(&s, &h, 99), "a missing node cannot be removed")
}

@(test)
saving_leaves_removed_nodes_out_and_renumbers :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	box := scene.add_node_step(&s, &h, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 1, 0}, 1)
	scene.find_node(&s, box).parent = 2
	s.nodes[1].hidden = true   // the sphere, which is the box's parent, gone on its own
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, len(kept.nodes) == 2 && len(s.nodes) == 3, "two nodes are kept and the scene itself is untouched")
	testing.expect(t, kept.nodes[1].name == "Box" && kept.nodes[1].id == 2, "the box moved up to id 2")
	testing.expect(t, kept.nodes[1].parent == 0, "its removed parent became no parent")
}

@(test)
a_material_change_can_be_undone_and_a_drag_is_one_step :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	was := s.materials[1]
	m := was
	for i in 1 ..= 4 {
		m.roughness = f32(i) * 0.1
		scene.set_material(&s, &h, 1, m, dragging = i > 1)
	}
	testing.expect(t, len(h.edits) == 1 && s.materials[1].roughness == 0.4, "four slider moves are one step")
	count := s.edit_count
	testing.expect(t, scene.undo(&s, &h) && s.materials[1] == was && s.edit_count > count, "undo restores the material and restarts the render")
	testing.expect(t, scene.redo(&s, &h) && s.materials[1] == m, "redo applies it again")
	testing.expect(t, !scene.set_material(&s, &h, 99, m), "a missing material is refused")
	// A node drag right after a material drag must not fold into it.
	v := scene.node_values(scene.find_node(&s, 2))
	v.xform.position.x = 5
	scene.set_node(&s, &h, 2, v, dragging = true)
	testing.expect(t, len(h.edits) == 2, "a node edit after a material edit is its own step")
}

@(test)
combining_two_shapes_is_one_undo_step_and_keeps_them_in_place :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 1, 0}, m)
	b := scene.add_node(&s, "B", scene.Shape(scene.Sphere{radius = 1}), {3, 1, 0}, m)
	op := scene.combine(&s, &h, a, b, .Difference, "Cut")
	testing.expect(t, op != 0, "two top-level shapes combine")
	na, nb, no := scene.find_node(&s, a), scene.find_node(&s, b), scene.find_node(&s, op)
	testing.expect(t, na.parent == op && nb.parent == op, "both are inside the boolean")
	testing.expect(t, no.xform.position + nb.xform.position == scene.Vec3{3, 1, 0}, "b is where it was")
	testing.expect(t, no.xform.position + na.xform.position == scene.Vec3{2, 1, 0}, "a is where it was")
	testing.expect(t, scene.combine(&s, &h, a, b, .Union, "Again") == 0, "shapes already inside a boolean do not combine")

	scene.undo(&s, &h)
	na, nb, no = scene.find_node(&s, a), scene.find_node(&s, b), scene.find_node(&s, op)
	testing.expect(t, na.parent == 0 && nb.parent == 0 && no.hidden, "one undo takes the whole boolean apart")
	testing.expect(t, na.xform.position == scene.Vec3{2, 1, 0} && nb.xform.position == scene.Vec3{3, 1, 0}, "and puts both back")
	scene.redo(&s, &h)
	testing.expect(t, scene.find_node(&s, a).parent == op && !scene.find_node(&s, op).hidden, "one redo rebuilds it")

	scene.remove_node(&s, &h, op)
	testing.expect(t, scene.find_node(&s, a).hidden && scene.find_node(&s, b).hidden, "removing a boolean removes its parts")
	scene.undo(&s, &h)
	testing.expect(t, !scene.find_node(&s, a).hidden && !scene.find_node(&s, b).hidden && !scene.find_node(&s, op).hidden, "one undo brings all three back")
}

@(test)
cutting_with_an_earlier_node_still_cuts_the_selected_one :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	tool := scene.add_node(&s, "Tool", scene.Shape(scene.Sphere{radius = 1}), {3, 1, 0}, m)
	body := scene.add_node(&s, "Body", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 1, 0}, m)
	op := scene.combine(&s, &h, body, tool, .Difference, "Cut")
	first: scene.Node_ID
	for n in s.nodes do if n.parent == op && !n.hidden {
		first = n.id
		break
	}
	testing.expect(t, first == body, "the selected shape is the boolean's first child, the one that is cut")
	testing.expect(t, scene.find_node(&s, tool).hidden, "the original tool is replaced by a copy after the body")
	scene.undo(&s, &h)
	testing.expect(t, !scene.find_node(&s, tool).hidden && scene.find_node(&s, tool).parent == 0 && scene.find_node(&s, body).parent == 0, "one undo puts everything back")
	n := 0
	for node in s.nodes do if !node.hidden do n += 1
	testing.expect(t, n == 2, "only the two original shapes are left showing")
}

@(test)
a_boolean_made_after_its_shapes_is_saved_before_them :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, m)
	body := scene.add_node(&s, "Body", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 1, 0}, m)
	tool := scene.add_node(&s, "Tool", scene.Shape(scene.Sphere{radius = 1}), {3, 1, 0}, m)
	scene.combine(&s, &h, body, tool, .Difference, "Cut")
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, len(kept.nodes) == 4, "nothing is lost")
	testing.expect(t, kept.nodes[1].name == "Cut" && kept.nodes[2].name == "Body" && kept.nodes[3].name == "Tool", "the boolean comes first, then its shapes in order")
	testing.expect(t, kept.nodes[2].parent == kept.nodes[1].id && kept.nodes[3].parent == kept.nodes[1].id, "both still point at it")
}

@(test)
a_boolean_can_be_taken_apart_and_the_sky_can_be_undone :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	a := scene.add_node(&s, "A", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 1, 0}, m)
	b := scene.add_node(&s, "B", scene.Shape(scene.Sphere{radius = 1}), {3, 1, 0}, m)
	op := scene.combine(&s, &h, a, b, .Union, "Joined")
	v := scene.node_values(scene.find_node(&s, op))
	v.xform.position += {10, 0, 0}
	scene.set_node(&s, &h, op, v)
	testing.expect(t, !scene.take_apart(&s, &h, a), "a plain shape cannot be taken apart")
	testing.expect(t, scene.take_apart(&s, &h, op), "a boolean can")
	na, nb := scene.find_node(&s, a), scene.find_node(&s, b)
	testing.expect(t, na.parent == 0 && nb.parent == 0 && scene.find_node(&s, op).hidden, "its shapes are free and it is gone")
	testing.expect(t, na.xform.position == scene.Vec3{12, 1, 0} && nb.xform.position == scene.Vec3{13, 1, 0}, "they stay where the moved boolean had them")
	scene.undo(&s, &h)
	testing.expect(t, scene.find_node(&s, a).parent == op && !scene.find_node(&s, op).hidden, "one undo puts the boolean back")

	sky := s.sky
	sky.haze = 0.05
	scene.set_sky(&s, &h, sky)
	sky.haze = 0.08
	scene.set_sky(&s, &h, sky, dragging = true)
	testing.expect(t, s.sky.haze == 0.08, "the sky changes")
	scene.undo(&s, &h)
	testing.expect(t, s.sky.haze == 0, "one undo takes back the whole drag")
	scene.redo(&s, &h)
	testing.expect(t, s.sky.haze == 0.08, "redo brings it back")
}

@(test)
renaming_is_an_undo_step :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := s.nodes[1].id
	old := strings.clone(s.nodes[1].name, context.temp_allocator)
	scene.rename_step(&s, &h, id, "Ball")
	testing.expect(t, scene.find_node(&s, id).name == "Ball", "renamed")
	scene.undo(&s, &h)
	testing.expect(t, scene.find_node(&s, id).name == old, "undo gives the old name back")
	scene.redo(&s, &h)
	testing.expect(t, scene.find_node(&s, id).name == "Ball", "redo renames again")
	scene.rename_step(&s, &h, id, "Ball")
	testing.expect(t, h.at == 1, "the same name again is not a step")
}
