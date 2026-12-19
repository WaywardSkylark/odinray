// SPDX-License-Identifier: GPL-2.0-or-later
// Editing a rig: bones, weights and poses. Poses can be saved as animation frames.
package scene

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"

// Translation of a matrix, written through the point it puts at the origin so the matrix layout
// stays the math library's business.
@(private)
matrix_translation :: proc(m: Mat4) -> Vec3 {
	return (m * [4]f32{0, 0, 0, 1}).xyz
}

// Where a bone's joint sits in the mesh's rest space.
bone_joint_rest :: proc(m: Mesh, bone: int) -> Vec3 {
	if bone < 0 || bone >= len(m.bones) do return {}
	return matrix_translation(m.bones[bone].rest)
}

// Where a bone's joint sits in the mesh's current pose.
bone_joint_posed :: proc(m: Mesh, bone: int) -> Vec3 {
	if bone < 0 || bone >= len(m.bones) do return {}
	world := bone_posed_world(m)
	return matrix_translation(world[bone])
}

// Add a bone under `parent` (or a root with -1) at `joint` in the mesh's rest space.
// An empty name gets the first free "Bone N". One undo step; returns the new index or -1.
mesh_add_bone :: proc(s: ^Scene, h: ^History, id: Mesh_ID, parent: int, joint: Vec3, name := "") -> int {
	m := find_mesh(s, id)
	if m == nil do return -1
	if parent < -1 || parent >= len(m.bones) do return -1
	new_name: string
	if name == "" {
		n := 1
		for {
			candidate := fmt.tprintf("Bone %d", n)
			used := false
			for b in m.bones {
				if b.name == candidate {
					used = true
					break
				}
			}
			if !used {
				new_name = strings.clone(candidate)
				break
			}
			n += 1
		}
	} else {
		new_name = strings.clone(name)
	}
	before := mesh_edit_begin(s, id)
	append(&m.bones, Mesh_Bone{
		name = new_name,
		parent = parent,
		rest = linalg.matrix4_translate(joint),
		turn = quaternion(w = 1, x = 0, y = 0, z = 0),
		move = {},
	})
	index := len(m.bones) - 1
	mesh_pose_update(m)
	mesh_edit_commit(s, h, id, before)
	return index
}

// Remove a bone: its children take its place under its parent, its skin weights go to its parent
// (or are dropped for a root), and the remaining slots are merged and normalized. One undo step.
mesh_delete_bone :: proc(s: ^Scene, h: ^History, id: Mesh_ID, bone: int) -> bool {
	m := find_mesh(s, id)
	if m == nil || bone < 0 || bone >= len(m.bones) do return false
	before := mesh_edit_begin(s, id)
	old_count := len(m.bones)
	new_parent := m.bones[bone].parent
	if new_parent > bone do new_parent -= 1
	for i in 0 ..< old_count {
		if i == bone do continue
		p := m.bones[i].parent
		if p == bone {
			p = new_parent
		} else if p > bone {
			p -= 1
		}
		m.bones[i].parent = p
	}
	for &skin in m.skin {
		slot_bone: [4]int = {-1, -1, -1, -1}
		slot_weight: [4]f32
		count := 0
		for k in 0 ..< 4 {
			w := skin.weight[k]
			if w <= 0 do continue
			b := int(skin.bone[k])
			if b < 0 || b >= old_count do continue
			if b == bone {
				if new_parent < 0 do continue
				b = new_parent
			} else if b > bone {
				b -= 1
			}
			merged := -1
			for j in 0 ..< count {
				if slot_bone[j] == b {
					merged = j
					break
				}
			}
			if merged >= 0 {
				slot_weight[merged] += w
			} else if count < 4 {
				slot_bone[count] = b
				slot_weight[count] = w
				count += 1
			}
		}
		total: f32
		for j in 0 ..< count do total += slot_weight[j]
		skin = {}
		if total > 0 {
			for j in 0 ..< count {
				skin.bone[j] = u16(slot_bone[j])
				skin.weight[j] = slot_weight[j] / total
			}
		}
	}
	// Its keys go with it; later bones' keys move down one place.
	kept := 0
	for k in m.keys {
		if k.bone == bone do continue
		m.keys[kept] = k
		if k.bone > bone do m.keys[kept].bone -= 1
		kept += 1
	}
	resize(&m.keys, kept)
	delete(m.bones[bone].name)
	ordered_remove(&m.bones, bone)
	if len(m.bones) == 0 do clear(&m.skin)
	mesh_pose_update(m)
	mesh_edit_commit(s, h, id, before)
	return true
}

// Rename a bone as one undo step. An empty or unchanged name does nothing and returns false.
mesh_rename_bone :: proc(s: ^Scene, h: ^History, id: Mesh_ID, bone: int, name: string) -> bool {
	m := find_mesh(s, id)
	if m == nil || bone < 0 || bone >= len(m.bones) do return false
	if name == "" || m.bones[bone].name == name do return false
	before := mesh_edit_begin(s, id)
	delete(m.bones[bone].name)
	m.bones[bone].name = strings.clone(name)
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

@(private)
point_segment_distance :: proc(p, a, b: Vec3) -> f32 {
	ab := b - a
	denom := linalg.dot(ab, ab)
	if denom <= 1e-20 do return linalg.length(p - a)
	t := clamp(linalg.dot(p - a, ab) / denom, 0, 1)
	return linalg.length(p - (a + ab * t))
}

@(private)
bone_point_distance :: proc(p: Vec3, bone: int, joints: []Vec3, bones: []Mesh_Bone) -> f32 {
	best := f32(0)
	have_child := false
	for child, j in bones {
		if child.parent != bone do continue
		d := point_segment_distance(p, joints[bone], joints[j])
		if !have_child || d < best {
			best = d
			have_child = true
		}
	}
	if !have_child do return linalg.length(p - joints[bone])
	return best
}

// Automatic weights fill each point's skin from its two nearest bones.
// A bone's distance is to the segments from its joint to each child's joint, or to its own joint for a leaf.
mesh_auto_weights :: proc(s: ^Scene, h: ^History, id: Mesh_ID) -> bool {
	m := find_mesh(s, id)
	if m == nil || len(m.bones) == 0 do return false
	before := mesh_edit_begin(s, id)
	joints := make([]Vec3, len(m.bones), context.temp_allocator)
	for b, i in m.bones do joints[i] = bone_joint_rest(m^, i)
	resize(&m.skin, len(m.positions))
	// Weight is 1/(d*d + 1e-8) for each of the two nearest bones, normalized to sum to 1.
	for p, pi in m.positions {
		best0, best1 := -1, -1
		d0, d1: f32
		for b in 0 ..< len(m.bones) {
			d := bone_point_distance(p, b, joints, m.bones[:])
			if best0 < 0 || d < d0 {
				best1, d1 = best0, d0
				best0, d0 = b, d
			} else if best1 < 0 || d < d1 {
				best1, d1 = b, d
			}
		}
		skin: Mesh_Skin
		skin.bone[0] = u16(best0)
		if best1 >= 0 {
			a := f32(1) / (d0 * d0 + 1e-8)
			b := f32(1) / (d1 * d1 + 1e-8)
			total := a + b
			if total > 0 && !math.is_nan(total) {
				skin.weight[0] = a / total
				skin.weight[1] = b / total
			} else {
				skin.weight[0] = 0.5
				skin.weight[1] = 0.5
			}
			skin.bone[1] = u16(best1)
		} else {
			skin.weight[0] = 1
		}
		m.skin[pi] = skin
	}
	mesh_pose_update(m)
	mesh_edit_commit(s, h, id, before)
	return true
}

// Put one bone back to its rest pose (identity turn, no move) as one undo step.
mesh_reset_bone :: proc(s: ^Scene, h: ^History, id: Mesh_ID, bone: int) -> bool {
	m := find_mesh(s, id)
	if m == nil || bone < 0 || bone >= len(m.bones) do return false
	b := &m.bones[bone]
	if b.turn == 1 && b.move == {} do return true
	before := mesh_edit_begin(s, id)
	m.bones[bone].turn = quaternion(w = 1, x = 0, y = 0, z = 0)
	m.bones[bone].move = {}
	mesh_pose_update(m)
	mesh_edit_commit(s, h, id, before)
	return true
}

// Put every bone back to its rest pose as one undo step.
mesh_reset_pose :: proc(s: ^Scene, h: ^History, id: Mesh_ID) -> bool {
	m := find_mesh(s, id)
	if m == nil || len(m.bones) == 0 do return false
	posed := false
	for b in m.bones {
		if b.turn != 1 || b.move != {} {
			posed = true
			break
		}
	}
	if !posed do return true
	before := mesh_edit_begin(s, id)
	for &b in m.bones {
		b.turn = quaternion(w = 1, x = 0, y = 0, z = 0)
		b.move = {}
	}
	mesh_pose_update(m)
	mesh_edit_commit(s, h, id, before)
	return true
}

// Append the current posed points (or the rest points when unposed) as a new animation frame.
// Existing frames and the shown frame stay put. One undo step.
mesh_keep_pose_as_frame :: proc(s: ^Scene, h: ^History, id: Mesh_ID) -> bool {
	m := find_mesh(s, id)
	if m == nil do return false
	if mesh_is_posed(m^) && len(m.skin) > 0 && len(m.posed) != len(m.positions) do mesh_pose_update(m)
	before := mesh_edit_begin(s, id)
	src := m.positions[:]
	if mesh_is_posed(m^) && len(m.posed) == len(m.positions) && len(m.posed) > 0 {
		src = m.posed[:]
	}
	frame := make([dynamic]Vec3)
	append(&frame, ..src)
	append(&m.frames, frame)
	if len(m.frame_names) > 0 {
		total := 1 + len(m.frames)
		for len(m.frame_names) < total - 1 {
			append(&m.frame_names, fmt.aprintf("Frame %d", len(m.frame_names)))
		}
		if len(m.frame_names) < total {
			append(&m.frame_names, fmt.aprintf("Pose %d", len(m.frames)))
		}
		for len(m.frame_names) > total {
			delete(m.frame_names[len(m.frame_names) - 1])
			resize(&m.frame_names, len(m.frame_names) - 1)
		}
	}
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

// Turn a bone about its joint around an axis given in mesh space. The axis is normalized and the
// turn is added on to the bone's current pose in the bone's own axes, taking parents into account.
pose_turn_bone :: proc(m: ^Mesh, bone: int, axis_mesh: Vec3, angle: f32) -> bool {
	if m == nil || bone < 0 || bone >= len(m.bones) do return false
	axis_len := linalg.length(axis_mesh)
	if axis_len < 1e-8 || math.is_nan(axis_len) || math.is_inf(axis_len, 0) do return false
	axis := axis_mesh / axis_len
	world := bone_posed_world(m^)
	parent_pose := linalg.MATRIX4F32_IDENTITY
	p := m.bones[bone].parent
	if p >= 0 && p < bone do parent_pose = world[p] * linalg.inverse(m.bones[p].rest)
	frame := parent_pose * m.bones[bone].rest
	inv_frame := linalg.inverse(frame)
	local := (inv_frame * [4]f32{axis.x, axis.y, axis.z, 0}).xyz
	local_len := linalg.length(local)
	if local_len < 1e-8 do return false
	local /= local_len
	q := linalg.quaternion_angle_axis_f32(angle, local)
	m.bones[bone].turn = linalg.quaternion_mul_quaternion(q, m.bones[bone].turn)
	mesh_pose_update(m)
	return true
}

// Move a root bone by a mesh-space offset, converted into the bone's own rest axes.
pose_move_root :: proc(m: ^Mesh, bone: int, delta_mesh: Vec3) -> bool {
	if m == nil || bone < 0 || bone >= len(m.bones) do return false
	if m.bones[bone].parent >= 0 do return false
	inv_rest := linalg.inverse(m.bones[bone].rest)
	local := (inv_rest * [4]f32{delta_mesh.x, delta_mesh.y, delta_mesh.z, 0}).xyz
	m.bones[bone].move += local
	mesh_pose_update(m)
	return true
}

// One pose drag. Fields are an implementation detail; callers only keep the value alive between
// begin, record, and end/cancel.
Pose_Stroke :: struct {
	mesh:    Mesh_ID,
	changes: [dynamic]Pose_Change,
}

@(private)
pose_stroke_seen :: proc(stroke: ^Pose_Stroke, bone: int) -> bool {
	if stroke == nil do return false
	for c in stroke.changes do if c.bone == bone do return true
	return false
}

@(private)
pose_stroke_free :: proc(stroke: ^Pose_Stroke) {
	if stroke == nil do return
	delete(stroke.changes)
	stroke^ = {}
}

// Start a pose stroke on one mesh. Nothing in the scene changes until the bones are posed.
pose_stroke_begin :: proc(s: ^Scene, id: Mesh_ID) -> (stroke: Pose_Stroke, ok: bool) {
	if s == nil do return stroke, false
	if find_mesh(s, id) == nil do return stroke, false
	stroke.mesh = id
	return stroke, true
}

// Remember the current turn/move of a bone before it is posed; repeating a bone keeps its first
// recorded values so one drag is one undo step.
pose_stroke_record :: proc(s: ^Scene, stroke: ^Pose_Stroke, bone: int) -> bool {
	if s == nil || stroke == nil do return false
	if stroke.mesh == 0 do return false
	m := find_mesh(s, stroke.mesh)
	if m == nil || bone < 0 || bone >= len(m.bones) do return false
	if pose_stroke_seen(stroke, bone) do return true
	append(&stroke.changes, Pose_Change{
		bone = bone,
		turn_before = m.bones[bone].turn,
		turn_after = m.bones[bone].turn,
		move_before = m.bones[bone].move,
		move_after = m.bones[bone].move,
	})
	return true
}

// Finish a pose stroke as one undo step holding only the bones whose pose changed, never a mesh
// copy. An empty or unchanged stroke frees itself and adds no step.
pose_stroke_end :: proc(s: ^Scene, h: ^History, stroke: ^Pose_Stroke) -> bool {
	if stroke == nil do return false
	if s == nil || h == nil || stroke.mesh == 0 {
		pose_stroke_free(stroke)
		return false
	}
	m := find_mesh(s, stroke.mesh)
	if m == nil {
		pose_stroke_free(stroke)
		return false
	}
	count := 0
	for &c in stroke.changes {
		if c.bone < 0 || c.bone >= len(m.bones) {
			pose_stroke_free(stroke)
			return false
		}
		c.turn_after = m.bones[c.bone].turn
		c.move_after = m.bones[c.bone].move
		if c.turn_before != c.turn_after || c.move_before != c.move_after do count += 1
	}
	if count == 0 {
		pose_stroke_free(stroke)
		return false
	}
	changes := make([]Pose_Change, count)
	i := 0
	for c in stroke.changes {
		if c.turn_before != c.turn_after || c.move_before != c.move_after {
			changes[i] = c
			i += 1
		}
	}
	mesh_id := stroke.mesh
	pose_stroke_free(stroke)
	drop_undone(h)
	append(&h.edits, Edit{is_pose = true, mesh = mesh_id, pose_changes = changes})
	h.at += 1
	history_trim(h, UNDO_MESH_BUDGET)
	touch(s)
	return true
}

// Abandon a pose stroke: put every recorded bone back and refresh the live pose, then free.
pose_stroke_cancel :: proc(s: ^Scene, stroke: ^Pose_Stroke) {
	if stroke == nil do return
	if s != nil && stroke.mesh != 0 && len(stroke.changes) > 0 {
		if m := find_mesh(s, stroke.mesh); m != nil {
			restored := false
			for c in stroke.changes {
				if c.bone < 0 || c.bone >= len(m.bones) do continue
				m.bones[c.bone].turn = c.turn_before
				m.bones[c.bone].move = c.move_before
				restored = true
			}
			if restored {
				m.version += 1
				if m.shown < 0 {
					clear(&m.posed)
				} else {
					mesh_pose_refresh(m)
				}
				touch(s)
			}
		}
	}
	pose_stroke_free(stroke)
}
