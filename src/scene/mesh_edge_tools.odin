// SPDX-License-Identifier: GPL-2.0-or-later
// Edge tools: split, loop cut, bevel, dissolve, extrude edges and connect points.
package scene

import "core:math/linalg"
import "core:slice"

// Put a new point in the middle of an edge (named by its first corner), in every face that has
// that edge, so the faces stay joined. Returns the new point, or -1.
mesh_split_edge :: proc(m: ^Mesh, corner: int) -> int {
	pts: [dynamic]u32
	defer delete(pts)
	mesh_element_points(m^, .Edge, corner, &pts)
	if len(pts) != 2 do return -1
	a, b := pts[0], pts[1]
	mesh_skin_ensure_len(m, len(m.positions))
	mid := u32(len(m.positions))
	for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
	mesh_skin_push_copy(m, int(a))
	corners: [dynamic]Mesh_Corner
	for &f in m.faces {
		first := u32(len(corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			next := m.corners[f.first + (k + 1) % f.count]
			append(&corners, c)
			if (c.vertex == a && next.vertex == b) || (c.vertex == b && next.vertex == a) {
				append(&corners, Mesh_Corner{mid, (c.uv + next.uv) * 0.5, (c.light_uv + next.light_uv) * 0.5, corner_color_mid(c, next)})
			}
		}
		f.first, f.count = first, u32(len(corners)) - first
	}
	delete(m.corners)
	m.corners = corners
	m.version += 1
	mesh_pose_refresh(m)
	return int(mid)
}

// Split every picked edge in one pass, adding one midpoint per distinct edge and inserting it
// into every face that uses the edge. Refuses atomically if a corner is not on a face.
mesh_split_edges :: proc(m: ^Mesh, corners: []int) -> bool {
	if len(corners) == 0 do return false
	Pair :: struct { a, b: u32 }
	pairs: [dynamic]Pair
	defer delete(pairs)
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		face, edge := mesh_corner_face(m^, c)
		if face < 0 do return false
		f := m.faces[face]
		a := m.corners[f.first + u32(edge)].vertex
		b := m.corners[f.first + u32((edge + 1) % int(f.count))].vertex
		key := mesh_edge_key(a, b)
		if key in seen do continue
		seen[key] = true
		append(&pairs, Pair{a, b})
	}
	if len(pairs) == 0 do return false
	mesh_skin_ensure_len(m, len(m.positions))
	mid_of := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	for p in pairs {
		key := mesh_edge_key(p.a, p.b)
		idx := u32(len(m.positions))
		mid_of[key] = idx
		for pos in mesh_all_frames(m) do append(pos, (pos[p.a] + pos[p.b]) * 0.5)
		mesh_skin_push_copy(m, int(p.a))
	}
	corners_out: [dynamic]Mesh_Corner
	for &f in m.faces {
		first := u32(len(corners_out))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			next := m.corners[f.first + (k + 1) % f.count]
			append(&corners_out, c)
			if mid, has := mid_of[mesh_edge_key(c.vertex, next.vertex)]; has {
				append(&corners_out, Mesh_Corner{mid, (c.uv + next.uv) * 0.5, (c.light_uv + next.light_uv) * 0.5, corner_color_mid(c, next)})
			}
		}
		f.first, f.count = first, u32(len(corners_out)) - first
	}
	delete(m.corners)
	m.corners = corners_out
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Walk a strip of quads from the edge starting at `corner`, cutting every quad through the
// midpoints of that edge and its opposite edge. Stops at a non-quad, a missing neighbour, or
// when the strip closes. Frames move with the new points, and shared edges get the midpoint in
// the neighbouring face so the mesh does not tear.
mesh_loop_cut :: proc(m: ^Mesh, corner: int) -> bool {
	face, edge := mesh_corner_face(m^, corner)
	if face < 0 || m.faces[face].count != 4 do return false
	Step :: struct { face, edge: int }
	steps: [dynamic]Step
	defer delete(steps)
	visited := make([]bool, len(m.faces), context.temp_allocator)
	// Edge -> up to two faces, built once so the ring walk does not rescan every face per step.
	Edge_Faces :: struct { f0, f1: int }
	edge_faces := make(map[Mesh_Edge_Key]Edge_Faces, context.temp_allocator)
	for g, gi in m.faces {
		for k in 0 ..< int(g.count) {
			a := m.corners[g.first + u32(k)].vertex
			b := m.corners[g.first + u32((k + 1) % int(g.count))].vertex
			key := mesh_edge_key(a, b)
			ef, has := edge_faces[key]
			if !has {
				edge_faces[key] = Edge_Faces{gi, -1}
			} else if ef.f1 < 0 && ef.f0 != gi {
				ef.f1 = gi
				edge_faces[key] = ef
			}
		}
	}
	across :: proc(m: ^Mesh, edge_faces: map[Mesh_Edge_Key]Edge_Faces, from, edge: int, visited: []bool) -> (int, int) {
		f := m.faces[from]
		a := m.corners[f.first + u32(edge)].vertex
		b := m.corners[f.first + u32((edge + 1) % int(f.count))].vertex
		ef, has := edge_faces[mesh_edge_key(a, b)]
		if !has do return -1, -1
		other := ef.f1 if ef.f0 == from else ef.f0
		if other < 0 || visited[other] do return -1, -1
		g := m.faces[other]
		for k in 0 ..< int(g.count) {
			p := m.corners[g.first + u32(k)].vertex
			q := m.corners[g.first + u32((k + 1) % int(g.count))].vertex
			if (p == a && q == b) || (p == b && q == a) do return other, k
		}
		return -1, -1
	}
	// Walk both ways from the picked edge: on through the opposite edge, then back across the
	// picked edge itself, so an open strip is cut from end to end wherever it is picked.
	visited[face] = true
	append(&steps, Step{face, edge})
	for direction in 0 ..< 2 {
		cur_face := face
		cur_edge := (edge + 2) % 4 if direction == 0 else edge   // the edge to cross next
		for {
			next_face, next_edge := across(m, edge_faces, cur_face, cur_edge, visited)
			if next_face < 0 || m.faces[next_face].count != 4 do break
			visited[next_face] = true
			append(&steps, Step{next_face, next_edge})
			cur_face, cur_edge = next_face, (next_edge + 2) % 4
		}
	}
	if len(steps) == 0 do return false

	// One new point per cut edge, in every animation frame.
	mesh_skin_ensure_len(m, len(m.positions))
	point_of := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	for st in steps {
		f := m.faces[st.face]
		for which in 0 ..< 2 {
			e := (st.edge + which * 2) % 4
			a := m.corners[f.first + u32(e)].vertex
			b := m.corners[f.first + u32((e + 1) % 4)].vertex
			key := mesh_edge_key(a, b)
			if key in point_of do continue
			idx := u32(len(m.positions))
			for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
			mesh_skin_push_copy(m, int(a))
			point_of[key] = idx
		}
	}
	if len(point_of) == 0 do return false

	// Rebuild corner/face lists: visited quads become two quads; other faces that share a cut
	// edge get its midpoint inserted.
	step_of := make([]int, len(m.faces), context.temp_allocator)
	for &x in step_of do x = -1
	for st, si in steps do step_of[st.face] = si
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	for f, fi in m.faces {
		si := step_of[fi]
		step, is_step := Step{}, si >= 0
		if is_step do step = steps[si]
		if is_step {
			old: [4]u32
			uv: [4][2]f32
			for k in 0 ..< 4 {
				old[k] = m.corners[f.first + u32(k)].vertex
				uv[k] = m.corners[f.first + u32(k)].uv
			}
			e := step.edge
			i0, i1 := e, (e + 1) % 4
			i2, i3 := (e + 2) % 4, (e + 3) % 4
			k0 := mesh_edge_key(old[i0], old[i1]); k2 := mesh_edge_key(old[i2], old[i3])
			m0, m2 := point_of[k0], point_of[k2]
			q0 := [4]u32{old[i0], m0, m2, old[i3]}
			q1 := [4]u32{m0, old[i1], old[i2], m2}
			uv0 := [4][2]f32{uv[i0], (uv[i0] + uv[i1]) * 0.5, (uv[i2] + uv[i3]) * 0.5, uv[i3]}
			uv1 := [4][2]f32{(uv[i0] + uv[i1]) * 0.5, uv[i1], uv[i2], (uv[i2] + uv[i3]) * 0.5}
			first := u32(len(corners))
			for k in 0 ..< 4 do append(&corners, Mesh_Corner{vertex = q0[k], uv = uv0[k]})
			append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
			first = u32(len(corners))
			for k in 0 ..< 4 do append(&corners, Mesh_Corner{vertex = q1[k], uv = uv1[k]})
			append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
		} else {
			first := u32(len(corners))
			for k in 0 ..< f.count {
				c := m.corners[f.first + k]
				append(&corners, c)
				next := m.corners[f.first + (k + 1) % f.count]
				key := mesh_edge_key(c.vertex, next.vertex)
				if p, found := point_of[key]; found {
					append(&corners, Mesh_Corner{p, (c.uv + next.uv) * 0.5, (c.light_uv + next.light_uv) * 0.5, corner_color_mid(c, next)})
				}
			}
			append(&faces, Mesh_Face{first, u32(len(corners)) - first, f.group, f.smooth})
		}
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners = nil
	faces = nil
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

@(private)
mesh_edges_closed :: proc(m: ^Mesh) -> bool {
	uses := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			uses[mesh_edge_key(a, b)] += 1
		}
	}
	for _, n in uses do if n != 2 do return false
	return true
}

// Bevel each picked edge (named by a corner). Every edge must lie between two quads and no two
// picked edges may share a point; otherwise nothing is changed and false is returned. The width
// is in the mesh's own units.
mesh_bevel_edges :: proc(m: ^Mesh, corners: []int, width: f32) -> bool {
	if len(corners) == 0 || width <= 0 do return false
	pairs: [dynamic][2]u32
	defer delete(pairs)
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		pts: [dynamic]u32
		mesh_element_points(m^, .Edge, c, &pts)
		defer delete(pts)
		if len(pts) != 2 do return false
		key := mesh_edge_key(pts[0], pts[1])
		if key in seen do continue
		seen[key] = true
		append(&pairs, [2]u32{pts[0], pts[1]})
	}
	was_closed := mesh_edges_closed(m)
	trial := mesh_clone(m^)
	defer mesh_destroy(&trial)
	if !mesh_bevel_touching(&trial, pairs[:], width) do return false
	if was_closed && !mesh_edges_closed(&trial) do return false
	mesh_destroy(m)
	m^ = mesh_clone(trial)
	return true
}

// Split one face along the chord between two of its points when they are not already adjacent.
// Both halves keep the face's group, smoothing and corner texture positions, and each half keeps
// the original winding. False when no single face holds both points as a diagonal.
mesh_connect_points :: proc(m: ^Mesh, a, b: u32) -> bool {
	if a == b || int(a) >= len(m.positions) || int(b) >= len(m.positions) do return false
	for f, fi in m.faces {
		pa, pb := -1, -1
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			if v == a && pa < 0 do pa = int(k)
			if v == b && pb < 0 do pb = int(k)
		}
		if pa < 0 || pb < 0 do continue
		if (pa + 1) % int(f.count) == pb || (pb + 1) % int(f.count) == pa do continue   // an edge here; another face may still have them across it
		// The two chains from a to b, both in the face's own winding.
		half1: [dynamic]Mesh_Corner
		half2: [dynamic]Mesh_Corner
		defer delete(half1)
		defer delete(half2)
		k := pa
		for {
			append(&half1, m.corners[f.first + u32(k)])
			if k == pb do break
			k = (k + 1) % int(f.count)
		}
		k = pb
		for {
			append(&half2, m.corners[f.first + u32(k)])
			if k == pa do break
			k = (k + 1) % int(f.count)
		}
		if len(half1) < 3 || len(half2) < 3 do return false
		for half in ([2][dynamic]Mesh_Corner{half1, half2}) {
			seen := 0
			for i in 0 ..< len(half) {
				dup := false
				for j in 0 ..< i do if half[j].vertex == half[i].vertex do dup = true
				if !dup do seen += 1
			}
			if seen < 3 do return false
		}
		corners: [dynamic]Mesh_Corner
		faces: [dynamic]Mesh_Face
		defer delete(corners)
		defer delete(faces)
		for g, gi in m.faces {
			if gi != fi {
				first := u32(len(corners))
				for k2 in 0 ..< g.count do append(&corners, m.corners[g.first + k2])
				append(&faces, Mesh_Face{first, g.count, g.group, g.smooth})
				continue
			}
			first := u32(len(corners))
			for c in half1 do append(&corners, c)
			append(&faces, Mesh_Face{first, u32(len(half1)), g.group, g.smooth})
			first = u32(len(corners))
			for c in half2 do append(&corners, c)
			append(&faces, Mesh_Face{first, u32(len(half2)), g.group, g.smooth})
		}
		delete(m.corners)
		delete(m.faces)
		m.corners, m.faces = corners, faces
		corners, faces = nil, nil
		m.version += 1
		return true
	}
	return false
}

@(private)
mesh_bevel_touching :: proc(m: ^Mesh, pairs: [][2]u32, width: f32) -> bool {
	selected := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for p in pairs do selected[mesh_edge_key(p[0], p[1])] = true
	// The first two faces on each edge, found once so nothing below rescans every face.
	edge_faces := make(map[Mesh_Edge_Key][2]int, context.temp_allocator)
	for f, fi in m.faces {
		for k in 0 ..< int(f.count) {
			key := mesh_edge_key(m.corners[f.first + u32(k)].vertex, m.corners[f.first + u32((k + 1) % int(f.count))].vertex)
			ef, has := edge_faces[key]
			if !has do ef = {-1, -1}
			if ef[0] < 0 do ef[0] = fi
			else if ef[1] < 0 && ef[0] != fi do ef[1] = fi
			edge_faces[key] = ef
		}
	}
	faces_of_edge :: proc(edge_faces: map[Mesh_Edge_Key][2]int, a, b: u32) -> (int, int) {
		ef, has := edge_faces[mesh_edge_key(a, b)]
		return has ? ef[0] : -1, has ? ef[1] : -1
	}
	// Every picked edge must lie between two quads.
	for p in pairs {
		f0, f1 := faces_of_edge(edge_faces, p[0], p[1])
		if f0 < 0 || f1 < 0 || m.faces[f0].count != 4 || m.faces[f1].count != 4 do return false
	}
	// Each face corner that touches a picked edge moves inward by width along its face.
	FV :: struct { face: int, vertex: u32 }
	offset := make(map[FV]u32, context.temp_allocator)
	offset_uv := make(map[FV][2]f32, context.temp_allocator)
	moved_to := make(map[u32][dynamic]u32, context.temp_allocator)   // new points made for each old one
	touched := make(map[u32]int, context.temp_allocator)             // old point -> a face that moved it
	mesh_skin_ensure_len(m, len(m.positions))
	for f, fi in m.faces {
		for k in 0 ..< int(f.count) {
			c := m.corners[f.first + u32(k)]
			v := c.vertex
			prev := m.corners[f.first + u32((k + int(f.count) - 1) % int(f.count))]
			next := m.corners[f.first + u32((k + 1) % int(f.count))]
			sel_prev := mesh_edge_key(prev.vertex, v) in selected
			sel_next := mesh_edge_key(v, next.vertex) in selected
			if !sel_prev && !sel_next do continue
			target: [dynamic]Vec3
			defer delete(target)
			for pos in mesh_all_frames(m) {
				// Slide `width` along each side whose far edge is not picked; with both picked
				// that is width along both, where the two moved edge lines cross.
				along :: proc(from, to: Vec3) -> Vec3 {
					d := to - from
					l := linalg.length(d)
					return l > 1e-8 ? d / l : {}
				}
				dir := Vec3{}
				if sel_prev do dir += along(pos[v], pos[next.vertex])
				if sel_next do dir += along(pos[v], pos[prev.vertex])
				append(&target, pos[v] + dir * width)
			}
			// Two faces meeting along an untouched edge can move a corner to the same place;
			// share that point instead of leaving two coincident points.
			idx := u32(0)
			reuse := false
			for ex_idx in moved_to[v] {
				same := true
				for pos, f in mesh_all_frames(m) {
					if linalg.length(pos[ex_idx] - target[f]) > 1e-6 do same = false
				}
				if same { idx = ex_idx; reuse = true; break }
			}
			if !reuse {
				idx = u32(len(m.positions))
				for pos, f in mesh_all_frames(m) do append(pos, target[f])
				mesh_skin_push_copy(m, int(v))
				list := moved_to[v]
				if list == nil do list = make([dynamic]u32, context.temp_allocator)
				append(&list, idx)
				moved_to[v] = list
			}
			touched[v] = fi
			offset[FV{fi, v}] = idx
			offset_uv[FV{fi, v}] = c.uv
		}
	}
	// Rebuild the original faces with their corners moved onto the new side edges.
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	// The point the face across edge (v, w) moved v to, if it did. It lies on that edge.
	across :: proc(m: ^Mesh, edge_faces: map[Mesh_Edge_Key][2]int, offset: map[FV]u32, fi: int, v, w: u32) -> (u32, bool) {
		e0, e1 := faces_of_edge(edge_faces, v, w)
		other := e0 == fi ? e1 : e0
		if other < 0 do return 0, false
		return offset[FV{other, v}]
	}
	// A face that keeps a touched point takes in its neighbours' moved points on either side; with
	// both sides moved the old point is gone (the end of a picked chain at a box corner).
	keeps_point :: proc(m: ^Mesh, edge_faces: map[Mesh_Edge_Key][2]int, offset: map[FV]u32, fi, k: int) -> (before: u32, had_before: bool, after: u32, had_after: bool) {
		f := m.faces[fi]
		v := m.corners[int(f.first) + k].vertex
		prev := m.corners[int(f.first) + (k + int(f.count) - 1) % int(f.count)].vertex
		next := m.corners[int(f.first) + (k + 1) % int(f.count)].vertex
		before, had_before = across(m, edge_faces, offset, fi, v, prev)
		after, had_after = across(m, edge_faces, offset, fi, v, next)
		return
	}
	for f, fi in m.faces {
		first := u32(len(corners))
		for k in 0 ..< int(f.count) {
			c := m.corners[f.first + u32(k)]
			if idx, has := offset[FV{fi, c.vertex}]; has {
				c.vertex = idx
				append(&corners, c)
			} else if c.vertex in touched {
				// shortcut: the points taken in reuse this corner's texture position; interpolate
				// along the edge if beveled textured models show smears.
				b, hb, a, ha := keeps_point(m, edge_faces, offset, fi, k)
				if hb do append(&corners, Mesh_Corner{b, c.uv, c.light_uv, c.color})
				if !(hb && ha) do append(&corners, c)
				if ha do append(&corners, Mesh_Corner{a, c.uv, c.light_uv, c.color})
			} else {
				append(&corners, c)
			}
		}
		append(&faces, Mesh_Face{first, u32(len(corners)) - first, f.group, f.smooth})
	}
	// One narrow face per picked edge.
	for p in pairs {
		a, b := p[0], p[1]
		f0, f1 := faces_of_edge(edge_faces, a, b)
		// F contains a -> b in its winding; G contains b -> a.
		dir_ab := false
		{
			f := m.faces[f0]
			for k in 0 ..< 4 {
				if m.corners[f.first + u32(k)].vertex == a && m.corners[f.first + u32((k + 1) % 4)].vertex == b do dir_ab = true
			}
		}
		ff, gg := f0, f1
		if !dir_ab do ff, gg = f1, f0
		fa := offset[FV{ff, a}]; fb := offset[FV{ff, b}]
		ga := offset[FV{gg, a}]; gb := offset[FV{gg, b}]
		first := u32(len(corners))
		append(&corners, Mesh_Corner{vertex = fb, uv = offset_uv[FV{ff, b}]}, Mesh_Corner{vertex = fa, uv = offset_uv[FV{ff, a}]},
			Mesh_Corner{vertex = ga, uv = offset_uv[FV{gg, a}]}, Mesh_Corner{vertex = gb, uv = offset_uv[FV{gg, b}]})
		append(&faces, Mesh_Face{first, 4, m.faces[ff].group, m.faces[ff].smooth})
	}
	// Close each touched vertex with a patch through its moved face corners.
	// Patches in point order, so the result does not depend on map order (which varies per run).
	touched_points := make([dynamic]u32, 0, len(touched), context.temp_allocator)
	for v in touched do append(&touched_points, v)
	slice.sort(touched_points[:])
	for v in touched_points {
		start := touched[v]
		// Walk the faces around v through shared edges, starting at a face that moved it.
		cycle: [dynamic]int
		defer delete(cycle)
		fi := start
		for !slice.contains(cycle[:], fi) {   // the faces round one point are few
			append(&cycle, fi)
			f := m.faces[fi]
			next_v: u32
			for k in 0 ..< int(f.count) {
				if m.corners[f.first + u32(k)].vertex == v {
					next_v = m.corners[f.first + u32((k + 1) % int(f.count))].vertex
					break
				}
			}
			e0, e1 := faces_of_edge(edge_faces, v, next_v)
			next_f := e0 == fi ? e1 : e0
			if next_f < 0 do break
			fi = next_f
		}
		patch: [dynamic]u32
		patch_uv: [dynamic][2]f32
		defer delete(patch)
		defer delete(patch_uv)
		for fi2 in cycle {
			idx, has := offset[FV{fi2, v}]
			uv := offset_uv[FV{fi2, v}]
			if !has {   // an unmoved face: v stays in the patch only if the face kept it
				k := 0
				for kk in 0 ..< int(m.faces[fi2].count) do if m.corners[int(m.faces[fi2].first) + kk].vertex == v do k = kk
				_, hb, _, ha := keeps_point(m, edge_faces, offset, fi2, k)
				if hb && ha do continue
				idx = v
				uv = m.corners[int(m.faces[fi2].first) + k].uv
			}
			if slice.contains(patch[:], idx) do continue
			append(&patch, idx)
			append(&patch_uv, uv)
		}
		if len(patch) < 3 do continue
		// Orient the patch outwards using the average direction of the faces around v.
		pos := m.positions[:]
		normal := Vec3{}
		for fi2 in cycle {
			if fi2 < len(m.faces) && m.faces[fi2].count >= 3 do normal += face_normal_in(m^, pos, fi2)
		}
		nrm: Vec3
		for i in 0 ..< len(patch) {
			p := m.positions[patch[i]]
			q := m.positions[patch[(i + 1) % len(patch)]]
			nrm.x += (p.y - q.y) * (p.z + q.z)
			nrm.y += (p.z - q.z) * (p.x + q.x)
			nrm.z += (p.x - q.x) * (p.y + q.y)
		}
		first := u32(len(corners))
		if linalg.dot(nrm, normal) < 0 {
			for i := len(patch) - 1; i >= 0; i -= 1 do append(&corners, Mesh_Corner{vertex = patch[i], uv = patch_uv[i]})
		} else {
			for i in 0 ..< len(patch) do append(&corners, Mesh_Corner{vertex = patch[i], uv = patch_uv[i]})
		}
		append(&faces, Mesh_Face{first, u32(len(patch)), m.faces[cycle[0]].group, m.faces[cycle[0]].smooth})
	}
	for f in faces {
		seen := 0
		for i in 0 ..< f.count {
			dup := false
			for j in 0 ..< i do if corners[f.first + i].vertex == corners[f.first + j].vertex do dup = true
			if !dup do seen += 1
		}
		if seen < 3 do return false
	}

	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners, faces = nil, nil
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

@(private)
mesh_dissolve_internal :: proc(m: ^Mesh, corners: []int) -> bool {
	WF :: struct { c: [dynamic]Mesh_Corner, group: u16, smooth: bool }
	work: [dynamic]WF
	defer {
		for &w in work do delete(w.c)
		delete(work)
	}
	for f in m.faces {
		w := WF{group = f.group, smooth = f.smooth}
		for k in 0 ..< f.count do append(&w.c, m.corners[f.first + k])
		append(&work, w)
	}
	// Each edge's faces, found once; a merged face is followed to the face it became.
	edge_faces := make(map[Mesh_Edge_Key][3]int, context.temp_allocator)   // two faces and a count
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			key := mesh_edge_key(m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex)
			e := edge_faces[key]
			if e[2] < 2 do e[e[2]] = fi
			e[2] += 1
			edge_faces[key] = e
		}
	}
	became := make([]int, len(m.faces), context.temp_allocator)
	for &b, i in became do b = i
	owner :: proc(became: []int, f: int) -> int {
		f := f
		for became[f] != f do f = became[f]
		return f
	}
	find_edge :: proc(c: []Mesh_Corner, u, v: u32) -> int {
		for k in 0 ..< len(c) {
			a, b := c[k].vertex, c[(k + 1) % len(c)].vertex
			if (a == u && b == v) || (a == v && b == u) do return k
		}
		return -1
	}
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		pts: [dynamic]u32
		mesh_element_points(m^, .Edge, c, &pts)
		defer delete(pts)
		if len(pts) != 2 do return false
		key := mesh_edge_key(pts[0], pts[1])
		if key in seen do continue
		seen[key] = true
		u, v := pts[0], pts[1]
		// Exactly two faces on the edge, and not (any longer) the same face.
		e := edge_faces[key]
		if e[2] != 2 do return false
		fi, gi := owner(became, e[0]), owner(became, e[1])
		if fi == gi do return false
		ui, vi := find_edge(work[fi].c[:], u, v), find_edge(work[gi].c[:], u, v)
		if ui < 0 || vi < 0 do return false
		// One face must run u -> v and the other v -> u; same direction means bad winding.
		f := work[fi]
		g := work[gi]
		fu := f.c[ui].vertex
		fv := f.c[(ui + 1) % len(f.c)].vertex
		gu := g.c[vi].vertex
		gv := g.c[(vi + 1) % len(g.c)].vertex
		if fu == gu && fv == gv do return false
		// Chain F from fv round to fu, and chain G from fu round to fv, skipping the shared ends.
		merged: [dynamic]Mesh_Corner
		for k in 0 ..< len(f.c) do append(&merged, f.c[(ui + 1 + k) % len(f.c)])
		for k in 1 ..< len(g.c) - 1 do append(&merged, g.c[(vi + 1 + k) % len(g.c)])
		delete(work[fi].c)
		work[fi].c = merged
		delete(work[gi].c)
		work[gi].c = nil
		became[gi] = fi
	}
	corners_out: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners_out)
	defer delete(faces_out)
	for w, wi in work {
		if became[wi] != wi do continue
		first := u32(len(corners_out))
		for c in w.c do append(&corners_out, c)
		append(&faces_out, Mesh_Face{first, u32(len(w.c)), w.group, w.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners_out, faces_out
	corners_out, faces_out = nil, nil
	m.version += 1
	return true
}

// Dissolve selected edges, merging the two different faces on each side. Points are left in
// place (the simple form: no straight-line point removal). Refuses the whole set on a bad edge.
mesh_dissolve_edges :: proc(m: ^Mesh, corners: []int) -> bool {
	if len(corners) == 0 do return false
	trial := mesh_clone(m^)
	defer mesh_destroy(&trial)
	if !mesh_dissolve_internal(&trial, corners) do return false
	mesh_destroy(m)
	m^ = mesh_clone(trial)
	return true
}

@(private)
mesh_extrude_edges_internal :: proc(m: ^Mesh, corners: []int, offset: Vec3) -> bool {
	Edge :: struct { a, b: u32, uv_a, uv_b: [2]f32, group: u16, smooth: bool }
	edges: [dynamic]Edge
	defer delete(edges)
	uses := make(map[Mesh_Edge_Key]int, context.temp_allocator)   // faces on each edge, counted once
	for g in m.faces do for k in 0 ..< g.count {
		uses[mesh_edge_key(m.corners[g.first + k].vertex, m.corners[g.first + (k + 1) % g.count].vertex)] += 1
	}
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		face, edge := mesh_corner_face(m^, c)
		if face < 0 do return false
		f := m.faces[face]
		a := m.corners[f.first + u32(edge)].vertex
		b := m.corners[f.first + u32((edge + 1) % int(f.count))].vertex
		key := mesh_edge_key(a, b)
		if key in seen do continue
		seen[key] = true
		if uses[key] != 1 do return false
		append(&edges, Edge{a, b,
			m.corners[f.first + u32(edge)].uv,
			m.corners[f.first + u32((edge + 1) % int(f.count))].uv,
			f.group, f.smooth})
	}
	if len(edges) == 0 do return false
	// One new point per picked endpoint, shared where picked edges meet.
	mesh_skin_ensure_len(m, len(m.positions))
	new_of := make(map[u32]u32, context.temp_allocator)
	for e in edges {
		for v in ([2]u32{e.a, e.b}) {
			if v in new_of do continue
			idx := u32(len(m.positions))
			for pos in mesh_all_frames(m) do append(pos, pos[v] + offset)
			mesh_skin_push_copy(m, int(v))
			new_of[v] = idx
		}
	}
	for e in edges {
		na := new_of[e.a]
		nb := new_of[e.b]
		// Face beside runs a -> b; the new quad uses b -> a to match it.
		q := [4]u32{e.b, e.a, na, nb}
		uv := [4][2]f32{e.uv_b, e.uv_a, e.uv_a, e.uv_b}
		if !mesh_add_face(m, q[:], uv[:], e.group, e.smooth) do return false
	}
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Extrude selected open (boundary) edges as quads joining the old edge to an offset copy. New
// points are shared between picked edges that meet. Refuses the whole set unless every picked
// edge is a boundary edge.
mesh_extrude_edges :: proc(m: ^Mesh, corners: []int, offset: Vec3) -> bool {
	if len(corners) == 0 do return false
	trial := mesh_clone(m^)
	defer mesh_destroy(&trial)
	if !mesh_extrude_edges_internal(&trial, corners, offset) do return false
	mesh_destroy(m)
	m^ = mesh_clone(trial)
	return true
}
