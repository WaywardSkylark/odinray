// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:scene"

@(test)
an_mdl_keeps_frames_names_and_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({20, 40, 10})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.5 + {0, 5, 0})
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("still"), strings.clone("grown"))

	bytes, ok, message := quake.write_mdl(m, "box.mdl")
	defer delete(bytes)
	testing.expectf(t, ok, "writes: %s", message)
	back, rok, rmessage := quake.read_mdl(bytes)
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
	bytes, ok, _ := quake.write_mdl(m, "box")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	for cut in ([?]int{0, 3, 50, 83, 84, 100, len(bytes) / 2, len(bytes) - 1}) {
		back, rok, message := quake.read_mdl(bytes[:cut])
		testing.expectf(t, !rok && message != "", "a file cut at %d bytes is refused", cut)
		scene.mesh_destroy(&back)
	}
	bad := make([]u8, len(bytes))
	defer delete(bad)
	copy(bad, bytes)
	bad[68] = 99   // frame count
	back, rok, _ := quake.read_mdl(bad)
	testing.expect(t, !rok, "counts past the limits are refused")
	scene.mesh_destroy(&back)
}

@(test)
mdl_seam_points_shift_on_back_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	bytes, ok, _ := quake.write_mdl(m, "box.mdl")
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
	plain, pok, _ := quake.read_mdl(bytes)
	defer scene.mesh_destroy(&plain)
	shifted, sok, _ := quake.read_mdl(seam)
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
}

// A made-up torch: a still frame, three poses that flicker, and two more in a loop of their own.
@(private = "file")
flame :: proc() -> scene.Mesh {
	m := scene.mesh_box({8, 8, 8})
	names := [?]string{"still", "flame1", "flame2", "flame3", "ember1", "ember2"}
	for name, i in names {
		append(&m.frame_names, strings.clone(name))
		if i == 0 do continue
		points: [dynamic]scene.Vec3
		for p in m.positions do append(&points, p + {0, f32(i), 0})
		append(&m.frames, points)
	}
	append(&m.frame_loops, scene.Frame_Loop{}, scene.Frame_Loop{1, 0.1}, scene.Frame_Loop{1, 0.25}, scene.Frame_Loop{1, 0.3}, scene.Frame_Loop{2, 0.5}, scene.Frame_Loop{2, 1})
	return m
}

@(test)
mdl_frame_groups_are_read_as_frames_and_written_back :: proc(t: ^testing.T) {
	m := flame()
	defer scene.mesh_destroy(&m)
	bytes, ok, message := quake.write_mdl(m, "torch.mdl")
	defer delete(bytes)
	testing.expectf(t, ok, "writes: %s", message)
	testing.expect_value(t, bytes[68], u8(3))   // three entries: one frame and two groups
	back, rok, rmessage := quake.read_mdl(bytes)
	defer scene.mesh_destroy(&back)
	if !testing.expectf(t, rok, "reads back: %s", rmessage) do return
	testing.expect_value(t, len(back.frames), 5)
	testing.expect_value(t, len(back.frame_loops), 6)
	for want, i in m.frame_loops do testing.expect_value(t, back.frame_loops[i], want)
	for name, i in m.frame_names do testing.expect_value(t, back.frame_names[i], name)
	low :: proc(points: []scene.Vec3) -> (y: f32) { y = 1e9; for p in points do y = min(y, p.y); return }
	for f, i in back.frames do testing.expectf(t, abs(low(f[:]) - (f32(i) + 1 - 4)) < 0.05, "pose %d stands where it did: %v", i + 1, low(f[:]))
	// the same bytes again, so nothing of the groups is lost on the way
	again, aok, _ := quake.write_mdl(back, "torch.mdl")
	defer delete(again)
	testing.expect(t, aok && slice.equal(again[68:72], bytes[68:72]), "as many entries")
	third, tok, _ := quake.read_mdl(again)
	defer scene.mesh_destroy(&third)
	testing.expect(t, tok && slice.equal(third.frame_loops[:], back.frame_loops[:]), "with the same times")

	// cut anywhere, it's refused
	for cut in 0 ..< len(bytes) {
		part, pok, _ := quake.read_mdl(bytes[:cut])
		if pok do testing.expectf(t, false, "a file cut at %d bytes was read", cut)
		scene.mesh_destroy(&part)
	}
	// so is one whose poses end before they start, or that says it has none
	i32_at :: proc(b: []u8, at: int) -> int { return int(i32(u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24)) }
	verts, tris := i32_at(bytes, 60), i32_at(bytes, 64)
	group := 84 + 4 + i32_at(bytes, 52) * i32_at(bytes, 56) + verts * 12 + tris * 16 + 4 + 24 + verts * 4
	testing.expect_value(t, i32_at(bytes, group), 1)
	testing.expect_value(t, i32_at(bytes, group + 4), 3)
	for at in ([2]int{group + 4, group + 16}) {   // the count, the first time
		bad := slice.clone(bytes, context.temp_allocator)
		for k in 0 ..< 4 do bad[at + k] = 0
		part, pok, _ := quake.read_mdl(bad)
		testing.expectf(t, !pok, "zero at %d is refused", at)
		scene.mesh_destroy(&part)
	}
}

@(test)
a_copied_model_keeps_its_frame_groups :: proc(t: ^testing.T) {
	m := flame()
	defer scene.mesh_destroy(&m)
	copied := scene.mesh_clone(m)
	defer scene.mesh_destroy(&copied)
	testing.expect(t, slice.equal(copied.frame_loops[:], m.frame_loops[:]), "a copy keeps them")
}
