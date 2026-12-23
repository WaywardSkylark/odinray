// SPDX-License-Identifier: GPL-2.0-or-later
// The raytracer's evenly spread numbers: each pixel's passes cover every square of the plane alike,
// pairs don't go together, and the picture's mean is that of white noise.
package tests

import "core:math"
import "core:testing"
import "src:maths"
import "src:scene"
import "src:trace"

@(private = "file")
N :: 64

@(test)
a_pixels_passes_cover_the_square_evenly :: proc(t: ^testing.T) {
	for seed in u64(0) ..< 50 {
		points: [3][N][2]f32   // three pairs of each pass
		for i in 0 ..< N {
			r := maths.rng_spread(seed, u32(i))
			for k in 0 ..< 3 {
				maths.rng_pair(&r)
				points[k][i] = {maths.rng_f32(&r), maths.rng_f32(&r)}
			}
		}
		for &pair in points do for n := 4; n <= N; n *= 2 {   // the first 4, 8, 16... already
			for across := 1; across <= n; across *= 2 {
				used: [N]bool
				for p in pair[:n] {
					testing.expect(t, p.x >= 0 && p.x < 1 && p.y >= 0 && p.y < 1)
					box := int(p.x * f32(across)) + across * int(p.y * f32(n / across))
					testing.expectf(t, !used[box], "seed %d: two of %d passes in one of %d x %d boxes", seed, n, across, n / across)
					used[box] = true
				}
			}
		}
	}
}

@(test)
pairs_of_a_pass_do_not_go_together :: proc(t: ^testing.T) {
	PIXELS :: 2000
	white, spread, within: f64
	for seed in u64(0) ..< PIXELS {
		sums: [3]f64
		for i in 0 ..< N {
			w := maths.rng_seed(seed * N + u64(i))
			a, b := maths.rng_f32(&w) - 0.5, maths.rng_f32(&w) - 0.5
			sums[0] += f64(a * b)
			r := maths.rng_spread(seed, u32(i))
			v: [4]f32
			for &x in v do x = maths.rng_f32(&r) - 0.5
			sums[1] += f64(v[0] * v[2] + v[1] * v[3] + v[0] * v[3] + v[1] * v[2]) / 2
			sums[2] += f64(v[0] * v[1])
		}
		white += sums[0] * sums[0] / PIXELS
		spread += sums[1] * sums[1] / PIXELS
		within += sums[2] * sums[2] / PIXELS
	}
	testing.expectf(t, spread < white * 2, "between pairs about as white noise: %v, %v", spread, white)
	testing.expectf(t, within < white * 0.1, "within a pair much better: %v, %v", within, white)
}

// The first coarse look is drawn with white noise, one ray in each block, so the mean of many looks is
// what the full passes must come to. Sun, sky, lamp, glowing ball, coat and rough metal all count.
@(test)
the_pictures_mean_is_that_of_white_noise :: proc(t: ^testing.T) {
	SIZE :: 128
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0.8, 0}, yaw = 0.4, pitch = 0.5, distance = 7, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.1, 0.15, 0.3}, horizon = {0.3, 0.3, 0.3}}
	append(&s.lights, scene.Light{dir = maths.normalize(scene.Vec3{0.5, 1, 0.3}), color = {0.4, 0.4, 0.35}})
	grey := scene.add_material(&s, scene.Material{color = {0.7, 0.6, 0.5}, roughness = 1})
	metal := scene.add_material(&s, scene.Material{color = {0.9, 0.8, 0.6}, roughness = 0.6, metal = 1})
	coat := scene.add_material(&s, scene.Material{color = {0.3, 0.05, 0.05}, roughness = 0.5, ior = 1.5})
	glow := scene.add_material(&s, scene.Material{color = {1, 1, 1}, emission = {2, 1.6, 1}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, grey)
	scene.add_node(&s, "Metal", scene.Shape(scene.Sphere{radius = 0.9}), {-1.1, 0.9, 0}, metal)
	scene.add_node(&s, "Coat", scene.Shape(scene.Sphere{radius = 0.9}), {1.1, 0.9, 0}, coat)
	scene.add_node(&s, "Glow", scene.Shape(scene.Sphere{radius = 0.3}), {0, 2.2, 1}, glow)
	scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 2, radius = 0.4}), {1.5, 3, -1}, grey)

	Mean :: struct { sum, squares: f64, n: int }
	add :: proc(m: ^Mean, r: ^trace.Renderer) {
		sum := 0.0
		for c in r.snap.accum do sum += f64(c.x + c.y + c.z)
		sum /= f64(3 * len(r.snap.accum) * max(r.passes, 1))
		m.sum += sum
		m.squares += sum * sum
		m.n += 1
	}
	result :: proc(m: Mean) -> (mean, off: f64) {   // and how far it may be off, one standard error
		mean = m.sum / f64(m.n)
		return mean, math.sqrt(max(0, m.squares / f64(m.n) - mean * mean) / f64(m.n - 1))
	}
	white, spread: Mean
	looks := trace.make_renderer(SIZE, SIZE)
	defer trace.destroy(&looks)
	for seed in u64(0) ..< 200 {
		looks.seed = seed
		s.edit_count += 1
		trace.step(&looks, &s)
		for looks.passes == 0 do trace.step(&looks, &s)
		add(&white, &looks)
	}
	for seed in u64(0) ..< 8 {
		r := trace.make_renderer(SIZE, SIZE, false, true, 8, seed)
		defer trace.destroy(&r)
		for !trace.done(&r) do trace.step(&r, &s)
		add(&spread, &r)
	}
	a, a_off := result(white)
	b, b_off := result(spread)
	off := math.sqrt(a_off * a_off + b_off * b_off)
	testing.expectf(t, off < 0.003 * a, "too noisy to tell: %v of %v", off, a)
	testing.expectf(t, abs(a - b) < 4 * off, "white noise %v, spread %v, noise %v", a, b, off)
}
