// SPDX-License-Identifier: GPL-2.0-or-later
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

@(test)
bridge_joins_two_open_loops_with_quads :: proc(t: ^testing.T) {
	left := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&left)
	for &p in left.positions do p.x -= 2
	fb_delete_face_at_x(&left, -1)   // faces the right box

	right := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&right)
	for &p in right.positions do p.x += 2
	fb_delete_face_at_x(&right, 1)   // faces the left box

	m := scene.mesh_clone(left)
	defer scene.mesh_destroy(&m)
	offset := u32(len(m.positions))
	for p in right.positions do append(&m.positions, p)
	for f in right.faces {
		vs := make([]u32, f.count, context.temp_allocator)
		uvs := make([][2]f32, f.count, context.temp_allocator)
		for k in 0 ..< f.count {
			vs[k] = right.corners[f.first + k].vertex + offset
			uvs[k] = right.corners[f.first + k].uv
		}
		_ = scene.mesh_add_face(&m, vs, uvs, f.group, f.smooth)
	}
	testing.expect(t, len(m.faces) == 10, "both boxes are open, ten faces")
	ca := fb_boundary_corner(&m)
	cb := -1
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			x := m.corners[f.first + k].vertex
			y := m.corners[f.first + (k + 1) % f.count].vertex
			uses[Key{min(x,y),max(x,y)}] += 1
		}
	}
	for f in m.faces {
		for k in 0 ..< f.count {
			x := m.corners[f.first + k].vertex
			y := m.corners[f.first + (k + 1) % f.count].vertex
			if uses[Key{min(x,y),max(x,y)}] == 1 && m.positions[x].x > 0 do cb = int(f.first) + int(k)
		}
	}
	testing.expect(t, cb >= 0, "second open loop found")
	testing.expect(t, scene.mesh_bridge(&m, ca, cb), "the loops bridge")
	testing.expectf(t, len(m.faces) == 14, "ten box faces plus four quads, got %d", len(m.faces))
	testing.expectf(t, fb_boundary_corner(&m) < 0, "no open boundary remains")
	testing.expectf(t, abs(fb_volume(m) - 24) < 1e-3, "two boxes plus the bridge volume %v", fb_volume(m))
}

@(test)
bridge_refuses_two_edges_of_one_hole :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	fb_delete_face_at_x(&m, -1)
	c := fb_boundary_corner(&m)
	f := 0
	for g, gi in m.faces do if c >= int(g.first) && c < int(g.first + g.count) do f = gi
	other := -1   // a boundary corner of the same hole on another face
	for g, gi in m.faces {
		if gi == f do continue
		for k in 0 ..< int(g.count) {
			cc := int(g.first) + k
			a := m.corners[cc].vertex
			if m.positions[a].x < -0.99 && m.positions[m.corners[int(g.first) + (k + 1) % int(g.count)].vertex].x < -0.99 do other = cc
		}
	}
	testing.expect(t, other >= 0, "a second edge of the hole")
	testing.expect(t, !scene.mesh_bridge(&m, c, other), "one hole is not bridged to itself")
	testing.expect(t, len(m.faces) == 5, "and nothing changed")
}

@(test)
fill_hole_closes_the_back_of_a_lone_twenty_sided_face :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	ring: [20]u32
	for i in 0 ..< 20 {
		a := f32(i) / 20 * 6.2831853
		append(&m.positions, scene.Vec3{linalg.cos(a), 0, linalg.sin(a)})
		ring[i] = u32(i)
	}
	uvs: [20][2]f32
	testing.expect(t, scene.mesh_add_face(&m, ring[:], uvs[:], 0, false), "the face goes in")
	testing.expect(t, scene.mesh_fill_hole(&m, 0), "its open rim fills")
	testing.expect(t, len(m.faces) == 2 && m.faces[1].count == 20, "with one twenty-sided back face")
}
