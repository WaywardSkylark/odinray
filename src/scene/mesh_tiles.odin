// SPDX-License-Identifier: GPL-2.0-or-later
// Tile texturing: one small picture (the sheet) cut into square tiles, and each face showing one
// whole tile, turned and mirrored as asked. Only the corners' texture positions and the face's
// group change, so nothing needs unwrapping and every file that keeps texture positions keeps it.
package scene

import "core:math/linalg"
import "core:strings"

// The group whose picture is the sheet. Faces given a tile move into it.
TILES_GROUP :: "tiles"

// How many whole tiles of `tile` pixels fit across and down a sheet.
tile_grid :: proc(sheet_w, sheet_h, tile: int) -> (cols, rows: int) {
	if tile <= 0 do return 0, 0
	return sheet_w / tile, sheet_h / tile
}

// The tile under a texture position on the sheet, or -1 off the whole tiles.
tile_at :: proc(sheet_w, sheet_h, tile: int, uv: [2]f32) -> int {
	cols, rows := tile_grid(sheet_w, sheet_h, tile)
	if cols <= 0 || rows <= 0 || uv.x < 0 || uv.y < 0 do return -1
	x, y := int(uv.x * f32(sheet_w)) / tile, int(uv.y * f32(sheet_h)) / tile
	if x >= cols || y >= rows do return -1
	return y * cols + x
}

// The square a tile covers on the sheet, as texture positions: top-left and bottom-right.
// Row 0 of the picture is v 0.
tile_rect :: proc(sheet_w, sheet_h, tile, index: int) -> (lo, hi: [2]f32, ok: bool) {
	cols, rows := tile_grid(sheet_w, sheet_h, tile)
	if index < 0 || index >= cols * rows do return
	x, y := index % cols, index / cols
	lo = {f32(x * tile) / f32(sheet_w), f32(y * tile) / f32(sheet_h)}
	hi = {f32((x + 1) * tile) / f32(sheet_w), f32((y + 1) * tile) / f32(sheet_h)}
	return lo, hi, true
}

// Where each corner of a face sits on its tile, 0..1 across and down (0 is the top). A triangle
// takes three corners of the tile, a quad all four, in the face's own corner order; any other
// face is laid flat along its first edge and fitted to the tile. Then mirrored (left for right)
// and turned a quarter `turns` times.
tile_face_spots :: proc(m: Mesh, face: int, turns: int, mirror: bool, out: [][2]f32) -> bool {
	f := m.faces[face]
	if int(f.count) != len(out) || f.count < 3 do return false
	switch f.count {
	case 3:
		square := [3][2]f32{{0, 1}, {1, 1}, {1, 0}}
		copy(out, square[:])
	case 4:
		square := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}   // corners go round anticlockwise from the bottom left
		copy(out, square[:])
	case:
		pts := mesh_points(m)
		p0 := pts[m.corners[f.first].vertex]
		u := linalg.normalize0(pts[m.corners[f.first + 1].vertex] - p0)
		v := linalg.cross(face_normal_in(m, pts, face), u)
		lo, hi := [2]f32{max(f32), max(f32)}, [2]f32{min(f32), min(f32)}
		for k in 0 ..< int(f.count) {
			d := pts[m.corners[f.first + u32(k)].vertex] - p0
			out[k] = {linalg.dot(d, u), -linalg.dot(d, v)}   // up the face is up the tile
			lo, hi = linalg.min(lo, out[k]), linalg.max(hi, out[k])
		}
		size := hi - lo
		if size.x <= 0 || size.y <= 0 do return false
		for &o in out do o = (o - lo) / size
	}
	for &o in out {
		if mirror do o.x = 1 - o.x
		for _ in 0 ..< ((turns % 4) + 4) % 4 do o = {1 - o.y, o.x}   // a quarter turn clockwise
	}
	return true
}

// Put tile `index` of a sheet on a face: its corners' texture positions, and the face moves into
// the group `group`. No history: the caller wraps it in one edit.
mesh_tile_face :: proc(m: ^Mesh, face, group, sheet_w, sheet_h, tile, index, turns: int, mirror: bool) -> bool {
	if face < 0 || face >= len(m.faces) || group < 0 || group >= len(m.groups) do return false
	lo, hi := tile_rect(sheet_w, sheet_h, tile, index) or_return
	f := m.faces[face]
	spots := make([][2]f32, f.count, context.temp_allocator)
	tile_face_spots(m^, face, turns, mirror, spots) or_return
	// Kept a hair inside the tile, so a sampled edge never reaches the next tile.
	inset := [2]f32{0.01 / f32(sheet_w), 0.01 / f32(sheet_h)}
	for k in 0 ..< int(f.count) {
		m.corners[int(f.first) + k].uv = linalg.lerp(lo + inset, hi - inset, spots[k])
	}
	m.faces[face].group = u16(group)
	m.version += 1
	return true
}

// The tiles group of a mesh, or -1 when it has none yet.
mesh_tiles_group :: proc(m: Mesh) -> int {
	for g, i in m.groups do if g == TILES_GROUP do return i
	return -1
}

// The tiles group, made with picture `image` when there is none; an existing one gets `image`.
mesh_tiles_group_ensure :: proc(m: ^Mesh, image: string) -> int {
	g := mesh_tiles_group(m^)
	if g < 0 {
		// A mesh with no groups draws every face as group 0: keep that one plain.
		if len(m.groups) == 0 do append(&m.groups, strings.clone("plain"))
		g = len(m.groups)
		append(&m.groups, strings.clone(TILES_GROUP))
	}
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	for len(m.group_texture_paths) < len(m.groups) do append(&m.group_texture_paths, strings.clone(""))
	if m.group_images[g] != image {
		mesh_drop_shader(m, g)
		delete(m.group_images[g])
		m.group_images[g] = strings.clone(image)
		delete(m.group_texture_paths[g])
		m.group_texture_paths[g] = strings.clone("")
	}
	m.version += 1
	return g
}

// Lay tile `index` flat across a stretch of the model: a, b and c (the model's own space) are
// where the tile's top-left, top-right and bottom-left corners go. Each face lying inside that
// parallelogram (within a hair) and facing the way it was clicked from gets the part of the tile
// over it, and moves into `group`. Returns how many faces it tiled. No history.
mesh_tile_lay_flat :: proc(m: ^Mesh, group: int, a, b, c: Vec3, sheet_w, sheet_h, tile, index: int) -> int {
	if group < 0 || group >= len(m.groups) do return 0
	lo, hi, ok := tile_rect(sheet_w, sheet_h, tile, index)
	if !ok do return 0
	u, v := b - a, c - a
	uu, uv, vv := linalg.dot(u, u), linalg.dot(u, v), linalg.dot(v, v)
	det := uu * vv - uv * uv
	if det < 1e-12 do return 0   // the three points are on one line
	// Clicked from the front, right then down: the facing is the other way from u x v.
	facing := -linalg.normalize(linalg.cross(u, v))
	pts := mesh_points(m^)
	inset := [2]f32{0.01 / f32(sheet_w), 0.01 / f32(sheet_h)}
	EPS :: 0.01
	tiled := 0
	spots := make([dynamic][2]f32, context.temp_allocator)
	for f, fi in m.faces {
		if f.count < 3 || linalg.dot(face_normal_in(m^, pts, fi), facing) < 0.3 do continue
		clear(&spots)
		inside := true
		for k in f.first ..< f.first + f.count {
			d := pts[m.corners[k].vertex] - a
			du, dv := linalg.dot(d, u), linalg.dot(d, v)
			st := [2]f32{(vv * du - uv * dv) / det, (uu * dv - uv * du) / det}
			if st.x < -EPS || st.x > 1 + EPS || st.y < -EPS || st.y > 1 + EPS {
				inside = false
				break
			}
			append(&spots, linalg.clamp(st, 0, 1))
		}
		if !inside do continue
		for k in 0 ..< int(f.count) do m.corners[int(f.first) + k].uv = linalg.lerp(lo + inset, hi - inset, spots[k])
		m.faces[fi].group = u16(group)
		tiled += 1
	}
	if tiled > 0 do m.version += 1
	return tiled
}
