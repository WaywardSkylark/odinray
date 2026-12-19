// SPDX-License-Identifier: GPL-2.0-or-later
// Where faces sit on their picture (their corners' texture positions), changed together: moved,
// turned a quarter, scaled and flipped about the middle of the faces' places. Row 0 of the
// picture is v 0, so "down" is +v. No history: the caller makes each change one undo step.
package scene

import "core:math"
import "core:math/linalg"

// The faces' places on the picture: the smallest box holding all their corners.
places_bounds :: proc(m: Mesh, faces: []int) -> (lo, hi: [2]f32, ok: bool) {
	lo, hi = {max(f32), max(f32)}, {min(f32), min(f32)}
	for fi in faces {
		if fi < 0 || fi >= len(m.faces) do continue
		f := m.faces[fi]
		for c in m.corners[f.first:][:f.count] {
			lo, hi = linalg.min(lo, c.uv), linalg.max(hi, c.uv)
			ok = true
		}
	}
	return
}

// Change every corner of the faces with `change`, about the middle of their places.
@(private = "file")
places_each :: proc(m: ^Mesh, faces: []int, change: proc(uv, middle: [2]f32, data: [2]f32) -> [2]f32, data: [2]f32) -> bool {
	lo, hi, ok := places_bounds(m^, faces)
	if !ok do return false
	middle := (lo + hi) / 2
	done := make(map[int]bool, len(faces), context.temp_allocator)   // a face named twice changes once
	for fi in faces {
		if fi < 0 || fi >= len(m.faces) || done[fi] do continue
		done[fi] = true
		f := m.faces[fi]
		for &c in m.corners[f.first:][:f.count] do c.uv = change(c.uv, middle, data)
	}
	m.version += 1
	return true
}

// Move the faces' places by `by` (texture units).
places_move :: proc(m: ^Mesh, faces: []int, by: [2]f32) -> bool {
	return places_each(m, faces, proc(uv, _, by: [2]f32) -> [2]f32 { return uv + by }, by)
}

// Turn the faces' places a quarter clockwise, as the picture is seen (v grows down).
places_turn :: proc(m: ^Mesh, faces: []int) -> bool {
	return places_each(m, faces, proc(uv, mid, _: [2]f32) -> [2]f32 {
		d := uv - mid
		return mid + {-d.y, d.x}
	}, {})
}

// Scale the faces' places by `factor` about their middle.
places_scale :: proc(m: ^Mesh, faces: []int, factor: f32) -> bool {
	if factor <= 0 do return false
	return places_each(m, faces, proc(uv, mid, f: [2]f32) -> [2]f32 { return mid + (uv - mid) * f.x }, {factor, factor})
}

// Flip the faces' places left for right (across = true) or top for bottom.
places_flip :: proc(m: ^Mesh, faces: []int, across: bool) -> bool {
	return places_each(m, faces, proc(uv, mid, axis: [2]f32) -> [2]f32 {
		out := uv
		if axis.x != 0 do out.x = 2 * mid.x - uv.x
		if axis.y != 0 do out.y = 2 * mid.y - uv.y
		return out
	}, {1, 0} if across else {0, 1})
}

// A move in texture units rounded to whole steps of `grid` texels on a picture of this size;
// grid 0 leaves it as it is.
places_snap :: proc(by: [2]f32, grid, width, height: int) -> [2]f32 {
	if grid <= 0 || width <= 0 || height <= 0 do return by
	size := [2]f32{f32(width), f32(height)} / f32(grid)
	return {math.round(by.x * size.x) / size.x, math.round(by.y * size.y) / size.y}
}
