// SPDX-License-Identifier: GPL-2.0-or-later
// Animation by keys on bones: a pose is kept at a frame, and the poses between keys are worked
// out from them. Frames are counted at the 10 a second Play uses. Whole-mesh frames (imported
// models, Mesh.frames) are separate and unchanged; exports that need frames bake them from keys.
package scene

import "core:math"
import "core:math/linalg"
import "core:slice"

// How the stretch after a key runs to the next one. Smooth is the zero value, so keys from before
// kinds existed are Smooth.
Key_Kind :: enum u8 {
	Smooth,   // a curve through the keys around it
	Linear,   // a straight blend
	Step,     // hold until the next key
	Flat,     // ease out of this key and into the next, never past either
}
KEY_KIND_NAMES := [Key_Kind]string{.Smooth = "Smooth", .Linear = "Linear", .Step = "Step", .Flat = "Flat"}
KEY_KIND_WORDS := [Key_Kind]string{.Smooth = "smooth", .Linear = "linear", .Step = "step", .Flat = "flat"}

// One bone's pose at one frame.
Bone_Key :: struct {
	bone:  int,   // place in Mesh.bones
	frame: int,
	turn:  quaternion128,
	move:  Vec3,
	kind:  Key_Kind,
}

// The last frame with a key, or -1 when there are none.
mesh_last_key :: proc(m: Mesh) -> int {
	last := -1
	for k in m.keys do last = max(last, k.frame)
	return last
}

// How many frames one play-through has: frame 0 to the last key, and with Loop on also the gap in
// which the pose blends back to the first key (as long as the last stretch). 0 without keys.
mesh_anim_frames :: proc(m: Mesh) -> int {
	last := mesh_last_key(m)
	if last < 0 do return 0
	if !m.loop do return last + 1
	before := -1   // the key frame before the last one
	for k in m.keys do if k.frame < last do before = max(before, k.frame)
	return last + (last - before if before >= 0 else 1)
}

// The kind of the keys at `frame` (they share one), and whether there are any.
mesh_key_kind_at :: proc(m: Mesh, frame: int) -> (kind: Key_Kind, ok: bool) {
	for k in m.keys do if k.frame == frame do return k.kind, true
	return .Smooth, false
}

// The kind button: the keys at `frame` take the next kind. One undo step; false without keys there.
mesh_cycle_key_kind :: proc(s: ^Scene, h: ^History, id: Mesh_ID, frame: int) -> bool {
	m := find_mesh(s, id)
	if m == nil do return false
	kind, ok := mesh_key_kind_at(m^, frame)
	if !ok do return false
	next := Key_Kind((int(kind) + 1) % len(Key_Kind))
	before := mesh_edit_begin(s, id)
	for &k in m.keys do if k.frame == frame do k.kind = next
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

// Loop on or off. One undo step.
mesh_set_loop :: proc(s: ^Scene, h: ^History, id: Mesh_ID, on: bool) -> bool {
	m := find_mesh(s, id)
	if m == nil || m.loop == on do return false
	before := mesh_edit_begin(s, id)
	m.loop = on
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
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
	kind, _ := mesh_key_kind_at(m^, frame)   // keying again keeps the frame's kind
	drop_keys_at(m, frame)
	for b, i in m.bones do append(&m.keys, Bone_Key{bone = i, frame = frame, turn = b.turn, move = b.move, kind = kind})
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

// Pose the bones as they are at `frame`, between the keys around it, each stretch shaped by the kind
// of the key that starts it. Before the first or after the last key a bone holds that key; with
// Loop on the frame wraps round the play-through and the last key blends back to the first. Bones
// without keys keep their pose. Looking at a frame is not an undo step.
mesh_pose_at :: proc(m: ^Mesh, frame: f32) {
	if m == nil || len(m.keys) == 0 do return
	f := frame
	period := f32(mesh_anim_frames(m^))
	if m.loop && period > 0 do f -= period * math.floor(f / period)
	list := make([dynamic]Bone_Key, context.temp_allocator)
	for &b, bi in m.bones {
		clear(&list)
		for k in m.keys do if k.bone == bi do append(&list, k)
		n := len(list)
		if n == 0 do continue
		slice.sort_by(list[:], proc(a, b: Bone_Key) -> bool { return a.frame < b.frame })
		// The key at place i, any whole number of play-throughs away when looping.
		at :: proc(list: []Bone_Key, i: int, loop: bool, period: f32) -> (k: Bone_Key, frame: f32, ok: bool) {
			n := len(list)
			if !loop && (i < 0 || i >= n) do return {}, 0, false
			laps := i / n if i >= 0 else -((n - 1 - i) / n)
			k = list[i - laps * n]
			return k, f32(k.frame) + f32(laps) * period, true
		}
		i := -1
		for k, ki in list do if f32(k.frame) <= f do i = ki
		loop := m.loop && n > 1
		if !loop && (i < 0 || i == n - 1) {
			hold := list[max(i, 0)]
			b.turn, b.move = hold.turn, hold.move
			continue
		}
		a, fa, _ := at(list[:], i, loop, period)
		z, fz, _ := at(list[:], i + 1, loop, period)
		t := (f - fa) / (fz - fa) if fz > fa else 0
		switch a.kind {
		case .Step:
			t = 0
		case .Flat:
			t = t * t * (3 - 2 * t)
		case .Linear:
		case .Smooth:
			// Catmull-Rom through the keys either side; past an end, a straight line carries on.
			p, _, pok := at(list[:], i - 1, loop, period)
			q, _, qok := at(list[:], i + 2, loop, period)
			mp := p.move if pok else 2 * a.move - z.move
			mq := q.move if qok else 2 * z.move - a.move
			b.move = catmull(mp, a.move, z.move, mq, t)
			qa := quat_vec(a.turn)
			qz := same_side(quat_vec(z.turn), qa)
			qp := same_side(quat_vec(p.turn), qa) if pok else 2 * qa - qz
			qq := same_side(quat_vec(q.turn), qz) if qok else 2 * qz - qa
			v := linalg.normalize0(catmull(qp, qa, qz, qq, t))
			b.turn = quaternion(x = v.x, y = v.y, z = v.z, w = v.w) if v != {} else a.turn
			continue
		}
		b.turn = linalg.normalize(linalg.quaternion_slerp(a.turn, z.turn, t))
		b.move = a.move + (z.move - a.move) * t
	}
	mesh_pose_update(m)
}

@(private = "file")
catmull :: proc(p0, p1, p2, p3: $T, t: f32) -> T {
	t2, t3 := t * t, t * t * t
	return 0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3)
}

@(private = "file")
quat_vec :: proc(q: quaternion128) -> [4]f32 { return {q.x, q.y, q.z, q.w} }

// q or -q (the same turn), whichever is on ref's side, so blends go the short way.
@(private = "file")
same_side :: proc(q, ref: [4]f32) -> [4]f32 { return q if linalg.dot(q, ref) >= 0 else -q }

// A copy of the model with its keys baked into whole-mesh frames, one per frame of a play-through
// (mesh_anim_frames), for the formats that store frames (MD2, MD3, MDL): `positions` is frame 0. A model
// without keys is copied as it is. Free it with mesh_destroy.
mesh_bake_keys :: proc(m: Mesh) -> Mesh {
	out := mesh_clone(m)
	count := mesh_anim_frames(m)
	if count <= 0 do return out
	baked := make([dynamic][dynamic]Vec3, 0, count)
	for f in 0 ..< count {
		mesh_pose_at(&out, f32(f))
		frame := make([dynamic]Vec3, 0, len(out.positions))
		append(&frame, ..mesh_points(out))
		append(&baked, frame)
	}
	for &f in out.frames do delete(f)
	clear(&out.frames)
	for name in out.frame_names do delete(name)
	clear(&out.frame_names)
	clear(&out.frame_loops)
	copy(out.positions[:], baked[0][:])
	delete(baked[0])
	for i in 1 ..< len(baked) do append(&out.frames, baked[i])
	delete(baked)
	// shortcut: tags hold their first place in every baked frame; make them follow a bone if MD3 attachments need it.
	for &tag in out.tags {
		if len(tag.frames) == 0 do continue
		first := tag.frames[0]
		resize(&tag.frames, count)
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
