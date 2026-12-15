// SPDX-License-Identifier: GPL-2.0-or-later
// Terrain settings that are not brush strokes: size, generator, detail resolution, flat and hills.
// Each changes the live heightfield and records one undo step.
package scene

import "core:math"
import "core:slice"
import "src:terrain"

@(private)
terrain_f32_finite :: proc(v: f32) -> bool {
	return !math.is_nan(v) && !math.is_inf(v, 0)
}

@(private)
terrain_size_valid :: proc(size: Vec3) -> bool {
	if !terrain_f32_finite(size.x) || !terrain_f32_finite(size.y) || !terrain_f32_finite(size.z) do return false
	return size.x > 0 && size.y > 0 && size.z > 0
}

@(private)
terrain_shape_target :: proc(s: ^Scene, node: Node_ID) -> (n: ^Node, hf: Heightfield, ok: bool) {
	if s == nil do return
	n = find_node(s, node)
	if n == nil || n.hidden do return
	valid_hf, is_hf := terrain_node_hf(n)
	if !is_hf do return
	hf = valid_hf
	ok = true
	return
}

@(private)
terrain_shape_snapshot :: proc(hf: ^Heightfield, with_samples: bool) -> Terrain_State {
	st := Terrain_State{
		res = hf.res,
		size = hf.size,
		seed = hf.seed,
		roughness = hf.roughness,
		sculpted = hf.sculpted,
	}
	if with_samples do st.samples = slice.clone(hf.samples)
	return st
}

@(private)
terrain_mark_full_dirty :: proc(hf: ^Heightfield) {
	if hf == nil || hf.res[0] <= 0 || hf.res[1] <= 0 do return
	hf.dirty = true
	hf.dirty_min = {0, 0}
	hf.dirty_max = {hf.res[0] - 1, hf.res[1] - 1}
}

@(private)
terrain_shape_record :: proc(
	s: ^Scene,
	h: ^History,
	node: Node_ID,
	before: Terrain_State,
	after: Terrain_State,
	dragging: bool,
) {
	drop_undone(h)
	merged := false
	if dragging && h.at > 0 {
		last := &h.edits[h.at - 1]
		// A drag folds into the previous settings step for the same terrain. Steps that carry
		// sample grids are never merged here, so replacing `after` cannot lose their heights.
		if last.is_terrain_shape && last.terrain_shape_node == node &&
		   last.terrain_shape_before.samples == nil && last.terrain_shape_after.samples == nil {
			delete(last.terrain_shape_after.samples)
			last.terrain_shape_after = after
			merged = true
		}
	}
	if merged {
		delete(before.samples)
	} else {
		append(&h.edits, Edit{
			is_terrain_shape = true,
			terrain_shape_node = node,
			terrain_shape_before = before,
			terrain_shape_after = after,
		})
		h.at += 1
	}
	history_trim(h, UNDO_MESH_BUDGET)
	touch(s)
}

// Change a terrain's width/depth/height. Heights and the rest of the settings stay as they are.
terrain_set_size :: proc(s: ^Scene, h: ^History, node: Node_ID, size: Vec3, dragging := false) -> bool {
	if s == nil || h == nil do return false
	if !terrain_size_valid(size) do return false
	n, hf, ok := terrain_shape_target(s, node)
	if !ok do return false
	if hf.size == size do return false
	before := terrain_shape_snapshot(&hf, false)
	hf.size = size
	hf.version += 1
	after := terrain_shape_snapshot(&hf, false)
	n.kind = Shape(hf)
	terrain_shape_record(s, h, node, before, after, dragging)
	return true
}

// Change the seed and roughness that the generator would use. Current heights are kept, but they
// no longer match the generator, so the terrain is marked sculpted. Roughness is clamped to 0..1.
terrain_set_generator :: proc(
	s: ^Scene,
	h: ^History,
	node: Node_ID,
	seed: u64,
	roughness: f32,
	dragging := false,
) -> bool {
	if s == nil || h == nil do return false
	if !terrain_f32_finite(roughness) do return false
	rough := clamp(roughness, 0, 1)
	n, hf, ok := terrain_shape_target(s, node)
	if !ok do return false
	if seed == hf.seed && rough == hf.roughness do return false
	before := terrain_shape_snapshot(&hf, false)
	hf.seed = seed
	hf.roughness = rough
	hf.sculpted = true
	hf.version += 1
	after := terrain_shape_snapshot(&hf, false)
	n.kind = Shape(hf)
	terrain_shape_record(s, h, node, before, after, dragging)
	return true
}

@(private)
terrain_resample :: proc(src: []f32, old_w, old_h, res: int) -> []f32 {
	out := make([]f32, res * res)
	if old_w <= 0 || old_h <= 0 do return out
	for j in 0 ..< res {
		v := f64(j) / f64(res - 1)
		fz := v * f64(old_h - 1)
		z0 := int(math.floor(fz))
		if z0 < 0 do z0 = 0
		if z0 > old_h - 1 do z0 = old_h - 1
		z1 := min(z0 + 1, old_h - 1)
		tz := f32(fz - f64(z0))
		for i in 0 ..< res {
			u := f64(i) / f64(res - 1)
			fx := u * f64(old_w - 1)
			x0 := int(math.floor(fx))
			if x0 < 0 do x0 = 0
			if x0 > old_w - 1 do x0 = old_w - 1
			x1 := min(x0 + 1, old_w - 1)
			tx := f32(fx - f64(x0))
			h00 := src[z0 * old_w + x0]
			h10 := src[z0 * old_w + x1]
			h01 := src[z1 * old_w + x0]
			h11 := src[z1 * old_w + x1]
			top := h00 + (h10 - h00) * tx
			bottom := h01 + (h11 - h01) * tx
			out[j * res + i] = top + (bottom - top) * tz
		}
	}
	return out
}

// Resample the existing heights to res x res by bilinear interpolation on normalized coordinates.
terrain_set_detail :: proc(s: ^Scene, h: ^History, node: Node_ID, res: int) -> bool {
	if s == nil || h == nil do return false
	if res < 2 || res > 1025 do return false
	n, hf, ok := terrain_shape_target(s, node)
	if !ok do return false
	if res == hf.res[0] && res == hf.res[1] do return false
	before := terrain_shape_snapshot(&hf, true)
	new_samples := terrain_resample(hf.samples, hf.res[0], hf.res[1], res)
	after := Terrain_State{
		res = {res, res},
		size = hf.size,
		seed = hf.seed,
		roughness = hf.roughness,
		sculpted = true,
		samples = slice.clone(new_samples),
	}
	retire_samples(s, hf.samples)
	hf.samples = new_samples
	hf.res = {res, res}
	hf.sculpted = true
	hf.version += 1
	terrain_mark_full_dirty(&hf)
	n.kind = Shape(hf)
	terrain_shape_record(s, h, node, before, after, false)
	return true
}

// Replace the heights with a flat zero grid at the same resolution.
terrain_start_flat :: proc(s: ^Scene, h: ^History, node: Node_ID) -> bool {
	if s == nil || h == nil do return false
	n, hf, ok := terrain_shape_target(s, node)
	if !ok do return false
	count := hf.res[0] * hf.res[1]
	all_zero := len(hf.samples) >= count
	if all_zero {
		for i in 0 ..< count {
			if hf.samples[i] != 0 {
				all_zero = false
				break
			}
		}
	}
	if all_zero && hf.sculpted do return false
	before := terrain_shape_snapshot(&hf, true)
	new_samples := make([]f32, count)
	after := Terrain_State{
		res = hf.res,
		size = hf.size,
		seed = hf.seed,
		roughness = hf.roughness,
		sculpted = true,
		samples = slice.clone(new_samples),
	}
	retire_samples(s, hf.samples)
	hf.samples = new_samples
	hf.sculpted = true
	hf.version += 1
	terrain_mark_full_dirty(&hf)
	n.kind = Shape(hf)
	terrain_shape_record(s, h, node, before, after, false)
	return true
}

// Rebuild the heights from the current res, seed and roughness; the result is untouched.
terrain_start_hills :: proc(s: ^Scene, h: ^History, node: Node_ID) -> bool {
	if s == nil || h == nil do return false
	n, hf, ok := terrain_shape_target(s, node)
	if !ok do return false
	generated := terrain.generate(hf.res[0], hf.seed, hf.roughness)
	same := len(hf.samples) == len(generated)
	if same {
		for v, i in generated {
			if hf.samples[i] != v {
				same = false
				break
			}
		}
	}
	if same && !hf.sculpted {
		delete(generated)
		return false
	}
	before := terrain_shape_snapshot(&hf, true)
	after := Terrain_State{
		res = hf.res,
		size = hf.size,
		seed = hf.seed,
		roughness = hf.roughness,
		sculpted = false,
		samples = slice.clone(generated),
	}
	retire_samples(s, hf.samples)
	hf.samples = generated
	hf.sculpted = false
	hf.version += 1
	terrain_mark_full_dirty(&hf)
	n.kind = Shape(hf)
	terrain_shape_record(s, h, node, before, after, false)
	return true
}
