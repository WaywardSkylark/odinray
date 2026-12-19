// SPDX-License-Identifier: GPL-2.0-or-later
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

mesh_edit_put :: proc(t: ^Target, x, y: int, inv_depth: f32, colour: u32, depth_test: bool = true) {
	if x < 0 || x >= t.w || y < 0 || y >= t.h do return
	i := y * t.w + x
	if depth_test && !mesh_edit_depth_visible(t, i, inv_depth) do return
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
mesh_edit_screen_line :: proc(t: ^Target, p0: Vec2, p1: Vec2, inv0: f32, inv1: f32, colour: u32, width: int = 1, depth_test: bool = true) {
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
	put_brush :: proc(t: ^Target, x, y: int, depth: f32, colour: u32, width: int, depth_test: bool) {
		o := (width - 1) / 2   // centred on the line, so a wider outline shows on both sides
		for oy in 0 ..< width do for ox in 0 ..< width do mesh_edit_put(t, x + ox - o, y + oy - o, depth, colour, depth_test)
	}
	if steps <= 0 {
		put_brush(t, ax, ay, d0, colour, width, depth_test)
		return
	}
	for i in 0 ..= steps {
		f := f32(i) / f32(steps)
		x := int(math.floor(x0 + (x1 - x0) * f))
		y := int(math.floor(y0 + (y1 - y0) * f))
		put_brush(t, x, y, d0 + (d1 - d0) * f, colour, width, depth_test)
	}
}

// Clip a world-space edge at the near plane in view space, then draw it.
mesh_edit_world_line :: proc(t: ^Target, vp, view: maths.Mat4, a, b: maths.Vec3, colour: u32, width: int = 1, depth_test: bool = true) {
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
	mesh_edit_screen_line(t, pa, pb, 1 / wa, 1 / wb, colour, width, depth_test)
}

// Draw the mesh's real face edges: one pass around every Mesh_Face, whatever its corner count.
draw_mesh_wire :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, colour: u32, xray: bool = false) {
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(s, ref.mesh)
	if mesh == nil do return
	draw_wire_of(target, s, mesh, node, colour, xray)
}

// The wire of a mesh that need not be in the scene, placed by `node`'s own transform: the
// lathe's preview, and draw_mesh_wire.
draw_wire_of :: proc(target: ^Target, s: ^scene.Scene, mesh: ^scene.Mesh, node: ^scene.Node, colour: u32, xray: bool = false) {
	if target == nil || s == nil || mesh == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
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
			mesh_edit_world_line(target, vp, view, a, b, colour, 1, !xray)
		}
	}
}

// Fill one screen triangle for the picked-face tint. Depth is 1/view-distance, which is linear
// in screen space, so the barycentric weights interpolate it directly.  The triangle only tests
// the depth buffer: the tint is an overlay and must not occlude the wire drawn after it.
mesh_edit_tint_triangle :: proc(t: ^Target, vp, view: maths.Mat4, a, b, c: maths.Vec3, colour: u32, depth_test: bool = true, alpha: f32 = 0.45) {
	va := linalg.matrix_mul_vector(view, [4]f32{a.x, a.y, a.z, 1})
	vb := linalg.matrix_mul_vector(view, [4]f32{b.x, b.y, b.z, 1})
	vc := linalg.matrix_mul_vector(view, [4]f32{c.x, c.y, c.z, 1})
	if va.z > -scene.NEAR || vb.z > -scene.NEAR || vc.z > -scene.NEAR do return

	pa, wa, oka := project(vp, a, t.w, t.h)
	pb, wb, okb := project(vp, b, t.w, t.h)
	pc, wc, okc := project(vp, c, t.w, t.h)
	if !oka || !okb || !okc || wa <= 0 || wb <= 0 || wc <= 0 do return
	area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
	if math.abs(area) < 1e-5 do return
	if area < 0 {
		pb, pc = pc, pb
		wb, wc = wc, wb
		area = -area
	}

	min_x := max(int(math.floor(min(pa.x, min(pb.x, pc.x)))), 0)
	max_x := min(int(math.ceil(max(pa.x, max(pb.x, pc.x)))), t.w - 1)
	min_y := max(int(math.floor(min(pa.y, min(pb.y, pc.y)))), 0)
	max_y := min(int(math.ceil(max(pa.y, max(pb.y, pc.y)))), t.h - 1)
	if min_x > max_x || min_y > max_y do return

	inva, invb, invc := 1 / wa, 1 / wb, 1 / wc
	for y in min_y ..= max_y {
		py := f32(y) + 0.5
		for x in min_x ..= max_x {
			px := f32(x) + 0.5
			w0 := ((pb.y - pc.y) * (px - pc.x) + (pc.x - pb.x) * (py - pc.y)) / area
			w1 := ((pc.y - pa.y) * (px - pc.x) + (pa.x - pc.x) * (py - pc.y)) / area
			w2 := 1 - w0 - w1
			if w0 < 0 || w1 < 0 || w2 < 0 do continue
			i := y * t.w + x
			if depth_test && !mesh_edit_depth_visible(t, i, inva * w0 + invb * w1 + invc * w2) do continue
			// See-through: blend the picked tint over the shaded picture instead of replacing it.
			base := t.color[i]
			a := alpha
			r := f32((base >> 16) & 0xff) * (1 - a) + f32((colour >> 16) & 0xff) * a
			g := f32((base >> 8) & 0xff) * (1 - a) + f32((colour >> 8) & 0xff) * a
			b := f32(base & 0xff) * (1 - a) + f32(colour & 0xff) * a
			t.color[i] = u32(clamp(r, 0, 255)) << 16 | u32(clamp(g, 0, 255)) << 8 | u32(clamp(b, 0, 255))
		}
	}
}

// Tint the picked faces: fan each n-gon from its first corner, as mesh_triangles does, and fill
// every resulting triangle on screen.  An invalid face or point is skipped, never allocated for.
draw_mesh_faces_tint :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, faces: []int, colour: u32, xray: bool = false, alpha: f32 = 0) {
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(s, ref.mesh)
	if mesh == nil do return
	blend := alpha if alpha > 0 else (0.14 if xray else 0.45)

	vp := viewport_matrix(s, f32(target.w) / f32(target.h))
	view := scene.camera_view(s.camera)
	tint := colour & 0x00ffffff
	max_tris := 0
	for f in mesh.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	buf := make([]u32, max_tris * 3, context.temp_allocator)
	for fi in faces {
		if fi < 0 || fi >= len(mesh.faces) do continue
		face := mesh.faces[fi]
		first := int(face.first)
		count := int(face.count)
		if count < 3 || first < 0 || first + count > len(mesh.corners) do continue
		tn := scene.mesh_face_triangles(mesh^, mesh.positions[:], face, buf)
		for ti in 0 ..< tn {
			ca, cb, cc := buf[ti * 3], buf[ti * 3 + 1], buf[ti * 3 + 2]
			va := mesh.corners[ca].vertex; vb := mesh.corners[cb].vertex; vc := mesh.corners[cc].vertex
			if int(va) >= len(mesh.positions) || int(vb) >= len(mesh.positions) || int(vc) >= len(mesh.positions) do continue
			a := mesh_edit_world_point(node, mesh.positions[int(va)])
			b := mesh_edit_world_point(node, mesh.positions[int(vb)])
			c := mesh_edit_world_point(node, mesh.positions[int(vc)])
			mesh_edit_tint_triangle(target, vp, view, a, b, c, tint, !xray, blend)
		}
	}
}

// Low-opacity all-face overlay for x-ray editing: no depth test, so hidden faces show through.
draw_mesh_faces_xray :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, colour: u32, alpha: f32 = 0.14) {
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
	tint := colour & 0x00ffffff
	max_tris := 0
	for f in mesh.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	buf := make([]u32, max_tris * 3, context.temp_allocator)
	for fi in 0 ..< len(mesh.faces) {
		face := mesh.faces[fi]
		first := int(face.first)
		count := int(face.count)
		if count < 3 || first < 0 || first + count > len(mesh.corners) do continue
		tn := scene.mesh_face_triangles(mesh^, mesh.positions[:], face, buf)
		for ti in 0 ..< tn {
			ca, cb, cc := buf[ti * 3], buf[ti * 3 + 1], buf[ti * 3 + 2]
			va := mesh.corners[ca].vertex; vb := mesh.corners[cb].vertex; vc := mesh.corners[cc].vertex
			if int(va) >= len(mesh.positions) || int(vb) >= len(mesh.positions) || int(vc) >= len(mesh.positions) do continue
			a := mesh_edit_world_point(node, mesh.positions[int(va)])
			b := mesh_edit_world_point(node, mesh.positions[int(vb)])
			c := mesh_edit_world_point(node, mesh.positions[int(vc)])
			mesh_edit_tint_triangle(target, vp, view, a, b, c, tint, false, alpha)
		}
	}
}

// Draw every mesh point as a 3x3 square, depth-tested against the same buffer.
draw_mesh_points :: proc(
	target: ^Target, s: ^scene.Scene, node: ^scene.Node, colour: u32,
	picked: []int = nil, picked_colour: u32 = 0x00FFE040, xray: bool = false,
) {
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
	// Draw the picked outline first, then every normal point.  This avoids scanning the
	// selected set once per point, which became quadratic on a select-all of a large mesh.
	for index in picked {
		if index < 0 || index >= len(mesh.positions) do continue
		world := mesh_edit_world_point(node, mesh.positions[index])
		view_p := linalg.matrix_mul_vector(view, [4]f32{world.x, world.y, world.z, 1})
		if view_p.z > -scene.NEAR do continue
		screen, depth, ok := project(vp, world, target.w, target.h)
		if !ok || depth <= 0 do continue
		if screen.x < -1 || screen.x > f32(target.w) || screen.y < -1 || screen.y > f32(target.h) do continue
		cx := int(math.floor(screen.x))
		cy := int(math.floor(screen.y))
		inv_depth := 1 / depth
		for oy in -2 ..= 2 do for ox in -2 ..= 2 {
			if ox >= -1 && ox <= 1 && oy >= -1 && oy <= 1 do continue
			mesh_edit_put(target, cx + ox, cy + oy, inv_depth, picked_colour, !xray)
		}
	}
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
		for oy in -1 ..= 1 do for ox in -1 ..= 1 do mesh_edit_put(target, cx + ox, cy + oy, inv_depth, colour, !xray)
	}
}

// Draw the element under the pointer in the hover colour.  Point and face reuse the picked
// paths (a 5x5 ring, a see-through tint); an edge is the face corner named by its Mesh.corners
// index, drawn two pixels wide like a picked edge.  No allocation: the single-element face
// and point lists live on the stack.
draw_mesh_hover :: proc(
	target: ^Target, s: ^scene.Scene, node: ^scene.Node, kind: scene.Mesh_Element, index: int,
	colour: u32, point_colour: u32, outline_colour: u32 = 0x00101820, xray: bool = false,
) {
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(s, ref.mesh)
	if mesh == nil || index < 0 do return

	switch kind {
	case .Point:
		if index >= len(mesh.positions) do return
		vp := viewport_matrix(s, f32(target.w) / f32(target.h))
		view := scene.camera_view(s.camera)
		world := mesh_edit_world_point(node, mesh.positions[index])
		view_p := linalg.matrix_mul_vector(view, [4]f32{world.x, world.y, world.z, 1})
		if view_p.z > -scene.NEAR do return
		screen, depth, ok := project(vp, world, target.w, target.h)
		if !ok || depth <= 0 do return
		if screen.x < -1 || screen.x > f32(target.w) || screen.y < -1 || screen.y > f32(target.h) do return
		cx := int(math.floor(screen.x))
		cy := int(math.floor(screen.y))
		inv_depth := 1 / depth
		for oy in -3 ..= 3 do for ox in -3 ..= 3 do mesh_edit_put(target, cx + ox, cy + oy, inv_depth, outline_colour, !xray)
		for oy in -2 ..= 2 do for ox in -2 ..= 2 {
			if ox >= -1 && ox <= 1 && oy >= -1 && oy <= 1 do continue
			mesh_edit_put(target, cx + ox, cy + oy, inv_depth, colour, !xray)
		}
		for oy in -1 ..= 1 do for ox in -1 ..= 1 do mesh_edit_put(target, cx + ox, cy + oy, inv_depth, point_colour, !xray)
	case .Edge:
		if index >= len(mesh.corners) do return
		vp := viewport_matrix(s, f32(target.w) / f32(target.h))
		view := scene.camera_view(s.camera)
		for face in mesh.faces {
			first := int(face.first)
			count := int(face.count)
			if count < 2 || first < 0 || first + count > len(mesh.corners) do continue
			if index < first || index >= first + count do continue
			next := first + (index - first + 1) % count
			c0 := mesh.corners[index]
			c1 := mesh.corners[next]
			if int(c0.vertex) >= len(mesh.positions) || int(c1.vertex) >= len(mesh.positions) do return
			a := mesh_edit_world_point(node, mesh.positions[int(c0.vertex)])
			b := mesh_edit_world_point(node, mesh.positions[int(c1.vertex)])
			mesh_edit_world_line(target, vp, view, a, b, outline_colour, 4, !xray)
			mesh_edit_world_line(target, vp, view, a, b, colour, 2, !xray)
			return
		}
	case .Face:
		if index >= len(mesh.faces) do return
		faces := [1]int{index}
		draw_mesh_faces_tint(target, s, node, faces[:], colour, xray, 0.45)
		// A dark outline keeps a pale hovered face visible on a light surface.
		f := mesh.faces[index]
		if int(f.first) + int(f.count) <= len(mesh.corners) && f.count >= 3 {
			vp := viewport_matrix(s, f32(target.w) / f32(target.h))
			view := scene.camera_view(s.camera)
			for k in 0 ..< f.count {
				c0 := mesh.corners[int(f.first) + int(k)]
				c1 := mesh.corners[int(f.first) + int((k + 1) % f.count)]
				if int(c0.vertex) >= len(mesh.positions) || int(c1.vertex) >= len(mesh.positions) do continue
				a := mesh_edit_world_point(node, mesh.positions[int(c0.vertex)])
				b := mesh_edit_world_point(node, mesh.positions[int(c1.vertex)])
				mesh_edit_world_line(target, vp, view, a, b, outline_colour, 2, !xray)
			}
		}
	}
}
