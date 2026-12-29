// SPDX-License-Identifier: GPL-2.0-or-later
// The normals a model came with go out again, whatever is done to the whole of it.
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:meshio"
import "src:scene"

@(private = "file")
i32_at :: proc(b: []u8, at: int) -> int { return int(i32(b[at]) | i32(b[at + 1]) << 8 | i32(b[at + 2]) << 16 | i32(b[at + 3]) << 24) }

// Each packed normal of the first surface.
@(private = "file")
normals_of :: proc(b: []u8) -> [][2]u8 {
	at := i32_at(b, 100)
	n := i32_at(b, at + 72) * i32_at(b, at + 80)
	out := make([][2]u8, n, context.temp_allocator)
	for &v, i in out {
		p := at + i32_at(b, at + 100) + 8 * i + 6
		v = {b[p], b[p + 1]}
	}
	return out
}

// A bent sheet of 5 by 5 points in two frames, as a file whose normals no tool would work out from its faces.
@(private = "file")
file :: proc() -> []u8 {
	N :: 5
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.groups, strings.clone("sheet"))
	append(&m.group_images, strings.clone("models/sheet"))
	up: [dynamic]scene.Vec3
	for j in 0 ..< N do for i in 0 ..< N {
		append(&m.positions, scene.Vec3{f32(i), f32(i * j) / 4, f32(j + 1)})
		append(&up, scene.Vec3{f32(i), f32(i * j) / 2, f32(j + 1)})
	}
	append(&m.frames, up)
	for j in 0 ..< u32(N - 1) do for i in 0 ..< u32(N - 1) {
		a := j * N + i
		uv :: proc(v: u32) -> [2]f32 { return {f32(v % N) / 4, f32(v / N) / 4} }
		scene.mesh_add_face(&m, {a, a + N, a + N + 1}, {uv(a), uv(a + N), uv(a + N + 1)}, 0, true)
		scene.mesh_add_face(&m, {a, a + N + 1, a + 1}, {uv(a), uv(a + N + 1), uv(a + 1)}, 0, true)
	}
	bytes, _, _ := quake.write_md3(m, "sheet")
	at := i32_at(bytes, 100)
	for i in 0 ..< i32_at(bytes, at + 72) * i32_at(bytes, at + 80) {
		p := at + i32_at(bytes, at + 100) + 8 * i + 6
		bytes[p], bytes[p + 1] = u8(i * 7 % 128), u8(i * 53 % 256)
		if bytes[p + 1] == 128 do bytes[p + 1] = 3   // the writer has no such step
		if i == 7 do bytes[p], bytes[p + 1] = 128, 0   // straight down
	}
	return bytes
}

@(test)
a_model_nobody_changed_goes_out_as_it_came_in :: proc(t: ^testing.T) {
	bytes := file()
	defer delete(bytes)
	m, ok, why := quake.read_md3(bytes)
	defer scene.mesh_destroy(&m)
	if !testing.expect(t, ok, why) do return
	again, _, _ := quake.write_md3(m, "sheet")
	defer delete(again)
	testing.expect(t, string(again) == string(bytes), "the same file, byte for byte")

	// Through a scene's .glb, and through the export of a thing at the size it was imported.
	glb, gok, gwhy := meshio.write_glb(m)
	defer delete(glb)
	if !testing.expect(t, gok, gwhy) do return
	back, bok, bwhy := meshio.read_gltf_bytes(glb, "")
	defer scene.mesh_destroy(&back)
	if !testing.expect(t, bok, bwhy) do return
	from_glb, _, _ := quake.write_md3(back, "sheet")
	defer delete(from_glb)
	came, went := normals_of(bytes), normals_of(from_glb)
	if !testing.expect(t, len(came) == len(went), "the scene's own file has the same points") do return
	for n, i in came do testing.expectf(t, went[i] == n, "and the same normals: point %d has %v, not %v", i, went[i], n)
	sized := quake3.model_to_export(m, {{color = 1}}, 1.0 / quake.Q1_SCALE)
	out, _, _ := quake.write_md3(sized, "sheet")
	defer delete(out)
	testing.expect(t, string(out) == string(bytes), "and from the scene")

	// A flat face has its own normal, whatever the file said.
	for &f in m.faces do f.smooth = false
	testing.expect(t, scene.mesh_corner_normals(&m) == nil, "faces made flat don't wear them")
}

@(test)
only_what_was_changed_loses_its_normals :: proc(t: ^testing.T) {
	bytes := file()
	defer delete(bytes)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	read, _, _ := quake.read_md3(bytes)
	id := scene.add_mesh(&s, read)
	m := scene.find_mesh(&s, id)
	was := normals_of(bytes)

	corner: u32   // the sheet's last point, in two triangles
	for p, v in m.positions do if p.x == 4 && p.z == 5 do corner = u32(v)
	before := scene.mesh_edit_begin(&s, id)
	m.positions[corner].y += 1
	m.version += 1
	scene.mesh_edit_commit(&s, &h, id, before)
	kept := scene.mesh_corner_normals(m)
	for c, i in m.corners do testing.expect(t, (kept[i] < 0) == (c.vertex == corner), "the moved point has none, its neighbours still do")
	moved, _, _ := quake.write_md3(m^, "sheet")
	defer delete(moved)
	now := normals_of(moved)
	changed := 0
	for n, i in now do if n != was[i] do changed += 1
	testing.expectf(t, len(now) == len(was) && changed >= 1 && changed <= 2, "one point's normal is worked out anew, in each frame: %d", changed)

	testing.expect(t, scene.undo(&s, &h), "undo")
	back, _, _ := quake.write_md3(scene.find_mesh(&s, id)^, "sheet")
	defer delete(back)
	testing.expect(t, string(back) == string(bytes), "undo brings it back")

	part, pok := scene.mesh_separate(scene.find_mesh(&s, id), {0, 1, 2})
	defer scene.mesh_destroy(&part)
	alone := scene.mesh_corner_normals(&part)
	testing.expect(t, pok && len(alone) == 9, "a part taken off keeps its own")
	for n in alone do testing.expect(t, n >= 0, "every corner of it")
}

@(test)
kept_normals_turn_with_the_whole_model :: proc(t: ^testing.T) {
	bytes := file()
	defer delete(bytes)
	m, _, _ := quake.read_md3(bytes)
	defer scene.mesh_destroy(&m)
	of := scene.mesh_corner_normals(&m)
	turn := linalg.matrix4_rotate(f32(math.PI / 2), scene.Vec3{0, 1, 0})   // x goes to -z, z to x
	stretch := linalg.matrix4_scale(scene.Vec3{2, 1, 1})
	mirror := linalg.matrix4_scale(scene.Vec3{-1, 1, 1})
	for xf, way in ([3]scene.Mat4{turn, stretch, mirror}) {
		joined := scene.mesh_clone(m)
		defer scene.mesh_destroy(&joined)
		if !testing.expect(t, scene.mesh_attach(&joined, m, linalg.matrix4_translate(scene.Vec3{9, 0, 0}) * xf), "it joins") do return
		kept := scene.mesh_corner_normals(&joined)
		if !testing.expect(t, len(kept) == 2 * len(of), "both have normals") do return
		for f, fi in m.faces do for k in 0 ..< 3 do for frame in 0 ..< 2 {
			old := int(f.first) + k
			new := len(of) + int(f.first) + (2 - k if way == 2 else k)
			n := scene.mesh_kept_normal(m, of[old], frame)
			testing.expect(t, scene.mesh_kept_normal(joined, kept[old], frame) == n, "the first one's are as they were")
			want: scene.Vec3
			switch way {
			case 0: want = {n.z, n.y, -n.x}
			case 1: want = linalg.normalize(scene.Vec3{n.x / 2, n.y, n.z})
			case 2: want = {-n.x, n.y, n.z}
			}
			if !testing.expectf(t, kept[new] >= 0 && linalg.length(scene.mesh_kept_normal(joined, kept[new], frame) - want) < 1e-4, "way %d, face %d: %v, not %v", way, fi, scene.mesh_kept_normal(joined, max(kept[new], 0), frame), want) do return
		}
	}
}
