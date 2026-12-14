// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "core:time"
import "src:scene"

@(private) BEVEL_SCALE_EDGES: []int

@(private)
bevel_scale_grid :: proc(cols, rows: int) -> scene.Mesh {
	m: scene.Mesh
	for z in 0 ..= rows do for x in 0 ..= cols do append(&m.positions, {f32(x), 0, f32(z)})
	w := cols + 1
	for z in 0 ..< rows do for x in 0 ..< cols {
		a := u32(z * w + x); b := a + 1; c := a + u32(w) + 1; d := a + u32(w)
		_ = scene.mesh_add_face(&m, {a, d, c, b})
	}
	return m
}

@(private)
bevel_scale_edges :: proc(m: scene.Mesh, want: int) -> []int {
	out: [dynamic]int
	used := make(map[u32]bool, context.temp_allocator)
	for f in m.faces {
		if len(out) >= want do break
		if f.count != 4 do continue
		a := m.corners[f.first + 1].vertex
		b := m.corners[f.first + 2].vertex
		if a in used || b in used do continue
		used[a], used[b] = true, true
		append(&out, int(f.first) + 1)
	}
	return out[:]
}

@(test)
bevel_scales_with_mesh_and_selection :: proc(t: ^testing.T) {
	small := bevel_scale_grid(60, 50)
	defer scene.mesh_destroy(&small)
	large := bevel_scale_grid(240, 50)
	defer scene.mesh_destroy(&large)
	ar: Scaling_Arena
	scaling_arena_init(&ar)
	defer scaling_arena_destroy(&ar)
	se := bevel_scale_edges(small, 100)
	le := bevel_scale_edges(large, 400)
	defer delete(se)
	defer delete(le)
	testing.expectf(t, len(se) == 100 && len(le) == 400, "enough disjoint edges: %d, %d", len(se), len(le))
	best_a, best_b := f64(1e30), f64(1e30)
	for _ in 0 ..< 5 {
		old_a, old_t := scaling_begin(&ar)
		ca := scene.mesh_clone(small)
		t0 := time.tick_now()
		_ = scene.mesh_bevel_edges(&ca, se, 0.05)
		best_a = min(best_a, time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
		scene.mesh_destroy(&ca)
		scaling_end(old_a, old_t)
		old_a, old_t = scaling_begin(&ar)
		cb := scene.mesh_clone(large)
		t0 = time.tick_now()
		_ = scene.mesh_bevel_edges(&cb, le, 0.05)
		best_b = min(best_b, time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
		scene.mesh_destroy(&cb)
		scaling_end(old_a, old_t)
	}
	testing.expectf(t, best_b < best_a * 8.5 + 0.5, "bevel time grew faster than linear: %.2f ms -> %.2f ms", best_a, best_b)
}
