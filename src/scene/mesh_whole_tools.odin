// SPDX-License-Identifier: GPL-2.0-or-later
// Whole-mesh tools: join and weld points, mirror, smooth, and turning triangles into quads and back.
package scene

import "core:math"
import "core:math/linalg"
import "core:slice"

// Make several points one, at their middle. Faces lose the corners that land on the same point
// twice in a row; a face left with fewer than three goes. Points no face uses any more are
// dropped, so others may get new numbers: the joined point's is returned (-1 if nothing joined).
mesh_join_points :: proc(m: ^Mesh, points: []u32) -> int {
	if len(points) < 2 do return -1
	for p in points do if int(p) >= len(m.positions) do return -1
	keep := points[0]
	mesh_skin_ensure_len(m, len(m.positions))
	if len(m.skin) > 0 do m.skin[keep] = mesh_skin_average_points(m, points)
	for pos in mesh_all_frames(m) {
		middle: Vec3
		for p in points do middle += pos[p]
		pos[keep] = middle / f32(len(points))
	}
	joined := make([]bool, len(m.positions), context.temp_allocator)
	for p in points do joined[p] = true
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	for f in m.faces {
		first := len(corners)
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			if joined[c.vertex] do c.vertex = keep
			if len(corners) > first && corners[len(corners) - 1].vertex == c.vertex do continue
			append(&corners, c)
		}
		for len(corners) - first > 1 && corners[len(corners) - 1].vertex == corners[first].vertex do pop(&corners)
		seen_count := 0
		for i in first ..< len(corners) {
			seen := false
			for j in first ..< i do if corners[j].vertex == corners[i].vertex do seen = true
			if !seen do seen_count += 1
		}
		if len(corners) - first < 3 || seen_count < 3 {
			resize(&corners, first)
			continue
		}
		g := f
		g.first, g.count = u32(first), u32(len(corners) - first)
		append(&faces, g)
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	m.version += 1
	remap := mesh_drop_unused(m)
	new_keep := remap[keep]
	mesh_pose_refresh(m)
	return new_keep
}

// Which points mesh_weld would make one: each point's group, named by one of its points (temp memory).
@(private)
mesh_weld_groups :: proc(m: ^Mesh, distance: f32) -> []int {
	n := len(m.positions)
	parent := make([]int, n, context.temp_allocator)
	for i in 0 ..< n do parent[i] = i
	find :: proc(parent: []int, i: int) -> int {
		x := i
		for parent[x] != x do x = parent[x]
		y := i
		for parent[y] != y {
			next := parent[y]
			parent[y] = x
			y = next
		}
		return x
	}
	frames := mesh_all_frames(m)
	d2 := distance * distance
	// Only points in the same or a neighbouring grid cell (cells `distance` wide, by frame 0)
	// can be close, so each point is checked against a few others, not all of them.
	Cell :: [3]i32
	cell_of :: proc(p: Vec3, size: f32) -> Cell { return {i32(math.floor(p.x / size)), i32(math.floor(p.y / size)), i32(math.floor(p.z / size))} }
	// Points sorted by cell, and each cell's range in that order: one sort, no list per cell.
	Placed :: struct { cell: Cell, i: int }
	order := make([]Placed, n, context.temp_allocator)
	for p, i in m.positions do order[i] = {cell_of(p, distance), i}
	slice.sort_by(order, proc(a, b: Placed) -> bool {
		if a.cell.x != b.cell.x do return a.cell.x < b.cell.x
		if a.cell.y != b.cell.y do return a.cell.y < b.cell.y
		return a.cell.z < b.cell.z
	})
	span := make(map[Cell][2]int, n, context.temp_allocator)   // a cell's first place in order, and its end
	for k := 0; k < n; {
		e := k + 1
		for e < n && order[e].cell == order[k].cell do e += 1
		span[order[k].cell] = {k, e}
		k = e
	}
	for i in 0 ..< n {
		home := cell_of(m.positions[i], distance)
		for dx in i32(-1) ..= 1 do for dy in i32(-1) ..= 1 do for dz in i32(-1) ..= 1 {
		r, found := span[home + {dx, dy, dz}]
		if !found do continue
		for o in order[r[0]:r[1]] {
			j := o.i
			if j <= i do continue
			close := true
			for pos in frames {
				d := pos[i] - pos[j]
				if !(d.x * d.x + d.y * d.y + d.z * d.z <= d2) {   // a place that is no number is near nothing
					close = false
					break
				}
			}
			if !close do continue
			a, b := find(parent, i), find(parent, j)
			if a != b do parent[b] = a
		}
		}
	}
	for i in 0 ..< n do parent[i] = find(parent, i)
	return parent
}

// Join points that are closer than `distance` in every animation frame. Corners keep their own
// texture positions; faces that collapse below three seen_count points are removed. Returns the
// number of points that went away.
mesh_weld :: proc(m: ^Mesh, distance: f32) -> int {
	if len(m.positions) < 2 || distance <= 0 do return 0
	return mesh_weld_by(m, mesh_weld_groups(m, distance))
}

// Join the points at one place that look the same there. normals: the way each point of a smooth face looks in the
// model's file; where two of them differ the points stay apart, or the light would run round an edge that is sharp.
mesh_weld_alike :: proc(m: ^Mesh, normals: []Vec3) -> int {
	n := len(m.positions)
	if n < 2 do return 0
	place := mesh_weld_groups(m, mesh_same_place(m^))
	round := make([]bool, n, context.temp_allocator)
	for f in m.faces do if f.smooth do for c in m.corners[f.first:][:f.count] do round[c.vertex] = int(c.vertex) < len(normals)
	heads := make(map[int][dynamic]int, context.temp_allocator)   // at each place, the first point of each way it looks
	group := make([]int, n, context.temp_allocator)
	next: for i in 0 ..< n do if round[i] {
		list := heads[place[i]]
		list.allocator = context.temp_allocator
		for head in list do if linalg.dot(normals[head], normals[i]) > 0.9995 {
			group[i] = head
			continue next
		}
		group[i] = i
		append(&list, i)
		heads[place[i]] = list
	}
	for i in 0 ..< n do if !round[i] do group[i] = heads[place[i]][0] if place[i] in heads else place[i]   // flat faces have no say
	return mesh_weld_by(m, group)
}

// Join points into the groups given: each point's is named by one of its points.
@(private = "file")
mesh_weld_by :: proc(m: ^Mesh, group: []int) -> int {
	n := len(m.positions)
	frames := mesh_all_frames(m)
	roots := 0
	new_index := make([]int, n, context.temp_allocator)
	for &x in new_index do x = -1
	for i in 0 ..< n {
		r := group[i]
		if new_index[r] < 0 {
			new_index[r] = roots
			roots += 1
		}
		new_index[i] = new_index[r]
	}
	if roots == n do return 0
	cluster_count := make([]int, roots, context.temp_allocator)
	for i in 0 ..< n do cluster_count[new_index[i]] += 1
	mesh_skin_ensure_len(m, n)
	new_skin: [dynamic]Mesh_Skin
	if len(m.skin) > 0 {
		sums := make([][dynamic]Skin_Total, roots, context.temp_allocator)
		for &sum in sums do sum.allocator = context.temp_allocator
		for i in 0 ..< n do mesh_skin_accum(&sums[new_index[i]], m, m.skin[i])
		resize(&new_skin, roots)
		for k in 0 ..< roots do new_skin[k] = mesh_skin_finish(&sums[k], m)
	}

	positions: [dynamic]Vec3
	extra: [dynamic][dynamic]Vec3
	for pos, f in frames {
		out: [dynamic]Vec3
		resize(&out, roots)
		for i in 0 ..< n do out[new_index[i]] += pos[i]
		for k in 0 ..< roots do out[k] /= f32(cluster_count[k])
		if f == 0 {
			positions = out
		} else {
			append(&extra, out)
		}
	}
	// Replace the old points and frames only after every new frame is built.
	delete(m.positions)
	m.positions = positions
	if len(m.skin) > 0 {
		delete(m.skin)
		m.skin = new_skin
	}
	for &f in m.frames do delete(f)
	delete(m.frames)
	m.frames = nil
	for f in extra do append(&m.frames, f)
	delete(extra)

	// Corners keep their UVs; a merged corner disappears only when the face collapses.
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	for f in m.faces {
		first := len(corners)
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			c.vertex = u32(new_index[c.vertex])
			if len(corners) > first && corners[len(corners) - 1].vertex == c.vertex do continue
			append(&corners, c)
		}
		for len(corners) - first > 1 && corners[first].vertex == corners[len(corners) - 1].vertex do pop(&corners)
		seen_count := 0
		for i in first ..< len(corners) {
			seen := false
			for j in first ..< i do if corners[j].vertex == corners[i].vertex do seen = true
			if !seen do seen_count += 1
		}
		if seen_count < 3 {
			resize(&corners, first)
			continue
		}
		g := f
		g.first, g.count = u32(first), u32(len(corners) - first)
		append(&faces, g)
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return n - len(m.positions)
}

// Mirror every face across one mesh-space plane and reverse its winding. Points lying on the
// plane (within a tiny distance in every frame) are shared, so a half mesh closes into one solid.
// Texture positions are copied with their corners. All animation frames are mirrored together.
mesh_mirror :: proc(m: ^Mesh, axis: int) -> bool {
	if axis < 0 || axis > 2 || len(m.faces) == 0 do return false
	eps := f32(1e-5)
	frames := mesh_all_frames(m)
	n := len(m.positions)
	mesh_skin_ensure_len(m, n)
	on_plane := make([]bool, n, context.temp_allocator)
	for i in 0 ..< n {
		on_plane[i] = true
		for pos in frames {
			if abs(pos[i][axis]) > eps {
				on_plane[i] = false
				break
			}
		}
	}
	remap := make([]int, n, context.temp_allocator)
	for i in 0 ..< n {
		if on_plane[i] {
			remap[i] = i
			continue
		}
		remap[i] = len(m.positions)
		for pos in frames {
			p := pos[i]
			p[axis] = -p[axis]
			append(pos, p)
		}
		mesh_skin_push_copy(m, i)
	}
	// A face lying wholly on the plane (the cut side of a closed half) would end up inside the
	// whole, twice: it goes instead.
	flat_on_plane :: proc(m: ^Mesh, f: Mesh_Face, on_plane: []bool) -> bool {
		for k in f.first ..< f.first + f.count do if !on_plane[m.corners[k].vertex] do return false
		return true
	}
	for fi := len(m.faces) - 1; fi >= 0; fi -= 1 {
		if flat_on_plane(m, m.faces[fi], on_plane) do ordered_remove(&m.faces, fi)   // its corners are dropped below
	}
	// Copy faces last, in reverse corner order so the mirrored side looks outwards.
	face_count := len(m.faces)
	for fi in 0 ..< face_count {
		f := m.faces[fi]
		first := u32(len(m.corners))
		for k := int(f.count) - 1; k >= 0; k -= 1 {
			c := m.corners[f.first + u32(k)]
			c.vertex = u32(remap[c.vertex])
			append(&m.corners, c)
		}
		append(&m.faces, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	// Leave no corners of removed faces behind, and no points only they used.
	corners: [dynamic]Mesh_Corner
	for &f in m.faces {
		first := u32(len(corners))
		append(&corners, ..m.corners[f.first:f.first + f.count])
		f.first = first
	}
	delete(m.corners)
	m.corners = corners
	mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// One Catmull-Clark step over the whole mesh. Interior points follow the face/edge average
// rule, boundary points use their two boundary neighbours, and every original polygon becomes
// one quad per corner. All animation frames and corner texture positions are interpolated.
mesh_smooth :: proc(m: ^Mesh) -> bool {
	if len(m.faces) == 0 || len(m.positions) == 0 do return false
	n := len(m.positions)
	fc := len(m.faces)
	Edge_Info :: struct { a, b: u32, f0, f1, count: int }
	edge_map := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	edges: [dynamic]Edge_Info
	defer delete(edges)
	v_faces_count := make([]int, n, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			key := mesh_edge_key(a, b)
			ei, has := edge_map[key]
			if !has {
				ei = len(edges)
				edge_map[key] = ei
				append(&edges, Edge_Info{a, b, -1, -1, 0})
			}
			if edges[ei].count == 0 do edges[ei].f0 = int(f.first) // overwritten by face number below
			edges[ei].count += 1
			v_faces_count[a] += 1
		}
	}
	// Rebuild face indices on edges now that every edge exists (the first pass only counted).
	for ei in 0 ..< len(edges) do edges[ei].count = 0
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			ei := edge_map[mesh_edge_key(a, b)]
			if edges[ei].count == 0 do edges[ei].f0 = fi
			else if edges[ei].count == 1 do edges[ei].f1 = fi
			edges[ei].count += 1
		}
	}
	// Flat vertex -> faces and vertex -> edges adjacency, built once.
	v_face_off := make([]int, n + 1, context.temp_allocator)
	for i in 0 ..< n do v_face_off[i + 1] = v_face_off[i] + v_faces_count[i]
	v_faces := make([]int, v_face_off[n], context.temp_allocator)
	v_cursor := make([]int, n, context.temp_allocator)
	copy(v_cursor, v_face_off[:n])
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			v_faces[v_cursor[v]] = fi
			v_cursor[v] += 1
		}
	}
	v_edge_count := make([]int, n, context.temp_allocator)
	for e in edges {
		v_edge_count[e.a] += 1
		v_edge_count[e.b] += 1
	}
	v_edge_off := make([]int, n + 1, context.temp_allocator)
	for i in 0 ..< n do v_edge_off[i + 1] = v_edge_off[i] + v_edge_count[i]
	v_edges := make([]int, v_edge_off[n], context.temp_allocator)
	copy(v_cursor, v_edge_off[:n])
	for e, ei in edges {
		v_edges[v_cursor[e.a]] = ei
		v_cursor[e.a] += 1
		v_edges[v_cursor[e.b]] = ei
		v_cursor[e.b] += 1
	}
	total := n + len(edges) + fc
	new_frames: [dynamic][dynamic]Vec3
	for pos in mesh_all_frames(m) {
		face_pos := make([]Vec3, fc, context.temp_allocator)
		for f, fi in m.faces {
			c: Vec3
			for k in 0 ..< f.count do c += pos[m.corners[f.first + k].vertex]
			face_pos[fi] = c / f32(f.count)
		}
		edge_pos := make([]Vec3, len(edges), context.temp_allocator)
		for e, ei in edges {
			mid := (pos[e.a] + pos[e.b]) * 0.5
			if e.count >= 2 do mid = (pos[e.a] + pos[e.b] + face_pos[e.f0] + face_pos[e.f1]) * 0.25
			edge_pos[ei] = mid
		}
		out: [dynamic]Vec3
		resize(&out, total)
		for v in 0 ..< n {
			boundary: [2]u32
			bcount := 0
			valence := v_edge_off[v + 1] - v_edge_off[v]
			for ei in v_edges[v_edge_off[v]:v_edge_off[v + 1]] {
				e := edges[ei]
				if e.count == 1 {
					other := e.b if e.a == u32(v) else e.a
					if bcount < 2 do boundary[bcount] = other
					bcount += 1
				}
			}
			if bcount == 2 {
				n1 := pos[boundary[0]] - pos[v]
				n2 := pos[boundary[1]] - pos[v]
				if linalg.length(linalg.cross(n1, n2)) > 1e-8 * (1 + linalg.length(n1) * linalg.length(n2)) {
					out[v] = pos[v]
				} else {
					out[v] = (pos[boundary[0]] + pos[v] * 6 + pos[boundary[1]]) / 8
				}
			} else if bcount > 0 {
				out[v] = pos[v]
			} else {
				fsum: Vec3
				last_fi := -1
				fcount := 0
				for fi in v_faces[v_face_off[v]:v_face_off[v + 1]] {
					if fi == last_fi do continue
					last_fi = fi
					fsum += face_pos[fi]
					fcount += 1
				}
				favg := fsum / f32(max(fcount, 1))
				rsum: Vec3
				for ei in v_edges[v_edge_off[v]:v_edge_off[v + 1]] {
					e := edges[ei]
					rsum += (pos[e.a] + pos[e.b]) * 0.5
				}
				ravg := rsum / f32(max(valence, 1))
				out[v] = (favg + ravg * 2 + pos[v] * f32(max(valence - 3, 0))) / f32(max(valence, 1))
			}
		}
		for e, ei in edges do out[n + ei] = edge_pos[ei]
		for f, fi in m.faces do out[n + len(edges) + fi] = face_pos[fi]
		append(&new_frames, out)
	}
	// Build the quads and their per-corner texture positions.
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	for f, fi in m.faces {
		face_uv: [2]f32
		for k in 0 ..< f.count do face_uv += m.corners[f.first + k].uv
		face_uv /= f32(f.count)
		for k in 0 ..< f.count {
			prev := (k + f.count - 1) % f.count
			a := m.corners[f.first + k].vertex
			next := m.corners[f.first + (k + 1) % f.count].vertex
			before := m.corners[f.first + prev].vertex
			uv0 := m.corners[f.first + k].uv
			uvn := m.corners[f.first + (k + 1) % f.count].uv
			uvp := m.corners[f.first + prev].uv
			first := u32(len(corners))
			q := [4]u32{a, u32(n + edge_map[mesh_edge_key(a, next)]), u32(n + len(edges) + fi), u32(n + edge_map[mesh_edge_key(before, a)])}
			uv := [4][2]f32{uv0, (uv0 + uvn) * 0.5, face_uv, (uvp + uv0) * 0.5}
			for j in 0 ..< 4 do append(&corners, Mesh_Corner{vertex = q[j], uv = uv[j]})
			append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
		}
	}
	new_skin: [dynamic]Mesh_Skin
	if len(m.skin) > 0 {
		mesh_skin_ensure_len(m, n)
		resize(&new_skin, total)
		for v in 0 ..< n do new_skin[v] = mesh_skin_valid(m, m.skin[v])
		for e, ei in edges {
			pair := [2]u32{e.a, e.b}
			new_skin[n + ei] = mesh_skin_average_points(m, pair[:])
		}
		for f, fi in m.faces do new_skin[n + len(edges) + fi] = mesh_skin_average_face(m, f)
	}
	delete(m.positions)
	m.positions = new_frames[0]
	if len(m.skin) > 0 {
		delete(m.skin)
		m.skin = new_skin
	}
	for &f in m.frames do delete(f)
	delete(m.frames)
	m.frames = nil
	for f in new_frames[1:] do append(&m.frames, f)
	delete(new_frames)
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners, faces = nil, nil
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Join picked triangles in pairs sharing an edge into flat, convex quads. Pairs are tried
// flattest first, then squarest, with face numbers breaking ties. Points, frames, UVs, groups
// and smoothing are kept. Empty `faces` means every face. Returns how many quads were made.
mesh_tris_to_quads :: proc(m: ^Mesh, faces: []int) -> int {
	if len(m.faces) == 0 do return 0
	selected := make([]bool, len(m.faces), context.temp_allocator)
	if len(faces) == 0 {
		for fi in 0 ..< len(m.faces) do selected[fi] = true
	} else {
		for fi in faces {
			if fi < 0 || fi >= len(m.faces) do return 0
			selected[fi] = true
		}
	}
	// Edge -> up to two triangle faces. Built once in face order.
	Pair_Info :: struct { count, a, b: int }
	edge_map := make(map[Mesh_Edge_Key]Pair_Info, context.temp_allocator)
	for f, fi in m.faces {
		if !selected[fi] || f.count != 3 do continue
		for k in 0 ..< 3 {
			a := m.corners[f.first + u32(k)].vertex
			b := m.corners[f.first + u32((k + 1) % 3)].vertex
			key := mesh_edge_key(a, b)
			pi := edge_map[key]
			if pi.count == 0 {
				pi.a = fi
			} else if pi.count == 1 {
				pi.b = fi
			}
			pi.count += 1
			edge_map[key] = pi
		}
	}
	Candidate :: struct {
		f1, f2: int,
		quad:   [4]u32,
		uv:     [4][2]f32,
		flat:   f32,
		square: f32,
	}
	flat_cos := f32(math.cos(math.PI * 10 / 180))
	cands: [dynamic]Candidate
	defer delete(cands)
	dir_edge :: proc(m: ^Mesh, fi: int, a, b: u32) -> (i: int, forward: bool) {
		f := m.faces[fi]
		for k in 0 ..< 3 {
			p := m.corners[f.first + u32(k)].vertex
			q := m.corners[f.first + u32((k + 1) % 3)].vertex
			if p == a && q == b do return k, true
			if p == b && q == a do return k, false
		}
		return -1, false
	}
	for f, fi in m.faces {
		if !selected[fi] || f.count != 3 do continue
		for k in 0 ..< 3 {
			a := m.corners[f.first + u32(k)].vertex
			b := m.corners[f.first + u32((k + 1) % 3)].vertex
			pi := edge_map[mesh_edge_key(a, b)]
			if pi.count != 2 do continue
			other := pi.b if pi.a == fi else pi.a
			if fi >= other do continue
			F, G := m.faces[fi], m.faces[other]
			if F.group != G.group || F.smooth != G.smooth do continue
			iF, fwdF := dir_edge(m, fi, a, b)
			iG, fwdG := dir_edge(m, other, a, b)
			if iF < 0 || iG < 0 || fwdF == fwdG do continue
			// F runs a -> b; G runs b -> a.
			ff, gg := fi, other
			if !fwdF {
				ff, gg = other, fi
				F, G = G, F
			}
			fF, fG := m.faces[ff], m.faces[gg]
			// F cyclic a,b,c and G cyclic b,a,d; merged quad is b,c,a,d.
			// Re-find a and b corners in F/G directly from the directed edge.
			i_fa, _ := dir_edge(m, ff, a, b)   // a -> b
			i_ga, _ := dir_edge(m, gg, b, a)   // b -> a
			cF := m.corners[fF.first + u32((i_fa + 2) % 3)]
			cG := m.corners[fG.first + u32((i_ga + 2) % 3)]
			corner_a := m.corners[fF.first + u32(i_fa)]
			corner_b := m.corners[fF.first + u32((i_fa + 1) % 3)]
			quad := [4]u32{corner_b.vertex, cF.vertex, corner_a.vertex, cG.vertex}
			uv := [4][2]f32{corner_b.uv, cF.uv, corner_a.uv, cG.uv}
			// Flatness and convexity from the merged outline.
			p0, p1, p2, p3 := m.positions[quad[0]], m.positions[quad[1]], m.positions[quad[2]], m.positions[quad[3]]
			nF := linalg.cross(p1 - p0, p2 - p0)
			nG := linalg.cross(p3 - p2, p0 - p2)
			lF, lG := linalg.length(nF), linalg.length(nG)
			if lF < 1e-8 || lG < 1e-8 do continue
			dot := linalg.dot(nF / lF, nG / lG)
			if dot < flat_cos do continue
			// Convex: every turn goes the same way round the merged normal.
			nrm := linalg.cross(p1 - p0, p2 - p0)
			convex := true
			pp := [4]Vec3{p0, p1, p2, p3}
			for q in 0 ..< 4 {
				e1 := pp[(q + 1) % 4] - pp[q]
				e2 := pp[(q + 2) % 4] - pp[(q + 1) % 4]
				if linalg.dot(linalg.cross(e1, e2), nrm) <= 1e-8 {
					convex = false
					break
				}
			}
			if !convex do continue
			// Squareness: all four edges nearly the same length.
			lens := [4]f32{}
			for q in 0 ..< 4 do lens[q] = linalg.length(pp[(q + 1) % 4] - pp[q])
			lo, hi := lens[0], lens[0]
			for l in lens {
				lo = min(lo, l)
				hi = max(hi, l)
			}
			if hi < 1e-8 do continue
			append(&cands, Candidate{ff, gg, quad, uv, dot, lo / hi})
		}
	}
	less :: proc(a, b: Candidate) -> bool {
		if abs(a.flat - b.flat) > 1e-6 do return a.flat > b.flat
		if abs(a.square - b.square) > 1e-6 do return a.square > b.square
		if a.f1 != b.f1 do return a.f1 < b.f1
		return a.f2 < b.f2
	}
	slice.sort_by(cands[:], less)
	Merged :: struct { has: bool, quad: [4]u32, uv: [4][2]f32 }
	merged := make([]Merged, len(m.faces), context.temp_allocator)
	skip := make([]bool, len(m.faces), context.temp_allocator)
	used := make([]bool, len(m.faces), context.temp_allocator)
	made := 0
	for c in cands {
		if used[c.f1] || used[c.f2] do continue
		used[c.f1], used[c.f2] = true, true
		p, q := min(c.f1, c.f2), max(c.f1, c.f2)
		merged[p] = Merged{true, c.quad, c.uv}
		skip[q] = true
		made += 1
	}
	if made == 0 do return 0
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces_out)
	for f, fi in m.faces {
		if skip[fi] do continue
		first := u32(len(corners))
		if merged[fi].has {
			for k in 0 ..< 4 do append(&corners, Mesh_Corner{vertex = merged[fi].quad[k], uv = merged[fi].uv[k]})
			append(&faces_out, Mesh_Face{first, 4, f.group, f.smooth})
		} else {
			for k in 0 ..< f.count do append(&corners, m.corners[f.first + k])
			append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
		}
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	corners, faces_out = nil, nil
	m.version += 1
	return made
}

@(private)
tri_cross2 :: proc(a, b, c: [2]f32) -> f32 {
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

@(private)
tri_point_in :: proc(p, a, b, c: [2]f32) -> bool {
	c1 := tri_cross2(a, b, p)
	c2 := tri_cross2(b, c, p)
	c3 := tri_cross2(c, a, p)
	has_neg := c1 < -1e-9 || c2 < -1e-9 || c3 < -1e-9
	has_pos := c1 > 1e-9 || c2 > 1e-9 || c3 > 1e-9
	return !(has_neg && has_pos)
}

// Split picked faces (all when empty) into triangles by ear clipping, so concave polygons come
// out correctly. UVs, groups, smoothing, points and frames are kept. Atomic on bad indices or a
// polygon that cannot be clipped.
mesh_triangulate :: proc(m: ^Mesh, faces: []int) -> bool {
	if len(m.faces) == 0 do return false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	if len(faces) == 0 {
		for fi in 0 ..< len(m.faces) do selected[fi] = true
	} else {
		for fi in faces {
			if fi < 0 || fi >= len(m.faces) do return false
			selected[fi] = true
		}
	}
	corners_out: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners_out)
	defer delete(faces_out)
	changed := false
	for f, fi in m.faces {
		first := u32(len(corners_out))
		if !selected[fi] || f.count == 3 {
			for k in 0 ..< f.count do append(&corners_out, m.corners[f.first + k])
			append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
			continue
		}
		changed = true
		// Shared triangulation: ear-clips concave faces, fans what cannot be clipped, and drops
		// triangles whose corners repeat a point.
		buf := make([]u32, int(f.count - 2) * 3, context.temp_allocator)
		tn := mesh_face_triangles(m^, m.positions[:], f, buf)
		for ti in 0 ..< tn {
			c0 := buf[ti * 3]
			c1 := buf[ti * 3 + 1]
			c2 := buf[ti * 3 + 2]
			first_t := u32(len(corners_out))
			append(&corners_out, m.corners[c0], m.corners[c1], m.corners[c2])
			append(&faces_out, Mesh_Face{first_t, 3, f.group, f.smooth})
		}
	}
	if !changed do return true
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners_out, faces_out
	corners_out, faces_out = nil, nil
	m.version += 1
	return true
}
