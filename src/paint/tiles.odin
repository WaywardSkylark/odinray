// SPDX-License-Identifier: GPL-2.0-or-later
// Tile sheets: the small picture tile texturing cuts into tiles. A sheet is a painted texture
// (so it is saved beside the scene and its pixels can be drawn on with undo), made new with a
// set of starter tiles or copied from a picture.
package paint

import "core:fmt"
import "core:math"
import "core:slice"
import "core:sync"
import "src:games/quake"
import "src:scene"
import "src:texture"

SHEET_SIZE :: 64     // a new sheet: 64 by 64 pixels
SHEET_TILE :: 16     // of 16-pixel tiles
SHEET_MIN :: 8       // a picture used as a sheet is 8 to 256 pixels a side
SHEET_MAX :: 256

// The starter tiles' colours, as the eye sees them, one per tile of a new sheet.
@(private = "file")
STARTER := [16][3]u8{
	{200, 64, 56}, {232, 140, 48}, {236, 204, 80}, {96, 176, 80},
	{64, 160, 160}, {72, 112, 200}, {136, 88, 184}, {216, 96, 144},
	{240, 236, 224}, {160, 156, 148}, {96, 92, 88}, {40, 40, 44},
	{148, 100, 60}, {108, 140, 64}, {176, 160, 120}, {120, 72, 56},
}

// Pixels for a new sheet: each tile a plain colour, lit at its top left and shaded at its
// bottom right, so the tiles show as tiles. RGBA, sRGB.
sheet_starter_pixels :: proc(allocator := context.allocator) -> []u8 {
	pix := make([]u8, SHEET_SIZE * SHEET_SIZE * 4, allocator)
	cols := SHEET_SIZE / SHEET_TILE
	for y in 0 ..< SHEET_SIZE {
		for x in 0 ..< SHEET_SIZE {
			c := STARTER[(y / SHEET_TILE) * cols + x / SHEET_TILE]
			tx, ty := x % SHEET_TILE, y % SHEET_TILE
			shade := 1.0
			if tx == 0 || ty == 0 do shade = 1.25
			if tx == SHEET_TILE - 1 || ty == SHEET_TILE - 1 do shade = 0.7
			i := (y * SHEET_SIZE + x) * 4
			for k in 0 ..< 3 do pix[i + k] = u8(clamp(f64(c[k]) * shade, 0, 255))
			pix[i + 3] = 255
		}
	}
	return pix
}

// Whether a picture of this size can be a sheet, and if not, a plain reason.
sheet_size_ok :: proc(w, h: int) -> (ok: bool, message: string) {
	if w < SHEET_MIN || h < SHEET_MIN do return false, fmt.tprintf("that picture is too small for tiles (it needs %d pixels a side)", SHEET_MIN)
	if w > SHEET_MAX || h > SHEET_MAX do return false, fmt.tprintf("pick a smaller picture: tiles come from one at most %d pixels a side", SHEET_MAX)
	return true, ""
}

// Make a sheet a painted texture belonging to a mesh and put it on the mesh's tiles group
// (made when it has none). Takes the pixels. No history: the caller wraps it in one edit.
// Returns the tiles group.
sheet_attach :: proc(s: ^scene.Scene, mesh_id: scene.Mesh_ID, w, h: int, pixels: []u8) -> int {
	m := scene.find_mesh(s, mesh_id)
	if m == nil {
		delete(pixels)
		return -1
	}
	sync.mutex_lock(&paint_lock)
	paint_serial += 1
	name := fmt.tprintf("tiles-mesh%d-%d.png", mesh_id, paint_serial)
	sync.mutex_unlock(&paint_lock)
	tex := texture.texture_register_painted(name, w, h, pixels)
	tex.owner_scene = s
	tex.owner_mesh = mesh_id
	g := scene.mesh_tiles_group_ensure(m, name)
	scene.touch(s)
	return g
}

// A copy of a picture's pixels to use as a sheet.
sheet_from_picture :: proc(path: string) -> (w, h: int, pixels: []u8, ok: bool, message: string) {
	tex, tok, tmsg := texture.texture_load(path)
	if !tok do return 0, 0, nil, false, tmsg
	sok, smsg := sheet_size_ok(tex.width, tex.height)
	if !sok do return 0, 0, nil, false, smsg
	pixels = make([]u8, len(tex.pixels))
	copy(pixels, tex.pixels)
	return tex.width, tex.height, pixels, true, ""
}

// The sheet on a mesh's tiles group, if it has one that can be drawn on. A sheet read back from
// a saved file becomes a painted copy first, so drawing on it is undone and saved like paint.
sheet_of :: proc(s: ^scene.Scene, mesh_id: scene.Mesh_ID) -> (tex: ^texture.Texture, group: int) {
	m := scene.find_mesh(s, mesh_id)
	if m == nil do return nil, -1
	group = scene.mesh_tiles_group(m^)
	if group < 0 || group >= len(m.group_images) || m.group_images[group] == "" do return nil, -1
	t, ok, _ := paint_prepare(s, nil, mesh_id, group)
	if !ok do return nil, -1
	return t, group
}

// Set one pixel of a sheet to a colour (linear RGB), hard: no blending. Inside a paint stroke
// the change is part of the stroke's undo step.
sheet_pixel :: proc(tex: ^texture.Texture, x, y: int, colour: scene.Vec3) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	if tex == nil || x < 0 || y < 0 || x >= tex.width || y >= tex.height || len(tex.pixels) < tex.width * tex.height * 4 do return false
	i := (y * tex.width + x) * 4
	want: [4]u8
	for k in 0 ..< 3 do want[k] = u8(clamp(int(math.round(linear_to_srgb(clamp(colour[k], 0, 1)) * 255)), 0, 255))
	want[3] = 255
	if tex.pixels[i] == want[0] && tex.pixels[i + 1] == want[1] && tex.pixels[i + 2] == want[2] && tex.pixels[i + 3] == 255 do return false
	if active_strokes != nil {
		if st, has := active_strokes[tex]; has && st.active do stroke_snapshot_tile(st, tex, x / TILE, y / TILE)
	}
	copy(tex.pixels[i:i + 4], want[:])
	tex.version += 1
	texture.texture_mark_dirty(tex)
	if tex.owner_scene != nil {
		if m := scene.find_mesh(tex.owner_scene, tex.owner_mesh); m != nil do m.version += 1
		scene.touch(tex.owner_scene)
	}
	return true
}


// A palette of at most `count` colours for these RGBA pixels (sRGB), by median cut: the box of
// colours with the widest spread is split at its middle until there are `count` boxes, and each
// box gives its average. Fully see-through pixels do not count. Returns how many it made.
sheet_palette :: proc(pixels: []u8, count: int, pal: ^quake.Palette) -> int {
	idx := make([dynamic]int, 0, len(pixels) / 4, context.temp_allocator)
	for i := 0; i + 3 < len(pixels); i += 4 do if pixels[i + 3] != 0 do append(&idx, i)
	if len(idx) == 0 || count <= 0 do return 0
	Box :: struct { lo, hi: int }   // a run of idx
	boxes := make([dynamic]Box, 0, count, context.temp_allocator)
	append(&boxes, Box{0, len(idx)})
	spread :: proc(pixels: []u8, run: []int) -> (channel, width: int) {
		lo, hi := [3]int{255, 255, 255}, [3]int{0, 0, 0}
		for p in run do for k in 0 ..< 3 {
			lo[k] = min(lo[k], int(pixels[p + k]))
			hi[k] = max(hi[k], int(pixels[p + k]))
		}
		for k in 0 ..< 3 do if hi[k] - lo[k] > width do channel, width = k, hi[k] - lo[k]
		return
	}
	for len(boxes) < min(count, 256) {
		best, best_w, best_c := -1, 0, 0
		for b, i in boxes {
			if b.hi - b.lo < 2 do continue
			c, w := spread(pixels, idx[b.lo:b.hi])
			if w > best_w do best, best_w, best_c = i, w, c
		}
		if best < 0 do break   // every box holds one colour
		b := boxes[best]
		run := idx[b.lo:b.hi]
		sort_channel(pixels, run, best_c)
		// Cut where the value changes nearest the middle, so one colour never lands in two boxes.
		at := len(run) / 2
		v := pixels[run[at] + best_c]
		down, up := at, at
		for down > 0 && pixels[run[down - 1] + best_c] == v do down -= 1
		for up < len(run) && pixels[run[up] + best_c] == v do up += 1
		cut := down if down > 0 && (at - down <= up - at || up == len(run)) else up
		mid := b.lo + cut
		boxes[best] = Box{b.lo, mid}
		append(&boxes, Box{mid, b.hi})
	}
	for b, i in boxes {
		sum: [3]int
		for p in idx[b.lo:b.hi] do for k in 0 ..< 3 do sum[k] += int(pixels[p + k])
		n := max(b.hi - b.lo, 1)
		pal[i] = {u8(sum[0] / n), u8(sum[1] / n), u8(sum[2] / n)}
	}
	for i in len(boxes) ..< 256 do pal[i] = pal[0]   // spare entries repeat the first, never matched closer
	return len(boxes)
}

@(private = "file")
sort_channel :: proc(pixels: []u8, run: []int, ch: int) {
	// A counting sort on one channel.
	counts: [257]int
	for p in run do counts[int(pixels[p + ch]) + 1] += 1
	for k in 1 ..< 257 do counts[k] += counts[k - 1]
	out := make([]int, len(run), context.temp_allocator)
	for p in run {
		k := int(pixels[p + ch])
		out[counts[k]] = p
		counts[k] += 1
	}
	copy(run, out)
}

// Bring a mesh's tile sheet down to at most `count` colours (16 or 256, say), each pixel taking
// the nearest one of a palette picked from the sheet itself. One undo step, like a paint stroke.
sheet_fewer_colours :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, count: int) -> (colours: int, ok: bool) {
	tex, g := sheet_of(s, mesh_id)
	if tex == nil do return 0, false
	return picture_fewer_colours(s, h, mesh_id, g, count)
}

// The same for any one picture of a mesh (its group's): at most `count` colours, one undo step.
picture_fewer_colours :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, g: int, count: int) -> (colours: int, ok: bool) {
	tex, prepared, _ := paint_prepare(s, h, mesh_id, g)
	if !prepared do return 0, false
	if !paint_stroke_begin(s, h, mesh_id, g) do return 0, false
	colours = picture_reduce(tex, count)
	if m := scene.find_mesh(s, mesh_id); m != nil do m.version += 1
	paint_stroke_end(s, h, mesh_id, g)
	return colours, colours > 0
}

// Put other pixels of the same size in a picture, inside the stroke going on it (if any). Only the
// tiles that differ are touched. Returns whether any did.
picture_set :: proc(tex: ^texture.Texture, pixels: []u8) -> (changed: bool) {
	if len(pixels) != len(tex.pixels) || len(pixels) < tex.width * tex.height * 4 do return false
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	st := active_strokes[tex] if active_strokes != nil else nil
	for y in 0 ..< tex.height do for x := 0; x < tex.width; x += TILE {
		at, n := (y * tex.width + x) * 4, min(TILE, tex.width - x) * 4
		if slice.equal(tex.pixels[at:][:n], pixels[at:][:n]) do continue
		if st != nil do stroke_snapshot_tile(st, tex, x / TILE, y / TILE)
		copy(tex.pixels[at:][:n], pixels[at:][:n])
		changed = true
	}
	if changed {
		tex.version += 1
		texture.texture_mark_dirty(tex)
		if st != nil do scene.touch(st.scr)
	}
	return
}

// Bring a picture down to at most `count` colours inside the stroke going on it (if any).
// Returns how many colours it has now; 0 when it has no pixels to go by.
picture_reduce :: proc(tex: ^texture.Texture, count: int) -> (colours: int) {
	pal: quake.Palette
	colours = sheet_palette(tex.pixels, count, &pal)
	if colours == 0 do return 0
	sync.mutex_lock(&paint_lock)
	st := active_strokes[tex] if active_strokes != nil else nil
	changed := false
	for y in 0 ..< tex.height {
		for x in 0 ..< tex.width {
			i := (y * tex.width + x) * 4
			if tex.pixels[i + 3] == 0 do continue
			c := pal[quake.palette_index_rgb(tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2], pal)]
			if c == {tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2]} do continue
			if st != nil do stroke_snapshot_tile(st, tex, x / TILE, y / TILE)
			tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2] = c[0], c[1], c[2]
			changed = true
		}
	}
	if changed {
		tex.version += 1
		texture.texture_mark_dirty(tex)
		if st != nil do scene.touch(st.scr)
	}
	sync.mutex_unlock(&paint_lock)
	return colours
}
