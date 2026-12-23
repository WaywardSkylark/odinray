// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:levels"
import "src:meshio"
import "src:maths"
import "src:paint"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:texture"
import "src:trace"
import "src:ui"

@(private = "file")
close2 :: proc(a, b: [2]f32) -> bool { return linalg.length(a - b) < 1e-4 }

@(test)
tile_grid_rect_and_pick :: proc(t: ^testing.T) {
	cols, rows := scene.tile_grid(64, 32, 16)
	testing.expect(t, cols == 4 && rows == 2, "a 64 by 32 sheet holds 4 by 2 tiles of 16")
	lo, hi, ok := scene.tile_rect(64, 32, 16, 5)
	testing.expect(t, ok && close2(lo, {0.25, 0.5}) && close2(hi, {0.5, 1}), "tile 5 is second across, second down")
	_, _, ok = scene.tile_rect(64, 32, 16, 8)
	testing.expect(t, !ok, "there is no ninth tile")
	testing.expect(t, scene.tile_at(64, 32, 16, {0.3, 0.6}) == 5, "a click inside tile 5 picks it")
	testing.expect(t, scene.tile_at(60, 32, 16, {0.99, 0.1}) == -1, "the part of a sheet past its whole tiles picks nothing")
}

@(test)
tile_spots_turn_and_mirror :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	plain, turned, mirrored: [4][2]f32
	testing.expect(t, scene.tile_face_spots(m, 0, 0, false, plain[:]), "a quad takes the tile")
	want := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}
	testing.expect(t, plain == want, "a quad's corners go on the tile's four corners")
	scene.tile_face_spots(m, 0, 1, false, turned[:])
	for k in 0 ..< 4 do testing.expect(t, turned[k] == plain[(k + 3) % 4], "a turn moves each corner one place round")
	scene.tile_face_spots(m, 0, 4, false, turned[:])
	testing.expect(t, turned == plain, "four turns are none")
	scene.tile_face_spots(m, 0, 0, true, mirrored[:])
	for k in 0 ..< 4 do testing.expect(t, mirrored[k] == [2]f32{1 - plain[k].x, plain[k].y}, "mirror swaps left and right")

	// A five-cornered face is laid flat and fitted to the whole tile.
	p: scene.Mesh
	defer scene.mesh_destroy(&p)
	append(&p.positions, scene.Vec3{0, 0, 0}, scene.Vec3{2, 0, 0}, scene.Vec3{2, 1, 0}, scene.Vec3{1, 2, 0}, scene.Vec3{0, 1, 0})
	append(&p.groups, strings.clone("a"))
	scene.mesh_add_face(&p, {0, 1, 2, 3, 4})
	five: [5][2]f32
	testing.expect(t, scene.tile_face_spots(p, 0, 0, false, five[:]), "any face takes the tile")
	lo, hi := five[0], five[0]
	for s in five do lo, hi = linalg.min(lo, s), linalg.max(hi, s)
	testing.expect(t, close2(lo, {0, 0}) && close2(hi, {1, 1}), "it fills the tile edge to edge")
	testing.expect(t, close2(five[3], {0.5, 0}), "the face's top point is at the tile's top")
	wrong: [3][2]f32
	testing.expect(t, !scene.tile_face_spots(p, 0, 0, false, wrong[:]), "the spot list must fit the face")
}

@(test)
tile_face_and_tiles_group :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	groups := len(m.groups)
	g := scene.mesh_tiles_group_ensure(&m, "sheet.png")
	testing.expect(t, g == groups && m.groups[g] == scene.TILES_GROUP && m.group_images[g] == "sheet.png", "a tiles group is added with the sheet")
	testing.expect(t, scene.mesh_tiles_group_ensure(&m, "other.png") == g && len(m.groups) == groups + 1, "only once; it takes the new sheet")
	testing.expect(t, scene.mesh_tile_face(&m, 2, g, 64, 64, 16, 5, 0, false), "tile 5 goes on face 2")
	f := m.faces[2]
	testing.expect(t, int(f.group) == g, "the face moves into the tiles group")
	for k in 0 ..< int(f.count) {
		uv := m.corners[int(f.first) + k].uv
		testing.expect(t, uv.x > 0.25 && uv.x < 0.5 && uv.y > 0.25 && uv.y < 0.5, "every corner is inside tile 5")
	}
	testing.expect(t, !scene.mesh_tile_face(&m, 2, g, 64, 64, 16, 99, 0, false), "a tile the sheet lacks changes nothing")
	testing.expect(t, !scene.mesh_tile_face(&m, 99, g, 64, 64, 16, 0, 0, false), "nor does a face the mesh lacks")

	bare: scene.Mesh
	defer scene.mesh_destroy(&bare)
	append(&bare.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	scene.mesh_add_face(&bare, {0, 1, 2})
	bg := scene.mesh_tiles_group_ensure(&bare, "s.png")
	testing.expect(t, bg == 1 && bare.groups[0] == "plain", "a mesh with no groups keeps its faces plain, not tiled")

	// Two tiled faces share a tile on purpose: that is not an overlap paint should undo.
	two: scene.Mesh
	defer scene.mesh_destroy(&two)
	append(&two.groups, strings.clone("plain"))
	append(&two.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{0, 1, 0})
	append(&two.positions, scene.Vec3{3, 0, 0}, scene.Vec3{4, 0, 0}, scene.Vec3{4, 1, 0}, scene.Vec3{3, 1, 0})
	scene.mesh_add_face(&two, {0, 1, 2, 3})
	scene.mesh_add_face(&two, {4, 5, 6, 7})
	tg := scene.mesh_tiles_group_ensure(&two, "s.png")
	scene.mesh_tile_face(&two, 0, tg, 64, 64, 16, 0, 0, false)
	scene.mesh_tile_face(&two, 1, tg, 64, 64, 16, 0, 0, false)
	testing.expect(t, scene.mesh_uvs_overlap(two), "two faces on one tile overlap")
	testing.expect(t, !scene.mesh_uvs_overlap(two, tg), "but not once the tiles group is left out")
}

@(test)
tile_sheet_rules :: proc(t: ^testing.T) {
	pix := paint.sheet_starter_pixels()
	defer delete(pix)
	testing.expect(t, len(pix) == paint.SHEET_SIZE * paint.SHEET_SIZE * 4, "a new sheet is 64 by 64")
	at :: proc(pix: []u8, x, y: int) -> [4]u8 { i := (y * paint.SHEET_SIZE + x) * 4; return {pix[i], pix[i + 1], pix[i + 2], pix[i + 3]} }
	testing.expect(t, at(pix, 5, 5) != at(pix, 21, 5), "neighbouring tiles differ")
	testing.expect(t, at(pix, 5, 5) == at(pix, 6, 6), "a tile is plain inside")
	testing.expect(t, at(pix, 5, 5)[3] == 255, "and solid")
	ok, _ := paint.sheet_size_ok(16, 256)
	testing.expect(t, ok, "16 by 256 can be a sheet")
	ok, _ = paint.sheet_size_ok(4, 64)
	testing.expect(t, !ok, "4 pixels is too narrow")
	ok, _ = paint.sheet_size_ok(512, 64)
	testing.expect(t, !ok, "512 pixels is too big")

}

// One test for everything that uses the shared texture cache and the Tiles globals.
@(test)
tile_texturing_a_model :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	node := scene.add_node_step(&s, &h, "crate", scene.Shape(scene.Mesh_Ref{mesh = id}), {}, 0)
	defer { delete(app.tile_last); app.tile_last = {} }
	app.tile_pick, app.tile_size, app.tile_turns, app.tile_mirror = 0, 16, 0, false

	// The panel: with no model it shows the starter sheet, 64 pixels drawn 72 wide, so a tile is
	// 18 across; a click in the second tile of the second row picks tile 5.
	pw, ph := 400, 300
	fb := make([]u32, pw * ph)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = pw, h = ph}
	c.pointer = {x = panellayout.content_x(c.w) + 27, y = panellayout.PAINT_COLOR_Y + 27, down = true, pressed = true}
	app.tiles_panel(&c, &s, &h, nil)
	testing.expect(t, app.tile_pick == 5, "a click on the sheet picks the tile under it")
	c.pointer = {x = panellayout.content_x(c.w) + 1, y = panellayout.PAINT_COLOR_Y + 1, down = false}
	app.tiles_panel(&c, &s, &h, nil)
	testing.expect(t, fb[(panellayout.PAINT_COLOR_Y + 5) * pw + panellayout.content_x(c.w) + 5] != 0, "the sheet is drawn")

	steps := h.at
	testing.expect(t, app.tiles_put(&s, &h, id, 0, merge = false), "the first tile goes on")
	testing.expect(t, app.tiles_put(&s, &h, id, 1, merge = true), "a sweep goes on")
	m := scene.find_mesh(&s, id)
	g := scene.mesh_tiles_group(m^)
	testing.expect(t, g >= 0 && m.faces[0].group == u16(g) && m.faces[1].group == u16(g), "both faces are tiled from the starter sheet")
	testing.expect(t, h.at == steps + 1, "a sweep is one undo step")
	sheet, sg := paint.sheet_of(&s, id)
	testing.expect(t, sheet != nil && sg == g && sheet.width == 64, "the model has its own sheet")

	// Drawing a pixel on the sheet is one paint step and undoes.
	before := [4]u8{sheet.pixels[0], sheet.pixels[1], sheet.pixels[2], sheet.pixels[3]}
	testing.expect(t, paint.paint_stroke_begin(&s, &h, id, g), "a stroke on the sheet begins")
	testing.expect(t, paint.sheet_pixel(sheet, 0, 0, {0, 0, 0}), "a pixel is drawn")
	testing.expect(t, !paint.sheet_pixel(sheet, 0, 0, {0, 0, 0}), "the same colour again changes nothing")
	paint.paint_stroke_end(&s, &h, id, g)
	testing.expect(t, sheet.pixels[0] == 0 && sheet.pixels[3] == 255, "it is black")
	scene.undo(&s, &h)
	testing.expect(t, [4]u8{sheet.pixels[0], sheet.pixels[1], sheet.pixels[2], sheet.pixels[3]} == before, "undo brings the pixel back")

	// Painting with the brush elsewhere on the model must not move tiled faces.
	tiled := m.corners[m.faces[0].first].uv
	_, pok, _ := paint.paint_prepare(&s, &h, id, 0)
	m = scene.find_mesh(&s, id)
	testing.expect(t, pok && m.corners[m.faces[0].first].uv == tiled, "brush painting keeps the tiles")

	// Undo takes the tiles off again; the face goes back to its group.
	scene.undo(&s, &h)   // the brush preparation, if it made a step
	for h.at > steps do scene.undo(&s, &h)
	m = scene.find_mesh(&s, id)
	testing.expect(t, m.faces[0].group != u16(g) || scene.mesh_tiles_group(m^) < 0, "undo takes the tile off")
	scene.redo(&s, &h)
	m = scene.find_mesh(&s, id)
	g = scene.mesh_tiles_group(m^)
	testing.expect(t, g >= 0 && m.faces[0].group == u16(g), "redo puts it back")

	// Model export: the unsaved sheet goes beside the OBJ, and the OBJ reads back with its tiles.
	dir := test_temp_path(t, "tiles")
	os.make_directory(dir)
	stem, _ := filepath.join({dir, "crate"}, context.temp_allocator)
	images, iok := paint.paint_export_images(m^, stem)
	testing.expect(t, iok && os.exists(images[g]), "the sheet is written beside the model")
	testing.expect(t, m.group_images[g] != images[g], "the model itself is not changed")
	out := m^
	out.group_images = images
	obj := strings.concatenate({stem, ".obj"}, context.temp_allocator)
	testing.expect(t, meshio.save_obj(obj, out), "the model is written")
	back, lok, _ := meshio.load_mesh(obj)
	defer scene.mesh_destroy(&back)
	bg := scene.mesh_tiles_group(back)
	testing.expect(t, lok && bg >= 0, "it reads back with its tiles group")
	if lok && bg >= 0 {
		testing.expect(t, back.faces[0].group == u16(bg), "the tiled face is still tiled")
		uv := back.corners[back.faces[0].first].uv
		testing.expect(t, close2(uv, m.corners[m.faces[0].first].uv), "at the same place on the sheet")
		btex, bok, _ := texture.load_mesh_group(&back, bg)
		testing.expect(t, bok && btex.width == 64, "and finds the sheet")
	}

	// A level export still works with a tiled model in the scene, as solids.
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expectf(t, l.skipped.meshes == 0 && len(l.solids) > 0, "the model is in the level: %s", l.skipped_message)
	_ = node
	texture.texture_cache_clear()
}

// A quad showing a two-texel picture, black then white, drawn by both renderers. As a tile sheet
// a point just left of the middle is black; blended, it is grey.
@(test)
tile_sheet_draws_hard_pixels :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	draw :: proc(group: string, use_trace: bool) -> u32 {
		pix := make([]u8, 8)
		copy(pix, []u8{0, 0, 0, 255, 255, 255, 255, 255})
		name := strings.concatenate({"sharp-test-", group, "-trace.png" if use_trace else "-view.png"}, context.temp_allocator)
		texture.texture_register_painted(name, 2, 1, pix)
		s: scene.Scene
		defer scene.destroy(&s)
		s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.785398}
		s.sky = scene.Sky{top = {0, 0, 0}, horizon = {0, 0, 0}}
		append(&s.lights, scene.Light{dir = maths.normalize({0, 0, 1}), color = {1, 1, 1}})
		mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
		m: scene.Mesh
		append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
		_ = scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}, 0)
		append(&m.groups, strings.clone(group))
		append(&m.group_images, strings.clone(name))
		mid := scene.add_mesh(&s, m)
		scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
		vp := linalg.matrix_mul(scene.camera_proj(s.camera, 1), scene.camera_view(s.camera))
		xy, _, _ := raster.project(vp, {-0.1, 0, 0}, 64, 64)   // u 0.45: texel 0, near texel 1
		at := int(xy.y) * 64 + int(xy.x)
		if use_trace {
			out := make([]u32, 64 * 64, context.temp_allocator)
			r := trace.make_renderer(64, 64, false, true, 1)
			for !trace.done(&r) do _ = trace.step(&r, &s)
			trace.resolve(&r, out)
			trace.destroy(&r)
			return (out[at] >> 16) & 0xff
		}
		v := raster.target_make(64, 64)
		defer raster.target_destroy(&v)
		raster.draw(&v, &s)
		return (v.color[at] >> 16) & 0xff
	}
	for use_trace in ([]bool{false, true}) {
		sharp, soft := draw(scene.TILES_GROUP, use_trace), draw("plain", use_trace)
		testing.expectf(t, sharp < 8, "a tile sheet's texel is drawn whole (got %d, trace %v)", sharp, use_trace)
		testing.expectf(t, soft > 30, "a plain picture still blends (got %d, trace %v)", soft, use_trace)
	}
}
