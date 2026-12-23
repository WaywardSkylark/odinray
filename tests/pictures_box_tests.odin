// SPDX-License-Identifier: GPL-2.0-or-later
// The Pictures box: one picture on many models is held and listed once, missing ones are listed and
// found again in the folder they moved to, and a picture too big for the game is marked.
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:texture"
import "src:ui"

@(private = "file")
SIDE :: 128

@(private = "file")
write_picture :: proc(t: ^testing.T, path: string, shade: u8) {
	pixels := make([]u8, SIDE * SIDE * 4, context.temp_allocator)
	for &p in pixels do p = shade
	made := texture.Texture{width = SIDE, height = SIDE, pixels = pixels}
	png, ok := texture.texture_png(&made)
	testing.expect(t, ok && os.write_entire_file(path, png) == nil, path)
}

@(private = "file")
add_model :: proc(s: ^scene.Scene, picture: string) -> scene.Mesh_ID {
	m: scene.Mesh
	append(&m.groups, strings.clone("plain"))
	append(&m.positions, scene.Vec3{-1, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{1, 2, 0}, scene.Vec3{-1, 2, 0})
	scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}})
	append(&m.group_images, strings.clone(picture))
	id := scene.add_mesh(s, m)
	scene.add_node(s, "Sign", scene.Shape(scene.Mesh_Ref{mesh = id}), {}, 0)
	return id
}

@(test)
one_picture_on_fifty_models_is_held_once :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t)
	s := scene.default_scene()
	defer scene.destroy(&s)
	// each model's own copy of the file, as an importer or a user leaves them
	for i in 0 ..< 50 {
		path := fmt.tprintf("%s/copy%d.png", dir, i)
		write_picture(t, path, 90)
		add_model(&s, path)
	}
	view := raster.target_make(64, 48)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	testing.expect_value(t, texture.texture_held_bytes(), SIDE * SIDE * 4)
	testing.expect_value(t, raster.view_copy_bytes(&view), (SIDE + 2) * (SIDE + 2) * 16)
	list := texture.scene_pictures(&s)
	if !testing.expect_value(t, len(list), 1) do return
	testing.expect_value(t, list[0].uses, 50)
	testing.expect_value(t, list[0].bytes, SIDE * SIDE * 4)
	testing.expect_value(t, raster.view_copy_bytes(&view, list[0].tex), raster.view_copy_bytes(&view))
}

@(test)
moved_pictures_are_listed_and_found_again :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	app.pictures_box = {}
	defer app.pictures_close()
	dir := test_temp_path(t)
	at :: proc(dir, name: string) -> string { return fmt.tprintf("%s/%s", dir, name) }
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	// All three were in "old"; the first two are in dir now, the third is nowhere.
	first := add_model(&s, at(dir, "old/wall.png"))
	second := add_model(&s, at(dir, "old/floor.png"))
	add_model(&s, at(dir, "old/gone.png"))
	mat := s.materials[0]
	mat.pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(at(dir, "old/wall.png"))}
	mat.graph.count = 1   // and one in its graph
	mat.graph.nodes[0] = {kind = .Picture, pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(at(dir, "old/floor.png"))}}
	mat.graph.out[.Glow] = 1
	s.materials[0] = mat
	write_picture(t, at(dir, "wall.png"), 10)
	write_picture(t, at(dir, "floor.png"), 20)

	testing.expect_value(t, app.pictures_check_opened(&s), 3)
	testing.expect(t, app.pictures_box.open && strings.contains(app.pictures_box.pick, "old/"), "the box opens on a missing one")
	found, _ := app.pictures_find(&s, &h, at(dir, "old/wall.png"), at(dir, "nowhere.png"))
	testing.expect(t, found == 0 && h.at == 0, "a file that can't be read changes nothing")

	message: string
	found, message = app.pictures_find(&s, &h, at(dir, "old/wall.png"), at(dir, "wall.png"))
	testing.expectf(t, found == 2, "the one shown and the other in that folder: %d %s", found, message)
	missing := 0
	for p in texture.scene_pictures(&s) do if p.tex == nil do missing += 1
	testing.expect_value(t, missing, 1)
	_, ok, _ := texture.load_mesh_group(scene.find_mesh(&s, first), 0)
	_, ok2, _ := texture.load_mesh_group(scene.find_mesh(&s, second), 0)
	testing.expect(t, ok && ok2, "both models have their pictures")
	testing.expect(t, strings.has_suffix(scene.picture_name(s.materials[0].pattern.picture), "wall.png") && !strings.contains(scene.picture_name(s.materials[0].pattern.picture), "old"), "and the material")
	testing.expect(t, scene.picture_name(s.materials[0].graph.nodes[0].pattern.picture) != at(dir, "old/floor.png"), "and its graph")
	testing.expect(t, scene.undo(&s, &h) && h.at == 0, "one undo step")
	testing.expect(t, strings.contains(scene.find_mesh(&s, first).group_images[0], "old/wall.png"), "puts the old name back")
}

@(test)
a_picture_knows_its_sizes_on_materials :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	texture.texture_register_painted("sized.png", 1, 1, make([]u8, 4))
	s: scene.Scene
	defer scene.destroy(&s)
	for scale in ([]f32{2, 0.5, 1}) {
		mat := scene.add_material(&s, scene.Material{pattern = {kind = .Picture, picture = scene.picture_intern("sized.png"), scale = scale}})
		scene.add_node(&s, "Box", scene.Shape(scene.Box{size = 1}), 0, mat)
	}
	list := texture.scene_pictures(&s)
	testing.expect(t, len(list) == 1 && list[0].material && list[0].scales == {0.5, 2}, "the smallest and the biggest")
}

@(test)
the_pictures_box_fits_and_warns :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	app.pictures_box = {open = true}
	defer app.pictures_close()
	dir := test_temp_path(t)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	path := fmt.tprintf("%s/wall.png", dir)
	write_picture(t, path, 10)
	add_model(&s, path)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	app.draw_pictures_box(&c, &s, &h)
	r := app.pictures_box_rect(640, 360)
	v := app.view_area(640, 360)
	testing.expectf(t, r.x + r.w <= v.x + v.w && r.y + r.h <= v.y + v.h, "the box %v fits the picture %v", r, v)
	// The first row, then Close.
	c.pointer = {x = r.x + 20, y = r.y + 26, down = true, pressed = true}
	app.draw_pictures_box(&c, &s, &h)
	c.pointer = {x = r.x + 20, y = r.y + 26, released = true}
	app.draw_pictures_box(&c, &s, &h)
	testing.expectf(t, same_path(app.pictures_box.pick, path), "picked: %s", app.pictures_box.pick)
	c.pointer = {x = r.x + r.w - 30, y = r.y + 8, down = true, pressed = true}
	app.draw_pictures_box(&c, &s, &h)
	c.pointer = {x = r.x + r.w - 30, y = r.y + 8, released = true}
	app.draw_pictures_box(&c, &s, &h)
	testing.expect(t, !app.pictures_box.open, "Close closes it")

	big := texture.scene_pictures(&s)[0]
	testing.expect_value(t, app.picture_warning(big, app.GAME_Q3), "")
	big.material = true
	testing.expect_value(t, app.picture_warning(big, app.GAME_Q3), "")
	big.w, big.h = 2048, 1024
	testing.expect_value(t, app.picture_warning(big, app.GAME_Q3), "Scaled down to 1024 x 1024 for Quake III")
	big.scales = 1
	testing.expect_value(t, app.picture_warning(big, app.GAME_Q1), "Scaled down to 128 x 128 for Quake")
	big.scales = {1, 2}   // on two materials
	testing.expect_value(t, app.picture_warning(big, app.GAME_Q1), "Scaled down to at most 256 x 256 for Quake")
	big.material, big.w = false, 512
	testing.expect(t, app.picture_warning(big, app.GAME_Q2) != "" && app.picture_warning(big, app.GAME_UT2004) == "")
	for game in 0 ..< len(app.GAME_TEXTURES) {
		big.material = true
		w := ui.text_width(app.picture_warning(big, game))
		testing.expectf(t, w <= app.PICTURES_BOX_W - 12, "the warning fits (%d)", w)
	}
	testing.expect(t, !app.pictures_too_much(1) && app.pictures_too_much(1 << 50))
	// The drawer's button lies below its rows.
	testing.expect(t, panellayout.PANEL_BOTTOM - 20 > panellayout.PAINT_COLOR_Y + 14 + 44 + 18)
}
