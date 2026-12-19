// SPDX-License-Identifier: GPL-2.0-or-later
// Animation by keys on bones: Key and Delete key, the poses between keys, two-bone IK, the scene
// file's key lines, and the frames baked for Quake's model formats.
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:scenefile"

// A box with an arm: Shoulder at the origin, Elbow one up, Hand two up; every point follows Hand.
@(private = "file")
arm_scene :: proc(s: ^scene.Scene) -> scene.Mesh_ID {
	m := scene.mesh_box({0.2, 0.2, 0.2})
	append(&m.bones, rig_bone("Shoulder", -1, {0, 0, 0}), rig_bone("Elbow", 0, {0, 1, 0}), rig_bone("Hand", 1, {0, 2, 0}))
	for _ in m.positions do append(&m.skin, scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {1, 0, 0, 0}})
	return rig_add_test_mesh(s, m)
}

@(private = "file")
joint :: proc(m: ^scene.Mesh, bone: int) -> scene.Vec3 { return scene.bone_posed_world(m^)[bone][3].xyz }

@(test)
keys_pose_the_frames_between_them :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := arm_scene(&s)
	m := scene.find_mesh(&s, id)
	testing.expect(t, scene.mesh_last_key(m^) == -1, "a new model has no keys")

	testing.expect(t, scene.mesh_set_key(&s, &h, id, 0) && h.at == 1, "Key at frame 0 is one undo step")
	m = scene.find_mesh(&s, id)
	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	m.bones[0].turn = quarter
	m.bones[0].move = {1, 0, 0}
	testing.expect(t, scene.mesh_set_key(&s, &h, id, 10) && h.at == 2, "Key at frame 10")
	m = scene.find_mesh(&s, id)
	testing.expect(t, len(m.keys) == 6 && scene.mesh_last_key(m^) == 10, "each Key keeps every bone")

	scene.mesh_pose_at(m, 5)
	half := linalg.quaternion_angle_axis_f32(math.PI / 4, {0, 0, 1})
	testing.expectf(t, rig_quat_near(m.bones[0].turn, half), "halfway, the turn is half: %v", m.bones[0].turn)
	testing.expect(t, rig_near(m.bones[0].move, {0.5, 0, 0}), "halfway, the move is half")
	testing.expect(t, len(m.posed) == len(m.positions), "the points follow the pose")
	scene.mesh_pose_at(m, 25)
	testing.expect(t, rig_quat_near(m.bones[0].turn, quarter), "after the last key a bone holds it")
	scene.mesh_pose_at(m, 0)
	testing.expect(t, m.bones[0].turn == 1 && m.bones[0].move == {}, "frame 0 is the first key")

	// Keying again at a frame replaces what was there.
	m.bones[2].move = {0, 0, 3}
	testing.expect(t, scene.mesh_set_key(&s, &h, id, 10), "Key again at frame 10")
	m = scene.find_mesh(&s, id)
	testing.expect(t, len(m.keys) == 6, "a frame keeps one key per bone")

	testing.expect(t, scene.mesh_delete_key(&s, &h, id, 10), "Delete key")
	m = scene.find_mesh(&s, id)
	testing.expect(t, scene.mesh_last_key(m^) == 0 && !scene.mesh_has_key_at(m^, 10), "frame 10 has no keys now")
	testing.expect(t, !scene.mesh_delete_key(&s, &h, id, 7), "deleting where there is no key does nothing")
	testing.expect(t, scene.undo(&s, &h) && scene.mesh_last_key(scene.find_mesh(&s, id)^) == 10, "undo brings the keys back")

	// Deleting a bone takes its keys and renumbers the later bones' keys.
	testing.expect(t, scene.mesh_delete_bone(&s, &h, id, 1), "delete the elbow")
	m = scene.find_mesh(&s, id)
	for k in m.keys do testing.expectf(t, k.bone >= 0 && k.bone < len(m.bones), "key bone %d is a bone", k.bone)
	testing.expect(t, len(m.keys) == 4, "the elbow's keys went with it")
}

@(test)
ik_pulls_the_hand_and_the_arm_follows :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	id := arm_scene(&s)
	m := scene.find_mesh(&s, id)
	testing.expect(t, scene.bone_is_ik_end(m^, 2) && !scene.bone_is_ik_end(m^, 1) && !scene.bone_is_ik_end(m^, 0), "only the hand is an end with two bones above")
	for target in ([?]scene.Vec3{{1, 1, 0}, {0.5, 0.2, 0.8}, {-1.2, 1.1, 0.3}}) {
		testing.expect(t, scene.ik_two_bone(m, 2, target), "IK runs")
		testing.expectf(t, linalg.length(joint(m, 2) - target) < 1e-3, "the hand reaches %v (at %v)", target, joint(m, 2))
		testing.expectf(t, abs(linalg.length(joint(m, 1) - joint(m, 0)) - 1) < 1e-4, "the upper arm keeps its length")
	}
	// Out of reach: the arm points straight at it.
	far := scene.Vec3{5, 0, 0}
	testing.expect(t, scene.ik_two_bone(m, 2, far), "IK runs out of reach")
	hand := joint(m, 2)
	testing.expectf(t, linalg.length(hand - {2, 0, 0}) < 1e-2, "the hand stops at full reach towards it (%v)", hand)
	testing.expect(t, !scene.ik_two_bone(m, 1, {0, 0, 0}), "the elbow has one bone above: no IK")
}

@(test)
keys_go_through_the_scene_file :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := arm_scene(&s)
	m := scene.find_mesh(&s, id)
	m.source = strings.clone("arm.glb")
	turn := linalg.quaternion_angle_axis_f32(0.7, {1, 0, 0})
	m.bones[1].turn = turn
	scene.mesh_set_key(&s, &h, id, 4)
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "  key 4 Elbow "), "a key line is written")

	fresh: scene.Scene
	defer scene.destroy(&fresh)
	fid := arm_scene(&fresh)
	lines := 0
	for raw in strings.split(text, "\n", context.temp_allocator) {
		line := strings.trim_space(raw)
		if !strings.has_prefix(line, "key ") do continue
		lines += 1
		ok, msg := scenefile.apply_pose_line(line, &fresh, 0)
		if msg != "" do delete(msg)
		testing.expectf(t, ok, "the key line reads back: %s", line)
		// Read twice (two nodes showing one model): still one key per bone and frame.
		ok2, msg2 := scenefile.apply_pose_line(line, &fresh, 0)
		if msg2 != "" do delete(msg2)
		testing.expect(t, ok2, "and again")
	}
	testing.expect(t, lines == 3, "one key line per bone")
	fm := scene.find_mesh(&fresh, fid)
	testing.expect(t, len(fm.keys) == 3, "three keys, none doubled")
	for k in fm.keys do if k.bone == 1 do testing.expect(t, k.frame == 4 && rig_quat_near(k.turn, turn), "the elbow's key is back")
	ok, msg := scenefile.apply_pose_line("key x Elbow 0 0 0 1 0 0 0", &fresh, 0)
	defer delete(msg)
	testing.expect(t, !ok && msg != "", "a key line without a frame number is refused with a message")
}

@(test)
a_keyed_model_exports_baked_frames :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := arm_scene(&s)
	scene.mesh_set_key(&s, &h, id, 0)
	m := scene.find_mesh(&s, id)
	m.bones[0].move = {2, 0, 0}
	scene.mesh_set_key(&s, &h, id, 3)
	m = scene.find_mesh(&s, id)

	baked := scene.mesh_bake_keys(m^)
	defer scene.mesh_destroy(&baked)
	testing.expect(t, len(baked.frames) == 3, "frames 0 to 3: positions plus three frames")
	testing.expect(t, rig_near(baked.positions[0], m.positions[0]), "frame 0 is the pose at the first key")
	testing.expect(t, rig_near(baked.frames[2][0], m.positions[0] + {2, 0, 0}), "the last frame is the last key's pose")
	testing.expect(t, rig_near(baked.frames[0][0], m.positions[0] + {2.0 / 3, 0, 0}), "frame 1 is a third of the way")

	path := strings.concatenate({test_temp_path(t), "/arm.md2"}, context.temp_allocator)
	testing.expect(t, meshio.save_mesh(path, m^), "the keyed model saves as MD2")
	back, ok, message := meshio.load_mesh(path)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "and opens: %s", message)
	testing.expectf(t, len(back.frames) == 3, "with its 4 frames (%d extra)", len(back.frames))
	testing.expect(t, len(m.keys) == 6 && len(m.frames) == 0, "the model itself keeps its keys and no frames")
}
