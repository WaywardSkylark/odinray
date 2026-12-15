// SPDX-License-Identifier: GPL-2.0-or-later
// Selection helpers: edge and face loops, grow, shrink and connected parts.
package scene


// --- Loop selection walks ---

@(private)
Loop_Edge :: struct {
	a, b:       u32,
	corner:     int,      // earliest corner index, the way edit mode names an edge
	faces:      [2]int,
	face_count: int,
}

@(private)
Loop_Vertex :: struct {
	edges: [5]int,        // up to five; five or more means not a four-edge point
	count: int,
}

// Append the geometric edge loop through the edge starting at `corner` to `out`, each edge named
// by its earliest corner.  At a point with four edges the walk takes the opposite edge; it stops
// at any other point or when it comes back to the start.  False when `corner` is not an edge.
mesh_edge_loop :: proc(m: ^Mesh, corner: int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	fi, _ := mesh_corner_face(m^, corner)
	if fi < 0 do return false

	edges: [dynamic]Loop_Edge
	defer delete(edges)
	edge_at := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	corner_edge := make([]int, len(m.corners), context.temp_allocator)
	for i in 0 ..< len(corner_edge) do corner_edge[i] = -1
	inc := make(map[u32]Loop_Vertex, context.temp_allocator)

	add_vertex_edge :: proc(inc: ^map[u32]Loop_Vertex, v: u32, eid: int) {
		vi := inc[v]
		if vi.count < len(vi.edges) {
			vi.edges[vi.count] = eid
			vi.count += 1
			inc[v] = vi
		}
	}

	for f, f_idx in m.faces {
		count := int(f.count)
		if count < 2 do continue
		for k in 0 ..< count {
			ci := int(f.first) + k
			a := m.corners[ci].vertex
			b := m.corners[int(f.first) + (k + 1) % count].vertex
			if a == b do continue
			key := mesh_edge_key(a, b)
			eid, found := edge_at[key]
			if !found {
				eid = len(edges)
				edge_at[key] = eid
				append(&edges, Loop_Edge{a = a, b = b, corner = ci, faces = {f_idx, -1}, face_count = 1})
				add_vertex_edge(&inc, a, eid)
				add_vertex_edge(&inc, b, eid)
			} else {
				e := &edges[eid]
				if e.faces[0] != f_idx && e.faces[1] != f_idx && e.face_count < 2 {
					e.faces[e.face_count] = f_idx
					e.face_count += 1
				}
			}
			corner_edge[ci] = eid
		}
	}
	start := corner_edge[corner]
	if start < 0 do return false

	// The edge opposite `eid` at vertex `v`, or -1 when v is not a four-edge point.
	next_at :: proc(m: ^Mesh, edges: []Loop_Edge, inc: ^map[u32]Loop_Vertex, corner_edge: []int, eid: int, v: u32) -> int {
		vi, has := inc[v]
		if !has || vi.count != 4 do return -1
		// Every face around the point must be a quad; a triangle touching a four-edge
		// point ends the loop rather than walking through a non-quad face.
		for i in 0 ..< vi.count {
			ne := edges[vi.edges[i]]
			for fi in 0 ..< ne.face_count {
				if m.faces[ne.faces[fi]].count != 4 do return -1
			}
		}
		e := edges[eid]
		adj: [8]int
		adj_n := 0
		for fi in 0 ..< e.face_count {
			f := m.faces[e.faces[fi]]
			count := int(f.count)
			for k in 0 ..< count {
				if m.corners[int(f.first) + k].vertex != v do continue
				prev := corner_edge[int(f.first) + (k + count - 1) % count]
				next := corner_edge[int(f.first) + k]
				if prev != eid && adj_n < len(adj) {
					adj[adj_n] = prev
					adj_n += 1
				}
				if next != eid && adj_n < len(adj) {
					adj[adj_n] = next
					adj_n += 1
				}
			}
		}
		opp := -1
		for i in 0 ..< vi.count {
			id := vi.edges[i]
			if id == eid do continue
			adjacent := false
			for j in 0 ..< adj_n do if adj[j] == id do adjacent = true
			if adjacent do continue
			if opp >= 0 do return -1   // ambiguous at a non-manifold point
			opp = id
		}
		return opp
	}

	visited := make([]bool, len(edges), context.temp_allocator)
	visited[start] = true
	append(out, edges[start].corner)
	for endpoint in ([2]u32{edges[start].a, edges[start].b}) {
		cur := start
		v := endpoint
		for {
			ne := next_at(m, edges[:], &inc, corner_edge, cur, v)
			if ne < 0 || ne >= len(edges) || visited[ne] do break
			visited[ne] = true
			append(out, edges[ne].corner)
			e := edges[ne]
			v = e.b if e.a == v else e.a
			cur = ne
		}
	}
	return true
}

@(private)
Loop_Face_Edge :: struct {
	faces: [2]int,
	count: int,
}

// Append the face ring through `face`, crossing the edge `corner` first (the same strip a Loop
// cut through that edge would cut), to `out`.  Stops at non-quads, boundaries, or the start.
mesh_face_loop :: proc(m: ^Mesh, face: int, corner: int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil || face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	if f.count != 4 do return false
	cf, k := mesh_corner_face(m^, corner)
	if cf != face || k < 0 || k >= 4 do return false

	edge_faces := make(map[Mesh_Edge_Key]Loop_Face_Edge, context.temp_allocator)
	for g, gi in m.faces {
		count := int(g.count)
		for j in 0 ..< count {
			a := m.corners[int(g.first) + j].vertex
			b := m.corners[int(g.first) + (j + 1) % count].vertex
			key := mesh_edge_key(a, b)
			rec := edge_faces[key]
			if rec.count == 0 {
				rec.faces[0] = gi
				rec.count = 1
			} else if rec.faces[0] != gi && rec.count < 2 {
				rec.faces[1] = gi
				rec.count = 2
			}
			edge_faces[key] = rec
		}
	}
	across :: proc(m: ^Mesh, edge_faces: ^map[Mesh_Edge_Key]Loop_Face_Edge, from, edge: int, visited: []bool) -> (int, int) {
		ff := m.faces[from]
		count := int(ff.count)
		a := m.corners[int(ff.first) + edge].vertex
		b := m.corners[int(ff.first) + (edge + 1) % count].vertex
		key := mesh_edge_key(a, b)
		rec, has := edge_faces[key]
		if !has do return -1, -1
		next := -1
		for i in 0 ..< rec.count {
			nf := rec.faces[i]
			if nf != from && nf >= 0 {
				next = nf
				break
			}
		}
		if next < 0 || visited[next] || m.faces[next].count != 4 do return -1, -1
		nf := m.faces[next]
		for j in 0 ..< 4 {
			p := m.corners[int(nf.first) + j].vertex
			q := m.corners[int(nf.first) + (j + 1) % 4].vertex
			if (p == a && q == b) || (p == b && q == a) do return next, j
		}
		return -1, -1
	}

	visited := make([]bool, len(m.faces), context.temp_allocator)
	visited[face] = true
	append(out, face)
	for direction in 0 ..< 2 {
		cur_face := face
		cur_edge := (k + 2) % 4 if direction == 0 else k
		for {
			nf, ne := across(m, &edge_faces, cur_face, cur_edge, visited)
			if nf < 0 do break
			visited[nf] = true
			append(out, nf)
			cur_face, cur_edge = nf, (ne + 2) % 4
		}
	}
	return true
}

// --- Grow / shrink selection (append-only) ---

@(private)
Geo_Edge :: struct {
	a, b:       u32,
	corner:     int,
	faces:      [2]int,
	face_count: int,
}

@(private)
Geo_Adj :: struct {
	edges:       [dynamic]Geo_Edge,
	corner_edge: []int,     // Mesh.corners index -> geometric edge id
	point_head:  []int,     // Mesh.positions index -> first incidence node
	inc_edge:    [dynamic]int,
	inc_next:    [dynamic]int,
}

@(private)
geo_adj_add_point :: proc(adj: ^Geo_Adj, v: u32, eid: int) {
	if int(v) >= len(adj.point_head) do return
	node := len(adj.inc_edge)
	append(&adj.inc_edge, eid)
	append(&adj.inc_next, adj.point_head[v])
	adj.point_head[v] = node
}

@(private)
geo_adj_build :: proc(m: ^Mesh) -> Geo_Adj {
	adj: Geo_Adj
	adj.edges.allocator = context.temp_allocator
	adj.inc_edge.allocator = context.temp_allocator
	adj.inc_next.allocator = context.temp_allocator
	adj.corner_edge = make([]int, len(m.corners), context.temp_allocator)
	for i in 0 ..< len(adj.corner_edge) do adj.corner_edge[i] = -1
	adj.point_head = make([]int, len(m.positions), context.temp_allocator)
	for i in 0 ..< len(adj.point_head) do adj.point_head[i] = -1
	edge_at := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	for f, fi in m.faces {
		count := int(f.count)
		if count < 2 do continue
		for k in 0 ..< count {
			ci := int(f.first) + k
			a := m.corners[ci].vertex
			b := m.corners[int(f.first) + (k + 1) % count].vertex
			if a == b || int(a) >= len(m.positions) || int(b) >= len(m.positions) do continue
			key := mesh_edge_key(a, b)
			eid, found := edge_at[key]
			if !found {
				eid = len(adj.edges)
				edge_at[key] = eid
				append(&adj.edges, Geo_Edge{a = a, b = b, corner = ci, faces = {fi, -1}, face_count = 1})
				geo_adj_add_point(&adj, a, eid)
				geo_adj_add_point(&adj, b, eid)
			} else {
				e := &adj.edges[eid]
				if e.face_count < 2 && e.faces[0] != fi && e.faces[1] != fi {
					e.faces[e.face_count] = fi
					e.face_count += 1
				}
			}
			adj.corner_edge[ci] = eid
		}
	}
	return adj
}

@(private)
geo_other_endpoint :: proc(e: Geo_Edge, v: u32) -> u32 {
	return e.b if e.a == v else e.a
}

@(private)
geo_any_at_point_unpicked :: proc(adj: ^Geo_Adj, v: u32, picked: []bool) -> bool {
	for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
		eid := adj.inc_edge[node]
		if !picked[eid] do return true
	}
	return false
}

// Grow the picks one step: points to edge neighbours, edges to edges sharing a picked point,
// faces to faces sharing a picked edge.  `selected` holds indices of the current kind and the
// result is unique, in index order.  Adjacency is built once, so the work is linear.
mesh_grow_selection :: proc(m: ^Mesh, kind: Mesh_Element, selected: []int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	out_len := len(out^)
	switch kind {
	case .Point:
		if out_len < 0 do return false
		picked := make([]bool, len(m.positions), context.temp_allocator)
		result := make([]bool, len(m.positions), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) { picked[i] = true; result[i] = true }
		adj := geo_adj_build(m)
		for v in 0 ..< len(picked) {
			if !picked[v] do continue
			for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
				other := geo_other_endpoint(adj.edges[adj.inc_edge[node]], u32(v))
				if int(other) < len(result) do result[other] = true
			}
		}
		for i in 0 ..< len(result) do if result[i] do append(out, i)
	case .Edge:
		adj := geo_adj_build(m)
		picked := make([]bool, len(adj.edges), context.temp_allocator)
		result := make([]bool, len(adj.edges), context.temp_allocator)
		for i in selected {
			if i < 0 || i >= len(adj.corner_edge) do continue
			eid := adj.corner_edge[i]
			if eid >= 0 do picked[eid] = true
		}
		for eid in 0 ..< len(adj.edges) do if picked[eid] do result[eid] = true
		for eid in 0 ..< len(adj.edges) {
			if !picked[eid] do continue
			e := adj.edges[eid]
			for v in ([2]u32{e.a, e.b}) {
				for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
					result[adj.inc_edge[node]] = true
				}
			}
		}
		for eid in 0 ..< len(adj.edges) do if result[eid] do append(out, adj.edges[eid].corner)
	case .Face:
		adj := geo_adj_build(m)
		picked := make([]bool, len(m.faces), context.temp_allocator)
		result := make([]bool, len(m.faces), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) { picked[i] = true; result[i] = true }
		for fi in 0 ..< len(m.faces) {
			if !picked[fi] do continue
			f := m.faces[fi]
			for k in 0 ..< int(f.count) {
				eid := adj.corner_edge[int(f.first) + k]
				if eid < 0 do continue
				e := adj.edges[eid]
				for j in 0 ..< e.face_count {
					other := e.faces[j]
					if other >= 0 && other < len(result) do result[other] = true
				}
			}
		}
		for i in 0 ..< len(result) do if result[i] do append(out, i)
	}
	return true
}

// Shrink the picks: drop every picked element that touches an unpicked neighbour (along an
// edge for points, at a shared point for edges, across a shared edge for faces).
mesh_shrink_selection :: proc(m: ^Mesh, kind: Mesh_Element, selected: []int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	switch kind {
	case .Point:
		picked := make([]bool, len(m.positions), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) do picked[i] = true
		adj := geo_adj_build(m)
		for v in 0 ..< len(picked) {
			if !picked[v] do continue
			border := false
			for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
				other := geo_other_endpoint(adj.edges[adj.inc_edge[node]], u32(v))
				if int(other) < len(picked) && !picked[other] { border = true; break }
			}
			if !border do append(out, v)
		}
	case .Edge:
		adj := geo_adj_build(m)
		picked := make([]bool, len(adj.edges), context.temp_allocator)
		for i in selected {
			if i < 0 || i >= len(adj.corner_edge) do continue
			eid := adj.corner_edge[i]
			if eid >= 0 do picked[eid] = true
		}
		for eid in 0 ..< len(adj.edges) {
			if !picked[eid] do continue
			e := adj.edges[eid]
			if geo_any_at_point_unpicked(&adj, e.a, picked) || geo_any_at_point_unpicked(&adj, e.b, picked) do continue
			append(out, e.corner)
		}
	case .Face:
		adj := geo_adj_build(m)
		picked := make([]bool, len(m.faces), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) do picked[i] = true
		for fi in 0 ..< len(m.faces) {
			if !picked[fi] do continue
			f := m.faces[fi]
			border := false
			for k in 0 ..< int(f.count) {
				eid := adj.corner_edge[int(f.first) + k]
				if eid < 0 do continue
				e := adj.edges[eid]
				for j in 0 ..< e.face_count {
					other := e.faces[j]
					if other >= 0 && other < len(picked) && !picked[other] { border = true; break }
				}
				if border do break
			}
			if !border do append(out, fi)
		}
	}
	return true
}

// Append every element of the connected piece containing `index` (points via edges, edges via
// shared points, faces via shared edges), in index order.  Builds adjacency once: linear time.
mesh_connected_selection :: proc(m: ^Mesh, kind: Mesh_Element, index: int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	switch kind {
	case .Point:
		if index < 0 || index >= len(m.positions) do return false
		adj := geo_adj_build(m)
		visited := make([]bool, len(m.positions), context.temp_allocator)
		queue: [dynamic]int
		queue.allocator = context.temp_allocator
		append(&queue, index)
		visited[index] = true
		for head := 0; head < len(queue); head += 1 {
			v := queue[head]
			for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
				other := int(geo_other_endpoint(adj.edges[adj.inc_edge[node]], u32(v)))
				if other >= 0 && other < len(visited) && !visited[other] {
					visited[other] = true
					append(&queue, other)
				}
			}
		}
		for i in 0 ..< len(visited) do if visited[i] do append(out, i)
	case .Edge:
		adj := geo_adj_build(m)
		if index < 0 || index >= len(adj.corner_edge) do return false
		start := adj.corner_edge[index]
		if start < 0 do return false
		visited := make([]bool, len(adj.edges), context.temp_allocator)
		queue: [dynamic]int
		queue.allocator = context.temp_allocator
		append(&queue, start)
		visited[start] = true
		for head := 0; head < len(queue); head += 1 {
			e := adj.edges[queue[head]]
			for v in ([2]u32{e.a, e.b}) {
				for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
					ne := adj.inc_edge[node]
					if !visited[ne] {
						visited[ne] = true
						append(&queue, ne)
					}
				}
			}
		}
		for eid in 0 ..< len(adj.edges) do if visited[eid] do append(out, adj.edges[eid].corner)
	case .Face:
		if index < 0 || index >= len(m.faces) do return false
		adj := geo_adj_build(m)
		visited := make([]bool, len(m.faces), context.temp_allocator)
		queue: [dynamic]int
		queue.allocator = context.temp_allocator
		append(&queue, index)
		visited[index] = true
		for head := 0; head < len(queue); head += 1 {
			f := m.faces[queue[head]]
			for k in 0 ..< int(f.count) {
				eid := adj.corner_edge[int(f.first) + k]
				if eid < 0 do continue
				e := adj.edges[eid]
				for j in 0 ..< e.face_count {
					other := e.faces[j]
					if other >= 0 && other < len(visited) && !visited[other] {
						visited[other] = true
						append(&queue, other)
					}
				}
			}
		}
		for i in 0 ..< len(visited) do if visited[i] do append(out, i)
	}
	return true
}
