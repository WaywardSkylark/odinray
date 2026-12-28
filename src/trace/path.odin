// SPDX-License-Identifier: GPL-2.0-or-later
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

// A clear coat on an opaque non-metal with an index of refraction (obsidian, varnish, paint):
// the Fresnel share F mirrors off the surface (blurred by roughness) and the rest shades as the
// body below. Materials with ior 0 have no coat (ok is false).
@(private)
coat_reflection :: proc(h: Hit, d, n: Vec3, rng: ^maths.Rng) -> (dir: Vec3, F: f32, ok: bool) {
	if h.ior <= 0 || h.metal > 0 || h.transmission > 0 do return
	f0 := ((1 - h.ior) / (1 + h.ior)) * ((1 - h.ior) / (1 + h.ior))
	dir = reflected(d, n)
	if h.roughness > 0 {
		dir = maths.normalize(dir + random_unit(rng) * (h.roughness * h.roughness))
		if dot(dir, n) <= 0 do dir = reflected(d, n)
	}
	return dir, fresnel_schlick(-dot(d, n), f0), true
}

@(private)
trace_path :: proc(fs: ^Flat_Scene, r: Ray, rng: ^maths.Rng, sample: u64, depth: int, can_diffuse: bool, seen: ^Seen = nil) -> Vec3 {
	if depth >= MAX_BOUNCES do return {}
	if depth > 0 do count_ray(.Bounce)
	h, ok := hit_copy(fs, r, 1e-4)
	if !ok do return sky_color_at(fs, r.dir)
	surface_hit(fs, &h, rng)
	if h.emission.x > 0 || h.emission.y > 0 || h.emission.z > 0 {
		return apply_haze(fs, h.emission, h.t)
	}
	light := path_light(fs, r, h, rng, sample, depth, can_diffuse, seen)
	if h.glow != {} do light += apply_haze(fs, h.glow, h.t)
	return light
}

// What the surface that the ray hit sends back; it doesn't glow itself.
@(private)
path_light :: proc(fs: ^Flat_Scene, r: Ray, h: Hit, rng: ^maths.Rng, sample: u64, depth: int, can_diffuse: bool, seen: ^Seen = nil) -> Vec3 {
	h := h
	h.color = pattern_color(h)

	original_n := h.normal
	n := original_n
	if dot(n, r.dir) > 0 do n = -n
	geo_original := h.shadow_normal
	if dot(geo_original, geo_original) < 1e-12 do geo_original = original_n
	geo := geo_original
	if dot(geo, r.dir) > 0 do geo = -geo
	// Keep secondary origins just outside the surface and above the hit t_min so a ray leaving a
	// facet cannot immediately re-hit it.
	eps := max(surface_offset(h.point), 2e-4)
	sn := h.shadow_normal
	if dot(sn, sn) < 1e-12 do sn = n

	if h.transmission > 0 {
		ior := max(h.ior, 1.001)
		inside := dot(geo_original, r.dir) > 0
		eta := (1 / ior) if !inside else ior
		cos_i := clamp(-dot(r.dir, n), 0, 1)
		f0 := ((1 - ior) / (1 + ior)) * ((1 - ior) / (1 + ior))
		F := fresnel_schlick(cos_i, f0)
		refl_dir := maths.normalize(reflected(r.dir, n))
		if dot(refl_dir, geo) < 0 do refl_dir = maths.normalize(reflected(r.dir, geo))
		// A ray still inside glass at the bounce limit takes the sky along its way out instead of
		// black, which left dark dots; other surfaces keep black so no sky leaks into closed rooms.
		glass_ray :: proc(fs: ^Flat_Scene, r: Ray, rng: ^maths.Rng, sample: u64, depth: int, can_diffuse: bool, seen: ^Seen) -> Vec3 {
			if depth >= MAX_BOUNCES do return sky_color_at(fs, r.dir)
			return trace_path(fs, r, rng, sample, depth, can_diffuse, seen)
		}
		// The filter goes by the picture that is the stronger here; where both show, by neither.
		through, mirrored := seen, seen
		if seen != nil {
			seen_through(fs, seen, h, h.color)
			if F < 0.5 {
				seen.mirror += seen.color * F
				seen.color *= 1 - F
				mirrored = nil
			} else do through = nil
			if F > 0.2 && F < 0.8 do through, mirrored = nil, nil
		}
		refl := glass_ray(fs, Ray{h.point + geo * eps, refl_dir}, rng, sample, depth + 1, can_diffuse, mirrored)
		k := 1 - eta * eta * (1 - cos_i * cos_i)
		if k < 0 do return apply_haze(fs, h.color * refl, h.t)
		refr := eta * r.dir + n * (eta * cos_i - math.sqrt(k))
		if dot(refr, geo) >= 0 {
			// The smooth shading normal turned the transmitted ray back across the actual
			// facet; use the facet normal so the exit ray leaves the solid instead of
			// immediately hitting the same face again.
			cos_g := clamp(-dot(r.dir, geo), 0, 1)
			k = 1 - eta * eta * (1 - cos_g * cos_g)
			if k < 0 do return apply_haze(fs, h.color * refl, h.t)
			F = fresnel_schlick(cos_g, f0)
			refr = eta * r.dir + geo * (eta * cos_g - math.sqrt(k))
		}
		trans := glass_ray(fs, Ray{h.point - geo * eps, maths.normalize(refr)}, rng, sample, depth + 1, can_diffuse, through)
		return apply_haze(fs, h.color * (refl * F + trans * (1 - F)), h.t)
	}

	if h.metal > 0 {
		d := reflected(r.dir, n)
		if h.roughness > 0 {
			d = maths.normalize(d + random_unit(rng) * (h.roughness * h.roughness))
			if dot(d, n) <= 0 do d = reflected(r.dir, n)
		}
		further := seen_metal(fs, seen, h, n)
		return apply_haze(fs, h.color * trace_path(fs, Ray{h.point + n * eps, d}, rng, sample, depth + 1, can_diffuse, further), h.t)
	}

	coat_dir, coat_f, coated := coat_reflection(h, r.dir, n, rng)
	if seen != nil do seen_surface(fs, seen, h, n, h.color * (1 - coat_f) + coat_f, coated)
	coat := Vec3{}
	if coated do coat = trace_path(fs, Ray{h.point + n * eps, coat_dir}, rng, sample, depth + 1, can_diffuse)

	// Diffuse: direct sun, sky and lamps at this hit. The sky estimate is the old
	// four-way cosine version; the one object bounce is taken only if still allowed.
	lit := Vec3{}
	if fs.has_sun && dot(n, fs.sun_dir) > 0 {
		sun := sun_sample(fs, sample, rng)
		nl := dot(n, sun)
		if nl > 0 {
			vis := shadow_vis(fs, h.point, sn, eps, sun)
			lit += fs.sun_color * nl * vis
		}
	}
	lit += sky_diffuse(fs, n)
	if fs.has_emitters do lit += direct_emitters(fs, h.point, n, rng, sample)
	lit += direct_lamps(fs, h.point, n, rng)
	lit = scene.cel_light(lit, scene.cel_bands(fs.sky))   // the cartoon look; unchanged when it is off
	out := h.color * lit
	if fs.diffuse_bounce && can_diffuse && depth + 1 < MAX_BOUNCES {
		f := f64(sample)
		u1 := f32(f * 0.7548776662466927 - math.floor(f * 0.7548776662466927))
		u2 := f32(f * 0.5698402909980532 - math.floor(f * 0.5698402909980532))
		// A per-hit phase keeps the one sample from banding while the pass index
		// still walks the hemisphere in a low-discrepancy order.
		u1 = u1 * 0.75 + maths.rng_f32(rng) * 0.25
		u2 = u2 * 0.75 + maths.rng_f32(rng) * 0.25
		if rng.spread {
			maths.rng_pair(rng)
			u1, u2 = maths.rng_f32(rng), maths.rng_f32(rng)
		}
		bounce := cosine_dir(n, u1, u2)
		out += h.color * trace_path(fs, Ray{h.point + n * eps, bounce}, rng, sample, depth + 1, false)
	}
	if coated do out = out * (1 - coat_f) + coat * coat_f
	return apply_haze(fs, out, h.t)
}

// The old iterative loop is still the fastest path for scenes with no glass and no
// diffuse bounce; the recursive path exists for reflection/refraction and option 3.
@(private)
radiance_loop :: proc(fs: ^Flat_Scene, r: Ray, rng: ^maths.Rng, sample: u64, seen: ^Seen = nil) -> Vec3 {
	seen := seen
	throughput := Vec3{1, 1, 1}
	out := Vec3{}
	ray := r
	cel := scene.cel_bands(fs.sky)
	for bounce in 0 ..< MAX_BOUNCES {
		if bounce > 0 do count_ray(.Bounce)
		h, ok := hit_copy(fs, ray, 1e-4)
		if !ok {
			out += throughput * sky_color_at(fs, ray.dir)
			break
		}
		surface_hit(fs, &h, rng)
		if h.emission.x > 0 || h.emission.y > 0 || h.emission.z > 0 {
			out += throughput * apply_haze(fs, h.emission, h.t)
			break
		}
		if h.glow != {} do out += throughput * apply_haze(fs, h.glow, h.t)
		h.color = pattern_color(h)
		original_n := h.normal
		n := original_n
		if dot(n, ray.dir) > 0 do n = -n
		eps := max(surface_offset(h.point), h.shadow_eps)
		sn := h.shadow_normal
		if dot(sn, sn) < 1e-12 do sn = n
		// A coated surface: the body's share is lit here, the coat's share follows the reflection.
		body := throughput
		coat_dir, coat_f, coated := coat_reflection(h, ray.dir, n, rng)
		if coated do throughput *= 1 - coat_f
		if seen != nil && h.transmission <= 0 && h.metal <= 0 {
			seen_surface(fs, seen, h, n, h.color * (1 - coat_f) + coat_f, coated)
			seen = nil
		}
		if cel > 0 && h.transmission <= 0 && h.metal <= 0 {
			// The cartoon look: the same lights as below, added up first and then cut into steps.
			lit := Vec3{}
			if fs.has_sun && dot(n, fs.sun_dir) > 0 {
				sun := sun_sample(fs, sample, rng)
				if nl := dot(n, sun); nl > 0 do lit += fs.sun_color * nl * shadow_vis(fs, h.point, sn, eps, sun)
			}
			lit += sky_diffuse(fs, n)
			if fs.has_emitters do lit += direct_emitters(fs, h.point, n, rng, sample)
			lit += direct_lamps(fs, h.point, n, rng)
			out += throughput * h.color * scene.cel_light(lit, cel)
			if coated {
				throughput = body * coat_f
				ray = Ray{h.point + n * eps, coat_dir}
				continue
			}
			out = apply_haze(fs, out, h.t)
			break
		}
		if fs.has_sun && h.transmission <= 0 && h.metal <= 0 && dot(n, fs.sun_dir) > 0 {
			sun := sun_sample(fs, sample, rng)
			nl := dot(n, sun)
			if nl > 0 {
				vis := shadow_vis(fs, h.point, sn, eps, sun)
				out += throughput * h.color * fs.sun_color * nl * vis
			}
		}
		if h.transmission <= 0 && h.metal <= 0 {
			out += throughput * h.color * sky_diffuse(fs, n)
			if fs.has_emitters do out += throughput * h.color * direct_emitters(fs, h.point, n, rng, sample)
			out += throughput * h.color * direct_lamps(fs, h.point, n, rng)
			if coated {
				throughput = body * coat_f
				ray = Ray{h.point + n * eps, coat_dir}
				continue
			}
			out = apply_haze(fs, out, h.t)
			break
		} else if h.metal > 0 {
			d := reflected(ray.dir, n)
			if h.roughness > 0 {
				d = maths.normalize(d + random_unit(rng) * (h.roughness * h.roughness))
				if dot(d, n) <= 0 do d = reflected(ray.dir, n)
			}
			seen = seen_metal(fs, seen, h, n)
			ray = Ray{h.point + n * eps, d}
			throughput *= h.color
		} else {
			break
		}
	}
	return out
}

@(private)
radiance :: proc(fs: ^Flat_Scene, r: Ray, rng: ^maths.Rng, sample: u64, seen: ^Seen = nil) -> Vec3 {
	if !fs.has_glass && !fs.diffuse_bounce do return radiance_loop(fs, r, rng, sample, seen)
	return trace_path(fs, r, rng, sample, 0, true, seen)
}
