// SPDX-License-Identifier: GPL-2.0-or-later
// Regression tests for concurrent raster draws into independent targets.
package tests

import "core:math"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:texture"

@(private)
RASTER_PARALLEL_W :: 160
@(private)
RASTER_PARALLEL_H :: 128
@(private)
RASTER_PARALLEL_CASES :: 4
@(private)
RASTER_PARALLEL_TEX :: "raster-parallel-tex.png"

@(private)
Raster_Parallel_Job :: struct {
	s:     ^scene.Scene,
	w, h:  int,
	color: []u32,
	depth: []f32,
	ids:   []u32,
}

@(private)
raster_parallel_worker :: proc(data: rawptr) {
	job := cast(^Raster_Parallel_Job)data
	t := raster.target_make(job.w, job.h)
	defer raster.target_destroy(&t)
	raster.draw(&t, job.s)
	copy(job.color, t.color)
	copy(job.depth, t.depth)
	copy(job.ids, t.ids)
}

@(private)
raster_parallel_fixture :: proc(kind: int) -> scene.Scene {
	s: scene.Scene
	s.camera.fov_y = math.to_radians_f32(45)
	switch kind {
	case 0:
		s.camera = scene.Camera{target = {0, 0.8, 0}, yaw = 0.4, pitch = 0.3, distance = 5.5, fov_y = math.to_radians_f32(45)}
		s.sky = scene.Sky{top = {0.15, 0.3, 0.7}, horizon = {0.7, 0.85, 0.95}}
		append(&s.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 0.95, 0.9}})
		ground := scene.add_material(&s, scene.Material{color = {0.28, 0.5, 0.3}, roughness = 1})
		box_mat := scene.add_material(&s, scene.Material{color = {0.85, 0.25, 0.2}, roughness = 0.6})
		ball_mat := scene.add_material(&s, scene.Material{color = {0.25, 0.45, 0.85}, roughness = 0.7})
		scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, ground)
		scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1.2, 1.2, 1.2}}), {0, 0.6, 0}, box_mat)
		scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.45}), {1.1, 0.45, -0.2}, ball_mat)
	case 1:
		s.camera = scene.Camera{target = {0, 0.8, 0}, yaw = -0.5, pitch = 0.3, distance = 5.5, fov_y = math.to_radians_f32(45)}
		s.sky = scene.Sky{top = {0.12, 0.22, 0.2}, horizon = {0.95, 0.65, 0.35}, haze = 0.06}
		append(&s.lights, scene.Light{dir = maths.normalize({0.2, 0.7, 0.6}), color = {0.8, 0.85, 1}})
		ground := scene.add_material(&s, scene.Material{color = {0.3, 0.3, 0.35}, roughness = 1})
		lamp := scene.add_material(&s, scene.Material{color = {1, 0.4, 0.2}, emission = {1.0, 0.35, 0.15}})
		lamp2 := scene.add_material(&s, scene.Material{color = {0.3, 0.5, 1}, emission = {0.25, 0.5, 1.0}})
		checker := scene.add_material(&s, scene.Material{
			color = {0.85, 0.8, 0.75},
			roughness = 1,
			pattern = scene.Pattern{
				kind = .Checker,
				color_b = {0.12, 0.15, 0.25},
				scale = 0.45,
			},
		})
		scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, ground)
		scene.add_node(&s, "Checkered", scene.Shape(scene.Sphere{radius = 0.9}), {0, 0.9, 0}, checker)
		scene.add_node(&s, "Lamp", scene.Shape(scene.Sphere{radius = 0.22}), {-1.3, 1.2, -0.3}, lamp)
		scene.add_node(&s, "Lamp2", scene.Shape(scene.Sphere{radius = 0.18}), {1.4, 0.8, -0.5}, lamp2)
	case 2:
		s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.25, pitch = 0.1, distance = 3.2, fov_y = math.to_radians_f32(45)}
		s.sky = scene.Sky{top = {0.25, 0.15, 0.45}, horizon = {0.8, 0.5, 0.8}, haze = 0.12}
		append(&s.lights, scene.Light{dir = maths.normalize({0.3, 0.5, 0.9}), color = {1, 1, 1}})
		mat := scene.add_material(&s, scene.Material{color = {0.65, 0.7, 0.75}, roughness = 1})
		m: scene.Mesh
		append(&m.positions, {-1.4, -1.4, 0}, {1.4, -1.4, 0}, {1.4, 1.4, 0}, {-1.4, 1.4, 0})
		_ = scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}, 0)
		append(&m.groups, strings.clone("face"))
		append(&m.group_images, strings.clone(RASTER_PARALLEL_TEX))
		mid := scene.add_mesh(&s, m)
		scene.add_node(&s, "Textured", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
		scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 0.55, minor = 0.18}), {1.7, 0.7, -1.0}, mat)
	case 3:
		s.camera = scene.Camera{target = {0, 0.7, 0}, yaw = 0.7, pitch = 0.55, distance = 6.5, fov_y = math.to_radians_f32(45)}
		s.sky = scene.Sky{top = {0.05, 0.12, 0.25}, horizon = {0.55, 0.7, 0.85}, haze = 0.05}
		append(&s.lights, scene.Light{dir = maths.normalize({0.6, 0.75, 0.2}), color = {1, 0.98, 0.92}})
		samples := make([]f32, 17 * 17)
		for iz in 0 ..< 17 {
			for ix in 0 ..< 17 {
				fx := f32(ix - 8) / 8
				fz := f32(iz - 8) / 8
				samples[iz * 17 + ix] = clamp(0.2 + 0.55 * math.exp(-(fx * fx + fz * fz) * 2.5) + 0.12 * math.sin(fx * 5 + fz * 3), 0, 1)
			}
		}
		hf := scene.Heightfield{res = {17, 17}, samples = samples, size = {4, 1.5, 4}, roughness = 0.5}
		terrain_mat := scene.add_material(&s, scene.Material{
			color = {0.25, 0.4, 0.18},
			roughness = 1,
			pattern = scene.Pattern{
				kind = .Terrain,
				color_b = {0.4, 0.35, 0.3},
				color_c = {0.85, 0.88, 0.92},
				low = 0.1,
				high = 1.4,
				slope = 0.25,
			},
		})
		lamp := scene.add_material(&s, scene.Material{color = {1, 0.7, 0.3}, emission = {0.8, 0.5, 0.2}})
		scene.add_node(&s, "Terrain", scene.Shape(hf), {0, 0, 0}, terrain_mat)
		scene.add_node(&s, "Lamp", scene.Shape(scene.Sphere{radius = 0.16}), {-1.2, 1.3, 0.5}, lamp)
	}
	return s
}

@(test)
parallel_draws_into_separate_targets_match_single_threaded :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()

	// A small colourful painted texture for the textured case, shared by all draws.
	pixels := make([]u8, 4 * 4 * 4)
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			i := (y * 4 + x) * 4
			pixels[i + 0] = u8((x & 1) * 200 + 55)
			pixels[i + 1] = u8((y & 1) * 180 + 60)
			pixels[i + 2] = u8(((x + y) & 1) * 190 + 50)
			pixels[i + 3] = 255
		}
	}
	texture.texture_register_painted(RASTER_PARALLEL_TEX, 4, 4, pixels)

	w, h := RASTER_PARALLEL_W, RASTER_PARALLEL_H
	scenes: [RASTER_PARALLEL_CASES]scene.Scene
	defer for &s in scenes do scene.destroy(&s)
	for i in 0 ..< RASTER_PARALLEL_CASES {
		scenes[i] = raster_parallel_fixture(i)
	}

	colors: [RASTER_PARALLEL_CASES][]u32
	depths: [RASTER_PARALLEL_CASES][]f32
	id_bufs: [RASTER_PARALLEL_CASES][]u32
	defer for i in 0 ..< RASTER_PARALLEL_CASES {
		delete(colors[i])
		delete(depths[i])
		delete(id_bufs[i])
	}
	jobs: [RASTER_PARALLEL_CASES]Raster_Parallel_Job
	for i in 0 ..< RASTER_PARALLEL_CASES {
		colors[i] = make([]u32, w * h)
		depths[i] = make([]f32, w * h)
		id_bufs[i] = make([]u32, w * h)
		jobs[i] = {&scenes[i], w, h, colors[i], depths[i], id_bufs[i]}
	}

	threads: [RASTER_PARALLEL_CASES]^thread.Thread
	for i in 0 ..< RASTER_PARALLEL_CASES {
		threads[i] = thread.create_and_start_with_data(&jobs[i], raster_parallel_worker)
		testing.expectf(t, threads[i] != nil, "case %d: worker thread starts", i)
	}
	for i in 0 ..< RASTER_PARALLEL_CASES {
		if threads[i] != nil do thread.destroy(threads[i])
	}

	for i in 0 ..< RASTER_PARALLEL_CASES {
		baseline := raster_parallel_fixture(i)
		ref := raster.target_make(w, h)
		raster.draw(&ref, &baseline)

		color_ok := true
		bad_pixel := -1
		for p, k in ref.color {
			if colors[i][k] != p {
				color_ok = false
				bad_pixel = k
				break
			}
		}
		testing.expectf(t, color_ok, "case %d: parallel color matches single-threaded draw (first mismatch pixel %d)", i, bad_pixel)

		depth_ok := true
		for d, k in ref.depth {
			if transmute(u32)depths[i][k] != transmute(u32)d {
				depth_ok = false
				break
			}
		}
		testing.expectf(t, depth_ok, "case %d: parallel depth matches single-threaded draw", i)

		ids_ok := true
		for id, k in ref.ids {
			if id_bufs[i][k] != id {
				ids_ok = false
				break
			}
		}
		testing.expectf(t, ids_ok, "case %d: parallel ids match single-threaded draw", i)
		testing.expectf(t, colors[i][0] != 0 && colors[i][len(colors[i]) - 1] != 0,
			"case %d: target has a painted sky", i)
		raster.target_destroy(&ref)
		scene.destroy(&baseline)
	}

	// The distinct sky colours must actually produce distinct pictures.
	testing.expect(t, colors[0][0] != colors[1][0] && colors[1][0] != colors[2][0] && colors[2][0] != colors[3][0],
		"each case draws its own sky colours")
}
