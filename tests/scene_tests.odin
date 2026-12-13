// SPDX-License-Identifier: MIT
// Self-tests for the scene and its camera: ./build.sh test
package tests

import "core:math"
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
	scene.remove_node(&s, &h, 2)   // the sphere, which is the box's parent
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
