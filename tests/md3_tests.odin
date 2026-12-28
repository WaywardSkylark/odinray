// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:hash"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:scene"

@(private="file")
signed_volume :: proc(m: scene.Mesh, pos: []scene.Vec3) -> f32 {
	v: f32
	for f in m.faces {
		a := pos[m.corners[f.first].vertex]
		for k in 1 ..< f.count - 1 {
			b := pos[m.corners[f.first + k].vertex]
			c := pos[m.corners[f.first + k + 1].vertex]
			v += linalg.dot(a, linalg.cross(b, c)) / 6
		}
	}
	return v
}

@(test)
an_md3_keeps_its_frames_tags_parts_and_outward_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({20, 40, 10})
	defer scene.mesh_destroy(&m)
	append(&m.group_images, strings.clone("models/test/box.tga"))
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.5 + {0, 5, 0})
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("still"), strings.clone("grown"))
	tag := scene.Mesh_Tag{name = strings.clone("tag_weapon")}
	append(&tag.frames, scene.Mesh_Tag_Frame{{1, 2, 3}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}, scene.Mesh_Tag_Frame{{4, 5, 6}, {{0, 1, 0}, {-1, 0, 0}, {0, 0, 1}}})
	append(&m.tags, tag)

	bytes, ok, message := quake.write_md3(m, "models/test/box.md3")
	defer delete(bytes)
	testing.expectf(t, ok, "writes: %s", message)
	back, rok, rmessage := quake.read_md3(bytes)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "reads back: %s", rmessage)
	if !rok do return

	testing.expect(t, len(back.faces) == 12, "six quads come back as twelve triangles")
	testing.expect(t, len(back.frames) == 1 && len(back.frames[0]) == len(back.positions), "both frames, each with every point")
	testing.expect(t, len(back.frame_names) == 2 && back.frame_names[1] == "grown", "frame names")
	testing.expect(t, len(back.groups) == 1 && back.group_images[0] == "models/test/box.tga", "the part and its texture")
	testing.expect(t, len(back.tags) == 1 && back.tags[0].name == "tag_weapon" && len(back.tags[0].frames) == 2, "the tag in both frames")
	if len(back.tags) == 1 && len(back.tags[0].frames) == 2 {
		testing.expectf(t, linalg.length(back.tags[0].frames[1].origin - scene.Vec3{4, 5, 6}) < 1e-4, "tag origin comes back in odinray's axes, got %v", back.tags[0].frames[1].origin)
		testing.expect(t, linalg.length(back.tags[0].frames[1].axis[1] - scene.Vec3{-1, 0, 0}) < 1e-4, "and its axes")
	}
	v0 := signed_volume(back, back.positions[:])
	v1 := signed_volume(back, back.frames[0][:])
	testing.expectf(t, abs(v0 - 8000) < 1 && abs(v1 - 27000) < 2, "faces look outwards with the right volume in both frames: %v %v", v0, v1)
	lo, hi := scene.mesh_bounds(back)
	testing.expectf(t, lo == {-10, -20, -5} && hi == {10, 20, 5}, "points come back exactly (they are whole 64ths), got %v %v", lo, hi)
	// Same file again from what was read: the format round-trips.
	again, aok, _ := quake.write_md3(back, "models/test/box.md3")
	defer delete(again)
	testing.expect(t, aok && len(again) == len(bytes), "writing what was read gives a file of the same size")
}

@(test)
damaged_md3_files_are_refused_without_a_crash :: proc(t: ^testing.T) {
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	bytes, ok, _ := quake.write_md3(m, "box")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	for cut in ([?]int{0, 3, 50, 107, 108, 200, len(bytes) / 2, len(bytes) - 1}) {
		back, rok, message := quake.read_md3(bytes[:cut])
		testing.expectf(t, !rok && message != "", "a file cut at %d bytes is refused", cut)
		scene.mesh_destroy(&back)
	}
	bad := make([]u8, len(bytes))
	defer delete(bad)
	copy(bad, bytes)
	bad[84] = 99   // surface count past the limit
	back, rok, _ := quake.read_md3(bad)
	testing.expect(t, !rok, "counts past the engine's limits are refused")
	scene.mesh_destroy(&back)
	far := scene.mesh_box({2000, 2, 2})
	defer scene.mesh_destroy(&far)
	_, fok, fmessage := quake.write_md3(far, "far")
	testing.expect(t, !fok && strings.contains(fmessage, "511"), "a model too big for 16-bit points is not written")
}

// MD3 counts t from the picture's top row, as the mesh's v does: a stock Quake III head has its
// face at the bottom of its skin and t between 0.55 and 1. The file must hold v unchanged.
@(test)
md3_keeps_v_from_the_top :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	scene.mesh_add_face(&m, []u32{0, 1, 2}, [][2]f32{{0.1, 0.2}, {0.1, 0.2}, {0.1, 0.2}}, 0, true)
	bytes, ok, _ := quake.write_md3(m, "t")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	// The first surface follows the 108-byte header and one 56-byte frame; its st offset is at +96.
	surface := int((cast(^i32le)&bytes[100])^)
	st := surface + int((cast(^i32le)&bytes[surface + 96])^)
	testing.expect_value(t, (cast(^f32le)&bytes[st + 4])^, f32le(0.2))
	back, rok, _ := quake.read_md3(bytes)
	defer scene.mesh_destroy(&back)
	testing.expect(t, rok && len(back.corners) == 3, "reads back")
	if rok && len(back.corners) == 3 do testing.expect_value(t, back.corners[0].uv.y, f32(0.2))
}

// A player's head file holds the whole model's points; its bounds are the head's alone, since
// Quake III sizes the head on the status bar from them.
@(test)
md3_bounds_cover_only_points_in_use :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0}, scene.Vec3{0, -50, 0})
	scene.mesh_add_face(&m, []u32{0, 1, 2}, [][2]f32{{0, 0}, {1, 0}, {0, 1}}, 0, true)
	bytes, ok, _ := quake.write_md3(m, "t")
	defer delete(bytes)
	if !testing.expect(t, ok, "writes") do return
	// The first frame follows the 108-byte header: mins then maxs. odinray's y is Quake's z.
	testing.expect_value(t, (cast(^f32le)&bytes[108 + 8])^, f32le(0))
	testing.expect_value(t, (cast(^f32le)&bytes[108 + 20])^, f32le(1))
}

// Three square corners meet at every corner of a box, so its rounded normal is the diagonal: however long
// the sides are, and though the cut through a face gives one corner two triangles and another one.
@(test)
md3_normals_do_not_lean_to_the_bigger_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({20, 40, 10})
	defer scene.mesh_destroy(&m)
	for &c in m.corners do c.uv = {}   // one point per corner of the box
	bytes, ok, _ := quake.write_md3(m, "t")
	defer delete(bytes)
	if !testing.expect(t, ok, "writes") do return
	surface := int((cast(^i32le)&bytes[100])^)
	count := int((cast(^i32le)&bytes[surface + 80])^)
	at := surface + int((cast(^i32le)&bytes[surface + 100])^)
	testing.expect_value(t, count, 8)
	for i in 0 ..< count {
		p := (cast(^[3]i16le)&bytes[at + 8 * i])^
		// The high byte is the way round, the low one the angle down from the top, in steps of 1.4 degrees.
		s, c := math.sincos(f32(bytes[at + 8 * i + 7]) * math.TAU / 255)
		s_down, c_down := math.sincos(f32(bytes[at + 8 * i + 6]) * math.TAU / 255)
		n := [3]f32{c * s_down, s * s_down, c_down}
		for v, k in p do testing.expectf(t, abs(n[k] - math.sign(f32(v)) / math.sqrt(f32(3))) < 0.04, "corner %v has the normal %v", p, n)
	}
}

@(test)
md3_static_export_bytes :: proc(t: ^testing.T) {
	m := scene.mesh_box({20, 40, 10})
	defer scene.mesh_destroy(&m)
	append(&m.group_images, strings.clone("models/test/box.tga"))
	data, ok, why := quake.write_md3(m, "static.md3")
	defer delete(data)
	testing.expectf(t, ok, "writes: %s", why)
	// The complete file from the original writer, including padding and packed normals.
	testing.expect_value(t, len(data), 868)
	testing.expect_value(t, hash.crc32(data), u32(0xd8e839ac))
}

@(test)
md3_refuses_nan_texture_coordinates :: proc(t: ^testing.T) {
	m := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&m)
	m.corners[0].uv.x = transmute(f32)u32(0x7fc00000)
	data, ok, why := quake.write_md3(m, "invalid.md3")
	defer delete(data)
	testing.expect(t, !ok && data == nil && strings.contains(why, "texture coordinate"))
}

@(test)
md3_cutout_matches_first_name_or_stem :: proc(t: ^testing.T) {
	text := `Models\Leaf.tga { { alphaFunc GE128 } }
	         models/leaf.other { { alphaFunc LT128 } }`
	testing.expect_value(t, quake.shader_lookup(text, "models/leaf.other", "models/leaf"), quake.Alpha_Test.GE128)
	testing.expect_value(t, quake.shader_lookup(text, "models/leaf.other", "models/leaf.other"), quake.Alpha_Test.LT128)
	testing.expect_value(t, quake.shader_lookup("Été { alphaFunc GT0 }", "été", "été"), quake.Alpha_Test.None)
}
