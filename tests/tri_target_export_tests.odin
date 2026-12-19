// SPDX-License-Identifier: GPL-2.0-or-later
// Round shapes at chosen Sides: converted meshes, OBJ and glTF round trips, faceted level
// brushes and Make it editable all agree with the title-bar triangle count.
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import app "src:."
import "src:levels"
import "src:meshio"
import "src:raster"
import "src:scene"

@(private = "file")
Tri_Export_Shape :: struct {
	name:  string,
	shape: scene.Shape,
}

@(private = "file")
tri_export_face_triangle_count :: proc(m: scene.Mesh) -> int {
	total := 0
	for f in m.faces {
		if f.count >= 3 do total += int(f.count) - 2
	}
	return total
}

@(private = "file")
tri_export_mesh_triangle_count :: proc(m: scene.Mesh) -> int {
	tris := scene.mesh_triangles(m)
	defer delete(tris)
	return len(tris) / 3
}

@(private = "file")
tri_export_check_roundtrip :: proc(t: ^testing.T, m: scene.Mesh, want: int, extension, name: string, segments: int) {
	path := fmt.tprintf("%s/tri-export-%s-%d%s", test_temp_path(t), name, segments, extension)
	defer os.remove(path)
	saved := meshio.save_mesh(path, m)
	testing.expectf(t, saved, "%s sides %d: save%s succeeds", name, segments, extension)
	if !saved do return
	back, ok, message := meshio.load_mesh(path)
	if !ok {
		testing.expectf(t, false, "%s sides %d: load%s succeeds: %s", name, segments, extension, message)
		return
	}
	defer scene.mesh_destroy(&back)
	mesh_tris := tri_export_mesh_triangle_count(back)
	face_tris := tri_export_face_triangle_count(back)
	testing.expectf(t, mesh_tris == want, "%s sides %d: %s round trip has %d triangles, want %d", name, segments, extension, mesh_tris, want)
	testing.expectf(t, face_tris == want, "%s sides %d: %s round trip face sum is %d, want %d", name, segments, extension, face_tris, want)
}

@(private = "file")
tri_export_check_shape :: proc(t: ^testing.T, name: string, shape: scene.Shape, segments: int) {
	detail := scene.Shape_Detail{segments = segments}
	want := scene.shape_triangle_count_detail(shape, detail)
	m, ok := scene.mesh_from_shape(shape, detail)
	testing.expectf(t, ok, "%s sides %d: mesh_from_shape succeeds", name, segments)
	if !ok do return
	defer scene.mesh_destroy(&m)

	mesh_tris := tri_export_mesh_triangle_count(m)
	face_tris := tri_export_face_triangle_count(m)
	testing.expectf(t, mesh_tris == want, "%s sides %d: mesh has %d triangles, want %d", name, segments, mesh_tris, want)
	testing.expectf(t, face_tris == want, "%s sides %d: mesh faces sum to %d triangles, want %d", name, segments, face_tris, want)
	testing.expectf(t, len(m.faces) > 0, "%s sides %d: mesh has faces", name, segments)

	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{})
	id := scene.add_node(&s, name, shape, {}, mat)
	h: scene.History
	defer scene.history_destroy(&h)
	_ = scene.set_shape_segments(&s, &h, id, segments)
	title := scene.node_triangle_count(&s, id)
	runtime := raster.shape_triangles(&s, scene.find_node(&s, id))
	testing.expectf(t, title == want, "%s sides %d: title bar says %d triangles, want %d", name, segments, title, want)
	testing.expectf(t, runtime == want, "%s sides %d: working view says %d triangles, want %d", name, segments, runtime, want)

	tri_export_check_roundtrip(t, m, want, ".obj", name, segments)
	tri_export_check_roundtrip(t, m, want, ".gltf", name, segments)
}

@(test)
tri_export_sides_tooltip_explains_raytracer :: proc(t: ^testing.T) {
	testing.expect(t, strings.contains(app.SHAPE_SIDES_TIP, "raytracer"), "the Sides tooltip names the raytracer")
	testing.expect(t, strings.contains(app.SHAPE_SIDES_TIP, "true round shapes"), "the Sides tooltip says the raytraced shape stays round")
}

@(test)
tri_export_mesh_matches_title_and_roundtrips_obj_gltf :: proc(t: ^testing.T) {
	cases := [4]Tri_Export_Shape{
		{"Sphere", scene.Shape(scene.Sphere{radius = 1})},
		{"Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 1})},
		{"Cone", scene.Shape(scene.Cone{radius = 1, height = 1})},
		{"Torus", scene.Shape(scene.Torus{major = 1, minor = 1})},
	}
	for c in cases {
		for segments in ([5]int{3, 5, 8, 12, 24}) {
			tri_export_check_shape(t, c.name, c.shape, segments)
		}
	}
}

@(private = "file")
tri_export_brush_scene :: proc(s: ^scene.Scene, segments: int) -> [3]scene.Node_ID {
	mat := scene.add_material(s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	h: scene.History
	defer scene.history_destroy(&h)
	ids := [3]scene.Node_ID{
		scene.add_node(s, "Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {-3, 0, 0}, mat),
		scene.add_node(s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 2}), {0, 0, 0}, mat),
		scene.add_node(s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {3, 0, 0}, mat),
	}
	if segments != 0 {
		for id in ids do _ = scene.set_shape_segments(s, &h, id, segments)
	}
	return ids
}

@(private = "file")
tri_export_check_brush_faces :: proc(t: ^testing.T, label: string, segments: int, expected: [3]int) {
	s: scene.Scene
	defer scene.destroy(&s)
	_ = tri_export_brush_scene(&s, segments)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	if len(lvl.solids) != 3 {
		testing.expectf(t, false, "%s: %d solids, want 3 (cylinder, cone, sphere)", label, len(lvl.solids))
		return
	}
	for id, i in ([3]string{"cylinder", "cone", "sphere"}) {
		testing.expectf(t, lvl.solids[i].face_count == expected[i], "%s: %s solid has %d faces, want %d", label, id, lvl.solids[i].face_count, expected[i])
	}
}

@(test)
tri_export_level_brushes_honor_sides :: proc(t: ^testing.T) {
	// Eight sides: a cylinder is 8 side faces plus 2 caps, a cone 8 sides plus 1 cap,
	// and the sphere uses 8 around by its 5 rings.
	sphere8_seg, sphere8_rings := scene.shape_detail_counts(scene.Shape(scene.Sphere{radius = 1}), 8)
	testing.expectf(t, sphere8_seg == 8 && sphere8_rings == 5, "sphere at 8 sides has 8 around and 5 rings, got %d x %d", sphere8_seg, sphere8_rings)
	tri_export_check_brush_faces(t, "sides 8", 8, {8 + 2, 8 + 1, 2 + sphere8_seg * (sphere8_rings - 1)})

	// Default detail exports the same faceted brushes main did: 16 sides for cylinder (18 faces)
	// and cone (17 faces), and the legacy 12 x 6 sphere brush.
	testing.expect_value(t, levels.SPHERE_AROUND, 12)
	testing.expect_value(t, levels.SPHERE_RINGS, 6)
	testing.expect_value(t, levels.SPHERE_FACE_COUNT, 62)
	testing.expect_value(t, levels.SPHERE_FACE_COUNT, 2 + levels.SPHERE_AROUND * (levels.SPHERE_RINGS - 1))
	tri_export_check_brush_faces(t, "default sides", 0, {18, 17, levels.SPHERE_FACE_COUNT})
}

@(test)
tri_export_make_editable_keeps_triangles :: proc(t: ^testing.T) {
	cases := [4]Tri_Export_Shape{
		{"Sphere", scene.Shape(scene.Sphere{radius = 1})},
		{"Cylinder", scene.Shape(scene.Cylinder{radius = 1, height = 1})},
		{"Cone", scene.Shape(scene.Cone{radius = 1, height = 1})},
		{"Torus", scene.Shape(scene.Torus{major = 1, minor = 1})},
	}
	for c in cases {
		s: scene.Scene
		defer scene.destroy(&s)
		h: scene.History
		defer scene.history_destroy(&h)
		mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
		id := scene.add_node(&s, c.name, c.shape, {}, mat)
		_ = scene.set_shape_segments(&s, &h, id, 8)
		want := scene.shape_triangle_count_detail(c.shape, scene.Shape_Detail{segments = 8})
		before := scene.node_triangle_count(&s, id)
		testing.expectf(t, before == want, "%s sides 8: title count before conversion is %d, want %d", c.name, before, want)
		at_before := h.at
		ok := app.make_editable(&s, &h, id)
		testing.expectf(t, ok, "%s sides 8: make_editable succeeds", c.name)
		if !ok do continue
		shape_after, is_shape := scene.find_node(&s, id).kind.(scene.Shape)
		ref, is_mesh := shape_after.(scene.Mesh_Ref)
		testing.expectf(t, is_shape && is_mesh, "%s sides 8: node becomes a mesh", c.name)
		if is_shape && is_mesh {
			testing.expectf(t, scene.find_mesh(&s, ref.mesh) != nil, "%s sides 8: mesh exists", c.name)
			after := scene.node_triangle_count(&s, id)
			testing.expectf(t, after == before, "%s sides 8: after conversion count is %d, want %d", c.name, after, before)
			testing.expectf(t, raster.shape_triangles(&s, scene.find_node(&s, id)) == before, "%s sides 8: working view keeps %d triangles", c.name, before)
			testing.expectf(t, h.at == at_before + 1, "%s sides 8: conversion is one undo step", c.name)
		}
	}
}
