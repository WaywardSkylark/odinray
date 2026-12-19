// SPDX-License-Identifier: GPL-2.0-or-later
// Quake and Quake II sphere brushes: convex faceted solids for formats without patches;
// Quake III/OpenArena keep their curved patches through the shared solid hook.
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
sphere_brush_parse_face_count :: proc(text: string, material: string) -> int {
	n := 0
	for line in strings.split_lines(text, context.temp_allocator) {
		tr := strings.trim_space(line)
		if !strings.has_prefix(tr, "(") do continue
		face, ok := quake.read_map_face(tr)
		if !ok do continue
		if strings.has_suffix(face.texture, material) do n += 1
	}
	return n
}

@(test)
sphere_brush_is_outward_convex_and_within_radius :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.4, 0.2}, roughness = 1})
	R :: f32(1)
	id := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = R}), {3, 1, -2}, mat)
	center := scene.Vec3{3, 1, -2}
	scene.find_node(&s, id).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(35))
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 1 && lvl.solids[0].face_count == levels.SPHERE_FACE_COUNT, "one faceted sphere solid with %d faces, got %d", levels.SPHERE_FACE_COUNT, len(lvl.solids))
	testing.expectf(t, lvl.skipped.spheres == 0 && lvl.skipped_message == "", "sphere no longer skipped: %s", lvl.skipped_message)
	if len(lvl.solids) != 1 do return
	sol := lvl.solids[0]
	planes: [levels.SPHERE_FACE_COUNT]struct { n: scene.Vec3, d: f32 }
	testing.expectf(t, sol.face_count == levels.SPHERE_FACE_COUNT, "expected %d around x %d rings of sphere faces", levels.SPHERE_AROUND, levels.SPHERE_RINGS)
	for f, i in sol.faces[:sol.face_count] {
		testing.expectf(t, abs(maths.length(f.normal) - 1) < 1e-4, "sphere face %d has a unit normal", i)
		testing.expectf(t, maths.dot(f.normal, f.point - center) > 0, "sphere face %d points outward", i)
		testing.expectf(t, maths.dot(f.normal, f.point - center) <= R + 1e-3, "sphere face %d plane is within the radius", i)
		planes[i] = {f.normal, maths.dot(f.normal, f.point)}
	}
	vertices: [dynamic]scene.Vec3
	defer delete(vertices)
	for i in 0 ..< sol.face_count {
		for j in i + 1 ..< sol.face_count {
			for k in j + 1 ..< sol.face_count {
				n1, n2, n3 := planes[i].n, planes[j].n, planes[k].n
				det := maths.dot(n1, maths.cross(n2, n3))
				if abs(det) < 1e-5 do continue
				v := (maths.cross(n2, n3) * planes[i].d + maths.cross(n3, n1) * planes[j].d + maths.cross(n1, n2) * planes[k].d) / det
				inside := true
				for pl in planes {
					if maths.dot(pl.n, v) - pl.d > 1e-3 {
						inside = false
						break
					}
				}
				if !inside do continue
				dup := false
				for u in vertices {
					if maths.length(u - v) < 1e-4 {
						dup = true
						break
					}
				}
				if !dup do append(&vertices, v)
			}
		}
	}
	testing.expectf(t, len(vertices) == levels.SPHERE_AROUND * levels.SPHERE_RINGS, "inscribed sphere has %d vertices, got %d", levels.SPHERE_AROUND * levels.SPHERE_RINGS, len(vertices))
	for v in vertices {
		r := maths.length(v - center)
		testing.expectf(t, r <= R + 1e-3, "sphere vertex radius %.5f lies within %.2f", r, R)
		testing.expectf(t, r >= R - 1e-2, "sphere vertex radius %.5f stays on the sphere", r)
	}

	// The same sphere exports as a brush in Quake and Quake II, and stays a patch in Quake III.
	q1 := quake.build_map(&lvl, "sphere.wad")
	defer delete(q1.text)
	testing.expectf(t, q1.brushes == 1 + 6 && !strings.contains(q1.text, "patchDef2"), "Quake 1 writes one sphere brush plus seal: %d", q1.brushes)
	q2 := quake2.build_map(&lvl)
	defer delete(q2.text)
	testing.expectf(t, q2.brushes == 1 + 6 && !strings.contains(q2.text, "patchDef2"), "Quake II writes one sphere brush plus seal: %d", q2.brushes)
	q3 := quake3.build_map(&lvl)
	defer delete(q3.text)
	testing.expectf(t, q3.patches == 1 && strings.contains(q3.text, "patchDef2"), "Quake III keeps the sphere as a patch")
	testing.expectf(t, sphere_brush_parse_face_count(q3.text, "mat0") == 0, "Quake III does not also write the sphere as a brush")
}

@(test)
sphere_brush_compiles_for_quake_and_quake2 :: proc(t: ^testing.T) {
	if quake.find_tools_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	floor_mat := scene.add_material(&s, scene.Material{color = {0.5, 0.52, 0.5}, roughness = 1})
	ball_mat := scene.add_material(&s, scene.Material{color = {0.85, 0.3, 0.25}, roughness = 0.7})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, floor_mat)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, ball_mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 3}, floor_mat)
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 2 && lvl.skipped.spheres == 0 && !strings.contains(lvl.skipped_message, "sphere"), "floor and sphere solids, no sphere skip")

	root := strings.concatenate({test_temp_path(t), "/odinray-sphere-brush"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)

	q1_path := strings.concatenate({root, "/q1.bsp"}, context.temp_allocator)
	q1_ok, q1_msg := quake.export_level(&lvl, q1_path, "")
	testing.expectf(t, q1_ok, "Quake 1 sphere level compiles: %s", q1_msg)
	testing.expect(t, !strings.contains(q1_msg, "sphere") && !strings.contains(q1_msg, "skipped"), "Quake 1 message has no sphere skip: %s", q1_msg)
	if q1_msg != "" do delete(q1_msg)
	if q1_ok {
		data, derr := os.read_entire_file(q1_path, context.temp_allocator)
		testing.expect(t, derr == nil, "Quake 1 BSP exists")
		if derr == nil {
			version, _, hok := quake.read_bsp_header(data)
			testing.expectf(t, hok && version == quake.BSP_VERSION, "Quake 1 BSP version 29, got %d", version)
		}
		map_data, merr := os.read_entire_file(strings.concatenate({root, "/q1.map"}, context.temp_allocator), context.temp_allocator)
		testing.expect(t, merr == nil && sphere_brush_parse_face_count(string(map_data), "mat1") == levels.SPHERE_FACE_COUNT, "Quake 1 map has the sphere brush")
	}

	q2_path := strings.concatenate({root, "/q2.bsp"}, context.temp_allocator)
	q2_ok, q2_msg := quake2.export_level(&lvl, q2_path, "")
	testing.expectf(t, q2_ok, "Quake II sphere level compiles: %s", q2_msg)
	testing.expect(t, !strings.contains(q2_msg, "sphere") && !strings.contains(q2_msg, "skipped"), "Quake II message has no sphere skip: %s", q2_msg)
	if q2_msg != "" do delete(q2_msg)
	if q2_ok {
		data, derr := os.read_entire_file(q2_path, context.temp_allocator)
		testing.expect(t, derr == nil, "Quake II BSP exists")
		if derr == nil {
			version, _, hok := quake2.read_bsp_header(data)
			testing.expectf(t, hok && version == quake2.BSP_VERSION, "Quake II BSP version 38, got %d", version)
		}
		map_data, merr := os.read_entire_file(strings.concatenate({root, "/q2.map"}, context.temp_allocator), context.temp_allocator)
		testing.expect(t, merr == nil && sphere_brush_parse_face_count(string(map_data), "mat1") == levels.SPHERE_FACE_COUNT, "Quake II map has the sphere brush")
	}
}

@(test)
sphere_brush_skips_glowing_lamp :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	lamp := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1, emission = {2, 1.44, 0.8}})
	scene.add_node(&s, "Lamp", scene.Shape(scene.Sphere{radius = 0.3}), {0, 3, 0}, lamp)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	// The light entity stands in for the lamp; a brush around it would black out a Quake level.
	testing.expect_value(t, len(lvl.solids), 0)
	testing.expect_value(t, len(lvl.lights), 1)
	testing.expect_value(t, len(lvl.curves), 1)
}
