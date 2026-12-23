// SPDX-License-Identifier: GPL-2.0-or-later
package trace

import "src:maths"

// Partition around a median, not a full sort: the build only needs a balanced split.
@(private)
select_median :: proc(order: []int, centroids: []Vec3, axis, k: int) {
	lo, hi := 0, len(order) - 1
	for lo < hi {
		pivot := centroids[order[(lo + hi) / 2]][axis]
		i, j := lo, hi
		for i <= j {
			for i <= hi && centroids[order[i]][axis] < pivot do i += 1
			for j >= lo && centroids[order[j]][axis] > pivot do j -= 1
			if i <= j {
				order[i], order[j] = order[j], order[i]
				i += 1
				j -= 1
			}
		}
		if k <= j {
			hi = j
		} else if k >= i {
			lo = i
		} else {
			return
		}
	}
}

@(private)
build_bvh_node :: proc(shapes: []Flat_Shape, order: []int, centroids: []Vec3, boxes: []AABB, start, end: int, nodes: ^[dynamic]BVH_Node) -> int {
	bounds := boxes[order[start]]
	for k in start + 1 ..< end do bounds = aabb_union(bounds, boxes[order[k]])
	self := len(nodes^)
	append(nodes, BVH_Node{min = bounds.min, max = bounds.max, left = -1, right = -1, start = start, count = end - start})
	if end - start <= 4 do return self

	size := bounds.max - bounds.min
	axis := 0
	if size.y > size.x do axis = 1
	if size.z > size[axis] do axis = 2
	mid := start + (end - start) / 2
	select_median(order[start:end], centroids, axis, mid - start)
	left := build_bvh_node(shapes, order, centroids, boxes, start, mid, nodes)
	right := build_bvh_node(shapes, order, centroids, boxes, mid, end, nodes)
	nodes^[self].left = left
	nodes^[self].right = right
	nodes^[self].count = 0
	return self
}

@(private)
build_bvh :: proc(shapes: []Flat_Shape) -> (nodes: []BVH_Node, order: []int) {
	if len(shapes) == 0 do return
	order = make([]int, len(shapes))
	centroids := make([]Vec3, len(shapes))
	boxes := make([]AABB, len(shapes))
	for i in 0 ..< len(shapes) {
		order[i] = i
		centroids[i] = shapes[i].center
		boxes[i] = shape_bounds(shapes[i])
	}
	dyn: [dynamic]BVH_Node
	_ = build_bvh_node(shapes, order, centroids, boxes, 0, len(shapes), &dyn)
	delete(centroids)
	delete(boxes)
	nodes = dyn[:]
	return
}

@(private)
aabb_hit :: proc(b: AABB, r: Ray, t_max: f32) -> bool {
	t0 := f32(1e-4)
	t1 := t_max
	for i in 0 ..< 3 {
		o := r.origin[i]
		d := r.dir[i]
		if abs(d) < 1e-12 {
			if o < b.min[i] || o > b.max[i] do return false
			continue
		}
		inv := 1 / d
		ta := (b.min[i] - o) * inv
		tb := (b.max[i] - o) * inv
		if ta > tb {
			ta, tb = tb, ta
		}
		t0 = max(t0, ta)
		t1 = min(t1, tb)
		if t0 > t1 do return false
	}
	return true
}

// A ray made ready for many boxes: one over its direction, worked out once.
@(private)
Box_Ray :: struct { origin, inv: Vec3 }

@(private)
box_ray :: proc(r: Ray) -> (b: Box_Ray) {
	b.origin = r.origin
	for d, i in r.dir do b.inv[i] = 1 / d if abs(d) >= 1e-12 else 1e30   // along the box's side: huge, but never 0 times infinity
	return
}

// Where the ray enters the box, or INF when it misses it or only gets there after t_max.
@(private)
box_enter :: #force_inline proc(lo, hi: Vec3, b: Box_Ray, t_max: f32) -> f32 {
	a, c := (lo - b.origin) * b.inv, (hi - b.origin) * b.inv
	t0 := max(1e-4, min(a.x, c.x), min(a.y, c.y), min(a.z, c.z))
	t1 := min(t_max, max(a.x, c.x), max(a.y, c.y), max(a.z, c.z))
	return t0 if t0 <= t1 else INF
}

// The boxes still to look into, each with where the ray enters it.
@(private)
Walk_Step :: struct { node: i32, t: f32 }
@(private)
Walk :: struct {
	steps: [64]Walk_Step,
	count: int,
}

@(private)
walk_start :: #force_inline proc(w: ^Walk, nodes: []BVH_Node, b: Box_Ray, t_max: f32) {
	w.count = 0
	if len(nodes) == 0 do return
	if t := box_enter(nodes[0].min, nodes[0].max, b, t_max); t < INF do w.steps[0], w.count = {0, t}, 1
}

// The next box worth looking into: one the ray enters after the best hit so far can't hold a nearer one.
@(private)
walk_next :: #force_inline proc(w: ^Walk, best: f32) -> (node: int, ok: bool) {
	for w.count > 0 {
		w.count -= 1
		if s := w.steps[w.count]; s.t <= best do return int(s.node), true
	}
	return 0, false
}

// Both halves of a box, the nearer one to be looked into first.
@(private)
walk_into :: #force_inline proc(w: ^Walk, nodes: []BVH_Node, node: ^BVH_Node, b: Box_Ray, best: f32) {
	near, far := Walk_Step{node = i32(node.left)}, Walk_Step{node = i32(node.right)}
	near.t = box_enter(nodes[near.node].min, nodes[near.node].max, b, best)
	far.t = box_enter(nodes[far.node].min, nodes[far.node].max, b, best)
	if far.t < near.t do near, far = far, near
	if w.count + 2 > len(w.steps) do return
	if far.t < INF do w.steps[w.count], w.count = far, w.count + 1
	if near.t < INF do w.steps[w.count], w.count = near, w.count + 1
}

@(private)
hit_bvh :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	best: Hit
	found := false
	best_t := f32(1e30)
	b := box_ray(r)
	walk: Walk = ---
	walk_start(&walk, fs.bvh, b, best_t)
	for {
		node := &fs.bvh[walk_next(&walk, best_t) or_break]
		if node.left >= 0 {
			walk_into(&walk, fs.bvh, node, b, best_t)
			continue
		}
		for k in node.start ..< node.start + node.count {
			h, ok := hit_flat(fs.shapes[fs.order[k]], r, t_min)
			if ok && h.t < best_t {
				best = h
				best.node = fs.shapes[fs.order[k]].node
				best_t = h.t
				found = true
			}
		}
	}
	return best, found
}

// Whether anything at all, glass too, is met before t_max: for shadows, which stop at the first
// thing they find and need nothing about it.
@(private)
blocked :: proc(fs: ^Flat_Scene, r: Ray, t_max: f32) -> bool {
	if fs.use_bvh {
		for &sh in fs.planes do if blocks(&sh, r, t_max) do return true
		b := box_ray(r)
		walk: Walk = ---
		walk_start(&walk, fs.bvh, b, t_max)
		for {
			node := &fs.bvh[walk_next(&walk, t_max) or_break]
			if node.left >= 0 {
				walk_into(&walk, fs.bvh, node, b, t_max)
				continue
			}
			for k in node.start ..< node.start + node.count do if blocks(&fs.shapes[fs.order[k]], r, t_max) do return true
		}
	} else {
		for &sh in fs.shapes do if blocks(&sh, r, t_max) do return true
	}
	if !fs.has_csg do return false
	_, met := csg_hit(fs, r, 1e-4, t_max)
	return met
}

@(private)
blocks :: proc(sh: ^Flat_Shape, r: Ray, t_max: f32) -> bool {
	if sh.kind == .Mesh {
		if sh.mesh == nil || len(sh.mesh.tris) == 0 do return false
		_, tri, _, _ := mesh_walk(sh.mesh, to_local(sh^, r), 1e-4, t_max, any = true)
		return tri >= 0
	}
	h, ok := hit_flat(sh^, r, 1e-4)
	return ok && h.t < t_max
}

@(private)
hit_direct :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	best: Hit
	found := false
	for sh in fs.shapes {
		h: Hit
		ok: bool
		switch sh.kind {
		case .Sphere: h, ok = hit_sphere(sh, r, t_min)
		case .Plane:  h, ok = hit_plane(sh, r, t_min)
		case .Box:    h, ok = hit_box(sh, r, t_min)
		case .Cylinder, .Cone, .Torus, .Mesh: h, ok = hit_other(sh, r, t_min)
		case .Heightfield: h, ok = hit_heightfield(sh, r, t_min)
		}
		if ok && (!found || h.t < best.t) {
			best = h
			best.node = sh.node
			found = true
		}
	}
	return best, found
}

@(private)
hit_copy :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	best, found := hit_plain(fs, r, t_min)
	if fs.has_csg {
		if h, ok := csg_hit(fs, r, t_min, best.t if found else INF); ok do return h, true
	}
	return best, found
}

@(private)
hit_plain :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	if !fs.use_bvh do return hit_direct(fs, r, t_min)
	best, found := hit_bvh(fs, r, t_min)
	for sh in fs.planes {
		h, ok := hit_flat(sh, r, t_min)
		if ok && (!found || h.t < best.t) {
			best = h
			best.node = sh.node
			found = true
		}
	}
	return best, found
}
