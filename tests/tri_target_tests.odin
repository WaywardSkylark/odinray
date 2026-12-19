// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for per-node round-shape detail and triangle-budget fitting: ./build.sh test
package tests

import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"
import app "src:."
import "src:maths"
import "src:meshio"
import "src:raster"
import "src:scene"
import "src:scenefile"

@(private = "file")
check_tri_targets_for_shape :: proc(t: ^testing.T, shape: scene.Shape, old_count: int) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	id := scene.add_node(&s, "Shape", shape, {}, mat)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect_value(t, scene.node_triangle_count(&s, id), old_count)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, id)), old_count)

	min_count := scene.shape_triangle_count_detail(shape, scene.Shape_Detail{segments = scene.SHAPE_DETAIL_MIN_SEGMENTS})
	for budget in ([4]int{12, 100, 512, 5000}) {
		seg, tri := scene.target_shape_segments(shape, budget)
		if min_count > budget {
			testing.expect_value(t, seg, scene.SHAPE_DETAIL_MIN_SEGMENTS)
			testing.expect_value(t, tri, min_count)
		} else {
			testing.expect(t, tri <= budget, "target fits the budget")
		}
		for sgm in scene.SHAPE_DETAIL_MIN_SEGMENTS ..= scene.SHAPE_DETAIL_MAX_SEGMENTS {
			c := scene.shape_triangle_count_detail(shape, scene.Shape_Detail{segments = sgm})
			testing.expect(t, !(c > tri && c <= budget), "no segment gives a closer count from below")
		}

		before_text := scenefile.write(&s)
		prev_seg := scene.find_node(&s, id).detail.segments
		prev_count := scene.node_triangle_count(&s, id)
		at_before := h.at
		testing.expect(t, scene.set_shape_segments(&s, &h, id, seg), "set segments succeeds")
		testing.expect_value(t, h.at, at_before + 1)
		testing.expect_value(t, len(h.edits), h.at)
		testing.expect_value(t, scene.node_triangle_count(&s, id), tri)
		testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, id)), tri)
		after_text := scenefile.write(&s)
		if seg == scene.SHAPE_DETAIL_DEFAULT_SEGMENTS {
			testing.expect(t, after_text == before_text, "setting default detail leaves the scene file text unchanged")
		} else {
			suffix := fmt.tprintf("  sides %d\n", seg)
			testing.expectf(t, strings.has_suffix(after_text, suffix), "setting detail writes sides %d under its node", seg)
			if len(after_text) >= len(suffix) do testing.expect(t, after_text[:len(after_text) - len(suffix)] == before_text, "setting detail changes no other scene text")
		}
		delete(after_text)

		testing.expect(t, scene.undo(&s, &h), "undo succeeds")
		testing.expect_value(t, scene.find_node(&s, id).detail.segments, prev_seg)
		testing.expect_value(t, scene.node_triangle_count(&s, id), prev_count)
		testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, id)), prev_count)
		undo_text := scenefile.write(&s)
		testing.expect(t, undo_text == before_text, "undo leaves the scene file text unchanged")
		delete(undo_text)
		delete(before_text)
	}
}

@(test)
tri_target_defaults_unchanged :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	cylinder := scene.add_node(&s, "Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 1}), {}, mat)
	cone := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 1}), {}, mat)
	torus := scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 1}), {}, mat)

	testing.expect_value(t, scene.node_triangle_count(&s, sphere), 2 * 24 * 15)
	testing.expect_value(t, scene.node_triangle_count(&s, cylinder), 4 * 24 - 4)
	testing.expect_value(t, scene.node_triangle_count(&s, cone), 2 * 24 - 2)
	testing.expect_value(t, scene.node_triangle_count(&s, torus), 24 * 12 * 2)
	for id in ([4]scene.Node_ID{sphere, cylinder, cone, torus}) {
		testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, id)), scene.node_triangle_count(&s, id))
	}

	check_tri_targets_for_shape(t, scene.Shape(scene.Sphere{radius = 1}), 2 * 24 * 15)
	check_tri_targets_for_shape(t, scene.Shape(scene.Cylinder{radius = 1, height = 1}), 4 * 24 - 4)
	check_tri_targets_for_shape(t, scene.Shape(scene.Cone{radius = 1, height = 1}), 2 * 24 - 2)
	check_tri_targets_for_shape(t, scene.Shape(scene.Torus{major = 1, minor = 1}), 24 * 12 * 2)
}

@(test)
tri_target_detail_rules_non_round_and_hidden :: proc(t: ^testing.T) {
	testing.expect_value(t, scene.shape_detail_segments(scene.Shape_Detail{}), scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
	testing.expect_value(t, scene.shape_detail_segments(scene.Shape_Detail{segments = 1}), scene.SHAPE_DETAIL_MIN_SEGMENTS)
	testing.expect_value(t, scene.shape_detail_segments(scene.Shape_Detail{segments = 9999}), scene.SHAPE_DETAIL_MAX_SEGMENTS)
	testing.expect(t, scene.shape_detail_applies(scene.Shape(scene.Sphere{})))
	testing.expect(t, scene.shape_detail_applies(scene.Shape(scene.Cylinder{})))
	testing.expect(t, scene.shape_detail_applies(scene.Shape(scene.Cone{})))
	testing.expect(t, scene.shape_detail_applies(scene.Shape(scene.Torus{})))
	testing.expect(t, !scene.shape_detail_applies(scene.Shape(scene.Box{})))
	testing.expect(t, !scene.shape_detail_applies(scene.Shape(scene.Plane{})))

	sphere_s, sphere_r := scene.shape_detail_counts(scene.Shape(scene.Sphere{}), 24)
	testing.expect_value(t, sphere_s, 24)
	testing.expect_value(t, sphere_r, 16)
	torus_s, torus_r := scene.shape_detail_counts(scene.Shape(scene.Torus{}), 24)
	testing.expect_value(t, torus_s, 24)
	testing.expect_value(t, torus_r, 12)
	cyl_s, cyl_r := scene.shape_detail_counts(scene.Shape(scene.Cylinder{}), 24)
	testing.expect_value(t, cyl_s, 24)
	testing.expect_value(t, cyl_r, 0)

	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{})
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	plane := scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {}, mat)
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)

	box_seg, box_tri := scene.target_shape_segments(scene.Shape(scene.Box{size = {1, 1, 1}}), 100)
	testing.expect_value(t, box_seg, scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
	testing.expect_value(t, box_tri, 12)
	plane_seg, plane_tri := scene.target_shape_segments(scene.Shape(scene.Plane{}), 100)
	testing.expect_value(t, plane_seg, scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
	testing.expect_value(t, plane_tri, 2)

	box_count := scene.node_triangle_count(&s, box)
	testing.expect(t, scene.set_shape_segments(&s, &h, box, 64), "non-round set is a successful no-op")
	testing.expect_value(t, scene.node_triangle_count(&s, box), box_count)
	testing.expect_value(t, scene.find_node(&s, box).detail.segments, 0)
	testing.expect_value(t, len(h.edits), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, plane), 2)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, plane)), 2)

	node := scene.find_node(&s, sphere)
	testing.expect(t, scene.set_shape_segments(&s, &h, sphere, 24), "default spelling is a no-op")
	testing.expect_value(t, len(h.edits), 0)
	testing.expect(t, scene.set_shape_segments(&s, &h, sphere, 9999), "clamped set succeeds")
	testing.expect_value(t, node.detail.segments, scene.SHAPE_DETAIL_MAX_SEGMENTS)
	testing.expect_value(t, len(h.edits), 1)
	testing.expect(t, scene.set_shape_segments(&s, &h, sphere, 0), "zero means default")
	testing.expect_value(t, node.detail.segments, scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
	testing.expect_value(t, len(h.edits), 2)

	scene.find_node(&s, sphere).hidden = true
	testing.expect_value(t, scene.node_triangle_count(&s, sphere), 0)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, sphere)), 0)
	testing.expect_value(t, scene.triangle_counts(&s, sphere).selected, 0)
}
@(private = "file")
single_shape_scene_text :: proc(shape: scene.Shape) -> string {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	scene.add_node(&s, "Thing", shape, {}, mat)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	return scenefile.write(&s)
}

@(private = "file")
scene_has_sides_line :: proc(text: string) -> bool {
	return strings.contains(text, "  sides ")
}

@(test)
tri_target_scene_sides_roundtrip_and_defaults :: proc(t: ^testing.T) {
	// Non-default sides are written for round shapes only; default stays out of the file.
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{})
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	cylinder := scene.add_node(&s, "Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {}, mat)
	cone := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 2}), {}, mat)
	torus := scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 2, minor = 0.5}), {}, mat)
	default_sphere := scene.add_node(&s, "Default", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	testing.expect(t, scene.set_shape_segments(&s, &h, sphere, 12), "sphere sides 12")
	testing.expect(t, scene.set_shape_segments(&s, &h, cylinder, 8), "cylinder sides 8")
	testing.expect(t, scene.set_shape_segments(&s, &h, cone, 6), "cone sides 6")
	testing.expect(t, scene.set_shape_segments(&s, &h, torus, 10), "torus sides 10")
	// Even a manually set detail on a box is not persisted: only round shapes have sides.
	scene.find_node(&s, box).detail = scene.Shape_Detail{segments = 8}
	_ = default_sphere
	text := scenefile.write(&s)
	defer delete(text)
	testing.expectf(t, strings.count(text, "  sides ") == 4, "only the four round shapes write sides: %s", text)
	for line in ([4]string{"  sides 12\n", "  sides 8\n", "  sides 6\n", "  sides 10\n"}) {
		testing.expectf(t, strings.contains(text, line), "scene text has expected sides line %q", line)
	}

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "scene with sides opens: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	want_sides := [6]int{12, 8, 6, 10, 0, 0}
	want_shapes := [4]scene.Shape{
		scene.Shape(scene.Sphere{radius = 1}),
		scene.Shape(scene.Cylinder{radius = 1, height = 2}),
		scene.Shape(scene.Cone{radius = 1, height = 2}),
		scene.Shape(scene.Torus{major = 2, minor = 0.5}),
	}
	if len(back.nodes) != 6 {
		testing.expectf(t, false, "roundtrip has 6 nodes, got %d", len(back.nodes))
		return
	}
	for i in 0 ..< 6 {
		testing.expectf(t, back.nodes[i].detail.segments == want_sides[i], "node %d sides is %d, want %d", i, back.nodes[i].detail.segments, want_sides[i])
		testing.expectf(t, scene.shape_detail_segments(back.nodes[i].detail) == (want_sides[i] if want_sides[i] != 0 else scene.SHAPE_DETAIL_DEFAULT_SEGMENTS), "node %d effective segments", i)
	}
	for i in 0 ..< 4 {
		want := scene.shape_triangle_count_detail(want_shapes[i], scene.Shape_Detail{segments = want_sides[i]})
		testing.expectf(t, scene.node_triangle_count(&back, back.nodes[i].id) == want, "roundtrip node %d keeps %d triangles", i, want)
		testing.expectf(t, raster.shape_triangles(&back, &back.nodes[i]) == want, "roundtrip node %d working view keeps %d triangles", i, want)
	}
	again := scenefile.write(&back)
	defer delete(again)
	testing.expect(t, again == text, "read and write of sides round trips unchanged")

	// A default/old file has no sides lines and opens with zero detail (24 segments).
	old: scene.Scene
	defer scene.destroy(&old)
	om := scene.add_material(&old, scene.Material{})
	old.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	scene.add_node(&old, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, om)
	scene.add_node(&old, "Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {}, om)
	scene.add_node(&old, "Cone", scene.Shape(scene.Cone{radius = 1, height = 2}), {}, om)
	scene.add_node(&old, "Torus", scene.Shape(scene.Torus{major = 2, minor = 0.5}), {}, om)
	old_text := scenefile.write(&old)
	defer delete(old_text)
	testing.expect(t, !scene_has_sides_line(old_text), "default scene text has no sides line")
	old_back: scene.Scene
	defer scene.destroy(&old_back)
	ook, omsg := scenefile.read(old_text, &old_back)
	testing.expectf(t, ook, "old/default scene opens: %s", omsg)
	if omsg != "" do delete(omsg)
	if !ook do return
	testing.expect_value(t, len(old_back.nodes), 4)
	for &n in old_back.nodes {
		testing.expect_value(t, n.detail.segments, 0)
		testing.expect_value(t, scene.shape_detail_segments(n.detail), scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
		shape, is_shape := n.kind.(scene.Shape)
		testing.expect(t, is_shape, "old node is a shape")
		if is_shape {
			want := scene.shape_triangle_count_detail(shape, scene.Shape_Detail{})
			testing.expectf(t, scene.node_triangle_count(&old_back, n.id) == want, "old scene node counts %d triangles at default detail", want)
		}
	}
	old_again := scenefile.write(&old_back)
	defer delete(old_again)
	testing.expect(t, old_again == old_text, "old/default scene text is unchanged")
}

@(test)
tri_target_scene_sides_undo_restores :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{})
	id := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	base := scenefile.write(&s)
	defer delete(base)
	testing.expect(t, !scene_has_sides_line(base), "fresh scene has no sides")

	testing.expect(t, scene.set_shape_segments(&s, &h, id, 12), "set sides 12")
	t12 := scenefile.write(&s)
	defer delete(t12)
	testing.expect(t, strings.has_suffix(t12, "  sides 12\n"), "sides 12 is written")
	testing.expect(t, t12[:len(t12) - len("  sides 12\n")] == base, "only sides 12 is added to the scene text")

	testing.expect(t, scene.set_shape_segments(&s, &h, id, 8), "set sides 8")
	t8 := scenefile.write(&s)
	defer delete(t8)
	testing.expect(t, strings.has_suffix(t8, "  sides 8\n"), "sides 8 is written")

	testing.expect(t, scene.undo(&s, &h), "undo sides 8")
	testing.expect_value(t, scene.find_node(&s, id).detail.segments, 12)
	u1 := scenefile.write(&s)
	defer delete(u1)
	testing.expect(t, u1 == t12, "undo restores the sides 12 text")

	testing.expect(t, scene.undo(&s, &h), "undo sides 12")
	testing.expect_value(t, scene.find_node(&s, id).detail.segments, 0)
	u0 := scenefile.write(&s)
	defer delete(u0)
	testing.expect(t, u0 == base, "undo removes sides again")

	testing.expect(t, scene.redo(&s, &h), "redo sides 12")
	testing.expect_value(t, scene.find_node(&s, id).detail.segments, 12)
	r12 := scenefile.write(&s)
	defer delete(r12)
	testing.expect(t, r12 == t12, "redo restores sides 12")
	testing.expect(t, scene.redo(&s, &h), "redo sides 8")
	testing.expect_value(t, scene.find_node(&s, id).detail.segments, 8)
	r8 := scenefile.write(&s)
	defer delete(r8)
	testing.expect(t, r8 == t8, "redo restores sides 8")
}

@(test)
tri_target_scene_sides_invalid_values_refused :: proc(t: ^testing.T) {
	sphere_text := single_shape_scene_text(scene.Shape(scene.Sphere{radius = 1}))
	defer delete(sphere_text)
	box_text := single_shape_scene_text(scene.Shape(scene.Box{size = {1, 1, 1}}))
	defer delete(box_text)
	Case :: struct { label, base, prop, want: string }
	cases := [?]Case{
		{"bad integer", sphere_text, "  sides abc\n", "bad integer"},
		{"float", sphere_text, "  sides 8.5\n", "bad integer"},
		{"below min", sphere_text, "  sides 2\n", "sides must be 3 to 512"},
		{"above max", sphere_text, "  sides 513\n", "sides must be 3 to 512"},
		{"on box", box_text, "  sides 8\n", "sides is only for round shapes"},
		{"missing value", sphere_text, "  sides\n", "expected 2 fields"},
		{"extra field", sphere_text, "  sides 8 extra\n", "expected 2 fields"},
	}
	for c in cases {
		text := strings.concatenate({c.base, c.prop})
		defer delete(text)
		back: scene.Scene
		defer scene.destroy(&back)
		ok, msg := scenefile.read(text, &back)
		testing.expectf(t, !ok, "%s is refused", c.label)
		testing.expectf(t, !ok && strings.contains(msg, c.want), "%s error says %q, got %q", c.label, c.want, msg)
		if msg != "" do delete(msg)
	}
	// sides 24 is valid and canonicalises back to the default with no sides line.
	text24 := strings.concatenate({sphere_text, "  sides 24\n"})
	defer delete(text24)
	back24: scene.Scene
	defer scene.destroy(&back24)
	ok24, msg24 := scenefile.read(text24, &back24)
	testing.expectf(t, ok24, "sides 24 opens: %s", msg24)
	if msg24 != "" do delete(msg24)
	if ok24 {
		testing.expect_value(t, back24.nodes[0].detail.segments, 24)
		testing.expect_value(t, scene.shape_detail_segments(back24.nodes[0].detail), 24)
		written := scenefile.write(&back24)
		defer delete(written)
		testing.expect(t, written == sphere_text, "explicit default sides writes no sides line")
	}
}

@(test)
tri_target_round_shape_meshes_match_detail :: proc(t: ^testing.T) {
	shapes := [?]struct{ name: string, shape: scene.Shape }{
		{"sphere", scene.Shape(scene.Sphere{radius = 1})},
		{"cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 2})},
		{"cone", scene.Shape(scene.Cone{radius = 1, height = 2})},
		{"torus", scene.Shape(scene.Torus{major = 2, minor = 0.5})},
		{"torus_touch", scene.Shape(scene.Torus{major = 1, minor = 1})},
	}
	for sc in shapes {
		// The default argument matches an explicit default detail and the title-bar count.
		want_default := scene.shape_triangle_count_detail(sc.shape, scene.Shape_Detail{})
		dm, dok := scene.mesh_from_shape(sc.shape)
		testing.expectf(t, dok, "%s converts at default detail", sc.name)
		if dok {
			face_sum := 0
			for f in dm.faces do face_sum += int(f.count) - 2
			testing.expectf(t, face_sum == want_default, "%s default face sum %d, want %d", sc.name, face_sum, want_default)
			dt := scene.mesh_triangles(dm)
			testing.expectf(t, len(dt) / 3 == want_default, "%s default mesh has %d triangles, want %d", sc.name, len(dt) / 3, want_default)
			delete(dt)
			scene.mesh_destroy(&dm)
		}
		for segments in ([4]int{3, 8, 13, 24}) {
			detail := scene.Shape_Detail{segments = segments}
			want := scene.shape_triangle_count_detail(sc.shape, detail)
			m, ok := scene.mesh_from_shape(sc.shape, detail)
			testing.expectf(t, ok, "%s sides %d converts to a mesh", sc.name, segments)
			if !ok do continue
			face_sum := 0
			for f in m.faces do face_sum += int(f.count) - 2
			testing.expectf(t, face_sum == want, "%s sides %d face sum %d, want %d", sc.name, segments, face_sum, want)
			tris := scene.mesh_triangles(m)
			testing.expectf(t, len(tris) / 3 == want, "%s sides %d mesh_triangles has %d, want %d", sc.name, segments, len(tris) / 3, want)
			delete(tris)

			obj_text := meshio.write_obj(m)
			back, bok, bmsg := meshio.read_obj(obj_text)
			testing.expectf(t, bok, "%s sides %d OBJ round trip: %s", sc.name, segments, bmsg)
			if bok {
				back_tris := scene.mesh_triangles(back)
				testing.expectf(t, len(back_tris) / 3 == want, "%s sides %d OBJ has %d triangles, want %d", sc.name, segments, len(back_tris) / 3, want)
				delete(back_tris)
				scene.mesh_destroy(&back)
			}
			delete(obj_text)

			bytes, gok, gmsg := meshio.write_glb(m)
			testing.expectf(t, gok, "%s sides %d glTF write: %s", sc.name, segments, gmsg)
			if gok {
				gback, rok, rmsg := meshio.read_gltf_bytes(bytes, "")
				testing.expectf(t, rok, "%s sides %d glTF read: %s", sc.name, segments, rmsg)
				if rok {
					gtris := scene.mesh_triangles(gback)
					testing.expectf(t, len(gtris) / 3 == want, "%s sides %d glTF has %d triangles, want %d", sc.name, segments, len(gtris) / 3, want)
					delete(gtris)
					scene.mesh_destroy(&gback)
				}
				delete(bytes)
			}
			scene.mesh_destroy(&m)
		}
	}
}

@(test)
tri_target_make_editable_uses_node_detail :: proc(t: ^testing.T) {
	shapes := [?]struct{ name: string, shape: scene.Shape }{
		{"sphere", scene.Shape(scene.Sphere{radius = 1})},
		{"cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 2})},
		{"cone", scene.Shape(scene.Cone{radius = 1, height = 2})},
		{"torus", scene.Shape(scene.Torus{major = 2, minor = 0.5})},
	}
	for sc in shapes {
		s: scene.Scene
		defer scene.destroy(&s)
		h: scene.History
		defer scene.history_destroy(&h)
		mat := scene.add_material(&s, scene.Material{})
		id := scene.add_node(&s, sc.name, sc.shape, {}, mat)
		testing.expect(t, scene.set_shape_segments(&s, &h, id, 8), "set sides 8")
		want := scene.shape_triangle_count_detail(sc.shape, scene.Shape_Detail{segments = 8})
		testing.expect(t, app.make_editable(&s, &h, id), "make_editable succeeds")
		testing.expectf(t, scene.node_triangle_count(&s, id) == want, "%s editable node counts %d triangles, want %d", sc.name, scene.node_triangle_count(&s, id), want)
		shape := scene.find_node(&s, id).kind.(scene.Shape)
		ref, is_mesh := shape.(scene.Mesh_Ref)
		testing.expectf(t, is_mesh, "%s becomes a mesh", sc.name)
		if !is_mesh do continue
		m := scene.find_mesh(&s, ref.mesh)
		testing.expectf(t, m != nil, "%s mesh exists", sc.name)
		if m == nil do continue
		face_sum := 0
		for f in m.faces do face_sum += int(f.count) - 2
		testing.expectf(t, face_sum == want, "%s editable mesh face sum %d, want %d", sc.name, face_sum, want)
		tris := scene.mesh_triangles(m^)
		testing.expectf(t, len(tris) / 3 == want, "%s editable mesh has %d triangles, want %d", sc.name, len(tris) / 3, want)
		delete(tris)
	}
}

@(test)
tri_target_working_view_submits_exact_count_without_sphere_pole_slivers :: proc(t: ^testing.T) {
	shapes := [?]struct{ name: string, shape: scene.Shape }{
		{"sphere", scene.Shape(scene.Sphere{radius = 1})},
		{"cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 2})},
		{"cone", scene.Shape(scene.Cone{radius = 1, height = 2})},
		{"torus", scene.Shape(scene.Torus{major = 2, minor = 0.5})},
	}
	for sc in shapes {
		for segments in ([4]int{3, 8, 13, 24}) {
			s: scene.Scene
			defer scene.destroy(&s)
			mat := scene.add_material(&s, scene.Material{})
			id := scene.add_node(&s, "Shape", sc.shape, {}, mat)
			scene.find_node(&s, id).detail = scene.Shape_Detail{segments = segments}
			want := scene.shape_triangle_count_detail(sc.shape, scene.Shape_Detail{segments = segments})
			out := make([]raster.World_Tri, want + 8)
			defer delete(out)
			count := 0
			target: raster.Target
			raster.tessellate_node(&s, scene.find_node(&s, id), &target, out, &count, {})
			testing.expectf(t, count == want, "%s sides %d working view submits %d triangles, want %d", sc.name, segments, count, want)
			if sc.name == "sphere" {
				for tri in out[:min(count, len(out))] {
					area := maths.length(maths.cross(tri.b - tri.a, tri.c - tri.a))
					testing.expectf(t, area > 1e-9, "sphere sides %d has a zero-area pole triangle", segments)
				}
			}
		}
	}
}
