// SPDX-License-Identifier: GPL-2.0-or-later
// The places editor: moving, turning, scaling and flipping where faces sit on their picture.
package tests

import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:paint"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:texture"
import "src:ui"

@(private = "file")
near2 :: proc(a, b: [2]f32) -> bool { return linalg.length(a - b) < 1e-4 }

// One quad facing +z, from (-1,-1) to (1,1), sitting on the picture from (0.25,0.25) to (0.5,0.5).
@(private = "file")
quad_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.groups, strings.clone("plain"))
	append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
	scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0.25, 0.5}, {0.5, 0.5}, {0.5, 0.25}, {0.25, 0.25}})
	return m
}

@(private = "file")
uvs :: proc(m: scene.Mesh) -> (out: [4][2]f32) {
	for k in 0 ..< 4 do out[k] = m.corners[k].uv
	return
}

@(test)
places_actions_on_a_quad :: proc(t: ^testing.T) {
	m := quad_mesh()
	defer scene.mesh_destroy(&m)
	start := uvs(m)
	faces := []int{0}

	testing.expect(t, scene.places_move(&m, faces, {0.25, 0}), "move")
	for k in 0 ..< 4 do testing.expect(t, near2(m.corners[k].uv, start[k] + {0.25, 0}), "every corner moves right by a quarter")
	scene.places_move(&m, faces, {-0.25, 0})

	scene.places_turn(&m, faces)
	// Seen on the picture (down is +v), clockwise: the bottom-left corner goes to the top left.
	testing.expect(t, near2(m.corners[0].uv, {0.25, 0.25}) && near2(m.corners[1].uv, {0.25, 0.5}), "a quarter turn clockwise")
	for _ in 0 ..< 3 do scene.places_turn(&m, faces)
	for k in 0 ..< 4 do testing.expect(t, near2(m.corners[k].uv, start[k]), "four turns are none")

	scene.places_scale(&m, faces, 2)
	testing.expect(t, near2(m.corners[0].uv, {0.125, 0.625}) && near2(m.corners[2].uv, {0.625, 0.125}), "twice as big about the middle")
	scene.places_scale(&m, faces, 0.5)
	testing.expect(t, near2(m.corners[0].uv, start[0]), "and back")
	testing.expect(t, !scene.places_scale(&m, faces, 0), "a scale of nothing is refused")

	scene.places_flip(&m, faces, true)
	testing.expect(t, near2(m.corners[0].uv, {0.5, 0.5}) && near2(m.corners[1].uv, {0.25, 0.5}), "flip H swaps left and right")
	scene.places_flip(&m, faces, true)
	scene.places_flip(&m, faces, false)
	testing.expect(t, near2(m.corners[0].uv, {0.25, 0.25}) && near2(m.corners[3].uv, {0.25, 0.5}), "flip V swaps top and bottom")

	testing.expect(t, !scene.places_move(&m, {7}, {1, 0}), "a face the mesh lacks: nothing")
	lo, hi, ok := scene.places_bounds(m, faces)
	testing.expect(t, ok && near2(lo, {0.25, 0.25}) && near2(hi, {0.5, 0.5}), "the places' box")
}

@(test)
places_snap_in_texels :: proc(t: ^testing.T) {
	testing.expect(t, near2(scene.places_snap({0.13, -0.02}, 8, 64, 64), {0.125, 0}), "8 texels of a 64-wide picture are an eighth")
	testing.expect(t, near2(scene.places_snap({0.13, 0.13}, 1, 64, 32), {8.0 / 64, 4.0 / 32}), "whole texels, each way by its own size")
	testing.expect(t, near2(scene.places_snap({0.13, -0.02}, 0, 64, 64), {0.13, -0.02}), "grid off: as it is")
}

// The editor's faces, undo, tiled faces left alone, and painting landing where the outline says.
@(test)
places_editor_on_a_model :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.785398}
	m := quad_mesh()
	// A second, tiled face beside it.
	append(&m.positions, scene.Vec3{2, -1, 0}, scene.Vec3{3, -1, 0}, scene.Vec3{3, 0, 0}, scene.Vec3{2, 0, 0})
	scene.mesh_add_face(&m, {4, 5, 6, 7}, [][2]f32{{0.9, 0.9}, {1, 0.9}, {1, 0.8}, {0.9, 0.8}})
	tiles := scene.mesh_tiles_group_ensure(&m, "")
	m.faces[1].group = u16(tiles)
	mid := scene.add_mesh(&s, m)
	id := scene.add_node(&s, "Sign", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)

	faces := app.places_faces(&s, mid)
	testing.expect(t, len(faces) == 1 && faces[0] == 0, "no picks: every face but the tiled one")
	steps := h.at
	testing.expect(t, app.places_act(&s, &h, mid, proc(m: ^scene.Mesh, f: []int) -> bool { return scene.places_move(m, f, {0.25, 0.25}) }), "a move")
	testing.expect(t, h.at == steps + 1, "is one undo step")
	got := scene.find_mesh(&s, mid)
	testing.expect(t, near2(got.corners[0].uv, {0.5, 0.75}), "it moved")
	testing.expect(t, near2(got.corners[4].uv, {0.9, 0.9}) && int(got.faces[1].group) == tiles, "the tiled face is untouched")
	scene.undo(&s, &h)
	testing.expect(t, near2(scene.find_mesh(&s, mid).corners[0].uv, {0.25, 0.5}), "undo puts it back")
	scene.redo(&s, &h)

	app.prelight_picks_keep(mid, 2, {1})
	testing.expect(t, len(app.places_faces(&s, mid)) == 1 && app.places_faces(&s, mid)[0] == 1, "picks from edit mode, tiled or not, are the ones changed")
	delete(app.prelight_picks)
	app.prelight_picks = {}

	// A drag on the editor's view moves the places, grid off: half the view is half the picture.
	pw, ph := 400, 300
	fb := make([]u32, pw * ph)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = pw, h = ph}
	app.places_grid = 0
	vx, vy := panellayout.content_x(c.w) + 10, panellayout.PAINT_COLOR_Y + 10
	was := scene.find_mesh(&s, mid).corners[0].uv
	steps = h.at
	c.pointer = {x = vx, y = vy, down = true, pressed = true}
	app.places_panel(&c, &s, &h, scene.find_node(&s, id))
	c.pointer = {x = vx + 20, y = vy, down = true}
	app.places_panel(&c, &s, &h, scene.find_node(&s, id))
	c.pointer = {x = vx + 43, y = vy, down = true}
	app.places_panel(&c, &s, &h, scene.find_node(&s, id))
	c.pointer = {x = vx + 43, y = vy, released = true}
	app.places_panel(&c, &s, &h, scene.find_node(&s, id))
	testing.expect(t, near2(scene.find_mesh(&s, mid).corners[0].uv, was + {0.5, 0}), "dragged half the view right")
	testing.expect(t, h.at == steps + 1, "the drag is one undo step")
	app.places_grid = 8

	// Painting at the middle of the face on screen lands at the middle of its outline.
	n := scene.find_node(&s, id)
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, 1), scene.camera_view(s.camera))
	xy, _, _ := raster.project(vp, {0, 0, 0}, 64, 64)
	uv, _, hit := raster.pick_mesh_uv(&s, n, int(xy.x), int(xy.y), 64, 64)
	lo, hi, _ := scene.places_bounds(scene.find_mesh(&s, mid)^, {0})
	testing.expectf(t, hit && linalg.length(uv - (lo + hi) / 2) < 0.02, "the brush finds %v, the outline's middle is %v", uv, (lo + hi) / 2)
}

// A picture odinray painted keeps its places when painting starts, even where they overlap; any
// other picture with overlapping places is laid out again, as before.
@(test)
painted_pictures_keep_their_places :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "places")
	os.make_directory(dir)
	run :: proc(t: ^testing.T, dir: string, ours: bool) -> bool {
		s: scene.Scene
		defer scene.destroy(&s)
		m := quad_mesh()
		append(&m.positions, scene.Vec3{2, -1, 0}, scene.Vec3{4, -1, 0}, scene.Vec3{4, 1, 0}, scene.Vec3{2, 1, 0})
		scene.mesh_add_face(&m, {4, 5, 6, 7}, [][2]f32{{0.25, 0.5}, {0.5, 0.5}, {0.5, 0.25}, {0.25, 0.25}})   // the same places: overlapping
		pix := make([]u8, 16 * 16 * 4)
		for &p in pix do p = 200
		name := "places-ours.png" if ours else "places-other.png"
		tex := texture.texture_register_painted(name, 16, 16, pix)
		path: string
		if ours {
			append(&m.group_images, strings.clone(name))
			images, ok := paint.paint_export_images(m, strings.concatenate({dir, "/ours"}, context.temp_allocator))
			testing.expect(t, ok, "a painted picture is written")
			path = images[0]
		} else {
			png, _ := texture.texture_png(tex)
			path = strings.concatenate({dir, "/other.png"}, context.temp_allocator)
			_ = os.write_entire_file(path, png)
			append(&m.group_images, strings.clone(""))
		}
		delete(m.group_images[0])
		m.group_images[0] = strings.clone(path)
		h: scene.History
		defer scene.history_destroy(&h)
		mid := scene.add_mesh(&s, m)
		_, ok, _ := paint.paint_prepare(&s, &h, mid, 0)
		testing.expect(t, ok, "painting can start")
		return near2(scene.find_mesh(&s, mid).corners[4].uv, {0.25, 0.5})
	}
	testing.expect(t, run(t, dir, true), "odinray's own picture keeps the places the user set")
	testing.expect(t, !run(t, dir, false), "another picture with overlapping places is laid out again")
}
