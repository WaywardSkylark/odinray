// SPDX-License-Identifier: GPL-2.0-or-later
// Pose drags: small per-bone undo steps (no whole-mesh copies), live pose, multi-bone strokes,
// cancel, empty/invalid cases, and keeping node/mesh drags from folding into pose edits.
package tests

import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:scene"

@(private)
rp_near :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

@(private)
rp_quat_near :: proc(a, b: quaternion128) -> bool {
	return abs(a.x - b.x) < 1e-4 && abs(a.y - b.y) < 1e-4 && abs(a.z - b.z) < 1e-4 && abs(a.w - b.w) < 1e-4
}

@(private)
rp_bone :: proc(name: string, parent: int, joint: scene.Vec3) -> scene.Mesh_Bone {
	return scene.Mesh_Bone{
		name = strings.clone(name),
		parent = parent,
		rest = linalg.matrix4_translate(joint),
		turn = quaternion(w = 1, x = 0, y = 0, z = 0),
	}
}

// A two-bone arm with a root point, an elbow point, and a mixed point.
@(private)
rp_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{0, 0.5, 0},
		scene.Vec3{0, 2, 0},
		scene.Vec3{1, 0.5, 0},
	)
	append(&m.bones,
		rp_bone("Root", -1, {}),
		rp_bone("Arm", 0, {0, 1, 0}),
	)
	append(&m.skin,
		scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}},
		scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}},
		scene.Mesh_Skin{bone = {0, 1, 0, 0}, weight = {0.5, 0.5, 0, 0}},
	)
	return m
}

@(private)
rp_copy_points :: proc(src: []scene.Vec3) -> []scene.Vec3 {
	out := make([]scene.Vec3, len(src))
	copy(out, src)
	return out
}

@(private)
rp_same_points :: proc(a, b: []scene.Vec3) -> bool {
	if len(a) != len(b) do return false
	for p, i in a do if !rp_near(p, b[i]) do return false
	return true
}

@(private)
rp_pose_matches_current :: proc(m: ^scene.Mesh) -> bool {
	ref := scene.mesh_clone(m^)
	defer scene.mesh_destroy(&ref)
	scene.mesh_pose_update(&ref)
	if len(m.posed) != len(ref.posed) do return false
	for p, i in m.posed do if !rp_near(p, ref.posed[i]) do return false
	return true
}

@(private)
rp_edit_copies_empty :: proc(e: scene.Edit) -> bool {
	return len(e.mesh_before.positions) == 0 && len(e.mesh_before.bones) == 0 &&
		len(e.mesh_after.positions) == 0 && len(e.mesh_after.bones) == 0
}

@(test)
rp_pose_drag_one_undo_and_live_pose :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	m := rp_mesh()
	m.bones[0].turn = linalg.quaternion_angle_axis_f32(0.15, {1, 0, 0})
	m.bones[0].move = {0.25, 0, 0}
	m.bones[1].turn = linalg.quaternion_angle_axis_f32(0.2, {0, 0, 1})
	scene.mesh_pose_update(&m)
	id := scene.add_mesh(&s, m)
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return

	initial_root_turn := mesh.bones[0].turn
	initial_root_move := mesh.bones[0].move
	initial_arm_turn := mesh.bones[1].turn
	initial_posed := rp_copy_points(mesh.posed[:])
	defer delete(initial_posed)
	testing.expect(t, len(initial_posed) == len(mesh.positions) && len(initial_posed) > 0, "fixture starts posed")
	version0 := mesh.version
	edit0 := s.edit_count

	stroke, ok := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok, "pose stroke begins on a valid mesh")
	testing.expect(t, h.at == 0, "begin records no history")
	testing.expect(t, mesh.version == version0 && s.edit_count == edit0, "begin does not mutate the mesh or scene")
	testing.expect(t, mesh.bones[0].turn == initial_root_turn && mesh.bones[0].move == initial_root_move, "begin leaves bones untouched")

	// A drag: record the bone before changing it, then record again on the next mouse move.
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 0), "record root before turning")
	testing.expect(t, mesh.version == version0 && s.edit_count == edit0 && h.at == 0, "record does not mutate or record history")
	testing.expect(t, scene.pose_turn_bone(mesh, 0, {0, 0, 1}, 0.5), "drag turns the root")
	testing.expect(t, rp_pose_matches_current(mesh), "live posed follows the turn")
	testing.expect(t, mesh.version > version0, "turn bumps the mesh version")
	testing.expect(t, !rp_same_points(mesh.posed[:], initial_posed), "live posed actually changed")
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 0), "recording the same bone again is accepted")
	testing.expect(t, scene.pose_move_root(mesh, 0, {0.3, 0, 0}), "drag moves the root")
	testing.expect(t, rp_pose_matches_current(mesh), "live posed follows the move")
	// A recorded bone that was never posed is not part of the undo step.
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 1), "record untouched arm")
	testing.expect(t, h.at == 0, "the whole drag has not recorded history yet")

	after_root_turn := mesh.bones[0].turn
	after_root_move := mesh.bones[0].move
	after_posed := rp_copy_points(mesh.posed[:])
	defer delete(after_posed)
	testing.expect(t, mesh.bones[0].move != initial_root_move && mesh.bones[0].turn != initial_root_turn, "drag changed turn and move")
	version_before_end := mesh.version
	edit_before_end := s.edit_count
	testing.expect(t, scene.pose_stroke_end(&s, &h, &stroke), "end records the pose drag")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "the whole drag is exactly one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_pose && !e.is_mesh_shape && !e.is_mesh && !e.is_weights, "the step is a pose edit, not a whole-mesh shape edit")
	testing.expect(t, e.mesh == id, "the step refers to the mesh")
	testing.expect(t, len(e.pose_changes) == 1, "only the changed bone is recorded")
	if len(e.pose_changes) == 1 {
		c := e.pose_changes[0]
		testing.expect(t, c.bone == 0, "the changed bone is the root, not the untouched arm")
		testing.expect(t, c.turn_before == initial_root_turn && c.move_before == initial_root_move, "before holds the initial turn and move exactly")
		testing.expect(t, c.turn_after == after_root_turn && c.move_after == after_root_move, "after holds the final turn and move exactly")
	}
	testing.expect(t, rp_edit_copies_empty(e), "the pose step carries no whole-mesh copy")
	testing.expect(t, mesh.version == version_before_end, "end does not rebuild the mesh")
	testing.expect(t, s.edit_count > edit_before_end, "end touches the scene")

	// Undo restores the exact bones and posed points, bumps the version, and touches the scene.
	version_before_undo := mesh.version
	edit_before_undo := s.edit_count
	testing.expect(t, scene.undo(&s, &h), "undo the pose drag")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil, "mesh still exists after undo")
	if mesh == nil do return
	testing.expect(t, mesh.bones[0].turn == initial_root_turn && mesh.bones[0].move == initial_root_move, "undo restores the exact root turn and move")
	testing.expect(t, mesh.bones[1].turn == initial_arm_turn, "undo leaves the untouched arm alone")
	testing.expect(t, rp_same_points(mesh.posed[:], initial_posed), "undo restores the exact posed points")
	testing.expect(t, mesh.version > version_before_undo && s.edit_count > edit_before_undo, "undo bumps the version and touches the scene")
	testing.expect(t, mesh.shown == 0, "undo preserves the shown frame")

	// Redo restores the after pose and rebuilds its posed points.
	version_before_redo := mesh.version
	edit_before_redo := s.edit_count
	testing.expect(t, scene.redo(&s, &h), "redo the pose drag")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[0].turn == after_root_turn && mesh.bones[0].move == after_root_move, "redo restores the after turn and move exactly")
	testing.expect(t, rp_same_points(mesh.posed[:], after_posed), "redo restores the after posed points")
	testing.expect(t, mesh.version > version_before_redo && s.edit_count > edit_before_redo, "redo bumps the version and touches the scene")
	testing.expect(t, mesh.shown == 0, "redo preserves the shown frame")

	// Editing the rest shape (shown -1) clears posed on undo and keeps showing the rest shape.
	mesh.shown = -1
	version_editing := mesh.version
	testing.expect(t, scene.undo(&s, &h), "undo while editing the rest shape")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.shown == -1 && len(mesh.posed) == 0, "undo while editing keeps the rest shape on show and clears posed")
	testing.expect(t, mesh.bones[0].turn == initial_root_turn && mesh.bones[0].move == initial_root_move, "undo while editing still restores bones")
	testing.expect(t, mesh.version > version_editing, "undo while editing bumps the version")
	mesh.shown = 0
	testing.expect(t, scene.redo(&s, &h), "redo after returning to the pose view")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.shown == 0 && rp_same_points(mesh.posed[:], after_posed), "redo outside editing shows the pose again")
	testing.expect(t, mesh.bones[0].turn == after_root_turn && mesh.bones[0].move == after_root_move, "redo restores bones again")
}

@(test)
rp_pose_multi_bone_one_step_and_no_merge :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	id := scene.add_mesh(&s, rp_mesh())
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	root_turn0 := mesh.bones[0].turn
	root_move0 := mesh.bones[0].move
	arm_turn0 := mesh.bones[1].turn
	version0 := mesh.version

	stroke, ok := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok, "multi-bone stroke begins")
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 0), "record root")
	testing.expect(t, scene.pose_turn_bone(mesh, 0, {0, 0, 1}, 0.35), "turn root")
	testing.expect(t, scene.pose_move_root(mesh, 0, {0.4, 0.1, 0}), "move root")
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 1), "record arm")
	testing.expect(t, scene.pose_turn_bone(mesh, 1, {1, 0, 0}, 0.25), "turn arm")
	testing.expect(t, rp_pose_matches_current(mesh), "live pose includes both bones")
	root_turn1 := mesh.bones[0].turn
	root_move1 := mesh.bones[0].move
	arm_turn1 := mesh.bones[1].turn
	posed1 := rp_copy_points(mesh.posed[:])
	defer delete(posed1)
	testing.expect(t, scene.pose_stroke_end(&s, &h, &stroke), "multi-bone stroke ends")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "two bones in one drag make one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_pose && !e.is_mesh_shape && e.mesh == id, "step is a pose edit for this mesh")
	testing.expect(t, len(e.pose_changes) == 2, "both changed bones are recorded")
	testing.expect(t, rp_edit_copies_empty(e), "multi-bone step copies no mesh")
	if len(e.pose_changes) == 2 {
		testing.expect(t, e.pose_changes[0].bone == 0 && e.pose_changes[1].bone == 1, "recorded bone indices are kept")
		testing.expect(t, e.pose_changes[0].turn_before == root_turn0 && e.pose_changes[0].move_before == root_move0, "root before is exact")
		testing.expect(t, e.pose_changes[0].turn_after == root_turn1 && e.pose_changes[0].move_after == root_move1, "root after is exact")
		testing.expect(t, e.pose_changes[1].turn_before == arm_turn0 && e.pose_changes[1].move_before == {}, "arm before is exact")
		testing.expect(t, e.pose_changes[1].turn_after == arm_turn1 && e.pose_changes[1].move_after == {}, "arm after is exact")
	}
	testing.expect(t, scene.undo(&s, &h), "undo multi-bone pose")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[0].turn == root_turn0 && mesh.bones[0].move == root_move0, "undo restores root")
	testing.expect(t, mesh.bones[1].turn == arm_turn0 && mesh.bones[1].move == {}, "undo restores arm")
	testing.expect(t, len(mesh.posed) == 0, "undo of unposed fixture leaves posed empty")
	testing.expect(t, mesh.version > version0, "undo bumps version")
	testing.expect(t, scene.redo(&s, &h), "redo multi-bone pose")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[0].turn == root_turn1 && mesh.bones[0].move == root_move1, "redo restores root")
	testing.expect(t, mesh.bones[1].turn == arm_turn1 && mesh.bones[1].move == {}, "redo restores arm")
	testing.expect(t, rp_same_points(mesh.posed[:], posed1), "redo restores both-bone posed points")

	// Another pose step, then a node drag and a point drag must not fold into the pose step.
	stroke2, ok2 := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok2 && scene.pose_stroke_record(&s, &stroke2, 0), "second pose stroke records root")
	testing.expect(t, scene.pose_move_root(mesh, 0, {0.2, 0, 0}), "second pose stroke moves root")
	testing.expect(t, scene.pose_stroke_end(&s, &h, &stroke2), "second pose stroke ends")
	testing.expect(t, h.at == 2, "second pose drag is its own undo step")
	second_step_changes := len(h.edits[1].pose_changes)
	second_step_move := mesh.bones[0].move

	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	nid := scene.add_node(&s, "Rigged", scene.Shape(scene.Mesh_Ref{mesh = id}), {}, mat)
	v := scene.node_values(scene.find_node(&s, nid))
	v.xform.position.x += 1
	testing.expect(t, scene.set_node(&s, &h, nid, v, dragging = true), "node drag after pose edit")
	testing.expect(t, h.at == 3, "node drag adds a separate step")
	testing.expect(t, h.edits[1].is_pose && len(h.edits[1].pose_changes) == second_step_changes, "node drag does not merge into pose edit")
	testing.expect(t, !h.edits[2].is_pose && h.edits[2].node == nid, "node drag step is a node edit")

	testing.expect(t, scene.move_mesh_points(&s, &h, id, []u32{0}, []scene.Vec3{{0.1, 0.5, 0}}, dragging = true), "point drag after pose edit")
	testing.expect(t, h.at == 4, "point drag adds a separate step")
	testing.expect(t, h.edits[1].is_pose && h.edits[1].pose_changes[0].move_after == second_step_move, "point drag does not merge into pose edit")
	testing.expect(t, h.edits[3].is_mesh && !h.edits[3].is_pose, "point drag step is a mesh point edit")
}

@(test)
rp_pose_stroke_cancel_and_empty_end :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	m := rp_mesh()
	m.bones[0].move = {0.1, 0, 0}
	m.bones[1].turn = linalg.quaternion_angle_axis_f32(0.2, {0, 0, 1})
	scene.mesh_pose_update(&m)
	id := scene.add_mesh(&s, m)
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	root_turn := mesh.bones[0].turn
	root_move := mesh.bones[0].move
	arm_turn := mesh.bones[1].turn
	arm_move := mesh.bones[1].move
	posed_before := rp_copy_points(mesh.posed[:])
	defer delete(posed_before)

	// Cancel after posing two bones restores both bones and the live pose without adding history.
	stroke, ok := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok, "cancel stroke begins")
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 0), "cancel records root")
	testing.expect(t, scene.pose_turn_bone(mesh, 0, {0, 0, 1}, 0.4), "cancel turn root")
	testing.expect(t, scene.pose_move_root(mesh, 0, {0.5, 0, 0}), "cancel move root")
	testing.expect(t, scene.pose_stroke_record(&s, &stroke, 1), "cancel records arm")
	testing.expect(t, scene.pose_turn_bone(mesh, 1, {1, 0, 0}, 0.3), "cancel turn arm")
	testing.expect(t, rp_pose_matches_current(mesh), "live pose before cancel is current")
	testing.expect(t, !rp_same_points(mesh.posed[:], posed_before), "pose changed before cancel")
	version_before_cancel := mesh.version
	edit_before_cancel := s.edit_count
	scene.pose_stroke_cancel(&s, &stroke)
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[0].turn == root_turn && mesh.bones[0].move == root_move, "cancel restores root turn and move")
	testing.expect(t, mesh.bones[1].turn == arm_turn && mesh.bones[1].move == arm_move, "cancel restores arm turn and move")
	testing.expect(t, rp_same_points(mesh.posed[:], posed_before), "cancel restores posed points")
	testing.expect(t, mesh.version > version_before_cancel, "cancel bumps the mesh version")
	testing.expect(t, s.edit_count > edit_before_cancel, "cancel touches the scene")
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "cancel records no history")
	testing.expect(t, !scene.pose_stroke_end(&s, &h, &stroke), "end after cancel adds no step and is harmless")
	testing.expect(t, h.at == 0, "end after cancel added no history")

	// Empty end frees the stroke and returns false.
	version_empty := mesh.version
	edit_empty := s.edit_count
	empty, ok_empty := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok_empty, "empty stroke begins")
	testing.expect(t, h.at == 0 && mesh.version == version_empty && s.edit_count == edit_empty, "begin still does not mutate")
	testing.expect(t, !scene.pose_stroke_end(&s, &h, &empty), "end with no changes returns false")
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "empty end adds no undo step")
	testing.expect(t, mesh.version == version_empty, "empty end does not bump the mesh version")

	// A recorded but unchanged bone is also an empty stroke.
	unchanged, ok_unchanged := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok_unchanged && scene.pose_stroke_record(&s, &unchanged, 0), "unchanged stroke records without posing")
	testing.expect(t, !scene.pose_stroke_end(&s, &h, &unchanged), "end with only unchanged bones returns false")
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "unchanged end adds no undo step")

	// Cancelling a zero stroke is harmless.
	zero: scene.Pose_Stroke
	scene.pose_stroke_cancel(&s, &zero)
	scene.pose_stroke_cancel(&s, nil)
	testing.expect(t, mesh.bones[0].turn == root_turn && mesh.bones[0].move == root_move, "cancelling zero or nil strokes changes nothing")
}

@(test)
rp_pose_stroke_invalid_args :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	id := scene.add_mesh(&s, rp_mesh())
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	version0 := mesh.version
	edit0 := s.edit_count
	root_turn := mesh.bones[0].turn
	root_move := mesh.bones[0].move

	bad, ok := scene.pose_stroke_begin(nil, id)
	testing.expect(t, !ok, "begin refuses a nil scene")
	_, ok = scene.pose_stroke_begin(&s, scene.Mesh_ID(0))
	testing.expect(t, !ok, "begin refuses mesh id zero")
	_, ok = scene.pose_stroke_begin(&s, scene.Mesh_ID(99))
	testing.expect(t, !ok, "begin refuses a missing mesh")
	testing.expect(t, mesh.version == version0 && s.edit_count == edit0, "invalid begin does not mutate")
	scene.pose_stroke_cancel(&s, &bad)
	testing.expect(t, !scene.pose_stroke_record(nil, &bad, 0), "record refuses nil scene")
	testing.expect(t, !scene.pose_stroke_record(&s, &bad, 0), "record refuses an invalid stroke mesh")
	testing.expect(t, !scene.pose_stroke_end(&s, &h, &bad), "end refuses an invalid stroke")
	testing.expect(t, h.at == 0, "invalid operations record no history")

	stroke, ok_valid := scene.pose_stroke_begin(&s, id)
	testing.expect(t, ok_valid, "valid stroke begins")
	testing.expect(t, !scene.pose_stroke_record(nil, &stroke, 0), "record refuses nil scene")
	testing.expect(t, !scene.pose_stroke_record(&s, nil, 0), "record refuses nil stroke")
	testing.expect(t, !scene.pose_stroke_record(&s, &stroke, -1), "record refuses negative bone")
	testing.expect(t, !scene.pose_stroke_record(&s, &stroke, len(mesh.bones)), "record refuses past-end bone")
	testing.expect(t, mesh.bones[0].turn == root_turn && mesh.bones[0].move == root_move, "invalid record leaves bones untouched")
	scene.pose_stroke_cancel(&s, &stroke)

	// Invalid end arguments free the stroke and return false without adding history.
	end_nil_s, _ := scene.pose_stroke_begin(&s, id)
	testing.expect(t, !scene.pose_stroke_end(nil, &h, &end_nil_s), "end refuses nil scene")
	testing.expect(t, h.at == 0, "nil-scene end records no history")
	end_nil_h, _ := scene.pose_stroke_begin(&s, id)
	testing.expect(t, !scene.pose_stroke_end(&s, nil, &end_nil_h), "end refuses nil history")
	testing.expect(t, h.at == 0, "nil-history end records no history")
	testing.expect(t, !scene.pose_stroke_end(&s, &h, nil), "end refuses nil stroke")
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "invalid end records no history")
	testing.expect(t, mesh.bones[0].turn == root_turn && mesh.bones[0].move == root_move, "invalid end leaves bones untouched")
}
