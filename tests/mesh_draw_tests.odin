// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for drawing mesh nodes in the viewport: ./build.sh test
package tests

import "core:math"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

@(test)
mesh_node_draws_and_outlines :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.25, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.9}, horizon = {0.8, 0.87, 0.95}}
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.3, 0.2}})
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	id := scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	non_sky := 0
	for p in v.color {
		if p != maths.pack_rgb(scene.sky_color(s.sky, {0, 0, -1})) do non_sky += 1
	}
	testing.expect(t, non_sky > 100, "the mesh covers pixels")
	raster.draw(&v, &s, id)
	outline := 0
	for p in v.color do if p == 0x00FFE040 do outline += 1
	testing.expect(t, outline > 5, "selecting the mesh draws its outline")
}

@(test)
mesh_box_uses_six_quads_as_twelve_triangles :: proc(t: ^testing.T) {
	s: scene.Scene
	mid := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	node := scene.Node{id = 1, kind = scene.Shape(scene.Mesh_Ref{mesh = mid}), xform = scene.IDENTITY}
	testing.expect(t, raster.shape_triangles(&s, &node) == 12, "six quads fan to twelve triangles")
	scene.destroy(&s)
}

@(test)
a_50k_triangle_mesh_draws :: proc(t: ^testing.T) {
	lat, lon := 160, 160
	m: scene.Mesh
	for j in 0 ..= lat {
		theta := math.PI * f32(j) / f32(lat)
		for i in 0 ..= lon {
			phi := math.PI * 2 * f32(i) / f32(lon)
			append(&m.positions, scene.Vec3{math.sin(theta) * math.cos(phi), math.cos(theta), math.sin(theta) * math.sin(phi)})
		}
	}
	for j in 0 ..< lat {
		for i in 0 ..< lon {
			a := u32(j * (lon + 1) + i)
			b := u32((j + 1) * (lon + 1) + i)
			c := u32((j + 1) * (lon + 1) + i + 1)
			d := u32(j * (lon + 1) + i + 1)
			_ = scene.mesh_add_face(&m, {a, b, c, d}, nil, 0, true)
		}
	}
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.3, 0.6, 0.8}})
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Sphere", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.25, distance = 3, fov_y = math.to_radians_f32(45)}
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	non_sky := 0
	for p in v.color do if p != maths.pack_rgb(scene.sky_color(s.sky, {0, 0, -1})) do non_sky += 1
	testing.expect(t, non_sky > 100, "the 50k triangle mesh draws")
}

@(test)
a_50k_mesh_draws_at_viewport_size :: proc(t: ^testing.T) {
	lat, lon := 160, 160
	m: scene.Mesh
	for j in 0 ..= lat {
		theta := math.PI * f32(j) / f32(lat)
		for i in 0 ..= lon {
			phi := math.PI * 2 * f32(i) / f32(lon)
			append(&m.positions, scene.Vec3{math.sin(theta) * math.cos(phi), math.cos(theta), math.sin(theta) * math.sin(phi)})
		}
	}
	for j in 0 ..< lat {
		for i in 0 ..< lon {
			a := u32(j * (lon + 1) + i)
			b := u32((j + 1) * (lon + 1) + i)
			c := u32((j + 1) * (lon + 1) + i + 1)
			d := u32(j * (lon + 1) + i + 1)
			_ = scene.mesh_add_face(&m, {a, b, c, d}, nil, 0, true)
		}
	}
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.3, 0.6, 0.8}})
	mid := scene.add_mesh(&s, m)
	_ = scene.add_node(&s, "Sphere", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.25, distance = 3, fov_y = math.to_radians_f32(45)}
	defer scene.destroy(&s)
	v := raster.target_make(960, 540)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	non_sky := 0
	for p in v.color do if p != maths.pack_rgb(scene.sky_color(s.sky, {0, 0, -1})) do non_sky += 1
	testing.expect(t, non_sky > 1000, "the 50k triangle mesh draws at viewport size")
}

@(test)
flipped_mesh_face_draws_lit_from_behind :: proc(t: ^testing.T) {
	luma :: proc(p: u32) -> f32 { return f32((p >> 16) & 0xff) + f32((p >> 8) & 0xff) + f32(p & 0xff) }
	// A face seen from behind is lit as its front would be (working view): a flipped quad facing
	// the camera, and a lathe-like top whose face points down while the eye looks from above.
	for top in ([2]bool{false, true}) {
		s: scene.Scene
		s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0.9 if top else 0, distance = 5, fov_y = math.to_radians_f32(45)}
		s.sky = scene.Sky{top = {0.3, 0.5, 0.9}, horizon = {0.8, 0.87, 0.95}}
		mat := scene.add_material(&s, scene.Material{color = {0.8, 0.5, 0.25}})
		m: scene.Mesh
		if top {
			append(&m.positions, scene.Vec3{-1, 0, 1}, scene.Vec3{1, 0, 1}, scene.Vec3{1, 0, -1}, scene.Vec3{-1, 0, -1})
		} else {
			append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
		}
		_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
		mid := scene.add_mesh(&s, m)
		_ = scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
		defer scene.destroy(&s)
		v := raster.target_make(160, 90)
		defer raster.target_destroy(&v)
		raster.draw(&v, &s)
		front := v.color[45 * 160 + 80]
		testing.expect(t, scene.mesh_flip_face(scene.find_mesh(&s, mid), 0), "the face flips")
		raster.draw(&v, &s)
		back := v.color[45 * 160 + 80]
		testing.expectf(t, abs(luma(back) - luma(front)) <= 6, "top %v: the back is lit as the front was: front %08x back %08x", top, front, back)
		testing.expectf(t, luma(back) > 150, "top %v: and is not black: %08x", top, back)
	}
}
