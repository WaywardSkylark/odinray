// SPDX-License-Identifier: GPL-2.0-or-later
// Tile sheets: the small picture tile texturing cuts into tiles. A sheet is a painted texture
// (so it is saved beside the scene and its pixels can be drawn on with undo), made new with a
// set of starter tiles or copied from a picture.
package paint

import "core:fmt"
import "core:math"
import "core:sync"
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

