// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:texture"

@(private)
TEX2_PNG22 :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8DwHwRZGME0AwMAPv8GAPpcE7AAAAAASUVORK5CYII="

@(private)
tex2_write_png :: proc(path: string) -> bool {
	data, err := base64.decode(TEX2_PNG22, base64.DEC_TABLE, context.temp_allocator)
	if err != nil do return false
	return os.write_entire_file(path, data) == nil
}

@(private)
tex2_two_quads :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0}, {1,0,0}, {2,0,0}, {2,0,1}, {1,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, [][2]f32{{0,0},{1,0},{1,1},{0,1}}, 0)
	_ = scene.mesh_add_face(&m, {4,5,6,7}, [][2]f32{{0,0},{1,0},{1,1},{0,1}}, 1)
	append(&m.groups, strings.clone("left"), strings.clone("right"))
	append(&m.group_images, strings.clone("left.png"), strings.clone("right.png"))
	return m
}

@(test)
obj_save_writes_mtllib_usemtl_and_mtl_and_round_trips_pictures :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-tex2-obj"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	obj := strings.concatenate({root, "/room.obj"}, context.temp_allocator)
	mtl := strings.concatenate({root, "/room.odinray.mtl"}, context.temp_allocator)
	lp := strings.concatenate({root, "/left.png"}, context.temp_allocator)
	rp := strings.concatenate({root, "/right.png"}, context.temp_allocator)
	defer os.remove(obj); defer os.remove(mtl); defer os.remove(lp); defer os.remove(rp)
	testing.expect(t, tex2_write_png(lp) && tex2_write_png(rp), "pictures written")

	m := tex2_two_quads()
	defer scene.mesh_destroy(&m)
	m.source = ""
	testing.expect(t, meshio.save_obj(obj, m), "OBJ saves")
	obj_text, oerr := os.read_entire_file(obj, context.temp_allocator)
	mtl_text, merr := os.read_entire_file(mtl, context.temp_allocator)
	testing.expect(t, oerr == nil && merr == nil, "OBJ and MTL files exist")
	otext := string(obj_text)
	mtext := string(mtl_text)
	testing.expect(t, strings.contains(otext, "mtllib room.odinray.mtl"), "mtllib names the side material file")
	testing.expect(t, strings.contains(otext, "usemtl left") && strings.contains(otext, "usemtl right"), "usemtl per group")
	testing.expect(t, strings.contains(mtext, "# odinray material") && strings.contains(mtext, "newmtl left") && strings.contains(mtext, "map_Kd left.png"), "MTL has odinray marker and relative map_Kd")
	testing.expect(t, strings.contains(mtext, "newmtl right") && strings.contains(mtext, "map_Kd right.png"), "second group picture saved")

	back, ok, message := meshio.load_obj(obj)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "saved OBJ loads: %s", message)
	if !ok do return
	testing.expectf(t, len(back.groups) == 2 && back.groups[0] == "left" && back.groups[1] == "right", "group names survive: %v", back.groups)
	testing.expect(t, len(back.group_images) == 2 && back.group_images[0] == "left.png" && back.group_images[1] == "right.png", "group pictures survive")
	tex, tok, tmsg := texture.load_mesh_group(&back, 0)
	testing.expectf(t, tok, "loaded OBJ picture resolves: %s", tmsg)
	if tok do testing.expectf(t, texture.sample(tex, {0.25, 0.25})[0] > 0.9, "picture loads red: %v", texture.sample(tex, {0.25, 0.25}))
}

@(test)
obj_mtl_only_has_pictured_groups_and_never_overwrites_a_foreign_mtl :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-tex2-safe"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	obj := strings.concatenate({root, "/thing.obj"}, context.temp_allocator)
	mtl := strings.concatenate({root, "/thing.odinray.mtl"}, context.temp_allocator)
	lp := strings.concatenate({root, "/left.png"}, context.temp_allocator)
	defer os.remove(obj); defer os.remove(mtl); defer os.remove(lp)
	testing.expect(t, tex2_write_png(lp), "picture written")

	// Only group 0 has a picture.
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0}, {1,0,0}, {2,0,0}, {2,0,1}, {1,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, nil, 0)
	_ = scene.mesh_add_face(&m, {4,5,6,7}, nil, 1)
	append(&m.groups, strings.clone("painted"), strings.clone("bare"))
	append(&m.group_images, strings.clone(lp), strings.clone(""))
	defer scene.mesh_destroy(&m)
	testing.expect(t, meshio.save_obj(obj, m), "save with one pictured group")
	mtl_text, _ := os.read_entire_file(mtl, context.temp_allocator)
	testing.expect(t, strings.contains(string(mtl_text), "newmtl painted") && !strings.contains(string(mtl_text), "newmtl bare"), "MTL only lists pictured groups")
	testing.expect(t, !strings.contains(string(mtl_text), "bare"), "unpictured group absent from MTL")

	// A foreign_text .odinray.mtl must survive untouched and the save refused.
	foreign_text := "newmtl something_else\nmap_Kd other.png\n"
	_ = os.write_entire_file(mtl, transmute([]u8)string(foreign_text))
	testing.expect(t, !meshio.save_obj(obj, m), "save refuses to overwrite a foreign_text MTL")
	after, _ := os.read_entire_file(mtl, context.temp_allocator)
	testing.expect(t, string(after) == foreign_text, "foreign_text MTL content unchanged")
}

@(test)
glb_save_embeds_group_pictures_and_round_trips_them :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-tex2-glb"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	lp := strings.concatenate({root, "/left.png"}, context.temp_allocator)
	rp := strings.concatenate({root, "/right.tga"}, context.temp_allocator)   // a Quake skin is TGA; glTF takes only PNG or JPEG
	defer os.remove(lp); defer os.remove(rp)
	tex_write(rp, TEX_TGA22)
	testing.expect(t, tex2_write_png(lp), "pictures written")

	m := tex2_two_quads()
	defer scene.mesh_destroy(&m)
	delete(m.group_images[0]); delete(m.group_images[1])
	m.group_images[0] = strings.clone(lp)
	m.group_images[1] = strings.clone(rp)
	bytes, ok, message := meshio.write_glb(m)
	defer delete(bytes)
	testing.expectf(t, ok, "GLB writes with pictures: %s", message)
	if !ok do return
	jn := int(u32(bytes[12]) | u32(bytes[13]) << 8 | u32(bytes[14]) << 16 | u32(bytes[15]) << 24)
	jtext := string(bytes[20:20 + jn])
	testing.expect(t, strings.contains(jtext, "\"materials\"") && strings.contains(jtext, "\"baseColorTexture\"") && strings.contains(jtext, "\"images\""), "GLB JSON has materials, textures and images")
	testing.expect(t, strings.contains(jtext, "\"mimeType\":\"image/png\"") && !strings.contains(jtext, "tga"), "pictures are stored as PNG, the TGA converted")

	back, rok, rmessage := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "GLB with pictures loads: %s", rmessage)
	if !rok do return
	testing.expect(t, len(back.group_images) == 2, "both group pictures survive")
	for g in 0 ..< 2 {
		tex, tok, tmsg := texture.load_mesh_group(&back, g)
		testing.expectf(t, tok, "group %d picture loads: %s", g, tmsg)
		if tok do testing.expectf(t, texture.sample(tex, {0.25, 0.25})[0] > 0.9, "group %d picture is red", g)
	}
}

@(test)
glb_save_embeds_data_uri_images_and_skips_missing_files :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	append(&m.groups, strings.clone("pic"))
	data_uri := strings.concatenate({"data:image/png;base64,", TEX2_PNG22}, context.temp_allocator)
	append(&m.group_images, strings.clone(data_uri))
	defer scene.mesh_destroy(&m)
	bytes, ok, message := meshio.write_glb(m)
	defer delete(bytes)
	testing.expectf(t, ok, "GLB writes data URI image: %s", message)
	if !ok do return
	back, rok, rmessage := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "GLB data URI round trip: %s", rmessage)
	if rok {
		tex, tok, tmsg := texture.load_mesh_group(&back, 0)
		testing.expectf(t, tok && texture.sample(tex, {0.25, 0.25})[0] > 0.9, "decoded data URI picture loads: %s", tmsg)
	}

	// Missing side picture: skip the material, no crash.
	miss: scene.Mesh
	append(&miss.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0})
	_ = scene.mesh_add_face(&miss, {0,1,2,3})
	append(&miss.groups, strings.clone("gone"))
	append(&miss.group_images, strings.clone("/no/such/tex2-missing.png"))
	defer scene.mesh_destroy(&miss)
	mb, mok, mmsg := meshio.write_glb(miss)
	defer delete(mb)
	testing.expectf(t, mok, "missing picture skipped without failing the GLB: %s", mmsg)
	if mok {
		mb2, mrok, _ := meshio.read_gltf_bytes(mb, "")
		defer scene.mesh_destroy(&mb2)
		testing.expect(t, mrok, "GLB without its missing picture loads")
	}
}

@(test)
an_imported_model_with_a_picture_starts_white :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.groups, strings.clone("part"))
	append(&m.group_images, strings.clone("no-such-picture.png"))
	testing.expect(t, meshio.import_color(m) == {0.7, 0.7, 0.7}, "a picture that is not there leaves it grey")
	delete(m.group_images[0])
	m.group_images[0] = strings.concatenate({"data:image/png;base64,", TEX2_PNG22})
	testing.expect(t, meshio.import_color(m) == {1, 1, 1}, "a real picture makes it white, so the picture is not darkened")
}
