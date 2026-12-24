// SPDX-License-Identifier: GPL-2.0-or-later
package trace

import "core:math"
import "src:maths"

// ---------------------------------------------------------------- lighting

// A shadow ray can pass through transmissive surfaces, tinted by their colour.
// No refraction or caustics: the direction is unchanged, only the colour is carried.
@(private)
shadow_vis :: proc(fs: ^Flat_Scene, p, n: Vec3, eps: f32, dir: Vec3) -> Vec3 {
	vis := Vec3{1, 1, 1}
	if fs.no_shadows do return vis
	o := p + n * eps
	if !fs.has_glass {   // nothing to tint it: is anything in the way?
		count_ray(.Shadow)
		return {} if blocked(fs, Ray{o, dir}, INF) else vis
	}
	for _ in 0 ..< 4 {
		count_ray(.Shadow)
		h, ok := hit_copy(fs, Ray{o, dir}, 1e-4)
		if !ok do break
		if h.transmission <= 0 do return {0, 0, 0}
		vis *= h.color
		o = h.point + dir * 1e-4
	}
	return vis
}

@(private)
in_shadow :: proc(fs: ^Flat_Scene, p, n: Vec3, eps: f32, dir: Vec3) -> bool {
	v := shadow_vis(fs, p, n, eps, dir)
	return v.x + v.y + v.z <= 0
}

// A shadow ray starts this far above the surface. It follows the coordinate size,
// because f32 loses precision far from the origin, but stays small enough for a
// one-centimetre object at x = 5000.
surface_offset :: proc(p: Vec3) -> f32 {
	return 0.0001 + 0.0000005 * max(abs(p.x), max(abs(p.y), abs(p.z)))
}

// A small path tracer. Direct sun light keeps plain scenes clean; the sky is only
// reached through diffuse bounces, and metal/glass add reflection and refraction.
MAX_BOUNCES :: 4
SUN_RADIUS  :: f32(0.02)
SKY_GAIN    :: f32(0.22)

@(private)
reflected :: proc(d, n: Vec3) -> Vec3 { return d - n * (2 * dot(d, n)) }

@(private)
random_unit :: proc(rng: ^maths.Rng) -> Vec3 {
	maths.rng_pair(rng)
	z := maths.rng_f32(rng) * 2 - 1
	a := maths.rng_f32(rng) * 2 * math.PI
	r := math.sqrt(max(0, 1 - z * z))
	return Vec3{r * math.cos(a), r * math.sin(a), z}
}

@(private)
fresnel_schlick :: proc(cos_theta, f0: f32) -> f32 {
	return f0 + (1 - f0) * math.pow(1 - clamp(cos_theta, 0, 1), 5)
}

@(private)
sun_sample :: proc(fs: ^Flat_Scene, sample: u64, rng: ^maths.Rng) -> Vec3 {
	// A small cone around the sun direction; the same direction is used for N.L and
	// the shadow ray, so penumbrae are real rather than a softening of the term.
	// Two golden-ratio sequences walk the disk over the 64 passes without noise.
	up := Vec3{0, 1, 0} if abs(fs.sun_dir.y) < 0.999 else Vec3{1, 0, 0}
	t := maths.normalize(maths.cross(up, fs.sun_dir))
	b := maths.cross(fs.sun_dir, t)
	f := f64(sample)
	u1 := f32(f * 0.7548776662466927 - math.floor(f * 0.7548776662466927))
	u2 := f32(f * 0.5698402909980532 - math.floor(f * 0.5698402909980532))
	if rng.spread {   // each pixel its own walk
		maths.rng_pair(rng)
		u1, u2 = maths.rng_f32(rng), maths.rng_f32(rng)
	}
	a := u2 * 2 * math.PI
	r := math.tan(SUN_RADIUS) * math.sqrt(u1)
	return maths.normalize(fs.sun_dir + t * (r * math.cos(a)) + b * (r * math.sin(a)))
}

// Cosine-weighted sky irradiance on a diffuse surface, from four fixed directions.
// This is the old sky ambient's job, but it comes from the sky gradient and still
// costs no random sample; the stochastic path then only carries object colour.
@(private)
sky_diffuse :: proc(fs: ^Flat_Scene, n: Vec3) -> Vec3 {
	if fs.bake do return {}   // the unoccluded estimate would light sealed rooms
	up := Vec3{0, 1, 0} if abs(n.y) < 0.999 else Vec3{1, 0, 0}
	t := maths.normalize(maths.cross(up, n))
	b := maths.cross(n, t)
	z := math.sqrt(f32(0.5))
	r := math.sqrt(f32(0.5))
	sum := Vec3{}
	for k in 0 ..< 4 {
		phi := math.PI * 0.5 * f32(k) + math.PI * 0.25
		d := maths.normalize(t * (r * math.cos(phi)) + b * (r * math.sin(phi)) + n * z)
		sum += sky_soft_at(fs, d) if fs.sky_pic.on else sky_color_at(fs, d)
	}
	return sum * (SKY_GAIN / 4)
}

// Returns the radiance along one camera ray. Recursion is capped by MAX_BOUNCES;
// there is no Russian roulette yet.
