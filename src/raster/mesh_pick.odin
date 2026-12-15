// SPDX-License-Identifier: GPL-2.0-or-later
// Pixel picking for mesh nodes: which face, edge or point is under a viewport pixel.
//
// Picking uses the same camera as the viewport. Face picking casts the ray through the pixel
// centre against the mesh's world triangles (each n-gon fanned from its first corner). Edge and
// point picking project to pixels and take the nearest candidate within `radius` pixels.
//
// Face, edge and point picking apply Node.xform as the node's top-level transform; parent
// transforms are not followed.  UV picking uses the node's world transform, so parent and tag
// attachments are honoured.
package raster

import "core:math"
import "core:math/linalg"
import "src:scene"

// The mesh a node draws, or nil when the node is not a visible mesh.
@(private)
mesh_pick_mesh :: proc(s: ^scene.Scene, node: ^scene.Node) -> ^scene.Mesh {
	if s == nil || node == nil || node.hidden do return nil
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return nil
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return nil
	return scene.find_mesh(s, ref.mesh)
}

@(private)
mesh_pick_pixel_ok :: proc(px, py, w, h: int) -> bool {
	return w > 0 && h > 0 && px >= 0 && py >= 0 && px < w && py < h
}

// The centre of a pixel. This is the point `scene.camera_ray` looks through, so a projected
// point and a face pick for the same pixel agree.
@(private)
mesh_pick_center :: proc(px, py: int) -> Vec2 {
	return {f32(px) + 0.5, f32(py) + 0.5}
}

// Distance from p to segment a-b, and where along the segment the nearest point lies (0..1).
@(private)
mesh_pick_segment :: proc(p, a, b: Vec2) -> (dist2, t: f32) {
	ab := b - a
	denom := ab.x * ab.x + ab.y * ab.y
	if denom > 1e-12 {
		t = clamp(((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / denom, 0, 1)
	}
	q := a + ab * t
	d := p - q
	return d.x * d.x + d.y * d.y, t
}

@(private)
mesh_pick_same_edge :: proc(m: ^scene.Mesh, f: scene.Mesh_Face, k: int, va, vb: u32) -> bool {
	count := int(f.count)
	next := k + 1
	if next >= count do next = 0
	ga := m.corners[int(f.first) + k].vertex
	gb := m.corners[int(f.first) + next].vertex
	return (ga == va && gb == vb) || (ga == vb && gb == va)
}

// Index into Mesh.faces of the nearest face hit by the ray through the pixel centre, or -1.
// Both sides of a face may be hit; the nearest hit wins.
pick_mesh_face :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int) -> int {
	if !mesh_pick_pixel_ok(px, py, w, h) do return -1
	m := mesh_pick_mesh(s, node)
	if m == nil do return -1

	aspect := f32(w) / f32(h)
	ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), aspect)
	world := make([]scene.Vec3, len(m.positions), context.temp_allocator)
	for pos, i in m.positions do world[i] = local_point(node, pos, 1)
	best := -1
	best_t: f32
	max_tris := 0
	for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3, context.temp_allocator)
	for f, face_index in m.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(m.corners) do continue
		tn := scene.mesh_face_triangles(m^, m.positions[:], f, tri_buf)
		for ti in 0 ..< tn {
			a := m.corners[tri_buf[ti * 3]].vertex
			b := m.corners[tri_buf[ti * 3 + 1]].vertex
			c := m.corners[tri_buf[ti * 3 + 2]].vertex
			if int(a) >= len(m.positions) || int(b) >= len(m.positions) || int(c) >= len(m.positions) do continue
			t, _, _, hit := ray_triangle(ray.origin, ray.dir, world[int(a)], world[int(b)], world[int(c)])
			if hit && (best == -1 || t <= best_t) {   // on a tie the later face wins: a fresh Duplicate sits exactly on its original
				best = face_index
				best_t = t
			}
		}
	}
	return best
}

// The nearest triangle hit by the ray through the pixel centre, with its interpolated corner UV
// and the face's group index.  Face order, triangle fanning and the tie rule match pick_mesh_face;
// the node's full world transform (parent and tag attachments included) places the triangles.
pick_mesh_uv :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int) -> (uv: [2]f32, group: int, ok: bool) {
	hit: Uv_Hit
	hit, ok = pick_mesh_uv_hit(s, node, px, py, w, h)
	return hit.uv, hit.group if ok else -1, ok
}

// The triangle under a pixel: where on the picture, which group, and the triangle itself (world
// corners and their uvs), so a brush can measure how much picture one screen pixel covers there.
@(private)
Uv_Hit :: struct {
	uv:      [2]f32,
	group:   int,
	corners: [3]scene.Vec3,
	uvs:     [3][2]f32,
}

@(private)
pick_mesh_uv_hit :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int) -> (out: Uv_Hit, ok: bool) {
	if !mesh_pick_pixel_ok(px, py, w, h) do return {}, false
	m := mesh_pick_mesh(s, node)
	if m == nil do return {}, false

	aspect := f32(w) / f32(h)
	ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), aspect)
	xf := scene.node_world_xform(s, node)
	pts := scene.mesh_points(m^)   // the frame on show: a posed model is painted where it is drawn
	world := make([]scene.Vec3, len(pts), context.temp_allocator)
	for pos, i in pts {
		world[i] = linalg.quaternion_mul_vector3(xf.rotation, pos * xf.scale) + xf.position
	}
	best := -1
	best_t: f32
	max_tris := 0
	for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3, context.temp_allocator)
	for f, face_index in m.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(m.corners) do continue
		tn := scene.mesh_face_triangles(m^, pts, f, tri_buf)
		for ti in 0 ..< tn {
			ca := m.corners[tri_buf[ti * 3]]
			cb := m.corners[tri_buf[ti * 3 + 1]]
			cc := m.corners[tri_buf[ti * 3 + 2]]
			if int(ca.vertex) >= len(pts) || int(cb.vertex) >= len(pts) || int(cc.vertex) >= len(pts) do continue
			t, bu, bv, hit := ray_triangle(ray.origin, ray.dir, world[int(ca.vertex)], world[int(cb.vertex)], world[int(cc.vertex)])
			if hit && (best == -1 || t <= best_t) {   // on a tie the later face wins, as in pick_mesh_face
				best = face_index
				best_t = t
				bw := 1 - bu - bv
				out.uv = {
					ca.uv.x * bw + cb.uv.x * bu + cc.uv.x * bv,
					ca.uv.y * bw + cb.uv.y * bu + cc.uv.y * bv,
				}
				out.group = int(f.group)
				out.corners = {world[int(ca.vertex)], world[int(cb.vertex)], world[int(cc.vertex)]}
				out.uvs = {ca.uv, cb.uv, cc.uv}
			}
		}
	}
	if best == -1 do return {}, false
	return out, true
}

// UV pick for a brush whose pixel radius is `size_px`: the centre UV/group plus the UV radius
// that keeps the brush the same screen size.  The rays one pixel right and one pixel down are met
// with the hit triangle's own plane, so the scale is local and can never jump across a uv seam
// (measuring at a second pick `size_px` away did, and flooded the whole picture).  At grazing
// angles, or for `size_px <= 0`, it falls back to `fallback_radius_uv`.
pick_mesh_uv_radius :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h, size_px: int, fallback_radius_uv: f32) -> (uv: [2]f32, group: int, radius_uv: f32, ok: bool) {
	hit, found := pick_mesh_uv_hit(s, node, px, py, w, h)
	if !found do return {}, -1, fallback_radius_uv, false
	uv, group, radius_uv = hit.uv, hit.group, fallback_radius_uv
	if size_px <= 0 do return uv, group, radius_uv, true
	a, b, c := hit.corners[0], hit.corners[1], hit.corners[2]
	n := linalg.cross(b - a, c - a)
	n2 := linalg.dot(n, n)
	if n2 < 1e-20 do return uv, group, radius_uv, true
	aspect := f32(w) / f32(h)
	per_px: f32 = 0
	for d in ([2][2]f32{{1, 0}, {0, 1}}) {
		ray := scene.camera_ray(s.camera, (f32(px) + 0.5 + d.x) / f32(w), (f32(py) + 0.5 + d.y) / f32(h), aspect)
		denom := linalg.dot(ray.dir, n)
		if abs(denom) < 1e-6 * math.sqrt(n2) do return uv, group, radius_uv, true   // grazing: no stable scale
		p := ray.origin + ray.dir * (linalg.dot(a - ray.origin, n) / denom)
		wa := linalg.dot(linalg.cross(b - p, c - p), n) / n2
		wb := linalg.dot(linalg.cross(c - p, a - p), n) / n2
		wc := 1 - wa - wb
		duv := hit.uvs[0] * wa + hit.uvs[1] * wb + hit.uvs[2] * wc - uv
		per_px = max(per_px, linalg.length(duv))
	}
	if per_px > 1e-9 do radius_uv = min(per_px * f32(size_px), 0.5)
	return uv, group, radius_uv, true
}

// Index into Mesh.corners of the first corner of the nearest edge within `radius` pixels, or -1.
//
// An edge is a face's corner k to corner k+1 (the last wraps to the face's first). Its index is
// the Mesh.corners index of that first corner. A shared edge occurs once per face in Mesh.corners;
// it is deduplicated to the earliest such corner index, so every geometric edge has one index.
// Depth is the view depth at the point of the edge nearest the pixel.
pick_mesh_edge :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int, radius: int = 4) -> int {
	if radius < 0 || !mesh_pick_pixel_ok(px, py, w, h) do return -1
	m := mesh_pick_mesh(s, node)
	if m == nil do return -1

	vp := viewport_matrix(s, f32(w) / f32(h))
	pixel := mesh_pick_center(px, py)
	// Project every point once; edges then only read the cached screen positions.
	screens := make([]Vec2, len(m.positions), context.temp_allocator)
	depths := make([]f32, len(m.positions), context.temp_allocator)
	seen := make([]bool, len(m.positions), context.temp_allocator)
	for pos, i in m.positions {
		a, d, ok := project(vp, local_point(node, pos, 1), w, h)
		if ok {
			screens[i], depths[i], seen[i] = a, d, true
		}
	}
	best := -1
	best_depth: f32
	best_va, best_vb: u32
	// Find the nearest edge once.  Shared edges are not filtered during this scan: that
	// comparison is O(faces) per edge and made a click grow with faces squared.
	for f, face_index in m.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(m.corners) do continue
		for k in 0 ..< count {
			next := k + 1
			if next >= count do next = 0
			va := m.corners[first + k].vertex
			vb := m.corners[first + next].vertex
			if int(va) >= len(m.positions) || int(vb) >= len(m.positions) do continue
			if !seen[int(va)] || !seen[int(vb)] do continue
			sa := screens[int(va)]; sb := screens[int(vb)]
			// Cheap screen-box rejection before the segment projection/distance work.
			if max(sa.x, sb.x) < pixel.x - f32(radius) || min(sa.x, sb.x) > pixel.x + f32(radius) ||
			   max(sa.y, sb.y) < pixel.y - f32(radius) || min(sa.y, sb.y) > pixel.y + f32(radius) {
				continue
			}
			dist2, t := mesh_pick_segment(pixel, sa, sb)
			if dist2 > f32(radius) * f32(radius) do continue
			depth := depths[int(va)] + (depths[int(vb)] - depths[int(va)]) * t
			if best == -1 || depth < best_depth {
				best = first + k
				best_depth = depth
				best_va, best_vb = va, vb
			}
		}
	}
	if best == -1 do return -1
	// The two faces on an edge walk it opposite ways, so rounding can let either win; an edge
	// is always named by its earliest corner (Pick all and Shift+click rely on that).
	earliest := best
	for f in m.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(m.corners) do continue
		for k in 0 ..< count {
			if first + k < earliest && mesh_pick_same_edge(m, f, k, best_va, best_vb) do earliest = first + k
		}
	}
	return earliest
}

// Index into Mesh.positions of the nearest point within `radius` pixels, or -1.
pick_mesh_point :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int, radius: int = 4) -> int {
	if radius < 0 || !mesh_pick_pixel_ok(px, py, w, h) do return -1
	m := mesh_pick_mesh(s, node)
	if m == nil do return -1

	vp := viewport_matrix(s, f32(w) / f32(h))
	pixel := mesh_pick_center(px, py)
	limit := f32(radius) * f32(radius)
	best := -1
	best_depth: f32
	for pos, point_index in m.positions {
		screen, depth, ok := project(vp, local_point(node, pos, 1), w, h)
		if !ok do continue
		dx := screen.x - pixel.x
		dy := screen.y - pixel.y
		if dx * dx + dy * dy > limit do continue
		if best == -1 || depth < best_depth {
			best = point_index
			best_depth = depth
		}
	}
	return best
}
