// SPDX-License-Identifier: GPL-2.0-or-later
// The light grid: what the game lights moving things with. q3map2 reckons it with its own lamps and sun, and every 64 units only,
// 128 upward: in a small room the next point can be above the roof. For a level lit by a baker the same baker lights it,
// at finer steps, so that a thing takes the light the walls beside it have.
package quake3

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

GRID_STEP :: 16           // Quake units between points, and more in steps of 8 where that makes more than GRID_POINTS
GRID_POINTS :: 1 << 18
@(private = "file") GRID_LUMP :: 15
@(private = "file") TOUCH :: f32(0.25)      // a point so near a wall counts as in it
// How the game uses a point: 0.6 of the even light, and 32 of 255 more for every thing. Its bytes hold a quarter of what is shown.
@(private = "file") EVEN_SHARE, EVEN_MORE, SHOWN :: f32(0.6), f32(32), f32(4)

// The step for a level of this size.
grid_step :: proc(size: scene.Vec3) -> int {
	step := GRID_STEP
	for {
		n := [3]int{int(size.x), int(size.y), int(size.z)} / step + 1
		if n.x * n.y * n.z <= GRID_POINTS do return step
		step += 8
	}
}

Grid :: struct {
	size, origin: scene.Vec3,
	dim:          [3]int,
}

// The grid as the game finds it: by worldspawn's gridsize and the bounds of the first model.
grid_of :: proc(data: []u8, lumps: [BSP_LUMP_COUNT]BSP_Lump) -> (g: Grid, ok: bool) {
	if lumps[7].length < 40 do return
	g.size = {64, 64, 128}
	text := string(data[lumps[0].offset:][:lumps[0].length])
	text = text[:max(strings.index_byte(text, '}'), 0)]
	if at := strings.index(text, "\"gridsize\" \""); at >= 0 {
		rest := text[at + len("\"gridsize\" \""):]
		rest = rest[:max(strings.index_byte(rest, '"'), 0)]
		for &v in g.size {
			n: int
			v, _ = strconv.parse_f32(strings.trim_left_space(rest), &n)
			rest = strings.trim_left_space(rest)[n:]
			if !(v >= 1) do return
		}
	}
	count := 1
	for i in 0 ..< 3 {
		lo, hi := quake.read_f32(data, lumps[7].offset + i * 4), quake.read_f32(data, lumps[7].offset + 12 + i * 4)
		g.origin[i] = g.size[i] * math.ceil(lo / g.size[i])
		g.dim[i] = int((g.size[i] * math.floor(hi / g.size[i]) - g.origin[i]) / g.size[i]) + 1
		if g.dim[i] < 1 || g.dim[i] > lumps[GRID_LUMP].length do return
		count *= g.dim[i]
	}
	return g, count * 8 == lumps[GRID_LUMP].length
}

// Light the grid again with the baker, in place. A point in a wall gives nothing, and the game then takes the points round it. Where a
// wall runs between two points, the one nearer to it gives nothing either: else its light would reach things on the other side.
bake_grid :: proc(data: []u8, baker: levels.Lightmap_Baker) -> (ok: bool, message: string) {
	version, lumps, header_ok := read_bsp_header(data)
	if !header_ok || version != BSP_VERSION do return false, fmt.aprintf("not a Quake III BSP")
	for l in lumps do if l.offset < 0 || l.length < 0 || l.offset + l.length > len(data) do return false, fmt.aprintf("a BSP lump is outside the file")
	if lumps[GRID_LUMP].length == 0 do return true, ""
	g, found := grid_of(data, lumps)
	if !found do return false, fmt.aprintf("the level's light grid is not as large as its gridsize says")
	count := g.dim.x * g.dim.y * g.dim.z
	step := [3]int{1, g.dim.x, g.dim.x * g.dim.y}
	solid := make([]bool, count)
	defer delete(solid)
	// The wall between a point and the next along each axis: how far it is from either, 0 for none.
	walls := make([][3][2]f32, count)
	defer delete(walls)
	grid_walls(data, lumps, g, solid, walls)

	open := make([dynamic]int, 0, count)
	defer delete(open)
	for s, i in solid do if !s do append(&open, i)
	AXES :: 6
	points := make([]scene.Vec3, len(open) * AXES)
	normals := make([]scene.Vec3, len(points))
	colors := make([]scene.Vec3, len(points))
	defer delete(points)
	defer delete(normals)
	defer delete(colors)
	for p, k in open {
		at := g.origin + {f32(p % g.dim.x), f32(p / g.dim.x % g.dim.y), f32(p / step.z)} * g.size
		for side in 0 ..< AXES {
			points[k * AXES + side] = quake.from_quake(at)
			normals[k * AXES + side] = quake.from_quake_dir(grid_side(side))
		}
	}
	if !baker.bake(baker.user, points, normals, colors) do return false, fmt.aprintf("export canceled")

	grid := data[lumps[GRID_LUMP].offset:][:count * 8]
	for &b in grid do b = 0
	bright := make([]f32, count)
	defer delete(bright)
	for p, k in open {
		seen: [AXES][3]f32
		for side in 0 ..< AXES {
			rgb := levels.lightmap_rgb(colors[k * AXES + side], 1)
			seen[side] = {f32(rgb[0]), f32(rgb[1]), f32(rgb[2])}
			bright[p] += seen[side].r + seen[side].g + seen[side].b
		}
		grid_sample(grid[p * 8:][:8], seen)
	}

	dropped := make([]bool, count)
	defer delete(dropped)
	for wall, p in walls do for d, axis in wall do if d != {} {
		pair := [2]int{p, p + step[axis]}
		if solid[pair[0]] || solid[pair[1]] do continue   // nothing shines through to a point in something solid
		near := 0 if d[0] < d[1] - 0.01 || (d[0] < d[1] + 0.01 && bright[pair[0]] > bright[pair[1]]) else 1
		// Only one that leaves another point on its own side.
		leaves :: proc(solid, dropped: []bool, walls: [][3][2]f32, dim, step: [3]int, p, axis, way: int) -> bool {
			at := p / step[axis] % dim[axis] + way
			if at < 0 || at >= dim[axis] do return false
			next := p + way * step[axis]
			return !solid[next] && !dropped[next] && walls[min(p, next)][axis] == {}
		}
		for side in ([2]int{near, 1 - near}) do if leaves(solid, dropped, walls, g.dim, step, pair[side], axis, side * 2 - 1) {
			dropped[pair[side]] = true
			break
		}
	}
	for gone, p in dropped do if gone do for &b in grid[p * 8:][:8] do b = 0
	return true, ""
}

@(private = "file")
grid_side :: proc(side: int) -> (n: scene.Vec3) {
	n[side / 2] = 1 if side % 2 == 0 else -1
	return
}

// The game lights a thing with an even light, and one from a direction. Those that come nearest to the light on the six sides.
@(private = "file")
grid_sample :: proc(out: []u8, seen: [6][3]f32) {
	way: scene.Vec3
	for c, side in seen do way += grid_side(side) * (c.r + c.g + c.b)
	length := math.sqrt(way.x * way.x + way.y * way.y + way.z * way.z)
	way = way / length if length > 1 else {0, 0, 1}
	mean, spread: f32
	for side in 0 ..< 6 do mean += max(way[side / 2] * grid_side(side)[side / 2], 0) / 6
	for side in 0 ..< 6 {
		x := max(way[side / 2] * grid_side(side)[side / 2], 0) - mean
		spread += x * x
	}
	for channel in 0 ..< 3 {
		middle, along: f32
		for c in seen do middle += c[channel] / 6
		for c, side in seen do along += (max(way[side / 2] * grid_side(side)[side / 2], 0) - mean) * c[channel]
		directed := clamp(along / spread, 0, middle / mean)
		even := middle - directed * mean
		// 0 0 0 would say that the point is in a wall.
		out[channel] = u8(clamp((even - EVEN_MORE) / EVEN_SHARE / SHOWN + 0.5, 1, 255))
		out[3 + channel] = u8(clamp(directed / SHOWN + 0.5, 0, 255))
	}
	turn :: proc(a: f32) -> u8 { return u8(int(math.round(a * 256 / (2 * math.PI))) & 255) }
	out[6], out[7] = turn(math.acos(clamp(way.z, -1, 1))), turn(math.atan2(way.y, way.x))
}

// Which points are in a solid brush, and where one is between two points.
@(private = "file")
grid_walls :: proc(data: []u8, lumps: [BSP_LUMP_COUNT]BSP_Lump, g: Grid, solid: []bool, walls: [][3][2]f32) {
	part :: proc(data: []u8, l: BSP_Lump) -> []u8 { return data[l.offset:][:l.length] }
	get :: proc(b: []u8, at: int) -> int { return int(i32(quake.read_le32(b, at))) if at >= 0 && at + 4 <= len(b) else -1 }
	shaders, planes, models := part(data, lumps[1]), part(data, lumps[2]), part(data, lumps[7])
	brushes, sides := part(data, lumps[8]), part(data, lumps[9])
	step := [3]int{1, g.dim.x, g.dim.x * g.dim.y}
	Plane :: struct { normal: scene.Vec3, distance: f32 }
	faces := make([dynamic]Plane, context.temp_allocator)
	// The first model's: others are doors and lifts.
	first := get(models, 32)
	for b in first ..< min(first + get(models, 36), len(brushes) / 12) {
		side, number, shader := get(brushes, b * 12), get(brushes, b * 12 + 4), get(brushes, b * 12 + 8)
		if first < 0 || shader < 0 || get(shaders, shader * 72 + 68) & 1 == 0 || number < 6 do continue   // 1: solid
		clear(&faces)
		lo, hi := scene.Vec3(min(f32)), scene.Vec3(max(f32))
		for s in side ..< side + number {
			at := get(sides, s * 8) * 16
			if at < 0 || at + 16 > len(planes) do break
			f := Plane{{quake.read_f32(planes, at), quake.read_f32(planes, at + 4), quake.read_f32(planes, at + 8)}, quake.read_f32(planes, at + 12)}
			append(&faces, f)
			// Every brush has its six outermost sides among them, each along an axis.
			for v, i in f.normal do if v == 1 do hi[i] = min(hi[i], f.distance)
			else if v == -1 do lo[i] = max(lo[i], -f.distance)
		}
		if len(faces) != number do continue
		from, to: [3]int
		for i in 0 ..< 3 {
			from[i] = int(clamp(math.ceil((lo[i] - TOUCH - g.origin[i]) / g.size[i]), 0, f32(g.dim[i])))
			to[i] = int(clamp(math.floor((hi[i] + TOUCH - g.origin[i]) / g.size[i]), -1, f32(g.dim[i] - 1)))
		}
		for axis in 0 ..< 3 {
			u, v := (axis + 1) % 3, (axis + 2) % 3
			for i in from[u] ..= to[u] do for j in from[v] ..= to[v] {
				line := g.origin
				line[u] += f32(i) * g.size[u]
				line[v] += f32(j) * g.size[v]
				line[axis] = 0
				a, b := min(f32), max(f32)
				for f in faces {
					rest := f.distance + TOUCH - (f.normal.x * line.x + f.normal.y * line.y + f.normal.z * line.z)
					n := f.normal[axis]
					if abs(n) < 1e-6 {
						if rest < 0 do b = min(f32)
					} else if n > 0 do b = min(b, rest / n)
					else do a = max(a, rest / n)
				}
				if a > b do continue
				row := i * step[u] + j * step[v]
				in_first, in_last := math.ceil((a - g.origin[axis]) / g.size[axis]), math.floor((b - g.origin[axis]) / g.size[axis])
				for k in int(max(in_first, 0)) ..= int(min(in_last, f32(g.dim[axis] - 1))) do solid[row + k * step[axis]] = true
				if in_first <= in_last || in_last < 0 || in_first > f32(g.dim[axis] - 1) do continue
				d := &walls[row + int(in_last) * step[axis]][axis]
				before, after := a - (g.origin[axis] + in_last * g.size[axis]), g.origin[axis] + in_first * g.size[axis] - b
				d^ = {before, after} if d^ == {} else {min(d[0], before), min(d[1], after)}
			}
		}
	}
}
