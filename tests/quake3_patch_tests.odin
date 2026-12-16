// SPDX-License-Identifier: GPL-2.0-or-later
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
import "src:scene"

@(private)
q3p_curve_scene :: proc(s: ^scene.Scene) {
	floor := scene.add_material(s, scene.Material{color = {0.45, 0.5, 0.35}, roughness = 1})
	sphere := scene.add_material(s, scene.Material{color = {0.85, 0.3, 0.25}, roughness = 0.7})
	cylinder := scene.add_material(s, scene.Material{color = {0.9, 0.75, 0.2}, roughness = 0.7})
	cone := scene.add_material(s, scene.Material{color = {0.3, 0.55, 0.9}, roughness = 0.7})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {12, 1, 12}}), {0, -0.5, 0}, floor)
	scene.add_node(s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {-3, 1, 0}, sphere)
	scene.add_node(s, "Cylinder", scene.Shape(scene.Cylinder{radius = 0.7, height = 2}), {0, 1, 0}, cylinder)
	scene.add_node(s, "Cone", scene.Shape(scene.Cone{radius = 0.8, height = 2}), {3, 1, 0}, cone)
	start := scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 5}, floor)
	scene.find_node(s, start).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.35, distance = 9, fov_y = math.to_radians_f32(45)}
	s.sky.top = {0.3, 0.5, 0.9}
	append(&s.lights, scene.Light{dir = {0.45, 0.7, 0.5}, color = {1, 0.96, 0.88}})
}

@(test)
quake3_patch_text_in_map :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	q3p_curve_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.curves) == 3, "three curve primitives described, got %d", len(lvl.curves))
	if len(lvl.curves) == 3 {
		testing.expect(t, lvl.curves[0].kind == .Sphere && lvl.curves[0].solid >= 0 && lvl.curves[0].solid < len(lvl.solids), "sphere curve records its brush solid")
		testing.expect(t, lvl.curves[1].kind == .Cylinder && lvl.curves[1].solid >= 0, "cylinder records its brush solid")
		testing.expect(t, lvl.curves[2].kind == .Cone && lvl.curves[2].solid >= 0, "cone records its brush solid")
	}

	res := quake3.build_map(&lvl)
	defer delete(res.text)
	testing.expectf(t, res.patches == 6 && res.clip_brushes == 3, "six patches and three clip brushes, got %d / %d", res.patches, res.clip_brushes)
	testing.expectf(t, res.seal_brushes == 6 && res.brushes == 1 + 3 + 6, "floor, three clips and six seal brushes, got %d", res.brushes)
	patch_count := strings.count(res.text, "patchDef2")
	testing.expectf(t, patch_count == 6, "map text has six patchDef2 blocks, got %d", patch_count)
	testing.expect(t, strings.contains(res.text, "( 17 9 0 0 0 )"), "sphere patch is a 17x9 control grid")
	testing.expect(t, strings.contains(res.text, "( 17 3 0 0 0 )"), "cylinder and cone sides are 17x3 grids")
	testing.expect(t, strings.contains(res.text, "( 5 5 0 0 0 )"), "cylinder/cone caps are 5x5 grids")
	testing.expect(t, strings.contains(res.text, "odinray/mat1") && strings.contains(res.text, "odinray/mat2") && strings.contains(res.text, "odinray/mat3"), "patch blocks use the material texture tokens")
	clip_count := strings.count(res.text, "odinray/clip")
	testing.expectf(t, clip_count >= 18, "three clip brushes write their faces, got %d", clip_count)

	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	testing.expect(t, strings.contains(shader, "textures/odinray/clip") && strings.contains(shader, "surfaceparm playerclip"), "clip shader is self-contained")

	// Quake and Quake II keep cylinder and cone brushes and have no patches.
	q1 := quake.build_map(&lvl, "floor.wad")
	defer delete(q1.text)
	testing.expect(t, !strings.contains(q1.text, "patchDef2"), "Quake 1 keeps brushes, no patches")
	testing.expectf(t, q1.brushes == len(lvl.solids) + 6, "Quake 1 keeps every curve brush, got %d", q1.brushes)
	q2 := quake2.build_map(&lvl)
	defer delete(q2.text)
	testing.expect(t, !strings.contains(q2.text, "patchDef2"), "Quake II keeps brushes, no patches")
	testing.expectf(t, q2.brushes == len(lvl.solids) + 6, "Quake II keeps every curve brush, got %d", q2.brushes)
}

@(test)
quake3_compile_sphere_skips_without_tools :: proc(t: ^testing.T) {
	q3map2 := quake.find_q3map2_bin()
	if q3map2 == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	floor := scene.add_material(&s, scene.Material{color = {0.45, 0.5, 0.35}, roughness = 1})
	ball := scene.add_material(&s, scene.Material{color = {0.85, 0.3, 0.25}, roughness = 0.7})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, floor)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, ball)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 3}, floor)
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-q3-patch-sphere"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
	testing.expectf(t, ok, "sphere level exports with patches: %s", msg)
	testing.expect(t, !strings.contains(msg, "sphere") && !strings.contains(msg, "skipped"), "sphere is no longer reported skipped: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) >= 144, "compiled BSP has content")
	if rerr != nil || len(data) < 144 do return
	version, lumps, hok := quake3.read_bsp_header(data)
	testing.expectf(t, hok && version == quake3.BSP_VERSION, "sphere BSP is IBSP 46, got %d", version)
	if !hok do return
	so, sl := lumps[13].offset, lumps[13].length
	found_patch := false
	if so >= 0 && sl >= 104 && so + sl <= len(data) {
		for at := 0; at + 104 <= sl; at += 104 {
			b := data[so + at : so + at + 104]
			typ := int(i32(quake.read_le32(b, 8)))
			pw := int(i32(quake.read_le32(b, 96)))
			ph := int(i32(quake.read_le32(b, 100)))
			if typ == 2 && pw == 17 && ph == 9 do found_patch = true
		}
	}
	testing.expect(t, found_patch, "BSP surface lump contains the 17x9 sphere patch")

	imp, iok, imsg := quake3.load_bsp_level(out_bsp, root)
	testing.expectf(t, iok, "sphere BSP imports: %s", imsg)
	if imsg != "" do delete(imsg)
	if !iok do return
	defer levels.destroy_imported_level(&imp)
	testing.expectf(t, len(imp.models) == 1 && len(imp.models[0].faces) > 0, "sphere level geometry imported")
	if len(imp.models) == 1 {
		near_sphere := false
		for p in imp.models[0].positions {
			d := maths_vec_dist(p, {0, 1, 0})
			if abs(d - 1) < 0.05 do near_sphere = true
		}
		testing.expect(t, near_sphere, "imported triangles lie on the sphere surface")
	}
}

@(private)
maths_vec_dist :: proc(a, b: scene.Vec3) -> f32 {
	return math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z))
}

@(test)
quake3_patch_round_trip_import :: proc(t: ^testing.T) {
	q3map2 := quake.find_q3map2_bin()
	if q3map2 == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	q3p_curve_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-q3-patch-roundtrip"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
	testing.expectf(t, ok, "curve level exports: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return

	imp, iok, imsg := quake3.load_bsp_level(out_bsp, root)
	testing.expectf(t, iok, "curve level imports: %s", imsg)
	if imsg != "" do delete(imsg)
	if !iok do return
	defer levels.destroy_imported_level(&imp)
	testing.expectf(t, len(imp.models) == 1, "one imported world model, got %d", len(imp.models))
	if len(imp.models) != 1 do return
	model := &imp.models[0]
	// Gather vertices by texture name from the imported faces.
	groups: [4][dynamic]scene.Vec3
	defer for g in groups do delete(g)
	for face in model.faces {
		if face.texture < 0 || face.texture >= len(imp.textures) do continue
		name := imp.textures[face.texture].name
		gi := -1
		if strings.contains(name, "mat0") do gi = 0
		if strings.contains(name, "mat1") do gi = 1
		if strings.contains(name, "mat2") do gi = 2
		if strings.contains(name, "mat3") do gi = 3
		if gi < 0 do continue
		for k in 0 ..< int(face.count) {
			c := model.corners[int(face.first) + k]
			if int(c.vertex) < len(model.positions) do append(&groups[gi], model.positions[c.vertex])
		}
	}
	testing.expect(t, len(groups[1]) > 0 && len(groups[2]) > 0 && len(groups[3]) > 0, "sphere, cylinder and cone textures all returned")
	if len(groups[1]) > 0 {
		max_err := f32(0)
		for p in groups[1] do max_err = max(max_err, abs(maths_vec_dist(p, {-3, 1, 0}) - 1))
		testing.expectf(t, max_err < 0.06, "sphere patch round-trips round (max radius error %.4f)", max_err)
	}
	if len(groups[2]) > 0 {
		min_y, max_y, max_r := f32(1e9), f32(-1e9), f32(0)
		for p in groups[2] {
			min_y = min(min_y, p.y)
			max_y = max(max_y, p.y)
			max_r = max(max_r, math.sqrt(p.x * p.x + p.z * p.z))
		}
		testing.expectf(t, min_y > -0.05 && max_y < 2.05, "cylinder height spans 0..2, got %.3f..%.3f", min_y, max_y)
		testing.expectf(t, max_r > 0.65 && max_r < 0.76, "cylinder radius is round, got %.3f", max_r)
	}
	if len(groups[3]) > 0 {
		min_y, max_y, max_r := f32(1e9), f32(-1e9), f32(0)
		for p in groups[3] {
			min_y = min(min_y, p.y)
			max_y = max(max_y, p.y)
			dx := p.x - 3
			max_r = max(max_r, math.sqrt(dx * dx + p.z * p.z))
		}
		testing.expectf(t, min_y > -0.05 && max_y < 2.05, "cone height spans 0..2, got %.3f..%.3f", min_y, max_y)
		testing.expectf(t, max_r > 0.72 && max_r < 0.86, "cone base radius is round, got %.3f", max_r)
	}
	// The imported mesh includes more than the planar floor/seal: the curve patches tessellated.
	testing.expectf(t, len(model.faces) > 60, "patches add many triangles to the import, got %d faces", len(model.faces))
}

@(test)
quake3_small_curves_get_no_clip_brush :: proc(t: ^testing.T) {
	xf := scene.Transform{rotation = 1, scale = {1, 1, 1}}
	_, small := quake3.make_curve_clip_brush(levels.Curve{kind = .Sphere, transform = xf, radius = 0.12, solid = -1})
	testing.expect(t, !small, "a lamp-sized sphere keeps only its patch")
	brush, big := quake3.make_curve_clip_brush(levels.Curve{kind = .Sphere, transform = xf, radius = 1, solid = -1})
	testing.expect(t, big && brush.face_count == 6, "a sphere you can stand on gets a six-sided clip brush")
}
