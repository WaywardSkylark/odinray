// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures on materials: laid on plain shapes in the view and the raytrace, saved beside the
// scene, written into level textures, and made, drawn and taken off on the Look tab.
package tests

import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:levels"
import "src:paint"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:texture"
import "src:trace"
import "src:ui"

// A 4 by 4 painted picture: the left half red, the right half blue (sRGB).
@(private = "file")
red_blue :: proc(name: string) -> u32 {
	pix := make([]u8, 4 * 4 * 4)
	for y in 0 ..< 4 do for x in 0 ..< 4 {
		i := (y * 4 + x) * 4
		pix[i], pix[i + 1], pix[i + 2], pix[i + 3] = 220, 20, 20, 255
		if x >= 2 do pix[i], pix[i + 2] = 20, 220
	}
	texture.texture_register_painted(name, 4, 4, pix)
	return scene.picture_intern(name)
}

// A green box with the picture on its material, seen from the front.
@(private = "file")
picture_box :: proc(s: ^scene.Scene, picture: u32) -> scene.Node_ID {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.6}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = {0, 0, 1}, color = {1, 1, 1}})
	mat := scene.add_material(s, scene.Material{color = {0.1, 0.8, 0.1}, roughness = 1, pattern = {kind = .Picture, scale = 1, picture = picture}})
	return scene.add_node(s, "Crate", scene.Shape(scene.Box{size = {2, 2, 2}}), {}, mat)
}

@(private = "file")
rgb :: proc(p: u32) -> [3]int { return {int(p >> 16 & 0xff), int(p >> 8 & 0xff), int(p & 0xff)} }

@(test)
picture_lies_upright_across_the_way_a_face_looks :: proc(t: ^testing.T) {
	near :: proc(a, b: [2]f32) -> bool { return abs(a.x - b.x) < 1e-4 && abs(a.y - b.y) < 1e-4 }
	testing.expect(t, near(scene.picture_uv({0, 0, 0}, {0, 0, 1}, 1), {0.5, 0.5}), "the middle of a face is the middle of the picture")
	testing.expect(t, near(scene.picture_uv({-0.5, 0.5, 0}, {0, 0, 1}, 1), {0.25, 0.25}), "a wall: left and up go left and up on the picture")
	testing.expect(t, near(scene.picture_uv({0.5, 0, -0.5}, {0, 1, 0}, 1), {0.75, 0.25}), "a floor is seen from above")
	testing.expect(t, near(scene.picture_uv({0, 0, 0.5}, {1, 0, 0}, 1), {0.75, 0.5}), "a side wall runs along z")
	testing.expect(t, near(scene.picture_uv({0.5, 0, 0}, {0, 0, 1}, 2), {0.625, 0.5}), "Size 2: one copy every 4 units")
	testing.expect(t, near(scene.picture_uv({1.5, 0, 0}, {0, 0, 1}, 1), {0.25, 0.5}), "past the edge it repeats")
}

@(test)
picture_shows_in_the_view_and_the_raytrace :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	picture_box(&s, red_blue("crate-view.png"))
	W, H :: 64, 64
	v := raster.target_make(W, H)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	left, right := rgb(v.color[32 * W + 26]), rgb(v.color[32 * W + 38])
	testing.expectf(t, left.r > left.g * 2 && left.r > left.b + 60, "the view: left of the face is red, got %v", left)
	testing.expectf(t, right.b > right.g * 2 && right.b > right.r + 60, "and the right is blue, got %v", right)

	r := trace.make_renderer(W, H, max_passes = 4)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	out: [W * H]u32
	trace.resolve(&r, out[:])
	left, right = rgb(out[32 * W + 26]), rgb(out[32 * W + 38])
	testing.expectf(t, left.r > left.g * 2 && left.r > left.b + 30, "the raytrace: red on the left, got %v", left)
	testing.expectf(t, right.b > right.g * 2 && right.b > right.r + 30, "blue on the right, got %v", right)
}

@(test)
picture_is_saved_beside_the_scene_and_read_back :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "material-picture")
	os.make_directory(dir)
	path := strings.concatenate({dir, "/crate.odinray"}, context.temp_allocator)
	s: scene.Scene
	defer scene.destroy(&s)
	picture_box(&s, red_blue("crate-save.png"))
	testing.expect(t, paint.paint_save_scene(&s, path), "the painted picture is written")
	png := strings.concatenate({dir, "/crate-picture1.png"}, context.temp_allocator)
	testing.expect(t, os.exists(png), "as NAME-picture1.png beside the scene")
	testing.expect(t, scenefile.save(path, &s), "the scene is written")
	text, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expectf(t, strings.contains(string(text), "pattern 0 picture \"crate-picture1.png\" scale 1"), "the scene names it beside itself:\n%s", string(text))

	texture.texture_cache_clear()
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(path, &back)
	testing.expectf(t, ok, "reads back: %s", msg)
	p := back.materials[0].pattern
	testing.expect(t, p.kind == .Picture && p.scale == 1, "a picture again, Size 1")
	tex, tok, _ := texture.texture_load(scene.picture_name(p.picture))
	testing.expect(t, tok && tex.width == 4 && tex.pixels[0] == 220 && tex.pixels[3 * 4 + 2] == 220, "with the same pixels")

	bad: scene.Scene
	defer scene.destroy(&bad)
	no_size, _ := strings.replace_all(string(text), "\" scale 1", "\"", context.temp_allocator)
	bad_ok, bad_msg := scenefile.read(no_size, &bad)
	testing.expectf(t, !bad_ok && strings.contains(bad_msg, "scale"), "a picture with no Size is refused: %s", bad_msg)
	if bad_msg != "" do delete(bad_msg)
}

@(test)
picture_goes_into_level_textures :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	m := levels.Material{color = {0.1, 0.8, 0.1}, pattern = {kind = .Picture, scale = 2, picture = red_blue("crate-level.png")}}
	tile := levels.render_material_tile(m, 64)
	defer delete(tile)
	at :: proc(tile: []u8, x, y: int) -> [3]u8 { i := (y * 64 + x) * 4; return {tile[i], tile[i + 1], tile[i + 2]} }
	testing.expectf(t, at(tile, 16, 32) == {220, 20, 20} && at(tile, 40, 32) == {20, 20, 220}, "the 64 pixel tile is the picture: %v %v", at(tile, 16, 32), at(tile, 40, 32))
	testing.expect(t, levels.material_texture_scale(m) == 2, "and is laid on map faces at the material's Size")
}

@(test)
textures_tab_draws_and_takes_off_a_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide; always taken after TEXTURE_TEST_LOCK
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := picture_box(&s, 0)
	s.materials[0].pattern = {}
	fb := make([]u32, 1200 * 760)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 1200, h = 760}
	tab, kind, part := app.panel_tab, app.texture_kind, app.surface_part
	defer app.panel_tab, app.texture_kind, app.surface_part, app.flat = tab, kind, part, {}
	app.panel_tab, app.surface_part, app.texture_kind = panellayout.TAB_SURFACE, .Picture, .Picture

	tex_tab :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, p: ui.Pointer) {
		c.pointer, c.labels_cut = p, 0
		app.textures_tab(c, s, h, id, scene.find_node(s, id))
	}
	tex_tab(&c, &s, &h, id, {})
	testing.expectf(t, c.labels_cut == 0, "the Textures tab's labels fit: %q is cut", c.label_cut)

	// Draw...: a new 64 by 64 picture in the material's colour, and the editor open on it.
	y := panellayout.PAINT_COLOR_Y + 14 + 5
	x := panellayout.content_x(c.w) + 62 + 2 + 5
	steps := h.at
	tex_tab(&c, &s, &h, id, {x = x, y = y, down = true, pressed = true})
	tex_tab(&c, &s, &h, id, {x = x, y = y, released = true})
	p := s.materials[0].pattern
	testing.expect(t, p.kind == .Picture && h.at == steps + 1, "Draw... puts a picture on, one undo step")
	tex := texture.texture_lookup(scene.picture_name(p.picture))
	testing.expect(t, tex != nil && tex.width == 64 && tex.height == 64 && tex.pixels[1] > tex.pixels[0], "64 by 64, in the material's green")
	testing.expect(t, app.flat.open && app.flat.material == 0 && app.flat_shown(), "and the flat editor opens on it, in Surface's Picture part")

	// Size, under the buttons, sets how big the picture shows: a drag is one undo step.
	app.flat = {}
	steps = h.at
	sy := y + 22
	tex_tab(&c, &s, &h, id, {x = panellayout.content_x(c.w) + 60, y = sy, down = true, pressed = true})
	tex_tab(&c, &s, &h, id, {x = panellayout.content_x(c.w) + 70, y = sy, down = true})
	tex_tab(&c, &s, &h, id, {x = panellayout.content_x(c.w) + 80, y = sy, down = true})
	tex_tab(&c, &s, &h, id, {x = panellayout.content_x(c.w) + 80, y = sy, released = true})
	testing.expectf(t, s.materials[0].pattern.scale != p.scale && h.at == steps + 1, "Size changed %v -> %v in one undo step (%d)", p.scale, s.materials[0].pattern.scale, h.at - steps)
	scene.undo(&s, &h)
	testing.expect(t, s.materials[0].pattern.scale == p.scale, "and undo puts it back")
	app.flat_open_material(&s, 0)

	// The editor draws on the material's picture, one undo step a stroke.
	app.paint_color, app.paint_softness, app.paint_opacity = {1, 0, 0}, 0, 1
	defer app.paint_color, app.paint_softness, app.paint_opacity = {0.85, 0.3, 0.25}, 0.5, 1
	app.flat_editor(&c, &s, &h, scene.find_node(&s, id))
	box := app.flat_box(1200, 760)
	cx, cy := box.x + app.FLAT_TOOLS_W + 5, box.y + 5
	steps = h.at
	c.pointer = {x = cx, y = cy, down = true, pressed = true}
	app.flat_editor(&c, &s, &h, scene.find_node(&s, id))
	c.pointer = {x = cx, y = cy, released = true}
	app.flat_editor(&c, &s, &h, scene.find_node(&s, id))
	testing.expect(t, tex.pixels[0] == 255 && tex.pixels[1] == 0, "the pencil paints the material's picture")
	testing.expect(t, h.at == steps + 1, "as one undo step")
	scene.undo(&s, &h)
	testing.expect(t, tex.pixels[0] != 255, "which undo takes away")

	// Draw... again opens the same picture, not a new one.
	app.flat = {}
	x = panellayout.content_x(c.w) + 62 + 2 + 5
	steps = h.at
	tex_tab(&c, &s, &h, id, {x = x, y = y, down = true, pressed = true})
	tex_tab(&c, &s, &h, id, {x = x, y = y, released = true})
	testing.expect(t, s.materials[0].pattern.picture == p.picture && h.at == steps && app.flat.open, "Draw... again opens the picture drawn before")

	// None takes the picture off.
	app.flat = {}
	x = panellayout.content_x(c.w) + 62 + 44 + 4 + 5
	tex_tab(&c, &s, &h, id, {x = x, y = y, down = true, pressed = true})
	tex_tab(&c, &s, &h, id, {x = x, y = y, released = true})
	testing.expect(t, s.materials[0].pattern.kind == .None, "None takes it off")
}

// A size x size painted picture of one-pixel black and white stripes.
@(private = "file")
fine_stripes :: proc(name: string, size: int) -> u32 {
	pix := make([]u8, size * size * 4)
	for y in 0 ..< size do for x in 0 ..< size do for c in 0 ..< 4 do pix[(y * size + x) * 4 + c] = 255 if c == 3 || x & 1 == 0 else 0
	texture.texture_register_painted(name, size, size, pix)
	return scene.picture_intern(name)
}

@(test)
a_bigger_picture_is_scaled_down_for_the_game_and_said :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	big := levels.Material{pattern = {kind = .Picture, scale = 1, picture = fine_stripes("stripes-512.png", 512)}}
	tile := levels.render_material_tile(big, 64)
	defer delete(tile)
	lo, hi := u8(255), u8(0)
	for i := 0; i < len(tile); i += 4 do lo, hi = min(lo, tile[i]), max(hi, tile[i])
	testing.expectf(t, lo >= 186 && hi <= 190, "stripes finer than a pixel become even grey (half the light), got %d to %d", lo, hi)

	own := levels.Material{pattern = {kind = .Picture, scale = 1, picture = fine_stripes("stripes-64.png", 64)}}
	same := levels.render_material_tile(own, 64)
	defer delete(same)
	testing.expectf(t, same[0] == 255 && same[4] == 0 && same[62 * 4] == 255 && same[63 * 4] == 0, "one of 64 x 64 goes out pixel for pixel")

	lvl: levels.Level
	defer delete(lvl.materials)
	append(&lvl.materials, own)
	testing.expect_value(t, levels.picture_note(&lvl, {max = 256}, context.temp_allocator), "")
	append(&lvl.materials, big)
	testing.expect_value(t, levels.picture_note(&lvl, {max = 256}, context.temp_allocator), "1 picture scaled down to 256 x 256")
	testing.expect_value(t, levels.picture_note(&lvl, {max = 256, dense = 2}, context.temp_allocator), "1 picture scaled down to 128 x 128")
}

@(test)
picture_part_says_what_the_game_shows :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	for g, i in app.GAME_TEXTURES {
		testing.expectf(t, g.name != "" && g.about != "", "game %d is explained", i)
		line := strings.concatenate({g.name, ": 1024 x 1024"}, context.temp_allocator)
		testing.expectf(t, ui.text_width(line) <= panellayout.CONTENT_W, "%q fits the drawer", line)
	}
	fb := make([]u32, 1200 * 760)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 1200, h = 760}
	drawn :: proc(fb: []u32) -> (n: int) { for p in fb do if p != 0 do n += 1; return }
	app.picture_size_lines(&c, app.GAME_UT99, {}, 10, 10, panellayout.CONTENT_W)
	testing.expect(t, drawn(fb) == 0, "nothing to say without a picture")
	app.picture_size_lines(&c, app.GAME_UT99, {picture = fine_stripes("said.png", 512)}, 10, 10, panellayout.CONTENT_W)
	testing.expect(t, drawn(fb) > 0, "its size and the game's")
}

@(test)
the_view_keeps_smaller_copies_when_pictures_are_many :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	target := raster.target_make(8, 8)
	defer raster.target_destroy(&target)
	// 20 pictures of 1024 x 1024 are over the view's 16 million pixels: every copy is halved
	texs: [20]texture.Texture
	pix := make([]u8, 1024 * 1024 * 4, context.temp_allocator)
	for i := 0; i < len(pix); i += 8 do pix[i], pix[i + 1], pix[i + 2] = 255, 255, 255   // white and black stripes
	first: ^raster.Mesh_Group_Tex
	for &tex, i in texs {
		tex = {width = 1024, height = 1024, pixels = pix}
		g := raster.cached_group_tex(&target, &tex)
		if i == 0 {
			first = g
			testing.expect_value(t, g.w, 1024)
		}
	}
	raster.fill_group_textures(&target)
	testing.expect_value(t, first.w, 512)
	testing.expect_value(t, len(first.linear), 514 * 514)
	total := 0
	for g in target.tex_groups do total += g.w * g.h
	testing.expect(t, total <= raster.VIEW_TEXELS_MAX)
	grey := raster.fast_texture_sample(first, {0.3, 0.999})
	testing.expectf(t, abs(grey.x - 0.5) < 0.01 && abs(grey.y - 0.5) < 0.01, "a halved pixel is the mean of those it covers: %v", grey)
	testing.expect(t, raster.cached_group_tex(&target, &texs[0]) == first, "the same copy after")
	// one drawn on by hand is never made smaller
	painted := texture.Texture{width = 1024, height = 1024, pixels = pix, painted = true}
	testing.expect_value(t, raster.cached_group_tex(&target, &painted).w, 1024)
}
