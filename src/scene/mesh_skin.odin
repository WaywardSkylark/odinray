// SPDX-License-Identifier: GPL-2.0-or-later
// Keeping the skin (bone weights per point) in step with point edits.
package scene

import "core:slice"

// Keep one skin per point whenever the mesh is rigged. A missing or extra entry is padded with
// an unweighted skin or trimmed; tools that add points append their own entries.
@(private)
mesh_skin_ensure_len :: proc(m: ^Mesh, n: int) {
	if len(m.skin) == 0 do return
	if len(m.skin) < n {
		old := len(m.skin)
		resize(&m.skin, n)
		for i in old ..< n do m.skin[i] = {}
	} else if len(m.skin) > n {
		resize(&m.skin, n)
	}
}

// A valid skin: positive weights on real bones, adding up to 1, or all zero for an unweighted point.
@(private)
mesh_skin_valid :: proc(m: ^Mesh, s: Mesh_Skin) -> Mesh_Skin {
	out: Mesh_Skin
	total: f32
	for k in 0 ..< 4 {
		w := s.weight[k]
		if !(w > 0) || int(s.bone[k]) >= len(m.bones) do continue
		out.bone[k] = s.bone[k]
		out.weight[k] = w
		total += w
	}
	if !(total > 0) do return {}
	for k in 0 ..< 4 do if out.weight[k] > 0 do out.weight[k] /= total
	return out
}

@(private)
mesh_skin_from_point :: proc(m: ^Mesh, idx: int) -> Mesh_Skin {
	if idx < 0 || idx >= len(m.skin) do return {}
	return mesh_skin_valid(m, m.skin[idx])
}

@(private)
Skin_Total :: struct { bone: u16, weight: f32 }

@(private)
mesh_skin_accum :: proc(acc: ^[dynamic]Skin_Total, m: ^Mesh, s: Mesh_Skin) {
	for k in 0 ..< 4 {
		w := s.weight[k]
		if !(w > 0) || int(s.bone[k]) >= len(m.bones) do continue
		found := false
		for &e in acc {
			if e.bone == s.bone[k] {
				e.weight += w
				found = true
				break
			}
		}
		if !found do append(acc, Skin_Total{s.bone[k], w})
	}
}

// Turn an accumulated bone weight list into a skin: the four strongest bones, normalized.
@(private)
mesh_skin_finish :: proc(acc: ^[dynamic]Skin_Total, m: ^Mesh) -> Mesh_Skin {
	slice.sort_by(acc[:], proc(a, b: Skin_Total) -> bool {
		if a.weight != b.weight do return a.weight > b.weight
		return a.bone < b.bone
	})
	out: Mesh_Skin
	total: f32
	n := 0
	for e in acc {
		if n >= 4 || !(e.weight > 0) do break
		if int(e.bone) >= len(m.bones) do continue
		out.bone[n] = e.bone
		out.weight[n] = e.weight
		total += e.weight
		n += 1
	}
	if !(total > 0) do return {}
	for k in 0 ..< n do out.weight[k] /= total
	return out
}

@(private)
mesh_skin_average_points :: proc(m: ^Mesh, points: []u32) -> Mesh_Skin {
	acc: [dynamic]Skin_Total
	acc.allocator = context.temp_allocator
	for p in points {
		i := int(p)
		if i >= 0 && i < len(m.skin) do mesh_skin_accum(&acc, m, m.skin[i])
	}
	return mesh_skin_finish(&acc, m)
}

@(private)
mesh_skin_average_face :: proc(m: ^Mesh, f: Mesh_Face) -> Mesh_Skin {
	acc: [dynamic]Skin_Total
	acc.allocator = context.temp_allocator
	for k in 0 ..< f.count {
		i := int(m.corners[f.first + k].vertex)
		if i >= 0 && i < len(m.skin) do mesh_skin_accum(&acc, m, m.skin[i])
	}
	return mesh_skin_finish(&acc, m)
}

@(private)
mesh_skin_push_copy :: proc(m: ^Mesh, src: int) {
	if len(m.skin) == 0 do return
	append(&m.skin, mesh_skin_from_point(m, src))
}
