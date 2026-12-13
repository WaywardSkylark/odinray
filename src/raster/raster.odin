// SPDX-License-Identifier: MIT
// The software viewport: tessellates simple shapes, clips them at the near plane and fills them.
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

// Pixels are 0x00RRGGBB, row by row from the top. Depth is 1/view-distance: larger is nearer.
Target :: struct {
	w, h:  int,
	color: []u32,
	depth: []f32,
	sky:  []u32,     // cached sky for a still camera
	sky_key: u64,
	sky_valid: bool,
	ids: []u32,       // node id of the pixel in font, 0 for sky
	tris: []World_Tri,
	triangles_submitted: int,
	triangles_drawn: int,
	triangles_saved: int,
}

target_make :: proc(w, h: int) -> Target {
	return Target{
		w = w,
		h = h,
		color = make([]u32, w * h),
		depth = make([]f32, w * h),
		sky = make([]u32, w * h),
		ids = make([]u32, w * h),
		tris = make([]World_Tri, 1024),
	}
}

target_destroy :: proc(t: ^Target) {
	delete(t.color)
	delete(t.depth)
	delete(t.sky)
	delete(t.ids)
	delete(t.tris)
}

Vec2 :: [2]f32
Tri_Vertex :: struct { p: maths.Vec3, w: f32, color: maths.Vec3 }
World_Tri :: struct {
	a, b, c: maths.Vec3,
	normal:  maths.Vec3,
	c0, c1, c2: maths.Vec3,
	two_sided: bool,
	node: u32,
}

MAX_POLY :: 8
TILE :: 32
AMBIENT :: 0.16

// The sky is a smooth gradient: 512 steps of it, rebuilt when the sky colours change.
SKY_LUT: [512]u32
SKY_TOP, SKY_HORIZON: maths.Vec3
SKY_READY: bool

fast_inv_sqrt :: proc(x: f32) -> f32 {
	// One Newton step from the usual bit trick; the sky is smooth enough for it.
	i := transmute(u32)x
	i = 0x5f3759df - (i >> 1)
	y := transmute(f32)i
	return y * (1.5 - 0.5 * x * y * y)
}

sky_table_build :: proc(s: ^scene.Scene) {
	if !SKY_READY || SKY_TOP != s.sky.top || SKY_HORIZON != s.sky.horizon {
		for i in 0 ..< 512 {
			t := f32(i) / 511
			SKY_LUT[i] = maths.pack_rgb(s.sky.horizon + (s.sky.top - s.sky.horizon) * t)
		}
		SKY_TOP = s.sky.top; SKY_HORIZON = s.sky.horizon
		SKY_READY = true
	}
}

add_tri :: proc(out: []World_Tri, count: ^int, tri: World_Tri) {
	if count^ >= len(out) do return
	out[count^] = tri
	count^ += 1
}

local_normal :: proc(n: ^scene.Node, v: maths.Vec3) -> maths.Vec3 {
	// Normals are inverse-transformed by scale, then rotated.
	inv := maths.Vec3{
		1 / (n.xform.scale.x if math.abs(n.xform.scale.x) > 1e-9 else 1),
		1 / (n.xform.scale.y if math.abs(n.xform.scale.y) > 1e-9 else 1),
		1 / (n.xform.scale.z if math.abs(n.xform.scale.z) > 1e-9 else 1),
	}
	return maths.normalize(linalg.quaternion_mul_vector3(n.xform.rotation, v * inv))
}

shade :: proc(s: ^scene.Scene, color, normal: maths.Vec3) -> maths.Vec3 {
	light := maths.Vec3{0, 1, 0}
	light_col := maths.Vec3{1, 1, 1}
	if len(s.lights) > 0 {
		light = s.lights[0].dir
		light_col = s.lights[0].color
	}
	d := max(maths.dot(normal, light), 0)
	return color * (maths.Vec3{AMBIENT, AMBIENT, AMBIENT} + light_col * d)
}

flat_tri :: proc(a, b, c, normal, color: maths.Vec3, two_sided: bool) -> World_Tri {
	return {a, b, c, normal, color, color, color, two_sided, 0}
}

smooth_tri :: proc(a, b, c, normal, c0, c1, c2: maths.Vec3) -> World_Tri {
	return {a, b, c, normal, c0, c1, c2, false, 0}
}

push_quad :: proc(out: []World_Tri, count: ^int, a, b, c, d: maths.Vec3, normal: maths.Vec3, color: maths.Vec3, s: ^scene.Scene) {
	shaded := shade(s, color, normal)
	add_tri(out, count, flat_tri(a, b, c, normal, shaded, false))
	add_tri(out, count, flat_tri(a, c, d, normal, shaded, false))
}

push_cap :: proc(out: []World_Tri, count: ^int, n: ^scene.Node, y, radius: f32, normal: maths.Vec3, color: maths.Vec3, s: ^scene.Scene) {
	centre := local_point(n, {0, y, 0}, 1)
	prev := local_point(n, {radius, y, 0}, 1)
	for i in 1 ..= 24 {
		angle := math.PI * 2 * f32(i) / 24
		next := local_point(n, {radius * math.cos(angle), y, radius * math.sin(angle)}, 1)
		add_tri(out, count, flat_tri(centre, prev, next, normal, shade(s, color, normal), false))
		prev = next
	}
}

heightfield_stride :: proc(hf: scene.Heightfield) -> int {
	if hf.res[0] < 2 || hf.res[1] < 2 do return 1
	for stride in 1 ..< max(hf.res[0], hf.res[1]) {
		nx := (hf.res[0] - 1 + stride - 1) / stride
		nz := (hf.res[1] - 1 + stride - 1) / stride
		if nx * nz * 2 <= 20000 do return stride
	}
	return max(hf.res[0], hf.res[1])
}

heightfield_cells :: proc(hf: scene.Heightfield, stride: int) -> (nx, nz: int) {
	nx = (hf.res[0] - 1 + stride - 1) / stride
	nz = (hf.res[1] - 1 + stride - 1) / stride
	return
}

heightfield_height :: proc(hf: scene.Heightfield, ix, iz: int) -> f32 {
	x := clamp(ix, 0, hf.res[0] - 1)
	z := clamp(iz, 0, hf.res[1] - 1)
	return hf.samples[z * hf.res[0] + x] * hf.size.y
}

heightfield_slope :: proc(hf: scene.Heightfield, ix, iz: int, dx, dz: f32) -> (gx, gz: f32) {
	if ix <= 0 {
		gx = (heightfield_height(hf, 1, iz) - heightfield_height(hf, 0, iz)) / dx
	} else if ix >= hf.res[0] - 1 {
		gx = (heightfield_height(hf, hf.res[0] - 1, iz) - heightfield_height(hf, hf.res[0] - 2, iz)) / dx
	} else {
		gx = (heightfield_height(hf, ix + 1, iz) - heightfield_height(hf, ix - 1, iz)) / (2 * dx)
	}
	if iz <= 0 {
		gz = (heightfield_height(hf, ix, 1) - heightfield_height(hf, ix, 0)) / dz
	} else if iz >= hf.res[1] - 1 {
		gz = (heightfield_height(hf, ix, hf.res[1] - 1) - heightfield_height(hf, ix, hf.res[1] - 2)) / dz
	} else {
		gz = (heightfield_height(hf, ix, iz + 1) - heightfield_height(hf, ix, iz - 1)) / (2 * dz)
	}
	return
}

shape_triangles :: proc(n: ^scene.Node) -> int {
	if n.hidden do return 0
	shape, ok := n.kind.(scene.Shape)
	if !ok do return 0
	switch sh in shape {
	case scene.Sphere: return 24 * 16 * 2
	case scene.Plane: return 2
	case scene.Box: return 6 * 2
	case scene.Cylinder: return 24 * 2 + 2 * 24
	case scene.Torus: return 24 * 12 * 2
	case scene.Heightfield:
		if sh.res[0] < 2 || sh.res[1] < 2 do return 0
		nx, nz := heightfield_cells(sh, heightfield_stride(sh))
		return nx * nz * 2
	case scene.Mesh_Ref: return 0
	}
	return 0
}


ensure_triangles :: proc(t: ^Target, needed: int) {
	if len(t.tris) >= needed do return
	delete(t.tris)
	capacity := max(needed, 1024)
	t.tris = make([]World_Tri, capacity)
}

// One tessellation procedure per shape; adding a shape means another case here and nothing else.
tessellate_node :: proc(s: ^scene.Scene, n: ^scene.Node, t: ^Target, out: []World_Tri, count: ^int) {
	if n.hidden do return
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return
	start := count^
	switch sh in shape {
	case scene.Sphere:
		SEG, RING :: 24, 16
		for j in 0 ..< RING {
			t0 := math.PI * f32(j) / f32(RING)
			t1 := math.PI * f32(j + 1) / f32(RING)
			for i in 0 ..< SEG {
				p0 := math.PI * 2 * f32(i) / f32(SEG)
				p1 := math.PI * 2 * f32(i + 1) / f32(SEG)
				v00 := local_point(n, {math.sin(t0) * math.cos(p0), math.cos(t0), math.sin(t0) * math.sin(p0)}, sh.radius)
				v01 := local_point(n, {math.sin(t0) * math.cos(p1), math.cos(t0), math.sin(t0) * math.sin(p1)}, sh.radius)
				v10 := local_point(n, {math.sin(t1) * math.cos(p0), math.cos(t1), math.sin(t1) * math.sin(p0)}, sh.radius)
				v11 := local_point(n, {math.sin(t1) * math.cos(p1), math.cos(t1), math.sin(t1) * math.sin(p1)}, sh.radius)
				// Unit-sphere normals at each corner; the inverse scale happens in local_normal.
				n00 := local_normal(n, {math.sin(t0) * math.cos(p0), math.cos(t0), math.sin(t0) * math.sin(p0)})
				n01 := local_normal(n, {math.sin(t0) * math.cos(p1), math.cos(t0), math.sin(t0) * math.sin(p1)})
				n10 := local_normal(n, {math.sin(t1) * math.cos(p0), math.cos(t1), math.sin(t1) * math.sin(p0)})
				n11 := local_normal(n, {math.sin(t1) * math.cos(p1), math.cos(t1), math.sin(t1) * math.sin(p1)})
				col := material_color(s, n.material)
				face := maths.cross(v10 - v00, v01 - v00)
				if maths.length(face) < 1e-9 do face = maths.cross(v10 - v01, v11 - v01)
				face = maths.normalize(face)
				if maths.dot(face, n00) < 0 do face = -face
				add_tri(out, count, smooth_tri(v00, v10, v01, face,
					shade(s, col, n00), shade(s, col, n10), shade(s, col, n01)))
				add_tri(out, count, smooth_tri(v01, v10, v11, face,
					shade(s, col, n01), shade(s, col, n10), shade(s, col, n11)))
			}
		}
	case scene.Plane:
		h := f32(100000)   // effectively infinite; a finite edge bends the horizon near the sides
		v00 := local_point(n, {-h, 0, -h}, 1)
		v01 := local_point(n, { h, 0, -h}, 1)
		v10 := local_point(n, {-h, 0,  h}, 1)
		v11 := local_point(n, { h, 0,  h}, 1)
		pn := local_normal(n, maths.Vec3{0, 1, 0})
		col := shade(s, material_color(s, n.material), pn)
		add_tri(out, count, flat_tri(v00, v10, v01, pn, col, true))
		add_tri(out, count, flat_tri(v01, v10, v11, pn, col, true))
	case scene.Box:
		h := sh.size * 0.5
		x0 := local_point(n, {-h.x, -h.y, -h.z}, 1)
		x1 := local_point(n, { h.x, -h.y, -h.z}, 1)
		x2 := local_point(n, { h.x,  h.y, -h.z}, 1)
		x3 := local_point(n, {-h.x,  h.y, -h.z}, 1)
		x4 := local_point(n, {-h.x, -h.y,  h.z}, 1)
		x5 := local_point(n, { h.x, -h.y,  h.z}, 1)
		x6 := local_point(n, { h.x,  h.y,  h.z}, 1)
		x7 := local_point(n, {-h.x,  h.y,  h.z}, 1)
		col := material_color(s, n.material)
		push_quad(out, count, x0, x1, x2, x3, local_normal(n, {0, 0, -1}), col, s)
		push_quad(out, count, x4, x7, x6, x5, local_normal(n, {0, 0, 1}), col, s)
		push_quad(out, count, x0, x4, x5, x1, local_normal(n, {0, -1, 0}), col, s)
		push_quad(out, count, x3, x2, x6, x7, local_normal(n, {0, 1, 0}), col, s)
		push_quad(out, count, x0, x3, x7, x4, local_normal(n, {-1, 0, 0}), col, s)
		push_quad(out, count, x1, x5, x6, x2, local_normal(n, {1, 0, 0}), col, s)
	case scene.Cylinder:
		col := material_color(s, n.material)
		top := local_normal(n, {0, 1, 0})
		bottom := local_normal(n, {0, -1, 0})
		push_cap(out, count, n, sh.height * 0.5, sh.radius, top, col, s)
		push_cap(out, count, n, -sh.height * 0.5, sh.radius, bottom, col, s)
		for i in 0 ..< 24 {
			a0 := math.PI * 2 * f32(i) / 24
			a1 := math.PI * 2 * f32(i + 1) / 24
			p00 := local_point(n, {sh.radius * math.cos(a0), -sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p01 := local_point(n, {sh.radius * math.cos(a1), -sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			p10 := local_point(n, {sh.radius * math.cos(a0),  sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p11 := local_point(n, {sh.radius * math.cos(a1),  sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			n00 := local_normal(n, {math.cos(a0), 0, math.sin(a0)})
			n01 := local_normal(n, {math.cos(a1), 0, math.sin(a1)})
			c00 := shade(s, col, n00)
			c01 := shade(s, col, n01)
			face := maths.normalize(maths.cross(p01 - p00, p11 - p00))
			if maths.dot(face, n00) < 0 do face = -face
			add_tri(out, count, smooth_tri(p00, p01, p11, face, c00, c01, c01))
			add_tri(out, count, smooth_tri(p00, p11, p10, face, c00, c01, c00))
		}
	case scene.Torus:
		col := material_color(s, n.material)
		for j in 0 ..< 24 {
			u0 := math.PI * 2 * f32(j) / 24
			u1 := math.PI * 2 * f32(j + 1) / 24
			for i in 0 ..< 12 {
				v0 := math.PI * 2 * f32(i) / 12
				v1 := math.PI * 2 * f32(i + 1) / 12
				r0 := sh.major + sh.minor * math.cos(v0)
				r1 := sh.major + sh.minor * math.cos(v1)
				y0 := sh.minor * math.sin(v0)
				y1 := sh.minor * math.sin(v1)
				p00 := local_point(n, {r0 * math.cos(u0), y0, r0 * math.sin(u0)}, 1)
				p01 := local_point(n, {r1 * math.cos(u0), y1, r1 * math.sin(u0)}, 1)
				p10 := local_point(n, {r0 * math.cos(u1), y0, r0 * math.sin(u1)}, 1)
				p11 := local_point(n, {r1 * math.cos(u1), y1, r1 * math.sin(u1)}, 1)
				n00 := local_normal(n, {math.cos(v0) * math.cos(u0), math.sin(v0), math.cos(v0) * math.sin(u0)})
				n01 := local_normal(n, {math.cos(v1) * math.cos(u0), math.sin(v1), math.cos(v1) * math.sin(u0)})
				n10 := local_normal(n, {math.cos(v0) * math.cos(u1), math.sin(v0), math.cos(v0) * math.sin(u1)})
				n11 := local_normal(n, {math.cos(v1) * math.cos(u1), math.sin(v1), math.cos(v1) * math.sin(u1)})
				c00 := shade(s, col, n00)
				c01 := shade(s, col, n01)
				c10 := shade(s, col, n10)
				c11 := shade(s, col, n11)
				face := maths.normalize(maths.cross(p01 - p00, p11 - p00))
				if maths.dot(face, n00) < 0 do face = -face
				add_tri(out, count, smooth_tri(p00, p01, p11, face, c00, c01, c11))
				add_tri(out, count, smooth_tri(p00, p11, p10, face, c00, c11, c10))
			}
		}
	case scene.Heightfield:
		resx, resz := sh.res[0], sh.res[1]
		if resx < 2 || resz < 2 || len(sh.samples) < resx * resz do return
		stride := heightfield_stride(sh)
		nx, nz := heightfield_cells(sh, stride)
		col := material_color(s, n.material)
		dx := sh.size.x / f32(resx - 1)
		dz := sh.size.z / f32(resz - 1)
		for j in 0 ..< nz {
			iz0 := min(j * stride, resz - 1)
			iz1 := min(iz0 + stride, resz - 1)
			if iz1 <= iz0 do continue
			for i in 0 ..< nx {
				ix0 := min(i * stride, resx - 1)
				ix1 := min(ix0 + stride, resx - 1)
				if ix1 <= ix0 do continue
				h00 := heightfield_height(sh, ix0, iz0)
				h10 := heightfield_height(sh, ix1, iz0)
				h01 := heightfield_height(sh, ix0, iz1)
				h11 := heightfield_height(sh, ix1, iz1)
				p00 := local_point(n, {(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h00, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
				p10 := local_point(n, {(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h10, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
				p01 := local_point(n, {(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h01, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
				p11 := local_point(n, {(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h11, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
				gx00, gz00 := heightfield_slope(sh, ix0, iz0, dx, dz)
				gx10, gz10 := heightfield_slope(sh, ix1, iz0, dx, dz)
				gx01, gz01 := heightfield_slope(sh, ix0, iz1, dx, dz)
				gx11, gz11 := heightfield_slope(sh, ix1, iz1, dx, dz)
				n00 := local_normal(n, {-gx00, 1, -gz00})
				n10 := local_normal(n, {-gx10, 1, -gz10})
				n01 := local_normal(n, {-gx01, 1, -gz01})
				n11 := local_normal(n, {-gx11, 1, -gz11})
				c00 := shade(s, col, n00)
				c10 := shade(s, col, n10)
				c01 := shade(s, col, n01)
				c11 := shade(s, col, n11)
				if h00 == 0 && h10 == 0 && h11 == 0 {
					t.triangles_saved += 1
				} else {
					add_tri(out, count, smooth_tri(p00, p10, p11, maths.normalize(n00 + n10 + n11), c00, c10, c11))
				}
				if h00 == 0 && h11 == 0 && h01 == 0 {
					t.triangles_saved += 1
				} else {
					add_tri(out, count, smooth_tri(p00, p11, p01, maths.normalize(n00 + n11 + n01), c00, c11, c01))
				}
			}
		}
	case scene.Mesh_Ref:
	}
	for i in start ..< count^ do out[i].node = u32(n.id)
}

// Local shape point -> world. Rotation is a quaternion, then scale, then position.
local_point :: proc(n: ^scene.Node, p: maths.Vec3, radius: f32) -> maths.Vec3 {
	q := n.xform.rotation
	v := linalg.quaternion_mul_vector3(q, p * (radius * n.xform.scale))
	return v + n.xform.position
}

material_color :: proc(s: ^scene.Scene, id: scene.Material_ID) -> maths.Vec3 {
	i := int(id)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	return s.materials[i].color
}

viewport_matrix :: proc(s: ^scene.Scene, aspect: f32) -> maths.Mat4 {
	return linalg.matrix_mul(scene.camera_proj(s.camera, aspect), scene.camera_view(s.camera))
}

// A world point to screen and view depth. The camera ray and this use the same matrices.
project :: proc(vp: maths.Mat4, p: maths.Vec3, w, h: int) -> (Vec2, f32, bool) {
	clip := linalg.matrix_mul_vector(vp, [4]f32{p.x, p.y, p.z, 1})
	if clip.w <= 1e-6 do return {}, 0, false
	ndc := Vec2{clip.x / clip.w, clip.y / clip.w}
	// clip.w is the distance along the view, which is what the depth buffer holds.
	return { (ndc.x * 0.5 + 0.5) * f32(w), (0.5 - ndc.y * 0.5) * f32(h) }, clip.w, true
}

// Sutherland-Hodgman against the view-space near plane, then project the resulting fan.
draw_triangle :: proc(t: ^Target, vp: maths.Mat4, tri: World_Tri, s: ^scene.Scene, view: maths.Mat4) {
	// Closed shapes are culled before touching the clipper or any pixel.
	if !tri.two_sided && maths.dot(tri.normal, scene.camera_eye(s.camera) - tri.a) <= 0 do return
	t.triangles_drawn += 1
	poly: [MAX_POLY]Tri_Vertex
	n := 0
	pts := [3]maths.Vec3{tri.a, tri.b, tri.c}
	cols := [3]maths.Vec3{tri.c0, tri.c1, tri.c2}
	for i in 0 ..< 3 {
		a := pts[i]
		b := pts[(i + 1) % 3]
		ca := cols[i]
		cb := cols[(i + 1) % 3]
		va := linalg.matrix_mul_vector(view, [4]f32{a.x, a.y, a.z, 1})
		vb := linalg.matrix_mul_vector(view, [4]f32{b.x, b.y, b.z, 1})
		ain := va.z <= -scene.NEAR
		bin := vb.z <= -scene.NEAR
		if ain {
			poly[n] = Tri_Vertex{a, -va.z, ca}
			n += 1
			if n >= MAX_POLY do return
		}
		if ain != bin {
			k := (-scene.NEAR - va.z) / (vb.z - va.z)
			p := a + (b - a) * k
			poly[n] = Tri_Vertex{p, scene.NEAR, ca + (cb - ca) * k}
			n += 1
			if n >= MAX_POLY do return
		}
	}
	if n < 3 do return
	// Fan the convex clip polygon. Shade colours are interpolated across the screen triangle.
	for i in 1 ..< n - 1 {
		draw_projected(t, vp, poly[0], poly[i], poly[i + 1], tri.node)
	}
}

draw_projected :: proc(t: ^Target, vp: maths.Mat4, a, b, c: Tri_Vertex, node: u32) {
	pa, wa, oka := project(vp, a.p, t.w, t.h)
	pb, wb, okb := project(vp, b.p, t.w, t.h)
	pc, wc, okc := project(vp, c.p, t.w, t.h)
	if !oka || !okb || !okc || wa <= 0 || wb <= 0 || wc <= 0 do return
	area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
	if math.abs(area) < 1e-5 do return
	ca, cb, cc := a.color, b.color, c.color
	if area < 0 {
		pb, pc = pc, pb
		wb, wc = wc, wb
		cb, cc = cc, cb
	}
	col0 := maths.pack_rgb(ca)
	col1 := maths.pack_rgb(cb)
	col2 := maths.pack_rgb(cc)
	den := (pb.y - pc.y) * (pa.x - pc.x) + (pc.x - pb.x) * (pa.y - pc.y)
	ps := [3]Vec2{pa, pb, pc}
	ws := [3]f32{wa, wb, wc}
	miny := max(int(math.floor(min(pa.y, min(pb.y, pc.y)))), 0)
	maxy := min(int(math.ceil(max(pa.y, max(pb.y, pc.y)))), t.h - 1)
	if miny > maxy do return
	for y in miny ..= maxy {
		py := f32(y) + 0.5
		xs: [3]f32
		zs: [3]f32
		n := 0
		for e in 0 ..< 3 {
			p0 := ps[e]
			p1 := ps[(e + 1) % 3]
			w0 := ws[e]
			w1 := ws[(e + 1) % 3]
			lo := min(p0.y, p1.y)
			hi := max(p0.y, p1.y)
			if py < lo || py >= hi do continue
			k := (py - p0.y) / (p1.y - p0.y)
			xs[n] = p0.x + (p1.x - p0.x) * k
			zs[n] = 1 / w0 + (1 / w1 - 1 / w0) * k
			n += 1
		}
		if n < 2 do continue
		if xs[0] > xs[1] {
			xs[0], xs[1] = xs[1], xs[0]
			zs[0], zs[1] = zs[1], zs[0]
		}
		xa := max(int(math.ceil(xs[0] - 0.5)), 0)
		xb := min(int(math.floor(xs[1] - 0.5)), t.w - 1)
		if xa > xb do continue
		diw := (zs[1] - zs[0]) / max(xs[1] - xs[0], 1e-6)
		iw := zs[0] + (f32(xa) + 0.5 - xs[0]) * diw
		for x in xa ..= xb {
			i := y * t.w + x
			if iw > t.depth[i] {
				t.depth[i] = iw
				if col0 == col1 && col1 == col2 {
					t.color[i] = col0
				} else {
					px := f32(x) + 0.5
					w0 := ((pb.y - pc.y) * (px - pc.x) + (pc.x - pb.x) * (py - pc.y)) / den
					w1 := ((pc.y - pa.y) * (px - pc.x) + (pa.x - pc.x) * (py - pc.y)) / den
					w2 := 1 - w0 - w1
					r := int(f32((col0 >> 16) & 0xff) * w0 + f32((col1 >> 16) & 0xff) * w1 + f32((col2 >> 16) & 0xff) * w2)
					g := int(f32((col0 >> 8) & 0xff) * w0 + f32((col1 >> 8) & 0xff) * w1 + f32((col2 >> 8) & 0xff) * w2)
					b := int(f32(col0 & 0xff) * w0 + f32(col1 & 0xff) * w1 + f32(col2 & 0xff) * w2)
					t.color[i] = u32(clamp(r, 0, 255)) << 16 | u32(clamp(g, 0, 255)) << 8 | u32(clamp(b, 0, 255))
				}
				t.ids[i] = node
			}
			iw += diw
		}
	}
}

outline :: proc(t: ^Target, selected: scene.Node_ID) {
	want := u32(selected)
	bright := u32(0x00FFE040)
	for y in 0 ..< t.h {
		for x in 0 ..< t.w {
			i := y * t.w + x
			if t.ids[i] != want do continue
			edge := x == 0 || x == t.w - 1 || y == 0 || y == t.h - 1
			if !edge {
				edge = t.ids[i - 1] != want || t.ids[i + 1] != want ||
					t.ids[i - t.w] != want || t.ids[i + t.w] != want
			}
			if edge do t.color[i] = bright
		}
	}
}

Camera_Frame :: struct { eye, f, r, up: maths.Vec3, h, aspect: f32 }

camera_frame :: proc(c: scene.Camera, aspect: f32) -> Camera_Frame {
	eye := scene.camera_eye(c)
	f := maths.normalize(c.target - eye)
	r := maths.normalize(maths.cross(f, {0, 1, 0}))
	up := maths.cross(r, f)
	return {eye, f, r, up, math.tan(c.fov_y * 0.5), aspect}
}

// Same direction as scene.camera_ray, with the camera basis computed once for the whole picture.
sky_dir :: proc(cf: Camera_Frame, u, v: f32) -> maths.Vec3 {
	return maths.normalize(cf.f + cf.r * ((u * 2 - 1) * cf.h * cf.aspect) + cf.up * ((1 - v * 2) * cf.h))
}

sky_tile :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame, x0, y0, x1, y1: int) {
	for y in y0 ..< y1 {
		v := (f32(y) + 0.5) / f32(t.h)
		vy := (1 - v * 2) * cf.h
		// The sky is a smooth gradient; sample every fourth column and fill the run. Shapes are
		// still tested per pixel, and the copies keep the sky correct behind every pixel.
		for x := x0; x < x1; x += 4 {
			u := (f32(x) + 0.5) / f32(t.w)
			ux := (u * 2 - 1) * cf.h * cf.aspect
			dx := cf.f.x + cf.r.x * ux + cf.up.x * vy
			dy := cf.f.y + cf.r.y * ux + cf.up.y * vy
			dz := cf.f.z + cf.r.z * ux + cf.up.z * vy
			inv := fast_inv_sqrt(max(dx * dx + dy * dy + dz * dz, 1e-12))
			c := SKY_LUT[int(clamp(dy * inv, 0, 1) * 511 + 0.5)]
			t.color[y * t.w + x] = c
			t.depth[y * t.w + x] = 1 / scene.FAR
			t.ids[y * t.w + x] = 0
			for k in 1 ..< 4 {
				if x + k < x1 {
					t.color[y * t.w + x + k] = c
					t.depth[y * t.w + x + k] = 1 / scene.FAR
					t.ids[y * t.w + x + k] = 0
				}
			}
		}
	}
}

hash_u64 :: proc(hash: u64, v: u64) -> u64 { return (hash ~ v) * 0x100000001B3 }

camera_key :: proc(t: ^Target, s: ^scene.Scene) -> u64 {
	h: u64 = 1469598103934665603
	h = hash_u64(h, u64(t.w)); h = hash_u64(h, u64(t.h))
	for v in s.camera.target do h = hash_u64(h, u64(transmute(u32)v))
	yawpitch := [3]f32{s.camera.yaw, s.camera.pitch, s.camera.distance}
	for v in yawpitch do h = hash_u64(h, u64(transmute(u32)v))
	h = hash_u64(h, u64(transmute(u32)s.camera.fov_y))
	for v in s.sky.top do h = hash_u64(h, u64(transmute(u32)v))
	for v in s.sky.horizon do h = hash_u64(h, u64(transmute(u32)v))
	return h
}

// Draw the scene as its camera sees it. The sky is filled in screen tiles (the unit a thread pool
// can take later); the triangles are submitted once so a long ground edge is not revisited per tile.
draw :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID = 0) {
	sky_table_build(s)
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	view := scene.camera_view(s.camera)
	key := camera_key(t, s)
	if !t.sky_valid || key != t.sky_key {
		cf := camera_frame(s.camera, aspect)
		for ty := 0; ty < t.h; ty += TILE {
			for tx := 0; tx < t.w; tx += TILE {
				x1 := min(tx + TILE, t.w)
				y1 := min(ty + TILE, t.h)
				sky_tile(t, s, cf, tx, ty, x1, y1)
			}
		}
		copy(t.sky, t.color)
		t.sky_key = key
		t.sky_valid = true
	} else {
		copy(t.color, t.sky)
	}
	for &d in t.depth do d = 1 / scene.FAR
	for &id in t.ids do id = 0
	needed := 0
	visible := 0
	for &n in s.nodes {
		needed += shape_triangles(&n)
		if !n.hidden do visible += 1
	}
	ensure_triangles(t, needed)
	count := 0
	t.triangles_saved = 0
	for &n in s.nodes do tessellate_node(s, &n, t, t.tris, &count)
	t.triangles_submitted = count
	t.triangles_drawn = 0
	for i in 0 ..< count do draw_triangle(t, vp, t.tris[i], s, view)
	if selected != 0 do outline(t, selected)
}
