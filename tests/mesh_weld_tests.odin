// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:time"
import "src:scene"

@(test)
weld_joins_split_seam_points_and_keeps_uvs :: proc(t: ^testing.T) {
	m: scene.Mesh
	// Two quads that should share the x=1 seam, but import left separate points there.
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {1,0,0}, {2,0,0}, {2,0,1}, {1,0,1})
	uvs0 := [4][2]f32{{0,0},{1,0},{1,1},{0,1}}
	uvs1 := [4][2]f32{{0.25,0},{0.75,0},{0.75,1},{0.25,1}}
	_ = scene.mesh_add_face(&m, {0,1,2,3}, uvs0[:])
	_ = scene.mesh_add_face(&m, {4,5,6,7}, uvs1[:])
	defer scene.mesh_destroy(&m)
	gone := scene.mesh_weld(&m, 0.01)
	testing.expectf(t, gone == 2, "two seam points are welded, got %d", gone)
	testing.expect(t, len(m.positions) == 6 && len(m.faces) == 2, "both quads survive with six points")
	testing.expect(t, m.corners[1].uv == [2]f32{1,0} && m.corners[5].uv == [2]f32{0.75,0}, "corner UVs stay per corner")
}

@(test)
weld_keeps_points_that_are_only_close_in_one_frame :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {0.001,0,0}, {0,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	append(&moved, {0,0,0}, {1,0,0}, {0,0,1})
	append(&m.frames, moved)
	testing.expect(t, scene.mesh_weld(&m, 0.01) == 0, "points close in frame 0 but far in frame 1 are not welded")
}

@(test)
weld_removes_a_collapsed_face :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {0.001,0,0}, {0,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, scene.mesh_weld(&m, 0.01) == 3, "all unused points go after the face collapses")
	testing.expect(t, len(m.faces) == 0, "the triangle collapses and is removed")
}

@(test)
welding_a_big_mesh_is_quick :: proc(t: ^testing.T) {
	// 40,000 points in pairs: every pair is one point.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	for i in 0 ..< 20_000 {
		p := scene.Vec3{f32(i % 200), f32(i / 200), 0}
		append(&m.positions, p, p + {0.001, 0, 0})
	}
	for i := 0; i + 5 < 40_000; i += 6 do scene.mesh_add_face(&m, {u32(i), u32(i + 2), u32(i + 4)})
	best := f64(1e30)
	gone := 0
	attempts := 0
	for _ in 0 ..< 8 {   // retry the best-of-5 measurement; only fail once every attempt is over the bound
		attempts += 1
		best = f64(1e30)
		for _ in 0 ..< 5 {   // best of 5 runs (minimum time), so load from tests running alongside does not decide it
			run := scene.mesh_clone(m)
			start := time.now()
			gone = scene.mesh_weld(&run, 0.01)
			best = min(best, time.duration_milliseconds(time.since(start)))
			scene.mesh_destroy(&run)
		}
		if best < 2000 do break
	}
	testing.expectf(t, gone > 0, "points are joined (%d)", gone)
	testing.expectf(t, best < 2000, "40,000 points weld in under 2 s, took %.0f ms after %d attempts", best, attempts)
}

@(test)
welding_is_quick_on_round_and_on_flat_models :: proc(t: ^testing.T) {
	// A finely divided sphere, and a flat wall where every point has the same x: neither may
	// fall back to comparing every point with every other.
	sphere, _ := scene.mesh_from_shape(scene.Sphere{radius = 1})
	defer scene.mesh_destroy(&sphere)
	for _ in 0 ..< 2 do for f := len(sphere.faces) - 1; f >= 0; f -= 1 do scene.mesh_subdivide_face(&sphere, f)
	wall: scene.Mesh
	defer scene.mesh_destroy(&wall)
	for y in 0 ..< 160 do for z in 0 ..< 160 do append(&wall.positions, scene.Vec3{0, f32(y) * 0.1, f32(z) * 0.1})
	for y in 0 ..< 159 do for z in 0 ..< 159 {
		a := u32(y * 160 + z)
		scene.mesh_add_face(&wall, {a, a + 1, a + 161, a + 160})
	}
	for m, name in ([2]^scene.Mesh{&sphere, &wall}) {
		points := len(m.positions)
		best := f64(1e30)
		attempts := 0
		for _ in 0 ..< 8 {   // retry the best-of-5 measurement; only fail once every attempt is over the bound
			attempts += 1
			best = f64(1e30)
			for _ in 0 ..< 5 {   // best of 5 runs (minimum time), so load from tests running alongside does not decide it
				run := scene.mesh_clone(m^)
				start := time.now()
				scene.mesh_weld(&run, 0.001)
				best = min(best, time.duration_milliseconds(time.since(start)))
				scene.mesh_destroy(&run)
			}
			if best < 300 do break
		}
		testing.expectf(t, best < 300, "%s (%d points) welds in under 300 ms, took %.0f ms after %d attempts", "sphere" if name == 0 else "wall", points, best, attempts)
	}
}
