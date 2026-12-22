// SPDX-License-Identifier: GPL-2.0-or-later
// Ray/heightfield: a 2D DDA over the grid cells, two triangles per cell, smooth normals.
package trace

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

HF_BLOCK :: 8

@(private)
hf_height :: proc(hf: Heightfield_Flat, ix, iz: int) -> f32 {
	x := clamp(ix, 0, hf.res[0] - 1)
	z := clamp(iz, 0, hf.res[1] - 1)
	return hf.samples[z * hf.res[0] + x] * hf.size.y
}

@(private)
hf_slope :: proc(hf: Heightfield_Flat, ix, iz: int, dx, dz: f32) -> (f32, f32) {
	gx, gz: f32
	if ix <= 0 {
		gx = (hf_height(hf, 1, iz) - hf_height(hf, 0, iz)) / dx
	} else if ix >= hf.res[0] - 1 {
		gx = (hf_height(hf, hf.res[0] - 1, iz) - hf_height(hf, hf.res[0] - 2, iz)) / dx
	} else {
		gx = (hf_height(hf, ix + 1, iz) - hf_height(hf, ix - 1, iz)) / (2 * dx)
	}
	if iz <= 0 {
		gz = (hf_height(hf, ix, 1) - hf_height(hf, ix, 0)) / dz
	} else if iz >= hf.res[1] - 1 {
		gz = (hf_height(hf, ix, hf.res[1] - 1) - hf_height(hf, ix, hf.res[1] - 2)) / dz
	} else {
		gz = (hf_height(hf, ix, iz + 1) - hf_height(hf, ix, iz - 1)) / (2 * dz)
	}
	return gx, gz
}

@(private)
hf_local_normal :: proc(hf: Heightfield_Flat, ix, iz: int, dx, dz: f32) -> Vec3 {
	gx, gz := hf_slope(hf, ix, iz, dx, dz)
	return Vec3{-gx, 1, -gz}
}

@(private)
tri_hit :: proc(o, d, a, b, c: Vec3) -> (t, u, v: f32, ok: bool) {
	e1 := b - a
	e2 := c - a
	h := maths.cross(d, e2)
	det := dot(e1, h)
	if abs(det) < 1e-9 do return
	f := 1 / det
	s := o - a
	u = f * dot(s, h)
	if u < -1e-4 || u > 1 + 1e-4 do return
	q := maths.cross(s, e1)
	v = f * dot(d, q)
	if v < -1e-4 || u + v > 1 + 1e-4 do return
	t = f * dot(e2, q)
	return t, u, v, t > 1e-4
}

@(private)
heightfield_bounds :: proc(sh: Flat_Shape) -> AABB {
	h := sh.params * 0.5
	lo := Vec3{1e30, 1e30, 1e30}
	hi := Vec3{-1e30, -1e30, -1e30}
	xs := [2]f32{-1, 1}
	ys := [2]f32{0, 2}   // in halves: a terrain stands on its base, its full height above it
	for sx in xs {
		for sy in ys {
			for sz in xs {
				p := mul4(sh.rot, Vec3{h.x * sx, h.y * sy, h.z * sz} * sh.scale) + sh.center
				lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
				hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
			}
		}
	}
	return AABB{lo, hi}
}

@(private)
hit_heightfield :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	hf := sh.hf
	resx, resz := hf.res[0], hf.res[1]
	if resx < 2 || resz < 2 || len(hf.samples) < resx * resz do return {}, false
	lr := to_local(sh, r)
	half_x := hf.size.x * 0.5
	half_z := hf.size.z * 0.5

	box_lo := Vec3{-half_x, 0, -half_z}
	box_hi := Vec3{half_x, hf.size.y, half_z}
	t0, t1 := f32(1e-4), f32(1e30)
	for i in 0 ..< 3 {
		o := lr.origin[i]
		d := lr.dir[i]
		lo := box_lo[i]
		hi := box_hi[i]
		if abs(d) < 1e-12 {
			if o < lo || o > hi do return {}, false
			continue
		}
		ta := (lo - o) / d
		tb := (hi - o) / d
		if ta > tb do ta, tb = tb, ta
		t0 = max(t0, ta)
		t1 = min(t1, tb)
		if t0 > t1 do return {}, false
	}
	if t1 < t_min do return {}, false
	start := max(t0, t_min)
	p := lr.origin + lr.dir * start

	dx := hf.size.x / f32(resx - 1)
	dz := hf.size.z / f32(resz - 1)
	nx, nz := resx - 1, resz - 1
	ix := clamp(int(math.floor((p.x + half_x) / dx)), 0, nx - 1)
	iz := clamp(int(math.floor((p.z + half_z) / dz)), 0, nz - 1)

	step_x := 1 if lr.dir.x >= 0 else -1
	step_z := 1 if lr.dir.z >= 0 else -1
	t_delta_x := abs(dx / lr.dir.x) if abs(lr.dir.x) > 1e-12 else f32(1e30)
	t_delta_z := abs(dz / lr.dir.z) if abs(lr.dir.z) > 1e-12 else f32(1e30)
	bx := -half_x + f32(ix + (1 if step_x > 0 else 0)) * dx
	bz := -half_z + f32(iz + (1 if step_z > 0 else 0)) * dz
	t_max_x := (bx - p.x) / lr.dir.x + start if abs(lr.dir.x) > 1e-12 else f32(1e30)
	t_max_z := (bz - p.z) / lr.dir.z + start if abs(lr.dir.z) > 1e-12 else f32(1e30)
	t_cur := start
	last_bx, last_bz := -1, -1
	last64x, last64z := -1, -1

	for ix >= 0 && ix < nx && iz >= 0 && iz < nz {
		if len(hf.block64_max) > 0 {
			bx := ix / 64
			bz := iz / 64
			if (bx != last64x || bz != last64z) && bx >= 0 && bx < hf.block64_res[0] && bz >= 0 && bz < hf.block64_res[1] {
				last64x, last64z = bx, bz
				bm := hf.block64_max[bz * hf.block64_res[0] + bx]
				bxw := -half_x + f32((bx + 1) * 64) * dx if step_x > 0 else -half_x + f32(bx * 64) * dx
				bzw := -half_z + f32((bz + 1) * 64) * dz if step_z > 0 else -half_z + f32(bz * 64) * dz
				px := lr.origin.x + lr.dir.x * t_cur
				pz := lr.origin.z + lr.dir.z * t_cur
				tx := (bxw - px) / lr.dir.x + t_cur if abs(lr.dir.x) > 1e-12 else f32(1e30)
				tz := (bzw - pz) / lr.dir.z + t_cur if abs(lr.dir.z) > 1e-12 else f32(1e30)
				t_exit := min(tx, tz)
				y0 := lr.origin.y + lr.dir.y * t_cur
				y1 := lr.origin.y + lr.dir.y * min(t_exit, t1)
				if min(y0, y1) > bm + 1e-3 && t_exit > t_cur {
					t_cur = min(t_exit + 1e-4, t1)
					if t_cur >= t1 do break
					p = lr.origin + lr.dir * t_cur
					ix = clamp(int(math.floor((p.x + half_x) / dx)), 0, nx - 1)
					iz = clamp(int(math.floor((p.z + half_z) / dz)), 0, nz - 1)
					bxw = -half_x + f32(ix + (1 if step_x > 0 else 0)) * dx
					bzw = -half_z + f32(iz + (1 if step_z > 0 else 0)) * dz
					t_max_x = (bxw - p.x) / lr.dir.x + t_cur if abs(lr.dir.x) > 1e-12 else f32(1e30)
					t_max_z = (bzw - p.z) / lr.dir.z + t_cur if abs(lr.dir.z) > 1e-12 else f32(1e30)
					continue
				}
			}
		}
		if len(hf.block_max) > 0 {
			bx := ix / HF_BLOCK
			bz := iz / HF_BLOCK
			if (bx != last_bx || bz != last_bz) && bx >= 0 && bx < hf.block_res[0] && bz >= 0 && bz < hf.block_res[1] {
				last_bx, last_bz = bx, bz
				bm := hf.block_max[bz * hf.block_res[0] + bx]
				bxw := -half_x + f32((bx + 1) * HF_BLOCK) * dx if step_x > 0 else -half_x + f32(bx * HF_BLOCK) * dx
				bzw := -half_z + f32((bz + 1) * HF_BLOCK) * dz if step_z > 0 else -half_z + f32(bz * HF_BLOCK) * dz
				px := lr.origin.x + lr.dir.x * t_cur
				pz := lr.origin.z + lr.dir.z * t_cur
				tx := (bxw - px) / lr.dir.x + t_cur if abs(lr.dir.x) > 1e-12 else f32(1e30)
				tz := (bzw - pz) / lr.dir.z + t_cur if abs(lr.dir.z) > 1e-12 else f32(1e30)
				t_exit := min(tx, tz)
				y0 := lr.origin.y + lr.dir.y * t_cur
				y1 := lr.origin.y + lr.dir.y * min(t_exit, t1)
				if min(y0, y1) > bm + 1e-3 && t_exit > t_cur {
					t_cur = min(t_exit + 1e-4, t1)
					if t_cur >= t1 do break
					p = lr.origin + lr.dir * t_cur
					ix = clamp(int(math.floor((p.x + half_x) / dx)), 0, nx - 1)
					iz = clamp(int(math.floor((p.z + half_z) / dz)), 0, nz - 1)
					bxw = -half_x + f32(ix + (1 if step_x > 0 else 0)) * dx
					bzw = -half_z + f32(iz + (1 if step_z > 0 else 0)) * dz
					t_max_x = (bxw - p.x) / lr.dir.x + t_cur if abs(lr.dir.x) > 1e-12 else f32(1e30)
					t_max_z = (bzw - p.z) / lr.dir.z + t_cur if abs(lr.dir.z) > 1e-12 else f32(1e30)
					continue
				}
			}
		}
		x0 := -half_x + f32(ix) * dx
		x1 := x0 + dx
		z0 := -half_z + f32(iz) * dz
		z1 := z0 + dz
		h00 := hf_height(hf, ix, iz)
		h10 := hf_height(hf, ix + 1, iz)
		h01 := hf_height(hf, ix, iz + 1)
		h11 := hf_height(hf, ix + 1, iz + 1)
		p00 := Vec3{x0, h00, z0}
		p10 := Vec3{x1, h10, z0}
		p11 := Vec3{x1, h11, z1}
		p01 := Vec3{x0, h01, z1}

		ht, ok := f32(0), false
		tri, u, v: f32
		u, v = 0, 0
		if a, ua, va, oka := tri_hit(lr.origin, lr.dir, p00, p10, p11); oka {
			ht, tri, u, v, ok = a, 0, ua, va, true
		}
		if a, ua, va, oka := tri_hit(lr.origin, lr.dir, p00, p11, p01); oka && (!ok || a < ht) {
			ht, tri, u, v, ok = a, 1, ua, va, true
		}
		if ok && ht >= t_min {
			n00 := hf_local_normal(hf, ix, iz, dx, dz)
			n10 := hf_local_normal(hf, ix + 1, iz, dx, dz)
			n11 := hf_local_normal(hf, ix + 1, iz + 1, dx, dz)
			n01 := hf_local_normal(hf, ix, iz + 1, dx, dz)
			nl: Vec3
			if tri == 0 {
				nl = n00 * (1 - u - v) + n10 * u + n11 * v
			} else {
				nl = n00 * (1 - u - v) + n11 * u + n01 * v
			}
			nw := normalize_or(mul4(sh.rot, div3(nl, sh.scale)), {0, 1, 0})
			var: Vec3
			if tri == 0 {
				var = maths.normalize(maths.cross(p10 - p00, p11 - p00))
			} else {
				var = maths.normalize(maths.cross(p11 - p00, p01 - p00))
			}
			if dot(var, nl) < 0 do var = -var
			face_n := normalize_or(mul4(sh.rot, div3(var, sh.scale)), nw)
			return Hit{t = ht, point = maths.ray_at(r, ht), normal = nw, shadow_normal = face_n,
				shadow_eps = max(surface_offset(maths.ray_at(r, ht)), 0.02 * max(dx, dz)), color = sh.color,
				emission = sh.emission, local = lr.origin + lr.dir * ht, pattern = sh.pattern,
				roughness = sh.roughness, metal = sh.metal, ior = sh.ior,
				transmission = sh.transmission}, true
		}
		if t_max_x < t_max_z {
			t_cur = t_max_x
			ix += step_x
			t_max_x += t_delta_x
		} else {
			t_cur = t_max_z
			iz += step_z
			t_max_z += t_delta_z
		}
		if t_cur > t1 do break   // the cell just entered can still hold the hit (flat ground is hit as the ray leaves the box)
	}
	return {}, false
}


@(private)
own_heightfields :: proc(fs: ^Flat_Scene, cache: ^[dynamic]Height_Cache) {
	for &sh in fs.shapes do own_heightfield(&sh, cache)
	for &sh in fs.planes do own_heightfield(&sh, cache)
	for &n in fs.nodes do own_heightfield(&n.shape, cache)
}

@(private)
own_heightfield :: proc(sh: ^Flat_Shape, cache: ^[dynamic]Height_Cache) {
	if sh.kind != .Heightfield do return
	if sh.hf.samples == nil do return
	if len(sh.hf.samples) < sh.hf.res[0] * sh.hf.res[1] do return
	cp := make([]f32, len(sh.hf.samples))
	copy(cp, sh.hf.samples)
	src := sh.hf.samples
	sh.hf.samples = cp
	hash := hash_samples(src)
	if cache != nil {
		for &c, index in cache^ {
			if c.samples == rawptr(&src[0]) && c.len == len(src) && c.hash == hash {
				sh.hf.block_max = c.block_max
				sh.hf.block_res = c.block_res
				sh.hf.block64_max = c.block64_max
				sh.hf.block64_res = c.block64_res
				cache^[index].refs += 1
				return
			}
		}
	}
	build_heightfield_blocks(&sh.hf)
	if cache != nil {
		prune_height_cache(cache)
		append(cache, Height_Cache{samples = rawptr(&src[0]), len = len(src), hash = hash, block_max = sh.hf.block_max, block_res = sh.hf.block_res, block64_max = sh.hf.block64_max, block64_res = sh.hf.block64_res, refs = 1})
	}
}

@(private)
free_heightfields :: proc(fs: ^Flat_Scene, cache: ^[dynamic]Height_Cache) {
	for &sh in fs.shapes {
		if sh.kind == .Heightfield {
			delete(sh.hf.samples)
			release_height_cache(cache, sh.hf.block_max)
		}
	}
	for &sh in fs.planes {
		if sh.kind == .Heightfield {
			delete(sh.hf.samples)
			release_height_cache(cache, sh.hf.block_max)
		}
	}
	for &n in fs.nodes {
		if n.op == .Leaf && n.shape.kind == .Heightfield {
			delete(n.shape.hf.samples)
			release_height_cache(cache, n.shape.hf.block_max)
		}
	}
}

@(private)
hash_samples :: proc(samples: []f32) -> u64 {
	h := u64(1469598103934665603)
	for v in samples {
		h = (h ~ u64(transmute(u32)v)) * 1099511628211
	}
	return h
}

@(private)
release_height_cache :: proc(cache: ^[dynamic]Height_Cache, block_max: []f32) {
	if cache == nil || len(block_max) == 0 do return
	for &c in cache^ {
		if rawptr(&c.block_max[0]) == rawptr(&block_max[0]) {
			c.refs -= 1
			return
		}
	}
}

@(private)
prune_height_cache :: proc(cache: ^[dynamic]Height_Cache) {
	for i := len(cache^) - 1; i >= 0; i -= 1 {
		if cache^[i].refs <= 0 {
			delete(cache^[i].block_max)
			delete(cache^[i].block64_max)
			unordered_remove(&cache^, i)
		}
	}
}

@(private)
free_height_cache :: proc(cache: ^[dynamic]Height_Cache) {
	for c in cache^ {
		delete(c.block_max)
		delete(c.block64_max)
	}
	delete(cache^)
	cache^ = nil
}

@(private)
build_heightfield_blocks :: proc(hf: ^Heightfield_Flat) {
	nx := max(1, (hf.res[0] - 1 + HF_BLOCK - 1) / HF_BLOCK)
	nz := max(1, (hf.res[1] - 1 + HF_BLOCK - 1) / HF_BLOCK)
	hf.block_res = {nx, nz}
	hf.block_max = make([]f32, nx * nz)
	for bz in 0 ..< nz {
		for bx in 0 ..< nx {
			m := f32(0)
			for z in bz * HF_BLOCK ..< min((bz + 1) * HF_BLOCK, hf.res[1] - 1) + 1 {
				for x in bx * HF_BLOCK ..< min((bx + 1) * HF_BLOCK, hf.res[0] - 1) + 1 {
					m = max(m, hf.samples[z * hf.res[0] + x] * hf.size.y)
				}
			}
			hf.block_max[bz * nx + bx] = m
		}
	}
	n64x := max(1, (nx + 7) / 8)
	n64z := max(1, (nz + 7) / 8)
	hf.block64_res = {n64x, n64z}
	hf.block64_max = make([]f32, n64x * n64z)
	for bz in 0 ..< n64z {
		for bx in 0 ..< n64x {
			m := f32(0)
			for z in bz * 8 ..< min((bz + 1) * 8, nz) {
				for x in bx * 8 ..< min((bx + 1) * 8, nx) {
					m = max(m, hf.block_max[z * nx + x])
				}
			}
			hf.block64_max[bz * n64x + bx] = m
		}
	}
}

@(private)
free_heightfield_blocks :: proc(hf: ^Heightfield_Flat) {
	delete(hf.block_max)
	delete(hf.block64_max)
	hf.block_max = nil
	hf.block64_max = nil
}
