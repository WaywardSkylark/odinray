// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the viewport: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:terrain"
import "src:trace"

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

	// The top row is exactly the sky for the camera ray through its centre; the bottom is real ground.
	top_ray := scene.camera_ray(s.camera, 0.5, 0.5 / f32(v.h), f32(v.w) / f32(v.h))
	top_sky := maths.pack_rgb(scene.sky_color(s.sky, top_ray.dir))
	testing.expect(t, v.color[v.w / 2] == top_sky, "the top row is the sky")
	bottom_ray := scene.camera_ray(s.camera, 0.5, 1 - 0.5 / f32(v.h), f32(v.w) / f32(v.h))
	bottom_sky := maths.pack_rgb(scene.sky_color(s.sky, bottom_ray.dir))
	bottom := v.color[(v.h - 1) * v.w + v.w / 2]
	testing.expect(t, bottom != bottom_sky, "the bottom is not sky")
	testing.expect(t, ((bottom >> 8) & 0xff) > ((bottom >> 0) & 0xff), "the bottom is the green-ish ground")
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
	ray := scene.camera_ray(s.camera, 0.5, 1 - 0.5 / f32(v.h), f32(v.w) / f32(v.h))
	sky := maths.pack_rgb(scene.sky_color(s.sky, ray.dir))
	testing.expect(t, v.color[(v.h - 1) * v.w + v.w / 2] != sky, "a close ground plane still fills the bottom")
}

@(test)
the_viewport_culls_rotated_plane_correctly :: proc(t: ^testing.T) {
	s := scene.default_scene()
	for n in s.nodes do delete(n.name)   // the scene owns its names; clear alone would leak them
	clear(&s.nodes)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.4, 0.2}})
	id := scene.add_node(&s, "Rotated", scene.Shape(scene.Plane{}), {0, 1, 0}, mat)
	s.nodes[int(id) - 1].xform.rotation = linalg.quaternion_from_euler_angle_x_f32(math.to_radians_f32(-90))
	scene.touch(&s)
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	// The plane is vertical and faces the camera; its centre must not be sky.
	centre := v.color[(v.h / 2) * v.w + v.w / 2]
	ray := scene.camera_ray(s.camera, 0.5, 0.5, f32(v.w) / f32(v.h))
	sky := maths.pack_rgb(scene.sky_color(s.sky, ray.dir))
	testing.expectf(t, centre != sky, "a rotated plane is not culled or left as sky (centre=%x sky=%x)", centre, sky)
}

@(test)
the_viewport_rejects_geometry_beyond_far :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.camera.distance = 2000
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	ray := scene.camera_ray(s.camera, 0.5, 0.5, f32(v.w) / f32(v.h))
	sky := maths.pack_rgb(scene.sky_color(s.sky, ray.dir))
	testing.expect(t, v.color[(v.h / 2) * v.w + v.w / 2] == sky, "a sphere beyond FAR is not drawn")
}

@(test)
six_spheres_fit_without_overrunning_tessellation :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.3, 0.3, 0.8}})
	for i in 0 ..< 5 {
		scene.add_node(&s, "Extra", scene.Shape(scene.Sphere{radius = 0.4}), {f32(i) - 2, 2, 0}, mat)
	}
	v := raster.target_make(64, 36)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.color[0] != 0, "many spheres return a picture")
}

shape_scene :: proc(kind: scene.Shape) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.9, 0.2, 0.15}})
	scene.add_node(&s, "Shape", kind, {0, 1, 0}, mat)
	return s
}

shape_centre_and_sky :: proc(s: ^scene.Scene, v: ^raster.Target) -> (centre: u32, sky: u32, x, y: int, ok: bool) {
	x, y, ok = project_point(s.camera, {0, 1, 0}, v.w, v.h)
	if !ok do return
	centre = v.color[y * v.w + x]
	ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(v.w), (f32(y) + 0.5) / f32(v.h), f32(v.w) / f32(v.h))
	sky = maths.pack_rgb(scene.sky_color(s.sky, ray.dir))
	return
}

outside_is_sky :: proc(s: ^scene.Scene, v: ^raster.Target, distance: f32) -> bool {
	f := maths.normalize(s.camera.target - scene.camera_eye(s.camera))
	right := maths.normalize(maths.cross(f, {0, 1, 0}))
	x, y, ok := project_point(s.camera, {0, 1, 0} + right * distance, v.w, v.h)
	if !ok || x < 0 || x >= v.w || y < 0 || y >= v.h do return false
	ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(v.w), (f32(y) + 0.5) / f32(v.h), f32(v.w) / f32(v.h))
	return v.color[y * v.w + x] == maths.pack_rgb(scene.sky_color(s.sky, ray.dir))
}

@(test)
the_viewport_draws_a_box :: proc(t: ^testing.T) {
	s := shape_scene(scene.Shape(scene.Box{size = {2, 2, 2}}))
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	centre, sky, x, y, ok := shape_centre_and_sky(&s, &v)
	testing.expect(t, ok && centre != sky, "the box centre is not sky")
	if ok do testing.expect(t, ((centre >> 16) & 0xff) > ((centre >> 8) & 0xff), "the centre has the box colour")
	_ = x
	_ = y
	testing.expect(t, outside_is_sky(&s, &v, 2.0), "just outside the box is sky")
}

@(test)
the_viewport_draws_a_cylinder :: proc(t: ^testing.T) {
	s := shape_scene(scene.Shape(scene.Cylinder{radius = 1, height = 2}))
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	centre, sky, _, _, ok := shape_centre_and_sky(&s, &v)
	testing.expect(t, ok && centre != sky, "the cylinder centre is not sky")
	testing.expect(t, outside_is_sky(&s, &v, 1.4), "just outside the cylinder is sky")
}

@(test)
the_viewport_draws_a_torus_and_its_hole :: proc(t: ^testing.T) {
	s := shape_scene(scene.Shape(scene.Torus{major = 1.5, minor = 0.4}))
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	warm := 0
	for p in v.color {
		if ((p >> 16) & 0xff) > ((p >> 8) & 0xff) + 20 do warm += 1
	}
	testing.expect(t, warm > 50, "the torus body is visible")
	testing.expect(t, outside_is_sky(&s, &v, 2.15), "just outside the torus is sky")
	s.camera.pitch = 1.45
	raster.draw(&v, &s)
	hole, hole_sky, _, _, hok := shape_centre_and_sky(&s, &v)
	testing.expect(t, hok && hole == hole_sky, "the torus hole shows sky from above")
}

@(test)
a_stretched_sphere_is_drawn :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].xform.scale = {1, 3, 1}
	scene.touch(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	centre, sky, _, _, ok := shape_centre_and_sky(&s, &v)
	testing.expect(t, ok && centre != sky, "a sphere scaled 1,3,1 still renders")
}

@(test)
selection_halo_is_outside_the_shape_and_optional :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s, 0)
	plain := make([]u32, len(v.color))
	defer delete(plain)
	copy(plain, v.color)
	raster.draw(&v, &s, 2)
	n := 0
	for p, i in v.color {
		halo := p == raster.HALO_LIGHT || p == raster.HALO_DARK
		if halo && p != plain[i] {
			n += 1
			testing.expect(t, v.ids[i] != 2, "the halo never paints over the selected shape itself")
		}
		if !halo do testing.expect(t, p == plain[i], "the halo changes no pixel to any other colour")
	}
	testing.expect(t, n > 10, "the selected sphere has a halo")
	raster.draw(&v, &s, 0)
	for p, i in v.color do testing.expect(t, p == plain[i], "nothing is haloed without a selection")
}

@(test)
hundred_tori_all_reach_the_triangle_buffer :: proc(t: ^testing.T) {
	s := shape_scene(scene.Shape(scene.Torus{major = 0.7, minor = 0.2}))
	defer scene.destroy(&s)
	for i in 0 ..< 99 {
		scene.add_node(&s, "T", scene.Shape(scene.Torus{major = 0.7, minor = 0.2}), {0, 1, 0}, 0)
	}
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, len(v.tris) >= 100 * 24 * 12 * 2, "the triangle buffer grew for 100 tori")
	warm := 0
	for p in v.color do if ((p >> 16) & 0xff) > ((p >> 8) & 0xff) + 20 do warm += 1
	testing.expect(t, warm > 10, "the last torus is visible")
}

@(test)
the_horizon_is_straight :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(320, 180)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	min_row, max_row := 10000, -1
	for x in 0 ..< v.w {
		if x > 100 && x < 220 do continue
		for y in 0 ..< v.h {
			p := v.color[y * v.w + x]
			// The ground is green-dominant; the sky is blue-dominant.
			if ((p >> 0) & 0xff) < ((p >> 8) & 0xff) {
				min_row = min(min_row, y)
				max_row = max(max_row, y)
				break
			}
		}
	}
	testing.expect(t, max_row >= min_row && max_row - min_row <= 1, "the ground/sky line is one straight row")
}

@(test)
smooth_sphere_has_no_facet_steps_inside :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(320, 180)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	max_step := 0
	for y in 2 ..< v.h - 2 {
		for x in 2 ..< v.w - 2 {
			p := v.color[y * v.w + x]
			if ((p >> 16) & 0xff) <= ((p >> 8) & 0xff) + 10 do continue
			all_warm := true
			for dy in -2 ..= 2 do for dx in -2 ..= 2 {
				q := v.color[(y + dy) * v.w + x + dx]
				if ((q >> 16) & 0xff) <= ((q >> 8) & 0xff) + 10 do all_warm = false
			}
			if !all_warm do continue
			dirs := [4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
			for d in dirs {
				nx, ny := d[0], d[1]
				q := v.color[(y + ny) * v.w + x + nx]
				d := abs(int((p >> 16) & 0xff) - int((q >> 16) & 0xff))
				d = max(d, abs(int((p >> 8) & 0xff) - int((q >> 8) & 0xff)))
				d = max(d, abs(int(p & 0xff) - int(q & 0xff)))
				max_step = max(max_step, d)
			}
		}
	}
	testing.expectf(t, max_step <= 32, "smooth sphere neighbours differ by at most 32 (got %d)", max_step)
}

@(test)
closed_shapes_cull_back_faces :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.triangles_submitted > 0, "there are triangles")
	testing.expect(t, v.triangles_drawn < v.triangles_submitted, "some closed-shape triangles are culled")
}

@(test)
flat_ground_and_box_match_main_picture :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 0.8 0 yaw 0.5 pitch 0.45 distance 9 fov 45
sky top 0.35 0.55 0.9 horizon 0.8 0.87 0.95
light sun dir 0.5 0.8 0.3 color 1 0.97 0.9
material color 0.55 0.6 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.25 0.45 0.85 roughness 0.6 metal 0 ior 0 transmission 0 emission 0 0 0
node "Ground" plane
  material 0
node "Box" box size 1.6 1.6 1.6
  position 0 0.8 0
  rotation 0 0.3 0 0.954
  material 1
`
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	defer scene.destroy(&s)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "the flat test scene reads")
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	h: u64 = 1469598103934665603
	for p in v.color do h = (h ~ u64(p)) * 0x100000001B3
	testing.expectf(t, h == 0xe6fae91af45ea9e2, "flat ground/box match main's pixels (hash %x)", h)
}

@(test)
box_corner_shows_three_face_shades :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 0.8 0 yaw 0.8 pitch 0.45 distance 8 fov 45
sky top 0.35 0.55 0.9 horizon 0.8 0.87 0.95
light sun dir 0.5 0.8 0.3 color 1 0.97 0.9
material color 0.25 0.45 0.85 roughness 0.6 metal 0 ior 0 transmission 0 emission 0 0 0
node "Box" box size 1.6 1.6 1.6
  position 0 0.8 0
  material 0
`
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	defer scene.destroy(&s)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "the box test scene reads")
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	shades: [8]u32
	n := 0
	for p in v.color {
		if ((p >> 16) & 0xff) > 180 do continue
		found := false
		for i in 0 ..< n do if shades[i] == p do found = true
		if !found && n < len(shades) {
			shades[n] = p
			n += 1
		}
	}
	testing.expectf(t, n >= 3, "a corner-on box has three face shades (got %d)", n)
}

terrain_test_scene :: proc(res: int, size: maths.Vec3) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0.5, 0}, yaw = 0.6, pitch = 0.45, distance = 7, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.3, 0.55, 0.3}})
	samples := terrain.generate(res, 7, 0.5)
	scene.add_node(&s, "Terrain", scene.Shape(scene.Heightfield{res = {res, res}, samples = samples, size = size}), {0, 0, 0}, mat)
	return s
}

@(test)
heightfield_draws_and_high_is_above_low :: proc(t: ^testing.T) {
	s := terrain_test_scene(65, {8, 2, 8})
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	non_sky := 0
	for p in v.color do if ((p >> 8) & 0xff) > ((p >> 16) & 0xff) + 10 do non_sky += 1
	testing.expect(t, non_sky > 100, "the terrain covers some pixels")
	hf := s.nodes[0].kind.(scene.Shape).(scene.Heightfield)
	lo, hi := 0, 0
	for h, i in hf.samples {
		if h < hf.samples[lo] do lo = i
		if h > hf.samples[hi] do hi = i
	}
	pix := proc(hf: scene.Heightfield, index: int) -> maths.Vec3 {
		x := index % hf.res[0]
		z := index / hf.res[0]
		return {(f32(x) / f32(hf.res[0] - 1) - 0.5) * hf.size.x, hf.samples[index] * hf.size.y, (f32(z) / f32(hf.res[1] - 1) - 0.5) * hf.size.z}
	}
	_, y_hi, ok1 := project_point(s.camera, pix(hf, hi), v.w, v.h)
	_, y_lo, ok2 := project_point(s.camera, pix(hf, lo), v.w, v.h)
	testing.expect(t, ok1 && ok2 && y_hi < y_lo, "the highest sample is above the lowest on screen")
}

@(test)
heightfield_513_is_capped :: proc(t: ^testing.T) {
	s := terrain_test_scene(513, {10, 2, 10})
	defer scene.destroy(&s)
	v := raster.target_make(96, 54)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.triangles_submitted > 0, "the 513 terrain draws")
	testing.expect(t, v.triangles_submitted <= 20000, "the 513 terrain triangle count is capped")
}

flat_shade_scene :: proc(hfield: bool) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0.5, 0}, yaw = 0.6, pitch = 0.45, distance = 7, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.55, 0.4}), color = {1, 0.96, 0.88}})
	mat := scene.add_material(&s, scene.Material{color = {0.47, 0.56, 0.36}, roughness = 1})
	if hfield {
		samples := make([]f32, 17 * 17)
		for &v in samples do v = 0.2
		scene.add_node(&s, "Flat", scene.Shape(scene.Heightfield{res = {17, 17}, samples = samples, size = {8, 2, 8}}), {0, 0, 0}, mat)
	} else {
		scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	}
	return s
}

@(test)
flat_terrain_has_the_plane_shade :: proc(t: ^testing.T) {
	plane := flat_shade_scene(false)
	defer scene.destroy(&plane)
	field := flat_shade_scene(true)
	defer scene.destroy(&field)
	hf := field.nodes[0].kind.(scene.Shape).(scene.Heightfield)
	a := raster.target_make(160, 90)
	defer raster.target_destroy(&a)
	b := raster.target_make(160, 90)
	defer raster.target_destroy(&b)
	raster.draw(&a, &plane)
	raster.draw(&b, &field)
	testing.expect(t, a.color[45 * 160 + 80] == b.color[45 * 160 + 80], "a flat terrain has exactly the plane's shade")
}

// Flat ground at height zero is drawn, as the raytracer draws it.
@(test)
all_zero_heightfield_is_drawn :: proc(t: ^testing.T) {
	s := flat_shade_scene(true)
	defer scene.destroy(&s)
	hf := s.nodes[0].kind.(scene.Shape).(scene.Heightfield)
	for &v in hf.samples do v = 0
	v := raster.target_make(96, 54)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.triangles_submitted == 16 * 16 * 2, "every all-zero terrain triangle is submitted")
	testing.expect(t, v.ids[27 * 96 + 48] == u32(s.nodes[0].id), "the ground covers the middle of the view")
}

simple_material_scene :: proc(m: scene.Material) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, m)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, mat)
	return s
}

@(test)
csg_child_honours_the_op_transform :: proc(t: ^testing.T) {
	s := simple_material_scene(scene.Material{color = {0.8, 0.2, 0.2}})
	defer scene.destroy(&s)
	// Turn the root sphere into a child of a difference node at x=2.
	s.nodes[0].parent = 2
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {2, 0, 0}, 0)
	s.nodes[0].parent = op
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	x, y, ok := project_point(s.camera, {2, 1, 0}, v.w, v.h)
	testing.expect(t, ok && v.color[y * v.w + x] != maths.pack_rgb(scene.sky_color(s.sky, scene.camera_ray(s.camera, (f32(x)+.5)/f32(v.w), (f32(y)+.5)/f32(v.h), f32(v.w)/f32(v.h)).dir)), "the child follows the op transform")
}

@(test)
cut_box_shows_the_background_through_the_hole :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.2, 0.2}})
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {0, 0, 0}, 0)
	a := scene.add_node(&s, "Solid", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, mat)
	b := scene.add_node(&s, "Bore", scene.Shape(scene.Box{size = {0.6, 0.6, 4}}), {0, 0, 0}, mat)
	s.nodes[int(a) - 1].parent = op
	s.nodes[int(b) - 1].parent = op
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	x, y, ok := project_point(s.camera, {0, 0, 0}, v.w, v.h)
	sky := maths.pack_rgb(scene.sky_color(s.sky, scene.camera_ray(s.camera, (f32(x) + .5) / f32(v.w), (f32(y) + .5) / f32(v.h), f32(v.w) / f32(v.h)).dir))
	testing.expect(t, ok && v.color[y * v.w + x] == sky, "the cut box leaves the background visible through its hole")
}

@(test)
emissive_material_is_full_brightness :: proc(t: ^testing.T) {
	s := simple_material_scene(scene.Material{color = {0.2, 0.2, 0.2}, emission = {1, 0.4, 0.2}})
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	x, y, ok := project_point(s.camera, {0, 1, 0}, v.w, v.h)
	testing.expect(t, ok && v.color[y * v.w + x] == maths.pack_rgb({1, 0.4, 0.2}), "emission is unshaded")
}

@(test)
transmissive_material_is_see_through_without_a_checkerboard :: proc(t: ^testing.T) {
	s := simple_material_scene(scene.Material{color = {0.8, 0.2, 0.2}, ior = 1.5, transmission = 1})
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	even, odd := 0, 0
	for p, i in v.color {
		if ((p >> 16) & 0xff) > ((p >> 8) & 0xff) + 20 {   // the red tint over what is behind
			if (i % v.w + i / v.w) % 2 == 0 do even += 1
			else do odd += 1
		}
	}
	testing.expectf(t, even > 20 && odd > 20 && abs(even - odd) * 10 < even + odd, "glass fills both checker phases alike: %d and %d", even, odd)
}

@(test)
metal_adds_a_highlight :: proc(t: ^testing.T) {
	a := simple_material_scene(scene.Material{color = {0.4, 0.4, 0.5}, metal = 1})
	defer scene.destroy(&a)
	b := simple_material_scene(scene.Material{color = {0.4, 0.4, 0.5}})
	defer scene.destroy(&b)
	va := raster.target_make(160, 90)
	defer raster.target_destroy(&va)
	vb := raster.target_make(160, 90)
	defer raster.target_destroy(&vb)
	raster.draw(&va, &a)
	raster.draw(&vb, &b)
	changed := 0
	for p, i in va.color do if p != vb.color[i] do changed += 1
	testing.expect(t, changed > 10, "metal changes the shaded pixels")
}

@(test)
selecting_an_op_outlines_its_children :: proc(t: ^testing.T) {
	s := simple_material_scene(scene.Material{color = {0.8, 0.2, 0.2}})
	defer scene.destroy(&s)
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {2, 0, 0}, 0)
	s.nodes[0].parent = op
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s, op)
	n := 0
	for p in v.color do if p == 0x00FFE040 do n += 1
	testing.expect(t, n > 10, "selecting the op outlines the child")
}

@(test)
checker_plane_is_evaluated_per_pixel :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	m := scene.Material{color = {0.8, 0.2, 0.2}, pattern = scene.Pattern{kind = .Checker, color_b = {0.2, 0.3, 0.8}, scale = 1}}
	mat := scene.add_material(&s, m)
	scene.add_node(&s, "Checker", scene.Shape(scene.Plane{}), {0, 1, 0}, mat)
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	different := 0
	for y in 10 ..< 80 do for x in 10 ..< 150 {
		if v.color[y * 160 + x] != v.color[y * 160 + x + 1] do different += 1
	}
	testing.expect(t, different > 50, "a checker is evaluated per pixel, not per vertex")
}

@(test)
terrain_pattern_puts_snow_high_and_green_low :: proc(t: ^testing.T) {
	low := terrain_test_scene(17, {8, 2, 8})
	defer scene.destroy(&low)
	high := terrain_test_scene(17, {8, 2, 8})
	defer scene.destroy(&high)
	for &m in low.materials do m.pattern = scene.Pattern{kind = .Terrain, color_b = {0.42, 0.4, 0.38}, color_c = {0.95, 0.95, 0.97}, low = 0, high = 1, slope = 0.22}
	for &m in high.materials do m.pattern = scene.Pattern{kind = .Terrain, color_b = {0.42, 0.4, 0.38}, color_c = {0.95, 0.95, 0.97}, low = 0, high = 1, slope = 0.22}
	for &v in low.nodes[0].kind.(scene.Shape).(scene.Heightfield).samples do v = 0.1
	for &v in high.nodes[0].kind.(scene.Shape).(scene.Heightfield).samples do v = 0.9
	lv := raster.target_make(96, 54)
	defer raster.target_destroy(&lv)
	hv := raster.target_make(96, 54)
	defer raster.target_destroy(&hv)
	raster.draw(&lv, &low)
	raster.draw(&hv, &high)
	lp := lv.color[27 * 96 + 48]
	hp := hv.color[27 * 96 + 48]
	testing.expect(t, ((hp >> 8) & 0xff) > ((lp >> 8) & 0xff) + 20, "the high flat terrain is snowier than the low flat one")
}

@(test)
haze_changes_only_when_enabled :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	a.sky.haze = 0
	va := raster.target_make(96, 54)
	defer raster.target_destroy(&va)
	vb := raster.target_make(96, 54)
	defer raster.target_destroy(&vb)
	raster.draw(&va, &a)
	raster.draw(&vb, &a)
	for p, i in va.color do testing.expect(t, p == vb.color[i], "haze 0 is pixel-identical")
	before := make([]u32, len(va.color))
	defer delete(before)
	copy(before, va.color)
	a.sky.haze = 0.05
	raster.draw(&vb, &a)
	changed := 0
	for p, i in va.color do if p != vb.color[i] do changed += 1
	testing.expect(t, changed > 10, "haze fades the scene when enabled")
}

@(test)
sun_disc_draws_in_the_sky :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.2, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.4, 0.8}, horizon = {0.8, 0.85, 0.9}}
	append(&s.lights, scene.Light{dir = maths.normalize(s.camera.target - scene.camera_eye(s.camera)), color = {1, 0.9, 0.7}})
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	before := v.color[(45 * 160) + 80]
	s.sky.sun_disc = true
	raster.draw(&v, &s)
	after := v.color[(45 * 160) + 80]
	testing.expect(t, after != before, "the sun disc changes the sky centre")
}

@(test)
checker_ground_matches_the_tracer_at_three_pixels :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.6, distance = 7, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	m := scene.Material{color = {0.8, 0.2, 0.2}, pattern = scene.Pattern{kind = .Checker, color_b = {0.2, 0.3, 0.8}, scale = 1}}
	mat := scene.add_material(&s, m)
	scene.add_node(&s, "Checker", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	pixels := [3][2]int{{10, 58}, {150, 60}, {80, 56}}
	for p in pixels {
		ray := scene.camera_ray(s.camera, (f32(p[0]) + .5) / 160, (f32(p[1]) + .5) / 90, 160.0 / 90.0)
		hit, ok := trace.hit_scene(&s, ray)
		testing.expect(t, ok, "the tracer hits the checker ground")
		tp := trace.Material_Pattern{kind = trace.Pattern_Kind(.Checker), color_b = m.pattern.color_b, scale = 1}
		tr := maths.pack_rgb(trace.pattern_at(tp, m.color, hit.local, hit.normal))
		got := v.color[p[1] * 160 + p[0]]
		testing.expectf(t, ((tr >> 16) > (tr & 0xff)) == ((got >> 16) > (got & 0xff)), "checker side at %d,%d got %06x trace %06x", p[0], p[1], got, tr)
	}
}

@(test)
cached_camera_move_is_byte_identical :: proc(t: ^testing.T) {
	s := terrain_test_scene(33, {8, 2, 8})
	defer scene.destroy(&s)
	a := raster.target_make(160, 90)
	defer raster.target_destroy(&a)
	b := raster.target_make(160, 90)
	defer raster.target_destroy(&b)
	raster.draw(&a, &s, 0)
	scene.orbit(&s, 0.05, 0.02, 1)
	raster.draw(&a, &s, 0)
	raster.draw(&b, &s, 0)
	for p, i in a.color do testing.expect(t, p == b.color[i], "cached camera move matches a fresh draw")
}

@(test)
the_viewport_draws_a_cone :: proc(t: ^testing.T) {
	s := shape_scene(scene.Shape(scene.Cone{radius = 1, height = 4}))
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	centre, sky, _, _, ok := shape_centre_and_sky(&s, &v)
	testing.expect(t, ok && centre != sky, "the cone centre is not sky")
	testing.expect(t, outside_is_sky(&s, &v, 1.4), "just outside the cone is sky")
}

@(test)
cone_pattern_and_selection_draw :: proc(t: ^testing.T) {
	s := scene.Scene{
		camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.35, distance = 7, fov_y = math.to_radians_f32(45)},
		sky = scene.Sky{top = {0.3, 0.5, 0.9}, horizon = {0.8, 0.87, 0.95}},
	}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	m := scene.Material{color = {0.8, 0.2, 0.2}, pattern = scene.Pattern{kind = .Checker, color_b = {0.2, 0.3, 0.8}, scale = 1}}
	mat := scene.add_material(&s, m)
	id := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1.2, height = 2.4}), {0, 1.2, 0}, mat)
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	red, blue := 0, 0
	for p in v.color {
		r, b := (p >> 16) & 0xff, p & 0xff
		if r > b + 30 do red += 1
		if b > r + 30 do blue += 1
	}
	testing.expect(t, red > 10 && blue > 10, "both checker colours appear on the cone")
	raster.draw(&v, &s, id)
	outline := 0
	for p in v.color do if p == 0x00FFE040 do outline += 1
	testing.expect(t, outline > 0, "selecting the cone draws its outline")
}


@(test)
shapes_scene_copy_with_a_cone_draws :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, msg := scenefile.load("examples/shapes.odinray", &s)
	defer delete(msg)
	testing.expect(t, ok, "the shapes example loads")
	if !ok do return
	defer scene.destroy(&s)
	id := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 0.8, height = 2}), {0, 1, 0}, 2)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	centre, sky, _, _, pok := shape_centre_and_sky(&s, &v)
	testing.expect(t, pok && centre != sky, "the added cone is visible in the copied shapes scene")
	testing.expect(t, int(id) > 0, "the cone is a scene node")
}

@(test)
selecting_a_boolean_outlines_only_the_result_boundary :: proc(t: ^testing.T) {
	s := shape_scene(scene.Shape(scene.Box{size = {1, 1, 1}}))
	defer scene.destroy(&s)
	op := scene.add_node(&s, "Union", scene.CSG_Op.Union, {0, 1, 0}, 0)
	s.nodes[0].parent = op
	_ = scene.add_node(&s, "Other", scene.Shape(scene.Box{size = {1, 1, 1}}), {-0.9, 1, 0}, 0)
	s.nodes[2].parent = op
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s, op)
	under :: proc(s: ^scene.Scene, id: u32, selected: scene.Node_ID) -> bool {
		cur := scene.Node_ID(id)
		for _ in 0 ..< len(s.nodes) {
			if cur == selected do return true
			found := false
			for n in s.nodes do if n.id == cur {
				if n.parent == 0 do return false
				cur = n.parent
				found = true
				break
			}
			if !found do return false
		}
		return false
	}
	interior := 0
	bright := 0
	for y in 0 ..< v.h do for x in 0 ..< v.w {
		p := y * v.w + x
		if v.color[p] != 0x00FFE040 do continue
		bright += 1
		left := x > 0 && under(&s, v.ids[p - 1], op)
		right := x < v.w - 1 && under(&s, v.ids[p + 1], op)
		up := y > 0 && under(&s, v.ids[p - v.w], op)
		down := y < v.h - 1 && under(&s, v.ids[p + v.w], op)
		if left && right && up && down do interior += 1
	}
	testing.expect(t, bright > 10, "the boolean result has an outline")
	testing.expect(t, interior == 0, "the outline has no seam between the boolean's children")
}

@(test)
selecting_a_child_outlines_its_own_ghost :: proc(t: ^testing.T) {
	s := simple_material_scene(scene.Material{color = {0.8, 0.2, 0.2}})
	defer scene.destroy(&s)
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {0, 0, 0}, 0)
	s.nodes[0].parent = op
	m := scene.add_material(&s, scene.Material{color = {0.2, 0.3, 0.9}})
	ghost := scene.add_node(&s, "Ghost", scene.Shape(scene.Box{size = {1.4, 1.4, 1.4}}), {0, 1, 0}, m)
	s.nodes[int(ghost) - 1].parent = op
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s, ghost)
	n := 0
	for p in v.color do if p == 0x00FFE040 do n += 1
	testing.expect(t, n > 10, "selecting a child outlines that child's ghost")
}


@(test)
a_glowing_shape_tints_a_nearby_surface :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.5, 0.55}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {0.2, 0.2, 0.2}})
	floor := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}})
	glow := scene.add_material(&s, scene.Material{color = {1, 0.5, 0.2}, emission = {1, 0.5, 0.2}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, floor)
	scene.add_node(&s, "Glow", scene.Shape(scene.Sphere{radius = 0.3}), {0, 1.2, 0}, glow)
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	x, y, ok := project_point(s.camera, {0.8, 0, 0.8}, v.w, v.h)
	testing.expect(t, ok, "the lit floor point projects")
	lit := v.color[y * v.w + x]
	for &m in s.materials do if m.emission.x > 0 do m.emission = {0, 0, 0}
	scene.touch(&s)
	raster.draw(&v, &s)
	unlit := v.color[y * v.w + x]
	testing.expect(t, lit != unlit, "the glowing shape tints the floor")
	lr, lg := int((lit >> 16) & 0xff), int((lit >> 8) & 0xff)
	ur, ug := int((unlit >> 16) & 0xff), int((unlit >> 8) & 0xff)
	testing.expectf(t, lr - lg > ur - ug + 2, "the tint is warm: lit %08x unlit %08x", lit, unlit)
}

@(test)
cut_face_takes_the_first_child_material :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.25, distance = 4.5, fov_y = math.to_radians_f32(48)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	dark := scene.add_material(&s, scene.Material{color = {0.04, 0.04, 0.06}, roughness = 0.2, metal = 1})
	yellow := scene.add_material(&s, scene.Material{color = {1, 0.85, 0.1}, roughness = 0.2})
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {0, 1, 0}, 0)
	ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, dark)
	box := scene.add_node(&s, "Bore", scene.Shape(scene.Box{size = {0.55, 2.4, 2.4}}), {0.55, 0, 0}, yellow)
	s.nodes[int(ball) - 1].parent = op
	s.nodes[int(box) - 1].parent = op
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	yellow_px := 0
	for p in v.color {
		r, g, b := int((p >> 16) & 0xff), int((p >> 8) & 0xff), int(p & 0xff)
		if r > 180 && g > 120 && b < 100 do yellow_px += 1
	}
	testing.expect(t, yellow_px == 0, "the cut face is not painted with the cutter material")
}

@(test)
nested_cut_inside_a_join_leaves_its_hole :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.2, 0.2}})
	join := scene.add_node(&s, "Join", scene.CSG_Op.Union, {0, 0, 0}, 0)
	cut := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {0, 0, 0}, 0)
	cut_node := s.nodes[int(cut) - 1]
	cut_node.parent = join
	s.nodes[int(cut) - 1] = cut_node
	a := scene.add_node(&s, "Solid", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, mat)
	b := scene.add_node(&s, "Bore", scene.Shape(scene.Box{size = {0.6, 0.6, 4}}), {0, 0, 0}, mat)
	s.nodes[int(a) - 1].parent = cut
	s.nodes[int(b) - 1].parent = cut
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	x, y, ok := project_point(s.camera, {0, 0, 0}, v.w, v.h)
	sky := maths.pack_rgb(scene.sky_color(s.sky, scene.camera_ray(s.camera, (f32(x) + .5) / f32(v.w), (f32(y) + .5) / f32(v.h), f32(v.w) / f32(v.h)).dir))
	testing.expect(t, ok && v.color[y * v.w + x] == sky, "the nested cut leaves its hole through the join")
}

@(test)
selection_outline_follows_the_cut_result :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.2, 0.2}})
	op := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {0, 0, 0}, 0)
	a := scene.add_node(&s, "Solid", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, mat)
	b := scene.add_node(&s, "Bore", scene.Shape(scene.Box{size = {0.6, 0.6, 4}}), {0, 0, 0}, mat)
	s.nodes[int(a) - 1].parent = op
	s.nodes[int(b) - 1].parent = op
	defer scene.destroy(&s)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s, op)
	x, y, ok := project_point(s.camera, {0, 0, 0}, v.w, v.h)
	bright := 0
	for p in v.color do if p == 0x00FFE040 do bright += 1
	testing.expect(t, ok && v.color[y * v.w + x] != 0x00FFE040, "the hole is not outlined as solid result")
	testing.expect(t, bright > 10, "the cut result has an outline")
}
