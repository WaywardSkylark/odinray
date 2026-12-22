// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures on materials. A material's pattern names its picture by number, so a material stays
// a plain value (undo keeps copies of it); the numbers stand for file paths or painted pictures'
// names, kept for the whole run. The texture package fills in the sampler.
package scene

import "base:runtime"
import "core:math"
import "core:strings"
import "core:sync"

@(private = "file")
picture_names: [dynamic]string
@(private = "file")
picture_lock: sync.Mutex

// The colour of picture `id` at uv (linear RGB), or ok false when it cannot be read.
picture_sampler: proc(id: u32, uv: [2]f32) -> (colour: Vec3, ok: bool)

// The size of picture `id` in pixels, or 0, 0 when it cannot be read.
picture_size: proc(id: u32) -> (w, h: int)

// The number standing for a picture's file path or name: the same name always gets the same one.
picture_intern :: proc(name: string) -> u32 {
	if name == "" do return 0
	sync.mutex_lock(&picture_lock)
	defer sync.mutex_unlock(&picture_lock)
	for n, i in picture_names do if n == name do return u32(i + 1)
	if picture_names == nil do picture_names = make([dynamic]string, runtime.heap_allocator())
	append(&picture_names, strings.clone(name, runtime.heap_allocator()))   // kept for the run, never freed
	return u32(len(picture_names))
}

// The file path or name a picture number stands for; "" for 0 or an unknown number.
picture_name :: proc(id: u32) -> string {
	sync.mutex_lock(&picture_lock)
	defer sync.mutex_unlock(&picture_lock)
	if id == 0 || int(id) > len(picture_names) do return ""
	return picture_names[id - 1]
}

// Where a point of a shape falls on its material's picture: the picture is laid along the two
// axes across the way the surface faces (from above for floors, from the side for walls), one
// copy every 2 * scale units, upright on walls. Levels lay their textures the same way.
picture_uv :: proc(local, normal: Vec3, scale: f32) -> [2]f32 {
	span := 2 * (scale if scale > 0 else 1)
	a := Vec3{abs(normal.x), abs(normal.y), abs(normal.z)}
	p: [2]f32
	if a.y >= a.x && a.y >= a.z {
		p = {local.x, local.z}
	} else if a.x >= a.z {
		p = {local.z, -local.y}
	} else {
		p = {local.x, -local.y}
	}
	uv := p / span + 0.5
	return {uv.x - math.floor(uv.x), uv.y - math.floor(uv.y)}
}

// The pattern as it lies on a terrain: a picture as big as the whole terrain is a map of it, laid
// from above on its slopes too.
terrain_pattern :: proc(p: Pattern, hf: Heightfield) -> Pattern {
	out := p
	out.from_above = p.kind == .Picture && 2 * p.scale >= max(hf.size.x, hf.size.z) * 0.999
	return out
}
