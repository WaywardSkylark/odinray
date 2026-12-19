// SPDX-License-Identifier: GPL-2.0-or-later
// Triangle counting, the polygon budget and its undo, file line and warnings.
package tests

import "core:strings"
import "core:testing"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:unsaved"

@(test)
triangle_count_primitives_and_mesh :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	plane := scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {}, mat)
	cylinder := scene.add_node(&s, "Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 1}), {}, mat)
	torus := scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 1}), {}, mat)
	cone := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 1}), {}, mat)

	m: scene.Mesh
	append(&m.faces, scene.Mesh_Face{first = 0, count = 4})
	append(&m.faces, scene.Mesh_Face{first = 4, count = 3})
	append(&m.faces, scene.Mesh_Face{first = 7, count = 2})
	mid := scene.add_mesh(&s, m)
	mesh_node := scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {}, mat)

	testing.expect_value(t, scene.node_triangle_count(&s, sphere), 24 * 16 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, box), 12)
	testing.expect_value(t, scene.node_triangle_count(&s, plane), 2)
	testing.expect_value(t, scene.node_triangle_count(&s, cylinder), 24 * 2 + 2 * 24)
	testing.expect_value(t, scene.node_triangle_count(&s, torus), 24 * 12 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, cone), 24 * 2 + 24)
	testing.expect_value(t, scene.node_triangle_count(&s, mesh_node), 3)

	// The counter repeats the working view's numbers: they must not drift apart.
	for id in ([]scene.Node_ID{sphere, box, plane, cylinder, torus, cone}) {
		testing.expect_value(t, scene.node_triangle_count(&s, id), raster.shape_triangles(&s, scene.find_node(&s, id)))
	}
	counts := scene.triangle_counts(&s, mesh_node)
	testing.expect_value(t, counts.total, 24 * 16 * 2 + 12 + 2 + (24 * 2 + 2 * 24) + 24 * 12 * 2 + (24 * 2 + 24) + 3)
	testing.expect_value(t, counts.selected, 3)
	none := scene.triangle_counts(&s, 0)
	testing.expect_value(t, none.selected, 0)
}

@(test)
triangle_count_terrain_uses_the_tessellation_stride :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	small := scene.add_node(&s, "Small", scene.Shape(scene.Heightfield{
		res = {4, 4}, samples = make([]f32, 4 * 4), size = {1, 1, 1},
	}), {}, mat)
	large := scene.add_node(&s, "Large", scene.Shape(scene.Heightfield{
		res = {201, 201}, samples = make([]f32, 201 * 201), size = {1, 1, 1},
	}), {}, mat)
	tiny := scene.add_node(&s, "Tiny", scene.Shape(scene.Heightfield{
		res = {1, 1}, samples = make([]f32, 1), size = {1, 1, 1},
	}), {}, mat)

	testing.expect_value(t, scene.node_triangle_count(&s, small), 18)
	testing.expect_value(t, scene.node_triangle_count(&s, large), 20000)   // stride 2 keeps it at the cap
	testing.expect_value(t, scene.node_triangle_count(&s, tiny), 0)
	counts := scene.triangle_counts(&s, large)
	testing.expect_value(t, counts.total, 18 + 20000)
	testing.expect_value(t, counts.selected, 20000)
}

@(test)
triangle_count_groups_hidden_and_selected_subtrees :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	g := scene.add_node(&s, "Group", scene.Node_Kind(scene.Group{}), {}, mat)
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	box := scene.add_node(&s, "HiddenBox", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	g2 := scene.add_node(&s, "Inner", scene.Node_Kind(scene.Group{}), {}, mat)
	torus := scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 1}), {}, mat)
	hg := scene.add_node(&s, "HiddenGroup", scene.Node_Kind(scene.Group{}), {}, mat)
	cone := scene.add_node(&s, "ConeUnderHiddenGroup", scene.Shape(scene.Cone{radius = 1, height = 1}), {}, mat)
	hp := scene.add_node(&s, "HiddenShapeParent", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	child := scene.add_node(&s, "SphereUnderHiddenShape", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	csg := scene.add_node(&s, "Union", scene.Node_Kind(scene.CSG_Op.Union), {}, mat)
	plane := scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {}, mat)
	cone2 := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 1}), {}, mat)
	box2 := scene.add_node(&s, "CSGHiddenBox", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)

	scene.find_node(&s, sphere).parent = g
	scene.find_node(&s, box).parent = g
	scene.find_node(&s, box).hidden = true
	scene.find_node(&s, g2).parent = g
	scene.find_node(&s, torus).parent = g2
	scene.find_node(&s, hg).hidden = true
	scene.find_node(&s, cone).parent = hg
	scene.find_node(&s, hp).hidden = true
	scene.find_node(&s, child).parent = hp
	scene.find_node(&s, plane).parent = csg
	scene.find_node(&s, cone2).parent = csg
	scene.find_node(&s, box2).parent = csg
	scene.find_node(&s, box2).hidden = true

	testing.expect_value(t, scene.node_triangle_count(&s, sphere), 24 * 16 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, box), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, torus), 24 * 12 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, g), 24 * 16 * 2 + 24 * 12 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, g2), 24 * 12 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, hg), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, cone), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, hp), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, child), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, csg), 2 + (24 * 2 + 24))

	group_counts := scene.triangle_counts(&s, g)
	testing.expect_value(t, group_counts.total, 24 * 16 * 2 + 24 * 12 * 2 + 2 + (24 * 2 + 24))
	testing.expect_value(t, group_counts.selected, 24 * 16 * 2 + 24 * 12 * 2)
	csg_counts := scene.triangle_counts(&s, csg)
	testing.expect_value(t, csg_counts.selected, 2 + (24 * 2 + 24))
	hidden_counts := scene.triangle_counts(&s, child)
	testing.expect_value(t, hidden_counts.selected, 0)
}

@(private = "file")
expect_warning :: proc(t: ^testing.T, total, selected, budget: int, want: string) {
	got := scene.triangle_budget_warning(total, selected, budget)
	testing.expect_value(t, got, want)
	if got != "" do delete(got)
}

@(private = "file")
expect_parse :: proc(t: ^testing.T, text: string, want: int, want_ok: bool) {
	got, ok := scene.parse_triangle_budget(text)
	testing.expect_value(t, ok, want_ok)
	testing.expect_value(t, got, want)
}

@(test)
triangle_budget_parse_and_warning :: proc(t: ^testing.T) {
	expect_parse(t, "", 0, true)
	expect_parse(t, "   ", 0, true)
	expect_parse(t, "off", 0, true)
	expect_parse(t, " Off ", 0, true)
	expect_parse(t, "none", 0, true)
	expect_parse(t, "0", 0, true)
	expect_parse(t, " 1234 ", 1234, true)
	expect_parse(t, "1000000000", scene.TRIANGLE_BUDGET_MAX, true)

	expect_parse(t, "-1", 0, false)
	expect_parse(t, "+5", 0, false)
	expect_parse(t, "abc", 0, false)
	expect_parse(t, "1.5", 0, false)
	expect_parse(t, "12x", 0, false)
	expect_parse(t, "1000000001", 0, false)
	expect_parse(t, "999999999999999999999999999999", 0, false)

	expect_warning(t, 1234, 678, 0, "")
	expect_warning(t, 1234, 678, -1, "")
	expect_warning(t, 1000, 1000, 1000, "")
	expect_warning(t, 800, 678, 1000, "")
	expect_warning(t, 1234, 678, 1000, "1234 triangles is over the 1000 triangle budget.")
	expect_warning(t, 1234, 678, 500, "1234 triangles is over the 500 triangle budget.")
	expect_warning(t, 500, 678, 500, "Selected thing has 678 triangles, over the 500 triangle budget.")
	expect_warning(t, 400, 678, 500, "Selected thing has 678 triangles, over the 500 triangle budget.")

	s := scene.default_scene()
	defer scene.destroy(&s)
	s.triangle_budget = 500
	msg := scene.triangle_budget_message(&s, 2)
	testing.expect_value(t, msg, "770 triangles is over the 500 triangle budget.")
	if msg != "" do delete(msg)
	s.triangle_budget = 770
	msg = scene.triangle_budget_message(&s, 2)
	testing.expect_value(t, msg, "")
	if msg != "" do delete(msg)
	s.triangle_budget = 0
	msg = scene.triangle_budget_message(&s, 2)
	testing.expect_value(t, msg, "")
	if msg != "" do delete(msg)
}

@(test)
triangle_budget_scene_file_round_trip_and_old_files :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.triangle_budget = 1234
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "polygon budget 1234"), "nonzero budget is written")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "nonzero budget reads back")
	testing.expect_value(t, back.triangle_budget, 1234)

	zero := scene.default_scene()
	defer scene.destroy(&zero)
	zero_text := scenefile.write(&zero)
	defer delete(zero_text)
	testing.expect(t, !strings.contains(zero_text, "polygon budget"), "zero budget is omitted")
	zero_back: scene.Scene
	defer scene.destroy(&zero_back)
	ok, msg = scenefile.read(zero_text, &zero_back)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "zero budget scene reads back")
	testing.expect_value(t, zero_back.triangle_budget, 0)

	old := "odinray scene 1\ncamera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45\nsky top 1 1 1 horizon 1 1 1\nmaterial color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"Ball\" sphere radius 1\n"
	old_back: scene.Scene
	defer scene.destroy(&old_back)
	ok, msg = scenefile.read(old, &old_back)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "an old scene without a budget line opens")
	testing.expect_value(t, old_back.triangle_budget, 0)
}

@(test)
triangle_budget_scene_file_rejects_bad_values :: proc(t: ^testing.T) {
	base := "odinray scene 1\ncamera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45\nsky top 1 1 1 horizon 1 1 1\nmaterial color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\n"
	neg: scene.Scene
	ok, msg := scenefile.read(strings.concatenate({base, "polygon budget -5\n"}, context.temp_allocator), &neg)
	testing.expect(t, !ok, "negative budget is refused")
	testing.expect(t, strings.contains(msg, "polygon budget") && strings.contains(msg, "negative"), "plain negative error")
	if msg != "" do delete(msg)
	scene.destroy(&neg)

	big: scene.Scene
	ok, msg = scenefile.read(strings.concatenate({base, "polygon budget 1000000001\n"}, context.temp_allocator), &big)
	testing.expect(t, !ok, "over-max budget is refused")
	testing.expect(t, strings.contains(msg, "polygon budget") && strings.contains(msg, "1000000000"), "plain over-max error")
	if msg != "" do delete(msg)
	scene.destroy(&big)
}

@(test)
triangle_budget_undo_redo_and_dirty_history :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	m: unsaved.Mark
	defer unsaved.mark_destroy(&m)
	unsaved.mark_clean(&s, &h, &m)
	testing.expect(t, !unsaved.is_dirty(&s, &h, &m), "a fresh budget is clean")

	before := s.edit_count
	testing.expect(t, scene.set_triangle_budget(&s, &h, 500), "budget can be set")
	testing.expect_value(t, s.triangle_budget, 500)
	testing.expect_value(t, len(h.edits), 1)
	testing.expect_value(t, h.at, 1)
	testing.expect_value(t, s.edit_count, before + 1)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "a budget edit dirties the scene")

	same_count := s.edit_count
	same_serial := h.serial
	testing.expect(t, scene.set_triangle_budget(&s, &h, 500), "setting the same budget succeeds")
	testing.expect_value(t, len(h.edits), 1)
	testing.expect_value(t, s.edit_count, same_count)
	testing.expect_value(t, h.serial, same_serial)

	unsaved.mark_clean(&s, &h, &m)
	undo_count := s.edit_count
	testing.expect(t, scene.undo(&s, &h), "undo budget")
	testing.expect_value(t, s.triangle_budget, 0)
	testing.expect_value(t, s.edit_count, undo_count + 1)
	testing.expect(t, unsaved.is_dirty(&s, &h, &m), "undo changes history")

	redo_count := s.edit_count
	testing.expect(t, scene.redo(&s, &h), "redo budget")
	testing.expect_value(t, s.triangle_budget, 500)
	testing.expect_value(t, s.edit_count, redo_count + 1)
	testing.expect(t, !unsaved.is_dirty(&s, &h, &m), "redo returns to the clean mark")

	testing.expect(t, scene.undo(&s, &h), "undo again")
	testing.expect(t, scene.set_triangle_budget(&s, &h, 750), "new budget after undo")
	testing.expect_value(t, s.triangle_budget, 750)
	testing.expect(t, !scene.redo(&s, &h), "new budget drops the undone step")
}

@(test)
triangle_budget_is_clamped :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect(t, scene.set_triangle_budget(&s, &h, -10), "negative clamps to off")
	testing.expect_value(t, s.triangle_budget, 0)
	testing.expect_value(t, len(h.edits), 0)

	testing.expect(t, scene.set_triangle_budget(&s, &h, 100), "a positive budget makes a step")
	testing.expect(t, scene.set_triangle_budget(&s, &h, -10), "negative clamps to off")
	testing.expect_value(t, s.triangle_budget, 0)
	testing.expect_value(t, len(h.edits), 2)

	testing.expect(t, scene.set_triangle_budget(&s, &h, scene.TRIANGLE_BUDGET_MAX + 123), "large budget clamps to max")
	testing.expect_value(t, s.triangle_budget, scene.TRIANGLE_BUDGET_MAX)
	testing.expect_value(t, len(h.edits), 3)
}

@(test)
triangle_budget_survives_without_removed :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.triangle_budget = 4321
	s.nodes[0].hidden = true
	out := scene.without_removed(&s)
	defer scene.destroy(&out)
	testing.expect_value(t, out.triangle_budget, 4321)
	testing.expect_value(t, len(out.nodes), len(s.nodes) - 1)
}
