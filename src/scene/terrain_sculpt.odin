// SPDX-License-Identifier: GPL-2.0-or-later
// Sculpting terrain samples in place: brushes change the live grid and a stroke keeps only the
// touched sample indices and their before values for one sparse undo step.
package scene

import "core:math"

Terrain_Brush :: enum { Raise, Lower, Smooth, Flatten }

// One sample touched by a stamp. `sample` is z * res[0] + x; `falloff` is clamped to 0..1.
Terrain_Hit :: struct {
	sample:  u32,
	falloff: f32,
}

// Raise/lower height change per screen pixel dragged at full strength and falloff.
TERRAIN_SCULPT_RATE_PER_PX :: f32(0.0032)

// Exponential smooth/flatten approach rate per screen pixel dragged at full strength and falloff.
TERRAIN_SCULPT_LERP_PER_PX :: f32(0.009)

// A stroke's bookkeeping: the node it sculpts and every sample changed since begin, with the
// value each had before the stroke first touched it. Callers only hand it back to the functions.
Terrain_Stroke :: struct {
	node:            Node_ID,
	indices:         [dynamic]u32,
	before:          [dynamic]f32,
	seen:            map[u32]int,
	seen_ready:      bool,
	sculpted_before: bool,
	active:          bool,
}

@(private)
terrain_stroke_free :: proc(stroke: ^Terrain_Stroke) {
	if stroke == nil do return
	delete(stroke.indices)
	delete(stroke.before)
	delete(stroke.seen)
	stroke^ = {}
}

@(private)
terrain_node_hf :: proc(n: ^Node) -> (hf: Heightfield, ok: bool) {
	if n == nil do return hf, false
	shape, is_shape := n.kind.(Shape)
	if !is_shape do return hf, false
	hf, ok = shape.(Heightfield)
	if !ok do return hf, false
	if hf.res[0] <= 0 || hf.res[1] <= 0 do return hf, false
	if len(hf.samples) < hf.res[0] * hf.res[1] do return hf, false
	return hf, true
}

@(private)
terrain_smooth_average :: proc(hf: ^Heightfield, x, z: int) -> f32 {
	w, h := hf.res[0], hf.res[1]
	sum := f32(0)
	count := 0
	for dz in -1 ..= 1 {
		for dx in -1 ..= 1 {
			if dx == 0 && dz == 0 do continue
			nx := clamp(x + dx, 0, w - 1)
			nz := clamp(z + dz, 0, h - 1)
			sum += hf.samples[nz * w + nx]
			count += 1
		}
	}
	return sum / f32(count)
}

// Start a sculpt stroke on a visible terrain node. The scene is not changed until a stamp runs.
terrain_sculpt_begin :: proc(s: ^Scene, node: Node_ID) -> (stroke: Terrain_Stroke, ok: bool) {
	if s == nil do return stroke, false
	n := find_node(s, node)
	if n == nil || n.hidden do return stroke, false
	hf, is_hf := terrain_node_hf(n)
	if !is_hf do return stroke, false
	stroke.node = node
	stroke.sculpted_before = hf.sculpted
	stroke.active = true
	return stroke, true
}

// Apply one brush stamp to the stroke's live terrain. `distance_px` is the pointer distance in
// screen pixels dragged since the last stamp; brush strength scales with it so a stroke's effect
// depends on how far the pointer moved rather than how many stamps were emitted. Each changed
// sample is recorded once with its value before the stroke started; the scene is touched once
// for the stamp.
terrain_sculpt_stamp :: proc(
	s: ^Scene,
	stroke: ^Terrain_Stroke,
	brush: Terrain_Brush,
	hits: []Terrain_Hit,
	strength: f32,
	flatten_height: f32,
	distance_px: f32 = 1,
) -> bool {
	if s == nil || stroke == nil || !stroke.active do return false
	n := find_node(s, stroke.node)
	if n == nil || n.hidden do return false
	hf, is_hf := terrain_node_hf(n)
	if !is_hf do return false

	distance := distance_px
	if math.is_nan(distance) || math.is_inf(distance, 0) || distance <= 0 do return false

	w := hf.res[0]
	count := w * hf.res[1]
	strength_clamped := strength
	if math.is_nan(strength_clamped) do strength_clamped = 0
	strength_clamped = clamp(strength_clamped, 0, 1)
	if !(strength_clamped > 0) do return false
	flatten_target := clamp(flatten_height, 0, 1)

	changed := false
	min_x, min_z := 0, 0
	max_x, max_z := 0, 0
	for hit in hits {
		idx := int(hit.sample)
		if idx < 0 || idx >= count do continue
		falloff := hit.falloff
		if math.is_nan(falloff) do continue
		falloff = clamp(falloff, 0, 1)
		amount := strength_clamped * falloff
		if !(amount > 0) || math.is_nan(amount) do continue
		base := amount * distance
		x := idx % w
		z := idx / w
		old := hf.samples[idx]
		new := old
		switch brush {
		case .Raise:
			new = clamp(old + base * TERRAIN_SCULPT_RATE_PER_PX, 0, 1)
		case .Lower:
			new = clamp(old - base * TERRAIN_SCULPT_RATE_PER_PX, 0, 1)
		case .Smooth:
			avg := terrain_smooth_average(&hf, x, z)
			t := 1 - math.exp(-base * TERRAIN_SCULPT_LERP_PER_PX)
			new = clamp(old + (avg - old) * t, 0, 1)
		case .Flatten:
			if math.is_nan(flatten_target) do continue
			t := 1 - math.exp(-base * TERRAIN_SCULPT_LERP_PER_PX)
			new = clamp(old + (flatten_target - old) * t, 0, 1)
		}
		if new == old do continue
		if !stroke.seen_ready {
			stroke.seen = make(map[u32]int)
			stroke.seen_ready = true
		}
		if _, seen := stroke.seen[hit.sample]; !seen {
			stroke.seen[hit.sample] = len(stroke.indices)
			append(&stroke.indices, hit.sample)
			append(&stroke.before, old)
		}
		hf.samples[idx] = new
		if !changed {
			min_x, max_x = x, x
			min_z, max_z = z, z
			changed = true
		} else {
			min_x = min(min_x, x)
			max_x = max(max_x, x)
			min_z = min(min_z, z)
			max_z = max(max_z, z)
		}
	}
	if !changed do return false
	terrain_mark_dirty(&hf, min_x, min_z, max_x, max_z)
	hf.sculpted = true
	hf.version += 1
	n.kind = Shape(hf)
	touch(s)
	return true
}

// Finish a stroke as one sparse undo step holding only the samples whose final value differs
// from their value before the stroke. An empty or unchanged stroke adds no step and returns false.
terrain_sculpt_end :: proc(s: ^Scene, h: ^History, stroke: ^Terrain_Stroke) -> bool {
	if stroke == nil || !stroke.active do return false
	if s == nil || h == nil || stroke.node == 0 {
		terrain_stroke_free(stroke)
		return false
	}
	n := find_node(s, stroke.node)
	hf, is_hf := terrain_node_hf(n)
	if !is_hf {
		terrain_stroke_free(stroke)
		return false
	}
	count := 0
	for idx, i in stroke.indices {
		si := int(idx)
		if si < 0 || si >= len(hf.samples) do continue
		if stroke.before[i] != hf.samples[si] do count += 1
	}
	if count == 0 {
		// Stamps that cancelled each other out leave the original values: restore the flag too.
		if hf.sculpted != stroke.sculpted_before {
			hf.sculpted = stroke.sculpted_before
			n.kind = Shape(hf)
		}
		terrain_stroke_free(stroke)
		return false
	}
	indices := make([]u32, count)
	before := make([]f32, count)
	after := make([]f32, count)
	i := 0
	for idx, k in stroke.indices {
		si := int(idx)
		if si < 0 || si >= len(hf.samples) do continue
		if stroke.before[k] == hf.samples[si] do continue
		indices[i] = idx
		before[i] = stroke.before[k]
		after[i] = hf.samples[si]
		i += 1
	}
	node_id := stroke.node
	sculpted_before := stroke.sculpted_before
	sculpted_after := hf.sculpted
	terrain_stroke_free(stroke)
	drop_undone(h)
	append(&h.edits, Edit{
		is_terrain = true,
		terrain_node = node_id,
		terrain_indices = indices,
		terrain_before = before,
		terrain_after = after,
		terrain_sculpted_before = sculpted_before,
		terrain_sculpted_after = sculpted_after,
	})
	h.at += 1
	history_trim(h, UNDO_MESH_BUDGET)
	touch(s)
	return true
}

// Abandon a stroke: put every recorded sample back, restore the sculpted flag, mark the
// touched rectangle dirty, bump the version and touch the scene. Adds no history.
terrain_sculpt_cancel :: proc(s: ^Scene, stroke: ^Terrain_Stroke) {
	if stroke == nil do return
	if !stroke.active do return
	if s != nil && stroke.node != 0 && len(stroke.indices) > 0 {
		n := find_node(s, stroke.node)
		hf, is_hf := terrain_node_hf(n)
		if is_hf {
			w := hf.res[0]
			restored := false
			min_x, min_z := 0, 0
			max_x, max_z := 0, 0
			for idx, i in stroke.indices {
				si := int(idx)
				if si < 0 || si >= len(hf.samples) do continue
				if i >= len(stroke.before) do continue
				hf.samples[si] = stroke.before[i]
				x := si % w
				z := si / w
				if !restored {
					min_x, max_x = x, x
					min_z, max_z = z, z
					restored = true
				} else {
					min_x = min(min_x, x)
					max_x = max(max_x, x)
					min_z = min(min_z, z)
					max_z = max(max_z, z)
				}
			}
			if restored {
				terrain_mark_dirty(&hf, min_x, min_z, max_x, max_z)
				hf.sculpted = stroke.sculpted_before
				hf.version += 1
				n.kind = Shape(hf)
				touch(s)
			}
		}
	}
	terrain_stroke_free(stroke)
}
