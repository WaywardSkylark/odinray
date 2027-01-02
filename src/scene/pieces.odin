// SPDX-License-Identifier: GPL-2.0-or-later
// The separate pieces that models are built of: whether each is closed, how much it holds, which hang loose, and which
// run into each other. None of it stops a model from working, and much of it is meant.
package scene

import "core:math/linalg"
import "core:slice"

// A surface that holds together, in the space all pieces share. Temp memory throughout.
Piece :: struct {
	thing:  int,      // whose it is, as the caller counts them
	group:  int,      // the group of its first face
	tris:   []Piece_Triangle,
	edges:  [][2]Vec3,
	lo, hi: Vec3,
	closed: bool,
	volume: f32,      // of a closed one
	nodes:  [dynamic]Piece_Node,   // made when it is first compared
}
Piece_Triangle :: distinct [3]Vec3
@(private = "file")
Piece_Node :: struct { lo, hi: Vec3, first, count, right: int }   // count 0: the left one is the next, right the other

Piece_Fault :: struct {
	into:   bool,      // two that run into each other, else one that touches nothing
	a, b:   int,       // the things; b -1 when nothing is near a loose one
	groups: [2]int,    // of the pieces, for the worst
	count:  int,
	size:   f32,       // how deep, or how wide the gap is; the worst and the narrowest
}

// The pieces of a mesh, added to `out`. xf takes its points into the shared space.
mesh_pieces :: proc(out: ^[dynamic]Piece, m: ^Mesh, xf: Mat4, thing: int) {
	pts := make([]Vec3, len(m.positions), context.temp_allocator)
	for p, i in m.positions do pts[i] = (xf * [4]f32{p.x, p.y, p.z, 1}).xyz
	root := mesh_weld_groups(m, mesh_same_place(m^))
	parent := make([]int, len(pts), context.temp_allocator)
	for &p, i in parent do p = i
	find :: proc(parent: []int, i: int) -> int {
		i := i
		for parent[i] != i {
			parent[i] = parent[parent[i]]
			i = parent[i]
		}
		return i
	}
	good :: proc(m: ^Mesh, f: Mesh_Face) -> bool {
		if f.count < 3 || int(f.first) + int(f.count) > len(m.corners) do return false
		for c in m.corners[f.first:][:f.count] do if int(c.vertex) >= len(m.positions) || !is_finite(m.positions[c.vertex]) do return false
		return true
	}
	most := 3
	for f in m.faces do if good(m, f) {
		most = max(most, int(f.count))
		a := find(parent, root[m.corners[f.first].vertex])
		for c in m.corners[f.first + 1:][:f.count - 1] do parent[find(parent, root[c.vertex])] = a
	}
	Made :: struct { tris: [dynamic]Piece_Triangle, edges: [dynamic][2]Vec3, group: int }
	made := make([dynamic]Made, context.temp_allocator)
	number := make(map[int]int, context.temp_allocator)
	uses := make(map[Mesh_Edge_Key][2]int, len(m.corners), context.temp_allocator)   // how often, and whose
	buf := make([]u32, (most - 2) * 3, context.temp_allocator)
	for f in m.faces do if good(m, f) {
		whose := find(parent, root[m.corners[f.first].vertex])
		at, known := number[whose]
		if !known {
			at = len(made)
			number[whose] = at
			fresh := Made{group = int(f.group)}
			fresh.tris.allocator, fresh.edges.allocator = context.temp_allocator, context.temp_allocator
			append(&made, fresh)
		}
		for t in 0 ..< mesh_face_triangles(m^, m.positions[:], f, buf) {
			append(&made[at].tris, Piece_Triangle{pts[m.corners[buf[3 * t]].vertex], pts[m.corners[buf[3 * t + 1]].vertex], pts[m.corners[buf[3 * t + 2]].vertex]})
		}
		for k in 0 ..< f.count {
			a, b := m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex
			key := mesh_edge_key(u32(root[a]), u32(root[b]))
			if key.a == key.b do continue
			had := uses[key]
			if had[0] == 0 do append(&made[at].edges, [2]Vec3{pts[a], pts[b]})
			uses[key] = {had[0] + 1, at}
		}
	}
	first := len(out)
	for p in made {
		piece := Piece{thing = thing, group = p.group, tris = p.tris[:], edges = p.edges[:], closed = len(p.tris) > 3, lo = max(f32), hi = min(f32)}
		for t in p.tris do for v in t do piece.lo, piece.hi = linalg.min(piece.lo, v), linalg.max(piece.hi, v)
		middle := (piece.lo + piece.hi) / 2
		for t in p.tris do piece.volume += linalg.dot(t[0] - middle, linalg.cross(t[1] - middle, t[2] - middle)) / 6
		piece.volume = abs(piece.volume)
		piece.nodes.allocator = context.temp_allocator
		append(out, piece)
	}
	for _, use in uses do if use[0] % 2 != 0 do out[first + use[1]].closed = false
}

// How many steps pieces_compare takes before it gives up: about two seconds. 200 balls of 670 faces, each in the next, need fewer.
PIECES_STEPS :: 60_000_000

@(private = "file")
Work :: struct { left: int }

// What is loose and what runs into what. left: the steps that were not needed. Things closer than a ten-thousandth of the whole touch. gave_up: it would
// have taken too long, and the list is not whole.
pieces_compare :: proc(pieces: []Piece, steps := PIECES_STEPS, left: ^int = nil) -> (faults: [dynamic]Piece_Fault, gave_up: bool) {
	faults.allocator = context.temp_allocator
	if len(pieces) < 2 do return
	lo, hi := pieces[0].lo, pieces[0].hi
	for p in pieces do lo, hi = linalg.min(lo, p.lo), linalg.max(hi, p.hi)
	whole := linalg.length(hi - lo)
	TOUCH := whole * 1e-4
	NEAR := whole * 0.05   // a gap up to this has its size said
	work := Work{steps}
	defer if left != nil do left^ = max(work.left, 0)

	// Pairs whose boxes are near, swept along x.
	order := make([]int, len(pieces), context.temp_allocator)
	for &o, i in order do o = i
	context.user_ptr = raw_data(pieces)
	slice.sort_by(order, proc(a, b: int) -> bool {
		p := ([^]Piece)(context.user_ptr)
		return p[a].lo.x < p[b].lo.x
	})
	Pair :: struct { a, b: int }
	apart := make([dynamic]Pair, context.temp_allocator)
	holds := make([]int, len(pieces), context.temp_allocator)   // what holds together
	for &h, i in holds do h = i
	top :: proc(holds: []int, i: int) -> int {
		i := i
		for holds[i] != i do i = holds[i]
		return i
	}
	for ai, k in order {
		a := &pieces[ai]
		for bi in order[k + 1:] {
			b := &pieces[bi]
			if b.lo.x > a.hi.x + NEAR do break
			work.left -= 1
			gap := box_gap(a.lo, a.hi, b.lo, b.hi)
			if gap > NEAR do continue
			if gap <= TOUCH {
				depth := max(piece_depth(a, b, 2 * TOUCH, &work), piece_depth(b, a, 2 * TOUCH, &work))
				if depth == 0 do depth = piece_shared(a, b, 2 * TOUCH, &work)
				if depth > 0 {
					fault_add(&faults, true, pieces, ai, bi, depth)
					work.left -= len(faults)   // it looked through them
				}
				if depth > 0 || top(holds, ai) != top(holds, bi) && piece_distance(a, b, TOUCH, &work) <= TOUCH {
					holds[top(holds, ai)] = top(holds, bi)
					continue
				}
			}
			append(&apart, Pair{ai, bi})
			if work.left < 0 do return faults, true
		}
	}
	// The largest lot is the model; every other hangs loose.
	Lot :: struct { size: f32, biggest: int, alone: f32, gap: f32, near: int }
	lots := make([]Lot, len(pieces), context.temp_allocator)
	for p, i in pieces {
		l := &lots[top(holds, i)]
		size := linalg.length(p.hi - p.lo)
		if l.size == 0 do l^ = {biggest = i, gap = max(f32), near = -1}
		l.size += size
		if size > l.alone do l.biggest, l.alone = i, size
	}
	main := 0
	for l, i in lots do if l.size > lots[main].size do main = i
	for pair in apart {
		a, b := top(holds, pair.a), top(holds, pair.b)
		if a == b do continue
		most := max(lots[a].gap if a != main else 0, lots[b].gap if b != main else 0)
		gap := piece_distance(&pieces[pair.a], &pieces[pair.b], min(NEAR, most), &work)
		if work.left < 0 do return faults, true
		if gap >= NEAR do continue
		if gap < lots[a].gap do lots[a].gap, lots[a].near = gap, pair.b
		if gap < lots[b].gap do lots[b].gap, lots[b].near = gap, pair.a
	}
	for l, i in lots do if l.size > 0 && i != main do fault_add(&faults, false, pieces, l.biggest, l.near, l.gap if l.near >= 0 else 0)
	return
}

// One fault for the same between the same things; of two that run into each other the smaller comes first.
@(private = "file")
fault_add :: proc(faults: ^[dynamic]Piece_Fault, into: bool, pieces: []Piece, a, b: int, size: f32) {
	a, b := a, b
	if into && linalg.length(pieces[a].hi - pieces[a].lo) > linalg.length(pieces[b].hi - pieces[b].lo) do a, b = b, a
	f := Piece_Fault{into, pieces[a].thing, pieces[b].thing if b >= 0 else -1, {pieces[a].group, pieces[b].group if b >= 0 else 0}, 1, size}
	for &had in faults do if had.into == into && (had.a == f.a && had.b == f.b || into && had.a == f.b && had.b == f.a) {
		had.count += 1
		if into ? size > had.size : size < had.size do had.size, had.a, had.b, had.groups = size, f.a, f.b, f.groups
		return
	}
	append(faults, f)
}

@(private = "file")
box_gap :: proc(alo, ahi, blo, bhi: Vec3) -> f32 {
	return linalg.length(linalg.max(linalg.max(blo - ahi, alo - bhi), Vec3(0)))
}

// The triangles in a tree of boxes: each half sorted along its longest side.
@(private = "file")
piece_tree :: proc(p: ^Piece) {
	if len(p.nodes) > 0 do return
	build :: proc(p: ^Piece, first, count: int) -> int {
		at := len(p.nodes)
		append(&p.nodes, Piece_Node{lo = max(f32), hi = min(f32), first = first, count = count})
		n := &p.nodes[at]
		tris := p.tris[first:][:count]
		for t in tris do for v in t do n.lo, n.hi = linalg.min(n.lo, v), linalg.max(n.hi, v)
		if count <= 4 do return at
		size := n.hi - n.lo
		switch {
		case size.x >= size.y && size.x >= size.z: slice.sort_by(tris, proc(a, b: Piece_Triangle) -> bool { return a[0].x + a[1].x + a[2].x < b[0].x + b[1].x + b[2].x })
		case size.y >= size.z:                     slice.sort_by(tris, proc(a, b: Piece_Triangle) -> bool { return a[0].y + a[1].y + a[2].y < b[0].y + b[1].y + b[2].y })
		case:                                      slice.sort_by(tris, proc(a, b: Piece_Triangle) -> bool { return a[0].z + a[1].z + a[2].z < b[0].z + b[1].z + b[2].z })
		}
		n.count = 0
		build(p, first, count / 2)
		p.nodes[at].right = build(p, first + count / 2, count - count / 2)   // n may have moved
		return at
	}
	reserve(&p.nodes, len(p.tris))
	build(p, 0, len(p.tris))
}

// The distance between two pieces when it is under `limit`, else the limit.
@(private = "file")
piece_distance :: proc(a, b: ^Piece, limit: f32, work: ^Work) -> f32 {
	piece_tree(a)
	piece_tree(b)
	best := limit
	walk :: proc(a, b: ^Piece, i, j: int, best: ^f32, work: ^Work) {
		work.left -= 1
		if work.left < 0 || best^ <= 0 do return
		m, n := a.nodes[i], b.nodes[j]
		if box_gap(m.lo, m.hi, n.lo, n.hi) >= best^ && box_gap(m.lo, m.hi, n.lo, n.hi) > 0 do return
		if m.count > 0 && n.count > 0 {
			work.left -= m.count * n.count * 4
			for s in a.tris[m.first:][:m.count] do for t in b.tris[n.first:][:n.count] do best^ = min(best^, triangle_distance(s, t))
			return
		}
		if n.count > 0 || m.count == 0 && linalg.length2(m.hi - m.lo) > linalg.length2(n.hi - n.lo) {
			walk(a, b, i + 1, j, best, work)
			walk(a, b, m.right, j, best, work)
		} else {
			walk(a, b, i, j + 1, best, work)
			walk(a, b, i, n.right, best, work)
		}
	}
	walk(a, b, 0, 0, &best, work)
	return best
}

// How deep a's corners, edges and faces reach into a closed b, 0 for not deeper than `least`. What goes right through is
// as deep as the middle of its way.
@(private = "file")
piece_depth :: proc(a, b: ^Piece, least: f32, work: ^Work) -> (depth: f32) {
	if !b.closed do return 0
	lo, hi := linalg.max(a.lo, b.lo), linalg.min(a.hi, b.hi)
	for axis in 0 ..< 3 do if hi[axis] - lo[axis] < least do return 0
	piece_tree(b)
	probe :: proc(b: ^Piece, p: Vec3, least: f32, depth: ^f32, work: ^Work) {
		for axis in 0 ..< 3 do if p[axis] < b.lo[axis] + least || p[axis] > b.hi[axis] - least do return
		far := piece_nearest(b, p, work)
		if far > max(least, depth^) && piece_holds(b, p, work) do depth^ = far
	}
	crossings := make([dynamic]f32, context.temp_allocator)
	for e in a.edges {
		work.left -= 1
		if work.left < 0 do return
		elo, ehi := linalg.min(e[0], e[1]), linalg.max(e[0], e[1])
		if box_gap(elo, ehi, b.lo, b.hi) > 0 do continue
		probe(b, e[0], least, &depth, work)
		probe(b, e[1], least, &depth, work)
		clear(&crossings)
		piece_crossings(b, e[0], e[1] - e[0], 0, 1, &crossings, work)
		if len(crossings) == 0 do continue
		append(&crossings, 0, 1)
		slice.sort(crossings[:])
		for t, k in crossings[1:] do if t - crossings[k] > 1e-5 do probe(b, e[0] + (e[1] - e[0]) * ((t + crossings[k]) / 2), least, &depth, work)
	}
	for t in a.tris do probe(b, (t[0] + t[1] + t[2]) / 3, least, &depth, work)
	return
}

// How deep two closed pieces share a space that no corner or edge of theirs is inside of: bars of one thickness that
// cross, or the same piece twice. 27 places in it are tried.
@(private = "file")
piece_shared :: proc(a, b: ^Piece, least: f32, work: ^Work) -> (depth: f32) {
	if !a.closed || !b.closed do return 0
	lo, hi := linalg.max(a.lo, b.lo), linalg.min(a.hi, b.hi)
	for axis in 0 ..< 3 do if hi[axis] - lo[axis] < least do return 0
	piece_tree(a)
	piece_tree(b)
	for i in 0 ..< 27 {
		if work.left < 0 do return
		p := lo + (hi - lo) * Vec3{f32(i % 3 + 1), f32(i / 3 % 3 + 1), f32(i / 9 + 1)} / 4
		far := min(piece_nearest(a, p, work), piece_nearest(b, p, work))
		if far > max(least, depth) && piece_holds(a, p, work) && piece_holds(b, p, work) do depth = far
	}
	return
}

@(private = "file")
piece_nearest :: proc(p: ^Piece, at: Vec3, work: ^Work) -> f32 {
	best := max(f32)
	walk :: proc(p: ^Piece, i: int, at: Vec3, best: ^f32, work: ^Work) {
		work.left -= 1
		n := p.nodes[i]
		if box_gap(at, at, n.lo, n.hi) >= best^ do return
		if n.count > 0 {
			work.left -= n.count
			for t in p.tris[n.first:][:n.count] do best^ = min(best^, linalg.length(at - triangle_nearest(at, t)))
			return
		}
		l, r := p.nodes[i + 1], p.nodes[n.right]
		if box_gap(at, at, l.lo, l.hi) <= box_gap(at, at, r.lo, r.hi) {
			walk(p, i + 1, at, best, work)
			walk(p, n.right, at, best, work)
		} else {
			walk(p, n.right, at, best, work)
			walk(p, i + 1, at, best, work)
		}
	}
	walk(p, 0, at, &best, work)
	return best
}

// Where o + d * t goes through the piece, for t from `low` to `high`.
@(private = "file")
piece_crossings :: proc(p: ^Piece, o, d: Vec3, low, high: f32, out: ^[dynamic]f32, work: ^Work) {
	walk :: proc(p: ^Piece, i: int, o, d: Vec3, low, high: f32, out: ^[dynamic]f32, work: ^Work) {
		work.left -= 1
		n := p.nodes[i]
		a, b := low, high
		for axis in 0 ..< 3 {
			if abs(d[axis]) < 1e-20 {
				if o[axis] < n.lo[axis] || o[axis] > n.hi[axis] do return
				continue
			}
			x, y := (n.lo[axis] - o[axis]) / d[axis], (n.hi[axis] - o[axis]) / d[axis]
			a, b = max(a, min(x, y)), min(b, max(x, y))
		}
		if a > b + 1e-5 * (1 + abs(b)) do return   // a flat box has no thickness to hit
		if n.count == 0 {
			walk(p, i + 1, o, d, low, high, out, work)
			walk(p, n.right, o, d, low, high, out, work)
			return
		}
		work.left -= n.count
		for t in p.tris[n.first:][:n.count] {
			u, v := t[1] - t[0], t[2] - t[0]
			h := linalg.cross(d, v)
			det := linalg.dot(u, h)
			if det == 0 do continue
			s := o - t[0]
			x := linalg.dot(s, h) / det
			q := linalg.cross(s, u)
			y := linalg.dot(d, q) / det
			if x < 0 || y < 0 || x + y > 1 do continue
			if at := linalg.dot(v, q) / det; at > low && at < high do append(out, at)
		}
	}
	walk(p, 0, o, d, low, high, out, work)
}

// Whether a closed piece has the point inside: two of three rays that go no usual way say so.
@(private = "file")
piece_holds :: proc(p: ^Piece, at: Vec3, work: ^Work) -> bool {
	inside := 0
	hits := make([dynamic]f32, context.temp_allocator)
	for way, k in ([3]Vec3{{0.8017, 0.3511, 0.4839}, {-0.2713, 0.8831, 0.3829}, {0.1931, -0.5417, 0.8181}}) {
		clear(&hits)
		piece_crossings(p, at, way, 0, max(f32), &hits, work)
		if len(hits) % 2 == 1 do inside += 1
		if inside == 2 || k == 1 && inside == 0 do break
	}
	return inside == 2
}

@(private = "file")
triangle_nearest :: proc(p: Vec3, t: Piece_Triangle) -> Vec3 {
	dot :: linalg.dot
	ab, ac, ap := t[1] - t[0], t[2] - t[0], p - t[0]
	d1, d2 := dot(ab, ap), dot(ac, ap)
	if d1 <= 0 && d2 <= 0 do return t[0]
	bp := p - t[1]
	d3, d4 := dot(ab, bp), dot(ac, bp)
	if d3 >= 0 && d4 <= d3 do return t[1]
	vc := d1 * d4 - d3 * d2
	if vc <= 0 && d1 >= 0 && d3 <= 0 do return t[0] + ab * (d1 / (d1 - d3)) if d1 != d3 else t[0]
	cp := p - t[2]
	d5, d6 := dot(ab, cp), dot(ac, cp)
	if d6 >= 0 && d5 <= d6 do return t[2]
	vb := d5 * d2 - d1 * d6
	if vb <= 0 && d2 >= 0 && d6 <= 0 do return t[0] + ac * (d2 / (d2 - d6)) if d2 != d6 else t[0]
	va := d3 * d6 - d5 * d4
	if va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0 {
		sum := (d4 - d3) + (d5 - d6)
		return t[1] + (t[2] - t[1]) * ((d4 - d3) / sum) if sum != 0 else t[1]
	}
	sum := va + vb + vc
	return t[0] + ab * (vb / sum) + ac * (vc / sum) if sum != 0 else t[0]
}

@(private = "file")
triangle_distance :: proc(a, b: Piece_Triangle) -> f32 {
	best := max(f32)
	for p in a do best = min(best, linalg.length(p - triangle_nearest(p, b)))
	for p in b do best = min(best, linalg.length(p - triangle_nearest(p, a)))
	for i in 0 ..< 3 do for j in 0 ..< 3 do best = min(best, segment_distance(a[i], a[(i + 1) % 3], b[j], b[(j + 1) % 3]))
	for i in 0 ..< 3 do if segment_hits(a[i], a[(i + 1) % 3], b) || segment_hits(b[i], b[(i + 1) % 3], a) do return 0
	return best
}

@(private = "file")
segment_hits :: proc(p, q: Vec3, t: Piece_Triangle) -> bool {
	u, v, d := t[1] - t[0], t[2] - t[0], q - p
	h := linalg.cross(d, v)
	det := linalg.dot(u, h)
	if det == 0 do return false
	s := p - t[0]
	x := linalg.dot(s, h) / det
	c := linalg.cross(s, u)
	y, at := linalg.dot(d, c) / det, linalg.dot(v, c) / det
	return x >= 0 && y >= 0 && x + y <= 1 && at >= 0 && at <= 1
}

@(private = "file")
segment_distance :: proc(p1, q1, p2, q2: Vec3) -> f32 {
	d1, d2, r := q1 - p1, q2 - p2, p1 - p2
	a, e, f := linalg.dot(d1, d1), linalg.dot(d2, d2), linalg.dot(d2, r)
	if a == 0 || e == 0 do return max(f32)   // a point: the corners are looked at by themselves
	b, c := linalg.dot(d1, d2), linalg.dot(d1, r)
	det := a * e - b * b
	s := clamp((b * f - c * e) / det, 0, 1) if det > 1e-12 * a * e else 0
	t := (b * s + f) / e
	if t < 0 do t, s = 0, clamp(-c / a, 0, 1)
	else if t > 1 do t, s = 1, clamp((b - c) / a, 0, 1)
	return linalg.length((p1 + d1 * s) - (p2 + d2 * t))
}
