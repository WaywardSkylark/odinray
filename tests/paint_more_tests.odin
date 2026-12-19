// SPDX-License-Identifier: GPL-2.0-or-later
// More model painting: the corner-colour brush, Prelight's options, fewer colours on a tile
// sheet and laying a tile flat across faces.
package tests

import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:paint"
import "src:scene"
import "src:texture"
import "src:trace"

@(private = "file")
top_brightness :: proc(m: scene.Mesh) -> f32 {
	sum, count: f32
	for f, fi in m.faces {
		if scene.mesh_face_normal(m, fi) != {0, 1, 0} do continue
		for c in m.corners[f.first:][:f.count] {
			sum += (f32(c.color.r) + f32(c.color.g) + f32(c.color.b)) / 3
			count += 1
		}
	}
	return sum / max(count, 1)
}

@(test)
colour_brush_paints_the_near_corners :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	xf := scene.Transform{rotation = 1, scale = {1, 1, 1}}
	eye := scene.Vec3{0, 0, 10}
	red := scene.Vec3{1, 0, 0}
	testing.expect(t, scene.mesh_paint_corners(&m, xf, {1, 1, 1}, 0.5, eye, red, 1, 0), "a dab on a corner paints")
	painted := 0
	for c in m.corners do if c.color.a == 255 {
		painted += 1
		testing.expect(t, c.color == {255, 0, 0, 255}, "full strength, hard edge: the colour itself")
	}
	testing.expect(t, painted == 1, "only that corner of the face looking at the eye, not the sides that meet there")
	testing.expect(t, !scene.mesh_paint_corners(&m, xf, {1, 1, 1}, 0.5, eye, red, 1, 0), "painting the same colour again changes nothing")
	testing.expect(t, !scene.mesh_paint_corners(&m, xf, {1, 1, -1}, 0.5, eye, red, 1, 0), "the far side is out of reach")

	soft := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&soft)
	scene.mesh_paint_corners(&soft, xf, {-1, -1, 1}, 1, eye, {0, 0, 0}, 0.5, 0)
	for c in soft.corners do if c.color.a == 255 {
		testing.expect(t, c.color.r == 128, "half strength on an unpainted (white) corner gives half")
	}
	moved := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&moved)
	far := scene.Transform{position = {5, 0, 0}, rotation = 1, scale = {1, 1, 1}}
	testing.expect(t, scene.mesh_paint_corners(&moved, far, {6, 1, 1}, 0.5, {5, 0, 10}, red, 1, 0), "the ball is in the world, where the model is placed")
}

@(test)
colour_stroke_is_one_undo_step :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 10, fov_y = 0.785398}
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	id := scene.add_node(&s, "Crate", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	n := scene.find_node(&s, id)
	app.paint_color, app.paint_opacity, app.paint_softness = {0, 0, 1}, 1, 0
	steps := h.at
	testing.expect(t, app.colour_dab(&s, n, mid, {1, 1, 1}, 0.5), "a dab")
	testing.expect(t, app.colour_dab(&s, n, mid, {-1, 1, 1}, 0.5), "another along the stroke")
	app.colour_stroke_end(&s, &h)
	testing.expect(t, h.at == steps + 1, "the stroke is one step")
	testing.expect(t, scene.mesh_has_colors(scene.find_mesh(&s, mid)^), "the model has colours")
	scene.undo(&s, &h)
	testing.expect(t, !scene.mesh_has_colors(scene.find_mesh(&s, mid)^), "undo takes the whole stroke away")
	app.colour_stroke_end(&s, &h)
	testing.expect(t, h.at == steps, "ending with no stroke makes no step")
	testing.expect(t, app.colour_radius(&s, {0, 0, 0}, 600, 400) > 0, "the brush has a size in the world")
}

@(test)
prelight_options :: proc(t: ^testing.T) {
	s := scene.default_scene()   // the sun is above
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	id := scene.add_node(&s, "Crate", scene.Shape(scene.Mesh_Ref{mesh = mid}), {3, 1, 0}, 0)
	scene.add_node(&s, "Roof", scene.Shape(scene.Box{size = {6, 0.2, 6}}), {3, 4, 0}, 0)
	m := scene.find_mesh(&s, mid)

	testing.expect(t, trace.prelight_node(&s, id, samples = 16), "Prelight with shadows")
	shaded := top_brightness(scene.find_mesh(&s, mid)^)
	testing.expect(t, trace.prelight_node(&s, id, samples = 16, options = {no_shadows = true}), "and without")
	unshaded := top_brightness(scene.find_mesh(&s, mid)^)
	testing.expectf(t, unshaded > shaded + 40, "under a roof, the top is dark with shadows (%v) and lit without (%v)", shaded, unshaded)

	testing.expect(t, trace.prelight_node(&s, id, samples = 4, options = {grey = true}), "grey")
	m = scene.find_mesh(&s, mid)
	for c in m.corners do testing.expect(t, c.color.r == c.color.g && c.color.g == c.color.b, "grey light has no colour")

	scene.mesh_clear_colors(m)
	testing.expect(t, trace.prelight_node(&s, id, samples = 4, options = {faces = {2}}), "only face 2")
	f := m.faces[2]
	for c, i in m.corners {
		inside := u32(i) >= f.first && u32(i) < f.first + f.count
		testing.expect(t, (c.color.a == 255) == inside, "only that face's corners are baked")
	}
	testing.expect(t, !trace.prelight_node(&s, id, samples = 4, options = {faces = {99}}), "faces the model lacks bake nothing")

	// Faces picked in edit mode are kept for "Prelight picked", while the model keeps its faces.
	app.prelight_picks_keep(mid, len(m.faces), {1, 2})
	testing.expect(t, len(app.prelight_picks_for(&s, mid)) == 2, "the picks are known")
	app.prelight_picks_keep(mid, len(m.faces) + 1, {1, 2})
	testing.expect(t, app.prelight_picks_for(&s, mid) == nil, "not once the faces have changed")
	delete(app.prelight_picks)
	app.prelight_picks = {}
}

@(test)
sheet_palette_median_cut :: proc(t: ^testing.T) {
	px :: proc(cols: [][3]u8, each: int) -> []u8 {
		out := make([]u8, len(cols) * each * 4, context.temp_allocator)
		for c, i in cols do for k in 0 ..< each {
			at := (i * each + k) * 4
			out[at], out[at + 1], out[at + 2], out[at + 3] = c[0], c[1], c[2], 255
		}
		return out
	}
	pal: quake.Palette
	three := px({{200, 0, 0}, {0, 200, 0}, {0, 0, 200}}, 5)
	testing.expect(t, paint.sheet_palette(three, 16, &pal) == 3, "three colours need only three")
	for c in ([][3]u8{{200, 0, 0}, {0, 200, 0}, {0, 0, 200}}) {
		testing.expect(t, pal[quake.palette_index_rgb(c[0], c[1], c[2], pal)] == c, "each keeps its exact colour")
	}
	four := px({{0, 0, 0}, {10, 10, 10}, {240, 240, 240}, {250, 250, 250}}, 4)
	testing.expect(t, paint.sheet_palette(four, 2, &pal) == 2, "two at most")
	dark, light := pal[quake.palette_index_rgb(0, 0, 0, pal)], pal[quake.palette_index_rgb(250, 250, 250, pal)]
	testing.expect(t, dark[0] == 5 && light[0] == 245, "near colours share their middle")
	clear := make([]u8, 16, context.temp_allocator)
	testing.expect(t, paint.sheet_palette(clear, 16, &pal) == 0, "a see-through sheet has no colours")
}

@(test)
lay_flat_tiles_the_faces_inside :: proc(t: ^testing.T) {
	// A 2 by 2 grid of quads facing +z, from (0,0) to (2,2), and one more off to the side.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.groups, strings.clone("plain"))
	for y in 0 ..= 2 do for x in 0 ..= 2 do append(&m.positions, scene.Vec3{f32(x), f32(y), 0})
	for y in 0 ..< 2 do for x in 0 ..< 2 {
		a := u32(y * 3 + x)
		scene.mesh_add_face(&m, {a, a + 1, a + 4, a + 3})
	}
	base := u32(len(m.positions))
	append(&m.positions, scene.Vec3{5, 0, 0}, scene.Vec3{6, 0, 0}, scene.Vec3{6, 1, 0}, scene.Vec3{5, 1, 0})
	scene.mesh_add_face(&m, {base, base + 1, base + 2, base + 3})
	g := scene.mesh_tiles_group_ensure(&m, "sheet.png")
	// Clicked at the top left, top right and bottom left of the grid, seen from +z.
	n := scene.mesh_tile_lay_flat(&m, g, {0, 2, 0}, {2, 2, 0}, {0, 0, 0}, 64, 64, 16, 0)
	testing.expect(t, n == 4, "the four faces inside are tiled, the one outside is not")
	testing.expect(t, int(m.faces[4].group) != g, "the face off to the side keeps its group")
	for f in m.faces[:4] do for c in m.corners[f.first:][:f.count] {
		p := m.positions[c.vertex]
		want := [2]f32{p.x / 2, (2 - p.y) / 2} * 0.25   // tile 0 is the sheet's top-left quarter
		testing.expect(t, abs(c.uv.x - want.x) < 0.001 && abs(c.uv.y - want.y) < 0.001, "each corner sits where it lies under the tile")
	}
	testing.expect(t, scene.mesh_tile_lay_flat(&m, g, {0, 2, 0}, {2, 2, 0}, {0, 0, 0}, 64, 64, 16, 99) == 0, "no such tile: nothing")
	testing.expect(t, scene.mesh_tile_lay_flat(&m, g, {0, 0, 0}, {1, 1, 0}, {2, 2, 0}, 64, 64, 16, 0) == 0, "three points on a line: nothing")
	testing.expect(t, scene.mesh_tile_lay_flat(&m, g, {0, 2, 0}, {0, 0, 0}, {2, 2, 0}, 64, 64, 16, 0) == 0, "clicked as if from behind: faces looking the other way are left")
}

// The Tiles drawer's colour buttons on a model's own sheet: one undo step.
@(test)
fewer_colours_on_a_sheet :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	before := scene.mesh_edit_begin(&s, id)
	paint.sheet_attach(&s, id, paint.SHEET_SIZE, paint.SHEET_SIZE, paint.sheet_starter_pixels())
	scene.mesh_edit_commit(&s, &h, id, before)
	tex, _ := paint.sheet_of(&s, id)
	colour_count :: proc(tex: ^texture.Texture) -> int {
		seen := make(map[[3]u8]bool, context.temp_allocator)
		for i := 0; i < len(tex.pixels); i += 4 do seen[{tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2]}] = true
		return len(seen)
	}
	was := colour_count(tex)
	testing.expect(t, was > 16, "the starter sheet's shaded edges make more than 16 colours")
	steps := h.at
	got, ok := paint.sheet_fewer_colours(&s, &h, id, 16)
	testing.expect(t, ok && got == 16 && colour_count(tex) <= 16, "16 colours now")
	testing.expect(t, h.at == steps + 1, "one undo step")
	scene.undo(&s, &h)
	testing.expect(t, colour_count(tex) == was, "undo brings every colour back")
	_, ok = paint.sheet_fewer_colours(&s, &h, scene.Mesh_ID(99), 16)
	testing.expect(t, !ok, "a model without a sheet has nothing to reduce")
}
