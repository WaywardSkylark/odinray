// SPDX-License-Identifier: MIT
// Which node is under a ray: the window uses this to select with a click.
package trace

import "src:scene"

// The nearest visible node the ray hits, and where. Planes are not picked, so a click on the
// ground selects nothing. Returns id 0 when nothing is hit.
pick_part :: proc(s: ^scene.Scene, r: Ray) -> (id: scene.Node_ID, child: scene.Node_ID, point: Vec3) {
	cache: [dynamic]Height_Cache
	meshes: [dynamic]Mesh_Cache
	defer free_height_cache(&cache)
	defer free_mesh_cache(&meshes)
	snap := make_snapshot(1, 1, s, s.edit_count, nil, true, false, &cache, 1, &meshes)
	defer free_snapshot(snap)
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
		if sh.kind == .Mesh {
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
