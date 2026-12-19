// SPDX-License-Identifier: GPL-2.0-or-later
// Animation by keys on bones: a pose is kept at a frame, and the poses between keys are worked
// out from them. Frames are counted at the 10 a second Play uses. Whole-mesh frames (imported
// models, Mesh.frames) are separate and unchanged; exports that need frames bake them from keys.
package scene

import "core:math"
import "core:math/linalg"
import "core:slice"

// One bone's pose at one frame.
Bone_Key :: struct {
	bone:  int,   // place in Mesh.bones
	frame: int,
	turn:  quaternion128,
	move:  Vec3,
}

// The last frame with a key, or -1 when there are none.
mesh_last_key :: proc(m: Mesh) -> int {
	last := -1
	for k in m.keys do last = max(last, k.frame)
	return last
}

mesh_has_key_at :: proc(m: Mesh, frame: int) -> bool {
	for k in m.keys do if k.frame == frame do return true
	return false
}

// Key: keep every bone's current pose at `frame` (replacing keys already there). One undo step.
mesh_set_key :: proc(s: ^Scene, h: ^History, id: Mesh_ID, frame: int) -> bool {
	m := find_mesh(s, id)
	if m == nil || len(m.bones) == 0 || frame < 0 do return false
	before := mesh_edit_begin(s, id)
	drop_keys_at(m, frame)
	for b, i in m.bones do append(&m.keys, Bone_Key{bone = i, frame = frame, turn = b.turn, move = b.move})
	slice.sort_by(m.keys[:], proc(a, b: Bone_Key) -> bool { return a.frame < b.frame || (a.frame == b.frame && a.bone < b.bone) })
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

// Delete key: forget the keys at `frame`. One undo step; false when there were none.
mesh_delete_key :: proc(s: ^Scene, h: ^History, id: Mesh_ID, frame: int) -> bool {
	m := find_mesh(s, id)
	if m == nil || !mesh_has_key_at(m^, frame) do return false
	before := mesh_edit_begin(s, id)
	drop_keys_at(m, frame)
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

@(private = "file")
drop_keys_at :: proc(m: ^Mesh, frame: int) {
	kept := 0
	for k in m.keys {
		if k.frame == frame do continue
		m.keys[kept] = k
		kept += 1
	}
	resize(&m.keys, kept)
}

// Pose the bones as they are at `frame`, between the keys around it: turns blend along the
// shortest way, moves in a straight line, and before the first or after the last key a bone holds
// that key. Bones without keys keep their pose. Looking at a frame is not an undo step.
mesh_pose_at :: proc(m: ^Mesh, frame: f32) {
	if m == nil || len(m.keys) == 0 do return
	for &b, bi in m.bones {
		prev, next := -1, -1
		for k, ki in m.keys {
			if k.bone != bi do continue
			if f32(k.frame) <= frame && (prev < 0 || k.frame > m.keys[prev].frame) do prev = ki
			if f32(k.frame) >= frame && (next < 0 || k.frame < m.keys[next].frame) do next = ki
		}
		if prev < 0 && next < 0 do continue
		if prev < 0 do prev = next
		if next < 0 do next = prev
		a, z := m.keys[prev], m.keys[next]
		t: f32 = 0
		if z.frame > a.frame do t = (frame - f32(a.frame)) / f32(z.frame - a.frame)
		b.turn = linalg.normalize(linalg.quaternion_slerp(a.turn, z.turn, t))
		b.move = a.move + (z.move - a.move) * t
	}
	mesh_pose_update(m)
}

// A copy of the model with its keys baked into whole-mesh frames, one per frame from 0 to the
// last key, for the formats that store frames (MD2, MD3, MDL): `positions` is frame 0. A model
// without keys is copied as it is. Free it with mesh_destroy.
mesh_bake_keys :: proc(m: Mesh) -> Mesh {
	out := mesh_clone(m)
	last := mesh_last_key(m)
	if last < 0 do return out
	baked := make([dynamic][dynamic]Vec3, 0, last + 1)
	for f in 0 ..= last {
		mesh_pose_at(&out, f32(f))
		frame := make([dynamic]Vec3, 0, len(out.positions))
		append(&frame, ..mesh_points(out))
		append(&baked, frame)
	}
	for &f in out.frames do delete(f)
	clear(&out.frames)
	for name in out.frame_names do delete(name)
	clear(&out.frame_names)
	copy(out.positions[:], baked[0][:])
	delete(baked[0])
	for i in 1 ..< len(baked) do append(&out.frames, baked[i])
	delete(baked)
	// shortcut: tags hold their first place in every baked frame; make them follow a bone if MD3 attachments need it.
	for &tag in out.tags {
		if len(tag.frames) == 0 do continue
		first := tag.frames[0]
		resize(&tag.frames, last + 1)
		for &tf in tag.frames[1:] do tf = first
	}
	out.shown = 0
	clear(&out.posed)
	return out
}

// Two-bone IK: pull the joint of `end` (a hand or foot) towards `target` (mesh space) by turning
// its parent (the elbow or knee) and grandparent (the shoulder or hip). The bend stays in the
// plane the three joints make; a target out of reach gets the arm pointing straight at it.
// Changes the pose only (callers record it for undo); false when `end` has no two bones above it.
ik_two_bone :: proc(m: ^Mesh, end: int, target: Vec3) -> bool {
	if m == nil || end < 0 || end >= len(m.bones) do return false
	mid := m.bones[end].parent
	if mid < 0 do return false
	root := m.bones[mid].parent
	if root < 0 do return false
	joint :: proc(m: ^Mesh, i: int) -> Vec3 { return bone_posed_world(m^)[i][3].xyz }
	g, p, b := joint(m, root), joint(m, mid), joint(m, end)
	a, c := linalg.length(p - g), linalg.length(b - p)
	if a < 1e-6 || c < 1e-6 do return false
	reach := clamp(linalg.length(target - g), abs(a - c) + 1e-4, a + c - 1e-4)
	// Bend at the middle joint until the root-to-end distance is `reach` (law of cosines).
	if a + c - 1e-4 > abs(a - c) + 1e-4 {
		u, v := g - p, b - p
		axis := linalg.cross(u, v)
		if linalg.length(axis) < 1e-6 do axis = linalg.cross(u, target - g)       // straight arm: bend towards the target
		if linalg.length(axis) < 1e-6 do axis = linalg.cross(u, Vec3{0, 0, 1})
		if linalg.length(axis) < 1e-6 do axis = linalg.cross(u, Vec3{1, 0, 0})
		now := math.acos(clamp(linalg.dot(u, v) / (a * c), -1, 1))
		want := math.acos(clamp((a * a + c * c - reach * reach) / (2 * a * c), -1, 1))
		pose_turn_bone(m, mid, axis, want - now)
	}
	// Then swing the root so the end points at the target.
	b = joint(m, end)
	from, to := b - g, target - g
	axis := linalg.cross(from, to)
	if linalg.length(axis) > 1e-7 {
		angle := math.atan2(linalg.length(axis), linalg.dot(from, to))
		pose_turn_bone(m, root, axis, angle)
	}
	return true
}

// Whether dragging this bone pulls it by IK: an end bone (no children) with two bones above it.
bone_is_ik_end :: proc(m: Mesh, bone: int) -> bool {
	if bone < 0 || bone >= len(m.bones) do return false
	mid := m.bones[bone].parent
	if mid < 0 || m.bones[mid].parent < 0 do return false
	for o in m.bones do if o.parent == bone do return false
	return true
}
