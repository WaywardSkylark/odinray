// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"

@(test)
an_mdl_keeps_frames_names_and_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({20, 40, 10})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.5 + {0, 5, 0})
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("still"), strings.clone("grown"))

	bytes, ok, message := meshio.write_mdl(m, "box.mdl")
	defer delete(bytes)
	testing.expectf(t, ok, "writes: %s", message)
	back, rok, rmessage := meshio.read_mdl(bytes)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "reads back: %s", rmessage)
	if !rok do return
	testing.expect(t, len(back.faces) == 12, "six quads become twelve MDL triangles")
	testing.expect(t, len(back.frames) == 1 && len(back.frames[0]) == len(back.positions), "both frames, every point")
	testing.expect(t, len(back.frame_names) == 2 && back.frame_names[1] == "grown", "frame names")
	testing.expect(t, len(back.groups) == 1 && back.group_images[0] == "", "one blank MDL skin")
	f32_at :: proc(b: []u8, at: int) -> f32 {
		bits := u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
		return transmute(f32)i32(bits)
	}
	testing.expectf(t, abs(f32_at(bytes, 80) - f32(len(bytes))) < 1, "MDL size field is the file length, got %v", f32_at(bytes, 80))
	lo, hi := scene.mesh_bounds(back)
	testing.expectf(t, linalg.length(lo - scene.Vec3{-10, -20, -5}) < 0.3 && linalg.length(hi - scene.Vec3{10, 20, 5}) < 0.3, "points come back in Y-up axes: %v %v", lo, hi)
}

@(test)
damaged_mdl_files_are_refused_without_a_crash :: proc(t: ^testing.T) {
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	bytes, ok, _ := meshio.write_mdl(m, "box")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	for cut in ([?]int{0, 3, 50, 83, 84, 100, len(bytes) / 2, len(bytes) - 1}) {
		back, rok, message := meshio.read_mdl(bytes[:cut])
		testing.expectf(t, !rok && message != "", "a file cut at %d bytes is refused", cut)
		scene.mesh_destroy(&back)
	}
	bad := make([]u8, len(bytes))
	defer delete(bad)
	copy(bad, bytes)
	bad[68] = 99   // frame count
	back, rok, _ := meshio.read_mdl(bad)
	testing.expect(t, !rok, "counts past the limits are refused")
	scene.mesh_destroy(&back)
}

@(test)
mdl_seam_points_shift_on_back_faces_and_frame_groups_are_refused :: proc(t: ^testing.T) {
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	bytes, ok, _ := meshio.write_mdl(m, "box.mdl")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	i32_at :: proc(b: []u8, at: int) -> int { return int(i32(u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24)) }
	put :: proc(b: []u8, at, v: int) { u := u32(i32(v)); b[at], b[at + 1], b[at + 2], b[at + 3] = u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24) }
	verts, tris := i32_at(bytes, 60), i32_at(bytes, 64)
	st := 84 + 4 + i32_at(bytes, 52) * i32_at(bytes, 56)
	tri := st + verts * 12
	frames := tri + tris * 16
	// Point 0 is on the seam and every triangle faces backwards: its texture position moves right by half.
	seam := make([]u8, len(bytes))
	defer delete(seam)
	copy(seam, bytes)
	put(seam, st, 1)
	for k in 0 ..< tris do put(seam, tri + k * 16, 0)
	plain, pok, _ := meshio.read_mdl(bytes)
	defer scene.mesh_destroy(&plain)
	shifted, sok, _ := meshio.read_mdl(seam)
	defer scene.mesh_destroy(&shifted)
	testing.expect(t, pok && sok, "both read")
	moved := 0
	if pok && sok do for c, i in plain.corners {
		if c.vertex != shifted.corners[i].vertex do continue
		d := shifted.corners[i].uv.x - c.uv.x
		if abs(d - 0.5) < 1e-4 do moved += 1
		else do testing.expectf(t, abs(d) < 1e-4, "only the seam point moves, corner %d moved %v", i, d)
	}
	testing.expect(t, moved > 0, "the seam point's corners move by half the skin")
	// A frame group is refused, not read as garbage.
	group := make([]u8, len(bytes))
	defer delete(group)
	copy(group, bytes)
	put(group, frames, 1)
	back, gok, message := meshio.read_mdl(group)
	scene.mesh_destroy(&back)
	testing.expectf(t, !gok && strings.contains(message, "group"), "a frame group is refused: %s", message)
}
