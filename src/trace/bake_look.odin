// SPDX-License-Identifier: GPL-2.0-or-later
// What a metal thing has around it, for a game that shows metal by a picture of its room.
package trace

import "src:maths"

@(private) LOOK_SAMPLES :: 16
@(private) METAL_THING :: f32(4)   // longest side; larger metal is part of the room and stays in the picture

@(private)
shape_is_metal :: proc(fs: ^Flat_Scene, sh: ^Flat_Shape) -> bool {
	return sh.metal > 0 || (sh.mat >= 0 && sh.mat < len(fs.graph_materials) && fs.graph_materials[sh.mat].graph.out[.Metal] > 0)
}

@(private)
is_metal_thing :: proc(fs: ^Flat_Scene, sh: ^Flat_Shape) -> bool {
	box := shape_bounds(sh^)
	size := box.max - box.min
	return shape_is_metal(fs, sh) && max(size.x, size.y, size.z) <= METAL_THING
}

// The middle of the metal thing nearest to the middle of them all, so never inside a wall between two.
// Without things, the same of larger metal. False without metal.
// shortcut: metal inside booleans alone doesn't count; give it a look when a level shows it.
bake_metal_eye :: proc(b: ^Baker) -> (eye: Vec3, ok: bool) {
	fs := &b.snap.scene
	for things in ([]bool{true, false}) {
		wanted :: proc(fs: ^Flat_Scene, sh: ^Flat_Shape, things: bool) -> bool {
			return is_metal_thing(fs, sh) if things else shape_is_metal(fs, sh)
		}
		sum, count := Vec3{}, f32(0)
		for &sh in fs.shapes do if wanted(fs, &sh, things) {
			box := shape_bounds(sh)
			sum += (box.min + box.max) / 2
			count += 1
		}
		if count == 0 do continue
		near := INF
		for &sh in fs.shapes do if wanted(fs, &sh, things) {
			box := shape_bounds(sh)
			at := (box.min + box.max) / 2
			if d := maths.length(at - sum / count); d < near do near, eye = d, at
		}
		return eye, true
	}
	return {}, false
}

// The light arriving at eye from each direction, lit as the baked walls are, and the distance it
// comes from, -1 for the sky. Metal things are left out: the picture is what they all mirror.
bake_look :: proc(b: ^Baker, eye: Vec3, dirs, light: []Vec3, far: []f32, progress: proc(done, total: int) -> bool = nil) -> (ok: bool) {
	assert(len(dirs) == len(light) && len(dirs) == len(far))
	Look :: struct {
		b:           ^Baker,
		eye:         Vec3,
		dirs, light: []Vec3,
		far:         []f32,
		things:      map[u32]bool,   // by scene node; only read by the workers
	}
	l := Look{b = b, eye = eye, dirs = dirs, light = light, far = far}
	defer delete(l.things)
	fs := &b.snap.scene
	for &sh in fs.shapes do if is_metal_thing(fs, &sh) do l.things[sh.node] = true
	return bake_each(len(dirs), &l, proc(data: rawptr, i: int) {
		l := (^Look)(data)
		fs := &l.b.snap.scene
		d := l.dirs[i]
		from := l.eye
		l.far[i] = -1
		for _ in 0 ..< 64 {
			h, found := hit_copy(fs, Ray{from, d}, 1e-4)
			if !found do break
			// The back of a surface: the eye is inside this one.
			if !(h.node in l.things) && !(h.metal > 0 && dot(h.normal, d) > 0) {
				l.far[i] = maths.length(h.point - l.eye)
				break
			}
			from = h.point + d * max(surface_offset(h.point), 2e-4)
		}
		sum := Vec3{}
		for k in 0 ..< LOOK_SAMPLES {
			rng := maths.rng_spread(hash3(l.b.seed, u64(i), 5), u32(k))
			sum += trace_path(fs, Ray{from, d}, &rng, u64(k), 0, true)
		}
		l.light[i] = sum / LOOK_SAMPLES
	}, progress)
}
