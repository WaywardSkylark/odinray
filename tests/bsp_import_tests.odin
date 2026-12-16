// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:sync"
import "core:testing"
import "core:strings"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:scene"
import "src:texture"

@(private)
bsp_import_near :: proc(a, b: scene.Vec3, eps: f32 = 0.01) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(private)
bsp_import_group_index :: proc(m: ^scene.Mesh, name: string) -> int {
	for g, i in m.groups do if g == name do return i
	return -1
}

@(private)
bsp_import_has_texture :: proc(m: ^scene.Mesh, name: string) -> bool {
	return bsp_import_group_index(m, name) >= 0
}

@(private)
bsp_import_room_scene :: proc(s: ^scene.Scene) {
	ground := scene.add_material(s, scene.Material{color = {0.45, 0.5, 0.35}, roughness = 1})
	lamp := scene.add_material(s, scene.Material{color = {1, 0.8, 0.5}, roughness = 0.5, emission = {1.5, 1.0, 0.5}})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, ground)
	scene.add_node(s, "Cyl", scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), {-2, 1, 0}, ground)
	scene.add_node(s, "Cone", scene.Shape(scene.Cone{radius = 0.5, height = 2}), {2, 1, 0}, ground)
	scene.add_node(s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {3, 2, 0}, lamp)
	start := scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {1, 0.75, -2}, ground)
	scene.find_node(s, start).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky.top = {0.3, 0.5, 0.9}
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
}

@(private)
bsp_import_tools_ready :: proc(cwd: string, names: []string) -> bool {
	for name in names {
		p := strings.concatenate({cwd, "/tools/bin/", name}, context.temp_allocator)
		if !os.exists(p) do return false
	}
	return true
}

@(test)
bsp_import_plain_level_to_meshes_and_flat_colours :: proc(t: ^testing.T) {
	imp: levels.Imported_Level
	defer levels.destroy_imported_level(&imp)
	stone := levels.imported_add_texture(&imp, "stone")
	metal := levels.imported_add_texture(&imp, "metal")
	testing.expectf(t, stone == 0 && metal == 1, "texture indices: %d %d", stone, metal)
	model: levels.Imported_Model
	model.name = strings.clone("worldspawn")
	model.model_index = 0
	model.entity_index = -1
	append(&model.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{1, 0, -1}, scene.Vec3{0, 0, -1})
	append(&model.corners,
		levels.Imported_Corner{vertex = 0, uv = {0, 0}},
		levels.Imported_Corner{vertex = 1, uv = {1, 0}},
		levels.Imported_Corner{vertex = 2, uv = {1, 1}},
		levels.Imported_Corner{vertex = 2, uv = {1, 1}},
		levels.Imported_Corner{vertex = 3, uv = {0, 1}},
		levels.Imported_Corner{vertex = 0, uv = {0, 0}})
	append(&model.faces,
		levels.Imported_Face{first = 0, count = 3, texture = stone},
		levels.Imported_Face{first = 3, count = 3, texture = metal})
	append(&imp.models, model)
	append(&imp.spawns, levels.Imported_Spawn{position = {2, 0.75, -3}, forward = {0, 0, -1}})

	c1 := levels.flat_color_for_texture("stone")
	c2 := levels.flat_color_for_texture("stone")
	c3 := levels.flat_color_for_texture("metal")
	testing.expect(t, c1 == c2, "flat colour is stable per texture name")
	testing.expect(t, c1 != c3, "different texture names get different flat colours")
	testing.expect(t, c1.x > 0 || c1.y > 0 || c1.z > 0, "flat colour is visible")

	meshes, names, ok, msg := levels.build_imported_meshes(&imp)
	testing.expectf(t, ok, "plain level converts to meshes: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	testing.expectf(t, len(meshes) == 1 && len(names) == 1 && names[0] == "worldspawn", "one mesh per imported model")
	if len(meshes) == 1 {
		m := &meshes[0]
		testing.expectf(t, len(m.groups) == 2 && m.groups[0] == "stone" && m.groups[1] == "metal", "groups per texture: %v", m.groups)
		testing.expect(t, len(m.faces) == 2 && len(m.corners) == 6 && len(m.positions) == 4, "faces/corners/positions copied")
		testing.expect(t, len(m.group_images) == 2 && m.group_images[0] == "stone" && m.group_images[1] == "metal", "group image names kept")
		testing.expect(t, len(m.group_texture_paths) == 2 && strings.has_prefix(m.group_texture_paths[0], "data:image/png;base64,") && strings.has_prefix(m.group_texture_paths[1], "data:image/png;base64,"), "missing images become flat-colour PNG data URIs")
		testing.expect(t, len(m.group_texture_paths) == 2 && m.group_texture_paths[0] != m.group_texture_paths[1], "flat colours differ per texture name")
		scene.mesh_destroy(m)
	}
	for n in names do delete(n)
	delete(meshes)
	delete(names)

	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	res, aok, amsg := levels.add_imported_level(&s, &h, &imp)
	defer levels.destroy_import_result(&res)
	testing.expectf(t, aok, "add imported level: %s", amsg)
	if !aok do return
	testing.expectf(t, len(res.nodes) == 1 && len(res.spawns) == 1, "one mesh node and one Player start node")
	if len(res.nodes) == 1 {
		n := scene.find_node(&s, res.nodes[0])
		testing.expectf(t, n != nil && n.name == "worldspawn", "mesh node named after model")
		if n != nil {
			_, is_mesh := n.kind.(scene.Shape).(scene.Mesh_Ref)
			testing.expect(t, is_mesh, "mesh node holds a Mesh_Ref")
		}
	}
	if len(res.spawns) == 1 {
		sp := scene.find_node(&s, res.spawns[0])
		testing.expect(t, sp != nil && bsp_import_near(sp.xform.position, {2, 0.75, -3}), "spawn keeps its position")
		if sp != nil {
			_, is_player := sp.kind.(scene.Player_Start)
			testing.expect(t, is_player, "spawn is a Player_Start node")
			fwd := linalg.quaternion_mul_vector3(sp.xform.rotation, scene.Vec3{1, 0, 0})
			testing.expect(t, bsp_import_near(fwd, {0, 0, -1}), "spawn rotation points along forward")
		}
	}
	// Undo the whole import as one action, then redo it with the spawn rotation intact.
	testing.expect(t, scene.undo(&s, &h), "single undo reverses the import")
	testing.expect(t, len(s.nodes) == 2, "nodes are hidden again after undo")
	testing.expect(t, scene.redo(&s, &h), "redo brings the import back")
	if len(s.nodes) >= 2 {
		sp := scene.find_node(&s, scene.Node_ID(len(s.nodes)))
		if sp != nil {
			fwd := linalg.quaternion_mul_vector3(sp.xform.rotation, scene.Vec3{1, 0, 0})
			testing.expect(t, bsp_import_near(fwd, {0, 0, -1}), "redo keeps the spawn rotation")
		}
	}
}

@(test)
bsp_import_rejects_bad_headers :: proc(t: ^testing.T) {
	bad := []u8{1, 2, 3, 4, 5, 6, 7, 8}
	_, q1ok, q1msg := quake.read_bsp_level(bad, "")
	testing.expect(t, !q1ok && q1msg != "", "Quake reader rejects bad BSP29 bytes")
	if q1msg != "" do delete(q1msg)
	_, q2ok, q2msg := quake2.read_bsp_level(bad, "")
	testing.expect(t, !q2ok && q2msg != "", "Quake II reader rejects bad BSP38 bytes")
	if q2msg != "" do delete(q2msg)
	_, q3ok, q3msg := quake3.read_bsp_level(bad, "")
	testing.expect(t, !q3ok && q3msg != "", "Quake III reader rejects bad BSP46 bytes")
	if q3msg != "" do delete(q3msg)
}

@(test)
bsp_import_quake1_room_skips_without_tools :: proc(t: ^testing.T) {
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil do return
	if !bsp_import_tools_ready(cwd, {"qbsp", "vis", "light"}) do return
	s: scene.Scene
	defer scene.destroy(&s)
	bsp_import_room_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-bsp-import-q1"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake.export_level(&lvl, out_bsp, "")
	testing.expectf(t, ok, "Quake export succeeds: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return

	imp, lok, lmsg := quake.load_bsp_level(out_bsp, "")
	testing.expectf(t, lok, "Quake BSP29 imports: %s", lmsg)
	if lmsg != "" do delete(lmsg)
	if !lok do return
	defer levels.destroy_imported_level(&imp)
	testing.expectf(t, len(imp.models) == 1 && imp.models[0].name == "worldspawn", "world model imported")
	testing.expect(t, len(imp.models[0].faces) > 0 && len(imp.models[0].positions) > 0, "Quake geometry imported")
	testing.expect(t, len(imp.models[0].faces) >= 6, "at least the room faces imported")
	testing.expect(t, len(imp.spawns) == 1, "Quake player start imported")
	if len(imp.spawns) == 1 {
		testing.expect(t, bsp_import_near(imp.spawns[0].position, {1, 0.75, -2}), "spawn position converted to odinray units")
		testing.expect(t, bsp_import_near(imp.spawns[0].forward, {0, 0, -1}), "spawn facing kept")
	}
	meshes, names, mok, mmsg := levels.build_imported_meshes(&imp)
	testing.expectf(t, mok, "Quake meshes built: %s", mmsg)
	if mmsg != "" do delete(mmsg)
	if mok {
		testing.expectf(t, len(meshes) == 1, "one mesh for the world model, got %d", len(meshes))
		if len(meshes) == 1 {
			m := &meshes[0]
			testing.expect(t, bsp_import_has_texture(m, "mat0") && bsp_import_has_texture(m, "mat1"), "Quake material texture groups present")
			testing.expect(t, bsp_import_has_texture(m, "sky"), "Quake sky texture group present")
			gi := bsp_import_group_index(m, "mat0")
			if gi >= 0 && gi < len(m.group_texture_paths) {
				testing.expect(t, strings.has_prefix(m.group_texture_paths[gi], "data:image/png;base64,"), "no game folder gives a flat colour group image")
			}
			scene.mesh_destroy(m)
		}
		for n in names do delete(n)
		delete(meshes)
		delete(names)
	}

	// With the export folder as the game folder, the embedded miptex is decoded to an image.
	imp_tex, tok, tmsg := quake.load_bsp_level(out_bsp, root)
	testing.expectf(t, tok, "Quake BSP imports with game folder: %s", tmsg)
	if tmsg != "" do delete(tmsg)
	if tok {
		found_image := false
		for tex in imp_tex.textures {
			if tex.name == "mat0" && strings.has_prefix(tex.image_path, "data:image/png;base64,") do found_image = true
		}
		testing.expect(t, found_image, "Quake texture image found through game folder")
		levels.destroy_imported_level(&imp_tex)
	}
}

@(test)
bsp_import_quake2_room_skips_without_tools :: proc(t: ^testing.T) {
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil do return
	if !bsp_import_tools_ready(cwd, {"qbsp", "vis", "light"}) do return
	s: scene.Scene
	defer scene.destroy(&s)
	bsp_import_room_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-bsp-import-q2"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake2.export_level(&lvl, out_bsp, "")
	testing.expectf(t, ok, "Quake II export succeeds: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return

	imp, lok, lmsg := quake2.load_bsp_level(out_bsp, "")
	testing.expectf(t, lok, "Quake II BSP38 imports: %s", lmsg)
	if lmsg != "" do delete(lmsg)
	if !lok do return
	defer levels.destroy_imported_level(&imp)
	testing.expectf(t, len(imp.models) == 1 && imp.models[0].name == "worldspawn", "Quake II world model imported")
	testing.expect(t, len(imp.models[0].faces) >= 6 && len(imp.models[0].positions) > 0, "Quake II geometry imported")
	testing.expect(t, len(imp.spawns) == 1, "Quake II player start imported")
	if len(imp.spawns) == 1 {
		testing.expect(t, bsp_import_near(imp.spawns[0].position, {1, 0.75, -2}), "Quake II spawn position converted")
		testing.expect(t, bsp_import_near(imp.spawns[0].forward, {0, 0, -1}), "Quake II spawn facing kept")
	}
	meshes, names, mok, mmsg := levels.build_imported_meshes(&imp)
	testing.expectf(t, mok, "Quake II meshes built: %s", mmsg)
	if mmsg != "" do delete(mmsg)
	if mok {
		testing.expectf(t, len(meshes) == 1, "one mesh for the world model, got %d", len(meshes))
		if len(meshes) == 1 {
			m := &meshes[0]
			testing.expect(t, bsp_import_has_texture(m, "odinray/mat0") && bsp_import_has_texture(m, "odinray/mat1"), "Quake II material texture groups present")
			testing.expect(t, bsp_import_has_texture(m, "odinray/sky"), "Quake II sky texture group present")
			scene.mesh_destroy(m)
		}
		for n in names do delete(n)
		delete(meshes)
		delete(names)
	}

	// With the export folder as game folder the loose WALs are found and decoded.
	imp_tex, tok, tmsg := quake2.load_bsp_level(out_bsp, root)
	testing.expectf(t, tok, "Quake II BSP imports with game folder: %s", tmsg)
	if tmsg != "" do delete(tmsg)
	if tok {
		found_image := false
		for tex in imp_tex.textures {
			if tex.name == "odinray/mat0" && strings.has_prefix(tex.image_path, "data:image/png;base64,") do found_image = true
		}
		testing.expect(t, found_image, "Quake II texture WAL found through game folder")
		levels.destroy_imported_level(&imp_tex)
	}
}

@(test)
bsp_import_quake3_room_skips_without_tools :: proc(t: ^testing.T) {
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil do return
	if !bsp_import_tools_ready(cwd, {"q3map2"}) do return
	s: scene.Scene
	defer scene.destroy(&s)
	bsp_import_room_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-bsp-import-q3"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
	testing.expectf(t, ok, "Quake III export succeeds: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return

	imp, lok, lmsg := quake3.load_bsp_level(out_bsp, "")
	testing.expectf(t, lok, "Quake III BSP46 imports: %s", lmsg)
	if lmsg != "" do delete(lmsg)
	if !lok do return
	defer levels.destroy_imported_level(&imp)
	testing.expectf(t, len(imp.models) == 1 && imp.models[0].name == "worldspawn", "Quake III world model imported")
	testing.expect(t, len(imp.models[0].faces) > 0 && len(imp.models[0].positions) > 0, "Quake III triangles imported")
	testing.expectf(t, len(imp.spawns) == 2, "Quake III spawns become both entities: got %d", len(imp.spawns))
	if len(imp.spawns) == 2 {
		testing.expect(t, bsp_import_near(imp.spawns[0].position, {1, 0.75, -2}), "Quake III spawn position converted")
		testing.expect(t, bsp_import_near(imp.spawns[0].forward, {0, 0, -1}), "Quake III spawn facing kept")
	}
	meshes, names, mok, mmsg := levels.build_imported_meshes(&imp)
	testing.expectf(t, mok, "Quake III meshes built: %s", mmsg)
	if mmsg != "" do delete(mmsg)
	if mok {
		testing.expectf(t, len(meshes) == 1, "one mesh for the world model, got %d", len(meshes))
		if len(meshes) == 1 {
			m := &meshes[0]
			testing.expect(t, bsp_import_has_texture(m, "textures/odinray/mat0") && bsp_import_has_texture(m, "textures/odinray/mat1"), "Quake III shader groups present")
			gi := bsp_import_group_index(m, "textures/odinray/mat0")
			if gi >= 0 && gi < len(m.group_texture_paths) {
				testing.expect(t, strings.has_prefix(m.group_texture_paths[gi], "data:image/png;base64,"), "no game folder gives a flat colour group image")
			}
			scene.mesh_destroy(m)
		}
		for n in names do delete(n)
		delete(meshes)
		delete(names)
	}

	// Loose images under the export folder.
	imp_tex, tok, tmsg := quake3.load_bsp_level(out_bsp, root)
	testing.expectf(t, tok, "Quake III BSP imports with game folder: %s", tmsg)
	if tmsg != "" do delete(tmsg)
	if tok {
		found_image := false
		for tex in imp_tex.textures {
			if tex.name == "textures/odinray/mat0" && tex.image_path != "" do found_image = true
		}
		testing.expect(t, found_image, "Quake III texture image found through game folder")
		levels.destroy_imported_level(&imp_tex)
	}

	// A PK3 archive alone is enough when it holds the shader images.
	pk3_dir := strings.concatenate({root, "/pk3only"}, context.temp_allocator)
	_ = os.make_directory_all(pk3_dir)
	pk3_data, perr := os.read_entire_file(strings.concatenate({root, "/level.pk3"}, context.temp_allocator), context.allocator)
	testing.expectf(t, perr == nil, "exported PK3 readable")
	pk3_ok := false
	if perr == nil {
		pk3_ok = os.write_entire_file(strings.concatenate({pk3_dir, "/level.pk3"}, context.temp_allocator), pk3_data) == nil
		delete(pk3_data)
	}
	testing.expect(t, pk3_ok, "PK3 copied for archive lookup")
	if pk3_ok {
		imp_pk3, pok, pmsg := quake3.load_bsp_level(out_bsp, pk3_dir)
		testing.expectf(t, pok, "Quake III BSP imports with PK3 folder: %s", pmsg)
		if pmsg != "" do delete(pmsg)
		if pok {
			found_image := false
			for tex in imp_pk3.textures {
				if tex.name == "textures/odinray/mat0" && strings.has_prefix(tex.image_path, "data:image/") do found_image = true
			}
			testing.expect(t, found_image, "Quake III texture image found inside PK3 archive")
			// The resolved data URI must decode through the normal texture loader.
			meshes, names, mok, mmsg := levels.build_imported_meshes(&imp_pk3)
			if mmsg != "" do delete(mmsg)
			if mok && len(meshes) == 1 {
				sync.mutex_lock(&TEXTURE_TEST_LOCK)
				defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
				texture.texture_cache_clear()
				defer texture.texture_cache_clear()
				gi := bsp_import_group_index(&meshes[0], "textures/odinray/mat0")
				if gi >= 0 {
					tex, tok2, tmsg2 := texture.load_mesh_group(&meshes[0], gi)
					testing.expectf(t, tok2 && tex != nil, "imported group image decodes: %s", tmsg2)
					if tmsg2 != "" do delete(tmsg2)
				}
			}
			for &m in meshes do scene.mesh_destroy(&m)
			for n in names do delete(n)
			delete(meshes)
			delete(names)
			levels.destroy_imported_level(&imp_pk3)
		}
	}
}
