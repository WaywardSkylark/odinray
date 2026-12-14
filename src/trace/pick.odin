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

pick_part :: proc(s: ^scene.Scene, r: Ray) -> (id: scene.Node_ID, child: scene.Node_ID, point: Vec3) {
	cache: [dynamic]Height_Cache
	defer free_height_cache(&cache)
	snap := make_snapshot(1, 1, s, s.edit_count, nil, true, false, &cache)
	defer free_snapshot(snap)
	if snap.scene.has_csg {
		t_min := f32(1e-4)
		for _ in 0 ..< 64 {
			h, ok, index := csg_hit_index(&snap.scene, r, t_min)
			if !ok || index < 0 do return {}, {}, {}
			source := snap.scene.nodes[index].source
			n := scene.find_node(s, source)
			if n == nil do return {}, {}, {}
			_, is_plane := n.kind.(scene.Shape).(scene.Plane)
			// A top-level plane is scenery, not a pickable object. A plane that is a
			// boolean operand is part of the result and must be pickable.
			if !is_plane || n.parent != 0 {
				return top_node(s, n^), source, h.point
			}
			t_min = h.t + max(1e-4, abs(h.t) * 1e-5)
		}
		return {}, {}, {}
	}
	nearest := f32(1e30)
	for n in s.nodes {
		if n.hidden do continue
		// A shape inside a boolean or group is placed by its parents too.
		placed := n
		for up := n.parent; up != 0; {
			parent := scene.find_node(s, up)
			if parent == nil do break
			placed.xform = compose_xform(parent.xform, placed.xform)
			up = parent.parent
		}
		sh, ok := flat_shape(placed, s)
		if !ok || sh.kind == .Plane do continue
		h, hit := hit_flat(sh, r, 1e-4)
		if hit && h.t < nearest {
			nearest, point = h.t, h.point
			id = n.id
			// A click on any leaf of a boolean selects the top-level operation,
			// which is the node the Combine controls act on.
			root := n
			for root.parent != 0 {
				found := false
				for parent in s.nodes {
					if parent.id == root.parent {
						root = parent
						found = true
						break
					}
				}
				if !found do break
			}
			id = root.id
			child = n.id
		}
	}
	return
}

// The old two-result form: the top-level node and where it was hit.
pick :: proc(s: ^scene.Scene, r: Ray) -> (id: scene.Node_ID, point: Vec3) {
	id, _, point = pick_part(s, r)
	return
}
