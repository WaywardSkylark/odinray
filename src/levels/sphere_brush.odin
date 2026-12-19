// SPDX-License-Identifier: GPL-2.0-or-later
// A faceted sphere brush for formats without curved patches: a convex polyhedron with every
// vertex on the sphere, built from latitude rings of flat side faces and two flat caps.
package levels

import "core:math"
import "src:scene"

SPHERE_AROUND :: 12
SPHERE_RINGS :: 6
SPHERE_FACE_COUNT :: 2 + SPHERE_AROUND * (SPHERE_RINGS - 1)

@(private)
add_sphere :: proc(l: ^Level, xf: scene.Transform, radius: f32, material: int, surface := scene.Game_Surface.Solid) {
	if radius <= 0 do return
	verts: [SPHERE_AROUND * SPHERE_RINGS]scene.Vec3
	for j in 0 ..< SPHERE_RINGS {
		phi := math.PI * (f32(j) + 0.5) / f32(SPHERE_RINGS)
		z := radius * math.cos(phi)
		r := radius * math.sin(phi)
		for i in 0 ..< SPHERE_AROUND {
			theta := math.PI * 2 * f32(i) / f32(SPHERE_AROUND)
			local := scene.Vec3{r * math.cos(theta), z, r * math.sin(theta)}
			verts[j * SPHERE_AROUND + i] = xf_point(xf, local)
		}
	}
	centroid: scene.Vec3
	for v in verts do centroid += v
	centroid /= f32(len(verts))
	solid: Solid
	solid.material = material
	top, bottom: [SPHERE_AROUND]scene.Vec3
	for i in 0 ..< SPHERE_AROUND {
		top[i] = verts[i]
		bottom[i] = verts[(SPHERE_RINGS - 1) * SPHERE_AROUND + (SPHERE_AROUND - 1 - i)]
	}
	add_face(l, &solid, top[:], centroid, surface)
	add_face(l, &solid, bottom[:], centroid, surface)
	for j in 0 ..< SPHERE_RINGS - 1 {
		for i in 0 ..< SPHERE_AROUND {
			i2 := (i + 1) % SPHERE_AROUND
			pts := [4]scene.Vec3{
				verts[j * SPHERE_AROUND + i],
				verts[j * SPHERE_AROUND + i2],
				verts[(j + 1) * SPHERE_AROUND + i2],
				verts[(j + 1) * SPHERE_AROUND + i],
			}
			add_face(l, &solid, pts[:], centroid, surface)
		}
	}
	record_solid(l, solid)
}
