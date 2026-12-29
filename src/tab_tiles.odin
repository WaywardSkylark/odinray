// SPDX-License-Identifier: GPL-2.0-or-later
// Surface > Picture > Tiles: texture a model from one small sheet of tiles. Pick a tile on the sheet, click
// faces in the picture to put it on them; Turn and Mirror change the faces just done (and the
// next ones). The sheet starts as a set of plain tiles, can be a loaded picture, and its pixels
// can be drawn on in the big tile view with the paint colour.
package main

import "core:fmt"
import "core:math/linalg"
import "src:paint"
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

// What a drag on the model paints in Surface > Paint.
Paint_Kind :: enum {
	Picture,   // a picture on the model, with the soft brush
	Colours,   // the corner colours (as Prelight fills them), with the same brush
	Finish,    // how rough, metal, glowing and shaded it is, and its colour too if asked for
}
paint_kind: Paint_Kind
tile_pick := 0                  // the tile clicked faces get
tile_size := paint.SHEET_TILE   // pixels a side of one tile on the sheet
tile_turns := 0                 // quarter turns clockwise
tile_mirror := false
tile_last: [dynamic]int         // the faces the last click or sweep tiled, for Turn and Mirror
tile_last_mesh: scene.Mesh_ID
tile_sweeping := false          // the button is held after tiling a face: more faces join the same step
tile_drawing := false           // a pixel stroke on the sheet is under way
tile_draw_mesh: scene.Mesh_ID
tile_draw_group := -1

TILE_SIZES :: [3]int{8, 16, 32}

// The sheet shown for a model: its own, or the starter sheet it will get on the first tile.
tiles_shown_sheet :: proc(s: ^scene.Scene, mesh_id: scene.Mesh_ID) -> (pixels: []u8, w, h: int, own: ^texture.Texture) {
	if mesh_id != 0 {
		if tex, _ := paint.sheet_of(s, mesh_id); tex != nil do return tex.pixels, tex.width, tex.height, tex
	}
	return paint.sheet_starter_pixels(context.temp_allocator), paint.SHEET_SIZE, paint.SHEET_SIZE, nil
}

// Put the picked tile on a face, giving the model the starter sheet first if it has none.
// merge joins the previous undo step (a sweep over several faces is one step).
tiles_put :: proc(s: ^scene.Scene, history: ^scene.History, mesh_id: scene.Mesh_ID, face: int, merge: bool) -> bool {
	m := scene.find_mesh(s, mesh_id)
	if m == nil || face < 0 || face >= len(m.faces) do return false
	before := scene.mesh_edit_begin(s, mesh_id)
	if _, g := paint.sheet_of(s, mesh_id); g < 0 {
		paint.sheet_attach(s, mesh_id, paint.SHEET_SIZE, paint.SHEET_SIZE, paint.sheet_starter_pixels())
	}
	ok := tiles_apply(s, mesh_id, face)
	if ok {
		scene.mesh_edit_commit(s, history, mesh_id, before, dragging = merge)
		if !merge || tile_last_mesh != mesh_id do clear(&tile_last)
		tile_last_mesh = mesh_id
		append(&tile_last, face)
	} else {
		scene.mesh_destroy(&before)
	}
	return ok
}

// The picked tile, turned and mirrored as set, on one face of a model that has a sheet.
@(private = "file")
tiles_apply :: proc(s: ^scene.Scene, mesh_id: scene.Mesh_ID, face: int) -> bool {
	tex, g := paint.sheet_of(s, mesh_id)
	m := scene.find_mesh(s, mesh_id)
	if tex == nil || m == nil do return false
	cols, rows := scene.tile_grid(tex.width, tex.height, tile_size)
	if cols * rows == 0 do return false
	tile_pick = clamp(tile_pick, 0, cols * rows - 1)
	return scene.mesh_tile_face(m, face, g, tex.width, tex.height, tile_size, tile_pick, tile_turns, tile_mirror)
}

// Turn or Mirror pressed: the faces just tiled change with it, as one undo step.
@(private = "file")
tiles_redo_last :: proc(s: ^scene.Scene, history: ^scene.History) {
	if len(tile_last) == 0 || scene.find_mesh(s, tile_last_mesh) == nil do return
	before := scene.mesh_edit_begin(s, tile_last_mesh)
	for f in tile_last do tiles_apply(s, tile_last_mesh, f)
	scene.mesh_edit_commit(s, history, tile_last_mesh, before)
}

// The Tiles view of Surface > Picture, below its card.
tiles_panel :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	Y :: panellayout.PAINT_COLOR_Y
	SHEET_BOX :: 64
	ZOOM_BOX :: 64
	mesh_id: scene.Mesh_ID
	if n != nil {
		if ref, is_mesh := mesh_ref_of(n); is_mesh do mesh_id = ref.mesh
	}
	pixels, sw, sh, own := tiles_shown_sheet(s, mesh_id)
	cols, rows := scene.tile_grid(sw, sh, tile_size)
	if cols * rows == 0 {
		tile_size = min(sw, sh)
		cols, rows = scene.tile_grid(sw, sh, tile_size)
	}
	tile_pick = clamp(tile_pick, 0, max(cols * rows - 1, 0))

	// The whole sheet: a click picks a tile.
	scale := f32(SHEET_BOX) / f32(max(sw, sh))
	sheet := ui.Rect{X, Y, int(f32(sw) * scale), int(f32(sh) * scale)}
	draw_sheet_pixels(c, sheet, pixels, sw, sh, 0, 0, sw, sh)
	tx, ty := tile_pick % max(cols, 1), tile_pick / max(cols, 1)
	pick := ui.Rect{sheet.x + int(f32(tx * tile_size) * scale), sheet.y + int(f32(ty * tile_size) * scale), int(f32(tile_size) * scale + 0.5), int(f32(tile_size) * scale + 0.5)}
	outline(c, pick, 0x00FFFFFF)
	outline(c, {pick.x - 1, pick.y - 1, pick.w + 2, pick.h + 2}, 0x00000000)
	if !ui.pointer_held(c) && ui.inside(sheet, c.pointer.x, c.pointer.y) {
		c.over = true
		if c.pointer.pressed {
			uv := [2]f32{f32(c.pointer.x - sheet.x) / f32(sheet.w), f32(c.pointer.y - sheet.y) / f32(sheet.h)}
			if t := scene.tile_at(sw, sh, tile_size, uv); t >= 0 do tile_pick = t
			c.changed = true
		}
	}
	ui.tooltip(c, sheet.x, sheet.y, sheet.w, sheet.h, "The tile sheet: click a tile, then click faces of the model")

	// The picked tile, big: drag on it to draw its pixels in the paint colour.
	zoom := ui.Rect{X + W - ZOOM_BOX - ui.SHADOW, Y, ZOOM_BOX, ZOOM_BOX}
	draw_sheet_pixels(c, zoom, pixels, sw, sh, tx * tile_size, ty * tile_size, tile_size, tile_size)
	outline(c, {zoom.x - 1, zoom.y - 1, zoom.w + 2, zoom.h + 2}, ui.COLORS.border)
	over_zoom := !ui.pointer_held(c) && ui.inside(zoom, c.pointer.x, c.pointer.y)
	if over_zoom do c.over = true
	if over_zoom && c.pointer.pressed && mesh_id != 0 && !tile_drawing {
		if own == nil {
			before := scene.mesh_edit_begin(s, mesh_id)
			paint.sheet_attach(s, mesh_id, paint.SHEET_SIZE, paint.SHEET_SIZE, paint.sheet_starter_pixels())
			scene.mesh_edit_commit(s, history, mesh_id, before)
			own, _ = paint.sheet_of(s, mesh_id)
		}
		if tex, g := paint.sheet_of(s, mesh_id); tex != nil && paint.paint_stroke_begin(s, history, mesh_id, g) {
			tile_drawing, tile_draw_mesh, tile_draw_group = true, mesh_id, g
		}
	}
	if tile_drawing && c.pointer.down && over_zoom {
		if tex, _ := paint.sheet_of(s, tile_draw_mesh); tex != nil {
			px := tx * tile_size + (c.pointer.x - zoom.x) * tile_size / zoom.w
			py := ty * tile_size + (c.pointer.y - zoom.y) * tile_size / zoom.h
			if paint.sheet_pixel(tex, px, py, paint_color) do c.changed = true
		}
	}
	if tile_drawing && !c.pointer.down {
		paint.paint_stroke_end(s, history, tile_draw_mesh, tile_draw_group)
		tile_drawing = false
	}
	ui.tooltip(c, zoom.x, zoom.y, zoom.w, zoom.h, "Draw on the tile with the paint colour")

	// Turn and Mirror: the faces just tiled change too.
	row := Y + SHEET_BOX + 4
	half := (W - ui.SHADOW - 2) / 2
	if ui.button(c, 270, X, row, half, 18, "Turn") {
		tile_turns = (tile_turns + 1) % 4
		tiles_redo_last(s, history)
	}
	ui.tooltip(c, X, row, half, 18, "Turn the tile a quarter, on the faces just done and the next")
	if ui.button(c, 271, X + half + 2, row, half, 18, "Mirror" if !tile_mirror else "Unmirror") {
		tile_mirror = !tile_mirror
		tiles_redo_last(s, history)
	}
	ui.tooltip(c, X + half + 2, row, half, 18, "Flip the tile left for right, on the faces just done and the next")

	// Tile size, then where the sheet comes from.
	row += 22
	ui.label(c, X, row + 5, "Size", true)
	sizes := TILE_SIZES
	bw := (W - ui.SHADOW - 30 - 2 * len(sizes)) / len(sizes)
	for size, i in sizes {
		bx := X + 30 + i * (bw + 2)
		if size > min(sw, sh) do continue
		if ui.toggle(c, 272 + i, bx, row, bw, 18, fmt.tprintf("%d", size), size == tile_size) && size != tile_size {
			tile_size = size
			tile_pick = 0
		}
		ui.tooltip(c, bx, row, bw, 18, fmt.tprintf("Tiles %d pixels a side", size))
	}
	// Where the sheet comes from, and laying one tile over several faces.
	row += 22
	if ui.button(c, 275, X, row, half, 18, "Picture...") && mesh_id != 0 {
		request_file_dialog(.Tile_Sheet, "")
	}
	ui.tooltip(c, X, row, half, 18, "Use a small picture (8 to 256 pixels a side) as the tile sheet")
	lay_face := ui.COLORS.accent if tile_lay > 0 else ui.COLORS.button
	lay := ui.Rect{X + half + 2, row, half, 18}
	if ui.block_button(c, 286, lay, "Lay flat", lay_face, mesh_id != 0) {
		tile_lay = 0 if tile_lay > 0 else 1
		tile_lay_mesh = mesh_id
	}
	ui.tooltip(c, lay.x, lay.y, lay.w, lay.h, "Stretch the tile over several faces: click where its top left, top right and bottom left go")

	// Fewer colours on the sheet, as old consoles kept their pictures.
	row += 22
	for count, i in ([2]int{16, 256}) {
		bx := X + i * (half + 2)
		if ui.button(c, 287 + i, bx, row, half, 18, fmt.tprintf("%d colours", count), nil, own != nil) {
			if got, ok := paint.sheet_fewer_colours(s, history, mesh_id, count); ok {
				edit_message = fmt.bprintf(edit_message_buf[:], "the tile sheet has %d colours now", got)
			}
		}
		ui.tooltip(c, bx, row, half, 18, fmt.tprintf("Bring the tile sheet down to %d colours that suit it", count))
	}
}

// Lay flat: the clicks on the model, in the model's own space. tile_lay is the next one (1 to 3),
// 0 when not laying.
tile_lay := 0
tile_lay_mesh: scene.Mesh_ID
tile_lay_points: [3]scene.Vec3

// A click on the model while laying flat, at a world point. The third lays the tile: one undo step.
tiles_lay_click :: proc(s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, mesh_id: scene.Mesh_ID, world: scene.Vec3) {
	if tile_lay < 1 || tile_lay > 3 || mesh_id != tile_lay_mesh {
		tile_lay = 0
		return
	}
	xf := scene.node_world_xform(s, n)
	tile_lay_points[tile_lay - 1] = linalg.quaternion_mul_vector3(linalg.quaternion_inverse(xf.rotation), world - xf.position) / xf.scale
	if tile_lay < 3 {
		tile_lay += 1
		return
	}
	tile_lay = 0
	before := scene.mesh_edit_begin(s, mesh_id)
	attached := false
	if _, g := paint.sheet_of(s, mesh_id); g < 0 {
		paint.sheet_attach(s, mesh_id, paint.SHEET_SIZE, paint.SHEET_SIZE, paint.sheet_starter_pixels())
		attached = true
	}
	count := 0
	if tex, g := paint.sheet_of(s, mesh_id); tex != nil {
		if m := scene.find_mesh(s, mesh_id); m != nil {
			p := tile_lay_points
			count = scene.mesh_tile_lay_flat(m, g, p[0], p[1], p[2], tex.width, tex.height, tile_size, tile_pick)
		}
	}
	if count > 0 || attached {   // a sheet given to the model is part of the step too
		scene.mesh_edit_commit(s, history, mesh_id, before)
	} else {
		scene.mesh_destroy(&before)
	}
	if count > 0 {
		edit_message = fmt.bprintf(edit_message_buf[:], "the tile lies over %d faces", count)
	} else {
		edit_message = fmt.bprintf(edit_message_buf[:], "no face lies inside those three points, facing you: try again")
	}
}

// Use a picture as the selected model's tile sheet: one undo step.
tiles_load_picture :: proc(s: ^scene.Scene, history: ^scene.History, mesh_id: scene.Mesh_ID, path: string) -> (ok: bool, message: string) {
	if scene.find_mesh(s, mesh_id) == nil do return false, "pick a model first"
	w, h, pixels, pok, pmsg := paint.sheet_from_picture(path)
	if !pok do return false, pmsg
	before := scene.mesh_edit_begin(s, mesh_id)
	paint.sheet_attach(s, mesh_id, w, h, pixels)
	// Faces already tiled keep their places on the sheet, so they show the new picture's tiles.
	scene.mesh_edit_commit(s, history, mesh_id, before)
	if tile_size > min(w, h) do tile_size = min(w, h)
	tile_pick = 0
	return true, ""
}

// A part of a sheet (sx, sy, sw, sh in pixels) drawn into r, each texel a hard square.
draw_sheet_pixels :: proc(c: ^ui.Context, r: ui.Rect, pixels: []u8, w, h: int, sx, sy, sw, sh: int) {
	if sw <= 0 || sh <= 0 || r.w <= 0 || r.h <= 0 do return
	for y in 0 ..< r.h {
		ty := sy + y * sh / r.h
		for x in 0 ..< r.w {
			tx := sx + x * sw / r.w
			i := (ty * w + tx) * 4
			if tx >= w || ty >= h || i + 2 >= len(pixels) do continue
			colour := u32(pixels[i]) << 16 | u32(pixels[i + 1]) << 8 | u32(pixels[i + 2])
			ui.fill_rect(c.framebuffer, c.w, c.h, r.x + x, r.y + y, 1, 1, colour)
		}
	}
}

outline :: proc(c: ^ui.Context, r: ui.Rect, colour: u32) {
	ui.fill_rect(c.framebuffer, c.w, c.h, r.x, r.y, r.w, 1, colour)
	ui.fill_rect(c.framebuffer, c.w, c.h, r.x, r.y + r.h - 1, r.w, 1, colour)
	ui.fill_rect(c.framebuffer, c.w, c.h, r.x, r.y, 1, r.h, colour)
	ui.fill_rect(c.framebuffer, c.w, c.h, r.x + r.w - 1, r.y, 1, r.h, colour)
}
