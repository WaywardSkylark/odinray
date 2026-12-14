// SPDX-License-Identifier: MIT
// Pixel picking for mesh nodes: which face, edge or point is under a viewport pixel.
//
// Picking uses the same camera as the viewport. Face picking casts the ray through the pixel
// centre against the mesh's world triangles (each n-gon fanned from its first corner). Edge and
// point picking project to pixels and take the nearest candidate within `radius` pixels.
//
// Node.xform is applied as the node's top-level transform; parent transforms are not followed.
package raster

import "core:math"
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
mesh_pick_segment :: proc(p, a, b: Vec2) -> (dist, t: f32) {
	ab := b - a
	denom := ab.x * ab.x + ab.y * ab.y
	if denom > 1e-12 {
		t = clamp(((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / denom, 0, 1)
	}
	q := a + ab * t
	d := p - q
	return math.sqrt(d.x * d.x + d.y * d.y), t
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

// True only for the first place this geometric edge occurs in Mesh.corners. That place is the
// edge's canonical index: shared edges therefore have one index, the smallest corner index.
@(private)
mesh_pick_edge_first :: proc(m: ^scene.Mesh, face_index, k: int) -> bool {
	f := m.faces[face_index]
	if f.count < 3 do return false
	count := int(f.count)
	next := k + 1
	if next >= count do next = 0
	va := m.corners[int(f.first) + k].vertex
	vb := m.corners[int(f.first) + next].vertex
	if va == vb do return false
	for g in 0 ..< face_index {
		gf := m.faces[g]
		if gf.count < 3 do continue
		for j in 0 ..< int(gf.count) {
			if mesh_pick_same_edge(m, gf, j, va, vb) do return false
		}
	}
	for j in 0 ..< k {
		if mesh_pick_same_edge(m, f, j, va, vb) do return false
	}
	return true
}

// Index into Mesh.faces of the nearest face hit by the ray through the pixel centre, or -1.
// Both sides of a face may be hit; the nearest hit wins.
pick_mesh_face :: proc(s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int) -> int {
	if !mesh_pick_pixel_ok(px, py, w, h) do return -1
	m := mesh_pick_mesh(s, node)
	if m == nil do return -1

	aspect := f32(w) / f32(h)
	ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), aspect)
	best := -1
	best_t: f32
	for f, face_index in m.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(m.corners) do continue
		a := m.corners[first].vertex
		if int(a) >= len(m.positions) do continue
		w0 := local_point(node, m.positions[int(a)], 1)
		for k in 1 ..< count - 1 {
			b := m.corners[first + k].vertex
			c := m.corners[first + k + 1].vertex
			if int(b) >= len(m.positions) || int(c) >= len(m.positions) do continue
			w1 := local_point(node, m.positions[int(b)], 1)
			w2 := local_point(node, m.positions[int(c)], 1)
			t, _, _, hit := ray_triangle(ray.origin, ray.dir, w0, w1, w2)
			if hit && (best == -1 || t < best_t) {
				best = face_index
				best_t = t
			}
		}
	}
	return best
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
	best := -1
	best_depth: f32
	for f, face_index in m.faces {
		count := int(f.count)
		first := int(f.first)
		if count < 3 || first < 0 || first + count > len(m.corners) do continue
		for k in 0 ..< count {
			if !mesh_pick_edge_first(m, face_index, k) do continue
			next := k + 1
			if next >= count do next = 0
			va := m.corners[first + k].vertex
			vb := m.corners[first + next].vertex
			if int(va) >= len(m.positions) || int(vb) >= len(m.positions) do continue
			a, da, oka := project(vp, local_point(node, m.positions[int(va)], 1), w, h)
			b, db, okb := project(vp, local_point(node, m.positions[int(vb)], 1), w, h)
			if !oka || !okb do continue
			dist, t := mesh_pick_segment(pixel, a, b)
			if dist > f32(radius) do continue
			depth := da + (db - da) * t
			if best == -1 || depth < best_depth {
				best = first + k
				best_depth = depth
			}
		}
	}
	return best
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
