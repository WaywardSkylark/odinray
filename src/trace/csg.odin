// SPDX-License-Identifier: MIT
// CSG spans: booleans over the entry/exit intervals of the child shapes.
package trace

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

INF :: f32(1e30)
CSG_MAX :: 16

Csg_Piece :: struct {
	t0, t1: f32,
	n0, n1: Vec3,
	s0, s1: int,
}

Csg_Set :: struct {
	pieces: [CSG_MAX]Csg_Piece,
	count:  int,
}

@(private)
compose_xform :: proc(p, c: scene.Transform) -> scene.Transform {
	return scene.Transform{
		position = p.position + mul4(p.rotation, c.position * p.scale),
		rotation = linalg.normalize(linalg.quaternion_mul_quaternion(p.rotation, c.rotation)),
		scale = p.scale * c.scale,
	}
}

@(private)
set_add :: proc(set: ^Csg_Set, p: Csg_Piece) {
	if set.count < CSG_MAX {
		set.pieces[set.count] = p
		set.count += 1
	}
}

@(private)
plane_half :: proc(sh: Flat_Shape, r: Ray, index: int) -> Csg_Set {
	lr := to_local(sh, r)
	n := normalize_or(mul4(sh.rot, div3({0, 1, 0}, sh.scale)), {0, 1, 0})
	set: Csg_Set
	if abs(lr.dir.y) < 1e-8 {
		if lr.origin.y <= 0 {
			set_add(&set, Csg_Piece{t0 = -INF, t1 = INF, s0 = index, s1 = index})
		}
		return set
	}
	t := -lr.origin.y / lr.dir.y
	if lr.dir.y > 0 {
		set_add(&set, Csg_Piece{t0 = -INF, t1 = t, n1 = n, s0 = index, s1 = index})
	} else {
		set_add(&set, Csg_Piece{t0 = t, t1 = INF, n0 = n, s0 = index, s1 = index})
	}
	return set
}

@(private)
leaf_set :: proc(fs: ^Flat_Scene, index: int) -> Csg_Set {
	sh := fs.nodes[index].shape
	if sh.kind == .Plane do return plane_half(sh, Ray{}, index)
	return {}
}

// Build the set for a leaf shape and one ray.
@(private)
leaf_ray_set :: proc(fs: ^Flat_Scene, index: int, r: Ray) -> Csg_Set {
	sh := fs.nodes[index].shape
	if sh.kind == .Plane do return plane_half(sh, r, index)
	set: Csg_Set
	switch sh.kind {
	case .Sphere:
		sp := span_sphere(sh, r)
		if sp.ok do set_add(&set, Csg_Piece{t0 = sp.t0, t1 = sp.t1, n0 = sp.n0, n1 = sp.n1, s0 = index, s1 = index})
	case .Box:
		sp := span_box(sh, r)
		if sp.ok do set_add(&set, Csg_Piece{t0 = sp.t0, t1 = sp.t1, n0 = sp.n0, n1 = sp.n1, s0 = index, s1 = index})
	case .Cylinder:
		sp := span_cylinder(sh, r)
		if sp.ok do set_add(&set, Csg_Piece{t0 = sp.t0, t1 = sp.t1, n0 = sp.n0, n1 = sp.n1, s0 = index, s1 = index})
	case .Cone:
		sp := span_cone(sh, r)
		if sp.ok do set_add(&set, Csg_Piece{t0 = sp.t0, t1 = sp.t1, n0 = sp.n0, n1 = sp.n1, s0 = index, s1 = index})
	case .Torus:
		sp := span_torus(sh, r)
		if sp.a.ok do set_add(&set, Csg_Piece{t0 = sp.a.t0, t1 = sp.a.t1, n0 = sp.a.n0, n1 = sp.a.n1, s0 = index, s1 = index})
		if sp.two do set_add(&set, Csg_Piece{t0 = sp.b.t0, t1 = sp.b.t1, n0 = sp.b.n0, n1 = sp.b.n1, s0 = index, s1 = index})
	case .Mesh:
		// Meshes are not CSG operands; a mesh node is skipped by build_csg_node.
	case .Plane, .Heightfield:
	}
	return set
}

@(private)
sort_set :: proc(set: ^Csg_Set) {
	for i in 1 ..< set.count {
		j := i
		for j > 0 && set.pieces[j - 1].t0 > set.pieces[j].t0 {
			set.pieces[j - 1], set.pieces[j] = set.pieces[j], set.pieces[j - 1]
			j -= 1
		}
	}
}

@(private)
union_sets :: proc(a, b: Csg_Set) -> Csg_Set {
	out: Csg_Set
	all: Csg_Set
	for i in 0 ..< a.count do set_add(&all, a.pieces[i])
	for i in 0 ..< b.count do set_add(&all, b.pieces[i])
	sort_set(&all)
	if all.count == 0 do return out
	cur := all.pieces[0]
	for i in 1 ..< all.count {
		p := all.pieces[i]
		if p.t0 <= cur.t1 {
			if p.t1 > cur.t1 {
				cur.t1 = p.t1
				cur.n1 = p.n1
				cur.s1 = p.s1
			}
		} else {
			set_add(&out, cur)
			cur = p
		}
	}
	set_add(&out, cur)
	return out
}

@(private)
intersect_sets :: proc(a, b: Csg_Set) -> Csg_Set {
	out: Csg_Set
	for i in 0 ..< a.count {
		for j in 0 ..< b.count {
			t0 := max(a.pieces[i].t0, b.pieces[j].t0)
			t1 := min(a.pieces[i].t1, b.pieces[j].t1)
			if t0 >= t1 do continue
			p: Csg_Piece
			p.t0, p.t1 = t0, t1
			if a.pieces[i].t0 >= b.pieces[j].t0 {
				p.n0, p.s0 = a.pieces[i].n0, a.pieces[i].s0
			} else {
				p.n0, p.s0 = b.pieces[j].n0, b.pieces[j].s0
			}
			if a.pieces[i].t1 <= b.pieces[j].t1 {
				p.n1, p.s1 = a.pieces[i].n1, a.pieces[i].s1
			} else {
				p.n1, p.s1 = b.pieces[j].n1, b.pieces[j].s1
			}
			set_add(&out, p)
		}
	}
	return out
}

@(private)
subtract_sets :: proc(a, b: Csg_Set) -> Csg_Set {
	out: Csg_Set
	for i in 0 ..< a.count {
		work: Csg_Set
		set_add(&work, a.pieces[i])
		for j in 0 ..< b.count {
			next: Csg_Set
			bp := b.pieces[j]
			for k in 0 ..< work.count {
				p := work.pieces[k]
				if bp.t1 <= p.t0 || bp.t0 >= p.t1 {
					set_add(&next, p)
					continue
				}
				if p.t0 < bp.t0 {
					set_add(&next, Csg_Piece{t0 = p.t0, t1 = min(bp.t0, p.t1), n0 = p.n0, n1 = -bp.n0, s0 = p.s0, s1 = bp.s0})
				}
				if bp.t1 < p.t1 {
					set_add(&next, Csg_Piece{t0 = max(bp.t1, p.t0), t1 = p.t1, n0 = -bp.n1, n1 = p.n1, s0 = bp.s1, s1 = p.s1})
				}
			}
			work = next
		}
		for k in 0 ..< work.count do set_add(&out, work.pieces[k])
	}
	return out
}

@(private)
csg_set :: proc(fs: ^Flat_Scene, index: int, r: Ray) -> Csg_Set {
	node := fs.nodes[index]
	if node.op == .Leaf do return leaf_ray_set(fs, index, r)
	if node.child_count == 0 do return {}
	acc := csg_set(fs, node.children[0], r)
	for k in 1 ..< node.child_count {
		if !fs.nodes[node.children[k]].infinite && !aabb_hit(fs.nodes[node.children[k]].bounds, r, INF) do continue
		child := csg_set(fs, node.children[k], r)
		switch node.op {
		case .Union:        acc = union_sets(acc, child)
		case .Intersection: acc = intersect_sets(acc, child)
		case .Difference:   acc = subtract_sets(acc, child)
		case .Leaf:
		}
	}
	return acc
}

@(private)
csg_consider :: proc(fs: ^Flat_Scene, root: int, r: Ray, t_min: f32, best: ^f32, best_n: ^Vec3, shape_index: ^int) {
	set := csg_set(fs, root, r)
	for i in 0 ..< set.count {
		p := set.pieces[i]
		t := f32(INF)
		n: Vec3
		si := -1
		if p.t0 >= t_min {
			t, n, si = p.t0, p.n0, p.s0
		} else if p.t1 >= t_min {
			t, n, si = p.t1, p.n1, p.s1
		}
		if si >= 0 && t < best^ {
			best^, best_n^, shape_index^ = t, n, si
		}
	}
}

@(private)
csg_hit :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	h, ok, _ := csg_hit_index(fs, r, t_min)
	return h, ok
}

@(private)
csg_hit_index :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool, int) {
	best := f32(INF)
	best_n: Vec3
	shape_index := -1
	if len(fs.csg_bvh) > 0 {
		stack: [64]int
		sp := 0
		stack[sp] = 0
		sp += 1
		for sp > 0 {
			sp -= 1
			node := fs.csg_bvh[stack[sp]]
			if !aabb_hit(AABB{node.min, node.max}, r, best) do continue
			if node.left < 0 {
				for k in node.start ..< node.start + node.count {
					csg_consider(fs, fs.csg_order[k], r, t_min, &best, &best_n, &shape_index)
				}
			} else if sp + 2 <= len(stack) {
				stack[sp] = node.left
				sp += 1
				stack[sp] = node.right
				sp += 1
			}
		}
	} else {
		for root in fs.roots {
			if !fs.nodes[root].infinite && !aabb_hit(fs.nodes[root].bounds, r, INF) do continue
			csg_consider(fs, root, r, t_min, &best, &best_n, &shape_index)
		}
	}
	for root in fs.csg_direct do csg_consider(fs, root, r, t_min, &best, &best_n, &shape_index)
	if shape_index < 0 do return {}, false, -1
	sh := fs.nodes[shape_index].shape
	lr := to_local(sh, r)
	return Hit{
		t = best, point = maths.ray_at(r, best), normal = best_n,
		local = lr.origin + lr.dir * best, pattern = sh.pattern,
		color = sh.color, emission = sh.emission,
		roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission,
	}, true, shape_index
}

@(private)
build_csg :: proc(s: ^scene.Scene) -> (nodes: []Flat_Node, roots: []int) {
	has_op := false
	for n in s.nodes {
		if !n.hidden {
			if _, ok := n.kind.(scene.CSG_Op); ok do has_op = true
			// shortcut: a group sends the whole scene down this path, because the plain path does not
			// place children by their parents; flatten groups there when group-only scenes get big.
			if _, ok := n.kind.(scene.Group); ok do has_op = true
		}
	}
	if !has_op do return
	dyn: [dynamic]Flat_Node
	root_dyn: [dynamic]int
	for n, i in s.nodes {
		if n.hidden || n.parent != 0 do continue
		idx := build_csg_node(s, i, scene.IDENTITY, &dyn)
		if idx >= 0 do append(&root_dyn, idx)
	}
	nodes = dyn[:]
	roots = root_dyn[:]
	return
}

@(private)
build_csg_node :: proc(s: ^scene.Scene, index: int, parent: scene.Transform, dyn: ^[dynamic]Flat_Node) -> int {
	n := s.nodes[index]
	if n.hidden do return -1
	xf := compose_xform(parent, n.xform)
	node: Flat_Node
	node.source = n.id
	node.bounds = AABB{{INF, INF, INF}, {-INF, -INF, -INF}}
	if _, is_op := n.kind.(scene.CSG_Op); is_op {
		switch n.kind.(scene.CSG_Op) {
		case .Union:        node.op = .Union
		case .Difference:   node.op = .Difference
		case .Intersection: node.op = .Intersection
		}
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			ci_idx := build_csg_node(s, ci, xf, dyn)
			if ci_idx >= 0 && node.child_count < len(node.children) {
				node.children[node.child_count] = ci_idx
				node.child_count += 1
				cn := dyn^[ci_idx]
				node.bounds = aabb_union(node.bounds, cn.bounds)
				node.infinite = node.infinite || cn.infinite
			}
		}
	} else if _, is_group := n.kind.(scene.Group); is_group {
		node.op = .Union
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			ci_idx := build_csg_node(s, ci, xf, dyn)
			if ci_idx >= 0 && node.child_count < len(node.children) {
				node.children[node.child_count] = ci_idx
				node.child_count += 1
				cn := dyn^[ci_idx]
				node.bounds = aabb_union(node.bounds, cn.bounds)
				node.infinite = node.infinite || cn.infinite
			}
		}
	} else {
		if k, is_shape := n.kind.(scene.Shape); is_shape {
			if _, is_mesh := k.(scene.Mesh_Ref); is_mesh do return -1   // no mesh booleans
		}
		sh, ok := flat_shape_x(n, xf, s)
		if !ok do return -1
		node.op = .Leaf
		node.shape = sh
		node.bounds = shape_bounds(sh)
		node.infinite = sh.kind == .Plane
	}
	idx := len(dyn^)
	append(dyn, node)
	return idx
}

@(private)
build_csg_bvh_node :: proc(nodes: []Flat_Node, order: []int, start, end: int, out: ^[dynamic]BVH_Node) -> int {
	lo := Vec3{INF, INF, INF}
	hi := Vec3{-INF, -INF, -INF}
	for k in start ..< end {
		b := nodes[order[k]].bounds
		lo = {min(lo.x, b.min.x), min(lo.y, b.min.y), min(lo.z, b.min.z)}
		hi = {max(hi.x, b.max.x), max(hi.y, b.max.y), max(hi.z, b.max.z)}
	}
	self := len(out^)
	append(out, BVH_Node{min = lo, max = hi, left = -1, right = -1, start = start, count = end - start})
	if end - start <= 4 do return self
	axis := 0
	size := hi - lo
	if size.y > size.x do axis = 1
	if size.z > size[axis] do axis = 2
	for i in start + 1 ..< end {
		j := i
		for j > start && nodes[order[j - 1]].bounds.min[axis] + nodes[order[j - 1]].bounds.max[axis] > nodes[order[j]].bounds.min[axis] + nodes[order[j]].bounds.max[axis] {
			order[j - 1], order[j] = order[j], order[j - 1]
			j -= 1
		}
	}
	mid := start + (end - start) / 2
	left := build_csg_bvh_node(nodes, order, start, mid, out)
	right := build_csg_bvh_node(nodes, order, mid, end, out)
	out^[self].left = left
	out^[self].right = right
	out^[self].count = 0
	return self
}

@(private)
Csg_Bvh :: struct {
	bvh:    []BVH_Node,
	order:  []int,
	direct: []int,
}

build_csg_bvh :: proc(nodes: []Flat_Node, roots: []int) -> Csg_Bvh {
	res: Csg_Bvh
	finite: [dynamic]int
	inf: [dynamic]int
	for r in roots {
		if nodes[r].infinite {
			append(&inf, r)
		} else {
			append(&finite, r)
		}
	}
	if len(finite) > 0 {
		res.order = make([]int, len(finite))
		for r, i in finite do res.order[i] = r
		dyn: [dynamic]BVH_Node
		_ = build_csg_bvh_node(nodes, res.order, 0, len(res.order), &dyn)
		res.bvh = dyn[:]
	}
	res.direct = inf[:]
	delete(finite)
	return res
}
