// SPDX-License-Identifier: GPL-2.0-or-later
// Scene planes become finite floor slabs under the level's other content. Plain level data only,
// so every game gains a floor through its existing solid/brush path.
package levels

import "core:math"
import "core:math/linalg"
import "src:scene"

PLANE_THICKNESS :: f32(0.25)   // slab depth below the plane's local y = 0 top face
PLANE_MARGIN :: f32(2)         // floor overhang around the projected other content
PLANE_DEFAULT_SIZE :: f32(4)   // square around the plane origin when there is no other content
PLANE_SCALE_EPS :: f32(1e-6)

@(private)
Plane_Info :: struct {
	xf:       scene.Transform,
	material: int,
	surface:  scene.Game_Surface,
}

@(private)
xf_unpoint :: proc(xf: scene.Transform, world: scene.Vec3) -> (local: scene.Vec3, ok: bool) {
	if abs(xf.scale.x) < PLANE_SCALE_EPS || abs(xf.scale.y) < PLANE_SCALE_EPS || abs(xf.scale.z) < PLANE_SCALE_EPS do return {}, false
	d := world - xf.position
	d = linalg.quaternion_mul_vector3(linalg.quaternion_inverse(xf.rotation), d)
	local = d / xf.scale
	if math.is_nan(local.x) || math.is_nan(local.y) || math.is_nan(local.z) do return {}, false
	if math.is_inf(local.x, 0) || math.is_inf(local.y, 0) || math.is_inf(local.z, 0) do return {}, false
	return local, true
}

@(private)
plane_include :: proc(lo, hi: ^scene.Vec3, have: ^bool, p: scene.Vec3) {
	if !have^ {
		lo^, hi^, have^ = p, p, true
		return
	}
	lo^ = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
	hi^ = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
}

// Include a curve's world bounds in the content box that planes will cover. Spheres use exact
// spherical bounds, a little wider than their faceted brush hull.
@(private)
plane_include_curve :: proc(lo, hi: ^scene.Vec3, have: ^bool, curve: Curve) {
	c_lo, c_hi: scene.Vec3
	switch curve.kind {
	case .Sphere:
		r := curve.radius
		c_lo = {-r, -r, -r}
		c_hi = {r, r, r}
	case .Cylinder, .Cone:
		r, h := curve.radius, curve.height * 0.5
		c_lo = {-r, -h, -r}
		c_hi = {r, h, r}
	}
	for mask in 0 ..< 8 {
		local := scene.Vec3{
			c_hi.x if mask & 1 != 0 else c_lo.x,
			c_hi.y if mask & 2 != 0 else c_lo.y,
			c_hi.z if mask & 4 != 0 else c_lo.z,
		}
		plane_include(lo, hi, have, xf_point(curve.transform, local))
	}
}

// Append one six-face slab solid per plane, in the plane's own space with its top at y = 0 and
// x/z covering the projected content bounds plus a margin (or a small default square around the
// plane origin when there is no other content).
@(private)
add_plane_slabs :: proc(l: ^Level, planes: []Plane_Info, content_lo, content_hi: scene.Vec3, have_content: bool, shape_patterns: bool) {
	for plane in planes {
		s := plane.xf.scale
		if abs(s.x) < PLANE_SCALE_EPS || abs(s.y) < PLANE_SCALE_EPS || abs(s.z) < PLANE_SCALE_EPS do continue
		min_x, max_x, min_z, max_z: f32
		use_default := !have_content
		if have_content {
			first := true
			ok := true
			for mask in 0 ..< 8 {
				corner := scene.Vec3{
					content_hi.x if mask & 1 != 0 else content_lo.x,
					content_hi.y if mask & 2 != 0 else content_lo.y,
					content_hi.z if mask & 4 != 0 else content_lo.z,
				}
				local, lok := xf_unpoint(plane.xf, corner)
				if !lok {
					ok = false
					break
				}
				if first {
					min_x, max_x, min_z, max_z = local.x, local.x, local.z, local.z
					first = false
				} else {
					min_x = min(min_x, local.x)
					max_x = max(max_x, local.x)
					min_z = min(min_z, local.z)
					max_z = max(max_z, local.z)
				}
			}
			if ok && !first {
				min_x -= PLANE_MARGIN
				max_x += PLANE_MARGIN
				min_z -= PLANE_MARGIN
				max_z += PLANE_MARGIN
			} else {
				use_default = true
			}
		}
		if use_default {
			h := PLANE_DEFAULT_SIZE * 0.5
			min_x, max_x, min_z, max_z = -h, h, -h, h
		}
		width := max_x - min_x
		depth := max_z - min_z
		if width <= PLANE_SCALE_EPS || depth <= PLANE_SCALE_EPS do continue
		local_center := scene.Vec3{
			(min_x + max_x) * 0.5,
			-PLANE_THICKNESS * 0.5,
			(min_z + max_z) * 0.5,
		}
		slab_xf := scene.Transform{
			position = xf_point(plane.xf, local_center),
			rotation = plane.xf.rotation,
			scale = plane.xf.scale,
		}
		first := len(l.solids)
		add_box(l, slab_xf, scene.Vec3{width, PLANE_THICKNESS, depth}, plane.material, plane.surface)
		if shape_patterns do for &s in l.solids[first:] do s.start = plane.xf.position
	}
}
