// SPDX-License-Identifier: GPL-2.0-or-later
// Rigging: bones that turn parts of a mesh, and how much each point follows each bone.
// `positions` stays the unposed (rest) shape that editing works on; a pose is drawn from `posed`.
package scene

import "core:math/linalg"

// A bone is a joint: it sits where `rest` puts it and turns the points weighted to it.
// `rest` is the bone's place in the mesh's own space when unposed (glTF: the inverse bind matrix,
// inverted). Parents come before their children in Mesh.bones.
Mesh_Bone :: struct {
	name:   string,
	parent: int,             // place in Mesh.bones, -1 for a root
	rest:   Mat4,
	turn:   quaternion128,   // the pose: a turn about the bone's own rest axes; identity is unposed
	move:   Vec3,            // the pose: a move along the bone's own rest axes
}

// Up to four bones per point; weights add up to 1, unused places have weight 0.
Mesh_Skin :: struct { bone: [4]u16, weight: [4]f32 }

mesh_is_posed :: proc(m: Mesh) -> bool {
	for b in m.bones do if b.turn != 1 || b.move != {} do return true
	return false
}

// Where each bone is in the current pose, in the mesh's own space. Temp memory.
bone_posed_world :: proc(m: Mesh) -> []Mat4 {
	out := make([]Mat4, len(m.bones), context.temp_allocator)
	for b, i in m.bones {
		local := b.rest * linalg.matrix4_translate(b.move) * linalg.matrix4_from_quaternion(b.turn)
		if b.parent >= 0 && b.parent < i {
			p := m.bones[b.parent]
			local = out[b.parent] * linalg.inverse(p.rest) * local
		}
		out[i] = local
	}
	return out
}

// Recompute `posed` from the bones' pose. Call after any change to bones, skin or `positions`
// while posed. An unposed mesh keeps `posed` empty, so the renderers draw `positions`.
mesh_pose_update :: proc(m: ^Mesh) {
	m.version += 1
	if !mesh_is_posed(m^) || len(m.skin) == 0 {
		clear(&m.posed)
		return
	}
	world := bone_posed_world(m^)
	moves := make([]Mat4, len(m.bones), context.temp_allocator)
	for b, i in m.bones do moves[i] = world[i] * linalg.inverse(b.rest)
	resize(&m.posed, len(m.positions))
	for p, i in m.positions {
		if i >= len(m.skin) {
			m.posed[i] = p   // a point without weights stays where it is
			continue
		}
		s := m.skin[i]
		sum: Vec3
		total: f32
		for k in 0 ..< 4 {
			w := s.weight[k]
			if w <= 0 || int(s.bone[k]) >= len(m.bones) do continue
			q := moves[s.bone[k]] * [4]f32{p.x, p.y, p.z, 1}
			sum += w * q.xyz
			total += w
		}
		m.posed[i] = total > 0 ? sum / total : p
	}
}

// Recompute `posed` after a shape, bone or weight change. Edit mode sets `shown` to -1 to show
// and edit the rest shape, so it leaves `posed` alone until editing ends.
mesh_pose_refresh :: proc(m: ^Mesh) {
	if m == nil do return
	if m.shown >= 0 && (len(m.posed) > 0 || mesh_is_posed(m^)) do mesh_pose_update(m)
}
