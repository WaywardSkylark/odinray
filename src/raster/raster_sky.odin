// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "core:thread"
import "src:maths"
import "src:scene"
import "src:texture"

sky_table_build :: proc(t: ^Target, s: ^scene.Scene) {
	if !t.sky_lut_ready || t.sky_lut_top != s.sky.top || t.sky_lut_horizon != s.sky.horizon {
		for i in 0 ..< 512 {
			f := f32(i) / 511
			t.sky_lut[i] = maths.pack_rgb(s.sky.horizon + (s.sky.top - s.sky.horizon) * f)
		}
		t.sky_lut_top = s.sky.top; t.sky_lut_horizon = s.sky.horizon
		t.sky_lut_ready = true
	}
}

Camera_Frame :: struct { eye, f, r, up: maths.Vec3, h, aspect: f32 }

camera_frame :: proc(c: scene.Camera, aspect: f32) -> Camera_Frame {
	eye, f, r, up, h := scene.camera_basis(c, aspect)
	return {eye, f, r, up, h, aspect}
}

// Same direction as scene.camera_ray, with the camera basis computed once for the whole picture.
sky_dir :: proc(cf: Camera_Frame, u, v: f32) -> maths.Vec3 {
	return maths.normalize(cf.f + cf.r * ((u * 2 - 1) * cf.h * cf.aspect) + cf.up * ((1 - v * 2) * cf.h))
}

sky_tile :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame, x0, y0, x1, y1: int, image: ^texture.Texture = nil) {
	if image != nil {
		sky_image_tile(t, s, cf, x0, y0, x1, y1, image)
		return
	}
	for y in y0 ..< y1 {
		v := (f32(y) + 0.5) / f32(t.h)
		vy := (1 - v * 2) * cf.h
		// The sky is a smooth gradient; sample every fourth column and fill the run. Shapes are
		// still tested per pixel, and the copies keep the sky correct behind every pixel.
		for x := x0; x < x1; x += 4 {
			u := (f32(x) + 0.5) / f32(t.w)
			ux := (u * 2 - 1) * cf.h * cf.aspect
			dx := cf.f.x + cf.r.x * ux + cf.up.x * vy
			dy := cf.f.y + cf.r.y * ux + cf.up.y * vy
			dz := cf.f.z + cf.r.z * ux + cf.up.z * vy
			inv := fast_inv_sqrt(max(dx * dx + dy * dy + dz * dz, 1e-12))
			c := t.sky_lut[int(clamp(dy * inv, 0, 1) * 511 + 0.5)]
			t.color[y * t.w + x] = c
			t.depth[y * t.w + x] = 1 / scene.FAR
			t.ids[y * t.w + x] = 0
			for k in 1 ..< 4 {
				if x + k < x1 {
					t.color[y * t.w + x + k] = c
					t.depth[y * t.w + x + k] = 1 / scene.FAR
					t.ids[y * t.w + x + k] = 0
				}
			}
		}
	}
}

haze_factor :: proc(x: f32) -> f32 {
	t := clamp(x, 0, 8) / 8 * f32(len(HAZE_LUT) - 1)
	i := int(t)
	j := min(i + 1, len(HAZE_LUT) - 1)
	return HAZE_LUT[i] + (HAZE_LUT[j] - HAZE_LUT[i]) * (t - f32(i))
}

THREADS :: 3
Sky_Job :: struct { t: ^Target, s: ^scene.Scene, cf: Camera_Frame, y0, y1: int, image: ^texture.Texture }
Haze_Job :: struct { t: ^Target, haze: f32, horizon: maths.Vec3, y0, y1: int }

sky_worker :: proc(data: rawptr) {
	job := cast(^Sky_Job)data
	for ty := job.y0; ty < job.y1; ty += TILE {
		for tx := 0; tx < job.t.w; tx += TILE {
			x1 := min(tx + TILE, job.t.w)
			y1 := min(ty + TILE, job.y1)
			sky_tile(job.t, job.s, job.cf, tx, ty, x1, y1, job.image)
		}
	}
}

haze_worker :: proc(data: rawptr) {
	job := cast(^Haze_Job)data
	for y in job.y0 ..< job.y1 {
		for x in 0 ..< job.t.w {
			i := y * job.t.w + x
			if job.t.ids[i] == 0 do continue
			d := job.t.depth[i]
			if d <= 0 do continue
			f := haze_factor(job.haze / d)
			p := job.t.color[i]
			c := maths.Vec3{
				srgb_to_linear(f32((p >> 16) & 0xff)) * (1 - f) + job.horizon.x * f,
				srgb_to_linear(f32((p >> 8) & 0xff)) * (1 - f) + job.horizon.y * f,
				srgb_to_linear(f32(p & 0xff)) * (1 - f) + job.horizon.z * f,
			}
			job.t.color[i] = maths.pack_rgb(c)
		}
	}
}

parallel_sky :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame) {
	image: ^texture.Texture
	if s.sky.image != "" {
		if tex, ok, _ := texture.texture_load(s.sky.image); ok do image = tex
	}
	if t.h < 128 { sky_tile(t, s, cf, 0, 0, t.w, t.h, image); return }
	jobs: [THREADS]Sky_Job
	threads: [THREADS]^thread.Thread
	for i in 0 ..< THREADS {
		y0 := t.h * i / THREADS
		y1 := t.h * (i + 1) / THREADS
		jobs[i] = {t, s, cf, y0, y1, image}
		threads[i] = thread.create_and_start_with_data(&jobs[i], sky_worker)
		if threads[i] == nil do sky_worker(&jobs[i])   // no thread to be had: here then
	}
	for i in 0 ..< THREADS do if threads[i] != nil do thread.destroy(threads[i])
}

parallel_haze :: proc(t: ^Target, haze: f32, horizon: maths.Vec3) {
	if haze <= 0 do return
	if t.h < 128 {
		for p, i in t.color {
			if t.ids[i] == 0 do continue
			d := t.depth[i]
			if d <= 0 do continue
			f := haze_factor(haze / d)
			c := maths.Vec3{
				srgb_to_linear(f32((p >> 16) & 0xff)) * (1 - f) + horizon.x * f,
				srgb_to_linear(f32((p >> 8) & 0xff)) * (1 - f) + horizon.y * f,
				srgb_to_linear(f32(p & 0xff)) * (1 - f) + horizon.z * f,
			}
			t.color[i] = maths.pack_rgb(c)
		}
		return
	}
	jobs: [THREADS]Haze_Job
	threads: [THREADS]^thread.Thread
	for i in 0 ..< THREADS {
		jobs[i] = {t, haze, horizon, t.h * i / THREADS, t.h * (i + 1) / THREADS}
		threads[i] = thread.create_and_start_with_data(&jobs[i], haze_worker)
		if threads[i] == nil do haze_worker(&jobs[i])   // no thread to be had: here then
	}
	for i in 0 ..< THREADS do if threads[i] != nil do thread.destroy(threads[i])
}

hash_u64 :: proc(hash: u64, v: u64) -> u64 { return (hash ~ v) * 0x100000001B3 }

draw_sun :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame) {
	if !s.sky.sun_disc || len(s.lights) == 0 do return
	light := s.lights[0].dir
	if maths.dot(light, cf.f) <= 1e-4 do return
	u := (maths.dot(light, cf.r) / (maths.dot(light, cf.f) * cf.h * cf.aspect) + 1) * 0.5
	v := (1 - maths.dot(light, cf.up) / (maths.dot(light, cf.f) * cf.h)) * 0.5
	cx := u * f32(t.w)
	cy := v * f32(t.h)
	r := max(f32(1), math.tan(f32(0.02)) / cf.h * f32(t.h) * 0.5)
	color := maths.pack_rgb(s.lights[0].color * 1.35)
	y0 := max(int(cy - r), 0)
	y1 := min(int(cy + r), t.h - 1)
	x0 := max(int(cx - r), 0)
	x1 := min(int(cx + r), t.w - 1)
	for y in y0 ..= y1 {
		for x in x0 ..= x1 {
			dx := f32(x) + 0.5 - cx
			dy := f32(y) + 0.5 - cy
			if dx * dx + dy * dy <= r * r {
				t.color[y * t.w + x] = color
				t.depth[y * t.w + x] = 1 / scene.FAR
				t.ids[y * t.w + x] = 0
			}
		}
	}
}

camera_key :: proc(t: ^Target, s: ^scene.Scene) -> u64 {
	h: u64 = 1469598103934665603
	h = hash_u64(h, u64(t.w)); h = hash_u64(h, u64(t.h))
	for v in s.camera.target do h = hash_u64(h, u64(transmute(u32)v))
	yawpitch := [3]f32{s.camera.yaw, s.camera.pitch, s.camera.distance}
	for v in yawpitch do h = hash_u64(h, u64(transmute(u32)v))
	h = hash_u64(h, u64(transmute(u32)s.camera.fov_y))
	for v in s.camera.lens do h = hash_u64(h, u64(transmute(u32)v))
	for v in s.sky.top do h = hash_u64(h, u64(transmute(u32)v))
	for v in s.sky.horizon do h = hash_u64(h, u64(transmute(u32)v))
	h = hash_u64(h, u64(s.sky.sun_disc))
	h = hash_u64(h, u64(transmute(u32)s.sky.sun_glow))
	h = hash_u64(h, u64(transmute(u32)s.sky.horizon_glow))
	h = hash_u64(h, u64(transmute(u32)s.sky.haze))
	for c in transmute([]u8)s.sky.image do h = hash_u64(h, u64(c))
	h = hash_u64(h, u64(transmute(u32)s.sky.image_scale))
	if len(s.lights) > 0 {
		for v in s.lights[0].dir do h = hash_u64(h, u64(transmute(u32)v))
		for v in s.lights[0].color do h = hash_u64(h, u64(transmute(u32)v))
	}
	return h
}

// A sky picture: every pixel looks up its own direction (no run fill; the picture has detail).
@(private)
sky_image_tile :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame, x0, y0, x1, y1: int, image: ^texture.Texture) {
	for y in y0 ..< y1 {
		v := (f32(y) + 0.5) / f32(t.h)
		for x in x0 ..< x1 {
			u := (f32(x) + 0.5) / f32(t.w)
			c := texture.sample(image, scene.sky_image_uv(s.sky, sky_dir(cf, u, v)))
			i := y * t.w + x
			t.color[i] = maths.pack_rgb({c[0], c[1], c[2]})
			t.depth[i] = 1 / scene.FAR
			t.ids[i] = 0
		}
	}
}
