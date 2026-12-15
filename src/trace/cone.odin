// SPDX-License-Identifier: GPL-2.0-or-later
// A finite cone: base radius R at y=-h/2, apex at y=+h/2.
package trace

import "core:math"
import "src:maths"

@(private)
cone_normal :: proc(sh: Flat_Shape, p: Vec3) -> Vec3 {
	half := sh.params.y * 0.5
	k := sh.params.x / sh.params.y
	m := half - p.y
	n := Vec3{p.x, k * k * m, p.z}
	return normalize_or(n, {0, 1, 0})
}

@(private)
span_cone :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	R := sh.params.x
	h := sh.params.y
	if h <= 1e-8 do return {}
	half := h * 0.5
	k := R / h
	k2 := k * k
	ox, oy, oz := lr.origin.x, lr.origin.y, lr.origin.z
	dx, dy, dz := lr.dir.x, lr.dir.y, lr.dir.z

	A := dx * dx + dz * dz - k2 * dy * dy
	B := 2 * (ox * dx + oz * dz + k2 * (half - oy) * dy)
	C := ox * ox + oz * oz - k2 * (half - oy) * (half - oy)

	ts: [4]f32
	normals: [4]Vec3
	n := 0
	add_side :: proc(ts: ^[4]f32, normals: ^[4]Vec3, n: ^int, sh: Flat_Shape, lr: Ray, t: f32, half: f32) {
		p := lr.origin + lr.dir * t
		if p.y < -half - 1e-4 || p.y > half + 1e-4 do return
		if n^ >= 4 do return
		ts^[n^] = t
		normals^[n^] = cone_normal(sh, p)
		n^ += 1
	}
	if abs(A) > 1e-12 {
		disc := B * B - 4 * A * C
		if disc >= 0 {
			sq := math.sqrt(disc)
			add_side(&ts, &normals, &n, sh, lr, (-B - sq) / (2 * A), half)
			add_side(&ts, &normals, &n, sh, lr, (-B + sq) / (2 * A), half)
		}
	} else if abs(B) > 1e-12 {
		add_side(&ts, &normals, &n, sh, lr, -C / B, half)
	}

	if abs(dy) > 1e-12 {
		t := (-half - oy) / dy
		p := lr.origin + lr.dir * t
		if p.x * p.x + p.z * p.z <= R * R + 1e-5 && n < 4 {
			ts[n] = t
			normals[n] = {0, -1, 0}
			n += 1
		}
	}
	if n == 0 do return {}

	// Sort the surface crossings; for a convex cone they bound the solid.
	for i in 1 ..< n {
		j := i
		for j > 0 && ts[j - 1] > ts[j] {
			ts[j - 1], ts[j] = ts[j], ts[j - 1]
			normals[j - 1], normals[j] = normals[j], normals[j - 1]
			j -= 1
		}
	}
	t0, t1 := ts[0], ts[n - 1]
	if t1 < 0 do return {}
	return Span{
		t0 = t0, t1 = t1,
		n0 = normalize_or(mul4(sh.rot, div3(normals[0], sh.scale)), normals[0]),
		n1 = normalize_or(mul4(sh.rot, div3(normals[n - 1], sh.scale)), normals[n - 1]),
		ok = true,
	}
}

@(private)
hit_cone :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	sp := span_cone(sh, r)
	if !sp.ok do return {}, false
	choose := -1
	if sp.t0 >= t_min {
		choose = 0
	} else if sp.t1 >= t_min {
		choose = 1
	}
	if choose < 0 do return {}, false
	t := sp.t0 if choose == 0 else sp.t1
	n := sp.n0 if choose == 0 else sp.n1
	return Hit{
		t = t, point = maths.ray_at(r, t), normal = n, color = sh.color,
		emission = sh.emission, local = lr.origin + lr.dir * t, pattern = sh.pattern,
		roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission,
	}, true
}
