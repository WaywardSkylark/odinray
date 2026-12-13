// SPDX-License-Identifier: MIT
// Direct sampling of emissive spheres: one area sample per diffuse hit.
package trace

import "core:math"
import "src:maths"

@(private)
direct_emitters :: proc(fs: ^Flat_Scene, p, n: Vec3, rng: ^maths.Rng) -> Vec3 {
	count := 0
	for sh in fs.shapes do if sh.kind == .Sphere && (sh.emission.x > 0 || sh.emission.y > 0 || sh.emission.z > 0) do count += 1
	if count == 0 do return {}

	pick := int(maths.rng_f32(rng) * f32(count))
	if pick >= count do pick = count - 1
	index := 0
	sh: Flat_Shape
	for candidate in fs.shapes {
		if candidate.kind == .Sphere && (candidate.emission.x > 0 || candidate.emission.y > 0 || candidate.emission.z > 0) {
			if index == pick {
				sh = candidate
				break
			}
			index += 1
		}
	}

	to := sh.center - p
	d2 := dot(to, to)
	radius := sh.params.x * max(abs(sh.scale.x), max(abs(sh.scale.y), abs(sh.scale.z)))
	if d2 <= radius * radius * 1.0001 do return {}
	d := math.sqrt(d2)
	axis := to / d
	cos_alpha := math.sqrt(max(0, 1 - (radius * radius) / d2))
	// Uniform solid-angle sample of the sphere's visible cone. This removes the
	// 1/d^2 fireflies of the old area-point estimator; the cone always hits the lamp.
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
	eps := surface_offset(p)
	if emitter_occluded(fs, p + n * eps, dir, max(0, d - radius), sh) do return {}

	solid_angle := 2 * math.PI * (1 - cos_alpha)
	return sh.emission * (cos_s * solid_angle / math.PI * f32(count))
}

@(private)
emitter_occluded :: proc(fs: ^Flat_Scene, o, d: Vec3, distance: f32, emitter: Flat_Shape) -> bool {
	for sh in fs.shapes {
		if sh.center == emitter.center && sh.params.x == emitter.params.x do continue
		h, ok := hit_flat(sh, Ray{o, d}, 1e-4)
		if ok && h.t < distance - 1e-4 do return true
	}
	for sh in fs.planes {
		h, ok := hit_flat(sh, Ray{o, d}, 1e-4)
		if ok && h.t < distance - 1e-4 do return true
	}
	return false
}
