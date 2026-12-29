// SPDX-License-Identifier: GPL-2.0-or-later
// Boxer's room picture, maps/NAME.shine: "SHN1", the room's low and high corners and the eye as four
// floats each in map units, then a cube of 64 texels a side and its smaller sizes down to 1, RGBA.
package quake3

import "core:math"
import "core:mem"
import "core:slice"
import "src:games/quake"
import "src:levels"
import "src:scene"

@(private) SHINE_SIDE :: 64

// Right, down and forward of each face, in the graphics card's order and the game's axes.
@(private)
SHINE_FACES := [6][3]scene.Vec3{
	{{0, 0, -1}, {0, -1, 0}, {1, 0, 0}}, {{0, 0, 1}, {0, -1, 0}, {-1, 0, 0}},
	{{1, 0, 0}, {0, 0, 1}, {0, 1, 0}},   {{1, 0, 0}, {0, 0, -1}, {0, -1, 0}},
	{{1, 0, 0}, {0, -1, 0}, {0, 0, 1}},  {{-1, 0, 0}, {0, -1, 0}, {0, 0, -1}},
}

// The characters Boxer takes in worldspawn's _shine.
@(private)
shine_name_ok :: proc(stem: string) -> bool {
	for c in stem do switch c {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '-':
	case: return false
	}
	return stem != ""
}

// The picture in temp memory; nil when nothing is metal, nobody can look or the bake is stopped.
room_picture :: proc(lvl: ^levels.Level, baker: levels.Lightmap_Baker) -> []u8 {
	if baker.look == nil || !lvl.have_bounds do return nil
	COUNT :: 6 * SHINE_SIDE * SHINE_SIDE
	dirs := make([]scene.Vec3, COUNT, context.temp_allocator)
	light := make([]scene.Vec3, COUNT, context.temp_allocator)
	far := make([]f32, COUNT, context.temp_allocator)
	along := make([]f32, COUNT, context.temp_allocator)   // of a direction, how much goes straight out through its face
	for axes, f in SHINE_FACES do for y in 0 ..< SHINE_SIDE do for x in 0 ..< SHINE_SIDE {
		u, v := (f32(x) + 0.5) * 2 / SHINE_SIDE - 1, (f32(y) + 0.5) * 2 / SHINE_SIDE - 1
		i := (f * SHINE_SIDE + y) * SHINE_SIDE + x
		along[i] = 1 / math.sqrt(1 + u * u + v * v)
		dirs[i] = quake.from_quake_dir((axes[2] + axes[0] * u + axes[1] * v) * along[i])
	}
	at, ok := baker.look(baker.user, dirs, light, far)
	if !ok do return nil

	// The room: on each side, a distance that a quarter of the looks reach, so what stands in the room
	// isn't taken for its wall, nor what a door shows. The sky counts as the level's end.
	eye, a, b := quake.to_quake(at), quake.to_quake(lvl.lo), quake.to_quake(lvl.hi)
	room := [3][4]f32{2 = {eye.x, eye.y, eye.z, 0}}
	for f in 0 ..< 6 {
		axis, up := f / 2, f % 2 == 0
		end := max(a[axis], b[axis]) - eye[axis] if up else eye[axis] - min(a[axis], b[axis])
		away := make([dynamic]f32, context.temp_allocator)
		for y in 0 ..< SHINE_SIDE do for x in 0 ..< SHINE_SIDE {
			i := (f * SHINE_SIDE + y) * SHINE_SIDE + x
			append(&away, far[i] * along[i] * quake.Q1_SCALE if far[i] >= 0 else end)
		}
		slice.sort(away[:])
		out := max(away[len(away) * 3 / 4], 1)
		if up do room[1][axis] = eye[axis] + out
		else do room[0][axis] = eye[axis] - out
	}

	data := make([dynamic]u8, context.temp_allocator)
	append(&data, "SHN1")
	append(&data, ..mem.slice_to_bytes(room[:]))
	for n := SHINE_SIDE; n >= 1; n /= 2 {
		for c in light[:6 * n * n] {
			rgb := levels.lightmap_rgb(c, 1)
			append(&data, rgb[0], rgb[1], rgb[2], 255)
		}
		h := n / 2
		for f in 0 ..< 6 do for y in 0 ..< h do for x in 0 ..< h {
			i := (f * n + y * 2) * n + x * 2
			light[(f * h + y) * h + x] = (light[i] + light[i + 1] + light[i + n] + light[i + n + 1]) / 4
		}
	}
	return data[:]
}
