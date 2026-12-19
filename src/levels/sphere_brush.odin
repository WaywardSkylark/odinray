// SPDX-License-Identifier: GPL-2.0-or-later
// A faceted sphere brush for formats without curved patches: a convex polyhedron with every
// vertex on the sphere, built from latitude rings of flat side faces and two flat caps.
package levels

import "core:math"
import "src:scene"

SPHERE_AROUND :: 24
SPHERE_RINGS :: 3
SPHERE_FACE_COUNT :: 2 + SPHERE_AROUND * (SPHERE_RINGS - 1)

@(private)
add_sphere :: proc(l: ^Level, xf: scene.Transform, radius: f32, material: int, surface := scene.Game_Surface.Solid, segments := scene.SHAPE_DETAIL_DEFAULT_SEGMENTS, desired_rings := 0) {
	if radius <= 0 do return
	around := clamp(segments, 4, (MAX_SOLID_FACES - 2) / 2)
	rings_wanted := desired_rings
	if rings_wanted <= 0 {
		_, rings_wanted = scene.shape_detail_counts(scene.Shape(scene.Sphere{}), segments)
	}
	rings := max(3, min(rings_wanted, 1 + (MAX_SOLID_FACES - 2) / around))
	verts := make([dynamic]scene.Vec3, 0, around * rings, context.temp_allocator)
	for j in 0 ..< rings {
		phi := math.PI * (f32(j) + 0.5) / f32(rings)
		z := radius * math.cos(phi)
		r := radius * math.sin(phi)
		for i in 0 ..< around {
			theta := math.PI * 2 * f32(i) / f32(around)
			local := scene.Vec3{r * math.cos(theta), z, r * math.sin(theta)}
			append(&verts, xf_point(xf, local))
		}
	}
	centroid: scene.Vec3
	for v in verts do centroid += v
	centroid /= f32(len(verts))
	solid: Solid
	solid.material = material
	top := make([]scene.Vec3, around, context.temp_allocator)
	bottom := make([]scene.Vec3, around, context.temp_allocator)
	for i in 0 ..< around {
		top[i] = verts[i]
		bottom[i] = verts[(rings - 1) * around + (around - 1 - i)]
	}
	add_face(l, &solid, top, centroid, surface)
	add_face(l, &solid, bottom, centroid, surface)
	for j in 0 ..< rings - 1 {
		for i in 0 ..< around {
			i2 := (i + 1) % around
			pts := [4]scene.Vec3{
				verts[j * around + i],
				verts[j * around + i2],
				verts[(j + 1) * around + i2],
				verts[(j + 1) * around + i],
			}
			add_face(l, &solid, pts[:], centroid, surface)
		}
	}
	record_solid(l, solid)
}
