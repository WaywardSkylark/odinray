// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private)
smooth_volume :: proc(m: scene.Mesh) -> f32 {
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

@(test)
smooth_box_is_all_quads_and_stays_closed :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_smooth(&m), "the box smooths")
	testing.expectf(t, len(m.faces) == 24, "six quads become 24 quads, got %d", len(m.faces))
	for f in m.faces do testing.expectf(t, f.count == 4, "every smoothed face is a quad")
	testing.expectf(t, abs(smooth_volume(m)) > 0 && abs(smooth_volume(m)) < 8, "the rounded box is smaller: %v", smooth_volume(m))
	Key :: struct { a, b: u32 }
	edges := make(map[Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			key := Key{min(a,b), max(a,b)}
			edges[key] += 1
		}
	}
	closed := true
	for _, count in edges do if count != 2 do closed = false
	testing.expect(t, closed, "the rounded box has no open edges")
}

@(test)
smooth_twice_rounds_a_cube :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_smooth(&m), "first smooth")
	testing.expect(t, scene.mesh_smooth(&m), "second smooth")
	lo, hi := f32(1e30), f32(0)
	for p in m.positions {
		r := linalg.length(p)
		lo = min(lo, r); hi = max(hi, r)
	}
	testing.expectf(t, hi - lo < 0.35, "twice-smoothed cube points are near one radius: %v..%v", lo, hi)
}

@(test)
smooth_open_grid_keeps_its_boundary :: proc(t: ^testing.T) {
	m: scene.Mesh
	for z in 0 ..< 3 do for x in 0 ..< 3 do append(&m.positions, {f32(x), 0, f32(z)})
	for z in 0 ..< 2 do for x in 0 ..< 2 {
		a := u32(z * 3 + x); b := a + 1; c := a + 4; d := a + 3
		_ = scene.mesh_add_face(&m, {a, d, c, b})
	}
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	testing.expect(t, scene.mesh_smooth(&m), "the open grid smooths")
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "animation frames move with the grid")
	for v in 0 ..< 9 {
		x, z := v % 3, v / 3
		if x == 0 || x == 2 || z == 0 || z == 2 {
			testing.expectf(t, abs(m.positions[v].x - f32(x)) < 1e-4 && abs(m.positions[v].z - f32(z)) < 1e-4 && abs(m.positions[v].y) < 1e-4, "boundary point %d moved off its line: %v", v, m.positions[v])
		}
	}
}
