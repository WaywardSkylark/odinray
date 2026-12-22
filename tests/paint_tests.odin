// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:meshio"
import "src:paint"
import "src:scene"
import "src:scenefile"
import "src:texture"

@(private)
PAINT_WHITE_PNG :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFUlEQVR4nGP8////fwYGBgYmEAHCAD34BABm6tHAAAAAAElFTkSuQmCC"

@(private)
paint_px :: proc(tex: ^texture.Texture, x, y: int) -> [4]u8 {
	i := (y * tex.width + x) * 4
	return {tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2], tex.pixels[i + 3]}
}

@(test)
paint_stamp_colours_soft_edge_srgb_and_wrap :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()

	// Prepared group gets a white 1024x1024 texture.
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok && tex != nil && tex.width == 1024 && tex.height == 1024, "white texture prepared: %s", msg)
	if !ok do return
	testing.expect(t, paint_px(tex, 512, 512) == [4]u8{255, 255, 255, 255}, "new picture starts white")
	testing.expect(t, scene.find_mesh(&s, id).group_images[0] != "", "group image names the painted texture")
	testing.expect(t, texture.texture_is_painted(scene.find_mesh(&s, id).group_images[0]), "painted texture registered in the cache")

	// Hard red stamp: centre is exactly red, radius outside is untouched.
	tex_ver_before := tex.version
	mesh_ver_before := scene.find_mesh(&s, id).version
	paint.paint_stamp(tex, {0.5, 0.5}, 0.05, {1, 0, 0}, 1, 1)
	testing.expectf(t, tex.version > tex_ver_before && scene.find_mesh(&s, id).version > mesh_ver_before, "stamp bumps texture and mesh versions")
	testing.expect(t, paint_px(tex, 512, 512) == [4]u8{255, 0, 0, 255}, "hard stamp paints exact red")
	testing.expect(t, paint_px(tex, 512 + 100, 512) == [4]u8{255, 255, 255, 255}, "outside the brush stays white")

	// Soft brush: edge is weaker than centre.
	soft_tex := texture.texture_register_painted("paint-soft-test.png", 64, 64, make([]u8, 64 * 64 * 4))
	for i in 0 ..< len(soft_tex.pixels) do soft_tex.pixels[i] = 255
	paint.paint_stamp(soft_tex, {0.5, 0.5}, 0.4, {1, 0, 0}, 0, 1)
	center := paint_px(soft_tex, 32, 32)
	edge := paint_px(soft_tex, 32 + 20, 32)
	testing.expectf(t, center[1] < 30 && edge[1] > center[1] + 30, "soft falloff: center %v edge %v", center, edge)

	// sRGB-correct black at 50% over white: linear 0.5 -> sRGB about 188, not 128.
	srgb_tex := texture.texture_register_painted("paint-srgb-test.png", 2, 2, make([]u8, 2 * 2 * 4))
	for i in 0 ..< len(srgb_tex.pixels) do srgb_tex.pixels[i] = 255
	paint.paint_stamp(srgb_tex, {0.25, 0.25}, 0.1, {0, 0, 0}, 1, 0.5)
	p0 := paint_px(srgb_tex, 0, 0)
	p1 := paint_px(srgb_tex, 1, 0)
	testing.expectf(t, abs(int(p0[0]) - 188) <= 1 && p0[0] == p0[1] && p0[0] == p0[2] && p0[3] == 255, "sRGB-correct 50%% blend: %v", p0)
	testing.expect(t, p1 == [4]u8{255, 255, 255, 255}, "neighbour pixel untouched")

	// Repeat wrap: stamp near the left edge also paints the right edge.
	wrap_tex := texture.texture_register_painted("paint-wrap-test.png", 4, 4, make([]u8, 4 * 4 * 4))
	for i in 0 ..< len(wrap_tex.pixels) do wrap_tex.pixels[i] = 255
	paint.paint_stamp(wrap_tex, {0.125, 0.5}, 0.4, {1, 0, 0}, 0, 1)
	w_left := paint_px(wrap_tex, 0, 1)
	w_right := paint_px(wrap_tex, 3, 1)
	testing.expectf(t, w_left[0] == 255 && w_left[1] < 250 && w_right[1] < 250, "wrap repeats brush across the edge: left %v right %v", w_left, w_right)
}

@(test)
paint_prepare_unwraps_a_mesh_without_uvs :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {1,0,-1}, {1,0,1}, {-1,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	append(&m.groups, strings.clone("quad"))
	id := scene.add_mesh(&s, m)
	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok && tex != nil, "prepare unwraps and prepares: %s", msg)
	mesh := scene.find_mesh(&s, id)
	has_uv := false
	for c in mesh.corners do if c.uv.x != 0 || c.uv.y != 0 do has_uv = true
	testing.expect(t, has_uv, "mesh got UVs before painting")
	testing.expectf(t, len(h.edits) == 1 && h.edits[0].is_mesh_shape, "unwrap recorded an undo step: %d edits", len(h.edits))
}

@(test)
paint_stroke_undo_redo_restores_tiles_exactly :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok, "prepare: %s", msg)
	if !ok do return
	original := make([]u8, len(tex.pixels))
	copy(original, tex.pixels)
	defer delete(original)

	testing.expect(t, paint.paint_stroke_begin(&s, &h, id, 0), "stroke begin")
	paint.paint_stamp(tex, {0.5, 0.5}, 0.04, {1, 0, 0}, 1, 1)
	testing.expect(t, paint.paint_stroke_end(&s, &h, id, 0), "stroke end")
	testing.expectf(t, len(h.edits) == 1 && h.edits[0].is_paint, "one paint undo step: %d", len(h.edits))
	if len(h.edits) == 1 {
		n_tiles := len(h.edits[0].paint_tiles)
		testing.expectf(t, n_tiles > 0 && n_tiles <= 4, "small stamp records only touched 64x64 tiles (%d)", n_tiles)
		for tile in h.edits[0].paint_tiles {
			testing.expectf(t, tile.w <= 64 && tile.h <= 64, "tile clipped to 64x64: %dx%d", tile.w, tile.h)
		}
	}
	after_one := make([]u8, len(tex.pixels))
	copy(after_one, tex.pixels)
	defer delete(after_one)

	testing.expect(t, paint.paint_stroke_begin(&s, &h, id, 0), "second stroke begin")
	paint.paint_stamp(tex, {0.1, 0.1}, 0.03, {0, 0, 1}, 1, 1)
	testing.expect(t, paint.paint_stroke_end(&s, &h, id, 0), "second stroke end")
	testing.expectf(t, len(h.edits) == 2 && h.edits[1].is_paint, "second stroke is one more step")
	after_two := make([]u8, len(tex.pixels))
	copy(after_two, tex.pixels)
	defer delete(after_two)

	tv0, mv0 := tex.version, scene.find_mesh(&s, id).version
	scene.undo(&s, &h)
	testing.expect(t, len(tex.pixels) == len(after_one) && strings.compare(string(tex.pixels), string(after_one)) == 0, "undo restores first stroke state exactly")
	testing.expectf(t, tex.version > tv0 && scene.find_mesh(&s, id).version > mv0, "undo bumps texture and mesh versions")
	tv1, mv1 := tex.version, scene.find_mesh(&s, id).version
	scene.undo(&s, &h)
	testing.expect(t, strings.compare(string(tex.pixels), string(original)) == 0, "second undo restores the original pixels exactly")
	testing.expectf(t, tex.version > tv1 && scene.find_mesh(&s, id).version > mv1, "second undo bumps versions")
	tv2, mv2 := tex.version, scene.find_mesh(&s, id).version
	scene.redo(&s, &h)
	testing.expect(t, strings.compare(string(tex.pixels), string(after_one)) == 0, "redo restores first stroke pixels")
	testing.expectf(t, tex.version > tv2 && scene.find_mesh(&s, id).version > mv2, "redo bumps versions")
	tv3, mv3 := tex.version, scene.find_mesh(&s, id).version
	scene.redo(&s, &h)
	testing.expect(t, strings.compare(string(tex.pixels), string(after_two)) == 0, "second redo restores second stroke pixels")
	testing.expectf(t, tex.version > tv3 && scene.find_mesh(&s, id).version > mv3, "second redo bumps versions")
}

@(private)
paint_cleanup_scene_files :: proc(base: string) {
	for suffix in ([5]string{"", "-1", "-2", "-3", "-4"}) {
		os.remove(strings.concatenate({base, ".odinray"}, context.temp_allocator))
		os.remove(strings.concatenate({base, "-mesh1.obj"}, context.temp_allocator))
		os.remove(strings.concatenate({base, "-mesh1.odinray.mtl"}, context.temp_allocator))
		os.remove(strings.concatenate({base, "-mesh1-group0.png", suffix}, context.temp_allocator))
	}
}

@(test)
paint_save_and_reload_keeps_the_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({test_temp_path(t), "/odinray-paint-save"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	scene_path := strings.concatenate({root, "/room.odinray"}, context.temp_allocator)
	defer paint_cleanup_scene_files(strings.concatenate({root, "/room"}, context.temp_allocator))

	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = 0.7}
	s.sky = scene.Sky{top = {0.2, 0.4, 0.7}, horizon = {0.7, 0.8, 0.9}}
	append(&s.lights, scene.Light{dir = {0.4, 0.8, 0.3}, color = {1, 1, 1}})
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok, "prepare: %s", msg)
	if !ok do return
	paint.paint_stamp(tex, {0.5, 0.5}, 0.2, {1, 0, 0}, 1, 1)
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "scene meshes save")
	kept := scene.without_removed(&s)
	testing.expect(t, scenefile.save(scene_path, &kept), "scene file saves")
	scene.destroy(&kept)

	back: scene.Scene
	loaded, lmsg := scenefile.load(scene_path, &back)
	testing.expectf(t, loaded, "scene reloads: %s", lmsg)
	if lmsg != "" do delete(lmsg)
	defer scene.destroy(&back)
	if !loaded || len(back.meshes) == 0 do return
	ltex, lok, ltexmsg := texture.load_mesh_group(&back.meshes[0], 0)
	testing.expectf(t, lok, "reloaded picture loads: %s", ltexmsg)
	if lok {
		s := texture.sample(ltex, {0.5, 0.5})
		testing.expectf(t, s[0] > 0.9 && s[1] < 0.05 && s[2] < 0.05, "paint survived save and reload: %v", s)
	}
	// Painting again after reloading and saving overwrites only the image odinray wrote.
	texture.texture_cache_clear()
	h2: scene.History
	defer scene.history_destroy(&h2)
	tex2, ok2, msg2 := paint.paint_prepare(&back, &h2, 1, 0)
	testing.expectf(t, ok2, "prepare after reload: %s", msg2)
	if !ok2 do return
	paint.paint_stamp(tex2, {0.5, 0.5}, 0.2, {0, 0, 1}, 1, 1)
	testing.expect(t, meshio.save_scene_meshes(&back, scene_path), "resave after reload")
	ltex2, lok2, lmsg2 := texture.load_mesh_group(&back.meshes[0], 0)
	testing.expectf(t, lok2, "repainted picture loads: %s", lmsg2)
	if lok2 {
		s := texture.sample(ltex2, {0.5, 0.5})
		testing.expectf(t, s[2] > 0.9 && s[0] < 0.05 && s[1] < 0.05, "repaint after reload kept: %v", s)
	}
}

@(test)
paint_never_overwrites_a_foreign_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({test_temp_path(t), "/odinray-paint-foreign"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	scene_path := strings.concatenate({root, "/room.odinray"}, context.temp_allocator)
	base := strings.concatenate({root, "/room"}, context.temp_allocator)
	defer paint_cleanup_scene_files(base)
	user_pic := strings.concatenate({root, "/user.png"}, context.temp_allocator)
	defer os.remove(user_pic)
	user_data, _ := base64.decode(PAINT_WHITE_PNG, base64.DEC_TABLE, context.temp_allocator)
	_ = os.write_entire_file(user_pic, user_data)
	// A foreign file sitting at the would-be saved name must also survive.
	foreign_target := strings.concatenate({base, "-mesh1-group0.png"}, context.temp_allocator)
	foreign_bytes := "this is not an odinray painted png"
	_ = os.write_entire_file(foreign_target, transmute([]u8)string(foreign_bytes))

	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	m := scene.find_mesh(&s, id)
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	m.group_images[0] = strings.clone(user_pic)
	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok, "prepare copies foreign picture: %s", msg)
	if !ok do return
	paint.paint_stamp(tex, {0.5, 0.5}, 0.2, {0, 0, 1}, 1, 1)
	after_paint, _ := os.read_entire_file(user_pic, context.temp_allocator)
	testing.expect(t, string(after_paint) == string(user_data), "original picture file unchanged by paint")
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "scene meshes save around collision")
	after_user, _ := os.read_entire_file(user_pic, context.temp_allocator)
	after_foreign, _ := os.read_entire_file(foreign_target, context.temp_allocator)
	testing.expect(t, string(after_user) == string(user_data), "original picture file unchanged by save")
	testing.expect(t, string(after_foreign) == foreign_bytes, "foreign file at target name was not overwritten")
	img := scene.find_mesh(&s, id).group_images[0]
	testing.expectf(t, img != foreign_target && os.exists(img), "group image points at a new saved PNG: %s", img)
}

@(test)
paint_prepare_relays_overlapping_uvs_and_keeps_the_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	// Two quads apart in space, both laid over the whole texture: paint on one shows on the other.
	m: scene.Mesh
	append(&m.positions, [3]f32{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0})
	append(&m.positions, [3]f32{3, 0, 0}, {4, 0, 0}, {4, 1, 0}, {3, 1, 0})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	_ = scene.mesh_add_face(&m, {4, 5, 6, 7})
	full := [4][2]f32{{0, 0}, {1, 0}, {1, 1}, {0, 1}}
	for &c, i in m.corners do c.uv = full[i % 4]
	append(&m.groups, strings.clone("frog"))
	append(&m.group_images, strings.clone("old.png"))
	append(&m.group_texture_paths, strings.clone(""))
	// The old picture: red, green / blue, yellow quarters.
	pix := make([]u8, 16)
	copy(pix, []u8{255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255})
	old := texture.texture_register_painted("old.png", 2, 2, pix)
	old.painted, old.paint_dirty = false, false   // as one read from a file
	id := scene.add_mesh(&s, m)
	testing.expect(t, scene.mesh_uvs_overlap(scene.find_mesh(&s, id)^), "the test mesh starts overlapping")

	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok && tex != nil, "prepare: %s", msg)
	if !ok do return
	mesh := scene.find_mesh(&s, id)
	testing.expect(t, !scene.mesh_uvs_overlap(mesh^), "faces have their own places after preparing")
	testing.expect(t, mesh.group_images[0] != "old.png", "the group shows the carried-over picture")
	// Near corner 0 each face still shows red, near corner 2 yellow.
	for f in mesh.faces {
		uv := mesh.corners[f.first:][:4]
		near0 := uv[0].uv * 0.7 + uv[1].uv * 0.1 + uv[2].uv * 0.1 + uv[3].uv * 0.1
		near2 := uv[0].uv * 0.1 + uv[1].uv * 0.1 + uv[2].uv * 0.7 + uv[3].uv * 0.1
		p0 := paint_px(tex, int(near0.x * f32(tex.width)), int(near0.y * f32(tex.height)))
		p2 := paint_px(tex, int(near2.x * f32(tex.width)), int(near2.y * f32(tex.height)))
		testing.expectf(t, p0 == [4]u8{255, 0, 0, 255}, "red kept near corner 0: %v", p0)
		testing.expectf(t, p2 == [4]u8{255, 255, 0, 255}, "yellow kept near corner 2: %v", p2)
	}
	// One undo brings back the old layout and picture.
	scene.undo(&s, &h)
	mesh = scene.find_mesh(&s, id)
	testing.expect(t, mesh.group_images[0] == "old.png", "undo restores the old picture")
	testing.expect(t, scene.mesh_uvs_overlap(mesh^), "undo restores the old layout")
}
