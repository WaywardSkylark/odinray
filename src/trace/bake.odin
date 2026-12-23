// SPDX-License-Identifier: GPL-2.0-or-later
// Baked light: how brightly a white matte surface at a point would be lit, using the renderer's
// own sun, sky, glowing materials and bounce. For lightmaps; no game is named here.
package trace

import "core:math"
import "core:os"
import "core:sync"
import "core:thread"
import "core:time"
import "src:maths"
import "src:scene"

// A read-only copy of a scene, safe to use from any thread while the scene changes.
Baker :: struct {
	snap:    ^Snapshot,
	heights: [dynamic]Height_Cache,
	meshes:  [dynamic]Mesh_Cache,
	samples: int,   // hemisphere rays per point
	seed:    u64,
}

BAKE_SAMPLES :: 64

// Take the copy on the thread that owns the scene. samples rays per point; the seed fixes the result.
bake_prepare :: proc(s: ^scene.Scene, samples := BAKE_SAMPLES, seed: u64 = 1, lamp_exhaustive := false) -> ^Baker {
	b := new(Baker)
	b.samples = max(samples, 1)
	b.seed = seed
	b.snap = make_snapshot(1, 1, s, s.edit_count, nil, true, true, &b.heights, 4, &b.meshes, lamp_exhaustive)
	b.snap.scene.bake = true
	b.snap.scene.sky.cel = false   // a game's lightmap and Prelight keep smooth light, whatever the picture's look
	return b
}

bake_free :: proc(b: ^Baker) {
	if b == nil do return
	free_snapshot(b.snap)
	free_height_cache(&b.heights)
	free_mesh_cache(&b.meshes)
	free(b)
}

// The light arriving at p from the side n faces, as the colour a white matte surface there
// would show (linear): the renderer's own diffuse shading at its finest quality (the sun with
// soft shadows, glowing materials, one bounce), averaged over cosine-weighted rays. The sky
// counts only where those rays escape, so sealed rooms get none.
bake_point :: proc(b: ^Baker, p, n: Vec3, index: u64) -> Vec3 {
	fs := &b.snap.scene
	rng := maths.rng_seed(b.seed ~ (index * 0x9E3779B97F4A7C15))
	eps := max(surface_offset(p), 1e-3)
	o := p + n * eps
	sum := Vec3{}
	k := b.samples
	side := int(math.sqrt(f32(k)))
	for i in 0 ..< k {
		sample := u64(i)
		if fs.has_sun && dot(n, fs.sun_dir) > 0 {
			sun := sun_sample(fs, sample, &rng)
			if nl := dot(n, sun); nl > 0 do sum += fs.sun_color * nl * shadow_vis(fs, p, n, eps, sun)
		}
		if fs.has_emitters do sum += direct_emitters(fs, p, n, &rng, sample)
		sum += direct_lamps(fs, p, n, &rng)
		// Stratified over the hemisphere, jittered inside each cell.
		u1, u2: f32
		if side * side == k {
			u1 = (f32(i / side) + maths.rng_f32(&rng)) / f32(side)
			u2 = (f32(i % side) + maths.rng_f32(&rng)) / f32(side)
		} else {
			u1, u2 = maths.rng_f32(&rng), maths.rng_f32(&rng)
		}
		sum += trace_path(fs, Ray{o, cosine_dir(n, u1, u2)}, &rng, sample, 1, false)
	}
	return sum / f32(k)
}

// Bake every point on all cores. progress(done, total) is called now and then from this thread;
// returning false stops the bake (ok is then false). out has one colour per point.
bake_points :: proc(b: ^Baker, points, normals: []Vec3, out: []Vec3, progress: proc(done, total: int) -> bool = nil) -> (ok: bool) {
	assert(len(points) == len(normals) && len(points) == len(out))
	Shared :: struct {
		b:              ^Baker,
		points, normals, out: []Vec3,
		next, done:     int,   // atomic
		stop:           bool,  // atomic
	}
	shared := Shared{b = b, points = points, normals = normals, out = out}
	work :: proc(data: rawptr) {
		sh := (^Shared)(data)
		CHUNK :: 64
		for !sync.atomic_load(&sh.stop) {
			start := sync.atomic_add(&sh.next, CHUNK)
			if start >= len(sh.points) do break
			end := min(start + CHUNK, len(sh.points))
			for i in start ..< end do sh.out[i] = bake_point(sh.b, sh.points[i], sh.normals[i], u64(i))
			sync.atomic_add(&sh.done, end - start)
		}
	}
	count := max(os.get_processor_core_count(), 1)
	workers := make([]^thread.Thread, count, context.temp_allocator)
	for &t in workers do t = thread.create_and_start_with_data(&shared, work)
	for {
		finished := true
		for t in workers do if !thread.is_done(t) do finished = false
		if finished do break
		if progress != nil && !progress(sync.atomic_load(&shared.done), len(points)) do sync.atomic_store(&shared.stop, true)
		time.sleep(50 * time.Millisecond)
	}
	for t in workers {
		thread.join(t)
		thread.destroy(t)
	}
	return !sync.atomic_load(&shared.stop)
}
