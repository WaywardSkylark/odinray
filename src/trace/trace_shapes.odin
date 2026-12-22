// SPDX-License-Identifier: GPL-2.0-or-later
package trace

import "core:math"
import "src:maths"

// ---------------------------------------------------------------- hits

// A ray in the shape's own space. The direction is not normalized, so t stays the world t.
@(private)
to_local :: proc(sh: Flat_Shape, r: Ray) -> Ray {
	o := mul4(sh.inv_rot, r.origin - sh.center)
	d := mul4(sh.inv_rot, r.dir)
	return Ray{div3(o, sh.scale), div3(d, sh.scale)}
}

@(private)
sphere_normal_at :: proc(sh: Flat_Shape, lr: Ray, t: f32) -> Vec3 {
	p := lr.origin + lr.dir * t
	return normalize_or(mul4(sh.rot, div3(normalize_or(p / sh.params.x, {0, 1, 0}), sh.scale)), {0, 1, 0})
}

@(private)
span_normals_sphere :: proc(sh: Flat_Shape, lr: Ray, t0, t1: f32) -> (Vec3, Vec3) {
	p0 := lr.origin + lr.dir * t0
	p1 := lr.origin + lr.dir * t1
	n0 := normalize_or(mul4(sh.rot, div3(normalize_or(p0 / sh.params.x, {0, 1, 0}), sh.scale)), {0, 1, 0})
	n1 := normalize_or(mul4(sh.rot, div3(normalize_or(p1 / sh.params.x, {0, 1, 0}), sh.scale)), {0, 1, 0})
	return n0, n1
}

span_sphere :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	a := dot(lr.dir, lr.dir)
	if a < 1e-12 do return {}
	b := 2 * dot(lr.origin, lr.dir)
	c := dot(lr.origin, lr.origin) - sh.params.x * sh.params.x
	disc := b * b - 4 * a * c
	if disc < 0 do return {}
	sq := math.sqrt(disc)
	t0 := (-b - sq) / (2 * a)
	t1 := (-b + sq) / (2 * a)
	if t1 < 0 do return {}
	n0, n1 := span_normals_sphere(sh, lr, t0, t1)
	return Span{t0 = t0, t1 = t1, n0 = n0, n1 = n1, ok = true}
}

@(private)
span_normals_box :: proc(sh: Flat_Shape, axis: int, sign: f32) -> Vec3 {
	n: Vec3
	n[axis] = sign
	return normalize_or(mul4(sh.rot, div3(n, sh.scale)), {0, 1, 0})
}

span_box :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	half := sh.params * 0.5
	t_enter := f32(-1e30)
	t_leave := f32(1e30)
	enter_axis, exit_axis := 0, 0
	enter_sign, exit_sign := f32(1), f32(1)

	for i in 0 ..< 3 {
		o := lr.origin[i]
		d := lr.dir[i]
		h := half[i]
		if abs(d) < 1e-8 {
			if abs(o) > h do return {}
			continue
		}
		t1 := (-h - o) / d
		t2 := (h - o) / d
		if t1 > t2 {
			t1, t2 = t2, t1
		}
		if t1 > t_enter {
			t_enter = t1
			enter_axis = i
			enter_sign = -1 if d > 0 else 1
		}
		if t2 < t_leave {
			t_leave = t2
			exit_axis = i
			exit_sign = 1 if d > 0 else -1
		}
		if t_enter > t_leave do return {}
	}
	if t_leave < 0 do return {}
	return Span{
		t0 = t_enter,
		t1 = t_leave,
		n0 = span_normals_box(sh, enter_axis, enter_sign),
		n1 = span_normals_box(sh, exit_axis, exit_sign),
		ok = true,
	}
}

@(private)
hit_sphere :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	a := dot(lr.dir, lr.dir)
	if a < 1e-12 do return {}, false
	b := 2 * dot(lr.origin, lr.dir)
	c := dot(lr.origin, lr.origin) - sh.params.x * sh.params.x
	disc := b * b - 4 * a * c
	if disc < 0 do return {}, false
	sq := math.sqrt(disc)
	t := (-b - sq) / (2 * a)
	if t < t_min do t = (-b + sq) / (2 * a)
	if t < t_min do return {}, false
	return Hit{t = t, point = maths.ray_at(r, t), normal = sphere_normal_at(sh, lr, t), color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * t, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

span_plane :: proc(sh: Flat_Shape, r: Ray) -> Plane_Span {
	n := normalize_or(mul4(sh.rot, {0, 1, 0}), {0, 1, 0})
	den := dot(r.dir, n)
	if abs(den) < 1e-8 do return {}
	t := dot(sh.center - r.origin, n) / den
	return Plane_Span{t = t, enters = den < 0, ok = true}
}

@(private)
hit_plane :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	n := normalize_or(mul4(sh.rot, {0, 1, 0}), {0, 1, 0})
	den := dot(r.dir, n)
	if abs(den) < 1e-8 do return {}, false
	t := dot(sh.center - r.origin, n) / den
	if t < t_min do return {}, false
	if den > 0 do n = -n
	return Hit{t = t, point = maths.ray_at(r, t), normal = n, color = sh.color, emission = sh.emission, local = to_local(sh, Ray{r.origin, r.dir}).origin + to_local(sh, Ray{r.origin, r.dir}).dir * t, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

@(private)
hit_box :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	half := sh.params * 0.5
	t_enter := f32(-1e30)
	t_leave := f32(1e30)
	enter_axis, exit_axis := 0, 0
	enter_sign, exit_sign := f32(1), f32(1)
	for i in 0 ..< 3 {
		o := lr.origin[i]
		d := lr.dir[i]
		h := half[i]
		if abs(d) < 1e-8 {
			if abs(o) > h do return {}, false
			continue
		}
		t1 := (-h - o) / d
		t2 := (h - o) / d
		if t1 > t2 do t1, t2 = t2, t1
		if t1 > t_enter {
			t_enter = t1
			enter_axis = i
			enter_sign = -1 if d > 0 else 1
		}
		if t2 < t_leave {
			t_leave = t2
			exit_axis = i
			exit_sign = 1 if d > 0 else -1
		}
		if t_enter > t_leave do return {}, false
	}
	t := t_enter
	axis, sign := enter_axis, enter_sign
	if t < t_min {
		t = t_leave
		axis, sign = exit_axis, exit_sign
	}
	if t < t_min do return {}, false
	n_local: Vec3
	n_local[axis] = sign
	n := normalize_or(mul4(sh.rot, div3(n_local, sh.scale)), {0, 1, 0})
	lr2 := to_local(sh, r)
	return Hit{t = t, point = maths.ray_at(r, t), normal = n, color = sh.color, emission = sh.emission, local = lr2.origin + lr2.dir * t, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

span_cylinder :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	rr := sh.params.x * sh.params.x
	half := sh.params.y * 0.5

	a := lr.dir.x * lr.dir.x + lr.dir.z * lr.dir.z
	b := 2 * (lr.origin.x * lr.dir.x + lr.origin.z * lr.dir.z)
	c := lr.origin.x * lr.origin.x + lr.origin.z * lr.origin.z - rr
	side0, side1 := f32(-1e30), f32(1e30)
	if a < 1e-12 {
		if c > 0 do return {}
	} else {
		disc := b * b - 4 * a * c
		if disc < 0 do return {}
		sq := math.sqrt(disc)
		side0 = (-b - sq) / (2 * a)
		side1 = (-b + sq) / (2 * a)
	}

	cap0, cap1 := f32(-1e30), f32(1e30)
	if abs(lr.dir.y) < 1e-12 {
		if abs(lr.origin.y) > half do return {}
	} else {
		cap0 = (-half - lr.origin.y) / lr.dir.y
		cap1 = (half - lr.origin.y) / lr.dir.y
		if cap0 > cap1 {
			cap0, cap1 = cap1, cap0
		}
	}

	t0 := max(side0, cap0)
	t1 := min(side1, cap1)
	if t0 > t1 || t1 < 0 do return {}

	on_cap0 := abs(t0 - cap0) < 1e-4
	on_cap1 := abs(t1 - cap1) < 1e-4
	n0, n1: Vec3
	if on_cap0 {
		n0 = normalize_or(mul4(sh.rot, div3(Vec3{0, -1 if lr.dir.y > 0 else 1, 0}, sh.scale)), {0, 1, 0})
	} else {
		p := lr.origin + lr.dir * t0
		n0 = normalize_or(mul4(sh.rot, div3(normalize_or({p.x, 0, p.z}, {1, 0, 0}) / sh.params.x, sh.scale)), {1, 0, 0})
	}
	if on_cap1 {
		n1 = normalize_or(mul4(sh.rot, div3(Vec3{0, 1 if lr.dir.y > 0 else -1, 0}, sh.scale)), {0, 1, 0})
	} else {
		p := lr.origin + lr.dir * t1
		n1 = normalize_or(mul4(sh.rot, div3(normalize_or({p.x, 0, p.z}, {1, 0, 0}) / sh.params.x, sh.scale)), {1, 0, 0})
	}
	return Span{t0 = t0, t1 = t1, n0 = n0, n1 = n1, ok = true}
}

@(private)
hit_cylinder :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	sp := span_cylinder(sh, r)
	if !sp.ok do return {}, false
	if sp.t0 >= t_min {
		return Hit{t = sp.t0, point = maths.ray_at(r, sp.t0), normal = sp.n0, color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * sp.t0, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
	}
	if sp.t1 >= t_min {
		return Hit{t = sp.t1, point = maths.ray_at(r, sp.t1), normal = sp.n1, color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * sp.t1, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
	}
	return {}, false
}

@(private)
cubic_largest_real :: proc(a, b, c, d: f64) -> f64 {
	if abs(a) < 1e-18 {
		if abs(b) < 1e-18 do return 0
		disc := c * c - 4 * b * d
		if disc < 0 do return -c / (2 * b)
		sq := math.sqrt(disc)
		return max((-c - sq) / (2 * b), (-c + sq) / (2 * b))
	}
	p := b / a
	q := c / a
	r := d / a
	A := q - p * p / 3
	B := 2 * p * p * p / 27 - p * q / 3 + r
	shift := -p / 3
	if abs(A) < 1e-18 do return math.cbrt(-B) + shift
	disc := B * B / 4 + A * A * A / 27
	if disc > 0 {
		sq := math.sqrt(disc)
		return math.cbrt(-B / 2 + sq) + math.cbrt(-B / 2 - sq) + shift
	}
	m := 2 * math.sqrt(-A / 3)
	theta := math.acos(clamp(3 * B / (A * m), -1, 1)) / 3
	best := f64(-1e300)
	for k in 0 ..< 3 {
		y := m * math.cos(theta - 2 * math.PI * f64(k) / 3) + shift
		if y > best do best = y
	}
	return best
}

// Ferrari's closed form in f64. Double roots (torus grazing rays) fall out of the
// quadratics' zero discriminants instead of needing a sign change.
quartic_roots :: proc(a, b, c, d, e: f64, out: ^[4]f32) -> int {
	if abs(a) < 1e-18 do return 0
	A := b / a
	B := c / a
	C := d / a
	D := e / a
	p := B - 3 * A * A / 8
	q := C - A * B / 2 + A * A * A / 8
	r := D - A * C / 4 + A * A * B / 16 - 3 * A * A * A * A / 256
	shift := -A / 4

	roots: [4]f64
	n := 0
	add :: proc(roots: ^[4]f64, n: ^int, x: f64) {
		if n^ < 4 {
			roots^[n^] = x
			n^ += 1
		}
	}
	add_quad :: proc(roots: ^[4]f64, n: ^int, b1, c1: f64) {
		disc := b1 * b1 - 4 * c1
		if disc < -1e-9 * (1 + abs(b1) + abs(c1)) do return
		sq := math.sqrt(max(disc, 0))
		add(roots, n, (-b1 - sq) / 2)
		add(roots, n, (-b1 + sq) / 2)
	}
	if abs(q) < 1e-12 {
		disc := p * p - 4 * r
		if disc < 0 do return 0
		sq := math.sqrt(disc)
		y0 := (-p - sq) / 2
		y1 := (-p + sq) / 2
		if y0 >= 0 {
			s := math.sqrt(y0)
			add(&roots, &n, -s)
			add(&roots, &n, s)
		}
		if y1 >= 0 && abs(y1 - y0) > 1e-12 {
			s := math.sqrt(y1)
			add(&roots, &n, -s)
			add(&roots, &n, s)
		}
	} else {
		y := cubic_largest_real(1, -p, -4 * r, 4 * p * r - q * q)
		R2 := y - p
		if R2 < 0 do return 0
		R := math.sqrt(R2)
		if R < 1e-12 do return 0
		add_quad(&roots, &n, R, y / 2 - q / (2 * R))
		add_quad(&roots, &n, -R, y / 2 + q / (2 * R))
	}
	for i in 0 ..< n do roots[i] += shift
	for i in 0 ..< n {
		t := roots[i]
		// The seed is only approximate; Newton removes its cancellation error.
		for _ in 0 ..< 2 {
			f := (((t + A) * t + B) * t + C) * t + D
			fp := ((4 * t + 3 * A) * t + 2 * B) * t + C
			if abs(fp) < 1e-12 do break
			dt := f / fp
			t -= dt
			if abs(dt) < 1e-12 do break
		}
		roots[i] = t
	}
	// sort
	for i in 1 ..< n {
		j := i
		for j > 0 && roots[j - 1] > roots[j] {
			roots[j - 1], roots[j] = roots[j], roots[j - 1]
			j -= 1
		}
	}
	// dedupe to f32 precision
	m := 0
	for i in 0 ..< n {
		if m == 0 || abs(roots[i] - roots[m - 1]) > 1e-6 * (1 + abs(roots[i])) {
			roots[m] = roots[i]
			m += 1
		}
	}
	for i in 0 ..< m do out^[i] = f32(roots[i])
	return m
}

@(private)
torus_normal :: proc(sh: Flat_Shape, p: Vec3) -> Vec3 {
	s := dot(p, p) + sh.params.x * sh.params.x - sh.params.y * sh.params.y
	g := p * (4 * s) - Vec3{8 * sh.params.x * sh.params.x * p.x, 0, 8 * sh.params.x * sh.params.x * p.z}
	return normalize_or(mul4(sh.rot, div3(g, sh.scale)), {0, 1, 0})
}

span_torus :: proc(sh: Flat_Shape, r: Ray) -> Torus_Span {
	lr := to_local(sh, r)
	R := f64(sh.params.x)
	r2 := f64(sh.params.y) * f64(sh.params.y)
	K := R * R - r2
	ox, oy, oz := f64(lr.origin.x), f64(lr.origin.y), f64(lr.origin.z)
	dx, dy, dz := f64(lr.dir.x), f64(lr.dir.y), f64(lr.dir.z)
	G := dx * dx + dy * dy + dz * dz
	H := 2 * (ox * dx + oy * dy + oz * dz)
	O := ox * ox + oy * oy + oz * oz
	dxz := dx * dx + dz * dz
	oxz := ox * dx + oz * dz
	pxz := ox * ox + oz * oz

	a := G * G
	b := 2 * G * H
	c := H * H + 2 * G * (O + K) - 4 * R * R * dxz
	d := 2 * H * (O + K) - 8 * R * R * oxz
	e := (O + K) * (O + K) - 4 * R * R * pxz

	roots: [4]f32
	n := quartic_roots(a, b, c, d, e, &roots)
	if n == 0 do return {}

	// Pair the roots; the tube is inside where F < 0.
	pieces: [2]Span
	count := 0
	for i := 0; i + 1 < n; i += 2 {
		t0 := roots[i]
		t1 := roots[i + 1]
		mid := f64((t0 + t1) / 2)
		g := G * mid * mid + H * mid + O
		mx := ox + dx * mid
		mz := oz + dz * mid
		fm := (g + K) * (g + K) - 4 * R * R * (mx * mx + mz * mz)
		if fm > 0 do continue
		if t1 < 0 do continue
		p0 := lr.origin + lr.dir * t0
		p1 := lr.origin + lr.dir * t1
		pieces[count] = Span{t0 = t0, t1 = t1, n0 = torus_normal(sh, p0), n1 = torus_normal(sh, p1), ok = true}
		count += 1
		if count == 2 do break
	}
	// A tangent ray leaves double roots with F > 0 between them: keep each as a
	// zero-width touch, so grazing rays still shade.
	if count == 0 {
		for i in 0 ..< min(n, 2) {
			p := lr.origin + lr.dir * roots[i]
			nrm := torus_normal(sh, p)
			pieces[count] = Span{t0 = roots[i], t1 = roots[i], n0 = nrm, n1 = nrm, ok = true}
			count += 1
		}
	}
	if count == 0 do return {}
	return Torus_Span{a = pieces[0], b = pieces[1], two = count == 2}
}

@(private)
hit_torus :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	tsp := span_torus(sh, r)
	if !tsp.a.ok do return {}, false
	best := f32(1e30)
	norm: Vec3
	if tsp.a.t0 >= t_min {
		best = tsp.a.t0
		norm = tsp.a.n0
	} else if tsp.a.t1 >= t_min {
		best = tsp.a.t1
		norm = tsp.a.n1
	}
	if tsp.two {
		if tsp.b.t0 >= t_min && tsp.b.t0 < best {
			best = tsp.b.t0
			norm = tsp.b.n0
		} else if tsp.b.t0 < t_min && tsp.b.t1 >= t_min && tsp.b.t1 < best {
			best = tsp.b.t1
			norm = tsp.b.n1
		}
	}
	if best >= 1e29 do return {}, false
	return Hit{t = best, point = maths.ray_at(r, best), normal = norm, color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * best, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

@(private)
hit_flat :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	if sh.kind == .Sphere do return hit_sphere(sh, r, t_min)
	if sh.kind == .Plane do return hit_plane(sh, r, t_min)
	if sh.kind == .Box do return hit_box(sh, r, t_min)
	return hit_other(sh, r, t_min)
}

@(private)
hit_other :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	if sh.kind == .Cylinder do return hit_cylinder(sh, r, t_min)
	if sh.kind == .Cone do return hit_cone(sh, r, t_min)
	if sh.kind == .Mesh do return hit_mesh(sh, r, t_min)
	if sh.kind == .Torus do return hit_torus(sh, r, t_min)
	if sh.kind == .Heightfield do return hit_heightfield(sh, r, t_min)
	return {}, false
}
