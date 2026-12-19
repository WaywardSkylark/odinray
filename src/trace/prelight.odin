// SPDX-License-Identifier: GPL-2.0-or-later
// Prelight: the scene's light baked into a model's corner colours, as the games of the first
// 3D consoles did, so the model shows its light without lighting it again.
package trace

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

// How Prelight bakes. The zero value is the full bake: shadows, colour, every face.
Prelight_Options :: struct {
	no_shadows: bool,    // the sun and lamps are not blocked by anything
	grey:       bool,    // keep only how bright the light is, not its colour
	faces:      []int,   // only these faces' corners change; empty: all of them
}

// Light every corner of the model node `id` with bake_point (sun with shadows, lamps, glow,
// one bounce; everything in the scene casts shadows) and store it as the corner's colour.
// The mesh is changed in place and its version bumped; ok is false (and nothing changes) when
// the node is not a model or progress asked to stop.
prelight_node :: proc(s: ^scene.Scene, id: scene.Node_ID, samples := BAKE_SAMPLES, progress: proc(done, total: int) -> bool = nil, options := Prelight_Options{}) -> (ok: bool) {
	n := scene.find_node(s, id)
	if n == nil do return false
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return false
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return false
	m := scene.find_mesh(s, ref.mesh)
	if m == nil || len(m.corners) == 0 do return false

	pts := scene.mesh_points(m^)
	// Smooth points take the average of the smooth faces meeting there, as the working view does.
	point_n := make([]Vec3, len(pts))
	defer delete(point_n)
	for f in m.faces {
		if !f.smooth || f.count < 3 do continue
		fn := scene.mesh_face_direction(m^, pts, f)
		for k in 0 ..< f.count do point_n[m.corners[f.first + k].vertex] += fn
	}
	world := scene.node_world_xform(s, n)
	inv_scale := Vec3{
		1 / (world.scale.x if math.abs(world.scale.x) > 1e-9 else 1),
		1 / (world.scale.y if math.abs(world.scale.y) > 1e-9 else 1),
		1 / (world.scale.z if math.abs(world.scale.z) > 1e-9 else 1),
	}
	points := make([]Vec3, len(m.corners))
	normals := make([]Vec3, len(m.corners))
	defer delete(points)
	defer delete(normals)
	for f in m.faces {
		fn := scene.mesh_face_direction(m^, pts, f)
		for k in 0 ..< f.count {
			ci := f.first + k
			v := m.corners[ci].vertex
			ln := point_n[v] if f.smooth && maths.length(point_n[v]) > 1e-9 else fn
			points[ci] = linalg.quaternion_mul_vector3(world.rotation, pts[v] * world.scale) + world.position
			normals[ci] = maths.normalize(linalg.quaternion_mul_vector3(world.rotation, ln * inv_scale))
		}
	}

	// Only the asked faces' corners are baked; the rest keep their colours.
	wanted := make([]bool, len(m.corners), context.temp_allocator)
	if len(options.faces) == 0 {
		for &w in wanted do w = true
	} else {
		for fi in options.faces do if fi >= 0 && fi < len(m.faces) {
			f := m.faces[fi]
			for k in f.first ..< f.first + f.count do wanted[k] = true
		}
	}
	at := make([dynamic]int, 0, len(m.corners), context.temp_allocator)
	for w, i in wanted do if w do append(&at, i)
	if len(at) == 0 do return false
	sub_points := make([]Vec3, len(at), context.temp_allocator)
	sub_normals := make([]Vec3, len(at), context.temp_allocator)
	sub_light := make([]Vec3, len(at), context.temp_allocator)
	for ci, j in at do sub_points[j], sub_normals[j] = points[ci], normals[ci]

	b := bake_prepare(s, samples)
	defer bake_free(b)
	b.snap.scene.no_shadows = options.no_shadows
	if !bake_points(b, sub_points, sub_normals, sub_light, progress) do return false
	for ci, j in at {
		l := sub_light[j]
		if options.grey do l = Vec3(0.2126 * l.x + 0.7152 * l.y + 0.0722 * l.z)
		m.corners[ci].color = {to_byte(l.x), to_byte(l.y), to_byte(l.z), 255}
	}
	m.version += 1
	return true
}

@(private = "file")
to_byte :: proc(x: f32) -> u8 {
	// shortcut: light above 1 is clipped to white (no overbright); store 2x if models look flat.
	return u8(math.round(clamp(x, 0, 1) * 255))
}
