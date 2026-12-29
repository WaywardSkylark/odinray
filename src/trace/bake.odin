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
	samples: int,   // rays per point
	seed:    u64,
	rounds:  int,       // for each point: see bake_point
	sizes:   []f32,     // of each glowing shape, as bake_share takes it
	spots:   []Lit_Spot,
}

// A place that a ray sent out from a lamp has lit. One that lit nothing has no light.
@(private)
Lit_Spot :: struct {
	point, normal: Vec3,
	light:  Vec3,   // what it sends on, for a point that faces it from a distance of 1
	facing: f32,    // to the lamp: see direct_emitter_one
}

@(private) LIT_SPOTS :: 16384

BAKE_SAMPLES :: 64

// Take the copy on the thread that owns the scene. samples rays per point; the seed fixes the result.
bake_prepare :: proc(s: ^scene.Scene, samples := BAKE_SAMPLES, seed: u64 = 1, lamp_exhaustive := false) -> ^Baker {
	b := new(Baker)
	b.samples = max(samples, 1)
	b.seed = seed
	b.snap = make_snapshot(1, 1, s, s.edit_count, nil, true, true, &b.heights, 4, &b.meshes, lamp_exhaustive)
	b.snap.scene.bake = true
	b.rounds = b.samples * 5 / 2 if len(b.snap.scene.emitters) > 0 else b.samples   // a round costs less than half of a ray with its four lamp samples at each end
	bake_light_spots(b)
	b.snap.scene.sky.cel = false   // a game's lightmap and Prelight keep smooth light, whatever the picture's look
	return b
}

bake_free :: proc(b: ^Baker) {
	if b == nil do return
	free_snapshot(b.snap)
	free_height_cache(&b.heights)
	free_mesh_cache(&b.meshes)
	delete(b.sizes)
	delete(b.spots)
	free(b)
}

// Send rays out from the glowing shapes and keep the places they light.
@(private)
bake_light_spots :: proc(b: ^Baker) {
	fs := &b.snap.scene
	count := f32(len(fs.emitters))
	if count == 0 do return
	b.sizes = make([]f32, len(fs.emitters))
	b.spots = make([]Lit_Spot, LIT_SPOTS)
	// A point on the shape's whole surface, and one over the chance of it.
	from_shape :: proc(sh: Flat_Shape, rng: ^maths.Rng) -> (p, n: Vec3, area: f32) {
		if sh.kind == .Sphere {
			n = random_unit(rng)
			return sh.center + n * ball_radius(sh), n, 4 * math.PI * ball_radius(sh) * ball_radius(sh)
		}
		h, a, ok := emitter_surface(sh, sh.center, rng, 0)   // nothing is hidden from the middle
		return h.point, h.normal, a if ok else 0
	}
	for sh, i in fs.emitters {
		rng := maths.rng_seed(1)
		_, _, area := from_shape(sh^, &rng)
		b.sizes[i] = area * count / (2 * math.PI)
	}
	for &spot, i in b.spots {
		rng := maths.rng_spread(hash3(b.seed, 0, 3), u32(i))
		sh := fs.emitters[min(int(maths.rng_f32(&rng) * count), len(fs.emitters) - 1)]
		p, n, area := from_shape(sh^, &rng)
		if area <= 0 do continue
		maths.rng_pair(&rng)
		u1, u2 := maths.rng_f32(&rng), maths.rng_f32(&rng)
		ray := Ray{p + n * surface_offset(p), cosine_dir(n, u1, u2)}
		h, ok := hit_copy(fs, ray, 1e-4)
		if !ok do continue
		surface_hit(fs, &h, &rng)
		if h.emission != {} || !bake_matte(h) do continue
		face := h.normal if dot(h.normal, ray.dir) < 0 else -h.normal
		spot = {
			point = h.point, normal = face,
			light = sh.emission * pattern_color(h) * (area * count / math.PI * (1 - haze_share(fs, h.t))),
			facing = dot(n, ray.dir) * -dot(face, ray.dir) / max(h.t * h.t, 1e-12),
		}
	}
}

// Light goes on from it evenly to all sides, so it may also be found from the lamp's end.
@(private)
bake_matte :: proc(h: Hit) -> bool { return h.transmission <= 0 && h.metal <= 0 && h.ior <= 0 }

// The light arriving at p from the side n faces, as the colour a white matte surface there
// would show (linear): the renderer's own diffuse shading at its finest quality (the sun with
// soft shadows, glowing materials, one bounce), averaged over cosine-weighted rays. The sky
// counts only where those rays escape, so sealed rooms get none.
//
// A lamp near a surface makes a small, very bright place that a few rays from p hit or miss: dots in
// the light. So each round looks for the light from both ends, by a ray from p and by a spot lit from
// a lamp, and light that both can find is shared out between them by how likely each was to (multiple
// importance sampling: Veach and Guibas, 1995). The shares add up to one, so nothing is lost.
bake_point :: proc(b: ^Baker, p, n: Vec3, index: u64) -> Vec3 {
	fs := &b.snap.scene
	seed := hash3(b.seed, index, 0)
	eps := max(surface_offset(p), 1e-3)
	o := p + n * eps
	sum := Vec3{}
	for i in 0 ..< b.rounds {
		rng := maths.rng_spread(seed, u32(i))
		u1, u2 := maths.rng_f32(&rng), maths.rng_f32(&rng)
		sum += bake_ray(b, p, n, Ray{o, cosine_dir(n, u1, u2)}, &rng, u64(i))
		if fs.has_sun && dot(n, fs.sun_dir) > 0 {
			sun := sun_sample(fs, u64(i), &rng)
			if nl := dot(n, sun); nl > 0 do sum += fs.sun_color * nl * shadow_vis(fs, p, n, eps, sun)
		}
		sum += direct_lamps(fs, p, n, &rng)
		if len(fs.emitters) == 0 do continue
		if light, facing, pick := direct_emitter_one(fs, p, n, &rng, u64(i)); light != {} do sum += light * bake_share(b, pick, facing)

		spot := &b.spots[min(int((f32(i) + maths.rng_f32(&rng)) / f32(b.rounds) * LIT_SPOTS), LIT_SPOTS - 1)]
		if spot.light == {} do continue
		to := spot.point - o
		d2 := max(dot(to, to), 1e-12)
		d := math.sqrt(d2)
		cos_p, cos_s := dot(n, to) / d, -dot(spot.normal, to) / d
		if cos_p <= 0 || cos_s <= 0 do continue
		facing := cos_p * cos_s / d2
		count_ray(.Shadow)
		if blocked(fs, Ray{o, to / d}, d - 2 * max(surface_offset(spot.point), 2e-4)) do continue
		sum += spot.light * (facing * (1 - bake_path_share(facing, spot.facing)) * (1 - haze_share(fs, d)))
	}
	return sum / f32(b.rounds)
}

// The share of a glowing shape's direct light that is taken from its samples; a ray that happens to
// hit it brings the rest.
@(private)
bake_share :: proc(b: ^Baker, pick: int, facing: f32) -> f32 { return 1 / (1 + facing * b.sizes[pick]) }

// The share of the light from a lamp over one surface to p that is taken from p's ray; a spot lit from
// the lamp brings the rest. to_p, to_lamp: how much that surface faces each.
@(private)
bake_path_share :: proc(to_p, to_lamp: f32) -> f32 { return 2 * to_p / max(2 * to_p + to_lamp, 1e-30) }

// The light a ray from the point p finds.
@(private)
bake_ray :: proc(b: ^Baker, p, n: Vec3, r: Ray, rng: ^maths.Rng, sample: u64) -> Vec3 {
	fs := &b.snap.scene
	count_ray(.Bounce)
	h, ok := hit_copy(fs, r, 1e-4)
	if !ok do return sky_color_at(fs, r.dir)
	if h.emission != {} {
		for sh, i in fs.emitters do if sh.node == h.node {
			e, on_it := hit_flat(sh^, r, 1e-4)
			if !on_it || abs(e.t - h.t) > 1e-3 do continue
			facing := ball_facing(sh^, p, n, r.dir) if sh.kind == .Sphere else dot(n, r.dir) * -dot(e.normal, r.dir) / (h.t * h.t)
			if facing > 0 do return sh.emission * (1 - bake_share(b, i, facing))
		}
		return {}
	}
	surface_hit(fs, &h, rng)
	if h.emission != {} do return apply_haze(fs, h.emission, h.t)
	over := apply_haze(fs, h.glow, h.t) if h.glow != {} else Vec3{}
	if !bake_matte(h) do return path_light(fs, r, h, rng, sample, 1, false) + over
	face := h.normal if dot(h.normal, r.dir) < 0 else -h.normal
	lit := Vec3{}
	if fs.has_sun && dot(face, fs.sun_dir) > 0 {
		sun := sun_sample(fs, sample, rng)
		shadow_normal := h.shadow_normal if dot(h.shadow_normal, h.shadow_normal) >= 1e-12 else face
		if nl := dot(face, sun); nl > 0 do lit += fs.sun_color * nl * shadow_vis(fs, h.point, shadow_normal, max(surface_offset(h.point), 2e-4), sun)
	}
	lit += direct_lamps(fs, h.point, face, rng)
	if len(fs.emitters) > 0 {
		light, facing, _ := direct_emitter_one(fs, h.point, face, rng, sample)
		lit += light * bake_path_share(dot(n, r.dir) * -dot(face, r.dir) / (h.t * h.t), facing)
	}
	return apply_haze(fs, pattern_color(h) * lit, h.t) + over
}

// Bake every point on all cores. progress(done, total) is called now and then from this thread;
// returning false stops the bake (ok is then false). out has one colour per point.
bake_points :: proc(b: ^Baker, points, normals: []Vec3, out: []Vec3, progress: proc(done, total: int) -> bool = nil) -> (ok: bool) {
	assert(len(points) == len(normals) && len(points) == len(out))
	Points :: struct { b: ^Baker, points, normals, out: []Vec3 }
	all := Points{b, points, normals, out}
	return bake_each(len(points), &all, proc(data: rawptr, i: int) {
		a := (^Points)(data)
		a.out[i] = bake_point(a.b, a.points[i], a.normals[i], u64(i))
	}, progress)
}

// Call each(data, i) for every i below total on all cores; see bake_points for progress.
@(private)
bake_each :: proc(total: int, data: rawptr, each: proc(data: rawptr, i: int), progress: proc(done, total: int) -> bool) -> (ok: bool) {
	Shared :: struct {
		total:      int,
		data:       rawptr,
		each:       proc(data: rawptr, i: int),
		next, done: int,   // atomic
		stop:       bool,  // atomic
	}
	shared := Shared{total = total, data = data, each = each}
	work :: proc(data: rawptr) {
		sh := (^Shared)(data)
		CHUNK :: 64
		for !sync.atomic_load(&sh.stop) {
			start := sync.atomic_add(&sh.next, CHUNK)
			if start >= sh.total do break
			end := min(start + CHUNK, sh.total)
			for i in start ..< end do sh.each(sh.data, i)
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
		if progress != nil && !progress(sync.atomic_load(&shared.done), total) do sync.atomic_store(&shared.stop, true)
		time.sleep(50 * time.Millisecond)
	}
	for t in workers {
		thread.join(t)
		thread.destroy(t)
	}
	return !sync.atomic_load(&shared.stop)
}
