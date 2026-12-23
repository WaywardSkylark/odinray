// SPDX-License-Identifier: GPL-2.0-or-later
// How long the viewport takes, and that its shortcuts (cores, dropped triangles, making only what
// changed again) give the same picture as doing all the work.
package tests

import "core:fmt"
import "core:math"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:raster"
import "src:scene"
import "src:sound"
import "src:ui"

// Every way a triangle is filled: plain, patterned, smooth, glass, cut, a ghost, a small dense mesh
// and a floor that runs behind the eye.
@(private = "file")
fill_scene :: proc() -> scene.Scene {
	s: scene.Scene
	s.camera = {target = {0, 0.8, 0}, yaw = 0.4, pitch = 0.3, distance = 5.5, fov_y = math.to_radians_f32(45)}
	s.sky = {top = {0.15, 0.3, 0.7}, horizon = {0.7, 0.85, 0.95}, haze = 0.01}
	append(&s.lights, scene.Light{dir = {0.36, 0.86, 0.36}, color = {1, 0.95, 0.9}})
	floor := scene.add_material(&s, {color = {0.1, 0.1, 0.1}, roughness = 1, pattern = {kind = .Zigzag, color_b = {0.8, 0.8, 0.7}, scale = 0.4}})
	red := scene.add_material(&s, {color = {0.85, 0.25, 0.2}, roughness = 0.6, pattern = {kind = .Checker, color_b = {0.9, 0.9, 0.3}, scale = 0.25}})
	glass := scene.add_material(&s, {color = {0.8, 0.9, 1}, roughness = 0.1, ior = 1.5, transmission = 0.9})
	scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, floor)
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1.2, 1.2, 1.2}}), {0, 0.6, 0}, red)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.45}), {1.1, 0.45, -0.2}, red)
	scene.add_node(&s, "Pane", scene.Shape(scene.Box{size = {1, 1, 0.1}}), {0.5, 0.7, 1.4}, glass)
	m: scene.Mesh
	N :: 60   // far more triangles than pixels under them
	for j in 0 ..= N do for i in 0 ..= N do append(&m.positions, scene.Vec3{f32(i) / N, math.sin(f32(i * j)) * 0.02 + 0.5, f32(j) / N})
	append(&m.groups, strings.clone("part"))
	for j in 0 ..< u32(N) do for i in 0 ..< u32(N) {
		a := j * (N + 1) + i
		_ = scene.mesh_add_face(&m, {a, a + 1, a + N + 2, a + N + 1}, nil, 0)
	}
	scene.add_node(&s, "Cloth", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, m)}), {-1.8, 0.2, 0}, floor)
	return s
}

// The first pixel that differs is printed: its row tells a strip of the fill (12 rows) or a band of
// the sky (thirds) from anything else.
@(private = "file")
same_picture :: proc(a, b: ^raster.Target) -> bool {
	first, wrong := -1, 0
	for c, i in a.color do if c != b.color[i] || a.ids[i] != b.ids[i] || a.depth[i] != b.depth[i] {
		if first < 0 do first = i
		wrong += 1
	}
	if first < 0 do return true
	fmt.eprintfln("%d pixels differ, the first at %d, %d: colour %x and %x, thing %d and %d, depth %v and %v, sky %x and %x", wrong, first % a.w, first / a.w,
		a.color[first], b.color[first], a.ids[first], b.ids[first], a.depth[first], b.depth[first], a.sky[first], b.sky[first])
	return false
}

@(test)
the_shared_fill_is_the_plain_one :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s := fill_scene()
	defer scene.destroy(&s)
	s.sky.haze = 0   // the plain fill below stops before the haze
	for step in 0 ..< 6 {
		view, plain := raster.target_make(320, 180), raster.target_make(320, 180)
		defer raster.target_destroy(&view)
		defer raster.target_destroy(&plain)
		raster.draw(&view, &s)
		// every triangle in turn, whole, none dropped
		raster.draw(&plain, &s)
		aspect := f32(320) / 180
		copy(plain.color, plain.sky)
		for &d in plain.depth do d = 1 / scene.FAR
		for &id in plain.ids do id = 0
		vp, cam := raster.viewport_matrix(&s, aspect), scene.camera_view(s.camera)
		frame := raster.camera_frame(s.camera, aspect)
		for glass in ([2]bool{false, true}) {
			if glass {
				copy(plain.behind, plain.color)
				copy(plain.behind_depth, plain.depth)
			}
			for tri in plain.tris[:plain.triangles_submitted] do if tri.transmissive == glass {
				raster.draw_triangle(&plain, vp, tri, &s, cam, plain.point_lights, frame, {0, plain.h - 1})
			}
		}
		testing.expectf(t, same_picture(&view, &plain), "the same picture from side %d", step)
		testing.expect(t, view.profile.triangles_drawn > 0 && view.profile.triangles_drawn < view.profile.triangles, "with fewer triangles")
		scene.orbit(&s, 1.1, 0.1 if step < 3 else -0.2, 0.7)   // round, and nearer until things are behind the eye
	}
}

@(test)
moving_one_thing_draws_as_all_made_again :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s := fill_scene()
	defer scene.destroy(&s)
	view := raster.target_make(320, 180)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	check :: proc(t: ^testing.T, view: ^raster.Target, s: ^scene.Scene, what: string) {
		fresh := raster.target_make(view.w, view.h)
		defer raster.target_destroy(&fresh)
		raster.draw(view, s)
		raster.draw(&fresh, s)
		testing.expectf(t, same_picture(view, &fresh), "%s: the same picture as from nothing", what)
	}
	s.nodes[2].xform.position.x += 0.3
	first := view.things[4]
	check(t, &view, &s, "moved")
	testing.expect(t, view.things[4] == first, "the others are left as they were")
	s.nodes[4].xform.rotation = s.nodes[1].xform.rotation
	s.nodes[4].xform.scale = {1, 2, 1}
	check(t, &view, &s, "the last one stretched")
	m := &s.meshes[0]
	_ = scene.mesh_add_face(m, {0, 1, 2}, nil, 0)
	m.version += 1
	check(t, &view, &s, "one more face")
	h: scene.History
	defer scene.history_destroy(&h)
	id := s.nodes[4].kind.(scene.Shape).(scene.Mesh_Ref).mesh
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Circle), "")
	check(t, &view, &s, "copies in a circle")
	values := scene.find_mesh(&s, id).recipe.values
	values[scene.CIRCLE_RADIUS] += 0.5
	testing.expect_value(t, scene.recipe_change(&s, &h, id, values), "")
	check(t, &view, &s, "the circle made wider, with as many triangles")
	values[scene.CIRCLE_COPIES] += 1
	testing.expect_value(t, scene.recipe_change(&s, &h, id, values), "")
	check(t, &view, &s, "and one copy more")
	s.nodes[1].hidden = true
	check(t, &view, &s, "one hidden")
	s.nodes[3].parent = s.nodes[2].id
	check(t, &view, &s, "one put under another")
	s.nodes[2].xform.position.y += 0.2
	check(t, &view, &s, "and both moved")
	s.materials[1].color = {0.2, 0.7, 0.2}
	check(t, &view, &s, "another colour")
	s.materials[1].emission = {2, 1, 0}
	check(t, &view, &s, "a thing that glows on the rest")
	s.nodes[2].xform.position.z += 0.4
	check(t, &view, &s, "and that moves")
	scene.add_node(&s, "New", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {-1, 1.5, 0}, 0)
	check(t, &view, &s, "a new thing")
}

@(test)
the_profile_adds_up :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s := fill_scene()
	defer scene.destroy(&s)
	view := raster.target_make(320, 180)
	defer raster.target_destroy(&view)
	before := s.nodes[0].xform.position
	text := app.profile_scene(&s, &view)
	p := view.profile
	testing.expect(t, abs(p.sky + p.prepare + p.textures + p.fill + p.cuts + p.haze + p.marks - p.total) < 0.001 && p.total > 0, "the parts are the whole")
	testing.expect(t, p.triangles == view.triangles_submitted, "all triangles counted")
	for part in ([]string{"first picture (1,", "turning the camera (60,", "moving Floor (10,", "memory", "320 x 180, 5 things"}) {
		testing.expectf(t, strings.contains(text, part), "%q is in %s", part, text)
	}
	testing.expect(t, abs(s.nodes[0].xform.position.x - before.x) < 1e-4, "the thing is back where it was")
	// the box says the same as --profile does
	lines := app.profile_lines(p)
	big := raster.Profile{total = 2657.1, sky = 10.5, prepare = 1541.1, marks = 139.7, fill = 1382.6, cuts = 119.5, haze = 12.4, textures = 1135.3, texture_bytes = 256 << 20, triangles = 1500883, triangles_drawn = 1500294, points_drawn = 4500883}
	for line in app.profile_lines(big) do testing.expectf(t, ui.text_width(line) <= app.SPEED_BOX_W - 12, "%q fits the box", line)
	testing.expect(t, strings.contains(lines[0], "Picture") && strings.contains(lines[2], "fill"), "in the same words")
}

@(test)
the_speed_box_is_off_and_remembered :: proc(t: ^testing.T) {
	path := test_temp_path(t, "speed-settings.txt")
	testing.expect(t, !sound.load_settings(path).show_speed, "off by default")
	settings := sound.default_settings()
	settings.show_speed = true
	testing.expect(t, sound.save_settings(path, settings) && sound.load_settings(path).show_speed, "kept when on")
	settings.show_speed = false
	testing.expect(t, sound.save_settings(path, settings) && !sound.load_settings(path).show_speed, "and when off again")
}
