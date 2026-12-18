// SPDX-License-Identifier: GPL-2.0-or-later
// Quake and Quake II baked light: each face keeps a block of light samples ("luxels"), one every
// 16 units along its texture axes, at lightofs in the lighting lump; one block per light style.
package quake

import "core:math"
import "src:levels"
import "src:scene"

// Put a face's light (its style 0 block; the first one when it has no style 0) into the atlas
// and write where each of its points reads it, in atlas pixels, into px. rgb: Quake II's three
// bytes a sample; Quake's one grey byte. A face with no light reads a sample of full light, as
// the games draw it. styles_at is the face's first style byte, lightofs_at its light offset.
face_light :: proc(atlas: ^levels.Lightmap_Atlas, lighting, faces: []u8, styles_at, lightofs_at: int, s_vec, t_vec: [4]f32, points: []scene.Vec3, rgb: bool, px: [][2]f32) {
	bmin, bmax := [2]f32{1e30, 1e30}, [2]f32{-1e30, -1e30}
	st := make([][2]f32, len(points), context.temp_allocator)
	for p, i in points {
		st[i] = {
			p.x * s_vec[0] + p.y * s_vec[1] + p.z * s_vec[2] + s_vec[3],
			p.x * t_vec[0] + p.y * t_vec[1] + p.z * t_vec[2] + t_vec[3],
		}
		bmin = {min(bmin.x, st[i].x), min(bmin.y, st[i].y)}
		bmax = {max(bmax.x, st[i].x), max(bmax.y, st[i].y)}
	}
	lo := [2]f32{math.floor(bmin.x / 16), math.floor(bmin.y / 16)}
	w := int(math.ceil(bmax.x / 16) - lo.x) + 1
	h := int(math.ceil(bmax.y / 16) - lo.y) + 1
	ofs := int(i32(read_le32(faces, lightofs_at)))
	per := 3 if rgb else 1
	block := w * h * per
	slot := 0 if faces[styles_at] != 255 else -1
	for k in 0 ..< 4 {
		if faces[styles_at + k] == 255 do break
		if faces[styles_at + k] == 0 {
			slot = k
			break
		}
	}
	start := ofs + slot * block
	if ofs < 0 || slot < 0 || w <= 0 || h <= 0 || w > 256 || h > 256 || start < 0 || start + block > len(lighting) {
		wx, wy := levels.lightmap_atlas_white(atlas)
		for &p in px do p = levels.lightmap_atlas_px(wx, wy, 0, 0)
		return
	}
	samples := make([]u8, w * h * 3, context.temp_allocator)
	for i in 0 ..< w * h {
		for k in 0 ..< 3 do samples[i * 3 + k] = lighting[start + i * per + (k if rgb else 0)]
	}
	x, y, ok := levels.lightmap_atlas_add(atlas, w, h, samples)
	if !ok {
		wx, wy := levels.lightmap_atlas_white(atlas)
		for &p in px do p = levels.lightmap_atlas_px(wx, wy, 0, 0)
		return
	}
	for i in 0 ..< len(points) do px[i] = levels.lightmap_atlas_px(x, y, st[i].x / 16 - lo.x, st[i].y / 16 - lo.y)
}
