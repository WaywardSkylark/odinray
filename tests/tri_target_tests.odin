// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for per-node round-shape detail and triangle-budget fitting: ./build.sh test
package tests

import "core:testing"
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
		testing.expect(t, after_text == before_text, "setting detail leaves the scene file text unchanged")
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
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	cylinder := scene.add_node(&s, "Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 1}), {}, mat)
	cone := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 1}), {}, mat)
	torus := scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 1}), {}, mat)

	testing.expect_value(t, scene.node_triangle_count(&s, sphere), 24 * 16 * 2)
	testing.expect_value(t, scene.node_triangle_count(&s, cylinder), 24 * 2 + 2 * 24)
	testing.expect_value(t, scene.node_triangle_count(&s, cone), 24 * 2 + 24)
	testing.expect_value(t, scene.node_triangle_count(&s, torus), 24 * 12 * 2)
	for id in ([4]scene.Node_ID{sphere, cylinder, cone, torus}) {
		testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, id)), scene.node_triangle_count(&s, id))
	}

	check_tri_targets_for_shape(t, scene.Shape(scene.Sphere{radius = 1}), 24 * 16 * 2)
	check_tri_targets_for_shape(t, scene.Shape(scene.Cylinder{radius = 1, height = 1}), 24 * 2 + 2 * 24)
	check_tri_targets_for_shape(t, scene.Shape(scene.Cone{radius = 1, height = 1}), 24 * 2 + 24)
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
