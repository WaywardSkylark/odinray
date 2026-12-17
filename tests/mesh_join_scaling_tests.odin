// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:time"
import "src:scene"

@(private) JOIN_SCALE_POINTS: []u32

@(private)
join_scale_grid :: proc(cols, rows: int) -> scene.Mesh {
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
join_scale_run :: proc(m: ^scene.Mesh) -> bool {
	_ = scene.mesh_join_points(m, JOIN_SCALE_POINTS)
	return true
}

@(test)
join_points_scales_with_mesh_and_selection :: proc(t: ^testing.T) {
	small := join_scale_grid(50, 50)
	defer scene.mesh_destroy(&small)
	large := join_scale_grid(200, 50)
	defer scene.mesh_destroy(&large)
	sp := make([]u32, 600)
	lp := make([]u32, 2400)
	defer delete(sp)
	defer delete(lp)
	for i in 0 ..< len(sp) do sp[i] = u32(i)
	for i in 0 ..< len(lp) do lp[i] = u32(i)
	best_a, best_b := f64(1e30), f64(1e30)
	passed := false
	attempts := 0
	for attempt in 1 ..= 8 {   // retry the whole best-of-15 pair, so a load spike during one large window does not decide it
		best_a, best_b = 1e30, 1e30
		for _ in 0 ..< 15 {   // best of many, so load from tests running alongside does not decide it
			ca := scene.mesh_clone(small)
			t0 := time.tick_now()
			_ = scene.mesh_join_points(&ca, sp)
			best_a = min(best_a, time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
			scene.mesh_destroy(&ca)
			cb := scene.mesh_clone(large)
			t0 = time.tick_now()
			_ = scene.mesh_join_points(&cb, lp)
			best_b = min(best_b, time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
			scene.mesh_destroy(&cb)
		}
		attempts = attempt
		if best_b < best_a * 12 + 0.5 {
			passed = true
			break
		}
	}
	a, b := best_a, best_b
	testing.expectf(t, passed, "join time grew faster than n log n (quadratic would be about 16x): %.2f ms -> %.2f ms (%d attempts)", a, b, attempts)
}
