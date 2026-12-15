// SPDX-License-Identifier: GPL-2.0-or-later
// Terrain ray picking and screen-space sculpt brush sampling for heightfield nodes.
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

@(private)
terrain_sculpt_heightfield :: proc(node: ^scene.Node) -> (hf: scene.Heightfield, ok: bool) {
	if node == nil || node.hidden do return {}, false
	hf, ok = scene.as_heightfield(node^)
	if !ok do return {}, false
	resx, resz := hf.res[0], hf.res[1]
	if resx < 2 || resz < 2 do return {}, false
	if !(hf.size.x > 0) || !(hf.size.z > 0) do return {}, false
	if len(hf.samples) < resx * resz do return {}, false
	return hf, true
}

@(private)
terrain_sculpt_tri_hit :: proc(o, d, a, b, c: maths.Vec3) -> (t: f32, ok: bool) {
	e1 := b - a
	e2 := c - a
	h := maths.cross(d, e2)
	det := maths.dot(e1, h)
	if abs(det) < 1e-15 do return 0, false
	inv := 1 / det
	s := o - a
	u := inv * maths.dot(s, h)
	if u < -1e-5 || u > 1 + 1e-5 do return 0, false
	q := maths.cross(s, e1)
	v := inv * maths.dot(d, q)
	if v < -1e-5 || u + v > 1 + 1e-5 do return 0, false
	t = inv * maths.dot(e2, q)
	if !(t > 1e-4) do return 0, false
	return t, true
}

// Cast the camera ray through a pixel centre into a heightfield node and intersect its surface.
// Returns the hit in mesh-local space and the normalised height at that point.
terrain_pick :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int) -> (local: maths.Vec3, height01: f32, ok: bool) {
	if s == nil || !mesh_pick_pixel_ok(px, py, w, h) do return {}, 0, false
	hf, hf_ok := terrain_sculpt_heightfield(node)
	if !hf_ok do return {}, 0, false

	xform := scene.node_world_xform(s, node)
	scale := xform.scale
	if math.abs(scale.x) <= 1e-12 || math.abs(scale.y) <= 1e-12 || math.abs(scale.z) <= 1e-12 {
		return {}, 0, false
	}

	aspect := f32(w) / f32(h)
	ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), aspect)
	inv_q := quaternion(w = xform.rotation.w, x = -xform.rotation.x, y = -xform.rotation.y, z = -xform.rotation.z)
	o := linalg.quaternion_mul_vector3(inv_q, ray.origin - xform.position) / scale
	d := linalg.quaternion_mul_vector3(inv_q, ray.dir) / scale

	hx := hf.size.x * 0.5
	hz := hf.size.z * 0.5
	y_lo := min(f32(0), hf.size.y)
	y_hi := max(f32(0), hf.size.y)
	box_lo := [3]f32{-hx, y_lo, -hz}
	box_hi := [3]f32{ hx, y_hi,  hz}
	t_enter := f32(0)
	t_exit := f32(1e30)
	for axis in 0 ..< 3 {
		oo := o[axis]
		dd := d[axis]
		if math.abs(dd) < 1e-12 {
			if oo < box_lo[axis] || oo > box_hi[axis] do return {}, 0, false
			continue
		}
		ta := (box_lo[axis] - oo) / dd
		tb := (box_hi[axis] - oo) / dd
		if ta > tb do ta, tb = tb, ta
		t_enter = max(t_enter, ta)
		t_exit = min(t_exit, tb)
		if t_enter > t_exit do return {}, 0, false
	}
	start := max(t_enter, f32(1e-4))
	if start > t_exit do return {}, 0, false

	resx, resz := hf.res[0], hf.res[1]
	nx, nz := resx - 1, resz - 1
	dx := hf.size.x / f32(nx)
	dz := hf.size.z / f32(nz)
	p := o + d * start
	ix := clamp(int(math.floor((p.x + hx) / dx)), 0, nx - 1)
	iz := clamp(int(math.floor((p.z + hz) / dz)), 0, nz - 1)

	step_x := 1 if d.x >= 0 else -1
	step_z := 1 if d.z >= 0 else -1
	t_delta_x := math.abs(dx / d.x) if math.abs(d.x) > 1e-12 else f32(1e30)
	t_delta_z := math.abs(dz / d.z) if math.abs(d.z) > 1e-12 else f32(1e30)
	bx := -hx + f32(ix + (1 if step_x > 0 else 0)) * dx
	bz := -hz + f32(iz + (1 if step_z > 0 else 0)) * dz
	t_max_x := (bx - p.x) / d.x + start if math.abs(d.x) > 1e-12 else f32(1e30)
	t_max_z := (bz - p.z) / d.z + start if math.abs(d.z) > 1e-12 else f32(1e30)
	t_cur := start

	for ix >= 0 && ix < nx && iz >= 0 && iz < nz {
		x0 := -hx + f32(ix) * dx
		x1 := x0 + dx
		z0 := -hz + f32(iz) * dz
		z1 := z0 + dz
		h00 := hf.samples[iz * resx + ix] * hf.size.y
		h10 := hf.samples[iz * resx + ix + 1] * hf.size.y
		h01 := hf.samples[(iz + 1) * resx + ix] * hf.size.y
		h11 := hf.samples[(iz + 1) * resx + ix + 1] * hf.size.y
		p00 := maths.Vec3{x0, h00, z0}
		p10 := maths.Vec3{x1, h10, z0}
		p11 := maths.Vec3{x1, h11, z1}
		p01 := maths.Vec3{x0, h01, z1}

		best_t := f32(1e30)
		found := false
		if t, hit := terrain_sculpt_tri_hit(o, d, p00, p10, p11); hit {
			best_t = t
			found = true
		}
		if t, hit := terrain_sculpt_tri_hit(o, d, p00, p11, p01); hit && (!found || t < best_t) {
			best_t = t
			found = true
		}
		if found && best_t + 1e-4 >= t_cur {
			local = o + d * best_t
			if math.abs(hf.size.y) > 1e-12 {
				height01 = clamp(local.y / hf.size.y, 0, 1)
			}
			return local, height01, true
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
		if min(t_max_x, t_max_z) > t_exit + 1e-4 do break
	}
	return {}, 0, false
}

@(private)
terrain_sculpt_height_at :: proc(hf: scene.Heightfield, lx, lz: f32) -> f32 {
	resx, resz := hf.res[0], hf.res[1]
	u := clamp((lx / hf.size.x + 0.5) * f32(resx - 1), 0, f32(resx - 1))
	v := clamp((lz / hf.size.z + 0.5) * f32(resz - 1), 0, f32(resz - 1))
	x0 := clamp(int(math.floor(u)), 0, resx - 2)
	z0 := clamp(int(math.floor(v)), 0, resz - 2)
	tx := u - f32(x0)
	tz := v - f32(z0)
	h00 := hf.samples[z0 * resx + x0] * hf.size.y
	h10 := hf.samples[z0 * resx + x0 + 1] * hf.size.y
	h01 := hf.samples[(z0 + 1) * resx + x0] * hf.size.y
	h11 := hf.samples[(z0 + 1) * resx + x0 + 1] * hf.size.y
	a := h00 + (h10 - h00) * tx
	b := h01 + (h11 - h01) * tx
	return a + (b - a) * tz
}

@(private)
terrain_sculpt_world_normal :: proc(hf: scene.Heightfield, xform: scene.Transform, local: maths.Vec3) -> maths.Vec3 {
	cell_x := hf.size.x / f32(max(hf.res[0] - 1, 1))
	cell_z := hf.size.z / f32(max(hf.res[1] - 1, 1))
	eps := max(cell_x, cell_z) * 0.5
	if eps <= 1e-12 do eps = 1e-4
	hx0 := terrain_sculpt_height_at(hf, local.x - eps, local.z)
	hx1 := terrain_sculpt_height_at(hf, local.x + eps, local.z)
	hz0 := terrain_sculpt_height_at(hf, local.x, local.z - eps)
	hz1 := terrain_sculpt_height_at(hf, local.x, local.z + eps)
	gx := (hx1 - hx0) / (2 * eps)
	gz := (hz1 - hz0) / (2 * eps)
	ln := maths.normalize(maths.Vec3{-gx, 1, -gz})
	inv_scale := maths.Vec3{
		1 / (xform.scale.x if math.abs(xform.scale.x) > 1e-9 else 1),
		1 / (xform.scale.y if math.abs(xform.scale.y) > 1e-9 else 1),
		1 / (xform.scale.z if math.abs(xform.scale.z) > 1e-9 else 1),
	}
	wn := linalg.quaternion_mul_vector3(xform.rotation, ln * inv_scale)
	if maths.length(wn) <= 1e-12 do return {0, 1, 0}
	return maths.normalize(wn)
}

// Collect heightfield sample vertices whose projected points lie in the screen-space brush disc.
// The caller clears `out`; existing entries are kept and new hits are appended.
terrain_brush_hits :: proc(
	s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int,
	size_px, softness: f32, out: ^[dynamic]scene.Terrain_Hit,
) -> bool {
	if s == nil || node == nil || out == nil || w <= 0 || h <= 0 do return false
	radius_px := size_px * 0.5
	if !(radius_px > 0) do return false
	local_hit, _, picked := terrain_pick(s, node, px, py, w, h)
	if !picked do return false
	hf, hf_ok := terrain_sculpt_heightfield(node)
	if !hf_ok do return false

	xform := scene.node_world_xform(s, node)
	hit_world := linalg.quaternion_mul_vector3(xform.rotation, local_hit * xform.scale) + xform.position
	vp := viewport_matrix(s, f32(w) / f32(h))
	_, view_depth, projected := project(vp, hit_world, w, h)
	if !projected || !(view_depth > 0) do return false

	tan_half := math.tan(s.camera.fov_y * 0.5)
	angular := radius_px * 2 * tan_half / f32(h)
	world_radius := angular * view_depth
	if !(world_radius > 0) do return false

	aspect := f32(w) / f32(h)
	pointer_ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), aspect)
	normal := terrain_sculpt_world_normal(hf, xform, local_hit)
	c := math.abs(maths.dot(normal, pointer_ray.dir))
	sin_c := math.sqrt(max(1 - c * c, 0))
	// A screen disc projected obliquely onto the terrain stretches by roughly 1 / (c - sin_c * angular).
	// The floor keeps nearly edge-on views finite while still expanding the search box.
	margin := f32(1.5) / max(c - sin_c * angular, f32(0.15))
	scale := xform.scale
	if math.abs(scale.x) <= 1e-12 || math.abs(scale.z) <= 1e-12 do return false
	local_rx := world_radius * margin / math.abs(scale.x)
	local_rz := world_radius * margin / math.abs(scale.z)

	resx, resz := hf.res[0], hf.res[1]
	hx := hf.size.x * 0.5
	hz := hf.size.z * 0.5
	fx0 := ((local_hit.x - local_rx) + hx) / hf.size.x * f32(resx - 1)
	fx1 := ((local_hit.x + local_rx) + hx) / hf.size.x * f32(resx - 1)
	fz0 := ((local_hit.z - local_rz) + hz) / hf.size.z * f32(resz - 1)
	fz1 := ((local_hit.z + local_rz) + hz) / hf.size.z * f32(resz - 1)
	ix0 := max(0, int(math.floor(fx0 - 1e-3)))
	ix1 := min(resx - 1, int(math.ceil(fx1 + 1e-3)))
	iz0 := max(0, int(math.floor(fz0 - 1e-3)))
	iz1 := min(resz - 1, int(math.ceil(fz1 + 1e-3)))
	if ix0 > ix1 || iz0 > iz1 do return false

	soft := softness
	if soft != soft do soft = 0
	inner := radius_px * (1 - clamp(soft, 0, 1))
	limit2 := radius_px * radius_px
	center := mesh_pick_center(px, py)
	inv_resx := 1 / f32(resx - 1)
	inv_resz := 1 / f32(resz - 1)

	for iz in iz0 ..= iz1 {
		zl := (f32(iz) * inv_resz - 0.5) * hf.size.z
		for ix in ix0 ..= ix1 {
			xl := (f32(ix) * inv_resx - 0.5) * hf.size.x
			yl := hf.samples[iz * resx + ix] * hf.size.y
			world := linalg.quaternion_mul_vector3(xform.rotation, maths.Vec3{xl, yl, zl} * scale) + xform.position
			screen, _, ok := project(vp, world, w, h)
			if !ok do continue
			dx := screen.x - center.x
			dy := screen.y - center.y
			d2 := dx * dx + dy * dy
			if d2 > limit2 do continue
			d := math.sqrt(d2)
			falloff := f32(1)
			if d > inner && radius_px > inner {
				t := clamp((radius_px - d) / (radius_px - inner), 0, 1)
				falloff = t * t * (3 - 2 * t)
			}
			append(out, scene.Terrain_Hit{sample = u32(iz * resx + ix), falloff = falloff})
		}
	}
	return len(out^) > 0
}
