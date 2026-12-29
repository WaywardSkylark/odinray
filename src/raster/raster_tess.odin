// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "core:math/linalg"
import "core:simd"
import "core:time"
import "src:maths"
import "src:scene"
import "src:texture"

add_tri :: proc(out: []World_Tri, count: ^int, tri: World_Tri) {
	if count^ >= len(out) do return
	out[count^] = tri
	count^ += 1
}

flat_tri :: proc(a, b, c, normal, color: maths.Vec3, two_sided: bool) -> World_Tri {
	return World_Tri{a = a, b = b, c = c, normal = normal, c0 = color, c1 = color, c2 = color, two_sided = two_sided, pattern_base = color}
}

smooth_tri :: proc(a, b, c, normal, c0, c1, c2: maths.Vec3) -> World_Tri {
	return World_Tri{a = a, b = b, c = c, normal = normal, c0 = c0, c1 = c1, c2 = c2}
}

push_quad :: proc(out: []World_Tri, count: ^int, a, b, c, d: maths.Vec3, normal: maths.Vec3, color: maths.Vec3, s: ^scene.Scene, node: ^scene.Node, lights: Point_Lights) {
	shaded := shade_node_lit(s, lights, node, normal, node.xform.position)
	add_tri(out, count, flat_tri(a, b, c, normal, shaded, false))
	add_tri(out, count, flat_tri(a, c, d, normal, shaded, false))
}

push_cap :: proc(out: []World_Tri, count: ^int, n: ^scene.Node, y, radius: f32, segments: int, normal: maths.Vec3, color: maths.Vec3, s: ^scene.Scene, lights: Point_Lights) {
	// The cap is one n-gon face in the mesh, so a fan from its first ring vertex draws
	// segments - 2 triangles, the same number mesh_face_triangles makes of it.
	first := local_point(n, {radius, y, 0}, 1)
	shaded := shade_node_lit(s, lights, n, normal, n.xform.position)
	for i in 1 ..< segments - 1 {
		a1 := math.PI * 2 * f32(i) / f32(segments)
		a2 := math.PI * 2 * f32(i + 1) / f32(segments)
		p1 := local_point(n, {radius * math.cos(a1), y, radius * math.sin(a1)}, 1)
		p2 := local_point(n, {radius * math.cos(a2), y, radius * math.sin(a2)}, 1)
		add_tri(out, count, flat_tri(first, p1, p2, normal, shaded, false))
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

material_transmissive :: proc(s: ^scene.Scene, id: scene.Material_ID) -> bool {
	return int(id) < len(s.materials) && s.materials[id].transmission > 1e-5
}

// Build one terrain cell's 0, 1 or 2 triangles into out (which must have room for the triangles
// it writes).  Both the full tessellation and the partial cache update use this so every field
// is filled identically.
@(private)
heightfield_cell_triangles :: proc(
	s: ^scene.Scene, n: ^scene.Node, sh: scene.Heightfield,
	resx, resz, stride: int, dx, dz: f32,
	pattern: scene.Pattern, pattern_base: maths.Vec3, pattern_pixel: bool,
	transmissive: bool, i, j: int, out: []World_Tri, lights: Point_Lights,
) -> (built: int) {
	ix0 := min(i * stride, resx - 1)
	ix1 := min(ix0 + stride, resx - 1)
	iz0 := min(j * stride, resz - 1)
	iz1 := min(iz0 + stride, resz - 1)
	if ix1 <= ix0 || iz1 <= iz0 do return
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
	l00 := maths.Vec3{(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h00, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}
	l10 := maths.Vec3{(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h10, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}
	l01 := maths.Vec3{(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h01, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}
	l11 := maths.Vec3{(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h11, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}
	c00 := shade_node_local_lit(s, lights, n, n00, p00, l00)
	c10 := shade_node_local_lit(s, lights, n, n10, p10, l10)
	c01 := shade_node_local_lit(s, lights, n, n01, p01, l01)
	c11 := shade_node_local_lit(s, lights, n, n11, p11, l11)
	{
		tri := smooth_tri(p00, p10, p11, maths.normalize(n00 + n10 + n11), c00, c10, c11)
		tri.node = u32(n.id)
		tri.material = n.material
		tri.pattern = pattern
		tri.pattern_base = pattern_base
		tri.pattern_pixel = pattern_pixel
		tri.transmissive = transmissive
		if built < len(out) do out[built] = tri
		built += 1
	}
	{
		tri := smooth_tri(p00, p11, p01, maths.normalize(n00 + n11 + n01), c00, c11, c01)
		tri.node = u32(n.id)
		tri.material = n.material
		tri.pattern = pattern
		tri.pattern_base = pattern_base
		tri.pattern_pixel = pattern_pixel
		tri.transmissive = transmissive
		if built < len(out) do out[built] = tri
		built += 1
	}
	return
}

shape_triangles :: proc(s: ^scene.Scene, n: ^scene.Node) -> int {
	return scene.node_shape_triangles(s, n)
}

ensure_triangles :: proc(t: ^Target, needed: int) {
	if len(t.tris) > needed do return   // one spare: changed_things_update writes past a part to see it grow
	delete(t.tris)
	capacity := max(needed + 1, 1024)
	t.tris = make([]World_Tri, capacity)
}

mesh_face_normal :: proc(m: ^scene.Mesh, f: scene.Mesh_Face) -> maths.Vec3 {
	if f.count < 3 do return {}
	// All corners count, so a face whose first three lie on one line is still drawn.
	return scene.mesh_face_direction(m^, scene.mesh_points(m^), f)
}

// One tessellation procedure per shape; adding a shape means another case here and nothing else.
tessellate_node :: proc(s: ^scene.Scene, n: ^scene.Node, t: ^Target, out: []World_Tri, count: ^int, lights: Point_Lights) {
	if n.hidden do return
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return
	start := count^
	switch sh in shape {
	case scene.Sphere:
		SEG, RING := scene.shape_detail_counts(shape, scene.shape_detail_segments(n.detail))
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
				if j > 0 do add_tri(out, count, smooth_tri(v00, v10, v01, face, shade_node_lit(s, lights, n, n00, v00), shade_node_lit(s, lights, n, n10, v10), shade_node_lit(s, lights, n, n01, v01)))
				if j < RING - 1 do add_tri(out, count, smooth_tri(v01, v10, v11, face, shade_node_lit(s, lights, n, n01, v01), shade_node_lit(s, lights, n, n10, v10), shade_node_lit(s, lights, n, n11, v11)))
			}
		}
	case scene.Plane:
		h := f32(100000)   // effectively infinite; a finite edge bends the horizon near the sides
		v00 := local_point(n, {-h, 0, -h}, 1)
		v01 := local_point(n, { h, 0, -h}, 1)
		v10 := local_point(n, {-h, 0,  h}, 1)
		v11 := local_point(n, { h, 0,  h}, 1)
		pn := local_normal(n, maths.Vec3{0, 1, 0})
		// One colour for the whole plane: a lamp near its middle would light all of it, so lamps
		// are left out. shortcut: no lamp pools on plane floors in the viewport; split the plane
		// into a grid to show them.
		glows: Point_Lights
		for i in 0 ..< lights.count do if !lights.items[i].is_lamp {
			glows.items[glows.count] = lights.items[i]
			glows.count += 1
		}
		glows.glows = lights.glows
		col := shade_node_lit(s, glows, n, pn, n.xform.position)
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
		push_quad(out, count, x0, x1, x2, x3, local_normal(n, {0, 0, -1}), col, s, n, lights)
		push_quad(out, count, x4, x7, x6, x5, local_normal(n, {0, 0, 1}), col, s, n, lights)
		push_quad(out, count, x0, x4, x5, x1, local_normal(n, {0, -1, 0}), col, s, n, lights)
		push_quad(out, count, x3, x2, x6, x7, local_normal(n, {0, 1, 0}), col, s, n, lights)
		push_quad(out, count, x0, x3, x7, x4, local_normal(n, {-1, 0, 0}), col, s, n, lights)
		push_quad(out, count, x1, x5, x6, x2, local_normal(n, {1, 0, 0}), col, s, n, lights)
	case scene.Cylinder:
		SEG, _ := scene.shape_detail_counts(shape, scene.shape_detail_segments(n.detail))
		col := material_color(s, n.material)
		top := local_normal(n, {0, 1, 0})
		bottom := local_normal(n, {0, -1, 0})
		push_cap(out, count, n, sh.height * 0.5, sh.radius, SEG, top, col, s, lights)
		push_cap(out, count, n, -sh.height * 0.5, sh.radius, SEG, bottom, col, s, lights)
		for i in 0 ..< SEG {
			a0 := math.PI * 2 * f32(i) / f32(SEG)
			a1 := math.PI * 2 * f32(i + 1) / f32(SEG)
			p00 := local_point(n, {sh.radius * math.cos(a0), -sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p01 := local_point(n, {sh.radius * math.cos(a1), -sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			p10 := local_point(n, {sh.radius * math.cos(a0),  sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p11 := local_point(n, {sh.radius * math.cos(a1),  sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			n00 := local_normal(n, {math.cos(a0), 0, math.sin(a0)})
			n01 := local_normal(n, {math.cos(a1), 0, math.sin(a1)})
			c00 := shade_node_lit(s, lights, n, n00, p00)
			c01 := shade_node_lit(s, lights, n, n01, p01)
			face := maths.normalize(maths.cross(p01 - p00, p11 - p00))
			if maths.dot(face, n00) < 0 do face = -face
			add_tri(out, count, smooth_tri(p00, p01, p11, face, c00, c01, c01))
			add_tri(out, count, smooth_tri(p00, p11, p10, face, c00, c01, c00))
		}
	case scene.Torus:
		SEG, RING := scene.shape_detail_counts(shape, scene.shape_detail_segments(n.detail))
		col := material_color(s, n.material)
		for j in 0 ..< SEG {
			u0 := math.PI * 2 * f32(j) / f32(SEG)
			u1 := math.PI * 2 * f32(j + 1) / f32(SEG)
			for i in 0 ..< RING {
				v0 := math.PI * 2 * f32(i) / f32(RING)
				v1 := math.PI * 2 * f32(i + 1) / f32(RING)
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
				c00 := shade_node_lit(s, lights, n, n00, p00)
				c01 := shade_node_lit(s, lights, n, n01, p01)
				c10 := shade_node_lit(s, lights, n, n10, p10)
				c11 := shade_node_lit(s, lights, n, n11, p11)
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
		dx := sh.size.x / f32(resx - 1)
		dz := sh.size.z / f32(resz - 1)
		pattern, base, pattern_pixel := material_pattern(s, n.material)
		transmissive := material_transmissive(s, n.material)
		for j in 0 ..< nz {
			for i in 0 ..< nx {
				remaining := out[count^:]
				built := heightfield_cell_triangles(s, n, sh, resx, resz, stride, dx, dz,
					pattern, base, pattern_pixel, transmissive, i, j, remaining, lights)
				count^ += min(built, len(remaining))
			}
		}
	case scene.Mesh_Ref:
		m := scene.find_mesh(s, sh.mesh)
		if m == nil do break
		mesh_start := count^
		// Smooth points average the face normals of the smooth faces that meet there.
		point_n: []maths.Vec3
		if len(m.positions) > 0 {
			point_n = make([]maths.Vec3, len(m.positions))
			for f in m.faces {
				if !f.smooth || f.count < 3 do continue
				fn := mesh_face_normal(m, f)
				for k in 0 ..< f.count do point_n[m.corners[int(f.first) + int(k)].vertex] += fn
			}
			for &v in point_n do if maths.length(v) > 1e-9 do v = maths.normalize(v)
		}
		group_tex, masks := mesh_group_textures(t, m, sh.mesh)
		// Game light: a mesh with baked light is drawn in it alone, as the game does; one without
		// keeps the usual preview
		light_tex: ^Mesh_Group_Tex
		bright_tex: []^Mesh_Group_Tex
		if s.render_mode == .Game_Light && m.lightmap != "" do light_tex, bright_tex = mesh_light_texture(t, m, sh.mesh)
		pts := scene.mesh_points(m^)
		// Prelit (corner colours): the light is baked in, so the material is drawn unlit through it.
		prelit := scene.mesh_has_colors(m^)
		max_tris := 0
		for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
		tri_buf := make([]u32, max_tris * 3)
		defer delete(tri_buf)
		look := n^   // the thing as each face wears it
		for f in m.faces {
			if f.count < 3 do continue
			fn := mesh_face_normal(m, f)
			if maths.length(fn) < 1e-9 do continue
			face_n := local_normal(n, fn)
			look.material = scene.face_material(n, m, int(f.group))
			tn := scene.mesh_face_triangles(m^, pts, f, tri_buf)
			face_tex: ^Mesh_Group_Tex
			if int(f.group) < len(group_tex) do face_tex = group_tex[f.group]
			for ti in 0 ..< tn {
				ci := [3]int{int(tri_buf[ti * 3]), int(tri_buf[ti * 3 + 1]), int(tri_buf[ti * 3 + 2])}
				pw: [3]maths.Vec3
				nw: [3]maths.Vec3
				uvs, luvs: [3][2]f32
				for j in 0 ..< 3 {
					c := m.corners[ci[j]]
					pw[j] = local_point(n, pts[c.vertex], 1)
					uvs[j] = c.uv
					luvs[j] = c.light_uv
					ln := point_n[c.vertex] if f.smooth else fn
					if maths.length(ln) < 1e-9 do ln = fn
					nw[j] = local_normal(n, ln)
				}
				face := maths.normalize(maths.cross(pw[1] - pw[0], pw[2] - pw[0]))
				if maths.dot(face, face_n) < 0 do face = -face
				tri: World_Tri
				if light_tex != nil {
					// the material's own colour, unlit: the baked light is all the light there is
					base := maths.Vec3{0.8, 0.8, 0.8}
					if int(look.material) < len(s.materials) do base = s.materials[look.material].color
					tri = flat_tri(pw[0], pw[1], pw[2], face, base, false)
					tri.light = light_tex
					if int(f.group) < len(bright_tex) do tri.bright = bright_tex[f.group]
					tri.luv0, tri.luv1, tri.luv2 = luvs[0], luvs[1], luvs[2]
				} else if prelit {
					base := material_color(s, look.material)
					tri = smooth_tri(pw[0], pw[1], pw[2], face,
						base * scene.corner_color(m.corners[ci[0]]),
						base * scene.corner_color(m.corners[ci[1]]),
						base * scene.corner_color(m.corners[ci[2]]))
				} else if f.smooth {
					tri = smooth_tri(pw[0], pw[1], pw[2], face,
						shade_node_lit(s, lights, &look, nw[0], pw[0]),
						shade_node_lit(s, lights, &look, nw[1], pw[1]),
						shade_node_lit(s, lights, &look, nw[2], pw[2]))
					// Seen from behind (a lathe outline turning back out), it is lit as its front would be.
					tri.back_lit = true
					tri.b0 = shade_node_lit(s, lights, &look, -nw[0], pw[0])
					tri.b1 = shade_node_lit(s, lights, &look, -nw[1], pw[1])
					tri.b2 = shade_node_lit(s, lights, &look, -nw[2], pw[2])
				} else {
					c := shade_node_lit(s, lights, &look, face_n, pw[0])
					tri = flat_tri(pw[0], pw[1], pw[2], face, c, false)
					tri.back_lit = true
					tri.b0 = shade_node_lit(s, lights, &look, -face_n, pw[0])
					tri.b1, tri.b2 = tri.b0, tri.b0
				}
				tri.tex = face_tex
				if light_tex == nil && !prelit && int(f.group) < len(masks) && masks[f.group] != nil {
					tri.mask = masks[f.group]
					tri.n0, tri.n1, tri.n2 = (nw[0] if f.smooth else face_n), (nw[1] if f.smooth else face_n), (nw[2] if f.smooth else face_n)
				}
				tri.material = look.material
				// an imported level shows its glass only in Game light; a model has no such light and always does
				if (light_tex != nil || m.lightmap == "") && int(f.group) < len(m.group_opacity) do tri.glass_opacity = m.group_opacity[f.group]
				tri.uv0, tri.uv1, tri.uv2 = uvs[0], uvs[1], uvs[2]
				add_tri(out, count, tri)
			}
		}
		for i in mesh_start ..< count^ {
			out[i].two_sided = true
			out[i].back_dark = out[i].glass_opacity == 0   // the games draw glass alike from both sides
		}
		delete(point_n)
	case scene.Cone:
		SEG, _ := scene.shape_detail_counts(shape, scene.shape_detail_segments(n.detail))
		col := material_color(s, n.material)
		bottom := local_normal(n, {0, -1, 0})
		push_cap(out, count, n, -sh.height * 0.5, sh.radius, SEG, bottom, col, s, lights)
		apex := local_point(n, {0, sh.height * 0.5, 0}, 1)
		n_apex := local_normal(n, {0, 1, 0})
		c_apex := shade_node_lit(s, lights, n, n_apex, apex)
		for i in 0 ..< SEG {
			a0 := math.PI * 2 * f32(i) / f32(SEG)
			a1 := math.PI * 2 * f32(i + 1) / f32(SEG)
			p00 := local_point(n, {sh.radius * math.cos(a0), -sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p01 := local_point(n, {sh.radius * math.cos(a1), -sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			n00 := local_normal(n, {math.cos(a0) * sh.height, sh.radius, math.sin(a0) * sh.height})
			n01 := local_normal(n, {math.cos(a1) * sh.height, sh.radius, math.sin(a1) * sh.height})
			face := maths.normalize(maths.cross(p01 - p00, apex - p00))
			if maths.dot(face, n00) < 0 do face = -face
			add_tri(out, count, smooth_tri(p00, p01, apex, face,
				shade_node_lit(s, lights, n, n00, p00), shade_node_lit(s, lights, n, n01, p01), c_apex))
		}
	}
	pattern: scene.Pattern
	base: maths.Vec3
	pixel: bool
	_, is_mesh := shape.(scene.Mesh_Ref)
	for i in start ..< count^ {
		out[i].node = u32(n.id)
		if !is_mesh do out[i].material = n.material
		if i == start || out[i].material != out[i - 1].material do pattern, base, pixel = material_pattern(s, out[i].material)
		out[i].pattern = pattern
		out[i].pattern_base = base
		out[i].pattern_pixel = pixel || out[i].mask != nil
		if n.reference {
			out[i].c0 *= REFERENCE_DIM
			out[i].c1 *= REFERENCE_DIM
			out[i].c2 *= REFERENCE_DIM
		}
	}
}

// Local shape point -> world. Rotation is a quaternion, then scale, then position.
local_point :: proc(n: ^scene.Node, p: maths.Vec3, radius: f32) -> maths.Vec3 {
	q := n.xform.rotation
	v := linalg.quaternion_mul_vector3(q, p * (radius * n.xform.scale))
	return v + n.xform.position
}

// The picture for every group of a mesh, loaded through texture.load_mesh_group once per
// mesh version (keyed by mesh id, so camera moves and repeated draws do not reload).  Each
// group keeps its ^Texture and a linear-light copy for fast perspective-correct sampling.
mesh_group_textures :: proc(t: ^Target, m: ^scene.Mesh, mesh_id: scene.Mesh_ID) -> (groups, masks: []^Mesh_Group_Tex) {
	set: ^Mesh_Textures
	for &old in t.tex_cache {
		if old.mesh != mesh_id do continue
		if old.version == m.version && len(old.groups) == len(m.groups) do return old.groups, old.masks
		if set == nil do set = &old
	}
	if set == nil {
		append(&t.tex_cache, Mesh_Textures{})
		set = &t.tex_cache[len(t.tex_cache) - 1]
	}
	delete(set.groups)
	delete(set.masks)
	delete(set.bright)
	set^ = {mesh = mesh_id, version = m.version, groups = make([]^Mesh_Group_Tex, len(m.groups)), masks = make([]^Mesh_Group_Tex, len(m.group_mask))}
	for g in 0 ..< len(m.groups) {
		tex, ok, _ := texture.load_mesh_group(m, g, view = m.groups[g] != scene.TILES_GROUP)
		if ok do set.groups[g] = cached_group_tex(t, tex, m.groups[g] == scene.TILES_GROUP)
	}
	for &mask, g in set.masks do if tex := texture.load_mesh_mask(m, g); tex != nil do mask = cached_group_tex(t, tex, raw = true)
	return set.groups, set.masks
}

// A mesh's lightmap, kept with its group pictures (so one load per mesh version); call after
// mesh_group_textures, which makes the entry.
mesh_light_texture :: proc(t: ^Target, m: ^scene.Mesh, mesh_id: scene.Mesh_ID) -> (light: ^Mesh_Group_Tex, bright: []^Mesh_Group_Tex) {
	for &set in t.tex_cache {
		if set.mesh != mesh_id || set.version != m.version do continue
		if set.light == nil {
			if tex, ok, _ := texture.texture_load(m.lightmap); ok do set.light = cached_group_tex(t, tex, whole = true)
			delete(set.bright)
			set.bright = make([]^Mesh_Group_Tex, len(m.group_fullbright))
			for uri, g in m.group_fullbright {
				if uri == "" do continue
				if tex, ok, _ := texture.texture_load(uri); ok do set.bright[g] = cached_group_tex(t, tex, whole = true)
			}
		}
		return set.light, set.bright
	}
	return nil, nil
}

// The view's copies of the pictures take 16 bytes a pixel. While all of them together are more
// than VIEW_TEXELS_MAX pixels, the biggest are kept at half their size, down to VIEW_SIDE_MIN a
// side; renders read the pictures themselves, at full size.
VIEW_TEXELS_MAX :: 16 << 20   // 256 MB
VIEW_SIDE_MIN :: 256

// The size of the view's copy of a w x h picture when no side may be longer than `side` (0: any).
@(private)
view_copy_size :: proc(w, h, side: int, whole: bool) -> (int, int) {
	w, h := w, h
	if side > 0 && !whole do for max(w, h) > side do w, h = max(w / 2, 1), max(h / 2, 1)
	return w, h
}

cached_group_tex :: proc(t: ^Target, tex: ^texture.Texture, sharp := false, whole := false, raw := false) -> ^Mesh_Group_Tex {
	g: ^Mesh_Group_Tex
	for old in t.tex_groups do if old.tex == tex && old.raw == raw {
		old.sharp = sharp
		if old.version == tex.version && (old.whole || !(sharp || whole)) do return old
		g = old   // painted since, or needed whole now: refill the copy in place
		break
	}
	started := time.tick_now()
	defer t.texture_ns += i64(time.tick_since(started))
	if g == nil {
		g = new(Mesh_Group_Tex)
		append(&t.tex_groups, g)
	}
	g.tex = tex
	g.sharp, g.raw = sharp, raw
	g.whole = g.whole || sharp || whole || tex.painted
	for {
		total := 0
		for each in t.tex_groups {
			w, h := view_copy_size(each.tex.width, each.tex.height, t.tex_side, each.whole)
			total += w * h
		}
		if total <= VIEW_TEXELS_MAX || t.tex_side == VIEW_SIDE_MIN do break
		t.tex_side = t.tex_side / 2 if t.tex_side > 0 else texture.MAX_DIMENSION / 2
	}
	for each in t.tex_groups {
		w, h := view_copy_size(each.tex.width, each.tex.height, t.tex_side, each.whole)
		if each == g || each.w != w || each.h != h do each.w, each.h, each.stale = w, h, true
	}
	g.version = tex.version
	return g
}

// What the view's copies take, in bytes: of one picture, or of all (nil).
view_copy_bytes :: proc(t: ^Target, tex: ^texture.Texture = nil) -> (bytes: int) {
	for g in t.tex_groups do if tex == nil || g.tex == tex do bytes += len(g.linear) * size_of(simd.f32x4)
	return
}

// Fill the copies whose size or picture changed, once their sizes are settled.
fill_group_textures :: proc(t: ^Target) {
	started := time.tick_now()
	defer t.texture_ns += i64(time.tick_since(started))
	stale := make([dynamic]^Mesh_Group_Tex, context.temp_allocator)
	for g in t.tex_groups do if g.stale do append(&stale, g)
	if len(stale) == 0 do return
	for g in stale {   // here, not in the workers: their allocator is another one
		g.pw, g.ph = g.w + 2, g.h + 2
		delete(g.linear)
		g.linear = make([]simd.f32x4, g.pw * g.ph)
	}
	parallel(len(stale), raw_data(stale), proc(data: rawptr, i: int) {
		g := (cast([^]^Mesh_Group_Tex)data)[i]
		group_tex_fill(g, g.w, g.h)
		g.stale = false
	})
}

// Fill a copy at w x h (linear has the room), each pixel the mean of those of the picture it covers.
@(private)
group_tex_fill :: proc(g: ^Mesh_Group_Tex, w, h: int) {
	tex := g.tex
	g.fw, g.fh = f32(w), f32(h)
	pix := tex.pixels
	for y in 0 ..< h {
		y0, y1 := y * tex.height / h, (y + 1) * tex.height / h
		for x in 0 ..< w {
			x0, x1 := x * tex.width / w, (x + 1) * tex.width / w
			sum: simd.f32x4
			for sy in y0 ..< y1 do for sx in x0 ..< x1 {
				b := (sy * tex.width + sx) * 4
				if b + 3 >= len(pix) do continue
				if g.raw {
					sum += simd.f32x4{f32(pix[b]), f32(pix[b + 1]), f32(pix[b + 2]), f32(pix[b + 3])} / 255
					continue
				}
				sum += simd.f32x4{srgb_to_linear(f32(pix[b])), srgb_to_linear(f32(pix[b + 1])), srgb_to_linear(f32(pix[b + 2])), 1}
			}
			n := f32((x1 - x0) * (y1 - y0))
			g.linear[(y + 1) * g.pw + x + 1] = sum / simd.f32x4{n, n, n, n}
		}
	}
	// the border: the opposite edge, wrapped
	if w <= 0 || h <= 0 do return
	for y in 1 ..= h {
		row := g.linear[y * g.pw:][:g.pw]
		row[0], row[w + 1] = row[w], row[1]
	}
	copy(g.linear[:g.pw], g.linear[h * g.pw:][:g.pw])
	copy(g.linear[(h + 1) * g.pw:][:g.pw], g.linear[g.pw:][:g.pw])
}

fast_texture_sample :: #force_inline proc(tex: ^Mesh_Group_Tex, uv: [2]f32) -> maths.Vec3 #no_bounds_check {
	return texel_rgb(fast_texel_sample(tex, uv))
}

fast_texel_sample :: #force_inline proc(tex: ^Mesh_Group_Tex, uv: [2]f32) -> simd.f32x4 #no_bounds_check {
	w, h := tex.w, tex.h
	if w <= 0 || h <= 0 do return {1, 1, 1, 1}
	u := uv.x
	if u < 0 || u >= 1 do u -= math.floor(u)
	v := uv.y
	if v < 0 || v >= 1 do v -= math.floor(v)
	if tex.sharp {   // the texel the point is in, unblended
		return tex.linear[(min(int(v * tex.fh), tex.h - 1) + 1) * tex.pw + min(int(u * tex.fw), tex.w - 1) + 1]
	}
	x := u * tex.fw - 0.5
	y := v * tex.fh - 0.5
	xi := int(x)
	if f32(xi) > x do xi -= 1
	yi := int(y)
	if f32(yi) > y do yi -= 1
	fx := x - f32(xi)
	fy := y - f32(yi)
	row0 := (yi + 1) * tex.pw + xi + 1
	row1 := row0 + tex.pw
	pix := tex.linear
	c00 := pix[row0]
	c10 := pix[row0 + 1]
	c01 := pix[row1]
	c11 := pix[row1 + 1]
	f1x := 1 - fx
	f1y := 1 - fy
	return (c00 * f1x + c10 * fx) * f1y + (c01 * f1x + c11 * fx) * fy
}

@(private = "file")
texel_rgb :: #force_inline proc(c: simd.f32x4) -> maths.Vec3 { return {simd.extract(c, 0), simd.extract(c, 1), simd.extract(c, 2)} }

hu32 :: proc(h: u64, v: u32) -> u64 { return (h ~ u64(v)) * 0x100000001B3 }

hstr :: proc(h: u64, s: string) -> u64 {
	r := hu32(h, u32(len(s)))
	for i in 0 ..< len(s) do r = hu32(r, u32(s[i]))
	return r
}

hf32 :: proc(h: u64, v: f32) -> u64 { return hu32(h, transmute(u32)v) }

hvec :: proc(h: u64, v: maths.Vec3) -> u64 {
	r := h
	for c in v do r = hf32(r, c)
	return r
}

hxf :: proc(h: u64, x: scene.Transform) -> u64 {
	r := hvec(h, x.position)
	r = hf32(r, x.rotation.x)
	r = hf32(r, x.rotation.y)
	r = hf32(r, x.rotation.z)
	r = hf32(r, x.rotation.w)
	return hvec(r, x.scale)
}

scene_signature_impl :: proc(s: ^scene.Scene, static_terrain: bool) -> u64 {
	h := shared_signature(s)
	for &n in s.nodes do h = node_signature(h, s, &n, static_terrain)
	return h
}

// What every thing's colours depend on.
@(private)
shared_signature :: proc(s: ^scene.Scene) -> u64 {
	h: u64 = 1469598103934665603
	h = hu32(h, u32(s.render_mode))
	h = hu32(h, u32(scene.cel_bands(s.sky)))   // the cartoon look changes every shaded corner
	for &m in s.materials {
		h = hvec(h, m.color); h = hf32(h, m.roughness); h = hf32(h, m.metal)
		h = hf32(h, m.ior); h = hf32(h, m.transmission); h = hvec(h, m.emission)
		h = hu32(h, u32(m.pattern.kind)); h = hvec(h, m.pattern.color_b); h = hvec(h, m.pattern.color_c)
		h = hf32(h, m.pattern.scale); h = hf32(h, m.pattern.low)
		h = hf32(h, m.pattern.high); h = hf32(h, m.pattern.slope); h = hu32(h, m.pattern.picture)
		for &n in m.graph.nodes[:m.graph.count] {
			p := n.pattern
			h = hu32(h, u32(n.kind)); h = hu32(h, u32(p.kind)); h = hvec(h, p.color_b); h = hvec(h, p.color_c)
			h = hf32(h, p.scale); h = hf32(h, p.low); h = hf32(h, p.high); h = hf32(h, p.slope); h = hu32(h, p.picture)
			for input in n.inputs { h = hu32(h, u32(input.node)); h = hvec(h, input.value) }
		}
		if m.graph.count > 0 do for from in m.graph.out do h = hu32(h, u32(from))
	}
	for l in s.lights { h = hvec(h, l.dir); h = hvec(h, l.color) }
	h = hvec(h, s.sky.top); h = hvec(h, s.sky.horizon)
	return h
}

@(private)
node_signature :: proc(h: u64, s: ^scene.Scene, n: ^scene.Node, static_terrain: bool) -> u64 {
	h := h
	h = hu32(h, u32(n.id))
	h = hu32(h, u32(n.parent))
	h = hu32(h, u32(n.hidden))
	h = hu32(h, u32(n.reference))
	h = hu32(h, u32(scene.shape_detail_segments(n.detail)))
	h = hu32(h, u32(n.material))
	h = hstr(h, n.tag)
	h = hxf(h, n.xform)
	if shape, ok := n.kind.(scene.Shape); ok {
		switch sh in shape {
		case scene.Sphere: h = hu32(h, 1)
		case scene.Box: h = hu32(h, 2)
		case scene.Cylinder: h = hu32(h, 3)
		case scene.Torus: h = hu32(h, 4)
		case scene.Cone: h = hu32(h, 8)
		case scene.Plane: h = hu32(h, 5)
		case scene.Heightfield: h = hu32(h, 6)
		case scene.Mesh_Ref: h = hu32(h, 7)
		}
		switch sh in shape {
		case scene.Sphere: h = hf32(h, sh.radius)
		case scene.Box: h = hvec(h, sh.size)
		case scene.Cylinder: h = hf32(h, sh.radius); h = hf32(h, sh.height)
		case scene.Torus: h = hf32(h, sh.major); h = hf32(h, sh.minor)
		case scene.Cone: h = hf32(h, sh.radius); h = hf32(h, sh.height)
		case scene.Plane:
		case scene.Heightfield:
			h = hu32(h, u32(sh.res[0])); h = hu32(h, u32(sh.res[1])); h = hvec(h, sh.size)
			h = hu32(h, u32(sh.seed)); h = hf32(h, sh.roughness)
			if !static_terrain {
				if sh.version > 0 {
					h = hu32(h, u32(sh.version))
					h = hu32(h, u32(sh.version >> 32))
				} else {
					for sample in sh.samples do h = hf32(h, sample)
				}
			}
		case scene.Mesh_Ref:
			h = hu32(h, u32(sh.mesh))
			if m := scene.find_mesh(s, sh.mesh); m != nil {
				h = hu32(h, u32(m.version))
				h = hu32(h, u32(m.version >> 32))
				h = hu32(h, u32(m.shown))
				for tag in m.tags {
					h = hstr(h, tag.name)
					h = hu32(h, u32(len(tag.frames)))
					for frame in tag.frames {
						h = hvec(h, frame.origin)
						for axis in frame.axis do h = hvec(h, axis)
					}
				}
			}
		}
	}
	if op, is_op := n.kind.(scene.CSG_Op); is_op do h = hu32(h, u32(op) + 10)
	if _, is_group := n.kind.(scene.Group); is_group do h = hu32(h, 20)
	if _, is_player := n.kind.(scene.Player_Start); is_player do h = hu32(h, 21)
	if _, is_pad := n.kind.(scene.Jump_Pad); is_pad do h = hu32(h, 23)
	if _, is_tele := n.kind.(scene.Teleporter); is_tele do h = hu32(h, 24)
	if _, is_arrival := n.kind.(scene.Arrival); is_arrival do h = hu32(h, 25)
	if lamp, is_lamp := n.kind.(scene.Lamp); is_lamp {   // lamps light the vertex colours
		h = hu32(h, 26)
		h = hvec(h, lamp.color); h = hf32(h, lamp.brightness); h = hf32(h, lamp.radius); h = hf32(h, lamp.spot)
	}
	h = hu32(h, u32(scene.link_target(n^)))
	if item, is_item := n.kind.(scene.Item); is_item {
		h = hu32(h, 22)
		h = hu32(h, u32(item.kind))
	}
	return h
}

scene_signature :: proc(s: ^scene.Scene) -> u64 {
	return scene_signature_impl(s, false)
}

@(private)
scene_static_signature :: proc(s: ^scene.Scene) -> u64 {
	return scene_signature_impl(s, true)
}

scene_has_metal :: proc(s: ^scene.Scene) -> bool {
	for &m in s.materials do if material_is_metal(&m) do return true
	for m in s.meshes do if scene.mesh_has_finish(m) do return true
	return false
}

tessellate_scene_node :: proc(
	s: ^scene.Scene, index: int, parent: scene.Transform, ghost: bool,
	t: ^Target, out: []World_Tri, count: ^int, lights: Point_Lights,
) {
	n := s.nodes[index]
	if n.hidden do return
	xf := scene.node_place(s, &n, parent)
	shape, is_shape := n.kind.(scene.Shape)
	if is_shape {
		node := n
		node.xform = xf
		start := count^
		tessellate_node(s, &node, t, out, count, lights)
		for i in start ..< count^ {
			out[i].ghost = ghost
			out[i].transmissive = material_transmissive(s, out[i].material) || out[i].glass_opacity > 0
		}
		// Children of a shape (such as a node attached to one of its mesh tags) sit under
		// the shape's world transform.
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			tessellate_scene_node(s, ci, xf, ghost, t, out, count, lights)
		}
		return
	}
	if _, is_op := n.kind.(scene.CSG_Op); is_op {
		child_index := 0
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			child_ghost := ghost
			switch n.kind.(scene.CSG_Op) {
			case .Difference: if child_index > 0 do child_ghost = true
			case .Intersection: child_ghost = true
			case .Union:
			}
			tessellate_scene_node(s, ci, xf, child_ghost, t, out, count, lights)
			child_index += 1
		}
		return
	}
	if _, is_group := n.kind.(scene.Group); is_group {
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			tessellate_scene_node(s, ci, xf, ghost, t, out, count, lights)
		}
	}
}

@(private)
node_has_children :: proc(s: ^scene.Scene, id: scene.Node_ID) -> bool {
	for n in s.nodes do if n.parent == id do return true
	return false
}

@(private)
terrain_clear_node_dirty :: proc(s: ^scene.Scene, index: int) {
	if index < 0 || index >= len(s.nodes) do return
	if _, ok := scene.as_heightfield(s.nodes[index]); !ok do return
	kind_ptr := &s.nodes[index].kind
	shape_ptr := &kind_ptr.(scene.Shape)
	switch &hf in shape_ptr^ {
	case scene.Heightfield:
		if hf.dirty do scene.terrain_dirty_clear(&hf)
	case scene.Sphere, scene.Box, scene.Cylinder, scene.Torus, scene.Plane, scene.Mesh_Ref, scene.Cone:
	}
}

@(private)
terrain_clear_all_dirty :: proc(s: ^scene.Scene) {
	for i in 0 ..< len(s.nodes) {
		if _, ok := scene.as_heightfield(s.nodes[i]); ok {
			terrain_clear_node_dirty(s, i)
		}
	}
}

@(private)
scene_has_dirty_terrain :: proc(s: ^scene.Scene) -> bool {
	for n in s.nodes {
		if hf, ok := scene.as_heightfield(n); ok && hf.dirty do return true
	}
	return false
}

@(private)
hf_cache_clear :: proc(t: ^Target) {
	for hf in t.hf_cache do delete(hf.cells)
	clear(&t.hf_cache)
}

// Per-cell triangle offsets for a terrain, computed from the same zero-height skipping rules as
// heightfield_cell_triangles.  Used when the cache entries are rebuilt.
@(private)
heightfield_fill_cells :: proc(sh: scene.Heightfield, stride, nx, nz: int, cells: []Hf_Cell) -> (total: int) {
	offset := 0
	for j in 0 ..< nz {
		for i in 0 ..< nx {
			ix0 := min(i * stride, sh.res[0] - 1)
			ix1 := min(ix0 + stride, sh.res[0] - 1)
			iz0 := min(j * stride, sh.res[1] - 1)
			iz1 := min(iz0 + stride, sh.res[1] - 1)
			built := 0
			if ix1 > ix0 && iz1 > iz0 do built = 2   // every cell is drawn, flat ones too, as the raytracer does
			cells[j * nx + i] = Hf_Cell{tri_start = offset, tri_count = built}
			offset += built
		}
	}
	return offset
}

@(private)
rebuild_scene_cache :: proc(t: ^Target, s: ^scene.Scene, sig, static_sig: u64, lights: Point_Lights) -> int {
	needed := 0
	for &n in s.nodes {
		if !n.reference {
			needed += shape_triangles(s, &n)
			continue
		}
		// Reference shapes are drawn dimmed but left out of the title-bar count, so count
		// their triangles for the buffer here.
		shown := n
		shown.reference = false
		needed += shape_triangles(s, &shown)
	}
	ensure_triangles(t, needed)
	hf_cache_clear(t)
	t.cache_partial_ok = true
	for n in s.nodes {
		if _, is_hf := scene.as_heightfield(n); is_hf {
			if n.parent != 0 || node_has_children(s, n.id) do t.cache_partial_ok = false
		}
	}
	count := 0
	clear(&t.things)
	sigs := thing_signatures(s)
	t.things_shared = things_shared_signature(s, lights)
	for ni in 0 ..< len(s.nodes) {
		n := &s.nodes[ni]
		if n.parent != 0 do continue
		start := count
		tessellate_scene_node(s, ni, scene.IDENTITY, false, t, t.tris, &count, lights)
		append(&t.things, Thing_Cache{n.id, sigs[ni], start, count - start})
		hf, is_hf := scene.as_heightfield(n^)
		if !is_hf do continue
		entry := Hf_Cache{node = n.id, version = hf.version}
		if !n.hidden {
			resx, resz := hf.res[0], hf.res[1]
			if resx >= 2 && resz >= 2 && len(hf.samples) >= resx * resz {
				stride := heightfield_stride(hf)
				nx, nz := heightfield_cells(hf, stride)
				entry.stride = stride
				entry.nx, entry.nz = nx, nz
				entry.tri_start = start
				if nx > 0 && nz > 0 {
					entry.cells = make([]Hf_Cell, nx * nz)
					total := heightfield_fill_cells(hf, stride, nx, nz, entry.cells)
					entry.tri_count = total
					has_children := node_has_children(s, n.id)
					entry.partial_ok = !has_children && start + total <= count
					if !has_children && start + total != count do entry.partial_ok = false
				}
			}
		}
		append(&t.hf_cache, entry)
	}
	terrain_clear_all_dirty(s)
	t.cache_sig = sig
	t.cache_static_sig = static_sig
	t.cache_count = count
	t.cache_ready = true
	return count
}

// Each top-level node's signature with everything under it, by its place in s.nodes; in the
// temporary memory.
@(private)
thing_signatures :: proc(s: ^scene.Scene) -> []u64 {
	sigs := make([]u64, len(s.nodes), context.temp_allocator)
	at := make(map[scene.Node_ID]int, context.temp_allocator)
	for n, i in s.nodes do at[n.id] = i
	for &n, i in s.nodes {
		top := i
		for _ in 0 ..< len(s.nodes) {
			up, ok := at[s.nodes[top].parent]
			if s.nodes[top].parent == 0 || !ok do break
			top = up
		}
		sigs[top] = node_signature(sigs[top], s, &n, false)
	}
	return sigs
}

@(private)
things_shared_signature :: proc(s: ^scene.Scene, lights: Point_Lights) -> u64 {
	h := shared_signature(s)
	h = hu32(h, u32(lights.count)); h = hu32(h, u32(lights.glows))
	for i in 0 ..< lights.count {
		l := lights.items[i]
		h = hvec(h, l.pos); h = hvec(h, l.color); h = hvec(h, l.aim); h = hu32(h, u32(l.is_lamp))
		h = hf32(h, l.lamp.radius); h = hf32(h, l.lamp.spot)
	}
	return h
}

// Make the triangles of only the top-level things that changed, in place. False when that can't
// be done (what all share changed, a thing came or went, or has another number of triangles, or
// is terrain, which has its own way): the whole cache must be made again.
@(private)
changed_things_update :: proc(t: ^Target, s: ^scene.Scene, sig, static_sig: u64, lights: Point_Lights) -> bool {
	if !t.cache_ready || t.things_shared != things_shared_signature(s, lights) do return false
	sigs := thing_signatures(s)
	k := 0
	for n, i in s.nodes {
		if n.parent != 0 do continue
		if k >= len(t.things) || t.things[k].node != n.id do return false
		if _, is_hf := scene.as_heightfield(n); is_hf && t.things[k].sig != sigs[i] do return false
		k += 1
	}
	if k != len(t.things) do return false
	k = 0
	for ni in 0 ..< len(s.nodes) {
		if s.nodes[ni].parent != 0 do continue
		th := &t.things[k]
		k += 1
		if th.sig == sigs[ni] do continue
		if !thing_colour(t, s, ni, th, lights) do return false
		th.sig = sigs[ni]
	}
	t.cache_sig, t.cache_static_sig = sig, static_sig
	return true
}

// Make one top-level thing's triangles again in their place. False when it has another number of them now.
@(private)
thing_colour :: proc(t: ^Target, s: ^scene.Scene, index: int, th: ^Thing_Cache, lights: Point_Lights) -> bool {
	count := 0
	end := th.start + th.count
	spare := t.tris[end]   // one place more, to see it needs more than it had
	tessellate_scene_node(s, index, scene.IDENTITY, false, t, t.tris[th.start:end + 1], &count, lights)
	t.tris[end] = spare
	return count == th.count
}

// Try to refresh only the dirty terrain cells in the cached triangle buffer.  Returns false when
// anything about the request is unsafe, leaving the caller to rebuild the whole scene cache.
@(private)
partial_heightfield_update :: proc(t: ^Target, s: ^scene.Scene, lights: Point_Lights) -> bool {
	if !t.cache_ready || !t.cache_partial_ok do return false
	if len(t.hf_cache) == 0 do return false
	entry_idx := 0
	for ni in 0 ..< len(s.nodes) {
		node := &s.nodes[ni]
		if node.parent != 0 do continue
		hf, is_hf := scene.as_heightfield(node^)
		if !is_hf do continue
		if entry_idx >= len(t.hf_cache) do return false
		entry := &t.hf_cache[entry_idx]
		entry_idx += 1
		if entry.node != node.id do return false
		// An unsculpted terrain's samples are only tracked by the full signature; if the full
		// signature differed we cannot tell where an untouched version-0 terrain changed.
		if hf.version == 0 && !hf.dirty do return false
		changed := hf.version != entry.version || hf.dirty
		if !changed do continue
		if !entry.partial_ok do return false
		if !hf.dirty do return false
		minx, maxx := hf.dirty_min[0], hf.dirty_max[0]
		minz, maxz := hf.dirty_min[1], hf.dirty_max[1]
		if minx > maxx || minz > maxz do return false
		resx, resz := hf.res[0], hf.res[1]
		if resx < 2 || resz < 2 || len(hf.samples) < resx * resz do return false
		stride := heightfield_stride(hf)
		nx, nz := heightfield_cells(hf, stride)
		if stride != entry.stride || nx != entry.nx || nz != entry.nz do return false
		if len(entry.cells) != nx * nz do return false
		pad := stride + 1
		dx0 := clamp(minx, 0, resx - 1)
		dx1 := clamp(maxx, 0, resx - 1)
		dz0 := clamp(minz, 0, resz - 1)
		dz1 := clamp(maxz, 0, resz - 1)
		ex0 := max(dx0 - pad, 0)
		ex1 := min(dx1 + pad, resx - 1)
		ez0 := max(dz0 - pad, 0)
		ez1 := min(dz1 + pad, resz - 1)
		i0 := clamp(ex0 / stride, 0, nx - 1)
		i1 := clamp(ex1 / stride, 0, nx - 1)
		j0 := clamp(ez0 / stride, 0, nz - 1)
		j1 := clamp(ez1 / stride, 0, nz - 1)
		node_copy := node^
		node_copy.xform = scene.node_place(s, node, scene.IDENTITY)
		pattern, base, pattern_pixel := material_pattern(s, node.material)
		transmissive := material_transmissive(s, node.material)
		dx := hf.size.x / f32(resx - 1)
		dz := hf.size.z / f32(resz - 1)
		for j in j0 ..= j1 {
			for i in i0 ..= i1 {
				cell := entry.cells[j * nx + i]
				scratch: [2]World_Tri
				built := heightfield_cell_triangles(s, &node_copy, hf, resx, resz, stride, dx, dz,
					pattern, base, pattern_pixel, transmissive, i, j, scratch[:], lights)
				if built != cell.tri_count do return false
				if cell.tri_start < 0 || cell.tri_start + built > len(t.tris) do return false
				for k in 0 ..< built {
					if node_copy.reference {
						scratch[k].c0 *= REFERENCE_DIM
						scratch[k].c1 *= REFERENCE_DIM
						scratch[k].c2 *= REFERENCE_DIM
					}
					t.tris[cell.tri_start + k] = scratch[k]
				}
			}
		}
		entry.version = hf.version
		terrain_clear_node_dirty(s, ni)
	}
	if entry_idx != len(t.hf_cache) do return false
	return true
}
