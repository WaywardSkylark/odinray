// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:games/quake"
import "src:meshio"
import "src:paint"
import "src:scene"
import "src:texture"

@(private)
GLTF3_PNG22 :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8DwHwRZGME0AwMAPv8GAPpcE7AAAAAASUVORK5CYII="

@(private)
gltf3_write_png :: proc(path: string) -> bool {
	data, err := base64.decode(GLTF3_PNG22, base64.DEC_TABLE, context.temp_allocator)
	if err != nil do return false
	return os.write_entire_file(path, data) == nil
}

@(private)
gltf3_backslash :: proc(path: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for c in path do strings.write_byte(&b, u8('\\') if c == '/' else u8(c))
	return strings.to_string(b)
}

@(test)
gltf_export_writes_alpha_cutoff_and_node_material_colour :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-gltf3-color"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	base := strings.concatenate({root, "/room"}, context.temp_allocator)
	scene_path := strings.concatenate({base, ".odinray"}, context.temp_allocator)
	glb_path := strings.concatenate({base, "-mesh1.glb"}, context.temp_allocator)
	png_path := strings.concatenate({root, "/left.png"}, context.temp_allocator)
	defer os.remove(scene_path); defer os.remove(glb_path); defer os.remove(png_path)
	testing.expect(t, gltf3_write_png(png_path), "test picture written")

	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	m.source = strings.clone(glb_path)
	append(&m.positions, {-1,-1,0}, {1,-1,0}, {1,1,0}, {-1,1,0})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, [][2]f32{{0,1},{1,1},{1,0},{0,0}}, 0)
	append(&m.groups, strings.clone("part"))
	append(&m.group_images, strings.clone(png_path))
	append(&m.group_alpha_cutoff, 0.3)
	id := scene.add_mesh(&s, m)
	mat := scene.add_material(&s, scene.Material{color = {0.25, 0.5, 0.75}, roughness = 0.7})
	scene.add_node(&s, "Part", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, mat)
	mesh := scene.find_mesh(&s, id)
	mesh.saved = mesh.version - 1
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "scene mesh saves as glb")
	testing.expect(t, os.exists(glb_path), "glb written")

	bytes, rerr := os.read_entire_file(glb_path, context.temp_allocator)
	testing.expect(t, rerr == nil, "glb readable")
	if rerr == nil {
		jn := int(u32(bytes[12]) | u32(bytes[13]) << 8 | u32(bytes[14]) << 16 | u32(bytes[15]) << 24)
		jtext := string(bytes[20:20 + jn])
		testing.expectf(t, strings.contains(jtext, "\"alphaMode\":\"MASK\""), "alphaMode MASK exported: %s", jtext)
		testing.expectf(t, strings.contains(jtext, "\"alphaCutoff\":0.3"), "alphaCutoff exported: %s", jtext)
		testing.expectf(t, strings.contains(jtext, "\"baseColorFactor\":[0.25,0.5,0.75,1]"), "node material baseColorFactor exported: %s", jtext)
		back, bok, bmsg := meshio.read_gltf_bytes(bytes, "")
		defer scene.mesh_destroy(&back)
		testing.expectf(t, bok, "exported glb reloads: %s", bmsg)
		if bok {
			testing.expect(t, len(back.group_alpha_cutoff) == 1 && abs(back.group_alpha_cutoff[0] - 0.3) < 1e-4, "cutoff survives round trip")
			c := meshio.import_color(back)
			testing.expectf(t, abs(c.x - 0.25) < 1e-4 && abs(c.y - 0.5) < 1e-4 && abs(c.z - 0.75) < 1e-4, "material colour survives round trip: %v", c)
		}
	}

	// Mesh-only export with no scene node still works, and an explicit colour is used when given.
	plain: scene.Mesh
	append(&plain.positions, {0,0,0}, {1,0,0}, {0,1,0})
	_ = scene.mesh_add_face(&plain, {0,1,2}, nil, 0)
	defer scene.mesh_destroy(&plain)
	b1, ok1, _ := meshio.write_glb(plain)
	defer delete(b1)
	testing.expect(t, ok1, "mesh-only glb export still works")
	b2, ok2, _ := meshio.write_glb(plain, scene.Vec3{0.1, 0.2, 0.3})
	defer delete(b2)
	testing.expect(t, ok2, "glb export with explicit colour works")
	if ok2 {
		jn := int(u32(b2[12]) | u32(b2[13]) << 8 | u32(b2[14]) << 16 | u32(b2[15]) << 24)
		testing.expect(t, strings.contains(string(b2[20:20 + jn]), "\"baseColorFactor\":[0.1,0.2,0.3,1]"), "explicit colour written as baseColorFactor")
	}
}

@(test)
backslash_paths_work_in_texture_meshio_and_paint :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-gltf3-paths"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	sub := strings.concatenate({root, "/sub"}, context.temp_allocator)
	_ = os.make_directory(sub)
	defer os.remove(sub)
	png := strings.concatenate({sub, "/tex.png"}, context.temp_allocator)
	defer os.remove(png)
	testing.expect(t, gltf3_write_png(png), "picture written")

	// Texture cache and resolution accept backslash paths, including relative paths.
	tex_a, aok, _ := texture.texture_load(png)
	tex_b, bok, _ := texture.texture_load(gltf3_backslash(png))
	testing.expect(t, aok && bok && tex_a == tex_b, "texture_load backslash hits the same cache entry")
	model_dummy := strings.concatenate({root, "/model.obj"}, context.temp_allocator)
	defer os.remove(model_dummy)
	_ = os.write_entire_file(model_dummy, transmute([]u8)string(""))
	resolved := texture.resolve_mesh_image(gltf3_backslash(model_dummy), "g", "sub\\tex.png")
	testing.expectf(t, resolved != "" && os.exists(resolved), "relative picture resolves with backslash model and image paths: %s", resolved)
	// Quake game root with backslashes.
	game := strings.concatenate({root, "/game"}, context.temp_allocator)
	models := strings.concatenate({game, "/models"}, context.temp_allocator)
	players := strings.concatenate({models, "/players"}, context.temp_allocator)
	pl := strings.concatenate({players, "/x"}, context.temp_allocator)
	_ = os.make_directory(game); _ = os.make_directory(models); _ = os.make_directory(players); _ = os.make_directory(pl)
	qmodel := strings.concatenate({pl, "/upper.md3"}, context.temp_allocator)
	qtex := strings.concatenate({pl, "/default.png"}, context.temp_allocator)
	defer os.remove(qmodel); defer os.remove(qtex); defer os.remove(pl); defer os.remove(players); defer os.remove(models); defer os.remove(game)
	_ = os.write_entire_file(qmodel, transmute([]u8)string(""))
	testing.expect(t, gltf3_write_png(qtex), "quake picture written")
	qm: scene.Mesh
	append(&qm.groups, strings.clone("surface"))
	append(&qm.group_images, strings.clone("models\\players\\x\\default"))
	qm.source = strings.clone(gltf3_backslash(qmodel))
	defer scene.mesh_destroy(&qm)
	quake.resolve_model_images(&qm)
	testing.expectf(t, len(qm.group_texture_paths) == 1 && qm.group_texture_paths[0] != "" && os.exists(qm.group_texture_paths[0]) && strings.has_suffix(qm.group_texture_paths[0], "default.png"),
		"Quake shader resolves with backslash paths: %v", qm.group_texture_paths)

	// OBJ and glTF side-buffer paths with backslashes.
	obj_path := strings.concatenate({root, "/room.obj"}, context.temp_allocator)
	mtl_path := strings.concatenate({root, "/room.odinray.mtl"}, context.temp_allocator)
	defer os.remove(obj_path); defer os.remove(mtl_path)
	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	for len(box.group_images) < len(box.groups) do append(&box.group_images, strings.clone(""))
	box.group_images[0] = strings.clone(gltf3_backslash(png))
	box.source = strings.clone(gltf3_backslash(model_dummy))
	testing.expect(t, meshio.save_obj(gltf3_backslash(obj_path), box), "OBJ saves through backslash path")
	testing.expect(t, os.exists(obj_path) && os.exists(mtl_path), "OBJ and MTL landed at the real path")
	back, ook, omsg := meshio.load_obj(gltf3_backslash(obj_path))
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ook, "OBJ loads through backslash path: %s", omsg)
	if ook {
		otex, otok, otmsg := texture.load_mesh_group(&back, 0)
		testing.expectf(t, otok && texture.sample(otex, {0.25, 0.25})[0] > 0.9, "OBJ picture loads after backslash path save/load: %s", otmsg)
	}

	side_bin := strings.concatenate({sub, "/side.bin"}, context.temp_allocator)
	side_gltf := strings.concatenate({root, "/side.gltf"}, context.temp_allocator)
	defer os.remove(side_bin); defer os.remove(side_gltf)
	pos_bytes, _ := base64.decode("AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAAAA", base64.DEC_TABLE, context.temp_allocator)
	_ = os.write_entire_file(side_bin, pos_bytes)
	side_json := `{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Tri"}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],"buffers":[{"byteLength":36,"uri":"sub\\side.bin"}]}`
	_ = os.write_entire_file(side_gltf, transmute([]u8)side_json)
	sm, sok, smsg := meshio.load_gltf(gltf3_backslash(side_gltf))
	defer scene.mesh_destroy(&sm)
	testing.expectf(t, sok, "glTF side buffer loads through backslash base path and URI: %s", smsg)

	saved_gltf := strings.concatenate({root, "/out.gltf"}, context.temp_allocator)
	saved_glb := strings.concatenate({root, "/out.glb"}, context.temp_allocator)
	defer os.remove(saved_gltf); defer os.remove(saved_glb)
	gok, _ := meshio.save_gltf(gltf3_backslash(saved_gltf), box)
	lok, _ := meshio.save_glb(gltf3_backslash(saved_glb), box)
	testing.expect(t, gok && lok && os.exists(saved_gltf) && os.exists(saved_glb), "glTF and GLB save through backslash paths")
	lgb, lgok, _ := meshio.load_gltf(gltf3_backslash(saved_glb))
	scene.mesh_destroy(&lgb)
	testing.expect(t, lgok, "GLB loads through backslash path")
	lgt, ltok, _ := meshio.load_gltf(gltf3_backslash(saved_gltf))
	scene.mesh_destroy(&lgt)
	testing.expect(t, ltok, "glTF loads through backslash path")

	md2_path := strings.concatenate({root, "/box.md2"}, context.temp_allocator)
	defer os.remove(md2_path)
	md2ok, _ := quake.save_md2(gltf3_backslash(md2_path), box)
	md2m, md2load, _ := quake.load_md2(gltf3_backslash(md2_path))
	scene.mesh_destroy(&md2m)
	testing.expect(t, md2ok && md2load && os.exists(md2_path), "MD2 saves and loads through backslash path")

	// Paint save through a backslash scene path writes beside the real scene location.
	pscene_path := strings.concatenate({root, "/paintroom.odinray"}, context.temp_allocator)
	pbase := strings.concatenate({root, "/paintroom"}, context.temp_allocator)
	pobj := strings.concatenate({pbase, "-mesh1.obj"}, context.temp_allocator)
	pmtl := strings.concatenate({pbase, "-mesh1.odinray.mtl"}, context.temp_allocator)
	ppng := strings.concatenate({pbase, "-mesh1-group0.png"}, context.temp_allocator)
	defer os.remove(pscene_path); defer os.remove(pobj); defer os.remove(pmtl); defer os.remove(ppng)
	ps: scene.Scene
	defer scene.destroy(&ps)
	ph: scene.History
	defer scene.history_destroy(&ph)
	pid := scene.add_mesh(&ps, scene.mesh_box({2, 2, 2}))
	ptex, pok, _ := paint.paint_prepare(&ps, &ph, pid, 0)
	testing.expect(t, pok, "paint prepare")
	if pok do paint.paint_stamp(ptex, {0.5, 0.5}, 0.2, {1, 0, 0}, 1, 1)
	testing.expect(t, paint.paint_save_scene(&ps, gltf3_backslash(pscene_path)), "paint scene saves through backslash path")
	img := scene.find_mesh(&ps, pid).group_images[0]
	testing.expectf(t, os.exists(img) && strings.has_suffix(img, "paintroom-mesh1-group0.png"), "painted PNG exists at real path: %s", img)
}
