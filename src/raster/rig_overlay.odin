// SPDX-License-Identifier: GPL-2.0-or-later
// Rig overlay and picking: posed bone joints drawn over the viewport, joint selection,
// and placing a bone inside a rest mesh for the Rig tab.
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

@(private)
RIG_LINE_COLOR :: u32(0x0040A8E0)
@(private)
RIG_JOINT_COLOR :: u32(0x0020D0FF)
@(private)
RIG_SELECTED_COLOR :: u32(0x00FFE040)
@(private)
RIG_DOT_EDGE :: u32(0x00101820)

@(private)
rig_overlay_world_point :: proc(xf: scene.Transform, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(xf.rotation, p * xf.scale) + xf.position
}

@(private)
rig_overlay_put :: proc(t: ^Target, x, y: int, colour: u32) {
	if x < 0 || y < 0 || x >= t.w || y >= t.h do return
	t.color[y * t.w + x] = colour & 0x00ffffff
}

@(private)
rig_overlay_dot :: proc(t: ^Target, cx, cy, radius: int, colour: u32) {
	if radius < 0 do return
	r := radius + 1
	for oy in -r ..= r {
		for ox in -r ..= r {
			d2 := ox * ox + oy * oy
			if d2 > r * r do continue
			col := colour
			if d2 > radius * radius do col = RIG_DOT_EDGE
			rig_overlay_put(t, cx + ox, cy + oy, col)
		}
	}
}

@(private)
rig_overlay_draw_joint :: proc(t: ^Target, vp: maths.Mat4, xf: scene.Transform, local: maths.Vec3, radius: int, colour: u32) {
	world := rig_overlay_world_point(xf, local)
	screen, depth, ok := project(vp, world, t.w, t.h)
	if !ok || depth <= 0 do return
	if screen.x < -16 || screen.x > f32(t.w) + 16 || screen.y < -16 || screen.y > f32(t.h) + 16 do return
	cx := int(math.floor(screen.x + 0.5))
	cy := int(math.floor(screen.y + 0.5))
	rig_overlay_dot(t, cx, cy, radius, colour)
}

@(private)
rig_overlay_joints :: proc(mesh: ^scene.Mesh) -> []maths.Vec3 {
	worlds := scene.bone_posed_world(mesh^)
	joints := make([]maths.Vec3, len(mesh.bones), context.temp_allocator)
	for _, i in mesh.bones {
		p := linalg.matrix_mul_vector(worlds[i], [4]f32{0, 0, 0, 1})
		joints[i] = {p.x, p.y, p.z}
	}
	return joints
}

// Draw every bone joint as a dot and each child bone as a line from its parent joint.
// Joint positions are the posed bone origins in mesh space, placed by the node's world
// transform; the overlay is x-ray, always drawn over the mesh. The selected bone is bright.
draw_rig_overlay :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, selected_bone: int) {
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	mesh := mesh_pick_mesh(s, node)
	if mesh == nil || len(mesh.bones) == 0 do return

	vp := viewport_matrix(s, f32(target.w) / f32(target.h))
	view := scene.camera_view(s.camera)
	xf := scene.node_world_xform(s, node)
	joints := rig_overlay_joints(mesh)

	for b, i in mesh.bones {
		if b.parent < 0 || b.parent >= len(mesh.bones) || b.parent == i do continue
		a := rig_overlay_world_point(xf, joints[b.parent])
		c := rig_overlay_world_point(xf, joints[i])
		selected := i == selected_bone
		colour := RIG_LINE_COLOR
		width := 1
		if selected {
			colour = RIG_SELECTED_COLOR
			width = 2
		}
		mesh_edit_world_line(target, vp, view, a, c, colour, width, false)
	}

	for _, i in mesh.bones {
		if i == selected_bone do continue
		rig_overlay_draw_joint(target, vp, xf, joints[i], 3, RIG_JOINT_COLOR)
	}
	if selected_bone >= 0 && selected_bone < len(mesh.bones) {
		rig_overlay_draw_joint(target, vp, xf, joints[selected_bone], 4, RIG_SELECTED_COLOR)
	}
}

// Index of the posed joint dot nearest the pixel inside `radius`, or -1. Screen distance
// wins; depth breaks ties.
pick_rig_joint :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int, radius: int = 8) -> int {
	if radius < 0 || !mesh_pick_pixel_ok(px, py, w, h) do return -1
	mesh := mesh_pick_mesh(s, node)
	if mesh == nil || len(mesh.bones) == 0 do return -1

	vp := viewport_matrix(s, f32(w) / f32(h))
	xf := scene.node_world_xform(s, node)
	pixel := mesh_pick_center(px, py)
	limit := f32(radius) * f32(radius)
	joints := rig_overlay_joints(mesh)
	best := -1
	best_d2: f32
	best_depth: f32
	for _, i in mesh.bones {
		world := rig_overlay_world_point(xf, joints[i])
		screen, depth, ok := project(vp, world, w, h)
		if !ok || depth <= 0 do continue
		dx := screen.x - pixel.x
		dy := screen.y - pixel.y
		d2 := dx * dx + dy * dy
		if d2 > limit do continue
		if best == -1 || d2 < best_d2 || (math.abs(d2 - best_d2) <= 1e-6 && depth < best_depth) {
			best = i
			best_d2 = d2
			best_depth = depth
		}
	}
	return best
}

// Cast the pixel's ray against the rest mesh triangles and return the midpoint between the
// nearest and farthest hits in mesh-local space, for placing a new bone inside the model.
pick_mesh_inside :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int) -> (local: maths.Vec3, ok: bool) {
	if !mesh_pick_pixel_ok(px, py, w, h) do return {}, false
	mesh := mesh_pick_mesh(s, node)
	if mesh == nil || len(mesh.positions) == 0 do return {}, false

	aspect := f32(w) / f32(h)
	ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), aspect)
	xf := scene.node_world_xform(s, node)
	rest := mesh.positions[:]
	world := make([]maths.Vec3, len(rest), context.temp_allocator)
	for p, i in rest do world[i] = rig_overlay_world_point(xf, p)

	max_tris := 0
	for f in mesh.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3, context.temp_allocator)
	t_min, t_max: f32
	have := false
	for f in mesh.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(mesh.corners) do continue
		tn := scene.mesh_face_triangles(mesh^, rest, f, tri_buf)
		for ti in 0 ..< tn {
			ca := mesh.corners[tri_buf[ti * 3]]
			cb := mesh.corners[tri_buf[ti * 3 + 1]]
			cc := mesh.corners[tri_buf[ti * 3 + 2]]
			if int(ca.vertex) >= len(rest) || int(cb.vertex) >= len(rest) || int(cc.vertex) >= len(rest) do continue
			t, _, _, hit := ray_triangle(ray.origin, ray.dir, world[int(ca.vertex)], world[int(cb.vertex)], world[int(cc.vertex)])
			if !hit do continue
			if !have {
				t_min, t_max, have = t, t, true
			} else {
				if t < t_min do t_min = t
				if t > t_max do t_max = t
			}
		}
	}
	if !have do return {}, false
	mid_world := ray.origin + ray.dir * ((t_min + t_max) * 0.5)
	inv_q := quaternion(w = xf.rotation.w, x = -xf.rotation.x, y = -xf.rotation.y, z = -xf.rotation.z)
	v := linalg.quaternion_mul_vector3(inv_q, mid_world - xf.position)
	if math.abs(xf.scale.x) > 1e-9 do v.x /= xf.scale.x
	if math.abs(xf.scale.y) > 1e-9 do v.y /= xf.scale.y
	if math.abs(xf.scale.z) > 1e-9 do v.z /= xf.scale.z
	return v, true
}
