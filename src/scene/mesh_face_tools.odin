// SPDX-License-Identifier: GPL-2.0-or-later
// Face tools: extrude, inset, delete, flip, subdivide, duplicate, fill and bridge.
package scene

import "core:slice"

// Push a face out along its normal, leaving a wall of quads around it: the basic way to grow a
// shape. The face keeps its place in the list; the walls are added after the last face.
// Change a mesh this way only between mesh_edit_begin and mesh_edit_commit, so it can be undone.
mesh_extrude_face :: proc(m: ^Mesh, face: int, distance: f32) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	if mesh_face_normal(m^, face) == {} do return false
	old := make([]u32, f.count, context.temp_allocator)
	base := u32(len(m.positions))
	mesh_skin_ensure_len(m, int(base))
	for i in 0 ..< f.count do old[i] = m.corners[f.first + i].vertex
	for pos in mesh_all_frames(m) {   // each frame pushes the face out along its own normal
		n := face_normal_in(m^, pos[:], face)
		for v in old do append(pos, pos[v] + n * distance)
	}
	for v in old do mesh_skin_push_copy(m, int(v))
	for i in 0 ..< f.count do m.corners[f.first + i].vertex = base + i
	for i in 0 ..< f.count {
		j := (i + 1) % f.count
		mesh_add_face(m, {old[i], old[j], base + j, base + i}, nil, f.group, false)
	}
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Shrink a face towards its middle, leaving a ring of quads around it: with extrude, the usual
// way to raise a panel or cut a window. amount 0 keeps the face, 1 shrinks it to a point.
mesh_inset_face :: proc(m: ^Mesh, face: int, amount: f32) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	old := make([]u32, f.count, context.temp_allocator)
	base := u32(len(m.positions))
	mesh_skin_ensure_len(m, int(base))
	for i in 0 ..< f.count do old[i] = m.corners[f.first + i].vertex
	for pos in mesh_all_frames(m) {
		middle: Vec3
		for v in old do middle += pos[v]
		middle /= f32(f.count)
		for v in old do append(pos, pos[v] + (middle - pos[v]) * clamp(amount, 0, 1))
	}
	for v in old do mesh_skin_push_copy(m, int(v))
	for i in 0 ..< f.count do m.corners[f.first + i].vertex = base + i
	for i in 0 ..< f.count {
		j := (i + 1) % f.count
		mesh_add_face(m, {old[i], old[j], base + j, base + i}, nil, f.group, false)
	}
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Remove a face, leaving a hole. Its points stay while other faces use them.
mesh_delete_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	// Its corners go too, and later faces move down: no corner is ever left over that names a
	// point the clean-up below has dropped.
	f := m.faces[face]
	remove_range(&m.corners, int(f.first), int(f.first + f.count))
	ordered_remove(&m.faces, face)
	for &g in m.faces do if g.first > f.first do g.first -= f.count
	m.version += 1
	mesh_drop_unused(m)              // a face on its own leaves no stray points behind
	return true
}

// Turn a face round so it looks the other way (its corners in the opposite order).
mesh_flip_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	c := m.corners[f.first:f.first + f.count]
	for i in 0 ..< len(c) / 2 do c[i], c[len(c) - 1 - i] = c[len(c) - 1 - i], c[i]
	m.version += 1
	return true
}

// Add a point in the middle of a face and one on every edge, turn the face into one quad per
// corner, and insert each edge point into the neighbouring face so the surface stays closed.
mesh_subdivide_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	if f.count < 3 do return false
	base := u32(len(m.positions))
	mesh_skin_ensure_len(m, int(base))
	// Edge points, one per edge, plus the middle.
	keys := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	edge_idx := make([]u32, f.count, context.temp_allocator)
	for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex
		b := m.corners[f.first + (k + 1) % f.count].vertex
		key := mesh_edge_key(a, b)
		if p, found := keys[key]; found {
			edge_idx[k] = p
		} else {
			p := u32(len(m.positions))
			for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
			mesh_skin_push_copy(m, int(a))
			keys[key] = p
			edge_idx[k] = p
		}
	}
	center := u32(len(m.positions))
	for pos in mesh_all_frames(m) {
		c: Vec3
		for k in 0 ..< f.count do c += pos[m.corners[f.first + k].vertex]
		append(pos, c / f32(f.count))
	}
	if len(m.skin) > 0 do append(&m.skin, mesh_skin_average_face(m, f))
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	for g, gi in m.faces {
		if gi == face do continue
		first := u32(len(corners))
		for k in 0 ..< g.count {
			c := m.corners[g.first + k]
			append(&corners, c)
			next := m.corners[g.first + (k + 1) % g.count]
			if p, found := keys[mesh_edge_key(c.vertex, next.vertex)]; found {
				append(&corners, Mesh_Corner{vertex = p, uv = (c.uv + next.uv) * 0.5, color = corner_color_mid(c, next)})
			}
		}
		append(&faces, Mesh_Face{first, u32(len(corners)) - first, g.group, g.smooth})
	}
	// One quad per original corner.
	center_uv: [2]f32
	for k in 0 ..< f.count do center_uv += m.corners[f.first + k].uv
	center_uv /= f32(f.count)
	for k in 0 ..< f.count {
		prev := (k + f.count - 1) % f.count
		first := u32(len(corners))
		q := [4]u32{m.corners[f.first + k].vertex, edge_idx[k], center, edge_idx[prev]}
		uv0 := m.corners[f.first + k].uv
		uvn := m.corners[f.first + (k + 1) % f.count].uv
		uvp := m.corners[f.first + prev].uv
		uv := [4][2]f32{uv0, (uv0 + uvn) * 0.5, center_uv, (uvp + uv0) * 0.5}
		for j in 0 ..< 4 do append(&corners, Mesh_Corner{vertex = q[j], uv = uv[j]})
		append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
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

// Subdivide many faces with one rebuild. Selected faces are subdivided together; an edge shared
// by two selected faces gets one midpoint. This is the batch form of mesh_subdivide_face.
mesh_subdivide_faces :: proc(m: ^Mesh, faces: []int) -> bool {
	if len(faces) == 0 do return false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	any := false
	for fi in faces {
		if fi >= 0 && fi < len(m.faces) && !selected[fi] {
			selected[fi] = true
			any = true
		}
	}
	if !any do return false
	mesh_skin_ensure_len(m, len(m.positions))
	point_of := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	edges := make([][dynamic]u32, len(m.faces), context.temp_allocator)
	centers := make([]u32, len(m.faces), context.temp_allocator)
	order: [dynamic]int
	defer delete(order)
	for fi in 0 ..< len(m.faces) do if selected[fi] do append(&order, fi)
	slice.sort(order[:])
	for oi := len(order) - 1; oi >= 0; oi -= 1 {
		fi := order[oi]
		f := m.faces[fi]
		edges[fi] = make([dynamic]u32, f.count, context.temp_allocator)
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			key := mesh_edge_key(a, b)
			if p, found := point_of[key]; found {
				edges[fi][k] = p
			} else {
				p := u32(len(m.positions))
				for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
				mesh_skin_push_copy(m, int(a))
				point_of[key] = p
				edges[fi][k] = p
			}
		}
		centers[fi] = u32(len(m.positions))
		for pos in mesh_all_frames(m) {
			c: Vec3
			for k in 0 ..< f.count do c += pos[m.corners[f.first + k].vertex]
			append(pos, c / f32(f.count))
		}
		if len(m.skin) > 0 do append(&m.skin, mesh_skin_average_face(m, f))
	}
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces_out)
	// Unselected faces keep their order and receive edge points from the selection.
	for f, fi in m.faces {
		if selected[fi] do continue
		first := u32(len(corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			append(&corners, c)
			a := c.vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			if p, found := point_of[mesh_edge_key(a, b)]; found {
				next := m.corners[f.first + (k + 1) % f.count]
				append(&corners, Mesh_Corner{vertex = p, uv = (c.uv + next.uv) * 0.5, color = corner_color_mid(c, next)})
			}
		}
		append(&faces_out, Mesh_Face{first, u32(len(corners)) - first, f.group, f.smooth})
	}
	// Selected quads are appended in the same descending order the single calls would use.
	for oi := len(order) - 1; oi >= 0; oi -= 1 {
		fi := order[oi]
		f := m.faces[fi]
		center := centers[fi]
		center_uv: [2]f32
		for k in 0 ..< f.count do center_uv += m.corners[f.first + k].uv
		center_uv /= f32(f.count)
		for k in 0 ..< f.count {
			prev := (k + f.count - 1) % f.count
			first := u32(len(corners))
			uv0 := m.corners[f.first + k].uv
			uvn := m.corners[f.first + (k + 1) % f.count].uv
			uvp := m.corners[f.first + prev].uv
			q := [4]u32{m.corners[f.first + k].vertex, edges[fi][k], center, edges[fi][prev]}
			uv := [4][2]f32{uv0, (uv0 + uvn) * 0.5, center_uv, (uvp + uv0) * 0.5}
			for j in 0 ..< 4 do append(&corners, Mesh_Corner{vertex = q[j], uv = uv[j]})
			append(&faces_out, Mesh_Face{first, 4, f.group, f.smooth})
		}
	}

	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	corners, faces_out = nil, nil
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Delete many faces with one rebuild. Face numbers are original indices; out-of-range and
// duplicate entries are ignored.
mesh_delete_faces :: proc(m: ^Mesh, faces: []int) -> bool {
	if len(faces) == 0 do return false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	any := false
	for fi in faces {
		if fi >= 0 && fi < len(m.faces) && !selected[fi] {
			selected[fi] = true
			any = true
		}
	}
	if !any do return false
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces_out)
	for f, fi in m.faces {
		if selected[fi] do continue
		first := u32(len(corners))
		for k in 0 ..< f.count do append(&corners, m.corners[f.first + k])
		append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	corners, faces_out = nil, nil
	_ = mesh_drop_unused(m)
	m.version += 1
	return true
}

@(private)
Boundary_Loop :: struct {
	verts: [dynamic]u32,
	uvs:   [dynamic][2]f32,
	group: u16,
	smooth: bool,
}

// Boundary edges are directed as their one face walks them; the loop runs the same way.
@(private)
mesh_boundary_loop :: proc(m: ^Mesh, corner: int) -> (loop: Boundary_Loop, ok: bool) {
	face, edge := mesh_corner_face(m^, corner)
	if face < 0 do return loop, false
	EI :: struct { count: int, from, to: u32, uv: [2]f32, face: int }
	uses := make(map[Mesh_Edge_Key]EI, context.temp_allocator)
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			n := m.corners[f.first + (k + 1) % f.count]
			key := mesh_edge_key(c.vertex, n.vertex)
			u := uses[key]
			u.count += 1
			if u.count == 1 {
				u.from, u.to, u.uv, u.face = c.vertex, n.vertex, c.uv, fi
			}
			uses[key] = u
		}
	}
	a0 := m.corners[m.faces[face].first + u32(edge)].vertex
	b0 := m.corners[m.faces[face].first + u32((edge + 1) % int(m.faces[face].count))].vertex
	key0 := mesh_edge_key(a0, b0)
	u0, found := uses[key0]
	if !found || u0.count != 1 || u0.from != a0 || u0.to != b0 do return loop, false
	out := make(map[u32]EI, context.temp_allocator)
	// In face order, the first open edge out of a point wins: map order changes from run to run.
	for f in m.faces do for k in 0 ..< f.count {
		u := uses[mesh_edge_key(m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex)]
		if u.count == 1 && !(u.from in out) do out[u.from] = u
	}
	append(&loop.verts, a0)
	append(&loop.uvs, u0.uv)
	loop.group, loop.smooth = m.faces[u0.face].group, m.faces[u0.face].smooth
	cur := a0
	next := b0
	for _ in 0 ..< len(m.corners) {   // a loop has at most one step per corner
		if next == a0 do return loop, len(loop.verts) >= 3
		append(&loop.verts, next)
		e, has := out[next]
		if !has do return loop, false
		append(&loop.uvs, e.uv)
		cur, next = next, e.to
	}
	return loop, false
}

// Close an open boundary loop with one face, wound opposite the faces it joins.
mesh_fill_hole :: proc(m: ^Mesh, corner: int) -> bool {
	loop, ok := mesh_boundary_loop(m, corner)
	defer delete(loop.verts)
	defer delete(loop.uvs)
	if !ok do return false
	n := len(loop.verts)
	vs := make([]u32, n, context.temp_allocator)
	uvs := make([][2]f32, n, context.temp_allocator)
	for i in 0 ..< n {
		j := n - 1 - i
		vs[i] = loop.verts[j]
		uvs[i] = loop.uvs[j]
	}
	if !mesh_add_face(m, vs, uvs, loop.group, loop.smooth) do return false
	m.version += 1
	return true
}

// Join two boundary loops with the same number of points using quads. The loops are aligned by
// the rotation that puts corresponding points closest together, keeping the winding opposite on
// both sides.
mesh_bridge :: proc(m: ^Mesh, edge_a, edge_b: int) -> bool {
	a, aok := mesh_boundary_loop(m, edge_a)
	defer delete(a.verts); defer delete(a.uvs)
	if !aok do return false
	b, bok := mesh_boundary_loop(m, edge_b)
	defer delete(b.verts); defer delete(b.uvs)
	if !bok do return false
	n := len(a.verts)
	if n != len(b.verts) || n < 3 do return false
	for v in b.verts do if v == a.verts[0] do return false   // both edges on one loop
	// Reverse A so the bridge edge runs opposite the faces on A; B stays forward, and the
	// quad edge on B runs opposite its faces too.
	ar := make([]u32, n, context.temp_allocator)
	aruv := make([][2]f32, n, context.temp_allocator)
	for i in 0 ..< n {
		ar[i] = a.verts[n - 1 - i]
		aruv[i] = a.uvs[n - 1 - i]
	}
	// Pick the B rotation closest to A's reversed order in the first frame.
	best_shift, best_cost := 0, f32(1e30)
	for s in 0 ..< n {
		cost := f32(0)
		for i in 0 ..< n {
			d := m.positions[ar[i]] - m.positions[b.verts[(i + s) % n]]
			cost += d.x * d.x + d.y * d.y + d.z * d.z
		}
		if cost < best_cost do best_cost, best_shift = cost, s
	}
	for i in 0 ..< n {
		j := (i + 1) % n
		bi := (i + best_shift) % n
		bj := (j + best_shift) % n
		q := [4]u32{ar[i], ar[j], b.verts[bj], b.verts[bi]}
		uv := [4][2]f32{aruv[i], aruv[j], b.uvs[bj], b.uvs[bi]}
		if !mesh_add_face(m, q[:], uv[:], a.group, a.smooth) do return false
	}
	m.version += 1
	return true
}

// Copy the picked faces with their own points, shared between the copies. All animation frames
// are copied, UVs/group/smoothing stay on each face, and the new face numbers are returned
// (temp memory, in original face order). Refuses the whole call on any bad face index.
mesh_duplicate_faces :: proc(m: ^Mesh, faces: []int) -> (new_faces: []int, ok: bool) {
	if len(faces) == 0 do return nil, false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	count := 0
	for fi in faces {
		if fi < 0 || fi >= len(m.faces) do return nil, false
		if !selected[fi] {
			selected[fi] = true
			count += 1
		}
	}
	if count == 0 do return nil, false
	remap := make([]int, len(m.positions), context.temp_allocator)
	mesh_skin_ensure_len(m, len(m.positions))
	for &r in remap do r = -1
	// New points first, shared by every copied face that uses the old point.
	for f, fi in m.faces {
		if !selected[fi] do continue
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			if remap[v] >= 0 do continue
			idx := len(m.positions)
			remap[v] = idx
			for pos in mesh_all_frames(m) do append(pos, pos[v])
			mesh_skin_push_copy(m, int(v))
		}
	}
	out: [dynamic]int
	out.allocator = context.temp_allocator
	face_count := len(m.faces)
	for fi in 0 ..< face_count {
		f := m.faces[fi]
		if !selected[fi] do continue
		first := u32(len(m.corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			c.vertex = u32(remap[c.vertex])
			append(&m.corners, c)
		}
		append(&out, len(m.faces))
		append(&m.faces, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	m.version += 1
	mesh_pose_refresh(m)
	return out[:], true
}
