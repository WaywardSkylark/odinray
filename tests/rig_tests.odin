// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:scenefile"

@(private)
rig_near :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

@(private)
rig_quat_near :: proc(a, b: quaternion128) -> bool {
	return abs(a.x - b.x) < 1e-4 && abs(a.y - b.y) < 1e-4 && abs(a.z - b.z) < 1e-4 && abs(a.w - b.w) < 1e-4
}

@(private)
rig_add_test_mesh :: proc(s: ^scene.Scene, m: scene.Mesh, name := "Mesh") -> scene.Mesh_ID {
	id := scene.add_mesh(s, m)
	scene.add_node(s, name, scene.Shape(scene.Mesh_Ref{mesh = id}), {}, 0)
	return id
}

@(private)
rig_bone :: proc(name: string, parent: int, joint: scene.Vec3) -> scene.Mesh_Bone {
	return rig_bone_rot(name, parent, joint, quaternion(w = 1, x = 0, y = 0, z = 0))
}

@(private)
rig_bone_rot :: proc(name: string, parent: int, joint: scene.Vec3, rest_rotation: quaternion128) -> scene.Mesh_Bone {
	rest := linalg.matrix4_translate(joint) * linalg.matrix4_from_quaternion(rest_rotation)
	return scene.Mesh_Bone{name = strings.clone(name), parent = parent, rest = rest, turn = 1}
}

// An arm of two bones: a root at the origin and an elbow one unit up. Turning the elbow turns only
// the points weighted to it; turning the root carries the elbow along; a point with no weights stays.
@(test)
rig_bones_turn_their_points_and_carry_their_children :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0.5, 0}, scene.Vec3{0, 2, 0}, scene.Vec3{5, 5, 5})
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	append(&m.bones, scene.Mesh_Bone{parent = 0, rest = linalg.matrix4_translate(scene.Vec3{0, 1, 0}), turn = 1})
	append(&m.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	append(&m.skin, scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}})

	scene.mesh_pose_update(&m)
	testing.expect(t, len(m.posed) == 0, "an unposed mesh draws its own points")

	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	m.bones[1].turn = quarter
	scene.mesh_pose_update(&m)
	pts := scene.mesh_points(m)
	testing.expect(t, rig_near(pts[0], {0, 0.5, 0}), "the root's point stays when only the elbow turns")
	testing.expect(t, rig_near(pts[1], {-1, 1, 0}), "the elbow's point turns about the elbow")
	testing.expect(t, rig_near(pts[2], {5, 5, 5}), "a point without weights stays")

	m.bones[0].turn = quarter
	scene.mesh_pose_update(&m)
	pts = scene.mesh_points(m)
	testing.expect(t, rig_near(pts[0], {-0.5, 0, 0}), "the root's point turns about the root")
	testing.expect(t, rig_near(pts[1], {-1, -1, 0}), "the elbow is carried by the root, and its turn adds on")
	testing.expect(t, rig_near(m.positions[1], {0, 2, 0}), "posing never changes the rest shape")

	m.bones[0].turn = 1
	m.bones[1].turn = 1
	scene.mesh_pose_update(&m)
	testing.expect(t, len(m.posed) == 0, "back to unposed")
}

@(test)
rig_auto_weights_nearest_two_and_sum :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{0.2, 0, 0},
		scene.Vec3{0.8, 0, 0},
		scene.Vec3{9, 0, 0},
		scene.Vec3{0.2, 5, 0},
	)
	append(&m.bones,
		rig_bone("A", -1, {0, 0, 0}),
		rig_bone("B", -1, {1, 0, 0}),
		rig_bone("C", -1, {10, 0, 0}),
	)
	id := rig_add_test_mesh(&s, m)
	testing.expect(t, scene.mesh_auto_weights(&s, &h, id), "weights are made")
	mesh := scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && h.at == 1 && len(mesh.skin) == 4, "one undo step and one skin per point")
	if mesh == nil || len(mesh.skin) != 4 do return
	for skin, i in mesh.skin {
		sum := skin.weight[0] + skin.weight[1] + skin.weight[2] + skin.weight[3]
		testing.expectf(t, abs(sum - 1) < 1e-4, "point %d weight sums to 1 (got %f)", i, sum)
		testing.expect(t, skin.weight[0] >= skin.weight[1] && skin.weight[1] >= skin.weight[2] && skin.weight[2] == 0 && skin.weight[3] == 0, "slots are sorted, only nearest two used")
	}
	testing.expect(t, mesh.skin[0].bone[0] == 0 && mesh.skin[0].bone[1] == 1, "nearest two bones for the first point")
	testing.expect(t, mesh.skin[0].weight[0] > mesh.skin[0].weight[1], "nearer bone weighs more")
	testing.expect(t, mesh.skin[1].bone[0] == 1 && mesh.skin[1].bone[1] == 0, "nearest two swap on the other side")
	testing.expect(t, mesh.skin[2].bone[0] == 2 && mesh.skin[2].bone[1] == 1, "far point still takes its nearest two")
	testing.expect(t, mesh.skin[3].bone[0] == 0 && mesh.skin[3].bone[1] == 1, "ties fall back to lower bone indices")
	testing.expect(t, scene.undo(&s, &h), "undo removes the weights")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.skin) == 0, "undo clears the new skin")
	testing.expect(t, scene.redo(&s, &h), "redo makes the weights again")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.skin) == 4, "redo restores the skin")
}

@(test)
rig_auto_weights_chain_leaf_and_smooth :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{0.3, 0.2, 0},   // alongside the root segment
		scene.Vec3{0.2, 1.5, 0},   // alongside the middle segment
		scene.Vec3{0.02, 0.5, 0},  // smooth family: x = 0.02
		scene.Vec3{0.1, 0.5, 0},   // x = 0.1
		scene.Vec3{0.4, 0.5, 0},   // x = 0.4
		scene.Vec3{1.0, 0.5, 0},   // x = 1.0
		scene.Vec3{0.3, 2.5, 0},   // beside the tip's leaf joint
	)
	append(&m.bones,
		rig_bone("Root", -1, {0, 0, 0}),
		rig_bone("Mid", 0, {0, 1, 0}),
		rig_bone("Tip", 1, {0, 2, 0}),
	)
	id := rig_add_test_mesh(&s, m)
	testing.expect(t, scene.mesh_auto_weights(&s, &h, id), "weights are made")
	mesh := scene.find_mesh(&s, id)
	if mesh == nil || len(mesh.skin) != 7 do return
	testing.expect(t, mesh.skin[0].bone[0] == 0, "a point beside the root segment follows the root")
	testing.expect(t, mesh.skin[1].bone[0] == 1, "a point beside the middle segment follows the middle bone")
	testing.expect(t, mesh.skin[1].bone[1] == 0, "the next nearest bone is the root (tie broken by index)")
	prev := f32(2)
	for i in 2 ..< 6 {
		skin := mesh.skin[i]
		sum := skin.weight[0] + skin.weight[1]
		testing.expectf(t, abs(sum - 1) < 1e-4, "smooth point %d sums to 1", i)
		testing.expectf(t, skin.bone[0] == 0 && skin.bone[1] == 1, "smooth point %d uses root then middle", i)
		testing.expectf(t, skin.weight[0] < prev, "root weight falls smoothly as the point moves away (%d)", i)
		prev = skin.weight[0]
	}
	// A leaf bone uses its own joint: past the tip, the tip's joint and the middle segment's end are equally near.
	testing.expect(t, mesh.skin[6].bone[0] == 1 && mesh.skin[6].bone[1] == 2, "the leaf bone takes the second slot")
	testing.expect(t, abs(mesh.skin[6].weight[0] - 0.5) < 1e-3 && abs(mesh.skin[6].weight[1] - 0.5) < 1e-3, "leaf and chain end tie at the same distance")
	testing.expect(t, mesh.skin[2].weight[0] > 0.99, "near the root segment the root dominates")
}

@(test)
rig_add_and_delete_bones :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{0, 0, 0},
		scene.Vec3{0, 1, 0},
		scene.Vec3{0, 2, 0},
		scene.Vec3{0, 3, 0},
	)
	append(&m.bones,
		rig_bone("Root", -1, {0, 0, 0}),
		rig_bone("Mid", 0, {0, 1, 0}),
		rig_bone("Tip", 1, {0, 2, 0}),
		rig_bone("Leaf", 2, {0, 3, 0}),
	)
	append(&m.skin,
		scene.Mesh_Skin{bone = {0, 1, 2, 0}, weight = {0.2, 0.3, 0.5, 0}},
		scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}},
		scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}},
		scene.Mesh_Skin{bone = {2, 3, 0, 0}, weight = {0.6, 0.4, 0, 0}},
	)
	id := rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	mesh.bones[1].turn = quarter
	scene.mesh_pose_update(mesh)
	testing.expect(t, len(mesh.posed) == 4, "the posed mesh is built before deleting")
	testing.expect(t, scene.mesh_delete_bone(&s, &h, id, 1), "the middle bone is deleted")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && h.at == 1 && len(mesh.bones) == 3, "one undo step, three bones left")
	if mesh == nil || len(mesh.bones) != 3 do return
	testing.expect(t, mesh.bones[0].name == "Root" && mesh.bones[1].name == "Tip" && mesh.bones[2].name == "Leaf", "bone order after removal")
	testing.expect(t, mesh.bones[0].parent == -1 && mesh.bones[1].parent == 0 && mesh.bones[2].parent == 1, "children and grandchildren are reparented")
	testing.expect(t, len(mesh.posed) == 0, "removing the only posed bone leaves the mesh unposed")
	p0 := mesh.skin[0]
	testing.expect(t, p0.bone[0] == 0 && p0.bone[1] == 1, "transferred weight merges with the parent and indices shift")
	testing.expect(t, abs(p0.weight[0] - 0.5) < 1e-4 && abs(p0.weight[1] - 0.5) < 1e-4, "merged slots are normalized")
	testing.expect(t, p0.weight[2] == 0 && p0.weight[3] == 0, "unused slots are zero")
	p1 := mesh.skin[1]
	testing.expect(t, p1.bone[0] == 0 && abs(p1.weight[0] - 1) < 1e-4, "a point following the deleted bone now follows its parent")
	p3 := mesh.skin[3]
	testing.expect(t, p3.bone[0] == 1 && p3.bone[1] == 2 && abs(p3.weight[0] - 0.6) < 1e-4 && abs(p3.weight[1] - 0.4) < 1e-4, "other indices shift down")
	testing.expect(t, scene.undo(&s, &h), "undo brings the bone and weights back")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.bones) == 4 && mesh.bones[1].name == "Mid" && mesh.bones[2].parent == 1 && mesh.bones[3].parent == 2, "undo restores parents")
	testing.expect(t, mesh != nil && rig_quat_near(mesh.bones[1].turn, quarter), "undo restores the pose")
	testing.expect(t, mesh != nil && abs(mesh.skin[0].weight[0] - 0.2) < 1e-4 && abs(mesh.skin[0].weight[2] - 0.5) < 1e-4, "undo restores the old skin")
	testing.expect(t, scene.redo(&s, &h), "redo deletes it again")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.bones) == 3 && abs(mesh.skin[0].weight[0] - 0.5) < 1e-4, "redo repeats the deletion")
	testing.expect(t, scene.mesh_delete_bone(&s, &h, id, 0), "deleting a root works")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, len(mesh.bones) == 2 && mesh.bones[0].name == "Tip" && mesh.bones[0].parent == -1 && mesh.bones[1].name == "Leaf" && mesh.bones[1].parent == 0, "children of a deleted root become roots")
	testing.expect(t, mesh.skin[0].bone[0] == 0 && abs(mesh.skin[0].weight[0] - 1) < 1e-4, "surviving weight renormalizes after root weights are dropped")
	p1 = mesh.skin[1]
	testing.expect(t, p1.weight[0] == 0 && p1.weight[1] == 0, "a root-only point loses its weights")

	s2: scene.Scene
	defer scene.destroy(&s2)
	h2: scene.History
	defer scene.history_destroy(&h2)
	m2: scene.Mesh
	append(&m2.positions, scene.Vec3{0, 0, 0})
	append(&m2.bones, rig_bone("Only", -1, {}))
	append(&m2.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	id2 := rig_add_test_mesh(&s2, m2)
	testing.expect(t, scene.mesh_delete_bone(&s2, &h2, id2, 0), "the last bone can be deleted")
	mesh2 := scene.find_mesh(&s2, id2)
	testing.expect(t, mesh2 != nil && len(mesh2.bones) == 0 && len(mesh2.skin) == 0, "no bones left clears the skin")
	testing.expect(t, scene.undo(&s2, &h2), "undo restores the last bone")
	mesh2 = scene.find_mesh(&s2, id2)
	testing.expect(t, mesh2 != nil && len(mesh2.bones) == 1 && len(mesh2.skin) == 1, "undo restores its skin")
	testing.expect(t, scene.redo(&s2, &h2), "redo clears it again")
	mesh2 = scene.find_mesh(&s2, id2)
	testing.expect(t, mesh2 != nil && len(mesh2.bones) == 0 && len(mesh2.skin) == 0, "redo clears the skin again")
}

@(test)
rig_add_bone_names_and_validation :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions, scene.Vec3{0, 0, 0})
	id := rig_add_test_mesh(&s, m)
	root := scene.mesh_add_bone(&s, &h, id, -1, {1, 2, 3})
	testing.expect(t, root == 0 && h.at == 1, "a root bone is added")
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[0].name == "Bone 1" && mesh.bones[0].parent == -1, "auto name and root parent")
	testing.expect(t, rig_near(scene.bone_joint_rest(mesh^, 0), {1, 2, 3}), "rest joint is the translation")
	testing.expect(t, mesh.bones[0].turn == 1 && mesh.bones[0].move == {}, "new bone starts unposed")
	child := scene.mesh_add_bone(&s, &h, id, 0, {1, 4, 3})
	testing.expect(t, child == 1 && h.at == 2, "a child bone is added as one step")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[1].name == "Bone 2" && mesh.bones[1].parent == 0, "second auto name is unique")
	testing.expect(t, scene.mesh_add_bone(&s, &h, id, 5, {}) == -1 && h.at == 2, "an out-of-range parent changes nothing")
	testing.expect(t, scene.mesh_add_bone(&s, &h, id, -2, {}) == -1 && h.at == 2, "an invalid parent changes nothing")
	named := scene.mesh_add_bone(&s, &h, id, 1, {2, 4, 3}, "Hand")
	testing.expect(t, named == 2 && h.at == 3, "a named bone is added")
	mesh = scene.find_mesh(&s, id)
	if mesh == nil do return
	testing.expect(t, mesh.bones[2].name == "Hand" && mesh.bones[2].parent == 1 && rig_near(scene.bone_joint_rest(mesh^, 2), {2, 4, 3}), "named bone keeps its name and joint")
	testing.expect(t, scene.undo(&s, &h), "undo removes the last bone")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.bones) == 2, "undo removes the bone")
	testing.expect(t, scene.redo(&s, &h), "redo adds it back")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.bones) == 3 && mesh.bones[2].name == "Hand", "redo restores the name")
}

@(test)
rig_rename_bone_and_undo :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.bones, rig_bone("Root", -1, {}))
	id := rig_add_test_mesh(&s, m)
	testing.expect(t, scene.mesh_rename_bone(&s, &h, id, 0, "Spine") && h.at == 1, "rename is one undo step")
	mesh := scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].name == "Spine", "the new name is set")
	testing.expect(t, !scene.mesh_rename_bone(&s, &h, id, 0, "Spine") && h.at == 1, "same name is a no-op")
	testing.expect(t, !scene.mesh_rename_bone(&s, &h, id, 0, "") && h.at == 1, "empty name is a no-op")
	testing.expect(t, !scene.mesh_rename_bone(&s, &h, id, 9, "Nope") && h.at == 1, "bad bone is refused")
	testing.expect(t, scene.mesh_rename_bone(&s, &h, id, 0, "Head") && h.at == 2, "a second rename adds a step")
	testing.expect(t, scene.undo(&s, &h), "undo renames back")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].name == "Spine", "undo restores the previous name")
	testing.expect(t, scene.undo(&s, &h), "undo the first rename")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].name == "Root", "undo restores the original name")
	testing.expect(t, scene.redo(&s, &h), "redo the first rename")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].name == "Spine", "redo restores the new name")
}

@(test)
rig_reset_bone_and_pose_with_undo :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions, scene.Vec3{0, 1, 0})
	append(&m.bones,
		rig_bone("Root", -1, {}),
		rig_bone("Child", 0, {0, 1, 0}),
	)
	append(&m.skin, scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}})
	id := rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	child_turn := linalg.quaternion_angle_axis_f32(math.PI / 3, {1, 0, 0})
	mesh.bones[0].turn = quarter
	mesh.bones[0].move = {1, 2, 3}
	mesh.bones[1].turn = child_turn
	mesh.bones[1].move = {0.5, 0, 0}
	scene.mesh_pose_update(mesh)
	testing.expect(t, scene.mesh_reset_bone(&s, &h, id, 1) && h.at == 1, "reset one bone is one step")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[1].turn == 1 && mesh.bones[1].move == {}, "the chosen bone is reset")
	testing.expect(t, mesh != nil && rig_quat_near(mesh.bones[0].turn, quarter) && mesh.bones[0].move == scene.Vec3{1, 2, 3}, "the other bone keeps its pose")
	testing.expect(t, scene.undo(&s, &h), "undo resets the bone")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && rig_quat_near(mesh.bones[1].turn, child_turn) && mesh.bones[1].move == scene.Vec3{0.5, 0, 0}, "undo restores the bone pose")
	testing.expect(t, scene.redo(&s, &h), "redo resets it again")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[1].turn == 1 && mesh.bones[1].move == {}, "redo resets the chosen bone")
	testing.expect(t, scene.mesh_reset_pose(&s, &h, id) && h.at == 2, "reset pose is one step")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].turn == 1 && mesh.bones[0].move == {} && mesh.bones[1].turn == 1 && mesh.bones[1].move == {}, "all bones are reset")
	testing.expect(t, mesh != nil && len(mesh.posed) == 0, "reset pose makes the mesh unposed")
	testing.expect(t, scene.undo(&s, &h), "undo reset pose")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && rig_quat_near(mesh.bones[0].turn, quarter) && mesh.bones[0].move == scene.Vec3{1, 2, 3}, "undo brings the root pose back")
	testing.expect(t, mesh != nil && len(mesh.posed) == 1, "undo brings the posed points back")
	testing.expect(t, scene.redo(&s, &h), "redo reset pose")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].turn == 1 && mesh.bones[0].move == {} && len(mesh.posed) == 0, "redo resets everything")
	testing.expect(t, !scene.mesh_reset_bone(&s, &h, id, 5), "invalid bone cannot be reset")
	testing.expect(t, h.at == 2, "failed reset adds no undo step")
}

@(test)
rig_pose_turn_keeps_joint_and_turns_points_about_mesh_axis :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{0.7, 0.2, -0.3},
		scene.Vec3{0.4, 2.1, 0.5},
	)
	root_rest_rot := linalg.quaternion_angle_axis_f32(0.6, {1, 2, 3})
	child_rest_rot := linalg.quaternion_angle_axis_f32(-0.8, {0.2, 1, -0.4})
	append(&m.bones,
		rig_bone_rot("Root", -1, {0, 0, 0}, root_rest_rot),
		rig_bone_rot("Child", 0, {0, 1, 0}, child_rest_rot),
	)
	append(&m.skin,
		scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}},
		scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}},
	)
	_ = rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, scene.Mesh_ID(1))
	if mesh == nil do return

	root_joint := scene.bone_joint_posed(mesh^, 0)
	root_point := mesh.positions[0]
	axis := scene.Vec3{0.3, 1.0, -0.5}
	angle := f32(0.7)
	unit_axis := linalg.normalize(axis)
	testing.expect(t, scene.pose_turn_bone(mesh, 0, axis * 4, angle), "root turns about a mesh axis (axis is normalized)")
	testing.expect(t, rig_near(scene.bone_joint_posed(mesh^, 0), root_joint), "the root joint does not move")
	expected_root := root_joint + linalg.quaternion_mul_vector3(linalg.quaternion_angle_axis_f32(angle, unit_axis), root_point - root_joint)
	testing.expect(t, rig_near(mesh.posed[0], expected_root), "root-weighted point rotates around the root joint in mesh space")

	child_joint := scene.bone_joint_posed(mesh^, 1)
	child_point := mesh.posed[1]
	root_point_after_child := mesh.posed[0]
	axis2 := linalg.normalize(scene.Vec3{0.8, -0.2, 0.4})
	angle2 := f32(0.55)
	testing.expect(t, scene.pose_turn_bone(mesh, 1, axis2, angle2), "child turns about a mesh axis")
	testing.expect(t, rig_near(scene.bone_joint_posed(mesh^, 1), child_joint), "the child joint stays at its joint")
	expected_child := child_joint + linalg.quaternion_mul_vector3(linalg.quaternion_angle_axis_f32(angle2, axis2), child_point - child_joint)
	testing.expect(t, rig_near(mesh.posed[1], expected_child), "child point rotates around the posed joint in mesh space, through parent and base rotation")
	testing.expect(t, rig_near(mesh.posed[0], root_point_after_child), "turning the child leaves the root point alone")
	child_joint2 := scene.bone_joint_posed(mesh^, 1)
	child_point2 := mesh.posed[1]
	testing.expect(t, scene.pose_turn_bone(mesh, 1, {1, 0, 0}, 0.3), "a second turn composes")
	expected2 := child_joint2 + linalg.quaternion_mul_vector3(linalg.quaternion_angle_axis_f32(0.3, {1, 0, 0}), child_point2 - child_joint2)
	testing.expect(t, rig_near(mesh.posed[1], expected2), "composed turn still rotates about mesh axis")
	testing.expect(t, !scene.pose_turn_bone(mesh, 9, {0, 0, 1}, 1), "invalid bone cannot turn")
	testing.expect(t, !scene.pose_turn_bone(mesh, 0, {}, 1), "zero axis cannot turn")
}

@(test)
rig_pose_move_root_and_axis_conversion :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{1, 2, 3},
		scene.Vec3{1, 3, 3},
	)
	rest_rot := linalg.quaternion_angle_axis_f32(0.7, {0.3, 1, 0.2})
	append(&m.bones,
		rig_bone_rot("Root", -1, {1, 2, 3}, rest_rot),
		rig_bone("Child", 0, {1, 3, 3}),
	)
	append(&m.skin,
		scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}},
		scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}},
	)
	_ = rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, scene.Mesh_ID(1))
	if mesh == nil do return
	rest := mesh.bones[0].rest
	delta := scene.Vec3{0.4, -1.2, 2.0}
	testing.expect(t, scene.pose_move_root(mesh, 0, delta), "a root bone moves")
	testing.expect(t, rig_near(scene.bone_joint_posed(mesh^, 0), {1.4, 0.8, 5}), "root joint moves by the mesh delta")
	expected_local := (linalg.inverse(rest) * [4]f32{delta.x, delta.y, delta.z, 0}).xyz
	testing.expect(t, rig_near(mesh.bones[0].move, expected_local), "move is stored in the bone's own rest axes")
	testing.expect(t, rig_near(mesh.posed[0], {1.4, 0.8, 5}), "root point moves by the mesh delta")
	child_joint := scene.bone_joint_posed(mesh^, 1)
	testing.expect(t, rig_near(child_joint, {1.4, 1.8, 5}), "a child joint is carried by its root")
	child_move_before := mesh.bones[1].move
	root_move_before := mesh.bones[0].move
	testing.expect(t, !scene.pose_move_root(mesh, 1, delta), "a child bone cannot use pose_move_root")
	testing.expect(t, rig_near(mesh.bones[0].move, root_move_before) && mesh.bones[1].move == child_move_before, "refused move changes nothing")
	testing.expect(t, !scene.pose_move_root(mesh, 7, delta), "invalid bone cannot move")
}

@(test)
rig_keep_pose_as_frame_with_names_and_undo :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions, scene.Vec3{0, 1, 0})
	existing: [dynamic]scene.Vec3
	append(&existing, scene.Vec3{4, 5, 6})
	append(&m.frames, existing)
	append(&m.frame_names, strings.clone("base"), strings.clone("walk"))
	append(&m.bones, rig_bone("Root", -1, {}))
	append(&m.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	id := rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	mesh.bones[0].turn = quarter
	scene.mesh_pose_update(mesh)
	posed := make([]scene.Vec3, len(mesh.posed))
	defer delete(posed)
	copy(posed, mesh.posed[:])
	testing.expect(t, scene.mesh_keep_pose_as_frame(&s, &h, id) && h.at == 1, "keep pose adds one frame as one undo step")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.frames) == 2, "a frame is appended")
	testing.expect(t, mesh != nil && len(mesh.frame_names) == 3 && mesh.frame_names[0] == "base" && mesh.frame_names[1] == "walk" && mesh.frame_names[2] != "", "frame names stay aligned")
	testing.expect(t, mesh != nil && mesh.shown == 0, "the shown frame is left alone")
	if mesh == nil || len(mesh.frames) != 2 do return
	testing.expect(t, rig_near(mesh.frames[0][0], {4, 5, 6}), "the old frame is untouched")
	testing.expect(t, rig_near(mesh.frames[1][0], posed[0]), "the new frame is the posed shape")
	testing.expect(t, rig_near(mesh.positions[0], {0, 1, 0}), "the rest shape is untouched")
	testing.expect(t, scene.undo(&s, &h), "undo removes the appended frame")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.frames) == 1 && len(mesh.frame_names) == 2 && mesh.frame_names[1] == "walk", "undo restores frames and names")
	testing.expect(t, mesh != nil && rig_quat_near(mesh.bones[0].turn, quarter), "undo keeps the pose")
	testing.expect(t, scene.redo(&s, &h), "redo appends the frame again")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && len(mesh.frames) == 2 && len(mesh.frame_names) == 3, "redo restores the frame and name")
	testing.expect(t, mesh != nil && rig_near(mesh.frames[1][0], posed[0]), "redo frame still matches the pose")
}

@(test)
rig_keep_pose_as_frame_unposed_uses_positions :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions, scene.Vec3{1, 2, 3}, scene.Vec3{-4, 5, 6})
	append(&m.bones, rig_bone("Root", -1, {}))
	id := rig_add_test_mesh(&s, m)
	testing.expect(t, scene.mesh_keep_pose_as_frame(&s, &h, id) && h.at == 1, "unposed keep pose succeeds")
	mesh := scene.find_mesh(&s, id)
	if mesh == nil || len(mesh.frames) != 1 do return
	testing.expect(t, rig_near(mesh.frames[0][0], {1, 2, 3}) && rig_near(mesh.frames[0][1], {-4, 5, 6}), "unposed keep pose copies positions")
	testing.expect(t, len(mesh.frame_names) == 0, "empty frame names stay empty")
}

@(test)
rig_pose_scenefile_write_and_apply_pose_line :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	m.source = strings.clone("rig-pose-test.obj")
	append(&m.positions, scene.Vec3{0, 1, 0})
	append(&m.bones,
		rig_bone("Root", -1, {}),
		rig_bone("Upper Arm", 0, {0, 1, 0}),
		rig_bone("Still", 0, {0, 2, 0}),
	)
	append(&m.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	_ = rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, scene.Mesh_ID(1))
	if mesh == nil do return
	root_turn := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	arm_turn := linalg.quaternion_angle_axis_f32(math.PI / 3, {1, 0, 0})
	mesh.bones[0].turn = root_turn
	mesh.bones[0].move = {0.5, 0, 0}
	mesh.bones[1].turn = arm_turn
	mesh.bones[1].move = {0, 1, 0}
	scene.mesh_pose_update(mesh)

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "  pose Root "), "simple bone pose line is written")
	testing.expect(t, strings.contains(text, "  pose \"Upper Arm\" "), "quoted bone name is written")
	testing.expect(t, !strings.contains(text, "pose Still"), "identity bone pose is not written")

	fresh: scene.Scene
	defer scene.destroy(&fresh)
	fm: scene.Mesh
	append(&fm.positions, scene.Vec3{0, 1, 0})
	append(&fm.bones,
		rig_bone("Root", -1, {}),
		rig_bone("Upper Arm", 0, {0, 1, 0}),
		rig_bone("Still", 0, {0, 2, 0}),
	)
	append(&fm.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	fid := rig_add_test_mesh(&fresh, fm)
	lines := strings.split(text, "\n", context.temp_allocator)
	pose_lines := 0
	for raw in lines {
		line := strings.trim_space(raw)
		if !strings.has_prefix(line, "pose ") do continue
		pose_lines += 1
		ok, msg := scenefile.apply_pose_line(line, &fresh, 0)
		if msg != "" do delete(msg)
		testing.expectf(t, ok, "written pose line reads back: %s", line)
	}
	testing.expect(t, pose_lines == 2, "two non-identity bone pose lines are written")
	fmesh := scene.find_mesh(&fresh, fid)
	testing.expect(t, fmesh != nil, "fresh mesh exists")
	if fmesh != nil {
		testing.expect(t, rig_quat_near(fmesh.bones[0].turn, root_turn) && rig_near(fmesh.bones[0].move, {0.5, 0, 0}), "root pose round-trips")
		testing.expect(t, rig_quat_near(fmesh.bones[1].turn, arm_turn) && rig_near(fmesh.bones[1].move, {0, 1, 0}), "quoted-name pose round-trips")
		testing.expect(t, fmesh.bones[2].turn == 1 && fmesh.bones[2].move == {}, "still bone stays unposed")
		testing.expect(t, len(fmesh.posed) == len(fmesh.positions), "reading a pose updates posed points")
	}

	ok := false
	msg := ""
	ok, msg = scenefile.apply_pose_line("pose 1 0 0 2 2 0 0 0", &fresh, 0)
	testing.expect(t, ok && msg == "", "integer bone index and unnormalized quaternion parse")
	if msg != "" do delete(msg)
	fmesh = scene.find_mesh(&fresh, fid)
	if fmesh != nil {
		expected_turn := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
		testing.expect(t, rig_quat_near(fmesh.bones[1].turn, expected_turn) && fmesh.bones[1].move == {}, "index parse sets normalized turn and move")
	}
	bad := []string{
		"pose Missing 0 0 0 1 0 0 0",
		"pose Root 0 0 0 0 0 0 0",
		"pose Root 0 0 0 1 0 0",
		"pose Root 0 0 nope 1 0 0 0",
		"pose",
	}
	for line in bad {
		line_ok, line_msg := scenefile.apply_pose_line(line, &fresh, 0)
		testing.expectf(t, !line_ok && line_msg != "", "bad pose line is rejected: %s", line)
		delete(line_msg)
	}
}


@(test)
rig_pose_drag_is_one_merged_undo_step :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions, scene.Vec3{0, 2, 0})
	append(&m.bones, rig_bone("Root", -1, {}))
	append(&m.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	id := rig_add_test_mesh(&s, m)
	mesh := scene.find_mesh(&s, id)
	if mesh == nil do return
	// Mirrors a viewport drag: one mesh copy at press, first move records the step, later
	// moves fold into it.
	before := scene.mesh_edit_begin(&s, id)
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, scene.pose_turn_bone(mesh, 0, {0, 0, 1}, 0.3), "first drag move turns")
	scene.mesh_edit_commit(&s, &h, id, before, false)
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, scene.pose_turn_bone(mesh, 0, {0, 0, 1}, 0.4), "second drag move turns")
	scene.mesh_edit_commit(&s, &h, id, scene.Mesh{}, true)
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, h.at == 1, "a whole drag is one undo step")
	if mesh == nil do return
	combined := linalg.quaternion_angle_axis_f32(0.7, {0, 0, 1})
	testing.expect(t, rig_quat_near(mesh.bones[0].turn, combined), "both drag moves are in the pose")
	testing.expect(t, scene.undo(&s, &h), "undo the drag")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.bones[0].turn == 1 && len(mesh.posed) == 0, "undo returns to the rest pose")
	testing.expect(t, scene.redo(&s, &h), "redo the drag")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && rig_quat_near(mesh.bones[0].turn, combined) && len(mesh.posed) == 1, "redo restores the whole drag pose")
	if mesh == nil do return
	// Undo in edit mode (shown -1, rest shape on show) keeps showing the rest shape.
	mesh.shown = -1
	clear(&mesh.posed)
	testing.expect(t, scene.undo(&s, &h), "undo while editing")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.shown == -1 && len(mesh.posed) == 0, "undo keeps the rest shape on show while editing")
	mesh.shown = 0
	testing.expect(t, scene.redo(&s, &h), "redo after editing")
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh != nil && mesh.shown == 0 && len(mesh.posed) == 1, "outside editing, redo shows the pose")
}


@(test)
rig_pose_round_trips_through_scene_file_and_side_glb :: proc(t: ^testing.T) {
	dir := os.temp_directory(context.temp_allocator) or_else ""
	base := strings.concatenate({dir, "/odinray-rig-pose-roundtrip"}, context.temp_allocator)
	scene_path := strings.concatenate({base, ".odinray"}, context.temp_allocator)
	side_glb := strings.concatenate({base, "-mesh1.glb"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_glb)

	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = 0.7}
	m := rig_gltf_box()
	m.source = ""
	m.saved = 0
	root_turn := linalg.quaternion_angle_axis_f32(0.4, {0, 1, 0})
	tip_turn := linalg.quaternion_angle_axis_f32(0.3, {1, 0, 0})
	m.bones[0].turn = root_turn
	m.bones[0].move = {0.2, 0, 0}
	m.bones[1].turn = tip_turn
	scene.mesh_pose_update(&m)
	id := scene.add_mesh(&s, m)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}, roughness = 1})
	scene.add_node(&s, "Rig", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, mat)
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "rigged mesh saves beside the scene")
	testing.expect(t, os.exists(side_glb), "the side glb was written")
	testing.expect(t, scenefile.save(scene_path, &s), "the scene file saves with pose lines")
	// A pose line for a bone the model no longer has is skipped; the scene still opens.
	text, _ := os.read_entire_file(scene_path, context.temp_allocator)
	patched, _ := strings.replace(string(text), "  pose ", "  pose Ghost 0 0 0 1 0 0 0\n  pose ", 1, context.temp_allocator)
	testing.expect(t, patched != string(text) && os.write_entire_file(scene_path, transmute([]u8)patched) == nil, "an unknown bone's pose line is added")

	loaded: scene.Scene
	defer scene.destroy(&loaded)
	ok, message := scenefile.load(scene_path, &loaded)
	if message != "" do delete(message)
	testing.expectf(t, ok, "the saved scene loads: %s", message)
	if !ok do return
	lm: ^scene.Mesh
	for &mesh in loaded.meshes do lm = &mesh
	if lm == nil do return
	testing.expect(t, len(lm.bones) == 2 && len(lm.skin) == len(lm.positions), "bones and skin come back from the side glb")
	if len(lm.bones) != 2 do return
	testing.expect(t, rig_quat_near(lm.bones[0].turn, root_turn) && rig_near(lm.bones[0].move, {0.2, 0, 0}), "root pose reads back")
	testing.expect(t, rig_quat_near(lm.bones[1].turn, tip_turn), "child pose reads back")
	testing.expect(t, len(lm.posed) == len(lm.positions) && len(lm.posed) > 0, "the loaded mesh is posed")
	moved := false
	for p, i in lm.posed do if !rig_near(p, lm.positions[i]) do moved = true
	testing.expect(t, moved, "the loaded pose moves its weighted points")
}
