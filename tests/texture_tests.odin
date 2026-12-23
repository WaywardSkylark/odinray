// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:games/quake"
import "src:maths"
import "src:meshio"
import "src:raster"
import "src:scene"
import "src:texture"

@(private)
TEX_PNG22 :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8DwHwRZGME0AwMAPv8GAPpcE7AAAAAASUVORK5CYII="
@(private)
TEX_PNG1 :: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg=="
@(private)
TEX_BMP22 :: "Qk1GAAAAAAAAADYAAAAoAAAAAgAAAAIAAAABABgAAAAAABAAAADEDgAAxA4AAAAAAAAAAAAA/wAA////AAAAAP8A/wAAAA=="
@(private)
TEX_TGA22 :: "AAACAAAAAAAAAAAAAgACABgA/wAA////AAD/AP8AAAAAAAAAAABUUlVFVklTSU9OLVhGSUxFLgA="
@(private)
TEX_JPG88 :: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAIAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD50ooor8MP9Uz/2Q=="
@(private)
TEX_POS :: "AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAAAA"

@(private)
tex_bytes :: proc(b64: string, allocator := context.temp_allocator) -> []u8 {
	data, err := base64.decode(b64, base64.DEC_TABLE, allocator)
	if err != nil do return nil
	return data
}

@(private)
tex_write :: proc(path: string, b64: string) {
	data := tex_bytes(b64, context.temp_allocator)
	_ = os.write_entire_file(path, data)
}

@(private)
tex_large_bmp :: proc() -> []u8 {
	// 8193 x 1 24-bit BMP: small on disk but wider than the texture size cap.
	w, h := 8193, 1
	row := ((w * 3 + 3) / 4) * 4
	size := 54 + row * h
	data := make([]u8, size)
	data[0], data[1] = 'B', 'M'
	put32 :: proc(b: []u8, at: int, v: u32) {
		b[at], b[at + 1], b[at + 2], b[at + 3] = u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)
	}
	put32(data, 2, u32(size))
	put32(data, 10, 54)
	put32(data, 14, 40)
	put32(data, 18, u32(w))
	put32(data, 22, u32(h))
	data[26] = 1
	data[28] = 24
	return data
}

@(private)
int_to_string :: proc(v: int) -> string { return fmt.aprintf("%d", v, allocator = context.temp_allocator) }

@(private)
tex_close :: proc(a, b: [4]f32, eps: f32 = 0.002) -> bool {
	for i in 0 ..< 4 do if abs(a[i] - b[i]) > eps do return false
	return true
}

@(private)
TEXTURE_TEST_LOCK: sync.Mutex
@(private)
TEX3_BLUE_PNG22 :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEElEQVR4nGNgYPj/H4KhDAA/0gf5tBJPzQAAAABJRU5ErkJggg=="

@(test)
textures_load_sample_and_resolve :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "odinray-tex-test")
	_ = os.make_directory(dir)
	root := strings.concatenate({dir, "/"}, context.temp_allocator)
	defer os.remove(root)

	// Four tiny images: PNG, BMP and TGA share the exact 2x2 red/green/blue/white layout.
	png := strings.concatenate({root, "a.png"}, context.temp_allocator)
	bmp := strings.concatenate({root, "a.bmp"}, context.temp_allocator)
	tga := strings.concatenate({root, "a.tga"}, context.temp_allocator)
	jpg := strings.concatenate({root, "a.jpg"}, context.temp_allocator)
	defer os.remove(png); defer os.remove(bmp); defer os.remove(tga); defer os.remove(jpg)
	tex_write(png, TEX_PNG22)
	tex_write(bmp, TEX_BMP22)
	tex_write(tga, TEX_TGA22)
	tex_write(jpg, TEX_JPG88)

	tp, ok, msg := texture.texture_load(png)
	testing.expectf(t, ok && tp != nil && tp.width == 2 && tp.height == 2, "PNG loads: %s", msg)
	if !ok do return
	tb, okb, msgb := texture.texture_load(bmp)
	testing.expectf(t, okb && tb.width == 2 && tb.height == 2, "BMP loads: %s", msgb)
	tt, okt, msgt := texture.texture_load(tga)
	testing.expectf(t, okt && tt.width == 2 && tt.height == 2, "TGA loads: %s", msgt)
	tj, okj, msgj := texture.texture_load(jpg)
	testing.expectf(t, okj && tj.width == 8 && tj.height == 8, "JPEG loads: %s", msgj)
	if !okb || !okt || !okj do return

	red := [4]f32{1, 0, 0, 1}
	green := [4]f32{0, 1, 0, 1}
	blue := [4]f32{0, 0, 1, 1}
	white := [4]f32{1, 1, 1, 1}
	for pair in ([3]struct{ tex: ^texture.Texture, name: string }{{tp, "PNG"}, {tb, "BMP"}, {tt, "TGA"}}) {
		testing.expectf(t, tex_close(texture.sample(pair.tex, {0.25, 0.25}), red), "%s red texel", pair.name)
		testing.expectf(t, tex_close(texture.sample(pair.tex, {0.75, 0.25}), green), "%s green texel", pair.name)
		testing.expectf(t, tex_close(texture.sample(pair.tex, {0.25, 0.75}), blue), "%s blue texel", pair.name)
		testing.expectf(t, tex_close(texture.sample(pair.tex, {0.75, 0.75}), white), "%s white texel", pair.name)
	}
	testing.expectf(t, tex_close(texture.sample(tp, {1.25, 1.25}), red), "repeat wrap")
	mid := texture.sample(tp, {0.5, 0.25})
	testing.expectf(t, tex_close(mid, {0.5, 0.5, 0, 1}), "bilinear between red and green: %v", mid)
	jred := texture.sample(tj, {0.5, 0.5})
	testing.expectf(t, jred[0] > 0.8 && jred[1] < 0.1 && jred[2] < 0.1, "JPEG red sample: %v", jred)

	// sRGB->linear: 128/255 should be about 0.2158, not 0.502.
	gray := strings.concatenate({root, "gray.png"}, context.temp_allocator)
	defer os.remove(gray)
	tex_write(gray, TEX_PNG1)
	tg, okg, msgg := texture.texture_load(gray)
	testing.expectf(t, okg && tg.width == 1 && tg.height == 1, "gray PNG loads: %s", msgg)
	if okg {
		s := texture.sample(tg, {0.5, 0.5})
		testing.expectf(t, abs(s[0] - texture.srgb_to_linear(128.0 / 255.0)) < 0.002 && s[0] < 0.3, "sRGB linearised: %v", s[0])
		testing.expectf(t, tex_close(s, {s[0], s[0], s[0], 1}), "gray channels equal")
	}

	// Cache by resolved path.
	tp2, ok2, _ := texture.texture_load(png)
	testing.expectf(t, ok2 && tp2 == tp, "second load hits the cache")

	// Missing, bad and oversized images are refused cleanly.
	missing := strings.concatenate({root, "no-such.png"}, context.temp_allocator)
	bad := strings.concatenate({root, "bad.png"}, context.temp_allocator)
	defer os.remove(bad)
	_ = os.write_entire_file(bad, transmute([]u8)string("not an image at all"))
	if _, mok, mmsg := texture.texture_load(missing); testing.expect(t, !mok && mmsg != "", "missing file gives a message") {}
	if _, bok, bmsg := texture.texture_load(bad); testing.expect(t, !bok && bmsg != "", "bad file gives a message") {}
	wide := strings.concatenate({root, "wide.bmp"}, context.temp_allocator)
	defer os.remove(wide)
	large := tex_large_bmp()
	defer delete(large)
	_ = os.write_entire_file(wide, large)
	if _, wok, wmsg := texture.texture_load(wide); testing.expectf(t, !wok && strings.contains(wmsg, "large"), "oversized image refused: %s", wmsg) {}

	// --- OBJ mtllib map_Kd per group ---
	obj := strings.concatenate({root, "model.obj"}, context.temp_allocator)
	mtl := strings.concatenate({root, "model.mtl"}, context.temp_allocator)
	defer os.remove(obj); defer os.remove(mtl)
	_ = os.write_entire_file(obj, transmute([]u8)string("mtllib model.mtl\nusemtl mat\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"))
	_ = os.write_entire_file(mtl, transmute([]u8)string("newmtl mat\nmap_Kd a.png\n"))
	om, ook, omsg := meshio.load_obj(obj)
	defer scene.mesh_destroy(&om)
	testing.expectf(t, ook && len(om.group_images) == 1 && om.group_images[0] == "a.png", "OBJ reads map_Kd: %s (%v)", omsg, om.group_images)
	if ook {
		paths := texture.resolve_mesh_images(&om)
		testing.expectf(t, len(paths) == 1 && strings.has_suffix(paths[0], "a.png"), "OBJ texture resolves relative to the model")
		ot, otok, otmsg := texture.load_mesh_group(&om, 0)
		testing.expectf(t, otok && tex_close(texture.sample(ot, {0.25, 0.25}), red), "OBJ group texture loads: %s", otmsg)
	}

	// --- glTF side image and embedded images ---
	gltf := strings.concatenate({root, "side.gltf"}, context.temp_allocator)
	defer os.remove(gltf)
	side_json := `{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Tri"}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0},"material":0}]}],"materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}],"textures":[{"source":0}],"images":[{"uri":"a.png"}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],"buffers":[{"byteLength":36,"uri":"data:application/octet-stream;base64,` + TEX_POS + `"}]}`
	_ = os.write_entire_file(gltf, transmute([]u8)side_json)
	gm, gok, gmsg := meshio.load_gltf(gltf)
	defer scene.mesh_destroy(&gm)
	testing.expectf(t, gok && len(gm.group_images) == 1 && gm.group_images[0] == "a.png", "glTF side image uri in group_images: %s (%v)", gmsg, gm.group_images)
	if gok {
		gt, gtok, gtmsg := texture.load_mesh_group(&gm, 0)
		testing.expectf(t, gtok && tex_close(texture.sample(gt, {0.25, 0.25}), red), "glTF side texture loads: %s", gtmsg)
	}

	// Embedded data URI image.
	emb_json := strings.concatenate({`{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Tri"}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0},"material":0}]}],"materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}],"textures":[{"source":0}],"images":[{"uri":"data:image/png;base64,`, TEX_PNG22, `"}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],"buffers":[{"byteLength":36,"uri":"data:application/octet-stream;base64,`, TEX_POS, `"}]}`}, context.temp_allocator)
	em, eok, emsg := meshio.read_gltf_bytes(transmute([]u8)emb_json, "")
	defer scene.mesh_destroy(&em)
	testing.expectf(t, eok && len(em.group_images) == 1 && strings.has_prefix(em.group_images[0], "data:image/png;base64,"), "embedded data URI image: %s", emsg)
	if eok {
		et, etok, etmsg := texture.texture_load(em.group_images[0])
		testing.expectf(t, etok && tex_close(texture.sample(et, {0.25, 0.25}), red), "embedded data URI texture loads: %s", etmsg)
	}

	// Embedded bufferView image: positions (36 bytes) followed by a PNG in one data-URI buffer.
	png_bytes := tex_bytes(TEX_PNG22, context.temp_allocator)
	pos_bytes := tex_bytes(TEX_POS, context.temp_allocator)
	combined := make([dynamic]u8, context.temp_allocator)
	append(&combined, ..pos_bytes)
	img_off := len(combined)
	append(&combined, ..png_bytes)
	b64, _ := base64.encode(combined[:], base64.ENC_TABLE, context.temp_allocator)
	bv_json := strings.concatenate({`{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Tri"}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0},"material":0}]}],"materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}],"textures":[{"source":0}],"images":[{"bufferView":1,"mimeType":"image/png"}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":`, int_to_string(img_off), `,"byteLength":`, int_to_string(len(png_bytes)), `}],"buffers":[{"byteLength":`, int_to_string(len(combined)), `,"uri":"data:application/octet-stream;base64,`, b64, `"}]}`}, context.temp_allocator)
	bvm, bvok, bvmsg := meshio.read_gltf_bytes(transmute([]u8)bv_json, "")
	defer scene.mesh_destroy(&bvm)
	testing.expectf(t, bvok && len(bvm.group_images) == 1 && strings.has_prefix(bvm.group_images[0], "data:image/png;base64,"), "bufferView image becomes a data URI: %s", bvmsg)
	if bvok {
		bt, btok, btmsg := texture.texture_load(bvm.group_images[0])
		testing.expectf(t, btok && tex_close(texture.sample(bt, {0.25, 0.25}), red), "bufferView image loads: %s", btmsg)
	}

	// --- Quake game root and MD3 .skin resolution ---
	game := strings.concatenate({root, "game"}, context.temp_allocator)
	models := strings.concatenate({game, "/models"}, context.temp_allocator)
	players := strings.concatenate({models, "/players"}, context.temp_allocator)
	sarge := strings.concatenate({players, "/sarge"}, context.temp_allocator)
	_ = os.make_directory(game); _ = os.make_directory(models); _ = os.make_directory(players); _ = os.make_directory(sarge)
	defer os.remove(sarge); defer os.remove(players); defer os.remove(models); defer os.remove(game)
	model := strings.concatenate({sarge, "/upper.md3"}, context.temp_allocator)
	def_tga := strings.concatenate({sarge, "/default.tga"}, context.temp_allocator)
	only_png := strings.concatenate({sarge, "/only.png"}, context.temp_allocator)
	alt_png := strings.concatenate({sarge, "/alt.png"}, context.temp_allocator)
	skin := strings.concatenate({sarge, "/upper_default.skin"}, context.temp_allocator)
	defer os.remove(model); defer os.remove(def_tga); defer os.remove(only_png); defer os.remove(alt_png); defer os.remove(skin)
	_ = os.write_entire_file(model, transmute([]u8)string(""))
	tex_write(def_tga, TEX_TGA22)
	tex_write(only_png, TEX_PNG22)
	tex_write(alt_png, TEX_PNG22)
	qm: scene.Mesh
	append(&qm.groups, strings.clone("surface"))
	append(&qm.group_images, strings.clone("models/players/sarge/default"))
	qm.source = strings.clone(model)
	defer scene.mesh_destroy(&qm)
	quake.resolve_model_images(&qm)
	testing.expectf(t, len(qm.group_texture_paths) == 1 && strings.has_suffix(qm.group_texture_paths[0], "default.tga"), "Quake shader tries game root + .tga: %v", qm.group_texture_paths)
	paths_q := texture.resolve_mesh_images(&qm)
	testing.expectf(t, len(paths_q) == 1 && strings.has_suffix(paths_q[0], "default.tga"), "resolved Quake group path is used: %v", paths_q)
	qt, qtok, qtmsg := texture.load_mesh_group(&qm, 0)
	testing.expectf(t, qtok && tex_close(texture.sample(qt, {0.25, 0.25}), red), "Quake texture loads: %s", qtmsg)

	// No .tga/.jpg for 'only': falls back to .png; then .skin remaps to alt.png.
	delete(qm.group_images[0])
	qm.group_images[0] = strings.clone("models/players/sarge/only")
	quake.resolve_model_images(&qm)
	testing.expectf(t, len(qm.group_texture_paths) == 1 && strings.has_suffix(qm.group_texture_paths[0], "only.png"), "Quake shader falls back to .png: %v", qm.group_texture_paths)
	paths_png := texture.resolve_mesh_images(&qm)
	testing.expectf(t, len(paths_png) == 1 && strings.has_suffix(paths_png[0], "only.png"), "resolved fallback path is used: %v", paths_png)
	// Skin remap for group 'surface' from upper_default.skin, as Quake 3 names it.
	_ = os.write_entire_file(skin, transmute([]u8)string("surface,models/players/sarge/alt\n"))
	delete(qm.group_images[0])
	qm.group_images[0] = strings.clone("models/players/sarge/default")
	quake.resolve_model_images(&qm)
	testing.expectf(t, len(qm.group_texture_paths) == 1 && strings.has_suffix(qm.group_texture_paths[0], "alt.png"), "MD3 .skin overrides the shader: %v", qm.group_texture_paths)
	alt_paths := texture.resolve_mesh_images(&qm)
	testing.expectf(t, len(alt_paths) == 1 && strings.has_suffix(alt_paths[0], "alt.png"), "resolved .skin path is used: %v", alt_paths)
	testing.expectf(t, qm.group_images[0] == "models/players/sarge/default", "resolution keeps the original shader name: %v", qm.group_images[0])
	at, atok, atmsg := texture.load_mesh_group(&qm, 0)
	testing.expectf(t, atok && tex_close(texture.sample(at, {0.25, 0.25}), red), "Quake .skin texture loads: %s", atmsg)
}


// --- tex3: the viewport multiplies material colour by the group's picture ---

@(private="file")
tex3_quad_scene :: proc(image_path: string, material_color: scene.Vec3) -> (s: scene.Scene, w: int, h: int) {
	w, h = 128, 128
	m: scene.Mesh
	append(&m.positions, {-1, -1, 0}, {1, -1, 0}, {1, 1, 0}, {-1, 1, 0})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}, 0)
	append(&m.groups, strings.clone("face"))
	append(&m.group_images, strings.clone(image_path))
	mat := scene.add_material(&s, scene.Material{color = material_color, roughness = 1})
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 3, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.1, 0.2, 0.4}, horizon = {0.3, 0.4, 0.5}}
	append(&s.lights, scene.Light{dir = {0, 0, 1}, color = {1, 1, 1}})
	return s, w, h
}

@(test)
viewport_textured_quad_shows_picture_colours_and_plain_when_missing :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "odinray-tex3-quad")
	_ = os.make_directory(dir)
	root := strings.concatenate({dir, "/"}, context.temp_allocator)
	defer os.remove(root)
	img := strings.concatenate({root, "quad.png"}, context.temp_allocator)
	defer os.remove(img)
	tex_write(img, TEX_PNG22)

	s, w, h := tex3_quad_scene(img, {0.5, 0.5, 0.5})
	defer scene.destroy(&s)
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	// Pick centre pixels by projection of the four texture quadrant centres.
	for uv in ([4][2]f32{{0.25, 0.25}, {0.75, 0.25}, {0.25, 0.75}, {0.75, 0.75}}) {
		world := scene.Vec3{(uv.x * 2 - 1), (1 - uv.y * 2), 0}
		vp := raster.viewport_matrix(&s, f32(w) / f32(h))
		sp, _, ok := raster.project(vp, world, w, h)
		testing.expect(t, ok, "the quad projects")
		if !ok do continue
		x, y := int(sp[0]), int(sp[1])
		ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(w), (f32(y) + 0.5) / f32(h), f32(w) / f32(h))
		tt := -ray.origin.z / ray.dir.z
		p := ray.origin + ray.dir * tt
		u := (p.x + 1) * 0.5
		vv := (1 - p.y) * 0.5
		// Use the same picture through the raster cache's mesh group.
		mid := scene.Mesh_ID(1)
		tex, tok, _ := texture.load_mesh_group(scene.find_mesh(&s, mid), 0)
		testing.expect(t, tok && tex != nil, "the quad picture loads")
		if !tok do continue
		sc := texture.sample(tex, {u, vv})
		expected := maths.pack_rgb(scene.Vec3{0.5, 0.5, 0.5} * 1.16 * {sc[0], sc[1], sc[2]})
		got := v.color[y * w + x]
		testing.expectf(t, got == expected, "uv %v pixel %d,%d got %08x want %08x", uv, x, y, got, expected)
	}

	// Painting changes the pixels in place: the viewport must show the new ones.
	{
		m := scene.find_mesh(&s, scene.Mesh_ID(1))
		tex, tok, _ := texture.load_mesh_group(m, 0)
		if tok {
			centre_before := v.color[(h / 2) * w + w / 2]
			for i in 0 ..< len(tex.pixels) / 4 do tex.pixels[i * 4], tex.pixels[i * 4 + 1], tex.pixels[i * 4 + 2] = 0, 0, 255
			tex.version += 1
			m.version += 1
			raster.draw(&v, &s)
			centre := v.color[(h / 2) * w + w / 2]
			testing.expectf(t, centre != centre_before && centre & 0xFFFF00 == 0, "the viewport shows painted pixels: %08x", centre)
		}
	}

	// A group with no picture falls back to the plain shaded material colour.
	miss, mw, mh := tex3_quad_scene("missing-picture.png", {0.5, 0.5, 0.5})
	defer scene.destroy(&miss)
	mv := raster.target_make(mw, mh)
	defer raster.target_destroy(&mv)
	raster.draw(&mv, &miss)
	centre := mv.color[(mh / 2) * mw + mw / 2]
	plain := maths.pack_rgb(scene.Vec3{0.5, 0.5, 0.5} * 1.16)
	testing.expectf(t, centre == plain, "missing picture is plain material colour: %08x want %08x", centre, plain)
}

@(test)
viewport_textured_uv_is_perspective_correct :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "odinray-tex3-persp")
	_ = os.make_directory(dir)
	root := strings.concatenate({dir, "/"}, context.temp_allocator)
	defer os.remove(root)
	img := strings.concatenate({root, "quad.png"}, context.temp_allocator)
	defer os.remove(img)
	tex_write(img, TEX_PNG22)

	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	// A tilted quad: z = x, so its interpolation is strongly perspective.
	append(&m.positions, {-1, -1, -1}, {1, -1, 1}, {1, 1, 1}, {-1, 1, -1})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}, 0)
	append(&m.groups, strings.clone("face"))
	append(&m.group_images, strings.clone(img))
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Tilted", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = {0, 0, 1}, color = {1, 1, 1}})
	w, h := 128, 128
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	tex, tok, _ := texture.load_mesh_group(scene.find_mesh(&s, mid), 0)
	testing.expect(t, tok && tex != nil, "tilted picture loads")
	if !tok do return
	// Points right of center see a large affine-vs-perspective difference.
	for x in ([2]int{72, 100}) {
		y := 55
		ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(w), (f32(y) + 0.5) / f32(h), f32(w) / f32(h))
		den := ray.dir.z - ray.dir.x
		if abs(den) < 1e-8 do continue
		tt := (ray.origin.x - ray.origin.z) / den
		if tt <= 0 do continue
		p := ray.origin + ray.dir * tt
		u := (p.x + 1) * 0.5
		vv := (1 - p.y) * 0.5
		if u < 0.02 || u > 0.98 || vv < 0.02 || vv > 0.98 do continue
		sc := texture.sample(tex, {u, vv})
		// The tilted face's normal is (-1,0,1)/sqrt(2), so the sun contributes 1/sqrt(2).
		shade := 0.16 + 1 / math.sqrt_f32(2)
		expected := maths.pack_rgb(scene.Vec3{0.5, 0.5, 0.5} * shade * {sc[0], sc[1], sc[2]})
		got := v.color[y * w + x]
		testing.expectf(t, got == expected, "pixel %d,%d uv %v got %08x want %08x", x, y, [2]f32{u, vv}, got, expected)
	}
}


@(test)
viewport_uses_each_groups_own_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "odinray-tex3-groups")
	_ = os.make_directory(dir)
	root := strings.concatenate({dir, "/"}, context.temp_allocator)
	defer os.remove(root)
	img := strings.concatenate({root, "red.png"}, context.temp_allocator)
	defer os.remove(img)
	tex_write(img, TEX_PNG22)

	s: scene.Scene
	defer scene.destroy(&s)
	m: scene.Mesh
	visited := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}
	for x0, i in ([2]f32{-2, 1}) {
		base := u32(len(m.positions))
		append(&m.positions, {x0, -1, 0}, {x0 + 1, -1, 0}, {x0 + 1, 1, 0}, {x0, 1, 0})
		_ = scene.mesh_add_face(&m, {base, base + 1, base + 2, base + 3}, visited[:], u16(i))
	}
	append(&m.groups, strings.clone("painted"), strings.clone("bare"))
	append(&m.group_images, strings.clone(img), strings.clone("missing-groups-picture.png"))
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Two", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 6, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = {0, 0, 1}, color = {1, 1, 1}})
	w, h := 192, 96
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	tex, tok, _ := texture.load_mesh_group(scene.find_mesh(&s, mid), 0)
	testing.expect(t, tok && tex != nil, "the painted group's picture loads")
	if !tok do return
	vp := raster.viewport_matrix(&s, f32(w) / f32(h))
	for pair in ([2]struct{ world: scene.Vec3, painted: bool }{{{ -1.5, 0, 0 }, true}, {{ 1.5, 0, 0 }, false}}) {
		sp, _, ok := raster.project(vp, pair.world, w, h)
		testing.expect(t, ok, "group centre projects")
		if !ok do continue
		x, y := int(sp[0]), int(sp[1])
		ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(w), (f32(y) + 0.5) / f32(h), f32(w) / f32(h))
		tt := -ray.origin.z / ray.dir.z
		p := ray.origin + ray.dir * tt
		sc := [3]f32{1, 1, 1}
		if pair.painted {
			u := p.x - (pair.world.x - 0.5)
			vv := (1 - p.y) * 0.5
			samp := texture.sample(tex, {clamp(u, 0, 1), vv})
			sc = {samp[0], samp[1], samp[2]}
		}
		expected := maths.pack_rgb(scene.Vec3{0.5, 0.5, 0.5} * 1.16 * sc)
		got := v.color[y * w + x]
		testing.expectf(t, got == expected, "group painted=%v pixel got %08x want %08x", pair.painted, got, expected)
	}
}


@(test)
texture_cache_clear_invalidates_disposed_viewport_pictures :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "odinray-tex3-clear")
	_ = os.make_directory(dir)
	root := strings.concatenate({dir, "/"}, context.temp_allocator)
	defer os.remove(root)
	img := strings.concatenate({root, "quad.png"}, context.temp_allocator)
	defer os.remove(img)
	tex_write(img, TEX_PNG22)
	s, w, h := tex3_quad_scene(img, {0.5, 0.5, 0.5})
	defer scene.destroy(&s)
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	old := v.color[(h / 2) * w + w / 2]

	// Clear the global texture cache, replace the picture, bump the mesh and draw the same target.
	texture.texture_cache_clear()
	tex_write(img, TEX3_BLUE_PNG22)
	s.meshes[0].version += 1
	scene.touch(&s)
	raster.draw(&v, &s)
	got := v.color[(h / 2) * w + w / 2]
	// Centre pixel is uv (0.5,0.5) = all-blue after bilinear, scaled by white-ish material/light.
	blue := [3]f32{0, 0, 1}
	expected := maths.pack_rgb(scene.Vec3{0.5, 0.5, 0.5} * 1.16 * blue)
	testing.expectf(t, got != old && got == expected, "after cache clear the target redraws blue: old %08x got %08x want %08x", old, got, expected)
}

// The same picture in two files and embedded in a model is held once; when one of them is to be
// painted on, it gets its own.
@(test)
the_same_picture_is_held_once :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t)
	pixels := make([]u8, 8 * 4 * 4, context.temp_allocator)
	for &p, i in pixels do p = u8(i * 7) | 1
	made := texture.Texture{width = 8, height = 4, pixels = pixels}
	png, pok := texture.texture_png(&made)
	pixels[0] ~= 2
	other_png, ook := texture.texture_png(&made)
	testing.expect(t, pok && ook)
	at :: proc(dir, name: string) -> string { return strings.concatenate({dir, "/", name}, context.temp_allocator) }
	testing.expect(t, os.write_entire_file(at(dir, "one.png"), png) == nil && os.write_entire_file(at(dir, "two.png"), png) == nil && os.write_entire_file(at(dir, "other.png"), other_png) == nil)
	b64, _ := base64.encode(png, base64.ENC_TABLE, context.temp_allocator)

	one, _, _ := texture.texture_load(at(dir, "one.png"))
	two, _, _ := texture.texture_load(at(dir, "two.png"))
	inside, _, _ := texture.texture_load(strings.concatenate({"data:image/png;base64,", b64}, context.temp_allocator))
	other, _, _ := texture.texture_load(at(dir, "other.png"))
	if !testing.expect(t, one != nil && other != nil) do return
	testing.expect(t, one == two && one == inside, "one picture")
	testing.expect(t, other != one, "a pixel apart is another")

	testing.expect(t, texture.texture_keep(at(dir, "two.png")))
	two, _, _ = texture.texture_load(at(dir, "two.png"))
	again, _, _ := texture.texture_load(at(dir, "one.png"))
	testing.expect(t, two != one && two.painted && again == one && !one.painted, "the one to paint on is its own")
	// painting over a name leaves a picture others share
	texture.texture_load(at(dir, "one.png"))
	texture.texture_register_painted("embedded over", 1, 1, make([]u8, 4))
	testing.expect_value(t, one.pixels[1], u8(7))
}
