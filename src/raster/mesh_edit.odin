// SPDX-License-Identifier: MIT
// Mesh edit overlay: real face edges and point handles, without tessellating a face into
// triangles (the diagonal of a triangle fan is not an edge of the model).
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

// Depth is 1/view-distance and larger is nearer.  Overlay lines sit exactly on the surface
// they outline, so allow them a hair of depth before the surface hides them.  An occluder in
// front is still much nearer than this.
mesh_edit_depth_bias :: f32(0.005)

// A mesh point in world space under the node's own transform (the overlay edits top-level nodes).
mesh_edit_world_point :: proc(n: ^scene.Node, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(n.xform.rotation, p * n.xform.scale) + n.xform.position
}

mesh_edit_depth_visible :: proc(t: ^Target, i: int, inv_depth: f32) -> bool {
	return inv_depth * (1 + mesh_edit_depth_bias) >= t.depth[i]
}

mesh_edit_put :: proc(t: ^Target, x, y: int, inv_depth: f32, colour: u32) {
	if x < 0 || x >= t.w || y < 0 || y >= t.h do return
	i := y * t.w + x
	if !mesh_edit_depth_visible(t, i, inv_depth) do return
	t.color[i] = colour & 0x00ffffff
}

// Liang-Barsky: keep the part of the line where p*t <= q.  p == 0 means the line is parallel
// to this boundary and is either wholly inside (q >= 0) or wholly outside.
mesh_edit_clip_edge :: proc(p, q: f32, lo, hi: ^f32) -> bool {
	if math.abs(p) < 1e-9 do return q >= 0
	r := q / p
	if p < 0 {
		if r > hi^ do return false
		if r > lo^ do lo^ = r
	} else {
		if r < lo^ do return false
		if r < hi^ do hi^ = r
	}
	return true
}

// One-pixel line between two projected points.  Depth is interpolated as 1/view-distance,
// which is linear in screen space, and tested against the viewport's depth buffer.
mesh_edit_screen_line :: proc(t: ^Target, p0: Vec2, p1: Vec2, inv0: f32, inv1: f32, colour: u32) {
	dx := p1.x - p0.x
	dy := p1.y - p0.y
	lo, hi := f32(0), f32(1)
	min_x, max_x := f32(0.5), f32(t.w) - 0.5
	min_y, max_y := f32(0.5), f32(t.h) - 0.5
	if !mesh_edit_clip_edge(-dx, p0.x - min_x, &lo, &hi) do return
	if !mesh_edit_clip_edge(dx, max_x - p0.x, &lo, &hi) do return
	if !mesh_edit_clip_edge(-dy, p0.y - min_y, &lo, &hi) do return
	if !mesh_edit_clip_edge(dy, max_y - p0.y, &lo, &hi) do return
	if hi < lo do return

	x0 := p0.x + dx * lo
	y0 := p0.y + dy * lo
	x1 := p0.x + dx * hi
	y1 := p0.y + dy * hi
	d0 := inv0 + (inv1 - inv0) * lo
	d1 := inv0 + (inv1 - inv0) * hi

	ax, ay := int(math.floor(x0)), int(math.floor(y0))
	bx, by := int(math.floor(x1)), int(math.floor(y1))
	steps := max(abs(bx - ax), abs(by - ay))
	if steps <= 0 {
		mesh_edit_put(t, ax, ay, d0, colour)
		return
	}
	for i in 0 ..= steps {
		f := f32(i) / f32(steps)
		x := int(math.floor(x0 + (x1 - x0) * f))
		y := int(math.floor(y0 + (y1 - y0) * f))
		mesh_edit_put(t, x, y, d0 + (d1 - d0) * f, colour)
	}
}

// Clip a world-space edge at the near plane in view space, then draw it.
mesh_edit_world_line :: proc(t: ^Target, vp, view: maths.Mat4, a, b: maths.Vec3, colour: u32) {
	va := linalg.matrix_mul_vector(view, [4]f32{a.x, a.y, a.z, 1})
	vb := linalg.matrix_mul_vector(view, [4]f32{b.x, b.y, b.z, 1})
	a_in := va.z <= -scene.NEAR
	b_in := vb.z <= -scene.NEAR
	if !a_in && !b_in do return

	aw, bw := a, b
	if a_in != b_in {
		k := (-scene.NEAR - va.z) / (vb.z - va.z)
		k = clamp(k, 0, 1)
		p := a + (b - a) * k
		if a_in {
			bw = p
		} else {
			aw = p
		}
	}

	pa, wa, oka := project(vp, aw, t.w, t.h)
	pb, wb, okb := project(vp, bw, t.w, t.h)
	if !oka || !okb || wa <= 0 || wb <= 0 do return
	mesh_edit_screen_line(t, pa, pb, 1 / wa, 1 / wb, colour)
}

// Draw the mesh's real face edges: one pass around every Mesh_Face, whatever its corner count.
draw_mesh_wire :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, colour: u32) {
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(s, ref.mesh)
	if mesh == nil do return

	vp := viewport_matrix(s, f32(target.w) / f32(target.h))
	view := scene.camera_view(s.camera)
	for face in mesh.faces {
		first := int(face.first)
		count := int(face.count)
		if count < 2 || first < 0 || first + count > len(mesh.corners) do continue
		for k in 0 ..< count {
			c0 := mesh.corners[first + k]
			c1 := mesh.corners[first + (k + 1) % count]
			if int(c0.vertex) >= len(mesh.positions) || int(c1.vertex) >= len(mesh.positions) do continue
			a := mesh_edit_world_point(node, mesh.positions[int(c0.vertex)])
			b := mesh_edit_world_point(node, mesh.positions[int(c1.vertex)])
			mesh_edit_world_line(target, vp, view, a, b, colour)
		}
	}
}

// Draw every mesh point as a 3x3 square, depth-tested against the same buffer.
draw_mesh_points :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, colour: u32) {
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(s, ref.mesh)
	if mesh == nil do return

	vp := viewport_matrix(s, f32(target.w) / f32(target.h))
	view := scene.camera_view(s.camera)
	for p in mesh.positions {
		world := mesh_edit_world_point(node, p)
		view_p := linalg.matrix_mul_vector(view, [4]f32{world.x, world.y, world.z, 1})
		if view_p.z > -scene.NEAR do continue
		screen, depth, ok := project(vp, world, target.w, target.h)
		if !ok || depth <= 0 do continue
		if screen.x < -1 || screen.x > f32(target.w) || screen.y < -1 || screen.y > f32(target.h) do continue
		cx := int(math.floor(screen.x))
		cy := int(math.floor(screen.y))
		inv_depth := 1 / depth
		for oy in -1 ..= 1 do for ox in -1 ..= 1 do mesh_edit_put(target, cx + ox, cy + oy, inv_depth, colour)
	}
}
