// SPDX-License-Identifier: GPL-2.0-or-later
// The compiled level of an Unreal map, built here rather than in UnrealEd. First the faces
// between rock and air: every solid's faces outside the other solids, and the inner walls of the
// room the level sits in. Then a BSP tree of those faces, one face per node as UnrealEd builds
// it: rock lies behind every face and air in front, so a point falls to a leaf that is air (in
// front of its last face) or rock (behind it). Glass is solid like rock but seen through, so it
// is added after all the rock, as UnrealEd adds semisolid brushes: the walls and floors it touches
// keep their whole faces, and the space inside it is divided off from the air around.
package unreal

import "core:math"

V3 :: [3]f64

@(private)
dot3 :: proc(a, b: V3) -> f64 { return a.x * b.x + a.y * b.y + a.z * b.z }

@(private)
cross3 :: proc(a, b: V3) -> V3 { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x} }

@(private)
norm3 :: proc(a: V3) -> V3 {
	l := math.sqrt(dot3(a, a))
	return a / l if l > 0 else a
}

// The points p with dot(n, p) = d.
Bsp_Plane :: struct {
	n: V3,
	d: f64,
}

ON_EPS :: f64(0.01)       // Unreal units: a point this near a plane lies on it
MIN_AREA :: f64(0.25)     // square Unreal units: smaller pieces of faces are slivers, dropped
NODE_MAX_VERTS :: 14      // UT99's own maps keep at most 15 points to a node

// A convex polygon on a plane, wound anticlockwise about the plane's normal, from a surface.
Csg_Poly :: struct {
	pts:   []V3,
	plane: Bsp_Plane,
	surf:  int,
	glass: bool,
}

// A convex solid by its outward planes, and the polygons of those faces that can face air.
Csg_Brush :: struct {
	planes: []Bsp_Plane,
	polys:  []Csg_Poly,
	lo, hi: V3,
	glass:  bool,
	unseen: int,   // glass: the surface of the faces that close off space inside it
}

@(private)
Side :: enum { On, Front, Back, Split }

@(private)
poly_side :: proc(pts: []V3, pl: Bsp_Plane) -> Side {
	nf, nb := 0, 0
	for p in pts {
		d := dot3(pl.n, p) - pl.d
		if d > ON_EPS do nf += 1
		else if d < -ON_EPS do nb += 1
	}
	switch {
	case nf == 0 && nb == 0: return .On
	case nb == 0:            return .Front
	case nf == 0:            return .Back
	}
	return .Split
}

// A convex polygon cut by a plane, both pieces keeping its winding (temp allocator).
@(private)
split_poly :: proc(pts: []V3, pl: Bsp_Plane) -> (side: Side, front, back: []V3) {
	side = poly_side(pts, pl)
	switch side {
	case .On:    return
	case .Front: return side, pts, nil
	case .Back:  return side, nil, pts
	case .Split:
	}
	f := make([dynamic]V3, 0, len(pts) + 2, context.temp_allocator)
	b := make([dynamic]V3, 0, len(pts) + 2, context.temp_allocator)
	for p, i in pts {
		q := pts[(i + 1) % len(pts)]
		dp := dot3(pl.n, p) - pl.d
		dq := dot3(pl.n, q) - pl.d
		if dp >= -ON_EPS do append(&f, p)
		if dp <= ON_EPS do append(&b, p)
		if (dp > ON_EPS && dq < -ON_EPS) || (dp < -ON_EPS && dq > ON_EPS) {
			m := p + (q - p) * (dp / (dp - dq))
			append(&f, m)
			append(&b, m)
		}
	}
	return .Split, f[:], b[:]
}

@(private)
poly_area :: proc(pts: []V3) -> f64 {
	c: V3
	for i in 1 ..< len(pts) - 1 do c += cross3(pts[i] - pts[0], pts[i + 1] - pts[0])
	return math.sqrt(dot3(c, c)) / 2
}

// The polygon of a convex solid's face i: a huge square on its plane cut by the other planes.
// nil when the plane bounds nothing.
brush_face :: proc(planes: []Bsp_Plane, i: int) -> []V3 {
	n := planes[i].n
	up: V3 = {0, 0, 1} if abs(n.z) < 0.9 else {1, 0, 0}
	u := norm3(cross3(up, n))
	v := cross3(n, u)
	c := n * planes[i].d
	BIG :: f64(1 << 20)
	pts := make([]V3, 4, context.temp_allocator)
	pts[0], pts[1], pts[2], pts[3] = c - (u + v) * BIG, c + (u - v) * BIG, c + (u + v) * BIG, c + (v - u) * BIG
	for pl, j in planes {
		if j == i do continue
		side, _, back := split_poly(pts, pl)
		switch side {
		case .Front, .On: return nil
		case .Split:      pts = back
		case .Back:
		}
	}
	if len(pts) < 3 || poly_area(pts) < MIN_AREA do return nil
	return pts
}

@(private)
boxes_touch :: proc(a, b: ^Csg_Brush) -> bool {
	for k in 0 ..< 3 {
		if a.lo[k] > b.hi[k] + ON_EPS || b.lo[k] > a.hi[k] + ON_EPS do return false
	}
	return true
}

// The parts of a polygon (on plane own) outside solid b, added to out. A part on one of b's
// planes facing the same way is inside when b is the later solid, so two solids' faces on one
// plane count once; facing the other way the two solids touch there and it is inside.
// A polygon b leaves whole is not cut up: the pieces are kept only when some part lies inside.
@(private)
clip_outside :: proc(pts: []V3, own: Bsp_Plane, b: ^Csg_Brush, later: bool, out: ^[dynamic][]V3) {
	first := len(out)
	cur := pts
	for pl in b.planes {
		side, front, back := split_poly(cur, pl)
		switch side {
		case .Front:
			resize(out, first)
			append(out, pts)
			return
		case .Split:
			append(out, front)
			cur = back
		case .On:
			if dot3(own.n, pl.n) > 0 && !later {
				resize(out, first)
				append(out, pts)
				return
			}
		case .Back:
		}
	}
	// what is left lies inside b
}

// The faces of a set of convex solids that face air: each solid's polygons outside all the
// others (temp allocator). Glass hides nothing, so it cuts only glass.
csg_faces :: proc(brushes: []Csg_Brush) -> [dynamic]Csg_Poly {
	out := make([dynamic]Csg_Poly, 0, 256, context.temp_allocator)
	for &a, ai in brushes {
		for poly in a.polys {
			frags := make([dynamic][]V3, 0, 4, context.temp_allocator)
			append(&frags, poly.pts)
			for &b, bi in brushes {
				if bi == ai || (b.glass && !a.glass) || !boxes_touch(&a, &b) do continue
				next := make([dynamic][]V3, 0, len(frags), context.temp_allocator)
				for f in frags do clip_outside(f, poly.plane, &b, bi > ai || a.glass != b.glass, &next)
				frags = next
				if len(frags) == 0 do break
			}
			for f in frags do if poly_area(f) >= MIN_AREA do append(&out, Csg_Poly{f, poly.plane, poly.surf, a.glass})
		}
	}
	return out
}

// A polygon with more points than a node takes, as a row of convex pieces sharing its first point.
@(private)
node_pieces :: proc(pts: []V3) -> [][]V3 {
	out := make([dynamic][]V3, 0, 1, context.temp_allocator)
	if len(pts) <= NODE_MAX_VERTS {
		append(&out, pts)
		return out[:]
	}
	for start := 1; start < len(pts) - 1; start += NODE_MAX_VERTS - 2 {
		end := min(start + NODE_MAX_VERTS - 2, len(pts) - 1)
		piece := make([dynamic]V3, 0, NODE_MAX_VERTS, context.temp_allocator)
		append(&piece, pts[0])
		append(&piece, ..pts[start:end + 1])
		append(&out, piece[:])
	}
	return out[:]
}

Bsp_Node_Out :: struct {
	plane:    Bsp_Plane,
	surf:     int,
	pts:      []V3,
	front:    int,      // child nodes, -1 for none
	back:     int,
	coplanar: int,      // the next node on the same plane, -1 for none
	leaf:     [2]int,   // the air leaf behind and in front when that side has no child; -1 for rock (behind a decor node is air)
	in_chain: bool,     // a coplanar node, reached only through its chain
	decor:    bool,     // seen but not touched: air on both sides
	hull:     int,      // with rock behind: its collision hull's start in Bsp_Tree.hulls; else -1
}

Bsp_Tree :: struct {
	nodes:  [dynamic]Bsp_Node_Out,
	leaves: int,   // air leaves, numbered 0 ..< leaves
	hulls:    [dynamic]i32,
	leaf_box: [][2]V3,   // each air leaf's box (min, max), cut at the world's edge
}

// The face to split by: rock before glass, few cut faces first, then an even split, scored on a
// sample of faces.
@(private)
choose_splitter :: proc(polys: []Csg_Poly) -> int {
	if len(polys) <= 2 && !polys[0].glass do return 0
	CANDIDATES :: 96
	SAMPLE :: 2000
	step := max(1, len(polys) / CANDIDATES)
	sample := max(1, len(polys) / SAMPLE)
	best, best_score := 0, max(int)
	if polys[0].glass do for p, i in polys do if !p.glass {
		best = i
		break
	}
	for c := 0; c < len(polys); c += step {
		if polys[c].glass && !polys[best].glass do continue
		pl := polys[c].plane
		front, back, splits := 0, 0, 0
		for j := 0; j < len(polys); j += sample {
			switch poly_side(polys[j].pts, pl) {
			case .Front: front += 1
			case .Back:  back += 1
			case .Split: splits += 1
			case .On:
			}
		}
		score := splits * 32 + abs(front - back)
		n := pl.n
		if abs(n.x) < 0.999 && abs(n.y) < 0.999 && abs(n.z) < 0.999 do score += 2   // walls along the axes first
		if score < best_score do best, best_score = c, score
	}
	return best
}

// The BSP tree of the faces (temp allocator). Node 0 is the root. glass holds the glass solids the
// faces came from.
bsp_build :: proc(polys: []Csg_Poly, glass: []Csg_Brush = nil, decor: []Csg_Poly = nil) -> Bsp_Tree {
	t := Bsp_Tree{nodes = make([dynamic]Bsp_Node_Out, 0, len(polys) * 2, context.temp_allocator)}
	if len(polys) == 0 do return t
	Work :: struct {
		polys:  []Csg_Poly,
		parent: int,
		front:  bool,
	}
	stack := make([dynamic]Work, 0, 64, context.temp_allocator)
	append(&stack, Work{polys, -1, false})
	add_node :: proc(t: ^Bsp_Tree, plane: Bsp_Plane, p: Csg_Poly, chain_from: int) -> int {
		first := -1
		last := chain_from
		for piece in node_pieces(p.pts) {
			append(&t.nodes, Bsp_Node_Out{plane = plane, surf = p.surf, pts = piece, front = -1, back = -1, coplanar = -1, leaf = {-1, -1}, in_chain = last >= 0, hull = -1})
			i := len(t.nodes) - 1
			if last >= 0 do t.nodes[last].coplanar = i
			if first < 0 do first = i
			last = i
		}
		return first
	}
	for len(stack) > 0 {
		work := pop(&stack)
		k := choose_splitter(work.polys)
		sp := work.polys[k]
		node := add_node(&t, sp.plane, sp, -1)
		if work.parent >= 0 && work.front {
			t.nodes[work.parent].front = node
		} else if work.parent >= 0 {
			t.nodes[work.parent].back = node
		}
		last := len(t.nodes) - 1
		front := make([dynamic]Csg_Poly, 0, len(work.polys) / 2 + 1, context.temp_allocator)
		back := make([dynamic]Csg_Poly, 0, len(work.polys) / 2 + 1, context.temp_allocator)
		for p, i in work.polys {
			if i == k do continue
			side, f, b := split_poly(p.pts, sp.plane)
			switch side {
			case .On:
				if dot3(p.plane.n, sp.plane.n) > 0 {
					add_node(&t, sp.plane, p, last)
					last = len(t.nodes) - 1
				} else {
					append(&back, p)
				}
			case .Front: append(&front, p)
			case .Back:  append(&back, p)
			case .Split:
				if poly_area(f) >= MIN_AREA do append(&front, Csg_Poly{f, p.plane, p.surf, p.glass})
				if poly_area(b) >= MIN_AREA do append(&back, Csg_Poly{b, p.plane, p.surf, p.glass})
			}
		}
		if len(front) > 0 do append(&stack, Work{front[:], node, true})
		if len(back) > 0 do append(&stack, Work{back[:], node, false})
	}
	if len(glass) > 0 do bsp_fill_glass(&t, glass)
	for p in decor do bsp_add_decor(&t, p)
	for &n in t.nodes {
		if n.in_chain do continue
		if n.front < 0 {
			n.leaf[1] = t.leaves
			t.leaves += 1
		}
		if n.decor && n.back < 0 {
			n.leaf[0] = t.leaves
			t.leaves += 1
		}
	}
	bsp_hulls(&t)
	return t
}

// Hang a face that is seen but not touched into the finished tree, cut by its planes; what lies in
// rock is dropped. It comes after all rock, so the collision hulls don't know of it.
@(private)
bsp_add_decor :: proc(t: ^Bsp_Tree, poly: Csg_Poly) {
	Work :: struct {
		pts:  []V3,
		node: int,
	}
	add :: proc(t: ^Bsp_Tree, poly: Csg_Poly, pts: []V3, chain_from: int) -> int {
		first, last := -1, chain_from
		for piece in node_pieces(pts) {
			append(&t.nodes, Bsp_Node_Out{plane = poly.plane, surf = poly.surf, pts = piece, front = -1, back = -1, coplanar = -1, leaf = {-1, -1}, in_chain = last >= 0, hull = -1, decor = true})
			i := len(t.nodes) - 1
			if last >= 0 do t.nodes[last].coplanar = i
			if first < 0 do first = i
			last = i
		}
		return first
	}
	if len(t.nodes) == 0 do return
	stack := make([dynamic]Work, 0, 16, context.temp_allocator)
	append(&stack, Work{poly.pts, 0})
	for len(stack) > 0 {
		w := pop(&stack)
		side, front, back := split_poly(w.pts, t.nodes[w.node].plane)
		switch side {
		case .On:
			if dot3(poly.plane.n, t.nodes[w.node].plane.n) > 0 {
				last := w.node
				for t.nodes[last].coplanar >= 0 do last = t.nodes[last].coplanar
				add(t, poly, w.pts, last)
				continue
			}
			front, back = nil, w.pts
		case .Front: front, back = w.pts, nil
		case .Back:  front, back = nil, w.pts
		case .Split:
		}
		if front != nil && poly_area(front) >= MIN_AREA {
			if next := t.nodes[w.node].front; next >= 0 {
				append(&stack, Work{front, next})
			} else {
				i := add(t, poly, front, -1)
				t.nodes[w.node].front = i
			}
		}
		if back != nil && poly_area(back) >= MIN_AREA {
			if next := t.nodes[w.node].back; next >= 0 {
				append(&stack, Work{back, next})
			} else if t.nodes[w.node].decor {
				i := add(t, poly, back, -1)
				t.nodes[w.node].back = i
			}
		}
	}
}

// Where rock's planes cut a pane out whole (one flush with the wall round it), no face of the
// glass is left inside that space to say it is solid: one of its unseen faces is added there.
@(private)
bsp_fill_glass :: proc(t: ^Bsp_Tree, glass: []Csg_Brush) {
	if len(t.nodes) == 0 do return
	Visit :: struct {
		node, depth: int,
		via:         Bsp_Step,
	}
	path := make([dynamic]Bsp_Step, 0, 64, context.temp_allocator)
	stack := make([dynamic]Visit, 0, 64, context.temp_allocator)
	append(&stack, Visit{})
	for len(stack) > 0 {
		v := pop(&stack)
		resize(&path, v.depth)
		if v.depth > 0 do path[v.depth - 1] = v.via
		n := t.nodes[v.node]
		if n.back >= 0 do append(&stack, Visit{n.back, v.depth + 1, {v.node, false}})
		if n.front >= 0 {
			append(&stack, Visit{n.front, v.depth + 1, {v.node, true}})
			continue
		}
		append(&path, Bsp_Step{v.node, true})
		_, _, _, mid := bsp_region(t, path[:])
		for b in glass {
			inside := len(b.polys) > 0
			for pl in b.planes do if dot3(pl.n, mid) - pl.d > -ON_EPS do inside = false
			if !inside do continue
			p := b.polys[0]
			append(&t.nodes, Bsp_Node_Out{plane = p.plane, surf = b.unseen, pts = node_pieces(p.pts)[0], front = -1, back = -1, coplanar = -1, leaf = {-1, -1}, hull = -1})
			t.nodes[v.node].front = len(t.nodes) - 1
			break
		}
	}
}

HULL_MAX :: 64                 // the game reads no more planes than this to a hull
HALF_WORLD :: f64(32768)       // Unreal units: the world's edge, where hulls end

Bsp_Step :: struct {
	node:  int,
	front: bool,   // the region lies in front of the node
}

// The convex region a path down the tree leads to, cut at the world's edge: which steps' planes
// bound it, its box and a point inside it. No planes when the region is empty.
@(private)
bsp_region :: proc(t: ^Bsp_Tree, steps: []Bsp_Step) -> (bounding: [dynamic]int, lo, hi, mid: V3) {
	planes := make([dynamic]Bsp_Plane, 0, len(steps) + 6, context.temp_allocator)
	for s in steps {
		pl := t.nodes[s.node].plane
		append(&planes, Bsp_Plane{-pl.n, -pl.d} if s.front else pl)
	}
	for k in 0 ..< 6 {
		nk: V3
		nk[k / 2] = 1 if k % 2 == 1 else -1
		append(&planes, Bsp_Plane{nk, HALF_WORLD})
	}
	bounding = make([dynamic]int, 0, len(steps), context.temp_allocator)
	lo, hi = V3{HALF_WORLD, HALF_WORLD, HALF_WORLD}, -V3{HALF_WORLD, HALF_WORLD, HALF_WORLD}
	corners := 0
	defer if corners > 0 do mid /= f64(corners)
	for i in 0 ..< len(planes) {
		face := brush_face(planes[:], i)
		if face == nil do continue
		for q in face do mid += q
		corners += len(face)
		for q in face do lo, hi = {min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z)}, {max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z)}
		if i < len(steps) do append(&bounding, i)
	}
	return
}

// The collision hull of every node with rock behind it, and the box of every air leaf. The game
// collides with the rock only inside its hull. Hulls are kept as the game reads them: the nodes
// whose planes bound the rock (one whose front faces the rock with HULL_FLIP), -1, then the
// rock's box as six floats (min, max).
@(private)
bsp_hulls :: proc(t: ^Bsp_Tree) {
	t.hulls = make([dynamic]i32, 0, len(t.nodes) * 8, context.temp_allocator)
	t.leaf_box = make([][2]V3, t.leaves, context.temp_allocator)
	if len(t.nodes) == 0 do return
	Visit :: struct {
		node, depth: int,
		via:         Bsp_Step,
	}
	path := make([dynamic]Bsp_Step, 0, 64, context.temp_allocator)
	stack := make([dynamic]Visit, 0, 64, context.temp_allocator)
	append(&stack, Visit{0, 0, {}})
	for len(stack) > 0 {
		v := pop(&stack)
		resize(&path, v.depth)
		if v.depth > 0 do path[v.depth - 1] = v.via
		n := &t.nodes[v.node]
		if n.front >= 0 do append(&stack, Visit{n.front, v.depth + 1, {v.node, true}})
		if n.back >= 0 do append(&stack, Visit{n.back, v.depth + 1, {v.node, false}})
		if n.front < 0 && n.leaf[1] >= 0 {
			steps := make([dynamic]Bsp_Step, 0, len(path) + 1, context.temp_allocator)
			append(&steps, ..path[:])
			append(&steps, Bsp_Step{v.node, true})
			_, lo, hi, _ := bsp_region(t, steps[:])
			t.leaf_box[n.leaf[1]] = {lo, hi}
		}
		if n.back >= 0 do continue
		if n.decor {
			steps := make([dynamic]Bsp_Step, 0, len(path) + 1, context.temp_allocator)
			append(&steps, ..path[:])
			append(&steps, Bsp_Step{v.node, false})
			_, lo, hi, _ := bsp_region(t, steps[:])
			t.leaf_box[n.leaf[0]] = {lo, hi}
			continue
		}
		steps := make([dynamic]Bsp_Step, 0, len(path) + 1, context.temp_allocator)
		append(&steps, ..path[:])
		append(&steps, Bsp_Step{v.node, false})
		bounding, lo, hi, _ := bsp_region(t, steps[:])
		if len(bounding) == 0 do continue   // no room for rock here
		hull := make([dynamic]i32, 0, len(bounding), context.temp_allocator)
		for i in bounding do append(&hull, i32(steps[i].node) | (HULL_FLIP if steps[i].front else 0))
		// shortcut: past HULL_MAX planes the nearest ones are kept and the hull grows; no level has come close.
		kept := hull[max(0, len(hull) - HULL_MAX):]
		n.hull = len(t.hulls)
		append(&t.hulls, ..kept)
		append(&t.hulls, -1)
		for c in ([6]f64{lo.x, lo.y, lo.z, hi.x, hi.y, hi.z}) do append(&t.hulls, transmute(i32)f32(c))
	}
}

// The air leaf a point lies in, or -1 inside rock (and for an empty tree).
bsp_leaf_at :: proc(t: ^Bsp_Tree, p: V3) -> int {
	if len(t.nodes) == 0 do return -1
	i := 0
	for _ in 0 ..< len(t.nodes) {
		n := &t.nodes[i]
		front := dot3(n.plane.n, p) - n.plane.d >= 0
		next := n.front if front else n.back
		if next < 0 do return n.leaf[1 if front else 0]
		i = next
	}
	return -1
}
