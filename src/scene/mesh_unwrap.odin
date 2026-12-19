// SPDX-License-Identifier: GPL-2.0-or-later
// Texture unwrapping: cutting a mesh into flat charts and packing them into the square.
package scene

import "core:math/linalg"
import "core:slice"

// ---------------------------------------------------------------- UV unwrap

@(private)
Unwrap_Chart :: struct {
	faces:                 [dynamic]int,
	normal:                Vec3,
	u_axis, v_axis, ref:   Vec3,
	min_u, min_v:          f32,
	max_u, max_v:          f32,
	width, height:         f32,
	x, y:                  f32,
}

@(private)
unwrap_pack :: proc(charts: []Unwrap_Chart, order: []int, scale, pad: f32, store := false) -> bool {
	usable := 1 - 2 * pad
	if usable <= 0 do return false
	x := pad
	y := pad
	shelf_h := f32(0)
	eps := f32(1e-6)
	for ci in order {
		c := &charts[ci]
		rw := c.width * scale
		rh := c.height * scale
		if rw > usable + eps || rh > usable + eps do return false
		if x > pad && x + rw > 1 - pad + eps {
			x = pad
			y += shelf_h + pad
			shelf_h = 0
		}
		if y + rh > 1 - pad + eps do return false
		if store {
			c.x = x
			c.y = y
		}
		if rh > shelf_h do shelf_h = rh
		x += rw + pad
	}
	return true
}

// Give every face texture positions in [0,1] with no overlap: faces are split into charts by
// normal (the six box directions, with seams where adjacent faces turn away from each other),
// each chart is projected flat, and all charts are shelf-packed at one common texel scale.
// Only corner UVs change; points, faces and animation frames stay untouched. Call between
// mesh_edit_begin/mesh_edit_commit from a tool for a single undo step.
mesh_unwrap :: proc(m: ^Mesh, margin: f32 = 0.02) -> bool {
	n_faces := len(m.faces)
	if n_faces == 0 do return false
	pad := clamp(margin, 0, 0.45)
	scratch := context.temp_allocator
	normals := make([]Vec3, n_faces, scratch)
	buckets := make([]u8, n_faces, scratch)
	parent := make([]int, n_faces, scratch)
	for i in 0 ..< n_faces do parent[i] = i
	find :: proc(parent: []int, i: int) -> int {
		root := i
		for parent[root] != root do root = parent[root]
		j := i
		for parent[j] != root {
			next := parent[j]
			parent[j] = root
			j = next
		}
		return root
	}
	unite :: proc(parent: []int, a, b: int) {
		ra := find(parent, a)
		rb := find(parent, b)
		if ra != rb do parent[rb] = ra
	}
	edges := make(map[Mesh_Edge_Key]int, scratch)
	reserve(&edges, len(m.corners))
	for fi in 0 ..< n_faces {
		f := m.faces[fi]
		n := mesh_face_normal(m^, fi)
		normals[fi] = n
		ax, ay, az := abs(n.x), abs(n.y), abs(n.z)
		if ax >= ay && ax >= az do buckets[fi] = 0 if n.x >= 0 else 1
		else if ay >= az do buckets[fi] = 2 if n.y >= 0 else 3
		else do buckets[fi] = 4 if n.z >= 0 else 5
		for k in 0 ..< int(f.count) {
			a := m.corners[f.first + u32(k)].vertex
			b := m.corners[f.first + u32((k + 1) % int(f.count))].vertex
			if a == b do continue
			key := mesh_edge_key(a, b)
			if prev, has := edges[key]; has {
				if buckets[prev] == buckets[fi] && linalg.dot(normals[prev], n) >= 0.7 do unite(parent, prev, fi)
			} else {
				edges[key] = fi
			}
		}
	}

	root_chart := make([]int, n_faces, scratch)
	for i in 0 ..< n_faces do root_chart[i] = -1
	charts: [dynamic]Unwrap_Chart
	charts.allocator = scratch
	chart_faces: [dynamic][dynamic]int
	chart_faces.allocator = scratch
	for fi in 0 ..< n_faces {
		root := find(parent, fi)
		ci := root_chart[root]
		if ci < 0 {
			ci = len(charts)
			root_chart[root] = ci
			fc: [dynamic]int
			fc.allocator = scratch
			append(&charts, Unwrap_Chart{faces = fc})
			append(&chart_faces, fc)
		}
		append(&chart_faces[ci], fi)
		charts[ci].normal += normals[fi]
	}
	for ci in 0 ..< len(charts) {
		charts[ci].faces = chart_faces[ci]
		// Project along the chart's box axis, not its average normal: every face in the chart is
		// within 55 degrees of that axis, so no face can fold over another when flattened.
		b := buckets[charts[ci].faces[0]]
		n := Vec3{1,0,0} if b == 0 else Vec3{-1,0,0} if b == 1 else Vec3{0,1,0} if b == 2 else Vec3{0,-1,0} if b == 3 else Vec3{0,0,1} if b == 4 else Vec3{0,0,-1}
		charts[ci].normal = n
		a := Vec3{0, 0, 1} if abs(n.z) < 0.9 else Vec3{0, 1, 0}
		u := linalg.cross(a, n)
		ul := linalg.length(u)
		u = u / ul if ul > 1e-12 else Vec3{1, 0, 0}
		v := linalg.cross(n, u)
		charts[ci].u_axis = u
		charts[ci].v_axis = v
		f0 := m.faces[charts[ci].faces[0]]
		charts[ci].ref = m.positions[m.corners[f0.first].vertex]
		min_u, min_v := f32(1e30), f32(1e30)
		max_u, max_v := f32(-1e30), f32(-1e30)
		for fi in charts[ci].faces {
			f := m.faces[fi]
			for k in 0 ..< int(f.count) {
				p := m.positions[m.corners[f.first + u32(k)].vertex] - charts[ci].ref
				pu := linalg.dot(p, u)
				pv := linalg.dot(p, v)
				if pu < min_u do min_u = pu
				if pu > max_u do max_u = pu
				if pv < min_v do min_v = pv
				if pv > max_v do max_v = pv
			}
		}
		charts[ci].min_u, charts[ci].max_u = min_u, max_u
		charts[ci].min_v, charts[ci].max_v = min_v, max_v
		charts[ci].width = max(max_u - min_u, 0)
		charts[ci].height = max(max_v - min_v, 0)
	}

	Order :: struct { index: int, height, width: f32 }
	ord := make([]Order, len(charts), scratch)
	for i in 0 ..< len(charts) do ord[i] = Order{i, charts[i].height, charts[i].width}
	slice.sort_by(ord, proc(a, b: Order) -> bool {
		if a.height != b.height do return a.height > b.height
		if a.width != b.width do return a.width > b.width
		return a.index < b.index
	})
	order := make([]int, len(charts), scratch)
	for o, i in ord do order[i] = o.index

	usable := 1 - 2 * pad
	hi := f32(1e30)
	for c in charts {
		if c.width > 1e-12 do hi = min(hi, usable / c.width)
		if c.height > 1e-12 do hi = min(hi, usable / c.height)
	}
	if hi == 1e30 do hi = 1
	lo := f32(0)
	for _ in 0 ..< 40 {
		mid := (lo + hi) * 0.5
		if unwrap_pack(charts[:], order, mid, pad) {
			lo = mid
		} else {
			hi = mid
		}
	}
	scale := lo * 0.999999
	if scale <= 0 do scale = 1e-9
	unwrap_pack(charts[:], order, scale, pad, true)

	for ci in 0 ..< len(charts) {
		c := &charts[ci]
		for fi in c.faces {
			f := m.faces[fi]
			for k in 0 ..< int(f.count) {
				corner := &m.corners[f.first + u32(k)]
				d := m.positions[corner.vertex] - c.ref
				u := (linalg.dot(d, c.u_axis) - c.min_u) * scale + c.x
				v := (linalg.dot(d, c.v_axis) - c.min_v) * scale + c.y
				corner.uv = {clamp(u, 0, 1), clamp(v, 0, 1)}
			}
		}
	}
	m.version += 1
	return true
}

// Unwrap as one undo step for a tool.
mesh_unwrap_step :: proc(s: ^Scene, h: ^History, id: Mesh_ID, margin: f32 = 0.02) -> bool {
	m := find_mesh(s, id)
	if m == nil || len(m.faces) == 0 do return false
	before := mesh_edit_begin(s, id)
	_ = mesh_unwrap(m, margin)
	mesh_edit_commit(s, h, id, before)
	return true
}

// Whether two faces share texture space, or a texture place lies outside the square, so paint on
// one face would also show on another. Checked on a coarse grid of sample points.
// Faces of group `skip` (a tile sheet's, which share tiles on purpose) are left out.
mesh_uvs_overlap :: proc(m: Mesh, skip := -1) -> bool {
	GRID :: 128
	owner := make([]i32, GRID * GRID, context.temp_allocator)
	for &o in owner do o = -1
	for f, fi in m.faces {
		if f.count < 3 || int(f.group) == skip do continue
		for k in 0 ..< f.count {
			uv := m.corners[f.first + k].uv
			if uv.x < -0.001 || uv.x > 1.001 || uv.y < -0.001 || uv.y > 1.001 do return true
		}
		a := m.corners[f.first].uv
		for k in 1 ..< f.count - 1 {
			b := m.corners[f.first + k].uv
			c := m.corners[f.first + k + 1].uv
			area := (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
			if abs(area) < 1e-12 do continue
			x0 := max(int(min(a.x, b.x, c.x) * GRID), 0)
			x1 := min(int(max(a.x, b.x, c.x) * GRID), GRID - 1)
			y0 := max(int(min(a.y, b.y, c.y) * GRID), 0)
			y1 := min(int(max(a.y, b.y, c.y) * GRID), GRID - 1)
			for y in y0 ..= y1 {
				for x in x0 ..= x1 {
					p := [2]f32{(f32(x) + 0.5) / GRID, (f32(y) + 0.5) / GRID}
					w0 := ((b.x - p.x) * (c.y - p.y) - (c.x - p.x) * (b.y - p.y)) / area
					w1 := ((c.x - p.x) * (a.y - p.y) - (a.x - p.x) * (c.y - p.y)) / area
					w2 := 1 - w0 - w1
					// Strictly inside, so neighbours that only share an edge do not count.
					if w0 <= 1e-4 || w1 <= 1e-4 || w2 <= 1e-4 do continue
					cell := &owner[y * GRID + x]
					if cell^ >= 0 && cell^ != i32(fi) do return true
					cell^ = i32(fi)
				}
			}
		}
	}
	return false
}
