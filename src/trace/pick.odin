// SPDX-License-Identifier: MIT
// Which node is under a ray: the window uses this to select with a click.
package trace

import "src:scene"

// The nearest visible node the ray hits, and where. Planes are not picked, so a click on the
// ground selects nothing. Returns id 0 when nothing is hit.
pick_part :: proc(s: ^scene.Scene, r: Ray) -> (id: scene.Node_ID, child: scene.Node_ID, point: Vec3) {
	nearest := f32(1e30)
	for n in s.nodes {
		if n.hidden do continue
		sh, ok := flat_shape(n, s)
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
