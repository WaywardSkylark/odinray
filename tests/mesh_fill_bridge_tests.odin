// SPDX-License-Identifier: MIT
package tests

import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private)
fb_volume :: proc(m: scene.Mesh) -> f32 {
	v: f32
	tris := scene.mesh_triangles(m, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		v += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	return v
}

@(private)
fb_boundary_corner :: proc(m: ^scene.Mesh) -> int {
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			uses[Key{min(a,b),max(a,b)}] += 1
		}
	}
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			if uses[Key{min(a,b),max(a,b)}] == 1 do return int(f.first) + int(k)
		}
	}
	return -1
}

@(private)
fb_delete_face_at_x :: proc(m: ^scene.Mesh, x: f32) {
	for f, fi in m.faces {
		all := true
		for k in 0 ..< f.count do if abs(m.positions[m.corners[f.first + k].vertex].x - x) > 1e-4 do all = false
		if all {
			_ = scene.mesh_delete_face(m, fi)
			return
		}
	}
}

@(test)
fill_hole_closes_a_box :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	fb_delete_face_at_x(&m, -1)
	testing.expect(t, len(m.faces) == 5, "one face is open")
	c := fb_boundary_corner(&m)
	testing.expect(t, scene.mesh_fill_hole(&m, c), "the hole fills")
	testing.expect(t, len(m.faces) == 6, "the box is closed again")
	testing.expectf(t, abs(fb_volume(m) - 8) < 1e-3, "filled box volume %v", fb_volume(m))
}
