// SPDX-License-Identifier: GPL-2.0-or-later
// Direct sampling of emissive shapes (one area sample per diffuse hit) and of Lamp nodes.
package trace

import "core:math"
import "src:maths"
import "src:scene"

@(private)
direct_emitters :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng, sample: u64) -> Vec3 {
	count := 0
	for sh in fs.shapes do if sh.emission.x > 0 || sh.emission.y > 0 || sh.emission.z > 0 do count += 1
	for n in fs.nodes do if n.op == .Leaf && (n.shape.emission.x > 0 || n.shape.emission.y > 0 || n.shape.emission.z > 0) do count += 1
	if count == 0 do return {}
	samples := max(1, fs.lamp_samples)
	out := Vec3{}
	for _ in 0 ..< samples do out += direct_emitter_one(fs, p, n, rng, count, sample)
	return out / f32(samples)
}

@(private)
direct_emitter_one :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng, count: int, sample: u64) -> Vec3 {
	pick := int(maths.rng_f32(rng) * f32(count))
	if pick >= count do pick = count - 1
	index := 0
	sh: Flat_Shape
	for candidate in fs.shapes {
		if candidate.emission.x > 0 || candidate.emission.y > 0 || candidate.emission.z > 0 {
			if index == pick {
				sh = candidate
				break
			}
			index += 1
		}
	}
	for n in fs.nodes {
		if n.op != .Leaf do continue
		candidate := n.shape
		if candidate.emission.x > 0 || candidate.emission.y > 0 || candidate.emission.z > 0 {
			if index == pick {
				sh = candidate
				break
			}
			index += 1
		}
	}

	if sh.kind == .Sphere {
		to := sh.center - p
		d2 := dot(to, to)
		radius := sh.params.x * max(abs(sh.scale.x), max(abs(sh.scale.y), abs(sh.scale.z)))
		if d2 <= radius * radius * 1.0001 do return {}
		d := math.sqrt(d2)
		axis := to / d
		cos_alpha := math.sqrt(max(0, 1 - (radius * radius) / d2))
		u := maths.rng_f32(rng)
		phi := 2 * math.PI * maths.rng_f32(rng)
		cos_theta := 1 - u * (1 - cos_alpha)
		sin_theta := math.sqrt(max(0, 1 - cos_theta * cos_theta))
		up := Vec3{0, 1, 0} if abs(axis.y) < 0.999 else Vec3{1, 0, 0}
		t := maths.normalize(maths.cross(up, axis))
		b := maths.cross(axis, t)
		dir := maths.normalize(axis * cos_theta + t * (sin_theta * math.cos(phi)) + b * (sin_theta * math.sin(phi)))
		cos_s := dot(n, dir)
		if cos_s <= 0 do return {}
		if emitter_occluded(fs, p + n * surface_offset(p), dir, max(0, d - radius), sh) do return {}
		return sh.emission * (cos_s * 2 * math.PI * (1 - cos_alpha) / math.PI * f32(count))
	}

	hit, area, ok := emitter_surface(sh, p, rng, sample)
	if !ok do return {}
	to := hit.point - p
	d2 := dot(to, to)
	if d2 < 1e-8 do return {}
	d := math.sqrt(d2)
	dir := to / d
	cos_s := dot(n, dir)
	cos_l := dot(hit.normal, -dir)
	if cos_s <= 0 || cos_l <= 0 do return {}
	if emitter_occluded(fs, p + n * surface_offset(p), dir, d, sh) do return {}
	return sh.emission * (area * cos_s * cos_l / (math.PI * d2) * f32(count))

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
		if maths.rng_f32(rng) * (cap_area + side_half) < cap_area {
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
		return hit, area * abs(sh.scale.x * sh.scale.y * sh.scale.z), true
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
			local[axis] = h[axis] * sign
			normal[axis] = sign
			area = visible_area
			hit.point = sh.center + mul4(sh.rot, local * sh.scale)
			hit.normal = normalize_or(mul4(sh.rot, div3(normal, sh.scale)), normal)
			return hit, area * abs(sh.scale.x * sh.scale.y * sh.scale.z), true
		}
	}
	// Below the base and inside the cone's slope carried on downwards, only the base can be seen.
	// Further out to the side the slope shows too, and the general sampler below handles it.
	if sh.kind == .Cone && lp.y <= -half && lp.x * lp.x + lp.z * lp.z <= math.pow(sh.params.x * (half - lp.y) / sh.params.y, 2) {
		R := sh.params.x
		a := maths.rng_f32(rng) * 2 * math.PI
		rr := R * math.sqrt(maths.rng_f32(rng))
		local = Vec3{rr * math.cos(a), -half, rr * math.sin(a)}
		normal = {0, -1, 0}
		area = math.PI * R * R
		hit.point = sh.center + mul4(sh.rot, local * sh.scale)
		hit.normal = normalize_or(mul4(sh.rot, div3(normal, sh.scale)), normal)
		return hit, area * abs(sh.scale.x * sh.scale.y * sh.scale.z), true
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
		if maths.rng_f32(rng) * (side + caps) < side {
			a := maths.rng_f32(rng) * 2 * math.PI
			local = Vec3{r * math.cos(a), (maths.rng_f32(rng) - 0.5) * h, r * math.sin(a)}
			normal = Vec3{math.cos(a), 0, math.sin(a)}
		} else {
			up := 1 if maths.rng_f32(rng) < 0.5 else -1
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
		if maths.rng_f32(rng) * (side + base) < side {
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
	area *= abs(sh.scale.x * sh.scale.y * sh.scale.z)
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
	h, ok := hit_copy(fs, Ray{o, d}, 1e-4)
	if !ok || h.t >= distance - 1e-4 do return false
	eh, eok := hit_flat(emitter, Ray{o, d}, 1e-4)
	if eok && abs(eh.t - h.t) <= 1e-4 do return false
	return true
}

// Light from every lamp at a diffuse hit at p facing n: one shadow ray each, to a random point on
// the lamp's ball, so a bigger lamp gives softer shadows. Falls off with the square of the
// distance (never nearer than the ball's radius) and with a spot's cone; glass tints it.
@(private)
direct_lamps :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng) -> Vec3 {
	out := Vec3{}
	for l in fs.lamps {
		q := l.pos + random_unit(rng) * l.lamp.radius
		to := q - p
		d2 := dot(to, to)
		if d2 < 1e-8 do continue
		d := math.sqrt(d2)
		dir := to / d
		cos_s := dot(n, dir)
		if cos_s <= 0 do continue
		cone := scene.lamp_cone(l.lamp, l.aim, maths.normalize(p - l.pos))
		if cone <= 0 do continue
		vis := lamp_vis(fs, p + n * surface_offset(p), dir, d)
		if vis == {} do continue
		out += vis * l.lamp.color * (l.lamp.brightness * cos_s * cone / max(d2, l.lamp.radius * l.lamp.radius))
	}
	return out
}

// How much light gets from o along d over `distance`: 0 past anything solid, tinted by glass.
@(private)
lamp_vis :: proc(fs: ^Flat_Scene, o, d: Vec3, distance: f32) -> Vec3 {
	vis := Vec3{1, 1, 1}
	from, left := o, distance
	for _ in 0 ..< 4 {
		h, ok := hit_copy(fs, Ray{from, d}, 1e-4)
		if !ok || h.t >= left - 1e-4 do return vis
		if h.transmission <= 0 do return {}
		vis *= h.color
		from, left = h.point + d * 1e-4, left - h.t
	}
	return vis
}
