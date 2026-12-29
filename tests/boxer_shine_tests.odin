// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:mem"
import "core:strings"
import "core:testing"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:scene"
import "src:trace"

// The size, the box and the faces' order are what Boxer reads.
@(test)
boxer_room_picture_layout :: proc(t: ^testing.T) {
	// A room 6 wide, 4 high and 10 long around the eye. Its far wall (scene -z, the game's +Y) is red
	// with a white upper half; the right side is open, so the level's end counts there.
	look :: proc(user: rawptr, dirs, light: []scene.Vec3, far: []f32) -> (scene.Vec3, bool) {
		for d, i in dirs {
			side := 0
			for k in 1 ..< 3 do if abs(d[k]) > abs(d[side]) do side = k
			half := [3]f32{3, 2, 5}
			best := f32(1e9)
			for k in 0 ..< 3 do if abs(d[k]) > 1e-9 do best = min(best, half[k] / abs(d[k]))
			far[i] = -1 if d.x > 0 && best * d.x > 2.999 else best
			light[i] = {}
			if side == 2 && d.z < 0 do light[i] = {1, 1, 1} if d.y > 0 else {1, 0, 0}
		}
		return {1, 2, 3}, true
	}
	lvl := levels.Level{have_bounds = true, lo = {-9, -9, -9}, hi = {9, 9, 9}}
	data := quake3.room_picture(&lvl, {look = look})
	if !testing.expect(t, len(data) == 4 + 48 + 6 * 4 * 5461 && string(data[:4]) == "SHN1") do return
	room: [3][4]f32
	copy(mem.slice_to_bytes(room[:]), data[4:52])
	want := [3][4]f32{{-64, -256, 0, 0}, {288, 64, 128, 0}, {32, -96, 64, 0}}
	for row, i in want do for v, k in row do testing.expectf(t, abs(room[i][k] - v) < 0.1, "%v, not %v", room, want)
	// The third face looks along +Y, its first row downwards: red there, white in the last row.
	face := data[52 + 2 * 64 * 64 * 4:][:64 * 64 * 4]
	testing.expect_value(t, [4]u8{face[128], face[129], face[130], face[131]}, [4]u8{255, 0, 0, 255})
	end := (63 * 64 + 32) * 4
	testing.expect_value(t, [4]u8{face[end], face[end + 1], face[end + 2], face[end + 3]}, [4]u8{255, 255, 255, 255})
	testing.expect_value(t, data[52], 0)

	res := quake3.build_map(&lvl, .Boxer, "hall")
	defer delete(res.text)
	testing.expect(t, strings.contains(res.text, "\"_shine\" \"hall\""))
	none := quake3.build_map(&lvl, .Boxer)
	defer delete(none.text)
	testing.expect(t, !strings.contains(none.text, "_shine"))
	testing.expect(t, quake3.room_picture(&lvl, {}) == nil)
}

// Metal things stay out of the picture; the wall behind them is in it, at its distance.
@(test)
metal_looks_past_metal_things :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	paint := scene.add_material(&s, scene.Material{color = {0.8, 0.1, 0.1}, roughness = 1})
	metal := scene.add_material(&s, scene.Material{color = {0.9, 0.9, 0.9}, roughness = 0.1, metal = 1})
	add :: proc(s: ^scene.Scene, shape: scene.Shape, at: maths.Vec3, material: scene.Material_ID) {
		scene.add_node(s, "Thing", shape, at, material)
	}
	{
		b := trace.bake_prepare(&s)
		defer trace.bake_free(b)
		_, found := trace.bake_metal_eye(b)
		testing.expect(t, !found)
	}
	add(&s, scene.Sphere{radius = 0.5}, {0, 1, 0}, metal)
	add(&s, scene.Sphere{radius = 0.5}, {2, 1, 0}, metal)
	add(&s, scene.Box{size = {1, 20, 20}}, {5.5, 1, 0}, paint)
	b := trace.bake_prepare(&s)
	defer trace.bake_free(b)
	eye, ok := trace.bake_metal_eye(b)
	testing.expect(t, ok && maths.length(eye - maths.Vec3{0, 1, 0}) < 1e-4)
	dirs := [2]maths.Vec3{{1, 0, 0}, {-1, 0, 0}}
	light: [2]maths.Vec3
	far: [2]f32
	testing.expect(t, trace.bake_look(b, eye, dirs[:], light[:], far[:]))
	testing.expectf(t, abs(far[0] - 5) < 0.01 && far[1] == -1, "%v", far)
	testing.expectf(t, light[0].x > light[0].y * 3 && light[1].z > 0, "%v", light)
}
