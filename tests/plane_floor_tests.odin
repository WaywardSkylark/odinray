// SPDX-License-Identifier: GPL-2.0-or-later
// Scene planes become finite floor slab brushes in exported levels.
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
import "src:scenefile"

@(private)
Plane_Floor_Brush :: struct {
	faces:     [dynamic]quake.Map_Face_Read,
	has_patch: bool,
}

@(private)
plane_floor_brace_delta :: proc(line: string) -> int {
	n := 0
	for ch in line {
		if ch == '{' do n += 1
		if ch == '}' do n -= 1
	}
	return n
}

@(private)
plane_floor_parse_brushes :: proc(text: string) -> [dynamic]Plane_Floor_Brush {
	out: [dynamic]Plane_Floor_Brush
	depth := 0
	in_world := false
	in_prim := false
	cur: Plane_Floor_Brush
	for line in strings.split_lines(text, context.temp_allocator) {
		tr := strings.trim_space(line)
		if !in_world {
			if tr == "{" {
				in_world = true
				depth = 1
			}
			continue
		}
		if !in_prim && depth == 1 && tr == "{" {
			in_prim = true
			depth = 2
			cur = {}
			continue
		}
		if in_prim {
			if strings.contains(line, "patchDef2") do cur.has_patch = true
			if strings.has_prefix(tr, "(") {
				if face, ok := quake.read_map_face(tr); ok do append(&cur.faces, face)
			}
			depth += plane_floor_brace_delta(line)
			if depth == 1 {
				in_prim = false
				if len(cur.faces) > 0 || cur.has_patch do append(&out, cur)
				cur = {}
			}
			continue
		}
		depth += plane_floor_brace_delta(line)
		if depth == 0 do in_world = false
	}
	return out
}

@(private)
plane_floor_brushes_destroy :: proc(bs: ^[dynamic]Plane_Floor_Brush) {
	for &b in bs^ do delete(b.faces)
	delete(bs^)
	bs^ = {}
}

@(private)
plane_floor_find_material :: proc(bs: []Plane_Floor_Brush, material: string) -> (index: int, ok: bool) {
	for b, bi in bs {
		if len(b.faces) == 0 do continue
		all := true
		for f in b.faces {
			if !strings.has_suffix(f.texture, material) {
				all = false
				break
			}
		}
		if all do return bi, true
	}
	return -1, false
}

@(private)
plane_floor_face_normal :: proc(f: quake.Map_Face_Read) -> scene.Vec3 {
	return maths.normalize(maths.cross(f.p3 - f.p1, f.p2 - f.p1))
}

@(private)
plane_floor_check_convex :: proc(t: ^testing.T, faces: []quake.Map_Face_Read, tag: string) {
	testing.expectf(t, len(faces) == 6, "%s: slab has six faces, got %d", tag, len(faces))
	if len(faces) != 6 do return
	planes: [6]struct { n: scene.Vec3, d: f32 }
	for f, i in faces {
		n := plane_floor_face_normal(f)
		testing.expectf(t, abs(maths.length(n) - 1) < 1e-4, "%s: face %d is a unit plane", tag, i)
		planes[i] = {n, maths.dot(n, f.p1)}
	}
	vertices: [dynamic]scene.Vec3
	defer delete(vertices)
	for i in 0 ..< 6 {
		for j in i + 1 ..< 6 {
			for k in j + 1 ..< 6 {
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
					if maths.length(u - v) < 1e-3 {
						dup = true
						break
					}
				}
				if !dup do append(&vertices, v)
			}
		}
	}
	testing.expectf(t, len(vertices) == 8, "%s: convex six-plane slab has eight vertices, got %d", tag, len(vertices))
	if len(vertices) == 8 {
		for f, i in faces {
			n := planes[i].n
			d := planes[i].d
			count := 0
			for v in vertices do if abs(maths.dot(n, v) - d) < 1e-3 do count += 1
			testing.expectf(t, count == 4, "%s: face %d contains four vertices, got %d", tag, i, count)
		}
	}
}

@(test)
plane_floor_slab_under_box_in_each_game_map :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	box_mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	floor_mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 2, 0}, box_mat)
	scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, floor_mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, lvl.skipped.planes == 0 && len(lvl.solids) == 2, "plane becomes a solid without a skip: %d solids", len(lvl.solids))
	testing.expect(t, !strings.contains(lvl.skipped_message, "plane"), "skipped message does not name planes: %s", lvl.skipped_message)

	for game in 0 ..< 3 {
		res: quake.Map_Result
		tag: string
		switch game {
		case 0:
			res = quake.build_map(&lvl, "floor.wad")
			tag = "Quake"
		case 1:
			res = quake2.build_map(&lvl)
			tag = "Quake II"
		case 2:
			res = quake3.build_map(&lvl)
			tag = "Quake III"
		}
		testing.expectf(t, res.seal_brushes == 6 && res.brushes == 6 + 2, "%s: box, slab and seal brushes, got %d", tag, res.brushes)
		bs := plane_floor_parse_brushes(res.text)
		slab_i, slab_ok := plane_floor_find_material(bs[:], "mat1")
		box_i, box_ok := plane_floor_find_material(bs[:], "mat0")
		testing.expectf(t, slab_ok && box_ok && len(bs[slab_i].faces) == 6 && len(bs[box_i].faces) == 6, "%s: slab and box are six-face brushes", tag)
		if slab_ok && box_ok {
			slab := bs[slab_i].faces[:]
			box := bs[box_i].faces[:]
			top_z, bottom_z, side_extent: f32 = -1e9, 1e9, 0
			for f in slab {
				n := plane_floor_face_normal(f)
				top_z = max(top_z, f.p1.z)
				bottom_z = min(bottom_z, f.p1.z)
				if abs(n.z) < 0.5 {
					side_extent = max(side_extent, abs(maths.dot(n, f.p1)))
				}
			}
			box_bottom_z := f32(1e9)
			for f in box do box_bottom_z = min(box_bottom_z, f.p1.z)
			testing.expectf(t, abs(top_z) < 0.05 && abs((top_z - bottom_z) - 8) < 0.05, "%s: slab top at 0 and thickness 0.25, got %.3f..%.3f", tag, bottom_z, top_z)
			testing.expectf(t, box_bottom_z > top_z + 0.5, "%s: box sits above slab (%.2f > %.2f)", tag, box_bottom_z, top_z)
			testing.expectf(t, side_extent > 32 + 32, "%s: slab covers box footprint plus margin, got %.2f", tag, side_extent)
		}
		plane_floor_brushes_destroy(&bs)
		delete(res.text)
	}
}

@(test)
plane_floor_tilted_plane_is_valid_convex_brush :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	id := scene.add_node(&s, "Tilted Ground", scene.Shape(scene.Plane{}), {0.5, 1, -0.25}, mat)
	n := scene.find_node(&s, id)
	n.xform.rotation = linalg.quaternion_from_euler_angle_x_f32(math.to_radians_f32(30))
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 1 && lvl.solids[0].face_count == 6 && lvl.skipped.planes == 0, "tilted plane gives one six-face solid")
	testing.expect(t, lvl.skipped_message == "", "no skip message for a plane: %s", lvl.skipped_message)
	expected_top := quake.to_quake_dir(linalg.quaternion_mul_vector3(n.xform.rotation, scene.Vec3{0, 1, 0}))
	qorigin := quake.to_quake(n.xform.position)
	for game in 0 ..< 3 {
		res: quake.Map_Result
		tag: string
		switch game {
		case 0:
			res = quake.build_map(&lvl, "tilt.wad")
			tag = "Quake"
		case 1:
			res = quake2.build_map(&lvl)
			tag = "Quake II"
		case 2:
			res = quake3.build_map(&lvl)
			tag = "Quake III"
		}
		bs := plane_floor_parse_brushes(res.text)
		idx, found := plane_floor_find_material(bs[:], "mat0")
		testing.expectf(t, found, "%s: tilted slab brush found", tag)
		if found {
			slab := bs[idx].faces[:]
			plane_floor_check_convex(t, slab, tag)
			top_n, top_d, opp_d := scene.Vec3{}, f32(-1e9), f32(1e9)
			for f in slab {
				nrm := plane_floor_face_normal(f)
				d := maths.dot(nrm, f.p1)
				if maths.dot(nrm, expected_top) > 0.9999 {
					top_n, top_d = nrm, d
				}
				if maths.dot(nrm, expected_top) < -0.9999 {
					opp_d = d
				}
			}
			testing.expectf(t, top_n != {} && abs(maths.dot(top_n, qorigin) - top_d) < 0.05, "%s: top plane passes through the plane node origin", tag)
			testing.expectf(t, top_n != {} && abs((top_d + opp_d) - 8) < 0.1, "%s: slab thickness is 0.25 units, got %.3f", tag, top_d + opp_d)
		}
		plane_floor_brushes_destroy(&bs)
		delete(res.text)
	}
}

@(test)
plane_floor_default_slab_and_content_projection :: proc(t: ^testing.T) {
	// No authored content: a small default square around the plane origin, not the camera target.
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	s.camera = scene.Camera{target = {10, 2, -8}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {5, 0, -2}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 1 && lvl.solids[0].face_count == 6 && lvl.solids[0].material == 0, "plane-only scene gives one slab")
	if len(lvl.solids) == 1 {
		for f, fi in lvl.solids[0].faces {
			if abs(f.normal.x) > 0.9999 {
				dist := abs(maths.dot(f.normal, {5, 0, -2}) - maths.dot(f.normal, f.point))
				testing.expectf(t, abs(dist - 2) < 1e-3, "slab half-width is 2 around origin, face %d dist %.3f", fi, dist)
			}
			if abs(f.normal.z) > 0.9999 {
				dist := abs(maths.dot(f.normal, {5, 0, -2}) - maths.dot(f.normal, f.point))
				testing.expectf(t, abs(dist - 2) < 1e-3, "slab half-depth is 2 around origin, face %d dist %.3f", fi, dist)
			}
			if f.normal.y > 0.9999 {
				testing.expectf(t, abs(maths.dot(f.normal, f.point)) < 1e-3, "default slab top is at y = 0")
			}
			if f.normal.y < -0.9999 {
				testing.expectf(t, abs(maths.dot(f.normal, f.point) - 0.25) < 1e-3, "default slab bottom is 0.25 below")
			}
		}
	}

	// Authored content (sphere curve, explicit spawn, emissive light) projects into plane space
	// with the floor margin; the fallback spawn is not added because the authored spawn exists.
	c: scene.Scene
	defer scene.destroy(&c)
	cam := scene.add_material(&c, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	ball := scene.add_material(&c, scene.Material{color = {1, 0.8, 0.5}, roughness = 0.5, emission = {2, 1, 0}})
	scene.add_node(&c, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, cam)
	scene.add_node(&c, "Ball", scene.Shape(scene.Sphere{radius = 1}), {5, 1, 0}, ball)
	scene.add_node(&c, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, -4}, cam)
	lvl2 := levels.describe_scene(&c)
	defer levels.destroy_level(&lvl2)
	slab_index := -1
	for sol, si in lvl2.solids do if sol.material == 0 do slab_index = si
	testing.expectf(t, len(lvl2.solids) == 2 && slab_index >= 0 && lvl2.solids[slab_index].face_count == 6, "sphere solid plus one six-face plane slab")
	if slab_index >= 0 {
		lo_x, hi_x, lo_z, hi_z: f32 = 1e9, -1e9, 1e9, -1e9
		for f in lvl2.solids[slab_index].faces {
			d := maths.dot(f.normal, f.point)
			if f.normal.x > 0.9999 do hi_x = d
			if f.normal.x < -0.9999 do lo_x = -d
			if f.normal.z > 0.9999 do hi_z = d
			if f.normal.z < -0.9999 do lo_z = -d
		}
		testing.expectf(t, abs(lo_x - (-2)) < 0.05 && abs(hi_x - 8) < 0.05, "slab x covers sphere and spawn + margin, got %.2f..%.2f", lo_x, hi_x)
		testing.expectf(t, abs(lo_z - (-6)) < 0.05 && abs(hi_z - 3) < 0.05, "slab z covers sphere and spawn + margin, got %.2f..%.2f", lo_z, hi_z)
	}
}

@(test)
plane_floor_materials_example_compiles_for_openarena :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	ok, msg := scenefile.load("examples/materials.odinray", &s)
	testing.expectf(t, ok, "materials example loads: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, lvl.skipped.planes == 0 && !strings.contains(lvl.skipped_message, "plane"), "materials ground plane is not skipped: %s", lvl.skipped_message)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-plane-floor-materials"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	exported, emsg := quake3.export_level(&lvl, out_bsp, "", .OpenArena)
	testing.expectf(t, exported, "materials example exports for OpenArena: %s", emsg)
	testing.expect(t, !strings.contains(emsg, "plane") && !strings.contains(emsg, "skipped"), "export message has no plane skip: %s", emsg)
	if emsg != "" do delete(emsg)
	if !exported do return

	map_text, merr := os.read_entire_file(strings.concatenate({root, "/level.map"}, context.temp_allocator), context.temp_allocator)
	testing.expect(t, merr == nil, "exported map text exists")
	slab_top := f32(0)
	if merr == nil {
		bs := plane_floor_parse_brushes(string(map_text))
		idx, found := plane_floor_find_material(bs[:], "mat0")
		testing.expectf(t, found && len(bs[idx].faces) == 6, "ground material forms a six-face slab brush")
		if found {
			slab_top = -1e9
			for f in bs[idx].faces {
				nrm := plane_floor_face_normal(f)
				if nrm.z > 0.9999 do slab_top = maths.dot(nrm, f.p1)
			}
			testing.expectf(t, abs(slab_top) < 0.05, "materials slab top sits at the ground plane, got %.3f", slab_top)
		}
		plane_floor_brushes_destroy(&bs)
	}

	bsp, berr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, berr == nil, "exported BSP exists")
	if berr == nil {
		version, lumps, hok := quake3.read_bsp_header(bsp)
		testing.expectf(t, hok && version == quake3.BSP_VERSION, "exported BSP is IBSP 46")
		if hok {
			eo, el := lumps[0].offset, lumps[0].length
			testing.expect(t, eo >= 0 && el >= 0 && eo + el <= len(bsp), "entity lump is inside the BSP")
			if eo >= 0 && el >= 0 && eo + el <= len(bsp) {
				ents := quake.bsp_parse_entities(bsp[eo:eo + el])
				found_start := false
				for e in ents {
					class := quake.bsp_entity_get(e, "classname")
					if !strings.equal_fold(class, "info_player_start") && !strings.equal_fold(class, "info_player_deathmatch") do continue
					sp := quake.bsp_entity_spawn(e)
					q := quake.to_quake(sp.position)
					testing.expectf(t, q.z > slab_top + 1, "%s start z %.2f is above slab top %.2f", class, q.z, slab_top)
					found_start = true
				}
				testing.expect(t, found_start, "OpenArena BSP has a player start above the floor slab")
			}
		}
	}
}
