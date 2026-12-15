// SPDX-License-Identifier: GPL-2.0-or-later
// Painting skin weights: small per-point edits, weight brushes and weight strokes with undo.
package scene

import "core:math"
import "core:slice"

Weight_Mode :: enum { Add, Subtract, Smooth }

Weight_Hit :: struct {
	point:   u32,
	falloff: f32,
}

// One brush stroke. Fields are an implementation detail; callers only keep the value alive
// between begin, stamp, and end/cancel.
Weight_Stroke :: struct {
	mesh:          Mesh_ID,
	bone:          int,
	points:        [dynamic]u32,
	before:        [dynamic]Mesh_Skin,
	touched:       map[u32]int,
	touched_ready: bool,
	created:       bool,
	adjacency:     [dynamic][dynamic]u32,
	has_adjacency: bool,
}

// Weight of `bone` on a skin entry, or 0 when the bone is absent or out of range.
skin_weight_for_bone :: proc(skin: Mesh_Skin, bone: int) -> f32 {
	if bone < 0 || bone > 0xFFFF do return 0
	total: f32
	for k in 0 ..< 4 {
		w := skin.weight[k]
		if !(w > 0) || math.is_inf(w, 0) || int(skin.bone[k]) != bone do continue
		total += w
	}
	return total
}

// Keep only positive weights on real bones, merge repeated bones, and normalize. Unused slots
// stay zero.
@(private)
weight_skin_clean :: proc(m: ^Mesh, src: Mesh_Skin) -> Mesh_Skin {
	out: Mesh_Skin
	count := 0
	for k in 0 ..< 4 {
		w := src.weight[k]
		if !(w > 0) || math.is_inf(w, 0) do continue
		b := int(src.bone[k])
		if b < 0 || b >= len(m.bones) do continue
		merged := false
		for j in 0 ..< count {
			if int(out.bone[j]) == b {
				out.weight[j] += w
				merged = true
				break
			}
		}
		if merged do continue
		if count < 4 {
			out.bone[count] = u16(b)
			out.weight[count] = w
			count += 1
		}
	}
	total: f32
	for j in 0 ..< count do total += out.weight[j]
	if !(total > 0) || math.is_inf(total, 0) do return {}
	for j in 0 ..< count do out.weight[j] /= total
	return out
}

// Whether two skins hold the same bone weights, ignoring slot order and zero/invalid entries.
@(private)
weight_skin_same :: proc(a, b: Mesh_Skin) -> bool {
	for k in 0 ..< 4 {
		aw := a.weight[k]
		if !(aw > 0) || math.is_inf(aw, 0) do continue
		bw: f32
		for j in 0 ..< 4 {
			w := b.weight[j]
			if !(w > 0) || math.is_inf(w, 0) do continue
			if b.bone[j] == a.bone[k] do bw += w
		}
		if abs(aw - bw) > 1e-6 do return false
	}
	for k in 0 ..< 4 {
		bw := b.weight[k]
		if !(bw > 0) || math.is_inf(bw, 0) do continue
		aw: f32
		for j in 0 ..< 4 {
			w := a.weight[j]
			if !(w > 0) || math.is_inf(w, 0) do continue
			if a.bone[j] == b.bone[k] do aw += w
		}
		if abs(aw - bw) > 1e-6 do return false
	}
	return true
}

@(private)
weight_indices_ok :: proc(m: ^Mesh, point, bone: int) -> bool {
	if m == nil do return false
	if point < 0 || point >= len(m.positions) || point >= len(m.skin) do return false
	if bone < 0 || bone >= len(m.bones) do return false
	return true
}

// Add weight for one bone to a point's skin. When the point already carries four bones and the
// selected bone is absent, the weakest slot makes room for it.
mesh_weight_add :: proc(m: ^Mesh, point, bone: int, amount: f32) -> bool {
	if !(amount > 0) || math.is_inf(amount, 0) do return false
	if !weight_indices_ok(m, point, bone) do return false
	amt := min(amount, f32(1))
	old := m.skin[point]
	skin := weight_skin_clean(m, old)
	slot := -1
	for k in 0 ..< 4 {
		if skin.weight[k] > 0 && int(skin.bone[k]) == bone {
			slot = k
			break
		}
	}
	if slot < 0 {
		free := -1
		for k in 0 ..< 4 {
			if !(skin.weight[k] > 0) {
				free = k
				break
			}
		}
		if free < 0 {
			free = 0
			for k in 1 ..< 4 {
				if skin.weight[k] < skin.weight[free] do free = k
			}
		}
		skin.bone[free] = u16(bone)
		skin.weight[free] = amt
	} else {
		skin.weight[slot] += amt
	}
	total: f32
	for k in 0 ..< 4 do if skin.weight[k] > 0 do total += skin.weight[k]
	if !(total > 0) || math.is_inf(total, 0) do return false
	for k in 0 ..< 4 {
		if skin.weight[k] > 0 {
			skin.weight[k] /= total
		} else {
			skin.bone[k] = 0
			skin.weight[k] = 0
		}
	}
	if weight_skin_same(old, skin) do return false
	m.skin[point] = skin
	return true
}

// Reduce one bone's weight and renormalize what remains. A point following only that bone keeps
// it at 1; slots that fall to zero are dropped.
mesh_weight_subtract :: proc(m: ^Mesh, point, bone: int, amount: f32) -> bool {
	if !(amount > 0) || math.is_inf(amount, 0) do return false
	if !weight_indices_ok(m, point, bone) do return false
	amt := min(amount, f32(1))
	old := m.skin[point]
	skin := weight_skin_clean(m, old)
	slot := -1
	count := 0
	for k in 0 ..< 4 {
		if skin.weight[k] > 0 {
			count += 1
			if int(skin.bone[k]) == bone do slot = k
		}
	}
	if slot < 0 do return false
	if count <= 1 {
		skin.weight[slot] = 1
		if weight_skin_same(old, skin) do return false
		m.skin[point] = skin
		return true
	}
	remaining := skin.weight[slot] - amt
	if remaining > 0 {
		skin.weight[slot] = remaining
	} else {
		skin.bone[slot] = 0
		skin.weight[slot] = 0
	}
	total: f32
	for k in 0 ..< 4 do if skin.weight[k] > 0 do total += skin.weight[k]
	if !(total > 0) do return false
	for k in 0 ..< 4 {
		if skin.weight[k] > 0 {
			skin.weight[k] /= total
		} else {
			skin.bone[k] = 0
			skin.weight[k] = 0
		}
	}
	if weight_skin_same(old, skin) do return false
	m.skin[point] = skin
	return true
}

@(private)
Weight_Bone_Total :: struct { bone: u16, weight: f32 }

// Blend a point's skin towards the average of its neighbours' skins, then keep the four
// strongest bones and normalize.
mesh_weight_smooth :: proc(m: ^Mesh, point: int, neighbors: []u32, amount: f32) -> bool {
	if !(amount > 0) || math.is_inf(amount, 0) do return false
	if m == nil || point < 0 || point >= len(m.positions) || point >= len(m.skin) do return false
	if len(neighbors) == 0 do return false
	amt := min(amount, f32(1))

	acc: [dynamic]Weight_Bone_Total
	defer delete(acc)
	weighted_neighbors := 0
	for nb in neighbors {
		ni := int(nb)
		if ni < 0 || ni >= len(m.positions) || ni >= len(m.skin) do continue
		ns := weight_skin_clean(m, m.skin[ni])
		has := false
		for k in 0 ..< 4 do if ns.weight[k] > 0 do has = true
		if !has do continue
		weighted_neighbors += 1
		for k in 0 ..< 4 {
			w := ns.weight[k]
			if !(w > 0) do continue
			found := false
			for &e in acc {
				if e.bone == ns.bone[k] {
					e.weight += w
					found = true
					break
				}
			}
			if !found do append(&acc, Weight_Bone_Total{ns.bone[k], w})
		}
	}
	if weighted_neighbors == 0 do return false
	total_avg: f32
	for e in acc do total_avg += e.weight
	if !(total_avg > 0) || math.is_inf(total_avg, 0) do return false
	for &e in acc do e.weight /= total_avg

	old := m.skin[point]
	old_clean := weight_skin_clean(m, old)
	comb: [dynamic]Weight_Bone_Total
	defer delete(comb)
	add_comb :: proc(list: ^[dynamic]Weight_Bone_Total, bone: u16, weight: f32) {
		if !(weight > 0) do return
		for &e in list {
			if e.bone == bone {
				e.weight += weight
				return
			}
		}
		append(list, Weight_Bone_Total{bone, weight})
	}
	for k in 0 ..< 4 {
		w := old_clean.weight[k]
		if w > 0 do add_comb(&comb, old_clean.bone[k], w * (1 - amt))
	}
	for e in acc do add_comb(&comb, e.bone, e.weight * amt)

	slice.sort_by(comb[:], proc(a, b: Weight_Bone_Total) -> bool {
		if a.weight != b.weight do return a.weight > b.weight
		return a.bone < b.bone
	})
	out: Mesh_Skin
	n := 0
	total: f32
	for e in comb {
		if n >= 4 do break
		if !(e.weight > 0) || int(e.bone) >= len(m.bones) do continue
		out.bone[n] = e.bone
		out.weight[n] = e.weight
		total += e.weight
		n += 1
	}
	if !(total > 0) || math.is_inf(total, 0) do return false
	for k in 0 ..< n do out.weight[k] /= total
	if weight_skin_same(old, out) do return false
	m.skin[point] = out
	return true
}

// Keep skin one entry per point, creating zero entries when the mesh had no skin yet.
@(private)
weight_skin_ensure_len :: proc(m: ^Mesh, created: ^bool) -> (old_len: int) {
	old_len = len(m.skin)
	n := len(m.positions)
	if old_len == n do return old_len
	if old_len == 0 {
		if created != nil do created^ = true
		resize(&m.skin, n)
		for i in 0 ..< n do m.skin[i] = {}
		return old_len
	}
	resize(&m.skin, n)
	if old_len < n {
		for i in old_len ..< n do m.skin[i] = {}
	}
	return old_len
}

// Build the point-to-point adjacency from mesh faces once per stroke, on the first Smooth stamp.
@(private)
weight_stroke_build_adjacency :: proc(m: ^Mesh, stroke: ^Weight_Stroke) {
	if stroke.has_adjacency do return
	n := len(m.positions)
	stroke.adjacency = make([dynamic][dynamic]u32, n)
	add_neighbor :: proc(list: ^[dynamic]u32, p: u32) {
		for q in list do if q == p do return
		append(list, p)
	}
	for f in m.faces {
		if f.count < 2 do continue
		count := int(f.count)
		for k in 0 ..< count {
			a := int(m.corners[int(f.first) + k].vertex)
			b := int(m.corners[int(f.first) + ((k + 1) % count)].vertex)
			if a < 0 || a >= n || b < 0 || b >= n || a == b do continue
			add_neighbor(&stroke.adjacency[a], u32(b))
			add_neighbor(&stroke.adjacency[b], u32(a))
		}
	}
	stroke.has_adjacency = true
}

@(private)
weight_stroke_free :: proc(stroke: ^Weight_Stroke) {
	if stroke == nil do return
	delete(stroke.points)
	delete(stroke.before)
	if stroke.touched_ready do delete(stroke.touched)
	for &n in stroke.adjacency do delete(n)
	delete(stroke.adjacency)
	stroke^ = {}
}

// Start a weight stroke on one bone. Nothing in the scene changes until a stamp.
weight_stroke_begin :: proc(s: ^Scene, id: Mesh_ID, bone: int) -> (stroke: Weight_Stroke, ok: bool) {
	if s == nil do return stroke, false
	m := find_mesh(s, id)
	if m == nil do return stroke, false
	if bone < 0 || bone >= len(m.bones) do return stroke, false
	stroke.mesh = id
	stroke.bone = bone
	return stroke, true
}

// Apply one brush dab to each hit point. Returns true when at least one point's skin changed.
weight_stroke_stamp :: proc(s: ^Scene, stroke: ^Weight_Stroke, mode: Weight_Mode, hits: []Weight_Hit, strength: f32) -> bool {
	if s == nil || stroke == nil do return false
	if stroke.mesh == 0 do return false
	m := find_mesh(s, stroke.mesh)
	if m == nil do return false
	if stroke.bone < 0 || stroke.bone >= len(m.bones) do return false
	if len(hits) == 0 || !(strength > 0) || math.is_inf(strength, 0) do return false

	prev_skin_len := len(m.skin)
	changed_any := false
	padded_skin := false
	for hit in hits {
		falloff := clamp(hit.falloff, 0, 1)
		if !(falloff > 0) do continue
		amount := clamp(strength * falloff, 0, 1)
		if !(amount > 0) do continue
		pi := int(hit.point)
		if pi < 0 || pi >= len(m.positions) do continue

		if len(m.skin) != len(m.positions) {
			old_len := weight_skin_ensure_len(m, &stroke.created)
			if old_len > 0 && old_len < len(m.positions) do padded_skin = true
		}
		if pi >= len(m.skin) do continue
		before_skin := m.skin[pi]

		changed := false
		switch mode {
		case .Add:
			changed = mesh_weight_add(m, pi, stroke.bone, amount)
		case .Subtract:
			changed = mesh_weight_subtract(m, pi, stroke.bone, amount)
		case .Smooth:
			weight_stroke_build_adjacency(m, stroke)
			neighbors: []u32
			if pi < len(stroke.adjacency) do neighbors = stroke.adjacency[pi][:]
			changed = mesh_weight_smooth(m, pi, neighbors, amount)
		}
		if !changed do continue
		if !stroke.touched_ready {
			stroke.touched = make(map[u32]int)
			stroke.touched_ready = true
		}
		if _, seen := stroke.touched[hit.point]; !seen {
			stroke.touched[hit.point] = len(stroke.points)
			append(&stroke.points, hit.point)
			append(&stroke.before, before_skin)
		}
		changed_any = true
	}
	if !changed_any {
		// A stamp that only prepared the skin must leave the mesh as it found it.
		if len(stroke.points) == 0 {
			if stroke.created {
				clear(&m.skin)
				stroke.created = false
			} else if padded_skin && len(m.skin) > prev_skin_len {
				resize(&m.skin, prev_skin_len)
			}
		}
		return false
	}
	if mesh_is_posed(m^) {
		mesh_pose_update(m)
	} else {
		m.version += 1
	}
	touch(s)
	return true
}

// Finish a stroke as one undo step holding only the changed points' skins.
weight_stroke_end :: proc(s: ^Scene, h: ^History, stroke: ^Weight_Stroke) -> bool {
	if stroke == nil do return false
	if len(stroke.points) == 0 {
		if s != nil && stroke.mesh != 0 && stroke.created {
			if m := find_mesh(s, stroke.mesh); m != nil && len(m.skin) > 0 {
				clear(&m.skin)
				m.version += 1
				touch(s)
			}
		}
		weight_stroke_free(stroke)
		return false
	}
	if s == nil || h == nil {
		weight_stroke_free(stroke)
		return false
	}
	m := find_mesh(s, stroke.mesh)
	if m == nil {
		weight_stroke_free(stroke)
		return false
	}
	if len(stroke.before) != len(stroke.points) {
		weight_stroke_free(stroke)
		return false
	}
	for p in stroke.points {
		pi := int(p)
		if pi < 0 || pi >= len(m.positions) {
			weight_stroke_free(stroke)
			return false
		}
	}
	if len(m.skin) != len(m.positions) do weight_skin_ensure_len(m, &stroke.created)
	points := slice.clone(stroke.points[:])
	before := slice.clone(stroke.before[:])
	after := make([]Mesh_Skin, len(points))
	for p, i in points do after[i] = m.skin[int(p)]
	created := stroke.created
	mesh_id := stroke.mesh
	weight_stroke_free(stroke)
	drop_undone(h)
	append(&h.edits, Edit{
		is_weights = true,
		mesh = mesh_id,
		weight_points = points,
		weights_before = before,
		weights_after = after,
		weights_created = created,
	})
	h.at += 1
	history_trim(h, UNDO_MESH_BUDGET)
	touch(s)
	return true
}

// Abandon a stroke: put every touched point's skin back, then free the stroke.
weight_stroke_cancel :: proc(s: ^Scene, stroke: ^Weight_Stroke) {
	if stroke == nil do return
	if s != nil && stroke.mesh != 0 && len(stroke.points) > 0 {
		if m := find_mesh(s, stroke.mesh); m != nil {
			if stroke.created {
				clear(&m.skin)
			} else {
				for p, i in stroke.points {
					pi := int(p)
					if pi < len(m.skin) && i < len(stroke.before) do m.skin[pi] = stroke.before[i]
				}
			}
			if mesh_is_posed(m^) {
				mesh_pose_update(m)
			} else {
				m.version += 1
			}
			touch(s)
		}
	}
	weight_stroke_free(stroke)
}
