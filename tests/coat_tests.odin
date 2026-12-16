// SPDX-License-Identifier: GPL-2.0-or-later
// A clear coat on opaque non-metals with an index of refraction: they reflect, others stay matte.
package tests

import "core:testing"
import "src:scene"
import "src:trace"

@(private)
coat_render :: proc(ior: f32) -> u32 {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 3, fov_y = 0.6}
	s.sky = scene.Sky{top = {1, 1, 1}, horizon = {1, 1, 1}}
	mat := scene.add_material(&s, scene.Material{color = {0.01, 0.01, 0.01}, roughness = 0, ior = ior})
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
	out := make([]u32, 32 * 32)
	defer delete(out)
	r := trace.make_renderer(32, 32, false, true, 1)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	trace.resolve(&r, out)
	trace.destroy(&r)
	return out[16 * 32 + 16]   // the middle of the ball, facing the camera
}

@(test)
coat_makes_black_glossy_surfaces_reflect :: proc(t: ^testing.T) {
	matte := coat_render(0)
	glossy := coat_render(1.5)
	testing.expectf(t, (glossy & 0xff) > (matte & 0xff) + 20, "a coated black ball reflects the white sky: matte %x, coated %x", matte, glossy)
}
