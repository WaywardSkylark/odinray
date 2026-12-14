// SPDX-License-Identifier: MIT
// Which node is under a ray: the window uses this to select with a click.
package trace

import "src:scene"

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
	return root.id
}

pick_part :: proc(s: ^scene.Scene, r: Ray, reuse: ^Renderer = nil) -> (id: scene.Node_ID, child: scene.Node_ID, point: Vec3) {
	// Booleans and meshes are hit through the render copy (their trees live there), so it is
	// built only when the scene has one of them.
	// shortcut: the copy and its mesh trees are rebuilt on every click; keep one between clicks
	// when big meshes make clicking slow.
	any_boolean, any_mesh := false, false
	for n in s.nodes {
		if n.hidden do continue
		if _, is_op := n.kind.(scene.CSG_Op); is_op do any_boolean = true
		if shape, is_shape := n.kind.(scene.Shape); is_shape {
			if _, is_mesh := shape.(scene.Mesh_Ref); is_mesh do any_mesh = true
		}
	}
	cache: [dynamic]Height_Cache
	meshes: [dynamic]Mesh_Cache
	defer free_height_cache(&cache)
	defer free_mesh_cache(&meshes)
	snap: ^Snapshot
	owned := false
	if reuse != nil && reuse.snap != nil && reuse.snap.edit == s.edit_count {
		snap = reuse.snap
	} else if any_boolean || any_mesh {
		snap = make_snapshot(1, 1, s, s.edit_count, nil, true, false, &cache, 1, &meshes)
		owned = true
	}
	defer if owned && snap != nil do free_snapshot(snap)
	nearest := f32(1e30)
	// Shapes that are not inside a boolean are tested one by one.
	for n in s.nodes {
		if n.hidden do continue
		// A shape inside a group is placed by its parents too.
		placed := n
		in_boolean := false
		for up := n.parent; up != 0; {
			parent := scene.find_node(s, up)
			if parent == nil do break
			if _, is_op := parent.kind.(scene.CSG_Op); is_op do in_boolean = true
			placed.xform = compose_xform(parent.xform, placed.xform)
			up = parent.parent
		}
		if in_boolean do continue
		sh, ok := flat_shape(placed, s)
		if !ok || sh.kind == .Plane do continue
		if sh.kind == .Mesh && snap != nil {
			for mi in 0 ..< len(snap.scene.shapes) {
				ms := snap.scene.shapes[mi]
				if ms.kind == .Mesh && ms.mesh_id == sh.mesh_id {
					sh.mesh = ms.mesh
					break
				}
			}
		}
		h, hit := hit_flat(sh, r, 1e-4)
		if hit && h.t < nearest {
			nearest, point = h.t, h.point
			id, child = top_node(s, n), n.id
		}
	}
	if !any_boolean do return
	// Booleans are picked by their real surface, so a click in a hole goes through it.
	t_min := f32(1e-4)
	for _ in 0 ..< 64 {
		h, ok, index := csg_hit_index(&snap.scene, r, t_min)
		if !ok || index < 0 || h.t >= nearest do return
		source := snap.scene.nodes[index].source
		n := scene.find_node(s, source)
		if n == nil do return
		_, is_plane := n.kind.(scene.Shape).(scene.Plane)
		// A top-level plane is scenery, not a pickable object. A plane that is a
		// boolean operand is part of the result and must be pickable.
		if !is_plane || n.parent != 0 do return top_node(s, n^), source, h.point
		t_min = h.t + max(1e-4, abs(h.t) * 1e-5)
	}
	return
}

// The old two-result form: the top-level node and where it was hit.
pick :: proc(s: ^scene.Scene, r: Ray) -> (id: scene.Node_ID, point: Vec3) {
	id, _, point = pick_part(s, r)
	return
}
