// SPDX-License-Identifier: GPL-2.0-or-later
// Fewer triangles for a model that is seen small: the cheapest edge is taken out first, its point moved onto a
// neighbour. No point gets a new place, so frames, bones and texture positions stay the model's own.
package scene

import "core:container/priority_queue"
import "core:math"
import "core:math/linalg"

// The share of triangles a model's two far versions are to have, and how much of its outline may differ.
FAR_SHARES :: [2]f32{0.5, 0.25}
FAR_OUTLINE :: [2]f32{0.01, 0.03}

@(private = "file") Vec3d :: [3]f64
// The squared distance from some planes, weighed: a symmetric matrix, a vector and a number.
@(private = "file") Planes :: struct { xx, xy, xz, yy, yz, zz, x, y, z, one: f64 }
@(private = "file") Collapse :: struct { cost: f64, from, to: int, stamp: u32 }   // moves the point `from` onto `to`

@(private = "file")
Simplify :: struct {
	m:       ^Mesh,
	poses:   [][]Vec3,          // the frames the cost looks at
	frames:  []^[dynamic]Vec3,  // all of them: no face may turn over in any
	place:   []int,             // each point's place: points in one spot are one
	alive:   []bool,            // triangles
	around:  [][dynamic]int,    // each place's triangles
	planes:  [][]Planes,        // per pose and place
	area:    []f64,             // of the triangles that met at each place
	stamp:   []u32,             // changes when a place's costs do
	queue:   priority_queue.Priority_Queue(Collapse),
	near, near_b: [dynamic]int, // room for lists of neighbours
	keep_rims: bool,
}

// Whether a face border shows: two faces that meet there belong to different groups, and so may wear different looks.
mesh_looks_border :: proc(m: Mesh, a, b: int) -> bool { return m.faces[a].group != m.faces[b].group }

@(private = "file")
planes_add :: proc(q: ^Planes, n: Vec3d, d, w: f64) {
	q.xx += w * n.x * n.x; q.xy += w * n.x * n.y; q.xz += w * n.x * n.z
	q.yy += w * n.y * n.y; q.yz += w * n.y * n.z; q.zz += w * n.z * n.z
	q.x += w * n.x * d; q.y += w * n.y * d; q.z += w * n.z * d
	q.one += w * d * d
}

@(private = "file")
planes_join :: proc(q: ^Planes, o: Planes) {
	q.xx += o.xx; q.xy += o.xy; q.xz += o.xz; q.yy += o.yy; q.yz += o.yz; q.zz += o.zz
	q.x += o.x; q.y += o.y; q.z += o.z; q.one += o.one
}

@(private = "file")
planes_at :: proc(q: Planes, p: Vec3d) -> f64 {
	return max(0, p.x * (q.xx * p.x + 2 * (q.xy * p.y + q.xz * p.z + q.x)) + p.y * (q.yy * p.y + 2 * (q.yz * p.z + q.y)) + p.z * (q.zz * p.z + 2 * q.z) + q.one)
}

@(private = "file")
wide :: proc(v: Vec3) -> Vec3d { return {f64(v.x), f64(v.y), f64(v.z)} }

@(private = "file")
place_of :: proc(s: ^Simplify, corner: int) -> int { return s.place[s.m.corners[corner].vertex] }

// The triangle's corner at a place, or -1.
@(private = "file")
corner_at :: proc(s: ^Simplify, tri, place: int) -> int {
	for c in 3 * tri ..< 3 * tri + 3 do if place_of(s, c) == place do return c
	return -1
}

// The live triangles on the edge between two places: the first two, and how many there are.
@(private = "file")
on_edge :: proc(s: ^Simplify, a, b: int) -> (tris: [2]int, count: int) {
	for t in s.around[a] do if s.alive[t] && corner_at(s, t, b) >= 0 {
		if count < 2 do tris[count] = t
		count += 1
	}
	return
}

@(private = "file")
tri_normal :: proc(s: ^Simplify, pos: []Vec3, t: int) -> Vec3d {
	c := s.m.corners[3 * t:][:3]
	a := wide(pos[c[0].vertex])
	return linalg.cross(wide(pos[c[1].vertex]) - a, wide(pos[c[2].vertex]) - a)
}

// Whether two corners are one: a picture position worked out twice may differ in its last digits.
@(private = "file")
same_corner :: proc(a, b: Mesh_Corner) -> bool {
	near :: proc(a, b: [2]f32) -> bool { return abs(a.x - b.x) < 1e-5 && abs(a.y - b.y) < 1e-5 }
	return a.vertex == b.vertex && near(a.uv, b.uv) && near(a.light_uv, b.light_uv) && a.color == b.color
}

@(private = "file")
Border :: enum { None, Seam, Shape, Rim, Crowded }

// What makes an edge one that has to stay a line: Shape shows in the model's form or looks, Seam only in its picture.
@(private = "file")
border_of :: proc(s: ^Simplify, a, b: int) -> Border {
	t, count := on_edge(s, a, b)
	if count == 1 do return .Rim
	if count != 2 do return .Crowded
	if mesh_looks_border(s.m^, t[0], t[1]) do return .Shape
	if s.m.faces[t[0]].smooth != s.m.faces[t[1]].smooth do return .Shape
	if !s.m.faces[t[0]].smooth {
		n, o := tri_normal(s, s.poses[0], t[0]), tri_normal(s, s.poses[0], t[1])
		if linalg.dot(n, o) < 0.866 * linalg.length(n) * linalg.length(o) do return .Shape   // 30 degrees
	}
	for p in ([2]int{a, b}) do if !same_corner(s.m.corners[corner_at(s, t[0], p)], s.m.corners[corner_at(s, t[1], p)]) do return .Seam
	return .None
}

@(private = "file")
neighbours :: proc(s: ^Simplify, a: int, out: ^[dynamic]int) {
	clear(out)
	for t in s.around[a] do if s.alive[t] do next: for c in 3 * t ..< 3 * t + 3 {
		p := place_of(s, c)
		if p == a do continue
		for o in out do if o == p do continue next
		append(out, p)
	}
}

// Whether a point may leave, and only along a border: one on no border goes anywhere, one on a line along the line,
// one where lines meet or end stays.
@(private = "file")
Ways :: enum { Free, Along, Fixed }

@(private = "file")
ways_of :: proc(s: ^Simplify, a: int, near: []int) -> Ways {
	lines := 0
	for b in near do switch border_of(s, a, b) {
	case .None:
	case .Crowded: return .Fixed
	case .Rim:
		if s.keep_rims do return .Fixed
		lines += 1
	case .Seam, .Shape: lines += 1
	}
	return .Free if lines == 0 else .Along if lines == 2 else .Fixed
}

// The corner that takes a corner's place when its point moves from a to b: the one across the shared edge that wears
// the same picture. ok is false when no triangle on the edge says which, or two disagree.
@(private = "file")
corner_after_move :: proc(s: ^Simplify, corner, a, b: int) -> (after: Mesh_Corner, ok: bool) {
	tris, count := on_edge(s, a, b)
	for t in tris[:min(count, 2)] {
		if !same_corner(s.m.corners[corner_at(s, t, a)], s.m.corners[corner]) || s.m.faces[t].group != s.m.faces[corner / 3].group do continue
		c := s.m.corners[corner_at(s, t, b)]
		if ok && !same_corner(c, after) do return {}, false
		after, ok = c, true
	}
	return
}

@(private = "file")
uv_area :: proc(a, b, c: [2]f32) -> f32 { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }

// What moving a onto b costs, s.near being a's neighbours, or ok false when it would spoil the surface.
@(private = "file")
collapse_cost :: proc(s: ^Simplify, a, b: int, ways: Ways) -> (cost: f64, ok: bool) {
	if ways == .Fixed || ways == .Along && border_of(s, a, b) == .None do return 0, false
	_, shared := on_edge(s, a, b)
	// Only the edge's own triangles may close up: any other neighbour in common would pinch the surface.
	common := 0
	neighbours(s, b, &s.near_b)
	for p in s.near do for q in s.near_b do if p == q do common += 1
	if common != shared do return 0, false

	length := linalg.length(wide(s.poses[0][b]) - wide(s.poses[0][a]))
	slid: f64
	for t in s.around[a] {
		if !s.alive[t] || corner_at(s, t, b) >= 0 do continue
		c := corner_at(s, t, a)
		after, found := corner_after_move(s, c, a, b)
		if !found do return 0, false
		k1, k2 := 3 * t + (c - 3 * t + 1) % 3, 3 * t + (c - 3 * t + 2) % 3
		// The place the triangle would take must be free.
		p1, p2 := place_of(s, k1), place_of(s, k2)
		for o in s.around[b] do if s.alive[o] && corner_at(s, o, p1) >= 0 && corner_at(s, o, p2) >= 0 do return 0, false
		// How far the picture slides: where this triangle would have it at b, against where b has it.
		c0, c1, c2 := s.m.corners[c].uv, s.m.corners[k1].uv, s.m.corners[k2].uv
		was, now := uv_area(c0, c1, c2), uv_area(after.uv, c1, c2)
		if was * now < 0 && abs(now) > 1e-9 do return 0, false   // it would run backwards
		n := tri_normal(s, s.poses[0], t)
		nn := linalg.dot(n, n)
		if nn < 1e-24 || abs(was) < 1e-12 do continue
		pos := s.poses[0]
		at, e1, e2 := wide(pos[a]), wide(pos[p1]), wide(pos[p2])
		d := wide(pos[b]) - at
		u := linalg.dot(linalg.cross(d, e2 - at), n) / nn
		v := linalg.dot(linalg.cross(e1 - at, d), n) / nn
		off: f64
		for k in 0 ..< 2 {
			e := f64(c0[k]) + u * f64(c1[k] - c0[k]) + v * f64(c2[k] - c0[k]) - f64(after.uv[k])
			off += e * e
		}
		size := math.sqrt(nn)
		slid += 0.5 * size * off * size / f64(abs(was))
	}
	for planes, i in s.planes {
		p := wide(s.poses[i][b])
		cost += planes_at(planes[a], p) + planes_at(planes[b], p)
	}
	cost /= f64(len(s.planes))
	// On a flat field every point is free: short edges first keep its triangles even.
	return cost + 0.05 * slid + 1e-6 * s.area[a] * length * length, true
}

// No face may turn over, or all but close up, in any frame.
@(private = "file")
turns_over :: proc(s: ^Simplify, a, b: int) -> bool {
	for t in s.around[a] {
		if !s.alive[t] || corner_at(s, t, b) >= 0 do continue
		c := corner_at(s, t, a)
		p1, p2 := place_of(s, 3 * t + (c - 3 * t + 1) % 3), place_of(s, 3 * t + (c - 3 * t + 2) % 3)
		for frame in s.frames {
			e1, e2 := wide(frame[p1]), wide(frame[p2])
			d := e2 - e1
			before, after := linalg.cross(e1 - wide(frame[a]), d), linalg.cross(e1 - wide(frame[b]), d)
			l0, l1 := linalg.length(before), linalg.length(after)
			if l0 < 1e-12 do continue
			if linalg.dot(before, after) < 0.25 * l0 * l1 do return true
			far := max(linalg.dot(d, d), linalg.dot(e1 - wide(frame[b]), e1 - wide(frame[b])), linalg.dot(e2 - wide(frame[b]), e2 - wide(frame[b])))
			was := max(linalg.dot(d, d), linalg.dot(e1 - wide(frame[a]), e1 - wide(frame[a])), linalg.dot(e2 - wide(frame[a]), e2 - wide(frame[a])))
			if l1 < 0.02 * far && l1 * was < l0 * far do return true   // a needle, and thinner than it was
		}
	}
	return false
}

@(private = "file")
offer :: proc(s: ^Simplify, a: int) {
	s.stamp[a] += 1
	neighbours(s, a, &s.near)
	ways := ways_of(s, a, s.near[:])
	if ways == .Fixed do return
	for b in s.near do if cost, ok := collapse_cost(s, a, b, ways); ok do priority_queue.push(&s.queue, Collapse{cost, a, b, s.stamp[a]})
}

// Take triangles out until `share` of them is left, or no edge can go without spoiling the model. Faces become
// triangles. keep_rims leaves open edges as they are, for a part that has to go on fitting another.
mesh_simplify :: proc(m: ^Mesh, share: f32, keep_rims := false) -> (before, after: int) {
	POSES :: 8
	if len(m.faces) == 0 || !mesh_triangulate(m, nil) do return
	before = len(m.faces)
	after = before
	target := max(1, int(math.ceil(f32(before) * clamp(share, 0, 1))))
	if target >= before do return
	temp := context.temp_allocator
	n := len(m.positions)
	s := Simplify{m = m, keep_rims = keep_rims}
	s.near.allocator, s.near_b.allocator = temp, temp
	s.place = mesh_weld_groups(m, mesh_same_place(m^))
	s.frames = mesh_all_frames(m)

	// The poses the cost looks at: some of the frames, or of its keys' moves.
	baked: Mesh
	defer mesh_destroy(&baked)
	all := s.frames
	if len(m.keys) > 0 && len(m.frames) == 0 {
		baked = mesh_bake_keys(m^)
		all = mesh_all_frames(&baked)
	}
	s.poses = make([][]Vec3, min(POSES, len(all)), temp)
	for &p, i in s.poses do p = all[i * len(all) / len(s.poses)][:]

	s.alive = make([]bool, before, temp)
	s.around = make([][dynamic]int, n, temp)
	for &list in s.around do list.allocator = temp
	s.area = make([]f64, n, temp)
	s.stamp = make([]u32, n, temp)
	s.planes = make([][]Planes, len(s.poses), temp)
	for &p in s.planes do p = make([]Planes, n, temp)
	for t in 0 ..< before {
		p := [3]int{place_of(&s, 3 * t), place_of(&s, 3 * t + 1), place_of(&s, 3 * t + 2)}
		if p[0] == p[1] || p[1] == p[2] || p[2] == p[0] {   // it has closed up already
			after -= 1
			continue
		}
		s.alive[t] = true
		for i in p do append(&s.around[i], t)
	}
	for t in 0 ..< before do if s.alive[t] do for pos, i in s.poses {
		normal := tri_normal(&s, pos, t)
		l := linalg.length(normal)
		if l < 1e-24 do continue
		normal /= l
		p := [3]int{place_of(&s, 3 * t), place_of(&s, 3 * t + 1), place_of(&s, 3 * t + 2)}
		for a in p {
			planes_add(&s.planes[i][a], normal, -linalg.dot(normal, wide(pos[a])), 0.5 * l)
			if i == 0 do s.area[a] += 0.5 * l
		}
		// A line that shows holds its points with a plane across the face, so it stays where it is.
		for a, k in p {
			b := p[(k + 1) % 3]
			hold: f64
			#partial switch border_of(&s, a, b) {
			case .Rim: hold = 4
			case .Shape: hold = 1
			}
			if hold == 0 do continue
			along := wide(pos[b]) - wide(pos[a])
			across := linalg.cross(along, normal)
			if l := linalg.length(across); l > 1e-12 {
				across /= l
				for q in ([2]int{a, b}) do planes_add(&s.planes[i][q], across, -linalg.dot(across, wide(pos[a])), hold * linalg.dot(along, along))
			}
		}
	}

	priority_queue.init(&s.queue, proc(a, b: Collapse) -> bool {
		if a.cost != b.cost do return a.cost < b.cost
		return a.from < b.from if a.from != b.from else a.to < b.to
	}, priority_queue.default_swap_proc(Collapse), allocator = temp)
	for a in 0 ..< n do if len(s.around[a]) > 0 do offer(&s, a)

	moved := make([dynamic]Mesh_Corner, temp)
	touched := make([dynamic]int, temp)
	for after > target && priority_queue.len(s.queue) > 0 {
		c := priority_queue.pop(&s.queue)
		if c.stamp != s.stamp[c.from] || turns_over(&s, c.from, c.to) do continue
		// Every corner's new one first: they are read from the triangles that close up.
		clear(&moved)
		for t in s.around[c.from] {
			corner: Mesh_Corner
			if s.alive[t] && corner_at(&s, t, c.to) < 0 do corner, _ = corner_after_move(&s, corner_at(&s, t, c.from), c.from, c.to)
			append(&moved, corner)
		}
		neighbours(&s, c.from, &touched)
		for t, i in s.around[c.from] {
			if !s.alive[t] do continue
			if corner_at(&s, t, c.to) >= 0 {
				s.alive[t] = false
				after -= 1
				continue
			}
			m.corners[corner_at(&s, t, c.from)] = moved[i]
			append(&s.around[c.to], t)
		}
		clear(&s.around[c.from])
		for &planes in s.planes do planes_join(&planes[c.to], planes[c.from])
		s.area[c.to] += s.area[c.from]
		s.stamp[c.from] += 1
		for p in touched {
			kept := 0
			for t in s.around[p] do if s.alive[t] {
				s.around[p][kept] = t
				kept += 1
			}
			resize(&s.around[p], kept)
		}
		// What it costs to move onto c.to, and whether one may, has changed for all its neighbours.
		neighbours(&s, c.to, &touched)
		offer(&s, c.to)
		for p in touched do offer(&s, p)
	}

	kept := 0
	for t in 0 ..< before do if s.alive[t] {
		copy(m.corners[3 * kept:][:3], m.corners[3 * t:][:3])
		f := m.faces[t]
		m.faces[kept] = {u32(3 * kept), 3, f.group, f.smooth}
		kept += 1
	}
	resize(&m.corners, 3 * kept)
	resize(&m.faces, kept)
	mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return
}

// How much of one model's outline the other's misses or adds, as a share of the first one's area, seen from 12 sides
// spread over half a ball (from behind an outline is the same).
mesh_outline_off :: proc(a, b: Mesh) -> f32 {
	SIDES, N :: 12, 256
	lo, hi := Vec3(max(f32)), Vec3(min(f32))
	for m in ([2]Mesh{a, b}) do for c in m.corners do lo, hi = linalg.min(lo, m.positions[c.vertex]), linalg.max(hi, m.positions[c.vertex])
	radius := linalg.length(hi - lo) / 2
	if !(radius > 0) do return 0
	middle := (lo + hi) / 2
	masks := [2][]bool{make([]bool, N * N, context.temp_allocator), make([]bool, N * N, context.temp_allocator)}
	size, off := 0, 0
	for side in 0 ..< SIDES {
		up := (f32(side) + 0.5) / SIDES
		sn, cs := math.sincos(f32(side) * 2.3999632)   // the golden angle
		flat := math.sqrt(1 - up * up)
		to := Vec3{cs * flat, up, sn * flat}
		right := linalg.normalize(linalg.cross(Vec3{0, 1, 0}, to))
		over := linalg.cross(to, right)
		for m, i in ([2]Mesh{a, b}) {
			for &x in masks[i] do x = false
			tri: [3 * 64]u32
			for f in m.faces {
				if f.count > 66 do continue
				for t in 0 ..< mesh_face_triangles(m, m.positions[:], f, tri[:]) {
					p: [3][2]f32
					for &q, k in p {
						v := (m.positions[m.corners[tri[3 * t + k]].vertex] - middle) / radius
						q = ([2]f32{linalg.dot(v, right), linalg.dot(v, over)} + 1) * N / 2
					}
					outline_fill(masks[i], N, p)
				}
			}
		}
		for x, i in masks[0] {
			if x do size += 1
			if x != masks[1][i] do off += 1
		}
	}
	return f32(off) / f32(max(size, 1))
}

@(private = "file")
outline_fill :: proc(mask: []bool, n: int, p: [3][2]f32) {
	area := uv_area(p[0], p[1], p[2])
	if area == 0 do return
	lo, hi := linalg.min(p[0], p[1], p[2]), linalg.max(p[0], p[1], p[2])
	for y in max(int(lo.y - 0.5), 0) ..= min(int(hi.y + 0.5), n - 1) do for x in max(int(lo.x - 0.5), 0) ..= min(int(hi.x + 0.5), n - 1) {
		at := [2]f32{f32(x) + 0.5, f32(y) + 0.5}
		if uv_area(p[0], p[1], at) * area >= 0 && uv_area(p[1], p[2], at) * area >= 0 && uv_area(p[2], p[0], at) * area >= 0 do mask[y * n + x] = true
	}
}

// A far version of a model: a copy with `share` of its triangles, or as few as leave no more than `limit` of its
// outline different. The caller destroys it.
// shortcut: it starts again for each share it tries, a second or two for tens of thousands of triangles.
mesh_far :: proc(m: Mesh, share, limit: f32, keep_rims := false) -> (far: Mesh, off: f32) {
	for try := share; ; try = min(1, try * 1.2) {
		far = mesh_clone(m)
		mesh_simplify(&far, try, keep_rims)
		off = mesh_outline_off(m, far)
		if off <= limit || try >= 1 do return
		mesh_destroy(&far)
	}
}
