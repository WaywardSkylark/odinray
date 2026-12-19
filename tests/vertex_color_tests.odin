// SPDX-License-Identifier: GPL-2.0-or-later
// Corner colours: Prelight bakes the scene's light into them, and they are saved and exported.
package tests

import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:trace"

@(private = "file")
average_by_normal :: proc(m: scene.Mesh, want: scene.Vec3) -> f32 {
	sum, count: f32
	for f, fi in m.faces {
		if scene.mesh_face_normal(m, fi) != want do continue
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			sum += (f32(c.color.r) + f32(c.color.g) + f32(c.color.b)) / 3
			count += 1
		}
	}
	return sum / max(count, 1)
}

@(test)
prelight_lights_the_sunny_side_and_clear_takes_it_away :: proc(t: ^testing.T) {
	s := scene.default_scene()   // the sun is above
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mid := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	id := scene.add_node(&s, "Crate", scene.Shape(scene.Mesh_Ref{mesh = mid}), {3, 1, 0}, 0)
	m := scene.find_mesh(&s, mid)
	testing.expect(t, !scene.mesh_has_colors(m^), "a new model has no colours")

	before := scene.mesh_edit_begin(&s, mid)
	version := m.version
	testing.expect(t, trace.prelight_node(&s, id, samples = 16), "Prelight runs on a model")
	scene.mesh_edit_commit(&s, &h, mid, before)
	m = scene.find_mesh(&s, mid)
	testing.expect(t, scene.mesh_has_colors(m^) && m.version != version, "every corner has a colour and the view redraws")
	for c in m.corners do testing.expect(t, c.color.a == 255, "every corner is lit")
	top, bottom := average_by_normal(m^, {0, 1, 0}), average_by_normal(m^, {0, -1, 0})
	testing.expectf(t, top > bottom + 60, "the top (%v) is lit by the sun, the bottom (%v) only by the ground", top, bottom)

	// A tool that splits an edge gives the new corner the colour halfway along it.
	a, b := m.corners[0], m.corners[1]
	mid_color := scene.corner_color_mid(a, b)
	testing.expect(t, mid_color.a == 255 && mid_color.r == u8((u32(a.color.r) + u32(b.color.r)) / 2), "a split edge's corner is halfway")
	testing.expect(t, scene.corner_color(scene.Mesh_Corner{}) == {1, 1, 1}, "a corner without a colour draws plain")

	before = scene.mesh_edit_begin(&s, mid)
	scene.mesh_clear_colors(m)
	scene.mesh_edit_commit(&s, &h, mid, before)
	testing.expect(t, !scene.mesh_has_colors(scene.find_mesh(&s, mid)^), "Clear takes them away")
	testing.expect(t, scene.undo(&s, &h) && scene.mesh_has_colors(scene.find_mesh(&s, mid)^), "undo brings them back")
	testing.expect(t, scene.undo(&s, &h) && !scene.mesh_has_colors(scene.find_mesh(&s, mid)^), "undo of Prelight leaves none")

	sphere := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, 0)
	testing.expect(t, !trace.prelight_node(&s, sphere, samples = 4), "a plain shape is not a model: Prelight refuses")
}

// The colour a test corner gets from where it is, so it can be checked after the file splits
// and reorders the corners.
@(private = "file")
color_at :: proc(p: scene.Vec3) -> [4]u8 {
	return {u8(100 + 50 * p.x), u8(100 + 50 * p.y), u8(100 + 50 * p.z), 255}
}

@(test)
corner_colours_go_through_glb_and_old_files_have_none :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	path := strings.concatenate({dir, "/coloured.glb"}, context.temp_allocator)
	plain := strings.concatenate({dir, "/plain.glb"}, context.temp_allocator)
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, meshio.save_mesh(plain, m), "a mesh without colours saves")
	for &c in m.corners do c.color = color_at(m.positions[c.vertex])
	testing.expect(t, meshio.save_mesh(path, m), "a coloured mesh saves as .glb")

	back, ok, message := meshio.load_mesh(path)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok && len(back.corners) > 0, "it opens: %s", message)
	for c in back.corners {
		want := color_at(back.positions[c.vertex])
		testing.expectf(t, c.color == want, "corner at %v came back %v, not %v", back.positions[c.vertex], c.color, want)
	}
	old, ok2, _ := meshio.load_mesh(plain)
	defer scene.mesh_destroy(&old)
	testing.expect(t, ok2 && !scene.mesh_has_colors(old), "a file without COLOR_0 opens with no colours")
}

@(test)
a_prelit_model_is_saved_with_the_scene_in_a_glb :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	file := strings.concatenate({dir, "/lit.odinray"}, context.temp_allocator)
	s := scene.default_scene()
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	scene.add_node(&s, "Crate", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 3, 0}, 0)
	// It was saved before, as a side .obj; then it was prelit.
	m := scene.find_mesh(&s, mid)
	m.source = strings.concatenate({dir, "/lit-mesh1.obj"})
	for &c in m.corners do c.color = {200, 150, 100, 255}
	m.version += 1
	testing.expect(t, meshio.save_scene_meshes(&s, file), "the models save")
	testing.expectf(t, strings.has_suffix(m.source, "lit-mesh1.glb"), "OBJ has no colours, so it moves to a .glb (%s)", m.source)
	testing.expect(t, scenefile.save(file, &s), "the scene saves")

	back: scene.Scene
	defer scene.destroy(&back)
	ok, message := scenefile.load(file, &back)
	defer delete(message)
	testing.expectf(t, ok, "the scene opens: %s", message)
	if !ok do return
	got := scene.find_mesh(&back, scene.Mesh_ID(1))
	testing.expect(t, got != nil && scene.mesh_has_colors(got^), "the colours are back")
	if got != nil do for c in got.corners do testing.expect(t, c.color == {200, 150, 100, 255}, "each corner keeps its colour")
}
