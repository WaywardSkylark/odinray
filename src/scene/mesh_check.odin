// SPDX-License-Identifier: GPL-2.0-or-later
// What can be wrong with a mesh, and the repairs that are safe to make without asking more.
// Normals are not stored in a mesh (a face's direction comes from its corners), so the one way a
// normal can be missing is a face with no area: Flat.
package scene

import "core:math"
import "core:math/linalg"

// In the order the repairs run: each leaves less for the ones after it.
Mesh_Problem :: enum {
	Bad_Index,      // faces that name points or corners that do not exist
	Not_A_Number,   // points whose place is not a number, or is infinite (and corners' picture places)
	Doubled,        // points at one place in every frame
	Flat,           // faces with no area in any frame
	Wrong_Way,      // faces turned against the rest of their surface
	Crowded_Edge,   // edges with more than two faces
	Hole,           // open edges of a surface that otherwise closes on itself
}
Mesh_Problems :: bit_set[Mesh_Problem]

// What each problem's list numbers, as edit mode picks them.
MESH_PROBLEM_ELEMENT :: [Mesh_Problem]Mesh_Element{
	.Bad_Index = .Face, .Not_A_Number = .Point, .Doubled = .Point, .Flat = .Face,
	.Wrong_Way = .Face, .Crowded_Edge = .Edge, .Hole = .Edge,
}

Mesh_Check :: [Mesh_Problem][dynamic]int

// A surface counts as meant to be closed when the directions of its faces, weighed by area, all
// but cancel out: they do on any closed surface, and add up on a sheet or a leaf.
MEANT_CLOSED :: f32(0.25)

// How close two points of a mesh are to be at one place, in its own units.
mesh_same_place :: proc(m: Mesh) -> f32 {
	lo, hi := Vec3(max(f32)), Vec3(min(f32))
	for p in m.positions do if is_finite(p) do lo, hi = linalg.min(lo, p), linalg.max(hi, p)
	if lo.x > hi.x do return 1e-6
	far := max(linalg.max(linalg.abs(lo)), linalg.max(linalg.abs(hi)))
	return max(1e-5 * linalg.length(hi - lo), 1e-6 * far, 1e-12)
}

@(private)
is_finite :: proc(p: Vec3) -> bool {
	for v in p do if math.is_nan(v) || math.is_inf(v) do return false
	return true
}

// Find every problem. The lists are temp memory.
mesh_check :: proc(m: ^Mesh) -> Mesh_Check {
	look := mesh_look(m)
	return look.found
}

@(private)
Edge_Use :: struct {
	count: int,
	a, b:  int,    // its first two corners
	same:  bool,   // both walk it the same way: one of their faces is turned
}

@(private)
Mesh_Look :: struct {
	found:   Mesh_Check,
	flips:   []bool,   // faces that turning round would make agree
	face_of: []int,    // each corner's face, -1 for none
	edges:   map[Mesh_Edge_Key]Edge_Use,
}

@(private)
corner_after :: proc(m: ^Mesh, look: ^Mesh_Look, corner: int) -> int {
	f := m.faces[look.face_of[corner]]
	return int(f.first) + (corner - int(f.first) + 1) % int(f.count)
}

@(private)
mesh_look :: proc(m: ^Mesh) -> (look: Mesh_Look) {
	for &list in look.found do list.allocator = context.temp_allocator
	look.flips = make([]bool, len(m.faces), context.temp_allocator)
	look.face_of = make([]int, len(m.corners), context.temp_allocator)
	for &f in look.face_of do f = -1
	frames := mesh_all_frames(m)

	lost := make([]bool, len(m.positions), context.temp_allocator)
	for i in 0 ..< len(m.positions) {
		for pos in frames do if i < len(pos) && !is_finite(pos[i]) {
			lost[i] = true
			append(&look.found[.Not_A_Number], i)
			break
		}
	}
	root := mesh_weld_groups(m, mesh_same_place(m^))
	held := make([]int, len(m.positions), context.temp_allocator)
	for r in root do held[r] += 1
	for r, i in root do if held[r] > 1 do append(&look.found[.Doubled], i)

	look.edges = make(map[Mesh_Edge_Key]Edge_Use, len(m.corners), context.temp_allocator)
	in_edges := make([]bool, len(m.faces), context.temp_allocator)
	next_corner :: proc(f: Mesh_Face, k: int) -> int { return int(f.first) + (k + 1) % int(f.count) }
	edge_of :: proc(m: ^Mesh, root: []int, a, b: int) -> Mesh_Edge_Key { return mesh_edge_key(u32(root[m.corners[a].vertex]), u32(root[m.corners[b].vertex])) }
	for f, fi in m.faces {
		bad := f.count < 3 || int(f.first) + int(f.count) > len(m.corners)
		if !bad do for c in m.corners[f.first:][:f.count] do if int(c.vertex) >= len(m.positions) do bad = true
		if bad {
			append(&look.found[.Bad_Index], fi)
			continue
		}
		for k in 0 ..< int(f.count) {
			c := m.corners[int(f.first) + k]
			look.face_of[int(f.first) + k] = fi
			if !is_finite({c.uv.x, c.uv.y, 0}) && !lost[c.vertex] {
				lost[c.vertex] = true
				append(&look.found[.Not_A_Number], int(c.vertex))
			}
		}
		if mesh_face_flat(m, f) do append(&look.found[.Flat], fi)
		// A face whose corners share places down to a line has no edges of its own.
		places := 0
		for k in 0 ..< int(f.count) {
			first := true
			for j in 0 ..< k do if root[m.corners[int(f.first) + j].vertex] == root[m.corners[int(f.first) + k].vertex] do first = false
			if first do places += 1
		}
		if places < 3 do continue
		in_edges[fi] = true
		for k in 0 ..< int(f.count) {
			a, b := int(f.first) + k, next_corner(f, k)
			key := edge_of(m, root, a, b)
			if key.a == key.b do continue
			e := look.edges[key]
			e.count += 1
			switch e.count {
			case 1: e.a = a
			case 2: e.b, e.same = a, root[m.corners[e.a].vertex] == root[m.corners[a].vertex]
			}
			look.edges[key] = e
		}
	}

	// Walk each surface from face to face over the edges two faces share, noting which faces are
	// turned against the first one.
	turned := make([]bool, len(m.faces), context.temp_allocator)
	visited := make([]bool, len(m.faces), context.temp_allocator)
	queue := make([dynamic]int, context.temp_allocator)
	open := make([dynamic]int, context.temp_allocator)
	for start in 0 ..< len(m.faces) {
		if !in_edges[start] || visited[start] do continue
		clear(&queue)
		clear(&open)
		append(&queue, start)
		visited[start] = true
		around: Vec3
		area, volume: f32
		against, twisted := 0, false
		middle := m.positions[m.corners[m.faces[start].first].vertex]
		for at := 0; at < len(queue); at += 1 {
			fi := queue[at]
			f := m.faces[fi]
			if turned[fi] do against += 1
			if n := face_area_vector(m, m.positions[:], f); is_finite(n) {
				if turned[fi] do n = -n
				around += n
				area += linalg.length(n)
				volume += linalg.dot(m.positions[m.corners[f.first].vertex] - middle, n)
			}
			for k in 0 ..< int(f.count) {
				a := int(f.first) + k
				e := look.edges[edge_of(m, root, a, next_corner(f, k))]
				if e.count == 1 do append(&open, a)
				if e.count != 2 do continue
				other := look.face_of[e.b if e.a == a else e.a]
				if other == fi do continue
				if !visited[other] {
					visited[other], turned[other] = true, turned[fi] != e.same
					append(&queue, other)
				} else if turned[other] != (turned[fi] != e.same) {
					twisted = true   // a band with a half twist: no way of turning its faces agrees
				}
			}
		}
		// Fewer faces turn; between equal halves, those that make the outside the outside.
		turn := against * 2 < len(queue) || (against * 2 == len(queue) && volume >= 0)
		if twisted {
			append(&look.found[.Wrong_Way], start)
		} else if against > 0 {
			for fi in queue do look.flips[fi] = turned[fi] == turn
		}
		if area > 0 && linalg.length(around) <= MEANT_CLOSED * area do append(&look.found[.Hole], ..open[:])
	}
	for flip, fi in look.flips do if flip do append(&look.found[.Wrong_Way], fi)
	for f, fi in m.faces do if in_edges[fi] do for k in 0 ..< int(f.count) {
		a := int(f.first) + k
		if e := look.edges[edge_of(m, root, a, next_corner(f, k))]; e.count > 2 && e.a == a do append(&look.found[.Crowded_Edge], a)
	}
	return
}

// Twice a face's area along the way it looks, measured from its first corner, so a mesh far from
// its middle loses nothing.
@(private)
face_area_vector :: proc(m: ^Mesh, pos: []Vec3, f: Mesh_Face) -> (n: Vec3) {
	c := m.corners[f.first:][:f.count]
	o := pos[c[0].vertex]
	for k in 1 ..< len(c) - 1 do n += linalg.cross(pos[c[k].vertex] - o, pos[c[k + 1].vertex] - o)
	return
}

// No area in any frame (a face may fold away in one frame of a model on purpose).
@(private)
mesh_face_flat :: proc(m: ^Mesh, f: Mesh_Face) -> bool {
	c := m.corners[f.first:][:f.count]
	for pos in mesh_all_frames(m) {
		if len(pos) != len(m.positions) do continue
		longest: f32
		for k in 0 ..< len(c) do longest = max(longest, linalg.length2(pos[c[(k + 1) % len(c)].vertex] - pos[c[k].vertex]))
		n := linalg.length(face_area_vector(m, pos[:], f))
		if !(n <= 1e-6 * longest) do return false   // NaN too: that is another problem
	}
	return true
}

// Make the safe repair for one problem. False when nothing changed: there is none for a crowded
// edge, and a hole whose rim meets itself is left.
mesh_fix :: proc(m: ^Mesh, problem: Mesh_Problem) -> bool {
	look := mesh_look(m)
	if len(look.found[problem]) == 0 do return false
	changed := false
	switch problem {
	case .Bad_Index:
		changed = mesh_delete_faces(m, look.found[.Bad_Index][:])
	case .Not_A_Number:
		if len(look.found[.Bad_Index]) > 0 do return false   // its faces cannot be walked yet
		mesh_place_lost_points(m)
		changed = true
	case .Doubled:
		if len(look.found[.Bad_Index]) > 0 do return false
		changed = mesh_weld(m, mesh_same_place(m^)) > 0
	case .Flat:
		if len(look.found[.Bad_Index]) > 0 do return false
		for mesh_drop_flat(m) do changed = true
	case .Wrong_Way:
		for flip, fi in look.flips do if flip do changed |= mesh_flip_face(m, fi)
	case .Crowded_Edge:
	case .Hole:
		if len(look.found[.Bad_Index]) > 0 do return false
		// A rim is followed from point to point, so points at one place must be one point first.
		if mesh_weld(m, mesh_same_place(m^)) > 0 do look = mesh_look(m)
		changed = mesh_fill_holes(m, &look)
	}
	if changed {
		m.version += 1
		mesh_pose_refresh(m)
	}
	return changed
}

// Put each lost point in the middle of the points it shares an edge with, frame by frame. Faces
// with nowhere to put them are removed, with points no face uses.
@(private)
mesh_place_lost_points :: proc(m: ^Mesh) {
	for &c in m.corners do if !is_finite({c.uv.x, c.uv.y, 0}) do c.uv = {}
	lost := make([]bool, len(m.positions), context.temp_allocator)
	sum := make([]Vec3, len(m.positions), context.temp_allocator)
	near := make([]f32, len(m.positions), context.temp_allocator)
	for pos in mesh_all_frames(m) {
		for more := true; more; {
			more = false
			for i in 0 ..< len(sum) do sum[i], near[i] = {}, 0
			for f in m.faces do for k in 0 ..< f.count {
				a, b := m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex
				if !is_finite(pos[a]) && is_finite(pos[b]) do sum[a], near[a] = sum[a] + pos[b], near[a] + 1
				if !is_finite(pos[b]) && is_finite(pos[a]) do sum[b], near[b] = sum[b] + pos[a], near[b] + 1
			}
			for n, i in near do if n > 0 {
				pos[i] = sum[i] / n
				more = true
			}
		}
		for p, i in pos do if !is_finite(p) do lost[i] = true
	}
	gone := make([dynamic]int, context.temp_allocator)
	for f, fi in m.faces do for c in m.corners[f.first:][:f.count] do if lost[c.vertex] {
		append(&gone, fi)
		break
	}
	if !mesh_delete_faces(m, gone[:]) do mesh_drop_unused(m)
}

// Take out the faces with no area. One that lies along a longer edge fills the crack between it
// and two shorter ones: its middle point goes into the face across, so the crack stays shut. A
// face that lies along another flat one waits for the next round. False when none was left.
@(private)
mesh_drop_flat :: proc(m: ^Mesh) -> bool {
	look := mesh_look(m)
	if len(look.found[.Flat]) == 0 do return false
	flat := make([]bool, len(m.faces), context.temp_allocator)
	for fi in look.found[.Flat] do flat[fi] = true
	drop := make([]bool, len(m.faces), context.temp_allocator)
	insert := make(map[int]Mesh_Corner, context.temp_allocator)   // after which corner
	any := false
	beside := make(map[Mesh_Edge_Key][2]int, context.temp_allocator)   // an edge's first two corners in faces with area
	for f, fi in m.faces do if !flat[fi] do for a in int(f.first) ..< int(f.first + f.count) {
		key := mesh_edge_key(m.corners[a].vertex, m.corners[corner_after(m, &look, a)].vertex)
		had, has := beside[key]
		beside[key] = {had[0], a} if has else {a, -1}
	}
	for fi in look.found[.Flat] {
		f := m.faces[fi]
		if f.count != 3 do continue
		long, length := 0, f32(-1)
		for k in 0 ..< 3 {
			a, b := m.corners[int(f.first) + k].vertex, m.corners[int(f.first) + (k + 1) % 3].vertex
			if l := linalg.length(m.positions[b] - m.positions[a]); l > length do long, length = k, l
		}
		a, b := m.corners[int(f.first) + long], m.corners[int(f.first) + (long + 1) % 3]
		mid := m.corners[int(f.first) + (long + 2) % 3]
		if a.vertex == b.vertex || mid.vertex == a.vertex || mid.vertex == b.vertex do continue
		for at in beside[mesh_edge_key(a.vertex, b.vertex)] {
			if at < 0 || at in insert do continue
			p, q := m.corners[at], m.corners[corner_after(m, &look, at)]
			t := linalg.length(m.positions[mid.vertex] - m.positions[p.vertex]) / length
			insert[at] = Mesh_Corner{vertex = mid.vertex, uv = linalg.lerp(p.uv, q.uv, t), light_uv = linalg.lerp(p.light_uv, q.light_uv, t), color = corner_color_mid(p, q)}
			drop[fi], any = true, true
			break
		}
	}
	if !any do copy(drop, flat)   // nothing left to keep shut
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	for f, fi in m.faces {
		if drop[fi] do continue
		g := f
		g.first = u32(len(corners))
		for k in int(f.first) ..< int(f.first + f.count) {
			append(&corners, m.corners[k])
			if c, has := insert[k]; has do append(&corners, c)
		}
		g.count = u32(len(corners)) - g.first
		append(&faces, g)
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	mesh_drop_unused(m)
	return true
}

// Close every hole whose rim goes round once, each with one face in the look of the face beside it.
@(private)
mesh_fill_holes :: proc(m: ^Mesh, look: ^Mesh_Look) -> bool {
	out := make(map[u32]int, context.temp_allocator)   // a rim's corner by the point it leaves; -1 when two do
	for a in look.found[.Hole] {
		v := m.corners[a].vertex
		out[v] = -1 if v in out else a
	}
	done := make(map[int]bool, context.temp_allocator)
	rim := make([dynamic]int, context.temp_allocator)
	changed := false
	for start in look.found[.Hole] {
		if done[start] do continue
		clear(&rim)
		closed := false
		for a := start; a >= 0 && !done[a]; {
			done[a] = true
			append(&rim, a)
			next, has := out[m.corners[corner_after(m, look, a)].vertex]
			if !has do break
			if next == start {
				closed = true
				break
			}
			a = next
		}
		if !closed || len(rim) < 3 do continue
		points := make([]u32, len(rim), context.temp_allocator)
		uvs := make([][2]f32, len(rim), context.temp_allocator)
		for a, i in rim do points[len(rim) - 1 - i], uvs[len(rim) - 1 - i] = m.corners[a].vertex, m.corners[a].uv
		beside := m.faces[look.face_of[start]]
		if !mesh_add_face(m, points, uvs, beside.group, beside.smooth) do continue
		if last := m.faces[len(m.faces) - 1]; mesh_face_flat(m, last) {   // a crack, not a hole
			resize(&m.corners, int(last.first))
			pop(&m.faces)
			continue
		}
		changed = true
	}
	return changed
}
