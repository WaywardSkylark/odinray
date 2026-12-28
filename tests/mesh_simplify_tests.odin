// SPDX-License-Identifier: GPL-2.0-or-later
// Far versions: fewer triangles, the same outline, picture, looks and moves.
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:scene"

// A ball with a picture round it, its two halves in groups of their own, and a second frame that leans over.
@(private = "file")
ball :: proc() -> (m: scene.Mesh) {
	ROUND, UP :: 40, 20
	append(&m.groups, strings.clone("low"), strings.clone("high"))
	leaning: [dynamic]scene.Vec3
	for j in 0 ..= UP do for i in 0 ..< ROUND {
		if (j == 0 || j == UP) && i > 0 do continue
		s, c := math.sincos(f32(i) / ROUND * math.TAU)
		sv, cv := math.sincos(f32(j) / UP * math.PI)
		p := scene.Vec3{c * sv, -cv, s * sv}
		append(&m.positions, p)
		append(&leaning, scene.Vec3{p.x + 0.4 * p.y * p.y, p.y, p.z})
	}
	append(&m.frames, leaning)
	at :: proc(i, j: int) -> u32 { return 0 if j == 0 else u32(1 + (UP - 1) * ROUND) if j == UP else u32(1 + (j - 1) * ROUND + i % ROUND) }
	uv :: proc(i, j: int) -> [2]f32 { return {f32(i) / ROUND, f32(j) / UP} }
	for j in 0 ..< UP do for i in 0 ..< ROUND {
		g := u16(1 if j >= UP / 2 else 0)
		if j > 0 do scene.mesh_add_face(&m, {at(i, j), at(i + 1, j + 1), at(i + 1, j)}, {uv(i, j), uv(i + 1, j + 1), uv(i + 1, j)}, g, true)
		if j < UP - 1 do scene.mesh_add_face(&m, {at(i, j), at(i, j + 1), at(i + 1, j + 1)}, {uv(i, j), uv(i, j + 1), uv(i + 1, j + 1)}, g, true)
	}
	return
}

// A square of n by n four-sided faces.
@(private = "file")
add_square :: proc(m: ^scene.Mesh, n: int, from, right, up: scene.Vec3) {
	base := u32(len(m.positions))
	for j in 0 ..= n do for i in 0 ..= n do append(&m.positions, from + right * (f32(i) / f32(n)) + up * (f32(j) / f32(n)))
	w := u32(n + 1)
	for j in 0 ..< u32(n) do for i in 0 ..< u32(n) {
		a := base + j * w + i
		x, y := f32(i) / f32(n), f32(j) / f32(n)
		d := 1 / f32(n)
		scene.mesh_add_face(m, {a, a + 1, a + w + 1, a + w}, {{x, y}, {x + d, y}, {x + d, y + d}, {x, y + d}})
	}
}

@(private = "file")
faults :: proc(m: ^scene.Mesh) -> (count: int) {
	for list in scene.mesh_check(m) do count += len(list)
	return
}

@(test)
a_far_ball_keeps_its_outline_picture_looks_and_moves :: proc(t: ^testing.T) {
	m := ball()
	defer scene.mesh_destroy(&m)
	testing.expectf(t, faults(&m) == 0, "the ball is sound: %d", faults(&m))
	Corner :: struct { p: scene.Vec3, uv: [2]f32 }
	had := make(map[Corner]bool, context.temp_allocator)
	for c in m.corners do had[{m.positions[c.vertex], c.uv}] = true
	shares, limits := scene.FAR_SHARES, scene.FAR_OUTLINE
	for share, i in shares {
		far, off := scene.mesh_far(m, share, limits[i])
		defer scene.mesh_destroy(&far)
		testing.expectf(t, off <= limits[i], "at %v the outline is %v off", share, off)
		testing.expectf(t, len(far.faces) <= int(f32(len(m.faces)) * share * 1.5), "at %v there are %d of %d triangles", share, len(far.faces), len(m.faces))
		testing.expectf(t, faults(&far) == 0, "at %v nothing is torn, flat, doubled or turned: %d", share, faults(&far))
		testing.expect(t, len(far.frames) == 1 && len(far.frames[0]) == len(far.positions) && len(far.groups) == 2, "its frames and groups are there")
		for c in far.corners do if !testing.expect(t, Corner{far.positions[c.vertex], c.uv} in had, "each corner has a place and picture position the model had") do break
		for f, fi in far.faces {
			middle: scene.Vec3
			for c in far.corners[f.first:][:3] {
				p := far.positions[c.vertex]
				middle += p
				if !testing.expect(t, p.y >= -1e-5 if f.group == 1 else p.y <= 1e-5, "the border between the looks stays on its line") do return
			}
			if !testing.expect(t, linalg.dot(scene.mesh_face_normal(far, fi), middle) > 0, "each face looks outwards") do return
			lean: [3]scene.Vec3
			for c, k in far.corners[f.first:][:3] do lean[k] = far.frames[0][c.vertex]
			n := linalg.cross(lean[1] - lean[0], lean[2] - lean[0])
			if !testing.expect(t, linalg.length(n) > 0, "and none closes up in the other frame") do return
		}
	}
}

@(test)
a_flat_sided_box_goes_down_to_its_twelve_triangles :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	X, Y, Z :: scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0}, scene.Vec3{0, 0, 1}
	add_square(&m, 6, 0, Y, X)
	add_square(&m, 6, Z, X, Y)
	add_square(&m, 6, 0, X, Z)
	add_square(&m, 6, Y, Z, X)
	add_square(&m, 6, 0, Z, Y)
	add_square(&m, 6, X, Y, Z)
	whole := scene.mesh_clone(m)
	defer scene.mesh_destroy(&whole)
	before, after := scene.mesh_simplify(&m, 0.001)
	testing.expectf(t, before == 432 && after == 12 && len(m.faces) == 12, "%d became %d", before, after)
	testing.expect(t, scene.mesh_outline_off(whole, m) == 0, "it looks the same from every side")
	area: f32
	for f in m.faces {
		p := [3]scene.Vec3{m.positions[m.corners[f.first].vertex], m.positions[m.corners[f.first + 1].vertex], m.positions[m.corners[f.first + 2].vertex]}
		area += linalg.length(linalg.cross(p[1] - p[0], p[2] - p[0])) / 2
	}
	testing.expectf(t, abs(area - 6) < 1e-4, "its sides are whole: %v", area)
}

@(test)
open_edges_stay_when_a_part_must_fit_another :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	add_square(&m, 8, 0, {1, 0, 0}, {0, 0, -1})
	held := scene.mesh_clone(m)
	defer scene.mesh_destroy(&held)
	_, after := scene.mesh_simplify(&held, 0.001, keep_rims = true)
	// One point more than the rim's own: moved onto the rim it would leave a triangle with no area.
	testing.expectf(t, after == 32 && len(held.positions) == 33, "the 32 points of the rim are all there: %d points, %d triangles", len(held.positions), after)
	_, after = scene.mesh_simplify(&m, 2.0 / 128)
	testing.expectf(t, after == 2, "without it a flat square is two: %d", after)
}

@(test)
a_model_that_cannot_lose_triangles_says_so :: proc(t: ^testing.T) {
	m := ball()
	defer scene.mesh_destroy(&m)
	files, ok, note := quake3.build_model(m, {{color = 1}}, "models/ball", false, far = true)
	defer quake3.player_entries_free(&files)
	testing.expect(t, ok, note)
	testing.expect(t, files[len(files) - 1].name == "models/ball.md3", "the model itself is the last file")
	found := 0
	for f in files do for name in ([2]string{"models/ball_1.md3", "models/ball_2.md3"}) do if f.name == name {
		found += 1
		far, read, why := quake.read_md3(f.data)
		defer scene.mesh_destroy(&far)
		testing.expect(t, read && len(far.groups) == 2 && far.groups[0] == "low" && far.groups[1] == "high" && len(far.frames) == 1, why)
	}
	testing.expectf(t, found == 2, "both far versions are there: %d", found)

	plain, _, none := quake3.build_model(m, {{color = 1}}, "models/ball", false)
	defer quake3.player_entries_free(&plain)
	testing.expect(t, len(plain) == len(files) - 2 && none == "" && string(plain[len(plain) - 1].data) == string(files[len(files) - 1].data), "without the switch nothing is new")

	box: scene.Mesh
	defer scene.mesh_destroy(&box)
	add_square(&box, 1, 0, {1, 0, 0}, {0, 0, -1})
	small, sok, said := quake3.build_model(box, {{color = 1}}, "square", false, far = true)
	defer quake3.player_entries_free(&small)
	testing.expectf(t, sok && len(small) == 2 && strings.contains(said, "no square_1.md3"), "a square has no far version: %q", said)
}
