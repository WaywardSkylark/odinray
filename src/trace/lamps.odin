// SPDX-License-Identifier: GPL-2.0-or-later
// Direct sampling of emissive shapes (one area sample per diffuse hit) and of Lamp nodes.
package trace

import "core:math"
import "src:maths"
import "src:scene"

@(private)
direct_emitters :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng, sample: u64) -> Vec3 {
	if len(fs.emitters) == 0 do return {}
	samples := max(1, fs.lamp_samples)
	out := Vec3{}
	for _ in 0 ..< samples {
		light, _, _ := direct_emitter_one(fs, p, n, rng, sample)
		out += light
	}
	return out / f32(samples)
}

@(private)
glows :: proc(sh: ^Flat_Shape) -> bool { return sh.emission.x > 0 || sh.emission.y > 0 || sh.emission.z > 0 }

// One sample of the light that reaches p, facing n, straight from the glowing shapes. facing: how much
// p and the spot it came from face each other, the two cosines over the distance squared.
@(private)
direct_emitter_one :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng, sample: u64) -> (light: Vec3, facing: f32, pick: int) {
	count := len(fs.emitters)
	pick = min(int(maths.rng_f32(rng) * f32(count)), count - 1)
	sh := fs.emitters[pick]^

	if sh.kind == .Sphere {
		to := sh.center - p
		d2 := dot(to, to)
		radius := ball_radius(sh)
		if d2 <= radius * radius * 1.0001 do return
		d := math.sqrt(d2)
		axis := to / d
		cos_alpha := math.sqrt(max(0, 1 - (radius * radius) / d2))
		maths.rng_pair(rng)
		u := maths.rng_f32(rng)
		phi := 2 * math.PI * maths.rng_f32(rng)
		cos_theta := 1 - u * (1 - cos_alpha)
		sin_theta := math.sqrt(max(0, 1 - cos_theta * cos_theta))
		up := Vec3{0, 1, 0} if abs(axis.y) < 0.999 else Vec3{1, 0, 0}
		t := maths.normalize(maths.cross(up, axis))
		b := maths.cross(axis, t)
		dir := maths.normalize(axis * cos_theta + t * (sin_theta * math.cos(phi)) + b * (sin_theta * math.sin(phi)))
		cos_s := dot(n, dir)
		if cos_s <= 0 do return
		if emitter_occluded(fs, p + n * surface_offset(p), dir, max(0, d - radius), sh) do return
		light = sh.emission * (cos_s * 2 * math.PI * (1 - cos_alpha) / math.PI * f32(count))
		return light, ball_facing(sh, p, n, dir), pick
	}

	hit, area, ok := emitter_surface(sh, p, rng, sample)
	if !ok do return
	to := hit.point - p
	d2 := dot(to, to)
	if d2 < 1e-8 do return
	d := math.sqrt(d2)
	dir := to / d
	cos_s := dot(n, dir)
	cos_l := dot(hit.normal, -dir)
	if cos_s <= 0 || cos_l <= 0 do return
	if emitter_occluded(fs, p + n * surface_offset(p), dir, d, sh) do return
	light = sh.emission * (area * cos_s * cos_l / (math.PI * d2) * f32(count))
	return light, cos_s * cos_l / d2, pick
}

@(private)
ball_radius :: proc(sh: Flat_Shape) -> f32 { return sh.params.x * max(abs(sh.scale.x), max(abs(sh.scale.y), abs(sh.scale.z))) }

// facing (see direct_emitter_one) for the nearest point of a ball along dir.
@(private)
ball_facing :: proc(sh: Flat_Shape, p, n, dir: Vec3) -> f32 {
	to, radius := sh.center - p, ball_radius(sh)
	along := dot(to, dir)
	half := math.sqrt(max(0, radius * radius - max(0, dot(to, to) - along * along)))
	return max(dot(n, dir), 0) * half / radius / max((along - half) * (along - half), 1e-12)
}

// How many times larger the shape's scale makes a bit of its surface that faces n before scaling.
@(private)
stretch :: proc(sh: Flat_Shape, n: Vec3) -> f32 {
	return abs(sh.scale.x * sh.scale.y * sh.scale.z) * maths.length(div3(n, sh.scale)) / maths.length(n)
}

@(private)
emitter_surface :: proc(sh: Flat_Shape, p: Vec3, rng: ^maths.Rng, sample: u64) -> (hit: Hit, area: f32, ok: bool) {
	local: Vec3
	normal: Vec3
	half := sh.params.y * 0.5
	lp := mul4(sh.inv_rot, p - sh.center)
	if sh.kind == .Cylinder && abs(lp.y) > half {
		R := sh.params.x
		h := sh.params.y
		up := f32(-1) if lp.y < -half else f32(1)
		cap_area := math.PI * R * R
		side_half := math.PI * R * h
		// `area` is one over the chance of picking a point, so it is the area of everything that
		// can be picked, whichever part this sample landed on.
		in_cap := maths.rng_f32(rng) * (cap_area + side_half) < cap_area
		maths.rng_pair(rng)
		if in_cap {
			a := maths.rng_f32(rng) * 2 * math.PI
			rr := R * math.sqrt(maths.rng_f32(rng))
			local = Vec3{rr * math.cos(a), up * half, rr * math.sin(a)}
			normal = Vec3{0, up, 0}
		} else {
			phi := math.atan2(lp.z, lp.x)
			a := phi + (maths.rng_f32(rng) - 0.5) * math.PI
			local = Vec3{R * math.cos(a), (maths.rng_f32(rng) - 0.5) * h, R * math.sin(a)}
			normal = Vec3{math.cos(a), 0, math.sin(a)}
		}
		area = cap_area + side_half
		hit.point = sh.center + mul4(sh.rot, local * sh.scale)
		hit.normal = normalize_or(mul4(sh.rot, div3(normal, sh.scale)), normal)
		return hit, area * stretch(sh, normal), true
	}
	if sh.kind == .Box {
		h := sh.params * 0.5
		face_area := [3]f32{4 * h.y * h.z, 4 * h.x * h.z, 4 * h.x * h.y}
		pick_axis: [6]int
		pick_sign: [6]f32
		nvis := 0
		visible_area := f32(0)
		for axis in 0 ..< 3 {
			for side in 0 ..< 2 {
				sign := f32(-1) if side == 0 else f32(1)
				center := Vec3{}
				center[axis] = sign * h[axis]
				normal := Vec3{}
				normal[axis] = sign
				if dot(normal, lp - center) > 0 {
					pick_axis[nvis] = axis
					pick_sign[nvis] = sign
					nvis += 1
					visible_area += face_area[axis]
				}
			}
		}
		if nvis > 0 {
			u := maths.rng_f32(rng) * visible_area
			chosen := 0
			acc := f32(0)
			for k in 0 ..< nvis {
				acc += face_area[pick_axis[k]]
				if acc >= u {
					chosen = k
					break
				}
			}
			axis := pick_axis[chosen]
			sign := pick_sign[chosen]
			local = Vec3{
				(maths.rng_f32(rng) * 2 - 1) * h.x,
				(maths.rng_f32(rng) * 2 - 1) * h.y,
				(maths.rng_f32(rng) * 2 - 1) * h.z,
			}
			if rng.spread {   // the two that count from one pair
				maths.rng_pair(rng)
				for k in 1 ..= 2 do local[(axis + k) % 3] = (maths.rng_f32(rng) * 2 - 1) * h[(axis + k) % 3]
			}
			local[axis] = h[axis] * sign
			normal[axis] = sign
			area = visible_area
			hit.point = sh.center + mul4(sh.rot, local * sh.scale)
			hit.normal = normalize_or(mul4(sh.rot, div3(normal, sh.scale)), normal)
			return hit, area * stretch(sh, normal), true
		}
	}
	// Below the base and inside the cone's slope carried on downwards, only the base can be seen.
	// Further out to the side the slope shows too, and the general sampler below handles it.
	if sh.kind == .Cone && lp.y <= -half && lp.x * lp.x + lp.z * lp.z <= math.pow(sh.params.x * (half - lp.y) / sh.params.y, 2) {
		R := sh.params.x
		maths.rng_pair(rng)
		a := maths.rng_f32(rng) * 2 * math.PI
		rr := R * math.sqrt(maths.rng_f32(rng))
		local = Vec3{rr * math.cos(a), -half, rr * math.sin(a)}
		normal = {0, -1, 0}
		area = math.PI * R * R
		hit.point = sh.center + mul4(sh.rot, local * sh.scale)
		hit.normal = normalize_or(mul4(sh.rot, div3(normal, sh.scale)), normal)
		return hit, area * stretch(sh, normal), true
	}
	switch sh.kind {
	case .Mesh:
		h, a, ok := mesh_surface(sh, rng)
		return h, a, ok
	case .Box:
		h := sh.params * 0.5
		a: [3]f32 = {4 * h.y * h.z, 4 * h.x * h.z, 4 * h.x * h.y}
		total := a[0] + a[1] + a[2]
		pick := maths.rng_f32(rng) * total
		axis := 0
		if pick > a[0] do axis = 1
		if pick > a[0] + a[1] do axis = 2
		sign := 1 if maths.rng_f32(rng) < 0.5 else -1
		local = Vec3{
			(maths.rng_f32(rng) * 2 - 1) * h.x,
			(maths.rng_f32(rng) * 2 - 1) * h.y,
			(maths.rng_f32(rng) * 2 - 1) * h.z,
		}
		local[axis] = h[axis] * f32(sign)
		normal[axis] = f32(sign)
		area = 2 * total   // the whole surface: both faces of each pair
	case .Cylinder:
		r := sh.params.x
		h := sh.params.y
		side := 2 * math.PI * r * h
		caps := 2 * math.PI * r * r
		on_side := maths.rng_f32(rng) * (side + caps) < side
		if on_side {
			maths.rng_pair(rng)
			a := maths.rng_f32(rng) * 2 * math.PI
			local = Vec3{r * math.cos(a), (maths.rng_f32(rng) - 0.5) * h, r * math.sin(a)}
			normal = Vec3{math.cos(a), 0, math.sin(a)}
		} else {
			up := 1 if maths.rng_f32(rng) < 0.5 else -1
			maths.rng_pair(rng)
			a := maths.rng_f32(rng) * 2 * math.PI
			rr := r * math.sqrt(maths.rng_f32(rng))
			local = Vec3{rr * math.cos(a), f32(up) * h * 0.5, rr * math.sin(a)}
			normal = Vec3{0, f32(up), 0}
		}
		area = side + caps
	case .Cone:
		R := sh.params.x
		h := sh.params.y
		slant := math.sqrt(R * R + h * h)
		side := math.PI * R * slant
		base := math.PI * R * R
		on_side := maths.rng_f32(rng) * (side + base) < side
		maths.rng_pair(rng)
		if on_side {
			// Area-uniform on the side: radius grows as sqrt(u).
			u := math.sqrt(maths.rng_f32(rng))
			a := maths.rng_f32(rng) * 2 * math.PI
			local = Vec3{R * u * math.cos(a), h * 0.5 - h * u, R * u * math.sin(a)}
			normal = Vec3{math.cos(a), R / h, math.sin(a)}
		} else {
			a := maths.rng_f32(rng) * 2 * math.PI
			rr := R * math.sqrt(maths.rng_f32(rng))
			local = Vec3{rr * math.cos(a), -h * 0.5, rr * math.sin(a)}
			normal = {0, -1, 0}
		}
		area = side + base
	case .Torus:
		R := sh.params.x
		r := sh.params.y
		maths.rng_pair(rng)
		a := maths.rng_f32(rng) * 2 * math.PI
		v := (maths.rng_f32(rng) * 2 - 1) * math.PI
		// Rejection makes the u,v samples area-uniform on the tube.
		for _ in 0 ..< 8 {
			if maths.rng_f32(rng) * (R + r) <= R + r * math.cos(v) do break
			v = (maths.rng_f32(rng) * 2 - 1) * math.PI
		}
		rad := R + r * math.cos(v)
		local = Vec3{rad * math.cos(a), r * math.sin(v), rad * math.sin(a)}
		normal = Vec3{math.cos(v) * math.cos(a), math.sin(v), math.cos(v) * math.sin(a)}
		area = 4 * math.PI * math.PI * R * r
	case .Sphere, .Plane, .Heightfield:
		return {}, 0, false
	}
	hit.point = sh.center + mul4(sh.rot, local * sh.scale)
	hit.normal = normalize_or(mul4(sh.rot, div3(normal, sh.scale)), normal)
	area *= stretch(sh, normal)
	return hit, area, true
}

@(private)
same_emitter :: proc(a, b: Flat_Shape) -> bool {
	return a.kind == b.kind && a.center == b.center && a.params == b.params && a.scale == b.scale
}

@(private)
emitter_occluded :: proc(fs: ^Flat_Scene, o, d: Vec3, distance: f32, emitter: Flat_Shape) -> bool {
	// The scene BVH/CSG test knows every occluder. If the nearest hit is the emitter itself,
	// it is not an occluder; compare its distance with a direct emitter hit.
	count_ray(.Shadow)
	if !fs.has_csg {   // anything before the emitter's own surface
		eh, eok := hit_flat(emitter, Ray{o, d}, 1e-4)
		return blocked(fs, Ray{o, d}, (min(distance, eh.t) if eok else distance) - 1e-4)
	}
	h, ok := hit_copy(fs, Ray{o, d}, 1e-4)
	if !ok || h.t >= distance - 1e-4 do return false
	eh, eok := hit_flat(emitter, Ray{o, d}, 1e-4)
	if eok && abs(eh.t - h.t) <= 1e-4 do return false
	return true
}

// At most this many lamps are sampled directly at one diffuse hit; brighter lamps are given
// proportionally more picks and the few dominant ones are always included.
@(private)
LAMP_PICKS :: 4

// The spot cone using cosines cached on the snapshot lamp, matching scene.lamp_cone.
@(private)
lamp_weight_cone :: proc(l: Flat_Lamp, dir_from_lamp: Vec3) -> f32 {
	if !l.spot_on do return 1
	c := dot(l.aim, dir_from_lamp)
	if c <= l.cos_outer do return 0
	if c >= l.cos_inner do return 1
	f := (c - l.cos_outer) / (l.cos_inner - l.cos_outer)
	return f * f * (3 - 2 * f)
}

// A cheap estimate of a lamp's possible contribution, using no rays. It is only a sampling
// weight: any positive value independent of the random ball point keeps the estimator unbiased.
@(private)
lamp_weight :: proc(l: Flat_Lamp, p, n: Vec3) -> f32 {
	if l.power <= 0 do return 0
	to := l.pos - p
	d2 := dot(to, to)
	if d2 < 1e-8 do return 0
	nd := dot(n, to)
	if nd <= -l.lamp.radius do return 0
	cone := f32(1)
	if l.spot_on {
		cone = lamp_weight_cone(l, -to / math.sqrt(d2))
		if cone <= 0 do return 0
	}
	// The exact contribution has nd / (d * d2); dropping 1/d keeps the weight cheap and still
	// tracks the same falloff and horizon side. The radius adds a safe positive floor.
	cos_w := max(nd, 0) + l.lamp.radius
	return l.power * cone * cos_w / max(d2, l.radius2)
}

// The exact contribution of one lamp: one random point on its ball so a bigger lamp gives
// softer shadows, square falloff (never nearer than the ball's radius), spot cone, glass tint.
@(private)
lamp_contribution :: proc(fs: ^Flat_Scene, p, n: Vec3, l: Flat_Lamp, rng: ^maths.Rng) -> Vec3 {
	q := l.pos + random_unit(rng) * l.lamp.radius
	to := q - p
	d2 := dot(to, to)
	if d2 < 1e-8 do return {}
	d := math.sqrt(d2)
	dir := to / d
	cos_s := dot(n, dir)
	if cos_s <= 0 do return {}
	center := l.pos - p
	cl := maths.length(center)
	if cl < 1e-12 do return {}
	cone := lamp_weight_cone(l, -center / cl)
	if cone <= 0 do return {}
	vis := lamp_vis(fs, p + n * surface_offset(p), dir, d)
	if vis == {} do return {}
	return vis * l.lamp.color * (l.lamp.brightness * cos_s * cone / max(d2, l.radius2))
}

@(private)
lamp_is_certain :: proc(cert: []int, index: int) -> bool {
	for c in cert do if c == index do return true
	return false
}

// Light from lamps at a diffuse hit at p facing n. Small counts sample every lamp. With many
// lamps, the cheap distance/cone/brightness estimate gives each a weight; clearly dominant lamps
// are always sampled, and the rest are picked by systematic probability-proportional-to-size
// sampling. Every pick is divided by its inclusion probability, so the mean is unchanged while
// only a handful of shadow rays are traced.
@(private)
direct_lamps :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng) -> Vec3 {
	if len(fs.lamps) == 0 do return {}
	if fs.lamp_exhaustive || len(fs.lamps) <= LAMP_PICKS {
		out := Vec3{}
		for l in fs.lamps do out += lamp_contribution(fs, p, n, l, rng)
		return out
	}
	WEIGHT_CACHE :: 256
	weights: [WEIGHT_CACHE]f32
	cached := len(fs.lamps) <= WEIGHT_CACHE
	total := f32(0)
	top_w: [LAMP_PICKS]f32
	top_i: [LAMP_PICKS]int
	for i in 0 ..< LAMP_PICKS {
		top_w[i] = -1
		top_i[i] = -1
	}
	for l, i in fs.lamps {
		w := lamp_weight(l, p, n)
		if cached do weights[i] = w
		if w <= 0 do continue
		total += w
		if w > top_w[LAMP_PICKS - 1] {
			pos := LAMP_PICKS - 1
			for pos > 0 && w > top_w[pos - 1] do pos -= 1
			for j := LAMP_PICKS - 1; j > pos; j -= 1 {
				top_w[j] = top_w[j - 1]
				top_i[j] = top_i[j - 1]
			}
			top_w[pos] = w
			top_i[pos] = i
		}
	}
	if total <= 0 do return {}

	// Pull out dominant lamps as certainties until every remaining weight fits a grid step.
	slots := LAMP_PICKS
	remaining := total
	cert: [LAMP_PICKS]int
	cert_n := 0
	for c in 0 ..< LAMP_PICKS {
		if slots <= 0 || top_i[c] < 0 do break
		if top_w[c] * f32(slots) > remaining {
			cert[cert_n] = top_i[c]
			cert_n += 1
			slots -= 1
			remaining -= top_w[c]
		} else {
			break
		}
	}
	out := Vec3{}
	for c in 0 ..< cert_n do out += lamp_contribution(fs, p, n, fs.lamps[cert[c]], rng)
	if slots <= 0 || remaining <= 0 do return out

	// Systematic PPS over the remaining lamps: each lamp's inclusion probability is
	// slots * weight / remaining, so its contribution is divided by that.
	step := remaining / f32(slots)
	next_t := maths.rng_f32(rng) * step
	cum := f32(0)
	picked := 0
	for l, i in fs.lamps {
		if lamp_is_certain(cert[:cert_n], i) do continue
		w := weights[i] if cached else lamp_weight(l, p, n)
		if w <= 0 do continue
		cum += w
		if picked < slots && cum >= next_t {
			p_i := f32(slots) * w / remaining
			if p_i > 1 do p_i = 1
			out += lamp_contribution(fs, p, n, l, rng) / p_i
			picked += 1
			next_t += step
		}
	}
	return out
}

// How much light gets from o along d over `distance`: 0 past anything solid, tinted by glass.
@(private)
lamp_vis :: proc(fs: ^Flat_Scene, o, d: Vec3, distance: f32) -> Vec3 {
	vis := Vec3{1, 1, 1}
	if fs.no_shadows do return vis
	if !fs.has_glass {
		count_ray(.Shadow)
		return {} if blocked(fs, Ray{o, d}, distance - 1e-4) else vis
	}
	from, left := o, distance
	for _ in 0 ..< 4 {
		count_ray(.Shadow)
		h, ok := hit_copy(fs, Ray{from, d}, 1e-4)
		if !ok || h.t >= left - 1e-4 do return vis
		if h.transmission <= 0 do return {}
		vis *= h.color
		from, left = h.point + d * 1e-4, left - h.t
	}
	return vis
}
