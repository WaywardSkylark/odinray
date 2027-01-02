// SPDX-License-Identifier: GPL-2.0-or-later
// The light grid of a Boxer level lit by odinray.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:scene"

@(private = "file")
Vec3 :: scene.Vec3
@(private = "file")
SUN, SKY :: f32(0.6), f32(0.1)

// Two rooms side by side, the left one in the sun from above and the left, the right one dark.
@(private = "file")
WALL :: [2]f32{0, 8}
@(private = "file")
sunny :: proc(user: rawptr, points, normals: []Vec3, out: []Vec3) -> bool {
	(^int)(user)^ += len(points)
	sun := linalg.normalize(Vec3{-1, 0, 1})
	for p, i in points {
		out[i] = 0
		if quake.to_quake(p).x > WALL[1] do continue
		n := linalg.normalize(quake.to_quake(normals[i]))
		out[i] = SKY + SUN * max(linalg.dot(n, sun), 0)
	}
	return true
}

// A level of nothing but boxes, as a compiler leaves it.
@(private = "file")
boxes_bsp :: proc(boxes: [][2]Vec3, lo, hi: Vec3, entities: string, points: int) -> []u8 {
	put :: proc(b: ^[dynamic]u8, values: ..any) {
		for v in values {
			bits: u32
			switch x in v {
			case int: bits = u32(i32(x))
			case f32: bits = transmute(u32)x
			}
			append(b, u8(bits), u8(bits >> 8), u8(bits >> 16), u8(bits >> 24))
		}
	}
	lumps: [quake3.BSP_LUMP_COUNT][dynamic]u8
	for &l in lumps do l.allocator = context.temp_allocator
	append(&lumps[0], entities)
	for len(lumps[0]) % 4 != 0 do append(&lumps[0], 0)
	for _ in 0 ..< 16 do put(&lumps[1], 0)
	put(&lumps[1], 0, 1)
	for b, i in boxes {
		put(&lumps[8], i * 6, 6, 0)
		for axis in 0 ..< 3 do for side in 0 ..< 2 {
			n: Vec3
			n[axis] = f32(side * 2 - 1)
			put(&lumps[9], i * 6 + axis * 2 + side, 0)
			put(&lumps[2], n.x, n.y, n.z, b[side][axis] * n[axis])
		}
	}
	put(&lumps[7], lo.x, lo.y, lo.z, hi.x, hi.y, hi.z, 0, 0, 0, len(boxes))
	for _ in 0 ..< points do put(&lumps[15], 0x01010101, 0x01010101)
	out := make([dynamic]u8, context.temp_allocator)
	append(&out, "IBSP")
	put(&out, 46)
	at := 8 + 8 * len(lumps)
	for l in lumps {
		put(&out, at, len(l))
		at += len(l)
	}
	for l in lumps do append(&out, ..l[:])
	return out[:]
}

// What the game shows of a white side facing n there: its own way through the eight points round it.
@(private = "file")
shown :: proc(grid: []u8, g: quake3.Grid, at, n: Vec3) -> f32 {
	total, even, directed: f32
	way: Vec3
	corner: for k in 0 ..< 8 {
		weight := f32(1)
		index, stride := 0, 1
		for i in 0 ..< 3 {
			x := (at[i] - g.origin[i]) / g.size[i]
			c := clamp(int(math.floor(x)), 0, g.dim[i] - 1)
			part := x - math.floor(x)
			if k & (1 << uint(i)) != 0 {
				c += 1
				if c >= g.dim[i] do continue corner
				weight *= part
			} else do weight *= 1 - part
			index += c * stride
			stride *= g.dim[i]
		}
		b := grid[index * 8:][:8]
		if b[0] | b[1] | b[2] == 0 do continue
		total += weight
		even += weight * f32(b[0]) * 4
		directed += weight * f32(b[3]) * 4
		up, round := f32(b[6]) * math.TAU / 256, f32(b[7]) * math.TAU / 256
		way += weight * Vec3{math.cos(round) * math.sin(up), math.sin(round) * math.sin(up), math.cos(up)}
	}
	if total > 0 && total < 0.99 do even, directed = even / total, directed / total
	return even * 0.6 + 32 + directed * max(linalg.dot(linalg.normalize0(way), n), 0)
}

// Nothing can shine through to the other side there, so the points on this side all stay.
@(test)
grid_keeps_its_points_at_a_wall_with_something_solid_behind :: proc(t: ^testing.T) {
	lo, hi := Vec3{-136, -136, -8}, Vec3{136, 136, 136}
	boxes := [][2]Vec3{{lo, {136, 136, 0}}, {{4, -136, 0}, {12, 136, 128}}, {{13, -136, 0}, {136, 136, 128}}}
	for step in ([]int{16, 24, 40}) {
		size := f32(step)
		count := 1
		for i in 0 ..< 3 do count *= int(math.floor(hi[i] / size)) - int(math.ceil(lo[i] / size)) + 1
		data := boxes_bsp(boxes, lo, hi, fmt.tprintf("{{\n\"classname\" \"worldspawn\"\n\"gridsize\" \"%d %d %d\"\n}}\n", step, step, step), count)
		asked := 0
		ok, why := quake3.bake_grid(data, {bake = sunny, user = &asked})
		defer delete(why)
		if !testing.expectf(t, ok, "step %d: %s", step, why) do return
		_, lumps, _ := quake3.read_bsp_header(data)
		g, _ := quake3.grid_of(data, lumps)
		grid := data[lumps[15].offset:][:lumps[15].length]
		at := Vec3{0, 0, math.ceil(40 / size) * size}
		index, stride := 0, 1
		for i in 0 ..< 3 {
			index += int((at[i] - g.origin[i]) / g.size[i]) * stride
			stride *= g.dim[i]
		}
		testing.expectf(t, grid[index * 8] != 0, "step %d: nothing at %v, just before the wall", step, at)
	}
}

@(test)
grid_takes_the_light_of_its_own_side_of_a_thin_wall :: proc(t: ^testing.T) {
	lo, hi := Vec3{-136, -136, -8}, Vec3{136, 136, 136}
	boxes := [][2]Vec3 {
		{lo, {136, 136, 0}}, {{-136, -136, 128}, hi},
		{{WALL[0], -136, 0}, {WALL[1], 136, 128}},
	}
	// The wall lies differently to the points each time: one in it, or one close to it on either side.
	for step in ([]int{16, 24, 40}) {
		size := f32(step)
		count := 1
		for i in 0 ..< 3 do count *= int(math.floor(hi[i] / size)) - int(math.ceil(lo[i] / size)) + 1
		entities := fmt.tprintf("{{\n\"classname\" \"worldspawn\"\n\"gridsize\" \"%d %d %d\"\n}}\n", step, step, step)
		data := boxes_bsp(boxes, lo, hi, entities, count)
		asked := 0
		ok, why := quake3.bake_grid(data, {bake = sunny, user = &asked})
		defer delete(why)
		if !testing.expectf(t, ok, "step %d: %s", step, why) do return
		_, lumps, _ := quake3.read_bsp_header(data)
		g, found := quake3.grid_of(data, lumps)
		testing.expect(t, found && g.size == size)
		testing.expect(t, asked > 0 && asked < count * 6)
		grid := data[lumps[15].offset:][:lumps[15].length]
		in_wall := 0
		for i in 0 ..< count do if grid[i * 8] | grid[i * 8 + 1] | grid[i * 8 + 2] == 0 do in_wall += 1
		testing.expect(t, in_wall > 0)
		// Every thing in the dark room, also one that hangs on the wall, stays dark; those in the sun have it on the side to the sun.
		for y := f32(-90); y <= 90; y += 15 do for z := f32(8); z < 120; z += 13 {
			for x := WALL[1] + 2; x < 90; x += 2 {
				if step != 40 || x > WALL[1] + 16 do testing.expectf(t, shown(grid, g, {x, y, z}, {-1, 0, 0}) < 36, "step %d: sun in the dark room at %v %v %v", step, x, y, z)
			}
			for x := WALL[0] - 20; x > -90; x -= 7 {
				lit, back := shown(grid, g, {x, y, z}, {-1, 0, 0}), shown(grid, g, {x, y, z}, {1, 0, 0})
				wall := f32(levels.lightmap_rgb(SKY + SUN * math.SQRT_TWO / 2, 1)[0])
				shade := f32(levels.lightmap_rgb(SKY, 1)[0])
				testing.expectf(t, abs(lit - wall) < 16 && abs(back - shade) < 16, "step %d at %v: %v and %v, the walls have %v and %v", step, x, lit, back, wall, shade)
			}
		}
	}
}

@(test)
grid_size_is_bounded_and_only_for_boxer_levels_lit_by_odinray :: proc(t: ^testing.T) {
	testing.expect_value(t, quake3.grid_step({700, 1000, 400}), 16)
	for size in ([]Vec3{{4096, 4096, 1024}, {32768, 32768, 4096}, {131072, 131072, 65536}}) {
		n := [3]int{int(size.x), int(size.y), int(size.z)} / quake3.grid_step(size) + 1
		testing.expect(t, n.x * n.y * n.z <= quake3.GRID_POINTS)
	}
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	for game in quake3.Game {
		plain := quake3.build_map(&lvl, game)
		defer delete(plain.text)
		testing.expect(t, !strings.contains(plain.text, "gridsize"))
	}
}
