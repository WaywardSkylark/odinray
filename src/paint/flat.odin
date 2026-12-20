// SPDX-License-Identifier: GPL-2.0-or-later
// Pixel tools for a picture seen flat: fill an area of one colour, and read a pixel's colour.
package paint

import "core:math"
import "core:sync"
import "src:scene"
import "src:texture"

// Fill the area of pixels joined to x, y (side by side, not corner to corner) that have exactly
// its colour with `colour` (linear RGB) at `opacity`. Inside a paint stroke the change is part
// of the stroke's undo step. Returns how many pixels changed.
picture_fill :: proc(tex: ^texture.Texture, x, y: int, colour: scene.Vec3, opacity: f32) -> int {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	if tex == nil || x < 0 || y < 0 || x >= tex.width || y >= tex.height || len(tex.pixels) < tex.width * tex.height * 4 do return 0
	w, h := tex.width, tex.height
	at := (y * w + x) * 4
	was := [4]u8{tex.pixels[at], tex.pixels[at + 1], tex.pixels[at + 2], tex.pixels[at + 3]}
	op := clamp(opacity, 0, 1)
	want: [4]u8
	for k in 0 ..< 3 {
		old := texture.srgb_to_linear(f32(was[k]) / 255)
		mixed := old + (clamp(colour[k], 0, 1) - old) * op
		want[k] = u8(clamp(int(math.round(linear_to_srgb(mixed) * 255)), 0, 255))
	}
	want[3] = 255
	if want == was do return 0
	st: ^Stroke
	if active_strokes != nil {
		if found, has := active_strokes[tex]; has && found.active do st = found
	}
	seen := make([]bool, w * h, context.temp_allocator)
	todo := make([dynamic][2]int, 0, 64, context.temp_allocator)
	append(&todo, [2]int{x, y})
	seen[y * w + x] = true
	changed := 0
	for len(todo) > 0 {
		p := pop(&todo)
		i := (p.y * w + p.x) * 4
		if st != nil do stroke_snapshot_tile(st, tex, p.x / TILE, p.y / TILE)
		copy(tex.pixels[i:i + 4], want[:])
		changed += 1
		for d in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			q := p + d
			if q.x < 0 || q.y < 0 || q.x >= w || q.y >= h || seen[q.y * w + q.x] do continue
			j := (q.y * w + q.x) * 4
			here := [4]u8{tex.pixels[j], tex.pixels[j + 1], tex.pixels[j + 2], tex.pixels[j + 3]}
			if here != was do continue
			seen[q.y * w + q.x] = true
			append(&todo, q)
		}
	}
	tex.version += 1
	texture.texture_mark_dirty(tex)
	if tex.owner_scene != nil {
		if m := scene.find_mesh(tex.owner_scene, tex.owner_mesh); m != nil do m.version += 1
		scene.touch(tex.owner_scene)
	} else if st != nil {
		if m := scene.find_mesh(st.scr, st.mesh_id); m != nil do m.version += 1
		scene.touch(st.scr)
	}
	return changed
}

// The colour of pixel x, y (linear RGB, as paint colours are kept).
picture_colour_at :: proc(tex: ^texture.Texture, x, y: int) -> (colour: scene.Vec3, ok: bool) {
	if tex == nil || x < 0 || y < 0 || x >= tex.width || y >= tex.height || len(tex.pixels) < tex.width * tex.height * 4 do return {}, false
	i := (y * tex.width + x) * 4
	for k in 0 ..< 3 do colour[k] = texture.srgb_to_linear(f32(tex.pixels[i + k]) / 255)
	return colour, true
}
