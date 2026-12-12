// SPDX-License-Identifier: MIT
// Self-tests for the viewport: ./build.sh test
package tests

import "core:math/linalg"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

@(test)
the_viewport_fills_its_target :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(64, 36)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.color[0] != 0 && v.color[len(v.color) - 1] != 0, "the sky is painted top to bottom")
}

project_point :: proc(c: scene.Camera, p: maths.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(c)
	proj := scene.camera_proj(c, f32(w) / f32(h))
	v4 := linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1})
	clip := linalg.matrix_mul_vector(proj, v4)
	if clip.w <= 1e-5 do return 0, 0, false
	nx := clip.x / clip.w
	ny := clip.y / clip.w
	return int((nx * 0.5 + 0.5) * f32(w)), int((0.5 - ny * 0.5) * f32(h)), true
}

@(test)
the_viewport_uses_the_ray_camera :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(320, 180)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)

	center := maths.Vec3{0, 1, 0}
	cx, cy, ok := project_point(s.camera, center, v.w, v.h)
	testing.expect(t, ok && cx >= 0 && cx < v.w && cy >= 0 && cy < v.h, "the sphere centre projects into the picture")
	if !ok do return
	u := (f32(cx) + 0.5) / f32(v.w)
	w := (f32(cy) + 0.5) / f32(v.h)
	ray := scene.camera_ray(s.camera, u, w, f32(v.w) / f32(v.h))
	to_center := center - ray.origin
	miss := maths.length(maths.cross(ray.dir, to_center))
	testing.expectf(t, miss < 0.06, "the pixel camera_ray at the projected centre misses by %.3f", miss)

	sphere := v.color[cy * v.w + cx]
	r := (sphere >> 16) & 0xff
	g := (sphere >> 8) & 0xff
	b := sphere & 0xff
	testing.expect(t, r > g + 20 && r > b + 20, "the sphere centre has the sphere's warm colour")

	// Just outside the silhouette, along the camera's right vector, must not be sphere.
	f := maths.normalize(s.camera.target - scene.camera_eye(s.camera))
	right := maths.normalize(maths.cross(f, {0, 1, 0}))
	ox, oy, ook := project_point(s.camera, center + right * 1.35, v.w, v.h)
	if ook && ox >= 0 && ox < v.w && oy >= 0 && oy < v.h {
		out := v.color[oy * v.w + ox]
		testing.expect(t, out != sphere, "just outside the sphere silhouette is not sphere colour")
	}

	// The ground is below the horizon; the top row is sky.
	top := v.color[0]
	testing.expect(t, ((top >> 8) & 0xff) > ((top >> 16) & 0xff), "the top row is sky")
	bottom := v.color[(v.h - 1) * v.w + v.w / 2]
	testing.expect(t, ((bottom >> 16) & 0xff) > 80 && ((bottom >> 8) & 0xff) > 80, "the ground is visible at the bottom")
}

@(test)
the_viewport_clips_a_ground_at_the_near_plane :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.camera.distance = 0.7
	s.camera.pitch = -0.2
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.color[(v.h - 1) * v.w + v.w / 2] != 0, "a close ground plane still fills the bottom")
}
