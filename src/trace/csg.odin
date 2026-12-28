// SPDX-License-Identifier: GPL-2.0-or-later
// CSG spans: booleans over the entry/exit intervals of the child shapes.
package trace

import "core:math"
import "src:maths"
import "src:scene"

INF :: f32(1e30)
CSG_MAX :: 256

Csg_Piece :: struct {
	t0, t1: f32,
	n0, n1: Vec3,
	s0, s1: int,
}

// The pieces of a ray inside something. It is 12 KB and mostly holds one or two pieces, so: never
// clear, copy or return a whole one. Declare it with `---` and hand it over by pointer to be filled.
Csg_Set :: struct {
	count:  int,
	pieces: [CSG_MAX]Csg_Piece,
}

@(private)
set_add :: proc(set: ^Csg_Set, p: Csg_Piece) {
	if set.count < CSG_MAX {
		set.pieces[set.count] = p
		set.count += 1
	}
}

@(private)
set_copy :: proc(to, from: ^Csg_Set) {
	to.count = from.count
	copy(to.pieces[:from.count], from.pieces[:from.count])
}

@(private)
plane_half :: proc(sh: ^Flat_Shape, r: Ray, index: int, set: ^Csg_Set) {
	lr := to_local(sh^, r)
	n := normalize_or(mul4(sh.rot, div3({0, 1, 0}, sh.scale)), {0, 1, 0})
	if abs(lr.dir.y) < 1e-8 {
		if lr.origin.y <= 0 {
			set_add(set, Csg_Piece{t0 = -INF, t1 = INF, s0 = index, s1 = index})
		}
		return
	}
	t := -lr.origin.y / lr.dir.y
	if lr.dir.y > 0 {
		set_add(set, Csg_Piece{t0 = -INF, t1 = t, n1 = n, s0 = index, s1 = index})
	} else {
		set_add(set, Csg_Piece{t0 = t, t1 = INF, n0 = n, s0 = index, s1 = index})
	}
}

// Fill the set of a leaf shape and one ray.
@(private)
leaf_ray_set :: proc(fs: ^Flat_Scene, index: int, r: Ray, set: ^Csg_Set) {
	set.count = 0
	add :: proc(set: ^Csg_Set, sp: Span, index: int) {
		if sp.ok do set_add(set, Csg_Piece{t0 = sp.t0, t1 = sp.t1, n0 = sp.n0, n1 = sp.n1, s0 = index, s1 = index})
	}
	sh := &fs.nodes[index].shape
	switch sh.kind {
	case .Plane:    plane_half(sh, r, index, set)
	case .Sphere:   add(set, span_sphere(sh^, r), index)
	case .Box:      add(set, span_box(sh^, r), index)
	case .Cylinder: add(set, span_cylinder(sh^, r), index)
	case .Cone:     add(set, span_cone(sh^, r), index)
	case .Torus:
		sp := span_torus(sh^, r)
		add(set, sp.a, index)
		if sp.two do set_add(set, Csg_Piece{t0 = sp.b.t0, t1 = sp.b.t1, n0 = sp.b.n0, n1 = sp.b.n1, s0 = index, s1 = index})
	case .Mesh:
		// Meshes are not CSG operands; a mesh node is skipped by build_csg_node.
	case .Heightfield:
	}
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

// Each of these three leaves its result in a.
@(private)
union_sets :: proc(a, b: ^Csg_Set) {
	for i in 0 ..< b.count do set_add(a, b.pieces[i])
	sort_set(a)
	count := a.count
	if count == 0 do return
	a.count = 0   // written over from the front: never past the piece being read
	cur := a.pieces[0]
	for i in 1 ..< count {
		p := a.pieces[i]
		if p.t0 <= cur.t1 {
			if p.t1 > cur.t1 {
				cur.t1 = p.t1
				cur.n1 = p.n1
				cur.s1 = p.s1
			}
		} else {
			set_add(a, cur)
			cur = p
		}
	}
	set_add(a, cur)
}

@(private)
intersect_sets :: proc(a, b: ^Csg_Set) {
	from: Csg_Set = ---
	set_copy(&from, a)
	a.count = 0
	for &pa in from.pieces[:from.count] {
		for &pb in b.pieces[:b.count] {
			t0 := max(pa.t0, pb.t0)
			t1 := min(pa.t1, pb.t1)
			if t0 >= t1 do continue
			p: Csg_Piece
			p.t0, p.t1 = t0, t1
			if pa.t0 >= pb.t0 {
				p.n0, p.s0 = pa.n0, pa.s0
			} else {
				p.n0, p.s0 = pb.n0, pb.s0
			}
			if pa.t1 <= pb.t1 {
				p.n1, p.s1 = pa.n1, pa.s1
			} else {
				p.n1, p.s1 = pb.n1, pb.s1
			}
			set_add(a, p)
		}
	}
}

@(private)
subtract_sets :: proc(a, b: ^Csg_Set) {
	if b.count == 0 do return
	from: Csg_Set = ---
	set_copy(&from, a)
	a.count = 0
	buffers: [2]Csg_Set = ---
	for i in 0 ..< from.count {
		work, next := &buffers[0], &buffers[1]
		work.count = 0
		set_add(work, from.pieces[i])
		for &bp in b.pieces[:b.count] {
			next.count = 0
			for &p in work.pieces[:work.count] {
				if bp.t1 <= p.t0 || bp.t0 >= p.t1 {
					set_add(next, p)
					continue
				}
				if p.t0 < bp.t0 {
					set_add(next, Csg_Piece{t0 = p.t0, t1 = min(bp.t0, p.t1), n0 = p.n0, n1 = -bp.n0, s0 = p.s0, s1 = bp.s0})
				}
				if bp.t1 < p.t1 {
					set_add(next, Csg_Piece{t0 = max(bp.t1, p.t0), t1 = p.t1, n0 = -bp.n1, n1 = p.n1, s0 = bp.s1, s1 = p.s1})
				}
			}
			work, next = next, work
		}
		for k in 0 ..< work.count do set_add(a, work.pieces[k])
	}
}

@(private)
csg_set :: proc(fs: ^Flat_Scene, index: int, r: Ray, set: ^Csg_Set) {
	node := &fs.nodes[index]
	if node.op == .Leaf {
		leaf_ray_set(fs, index, r, set)
		return
	}
	set.count = 0
	if node.child_count == 0 do return
	csg_set(fs, node.children[0], r, set)
	for k in 1 ..< node.child_count {
		if !fs.nodes[node.children[k]].infinite && !aabb_hit(fs.nodes[node.children[k]].bounds, r, INF) {
			if node.op != .Intersection do continue
			set.count = 0   // nothing is in both
			return
		}
		child: Csg_Set = ---
		csg_set(fs, node.children[k], r, &child)
		switch node.op {
		case .Union:        union_sets(set, &child)
		case .Intersection: intersect_sets(set, &child)
		case .Difference:   subtract_sets(set, &child)
		case .Leaf:
		}
	}
}

@(private)
csg_consider :: proc(fs: ^Flat_Scene, root: int, r: Ray, t_min: f32, best: ^f32, best_n: ^Vec3, shape_index: ^int) {
	set: Csg_Set = ---
	csg_set(fs, root, r, &set)
	for &p in set.pieces[:set.count] {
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
csg_hit :: proc(fs: ^Flat_Scene, r: Ray, t_min, t_max: f32) -> (Hit, bool) {
	h, ok, _ := csg_hit_index(fs, r, t_min, t_max)
	return h, ok
}

@(private)
csg_hit_index :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32, t_max: f32 = INF) -> (Hit, bool, int) {
	best := t_max
	best_n: Vec3
	shape_index := -1
	if len(fs.csg_bvh) > 0 {
		b := box_ray(r)
		walk: Walk = ---
		walk_start(&walk, fs.csg_bvh, b, best)
		for {
			node := &fs.csg_bvh[walk_next(&walk, best) or_break]
			if node.left < 0 {
				for k in node.start ..< node.start + node.count {
					csg_consider(fs, fs.csg_order[k], r, t_min, &best, &best_n, &shape_index)
				}
			} else {
				walk_into(&walk, fs.csg_bvh, node, b, best)
			}
		}
	} else {
		for root in fs.roots {
			if !fs.nodes[root].infinite && !aabb_hit(fs.nodes[root].bounds, r, best) do continue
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
		color = sh.color, emission = sh.emission, node = sh.node, mat = sh.mat,
		roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission,
	}, true, shape_index
}

// The booleans, each with its operands; every other shape is drawn the ordinary way.
@(private)
build_csg :: proc(s: ^scene.Scene) -> (nodes: []Flat_Node, roots: []int) {
	dyn: [dynamic]Flat_Node
	root_dyn: [dynamic]int
	for &n, i in s.nodes {
		if _, is_op := n.kind.(scene.CSG_Op); !is_op || !visible_node(s, n) || in_boolean(s, n) do continue
		parent := scene.node_world_xform(s, scene.find_node(s, n.parent)) if n.parent != 0 else scene.IDENTITY
		if idx := build_csg_node(s, i, parent, &dyn); idx >= 0 do append(&root_dyn, idx)
	}
	nodes = dyn[:]
	roots = root_dyn[:]
	return
}

@(private)
build_csg_node :: proc(s: ^scene.Scene, index: int, parent: scene.Transform, dyn: ^[dynamic]Flat_Node) -> int {
	n := s.nodes[index]
	if n.hidden do return -1
	xf := scene.node_place(s, &n, parent)
	node: Flat_Node
	node.source = n.id
	node.bounds = AABB{{INF, INF, INF}, {-INF, -INF, -INF}}
	if _, is_op := n.kind.(scene.CSG_Op); is_op {
		if n.reference {
			// The reference boolean itself is left out; its children are ordinary objects.
			node.op = .Union
		} else {
			switch n.kind.(scene.CSG_Op) {
			case .Union:        node.op = .Union
			case .Difference:   node.op = .Difference
			case .Intersection: node.op = .Intersection
			}
		}
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			ci_idx := build_csg_node(s, ci, xf, dyn)
			if ci_idx >= 0 {
				append(&node.children, ci_idx)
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
			if ci_idx >= 0 {
				append(&node.children, ci_idx)
				node.child_count += 1
				cn := dyn^[ci_idx]
				node.bounds = aabb_union(node.bounds, cn.bounds)
				node.infinite = node.infinite || cn.infinite
			}
		}
	} else {
		if n.reference do return -1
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
		boxes := make([]AABB, len(nodes))
		defer delete(boxes)
		for &n, i in nodes do boxes[i] = n.bounds
		_ = build_tree(boxes, res.order, 0, len(res.order), 4, &dyn)
		res.bvh = dyn[:]
	}
	res.direct = inf[:]
	delete(finite)
	return res
}
