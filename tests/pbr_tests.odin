// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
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
import "src:trace"

@(private)
PBR_PNG_ALPHA :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEklEQVR4nGP8zwAG/5kgNAMDABsbAgIVTXMBAAAAAElFTkSuQmCC"
@(private)
PBR_TGA_ALPHA :: "AAACAAAAAAAAAAAAAgACACAIAAD/AAAA//8AAP8AAAD//wAAAAAAAAAAVFJVRVZJU0lPTi1YRklMRS4A"

@(private)
pbr_put_f32 :: proc(buf: ^[dynamic]u8, v: f32) {
	u := transmute(u32)v
	append(buf, u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24))
}

@(private)
pbr_put_u32 :: proc(buf: ^[dynamic]u8, u: u32) {
	append(buf, u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24))
}

@(private)
pbr_quad_gltf :: proc(image_b64: string, factor: [3]f32, mask: bool, cutoff: f32) -> string {
	buf: [dynamic]u8
	buf.allocator = context.temp_allocator
	// positions: (-1,-1,0),(1,-1,0),(1,1,0),(-1,1,0)
	for p in ([4][3]f32{{-1,-1,0},{1,-1,0},{1,1,0},{-1,1,0}}) {
		pbr_put_f32(&buf, p[0]); pbr_put_f32(&buf, p[1]); pbr_put_f32(&buf, p[2])
	}
	// uvs: left column transparent, right column red; v=0 at the top.
	for uv in ([4][2]f32{{0,1},{1,1},{1,0},{0,0}}) {
		pbr_put_f32(&buf, uv[0]); pbr_put_f32(&buf, uv[1])
	}
	for idx in ([6]u32{0,1,2,0,2,3}) do pbr_put_u32(&buf, idx)
	b64, _ := base64.encode(buf[:], base64.ENC_TABLE, context.temp_allocator)
	// Build the material string without float formatting brace issues.
	mb := strings.builder_make(context.temp_allocator)
	strings.write_string(&mb, `{"pbrMetallicRoughness":{"baseColorFactor":[`)
	write_f32 :: proc(b: ^strings.Builder, v: f32) {
		// Use the runtime formatter through a small decimal representation.
		x := int(v * 1000 + 0.5)
		whole := x / 1000
		frac := x % 1000
		strings.write_int(b, whole)
		strings.write_byte(b, '.')
		strings.write_int(b, frac / 100)
		strings.write_int(b, (frac / 10) % 10)
		strings.write_int(b, frac % 10)
	}
	write_f32(&mb, factor[0]); strings.write_byte(&mb, ','); write_f32(&mb, factor[1]); strings.write_byte(&mb, ','); write_f32(&mb, factor[2])
	strings.write_string(&mb, `],"baseColorTexture":{"index":0}}`)
	if mask {
		strings.write_string(&mb, `,"alphaMode":"MASK","alphaCutoff":`)
		write_f32(&mb, cutoff)
	}
	strings.write_byte(&mb, '}')
	json := strings.concatenate({`{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Quad"}],"meshes":[{"name":"Quad","primitives":[{"attributes":{"POSITION":0,"TEXCOORD_0":1},"indices":2,"material":0}]}],"materials":[`,
		strings.to_string(mb), `],"textures":[{"source":0}],"images":[{"uri":"data:image/png;base64,`,
		image_b64, `"}],"accessors":[{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3"},{"bufferView":1,"componentType":5126,"count":4,"type":"VEC2"},{"bufferView":2,"componentType":5125,"count":6,"type":"SCALAR"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":48},{"buffer":0,"byteOffset":48,"byteLength":32},{"buffer":0,"byteOffset":80,"byteLength":24}],"buffers":[{"byteLength":104,"uri":"data:application/octet-stream;base64,`,
		b64, `"}]}`}, context.temp_allocator)
	return json
}

@(private)
pbr_render_mesh :: proc(m: scene.Mesh, color: scene.Vec3) -> (s: scene.Scene, out: []u32) {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.785398}
	s.sky = scene.Sky{top = {0, 0, 0}, horizon = {0, 0, 0}}
	append(&s.lights, scene.Light{dir = maths.normalize({0, 0, 1}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = color, roughness = 1})
	mid := scene.add_mesh(&s, m)
	scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	out = make([]u32, 64 * 64)
	r := trace.make_renderer(64, 64, false, true, 1)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	trace.resolve(&r, out)
	trace.destroy(&r)
	return
}

@(private)
pbr_pixel :: proc(out: []u32, s: ^scene.Scene, p: maths.Vec3) -> [3]u32 {
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, 1), scene.camera_view(s.camera))
	xy, _, _ := raster.project(vp, p, 64, 64)
	c := out[int(xy.y) * 64 + int(xy.x)]
	return {(c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff}
}

@(test)
gltf_reads_base_color_factor_and_alpha_mask :: proc(t: ^testing.T) {
	json := pbr_quad_gltf(PBR_PNG_ALPHA, {0.25, 0.5, 0.75}, true, 0.25)
	m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)json, "")
	defer scene.mesh_destroy(&m)
	testing.expectf(t, ok, "glTF with material loads: %s", msg)
	if !ok do return
	testing.expectf(t, m.has_import_color, "baseColorFactor recorded")
	c := meshio.import_color(m)
	testing.expectf(t, abs(c.x - 0.25) < 1e-4 && abs(c.y - 0.5) < 1e-4 && abs(c.z - 0.75) < 1e-4, "baseColorFactor becomes material colour: %v", c)
	testing.expectf(t, len(m.group_alpha_cutoff) == 1 && abs(m.group_alpha_cutoff[0] - 0.25) < 1e-4, "MASK alphaCutoff recorded: %v", m.group_alpha_cutoff)

	// Opaque materials keep the importer's fallback colour and have no cutoff.
	json2 := pbr_quad_gltf(PBR_PNG_ALPHA, {1, 1, 1}, false, 0.5)
	m2, ok2, msg2 := meshio.read_gltf_bytes(transmute([]u8)json2, "")
	defer scene.mesh_destroy(&m2)
	testing.expectf(t, ok2, "opaque glTF loads: %s", msg2)
	if ok2 do testing.expectf(t, len(m2.group_alpha_cutoff) == 1 && m2.group_alpha_cutoff[0] == 0, "OPAQUE has no cutout: %v", m2.group_alpha_cutoff)
}

@(test)
alpha_cutout_hides_transparent_texels_in_trace :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()

	// glTF alphaMode MASK: left half transparent, right half red.
	json := pbr_quad_gltf(PBR_PNG_ALPHA, {1, 1, 1}, true, 0.5)
	im, iok, imsg := meshio.read_gltf_bytes(transmute([]u8)json, "")
	testing.expectf(t, iok, "masked glTF loads: %s", imsg)
	if iok {
		s, out := pbr_render_mesh(im, meshio.import_color(im))
		defer scene.destroy(&s)
		defer delete(out)
		left := pbr_pixel(out, &s, {-0.5, 0.5, 0})
		right := pbr_pixel(out, &s, {0.5, 0.5, 0})
		testing.expectf(t, left[0] < 40 && left[1] < 40 && left[2] < 40, "masked transparent left lets the sky through: %v", left)
		testing.expectf(t, right[0] > 150 && right[1] < 100 && right[2] < 100, "masked opaque right paints the texture: %v", right)
	}

	// Quake shader skin: transparent TGA pixels alpha-test even without glTF metadata.
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	game := strings.concatenate({tmp, "/odinray-pbr-game"}, context.temp_allocator)
	models := strings.concatenate({game, "/models"}, context.temp_allocator)
	players := strings.concatenate({models, "/players"}, context.temp_allocator)
	skin_dir := strings.concatenate({players, "/test"}, context.temp_allocator)
	_ = os.make_directory(game); _ = os.make_directory(models); _ = os.make_directory(players); _ = os.make_directory(skin_dir)
	defer os.remove(skin_dir); defer os.remove(players); defer os.remove(models); defer os.remove(game)
	model := strings.concatenate({skin_dir, "/lower.md3"}, context.temp_allocator)
	tex_path := strings.concatenate({skin_dir, "/default.tga"}, context.temp_allocator)
	scripts := strings.concatenate({game, "/scripts"}, context.temp_allocator)
	shader := strings.concatenate({scripts, "/test.shader"}, context.temp_allocator)
	_ = os.make_directory(scripts)
	defer os.remove(model); defer os.remove(tex_path); defer os.remove(scripts); defer os.remove(shader)
	_ = os.write_entire_file(model, transmute([]u8)string(""))
	tdata, derr := base64.decode(PBR_TGA_ALPHA, base64.DEC_TABLE, context.temp_allocator)
	testing.expect(t, derr == nil && os.write_entire_file(tex_path, tdata) == nil, "transparent TGA written")
	_ = os.write_entire_file(shader, transmute([]u8)string("models/players/test/default\n{\n  {\n    map models/players/test/default.tga\n    alphaFunc GE128\n  }\n}\n"))

	qm: scene.Mesh
	qm.source = strings.clone(model)
	append(&qm.positions, {-1,-1,0}, {1,-1,0}, {1,1,0}, {-1,1,0})
	_ = scene.mesh_add_face(&qm, {0,1,2,3}, [][2]f32{{0,1},{1,1},{1,0},{0,0}}, 0)
	append(&qm.groups, strings.clone("surface"))
	append(&qm.group_images, strings.clone("models/players/test/default"))
	quake.mesh_shader_cutouts(&qm)   // as loading the model does
	quake.resolve_model_images(&qm)
	qs, qout := pbr_render_mesh(qm, {1, 1, 1})
	defer scene.destroy(&qs)
	defer delete(qout)
	qleft := pbr_pixel(qout, &qs, {-0.5, 0.5, 0})
	qright := pbr_pixel(qout, &qs, {0.5, 0.5, 0})
	testing.expectf(t, qleft[0] < 40 && qleft[1] < 40 && qleft[2] < 40, "Quake transparent TGA pixel is cut out: %v", qleft)
	testing.expectf(t, qright[0] > 150 && qright[1] < 100 && qright[2] < 100, "Quake opaque TGA pixel paints the texture: %v", qright)
}
