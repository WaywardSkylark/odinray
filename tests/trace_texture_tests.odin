// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:texture"
import "src:trace"

@(private)
trace_tex_quad :: proc(image: string, material: scene.Material) -> (scene.Scene, []u32, bool) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.785398}
	s.sky = scene.Sky{top = {0, 0, 0}, horizon = {0, 0, 0}}
	append(&s.lights, scene.Light{dir = maths.normalize({0, 0, 1}), color = {1, 1, 1}})
	mat := scene.add_material(&s, material)
	m: scene.Mesh
	append(&m.positions, {-1,-1,0}, {1,-1,0}, {1,1,0}, {-1,1,0})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, [][2]f32{{0,1},{1,1},{1,0},{0,0}}, 0)
	append(&m.groups, strings.clone("quad"))
	append(&m.group_images, strings.clone(image))
	mid := scene.add_mesh(&s, m)
	scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	W :: 64
	H :: 64
	out := make([]u32, W * H)
	r := trace.make_renderer(W, H, false, true, 1)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	trace.resolve(&r, out)
	trace.destroy(&r)
	return s, out, true
}

@(private)
trace_tex_pixel :: proc(out: []u32, s: ^scene.Scene, p: maths.Vec3) -> [3]u32 {
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, 1), scene.camera_view(s.camera))
	xy, _, _ := raster.project(vp, p, 64, 64)
	c := out[int(xy.y) * 64 + int(xy.x)]
	return {(c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff}
}

@(test)
textured_quad_renders_the_picture_colours :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	path := strings.concatenate({tmp, "/odinray-trace-texture.png"}, context.temp_allocator)
	defer os.remove(path)
	data, derr := base64.decode(TEX_PNG22, base64.DEC_TABLE, context.temp_allocator)
	testing.expect(t, derr == nil && os.write_entire_file(path, data) == nil, "texture file written")

	s, out, _ := trace_tex_quad(path, scene.Material{color = {1, 1, 1}, roughness = 1})
	defer scene.destroy(&s)
	defer delete(out)
	// Image top row is red, green; bottom row blue, white.
	red := trace_tex_pixel(out, &s, {-0.5, 0.5, 0})
	green := trace_tex_pixel(out, &s, {0.5, 0.5, 0})
	blue := trace_tex_pixel(out, &s, {-0.5, -0.5, 0})
	white := trace_tex_pixel(out, &s, {0.5, -0.5, 0})
	testing.expectf(t, red[0] > 150 && red[1] < 100 && red[2] < 100, "red quarter: %v", red)
	testing.expectf(t, green[1] > 150 && green[0] < 100 && green[2] < 100, "green quarter: %v", green)
	testing.expectf(t, blue[2] > 150 && blue[0] < 100 && blue[1] < 100, "blue quarter: %v", blue)
	testing.expectf(t, white[0] > 150 && white[1] > 150 && white[2] > 150, "white quarter: %v", white)

	// Missing picture falls back to the plain material colour.
	s2, out2, _ := trace_tex_quad("/no/such/odinray-missing.png", scene.Material{color = {0.9, 0.15, 0.1}, roughness = 1})
	defer scene.destroy(&s2)
	defer delete(out2)
	plain := trace_tex_pixel(out2, &s2, {-0.5, 0.5, 0})
	testing.expectf(t, plain[0] > 200 && plain[1] > 60 && plain[1] < 160 && plain[2] < 130, "missing picture keeps the material colour: %v", plain)
}
