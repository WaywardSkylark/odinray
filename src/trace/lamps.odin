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

	u := random_unit(rng)
	local := u * sh.params.x
	world_p := sh.center + mul4(sh.rot, local * sh.scale)
	world_n := normalize_or(mul4(sh.rot, div3(u, sh.scale)), n)
	to := world_p - p
	d2 := dot(to, to)
	if d2 < 1e-8 do return {}
	d := math.sqrt(d2)
	dir := to / d
	cos_s := dot(n, dir)
	cos_l := dot(world_n, -dir)
	if cos_s <= 0 || cos_l <= 0 do return {}
	eps := surface_offset(p)
	if emitter_occluded(fs, p + n * eps, dir, d, sh) do return {}

	area := 4 * math.PI * sh.params.x * sh.params.x * abs(sh.scale.x * sh.scale.y * sh.scale.z)
	// The diffuse BRDF's 1/pi is already the convention used by the sun term, so
	// the area/solid-angle conversion is the only extra factor.
	weight := area * cos_s * cos_l / (math.PI * d2)
	return sh.emission * (weight * f32(count))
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
