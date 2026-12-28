// SPDX-License-Identifier: GPL-2.0-or-later
// Which node is under a ray: the window uses this to select with a click.
package trace

import "core:math"
import "src:scene"
import "src:texture"

// The nearest visible node the ray hits, and where. Planes are not picked, so a click on the
// ground selects nothing. Returns id 0 when nothing is hit.
@(private)
top_node :: proc(s: ^scene.Scene, n: scene.Node) -> scene.Node_ID {
	root := n
	for root.parent != 0 {
		parent := scene.find_node(s, root.parent)
		if parent == nil do break
		root = parent^
	}
	if !root.reference do return root.id
	// A reference ancestor is never what a click picks; hand back the highest ordinary node
	// under it, so a child of a reference group still picks like itself.
	best := n
	cur := n
	for cur.parent != 0 {
		parent := scene.find_node(s, cur.parent)
		if parent == nil || parent.id == root.id do break
		if !parent.reference do best = parent^
		cur = parent^
	}
	return best.id
}

// With `planes` they are hit too: a drop goes on the ground, a click does not select it.
pick_part :: proc(s: ^scene.Scene, r: Ray, reuse: ^Renderer = nil, planes := false) -> (id: scene.Node_ID, child: scene.Node_ID, point: Vec3) {
	// The window passes its renderer: when its render copy is up to date, the boolean picture and
	// the mesh trees in it are used, so a click builds nothing.
	snap: ^Snapshot
	if reuse != nil && reuse.snap != nil && reuse.snap.edit == s.edit_count &&
	   reuse.snap.generation == s.generation &&
	   reuse.tex_generation == texture.texture_cache_generation() {
		snap = reuse.snap
	}
	nearest := f32(1e30)
	any_boolean := false
	mesh_cache: [dynamic]Mesh_Cache
	defer free_mesh_cache(&mesh_cache)
	// Shapes that are not inside a boolean are tested one by one.
	for &n in s.nodes {
		if n.hidden || n.reference do continue
		if _, is_op := n.kind.(scene.CSG_Op); is_op && !n.reference do any_boolean = true
		// A shape inside a group or attached to a parent tag is placed in world space.
		placed := n
		in_boolean := false
		for up := n.parent; up != 0; {
			parent := scene.find_node(s, up)
			if parent == nil do break
			if _, is_op := parent.kind.(scene.CSG_Op); is_op && !parent.reference do in_boolean = true
			up = parent.parent
		}
		if in_boolean do continue
		if lamp, is_lamp := n.kind.(scene.Lamp); is_lamp {   // a lamp is picked by its bulb in the viewport
			if t, hit := ray_ball(r, scene.node_world_xform(s, &n).position, max(lamp.radius, 0.25)); hit && t < nearest {
				nearest, point = t, r.origin + r.dir * t
				id, child = top_node(s, n), n.id
			}
			continue
		}
		placed.xform = scene.node_world_xform(s, &n)
		sh, ok := flat_shape(placed, s)
		if !ok || sh.kind == .Plane && !planes do continue
		if sh.kind == .Mesh {
			if snap != nil do for ms in snap.scene.shapes do if ms.kind == .Mesh && ms.mesh_id == sh.mesh_id && ms.mesh != nil && !ms.part.on {
				sh.mesh = ms.mesh
				break
			}
			if sh.mesh == nil do mesh_attach(&sh, s, &mesh_cache)
		}
		h, hit := hit_flat(sh, r, 1e-4)
		if hit && h.t < nearest {
			nearest, point = h.t, h.point
			id, child = top_node(s, n), n.id
		}
	}
	if !any_boolean do return
	// Booleans are picked by their real surface, so a click in a hole goes through it.
	cache: [dynamic]Height_Cache
	defer free_height_cache(&cache)
	owned := snap == nil
	if owned do snap = make_snapshot(1, 1, s, s.edit_count, nil, true, false, &cache, 1, &mesh_cache)
	defer if owned do free_snapshot(snap)
	t_min := f32(1e-4)
	for _ in 0 ..< 64 {
		h, ok, index := csg_hit_index(&snap.scene, r, t_min)
		if !ok || index < 0 || h.t >= nearest do return
		source := snap.scene.nodes[index].source
		n := scene.find_node(s, source)
		if n == nil do return
		if n.reference {
			t_min = h.t + max(1e-4, abs(h.t) * 1e-5)
			continue
		}
		_, is_plane := n.kind.(scene.Shape).(scene.Plane)
		// A top-level plane is scenery, not a pickable object. A plane that is a
		// boolean operand is part of the result and must be pickable.
		if !is_plane || n.parent != 0 || planes do return top_node(s, n^), source, h.point
		t_min = h.t + max(1e-4, abs(h.t) * 1e-5)
	}
	return
}

// The old two-result form: the top-level node and where it was hit.
pick :: proc(s: ^scene.Scene, r: Ray) -> (id: scene.Node_ID, point: Vec3) {
	id, _, point = pick_part(s, r)
	return
}

// The nearest t > 0 where a ray (unit direction) meets a ball.
@(private)
ray_ball :: proc(r: Ray, center: Vec3, radius: f32) -> (t: f32, hit: bool) {
	oc := r.origin - center
	b := dot(oc, r.dir)
	c := dot(oc, oc) - radius * radius
	disc := b * b - c
	if disc < 0 do return 0, false
	sq := math.sqrt(disc)
	t = -b - sq
	if t <= 1e-4 do t = -b + sq
	return t, t > 1e-4
}
