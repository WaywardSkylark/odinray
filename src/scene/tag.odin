// SPDX-License-Identifier: GPL-2.0-or-later
// Tag attachment: a child whose tag names a point on its parent's shown mesh sits at that
// tag's frame (origin and basis axes) times its own transform.
package scene

import "core:math"
import "core:math/linalg"

// Mesh_Tag_Frame.axis holds the images of the local x, y and z axes as columns.  A transform
// built from a tag has origin = position and no extra scale.
tag_frame_transform :: proc(frame: Mesh_Tag_Frame) -> Transform {
	m: linalg.Matrix3f32
	m[0, 0] = frame.axis[0].x; m[1, 0] = frame.axis[0].y; m[2, 0] = frame.axis[0].z
	m[0, 1] = frame.axis[1].x; m[1, 1] = frame.axis[1].y; m[2, 1] = frame.axis[1].z
	m[0, 2] = frame.axis[2].x; m[1, 2] = frame.axis[2].y; m[2, 2] = frame.axis[2].z
	q := linalg.quaternion_from_matrix3_f32(m)
	l := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	if l > 1e-8 {
		q = quaternion(w = q.w / l, x = q.x / l, y = q.y / l, z = q.z / l)
	} else {
		q = quaternion(w = 1, x = 0, y = 0, z = 0)
	}
	return Transform{position = frame.origin, rotation = q, scale = {1, 1, 1}}
}

// The tag's frame on the mesh's shown animation frame.  The tag's first frame is the fallback
// when a frame has fewer entries, and an identity frame when it has none.
mesh_tag_frame_at :: proc(m: ^Mesh, name: string, frame: int) -> (Mesh_Tag_Frame, bool) {
	if m == nil do return {}, false
	for t in m.tags {
		if t.name != name do continue
		if len(t.frames) == 0 {
			return Mesh_Tag_Frame{axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}, true
		}
		f := clamp(frame, 0, len(t.frames) - 1)
		return t.frames[f], true
	}
	return {}, false
}

// The transform of a named tag on a parent node's shown mesh, in the parent mesh's own space.
node_tag_transform :: proc(s: ^Scene, parent: ^Node, tag: string) -> (Transform, bool) {
	if parent == nil || tag == "" do return IDENTITY, false
	shape, is_shape := parent.kind.(Shape)
	if !is_shape do return IDENTITY, false
	ref, is_mesh := shape.(Mesh_Ref)
	if !is_mesh do return IDENTITY, false
	m := find_mesh(s, ref.mesh)
	if m == nil do return IDENTITY, false
	frame, ok := mesh_tag_frame_at(m, tag, m.shown)
	if !ok do return IDENTITY, false
	return tag_frame_transform(frame), true
}

// Place a node under a parent world transform: a named tag on the parent's shown mesh replaces
// the plain parent anchor; the node's own xform then applies on top.
node_place :: proc(s: ^Scene, n: ^Node, parent_world: Transform) -> Transform {
	anchor := parent_world
	if n != nil && n.parent != 0 && n.tag != "" {
		parent := find_node(s, n.parent)
		if parent != nil {
			if tf, ok := node_tag_transform(s, parent, n.tag); ok {
				anchor = compose(parent_world, tf)
			}
		}
	}
	if n == nil do return anchor
	return compose(anchor, n.xform)
}

// A node's transform in world space, with every ancestor's tag attachment honoured.
node_world_xform :: proc(s: ^Scene, n: ^Node) -> Transform {
	if n == nil do return IDENTITY
	chain: [128]^Node
	count := 0
	cur := n
	for cur != nil && count < len(chain) {
		chain[count] = cur
		count += 1
		if cur.parent == 0 do break
		cur = find_node(s, cur.parent)
	}
	world := IDENTITY
	for i := count - 1; i >= 0; i -= 1 {
		world = node_place(s, chain[i], world)
	}
	return world
}
