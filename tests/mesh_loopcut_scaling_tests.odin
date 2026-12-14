// SPDX-License-Identifier: MIT
package tests

import "core:testing"
import "core:time"
import "src:scene"

@(private)
loopcut_scale_grid :: proc(cols, rows: int) -> scene.Mesh {
	m: scene.Mesh
	for z in 0 ..= rows do for x in 0 ..= cols do append(&m.positions, {f32(x), 0, f32(z)})
	w := cols + 1
	for z in 0 ..< rows do for x in 0 ..< cols {
		a := u32(z * w + x); b := a + 1; c := a + u32(w) + 1; d := a + u32(w)
		_ = scene.mesh_add_face(&m, {a, d, c, b})
	}
	return m
}

@(test)
loop_cut_scales_with_ring_and_mesh_size :: proc(t: ^testing.T) {
	small := loopcut_scale_grid(10, 200)
	defer scene.mesh_destroy(&small)
	large := loopcut_scale_grid(10, 800)
	defer scene.mesh_destroy(&large)
	ar: Scaling_Arena
	scaling_arena_init(&ar)
	defer scaling_arena_destroy(&ar)
	best_a, best_b := f64(1e30), f64(1e30)
	for _ in 0 ..< 5 {
		old_a, old_t := scaling_begin(&ar)
		ca := scene.mesh_clone(small)
		t0 := time.tick_now()
		_ = scene.mesh_loop_cut(&ca, 1)
		best_a = min(best_a, time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
		scene.mesh_destroy(&ca)
		scaling_end(old_a, old_t)
		old_a, old_t = scaling_begin(&ar)
		cb := scene.mesh_clone(large)
		t0 = time.tick_now()
		_ = scene.mesh_loop_cut(&cb, 1)
		best_b = min(best_b, time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
		scene.mesh_destroy(&cb)
		scaling_end(old_a, old_t)
	}
	testing.expectf(t, best_b < best_a * 8.5 + 0.5, "loop cut time grew quadratically: %.2f ms -> %.2f ms", best_a, best_b)
}
