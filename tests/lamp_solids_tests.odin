// SPDX-License-Identifier: GPL-2.0-or-later
// Glowing solid lamps keep their brushes with the light outside, and curved patch UVs repeat
// pattern tiles at the same world size as brush faces.
package tests

import "core:math"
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
lamp_solids_inside :: proc(sol: levels.Solid, p: scene.Vec3) -> bool {
	for i in 0 ..< sol.face_count {
		f := sol.faces[i]
		if maths.dot(p - f.point, f.normal) >= 1e-4 do return false
	}
	return sol.face_count > 0
}

@(private)
lamp_solids_inside_any :: proc(l: ^levels.Level, p: scene.Vec3, skip := -1) -> bool {
	for sol, si in l.solids {
		if si == skip do continue
		if lamp_solids_inside(sol, p) do return true
	}
	return false
}

@(test)
glowing_solids_keep_brushes_and_move_lights_outside :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	lamp := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1, emission = {2, 1.5, 0.8}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, mat)
	scene.add_node(&s, "Ceiling", scene.Shape(scene.Box{size = {8, 0.4, 8}}), {0, 4.2, 0}, mat)
	scene.add_node(&s, "Lamp Box", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {0, 3.7, 0}, lamp)
	scene.add_node(&s, "Lamp Cyl", scene.Shape(scene.Cylinder{radius = 0.4, height = 1.2}), {2, 0.6, 0}, lamp)
	scene.add_node(&s, "Lamp Cone", scene.Shape(scene.Cone{radius = 0.4, height = 1.2}), {-2, 0.6, 0}, lamp)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 3}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 5 && len(lvl.curves) == 2, "floor, ceiling and three lamp brushes: %d solids", len(lvl.solids))
	testing.expectf(t, len(lvl.lights) == 3, "one light per glowing solid, got %d", len(lvl.lights))
	if len(lvl.lights) != 3 || len(lvl.solids) != 5 do return

	// The ceiling box lamp's light sits just below its bottom face.
	testing.expectf(t, abs(lvl.lights[0].position.y - 3.4) < 0.01 && abs(lvl.lights[0].position.x) < 1e-3, "ceiling box lamp light is just below the box: %v", lvl.lights[0].position)
	testing.expectf(t, !lamp_solids_inside_any(&lvl, lvl.lights[0].position, 2), "box lamp light is not inside itself")

	// The floor cylinder lamp's light is outside its side at radius + outset, not in the floor.
	cyl_p := lvl.lights[1].position
	cyl_center := scene.Vec3{2, 0.6, 0}
	cyl_radial := math.hypot(cyl_p.x - cyl_center.x, cyl_p.z - cyl_center.z)
	testing.expectf(t, cyl_radial > 0.44 && cyl_radial < 0.6, "cylinder lamp light sits just outside its side, radial %.3f", cyl_radial)
	testing.expectf(t, !lamp_solids_inside_any(&lvl, cyl_p, 3) && !lamp_solids_inside_any(&lvl, cyl_p), "cylinder lamp light is in open air")

	// The floor cone keeps its brush and its light is outside both the cone and the floor.
	cone_p := lvl.lights[2].position
	testing.expectf(t, cone_p != scene.Vec3{-2, 0.6, 0}, "cone lamp light moved off the centre")
	testing.expectf(t, !lamp_solids_inside_any(&lvl, cone_p), "cone lamp light is in open air")
}

@(test)
glowing_box_lamp_room_compiles_with_lighting :: proc(t: ^testing.T) {
	qbsp := quake.find_tool_bin("qbsp")
	vis := quake.find_tool_bin("vis")
	light := quake.find_tool_bin("light")
	if qbsp == "" || vis == "" || light == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.52, 0.5}, roughness = 1})
	lamp := scene.add_material(&s, scene.Material{color = {1, 0.9, 0.7}, roughness = 0.5, emission = {2, 1.5, 0.8}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 0.25, 8}}), {0, -0.125, 0}, mat)
	scene.add_node(&s, "Ceiling", scene.Shape(scene.Box{size = {8, 0.25, 8}}), {0, 4.125, 0}, mat)
	scene.add_node(&s, "Wall -X", scene.Shape(scene.Box{size = {0.25, 4, 8}}), {-4.125, 2, 0}, mat)
	scene.add_node(&s, "Wall +X", scene.Shape(scene.Box{size = {0.25, 4, 8}}), {4.125, 2, 0}, mat)
	scene.add_node(&s, "Wall -Z", scene.Shape(scene.Box{size = {8, 4, 0.25}}), {0, 2, -4.125}, mat)
	scene.add_node(&s, "Wall +Z", scene.Shape(scene.Box{size = {8, 4, 0.25}}), {0, 2, 4.125}, mat)
	scene.add_node(&s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {0, 3.7, 0}, lamp)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.lights) == 1 && lvl.lights[0].position.y < 3.5, "ceiling box lamp light is below the box: %v", lvl.lights[0].position)

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-lamp-solids"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	q1_path := strings.concatenate({root, "/q1.bsp"}, context.temp_allocator)
	ok1, msg1 := quake.export_level(&lvl, q1_path, "")
	testing.expectf(t, ok1, "Quake room with glowing box compiles: %s", msg1)
	if msg1 != "" do delete(msg1)
	if ok1 {
		data, derr := os.read_entire_file(q1_path, context.temp_allocator)
		testing.expect(t, derr == nil, "Quake BSP exists")
		if derr == nil {
			version, lumps, hok := quake.read_bsp_header(data)
			testing.expectf(t, hok && version == quake.BSP_VERSION, "Quake BSP is version 29, got %d", version)
			if hok do testing.expectf(t, lumps[8].length > 0, "Quake lighting lump is not empty: %d bytes", lumps[8].length)
		}
	}
	q2_path := strings.concatenate({root, "/q2.bsp"}, context.temp_allocator)
	ok2, msg2 := quake2.export_level(&lvl, q2_path, "")
	testing.expectf(t, ok2, "Quake II room with glowing box compiles: %s", msg2)
	if msg2 != "" do delete(msg2)
	if ok2 {
		data, derr := os.read_entire_file(q2_path, context.temp_allocator)
		testing.expect(t, derr == nil, "Quake II BSP exists")
		if derr == nil {
			version, lumps, hok := quake2.read_bsp_header(data)
			testing.expectf(t, hok && version == quake2.BSP_VERSION, "Quake II BSP is version 38, got %d", version)
			if hok do testing.expectf(t, lumps[7].length > 0, "Quake II lighting lump is not empty: %d bytes", lumps[7].length)
		}
	}
}

@(private)
lamp_solids_uv_span :: proc(grid: ^quake3.Patch_Grid) -> (u_span, v_span: f32) {
	min_u, max_u, min_v, max_v := f32(1e9), f32(-1e9), f32(1e9), f32(-1e9)
	for p in grid.points {
		min_u = min(min_u, p.uv[0])
		max_u = max(max_u, p.uv[0])
		min_v = min(min_v, p.uv[1])
		max_v = max(max_v, p.uv[1])
	}
	return max_u - min_u, max_v - min_v
}

@(test)
q3_patch_uvs_use_world_size_and_pattern_scale :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{
		color = {0.8, 0.8, 0.8},
		pattern = scene.Pattern{kind = .Checker, color_b = {0.1, 0.1, 0.1}, scale = 1},
	})
	scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, mat)
	scene.add_node(&s, "Cylinder", scene.Shape(scene.Cylinder{radius = 0.7, height = 2}), {-3, 1, 0}, mat)
	scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 0.8, height = 2}), {3, 1, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.curves) == 3, "three curves described, got %d", len(lvl.curves))
	if len(lvl.curves) != 3 do return
	S := levels.material_texture_scale(lvl.materials[0])
	testing.expectf(t, abs(S - 1) < 1e-4, "checker pattern scale is 1, got %.3f", S)

	sphere := lvl.curves[0]
	grids, ok := quake3.build_curve_grids(sphere, S)
	testing.expect(t, ok && len(grids) == 1, "sphere has one patch grid")
	if ok && len(grids) == 1 {
		us, vs := lamp_solids_uv_span(&grids[0])
		testing.expectf(t, abs(us - math.PI) < 0.02 && abs(vs - math.PI / 2) < 0.02, "sphere UVs span circumference/tile: %.3f x %.3f", us, vs)
		// A double material scale halves the repeats; a doubled node scale doubles them.
		grids2, ok2 := quake3.build_curve_grids(sphere, 2)
		if ok2 && len(grids2) == 1 {
			us2, vs2 := lamp_solids_uv_span(&grids2[0])
			testing.expectf(t, abs(us2 - us / 2) < 0.01 && abs(vs2 - vs / 2) < 0.01, "pattern scale 2 halves patch UVs: %.3f x %.3f", us2, vs2)
		}
		if ok2 do quake3.destroy_curve_grids(&grids2)
		scaled := sphere
		scaled.transform.scale = {2, 2, 2}
		grids3, ok3 := quake3.build_curve_grids(scaled, S)
		if ok3 && len(grids3) == 1 {
			us3, vs3 := lamp_solids_uv_span(&grids3[0])
			testing.expectf(t, abs(us3 - us * 2) < 0.03 && abs(vs3 - vs * 2) < 0.03, "scaled sphere doubles patch UVs: %.3f x %.3f", us3, vs3)
		}
		if ok3 do quake3.destroy_curve_grids(&grids3)
	}
	quake3.destroy_curve_grids(&grids)

	cyl := lvl.curves[1]
	cgrids, cok := quake3.build_curve_grids(cyl, S)
	testing.expect(t, cok && len(cgrids) == 3, "cylinder has side and two caps")
	if cok && len(cgrids) == 3 {
		us, vs := lamp_solids_uv_span(&cgrids[0])
		testing.expectf(t, abs(us - math.PI * 0.7) < 0.02 && abs(vs - 1) < 0.02, "cylinder side UVs use circumference and height: %.3f x %.3f", us, vs)
		for k in 1 ..< 3 {
			cu, cv := lamp_solids_uv_span(&cgrids[k])
			testing.expectf(t, abs(cu - 0.7) < 0.02 && abs(cv - 0.7) < 0.02, "cylinder cap UVs use radius: %.3f x %.3f", cu, cv)
		}
	}
	quake3.destroy_curve_grids(&cgrids)

	cone := lvl.curves[2]
	kogrids, kok := quake3.build_curve_grids(cone, S)
	testing.expect(t, kok && len(kogrids) == 2, "cone has side and base cap")
	if kok && len(kogrids) == 2 {
		k := kogrids[0]
		us, vs := lamp_solids_uv_span(&k)
		slant_span := math.sqrt(f32(0.8 * 0.8 + 2 * 2)) / 2
		testing.expectf(t, abs(us - math.PI * 0.8) < 0.02 && abs(vs - slant_span) < 0.02, "cone side UVs use base circumference and slant: %.3f x %.3f", us, vs)
		au := f32(0)
		for c in 0 ..< k.width {
			p := k.points[2 * k.width + c]
			au = max(au, abs(p.uv[0] - 0.5))
		}
		testing.expectf(t, au < 0.01, "cone apex row UVs meet at the centre, got %.3f", au)
		cu, cv := lamp_solids_uv_span(&kogrids[1])
		testing.expectf(t, abs(cu - 0.8) < 0.02 && abs(cv - 0.8) < 0.02, "cone base cap UVs use radius: %.3f x %.3f", cu, cv)
	}
	quake3.destroy_curve_grids(&kogrids)
}

@(test)
q3_patch_pattern_uvs_survive_q3map2 :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	floor_mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	pat := scene.add_material(&s, scene.Material{
		color = {0.9, 0.9, 0.9},
		pattern = scene.Pattern{kind = .Checker, color_b = {0.1, 0.1, 0.1}, scale = 2},
	})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, floor_mat)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, pat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 3}, floor_mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-q3-patch-uv"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
	testing.expectf(t, ok, "patterned sphere Q3 level compiles: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, derr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, derr == nil, "Q3 BSP exists")
	if derr != nil do return
	version, lumps, hok := quake3.read_bsp_header(data)
	testing.expectf(t, hok && version == quake3.BSP_VERSION, "Q3 BSP is version 46, got %d", version)
	if !hok do return
	so, sl := lumps[13].offset, lumps[13].length
	vo, vl := lumps[10].offset, lumps[10].length
	found := false
	for at := 0; at + 104 <= sl; at += 104 {
		b := data[so + at : so + at + 104]
		if i32(quake.read_le32(b, 8)) != 2 do continue
		pw := int(i32(quake.read_le32(b, 96)))
		ph := int(i32(quake.read_le32(b, 100)))
		if pw != 17 || ph != 9 do continue
		fv := int(i32(quake.read_le32(b, 12)))
		nv := int(i32(quake.read_le32(b, 16)))
		if fv < 0 || nv != pw * ph || fv + nv > vl / 44 do continue
		min_u, max_u, min_v, max_v := f32(1e9), f32(-1e9), f32(1e9), f32(-1e9)
		for k in 0 ..< nv {
			base := vo + (fv + k) * 44
			u := quake.read_f32(data, base + 12)
			v := quake.read_f32(data, base + 16)
			min_u = min(min_u, u)
			max_u = max(max_u, u)
			min_v = min(min_v, v)
			max_v = max(max_v, v)
		}
		// Sphere radius 1 with pattern scale 2: u spans pi/2, v spans pi/4 tiles.
		testing.expectf(t, abs((max_u - min_u) - math.PI / 2) < 0.02 && abs((max_v - min_v) - math.PI / 4) < 0.02, "compiled patch st spans pi/2 x pi/4: %.3f x %.3f", max_u - min_u, max_v - min_v)
		found = true
		break
	}
	testing.expect(t, found, "compiled Q3 BSP has the patterned 17x9 sphere patch")
}

@(test)
glowing_box_on_plane_keeps_light_out_of_slab :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	lamp := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1, emission = {2, 1.5, 0.8}})
	scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	scene.add_node(&s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {0, 0.2, 0}, lamp)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 2 && len(lvl.lights) == 1, "box brush, floor slab and one light: %d solids", len(lvl.solids))
	if len(lvl.lights) != 1 do return
	testing.expectf(t, !lamp_solids_inside_any(&lvl, lvl.lights[0].position), "lamp light is not inside the box or floor slab: %v", lvl.lights[0].position)
}
