// SPDX-License-Identifier: MIT
// The recursive path: direct sun/sky/lamp light, one diffuse bounce, and glass/metal
// reflections that see the scene instead of only the sky.
package trace

import "core:math"
import "src:maths"
import "src:scene"

@(private)
cosine_dir :: proc(n: Vec3, u1, u2: f32) -> Vec3 {
	r := math.sqrt(u1)
	phi := 2 * math.PI * u2
	up := Vec3{0, 1, 0} if abs(n.y) < 0.999 else Vec3{1, 0, 0}
	t := maths.normalize(maths.cross(up, n))
	b := maths.cross(n, t)
	return maths.normalize(t * (r * math.cos(phi)) + b * (r * math.sin(phi)) + n * math.sqrt(max(0, 1 - u1)))
}

@(private)
trace_path :: proc(fs: ^Flat_Scene, r: Ray, rng: ^maths.Rng, sample: u64, depth: int, can_diffuse: bool) -> Vec3 {
	if depth >= MAX_BOUNCES do return {}
	h, ok := hit_copy(fs, r, 1e-4)
	if !ok do return scene.sky_color(fs.sky, r.dir)
	if h.emission.x > 0 || h.emission.y > 0 || h.emission.z > 0 do return h.emission

	original_n := h.normal
	n := original_n
	if dot(n, r.dir) > 0 do n = -n
	eps := surface_offset(h.point)

	if h.transmission > 0 {
		ior := max(h.ior, 1.001)
		inside := dot(original_n, r.dir) > 0
		eta := (1 / ior) if !inside else ior
		cos_i := clamp(-dot(r.dir, n), 0, 1)
		f0 := ((1 - ior) / (1 + ior)) * ((1 - ior) / (1 + ior))
		F := fresnel_schlick(cos_i, f0)
		refl := trace_path(fs, Ray{h.point + n * eps, maths.normalize(reflected(r.dir, n))}, rng, sample, depth + 1, can_diffuse)
		k := 1 - eta * eta * (1 - cos_i * cos_i)
		if k < 0 do return h.color * refl
		refr := eta * r.dir + n * (eta * cos_i - math.sqrt(k))
		trans := trace_path(fs, Ray{h.point - n * eps, maths.normalize(refr)}, rng, sample, depth + 1, can_diffuse)
		return h.color * (refl * F + trans * (1 - F))
	}

	if h.metal > 0 {
		d := reflected(r.dir, n)
		if h.roughness > 0 {
			d = maths.normalize(d + random_unit(rng) * (h.roughness * h.roughness))
			if dot(d, n) <= 0 do d = reflected(r.dir, n)
		}
		return h.color * trace_path(fs, Ray{h.point + n * eps, d}, rng, sample, depth + 1, can_diffuse)
	}

	// Diffuse: direct sun, sky and lamps at this hit. The sky estimate is the old
	// four-way cosine version; the one object bounce is taken only if still allowed.
	lit := Vec3{}
	if fs.has_sun && dot(n, fs.sun_dir) > 0 {
		sun := sun_sample(fs, sample)
		nl := dot(n, sun)
		if nl > 0 {
			vis := shadow_vis(fs, h.point, n, eps, sun)
			lit += fs.sun_color * nl * vis
		}
	}
	lit += sky_diffuse(fs, n)
	if fs.has_emitters do lit += direct_emitters(fs, h.point, n, rng)
	out := h.color * lit
	if fs.diffuse_bounce && can_diffuse && depth + 1 < MAX_BOUNCES {
		f := f64(sample)
		u1 := f32(f * 0.7548776662466927 - math.floor(f * 0.7548776662466927))
		u2 := f32(f * 0.5698402909980532 - math.floor(f * 0.5698402909980532))
		// A per-hit phase keeps the one sample from banding while the pass index
		// still walks the hemisphere in a low-discrepancy order.
		u1 = u1 * 0.75 + maths.rng_f32(rng) * 0.25
		u2 = u2 * 0.75 + maths.rng_f32(rng) * 0.25
		bounce := cosine_dir(n, u1, u2)
		out += h.color * trace_path(fs, Ray{h.point + n * eps, bounce}, rng, sample, depth + 1, false)
	}
	return out
}

@(private)
radiance :: proc(fs: ^Flat_Scene, r: Ray, rng: ^maths.Rng, sample: u64) -> Vec3 {
	return trace_path(fs, r, rng, sample, 0, true)
}
