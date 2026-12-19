// SPDX-License-Identifier: GPL-2.0-or-later
// The colour brush: painting a model's corner colours (the ones Prelight fills) by hand. The
// brush is a ball around the point under the pointer; corners inside it blend towards the
// colour, softly at the edge, on faces that look towards the eye. No history: the caller
// keeps the stroke's before and makes one undo step when it ends.
package scene

import "core:math"
import "core:math/linalg"

// Paint the corners of mesh m (placed in the world by xf) inside the ball at centre with this
// radius (world units). colour is linear; opacity 0..1 is how far one dab goes; softness 0 is a
// hard edge, 1 fades from the middle. Returns whether any corner changed.
mesh_paint_corners :: proc(m: ^Mesh, xf: Transform, centre: Vec3, radius: f32, eye: Vec3, colour: Vec3, opacity, softness: f32) -> bool {
	if radius <= 0 || opacity <= 0 do return false
	pts := mesh_points(m^)
	inner := radius * (1 - clamp(softness, 0, 1))
	want := linalg.clamp(colour, 0, 1) * 255
	touched := false
	for f, fi in m.faces {
		if f.count < 3 do continue
		// The face's facing in the world; a mirrored scale turns it round.
		n := face_normal_in(m^, pts, fi) / xf.scale
		n = linalg.quaternion_mul_vector3(xf.rotation, n)
		if xf.scale.x * xf.scale.y * xf.scale.z < 0 do n = -n
		first := world_point(xf, pts[m.corners[f.first].vertex])
		if linalg.dot(n, eye - first) <= 0 do continue
		for k in f.first ..< f.first + f.count {
			c := &m.corners[k]
			d := linalg.length(world_point(xf, pts[c.vertex]) - centre)
			if d > radius do continue
			fall := f32(1)
			if d > inner {
				t := clamp((radius - d) / (radius - inner), 0, 1)
				fall = t * t * (3 - 2 * t)
			}
			a := fall * clamp(opacity, 0, 1)
			if a <= 0 do continue
			now := corner_color(c^) * 255
			out := now + (want - now) * a
			next := [4]u8{u8(math.round(out.x)), u8(math.round(out.y)), u8(math.round(out.z)), 255}
			if next == c.color do continue
			c.color = next
			touched = true
		}
	}
	if touched do m.version += 1
	return touched
}

@(private = "file")
world_point :: proc(xf: Transform, p: Vec3) -> Vec3 {
	return linalg.quaternion_mul_vector3(xf.rotation, p * xf.scale) + xf.position
}
