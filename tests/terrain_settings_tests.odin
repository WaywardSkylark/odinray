// SPDX-License-Identifier: GPL-2.0-or-later
// Terrain settings: size, generator, detail resampling, flat/hills, undo/redo, merging and files.
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:scene"
import "src:scenefile"
import "src:terrain"

@(private)
tset_setup_valid_scene :: proc(s: ^scene.Scene) {
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = 0.785398}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.8}, horizon = {0.8, 0.87, 0.95}}
}

@(private)
tset_fixture :: proc(res: int = 9, seed: int = 7, roughness: f32 = 0.5) -> (s: scene.Scene, id: scene.Node_ID) {
	tset_setup_valid_scene(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	hf := scene.Heightfield{res = {res, res}, size = {8, 2, 8}, seed = u64(seed), roughness = roughness}
	hf.samples = terrain.generate(res, hf.seed, hf.roughness)
	id = scene.add_node(&s, "Hills", scene.Shape(hf), {}, mat)
	return
}

@(private)
tset_hf :: proc(s: ^scene.Scene, id: scene.Node_ID) -> scene.Heightfield {
	n := scene.find_node(s, id)
	if n == nil do return {}
	hf, ok := scene.as_heightfield(n^)
	if !ok do return {}
	return hf
}

@(private)
tset_copy_samples :: proc(hf: scene.Heightfield) -> []f32 {
	out := make([]f32, len(hf.samples))
	copy(out, hf.samples)
	return out
}

@(private)
tset_samples_exact :: proc(a, b: []f32) -> bool {
	if len(a) != len(b) do return false
	for v, i in a do if v != b[i] do return false
	return true
}

@(test)
terrain_settings_size_change_preserves_samples_and_undo_redo :: proc(t: ^testing.T) {
	s, id := tset_fixture(7, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf0 := tset_hf(&s, id)
	before := tset_copy_samples(hf0)
	defer delete(before)
	size0 := hf0.size
	version0, edit0 := hf0.version, s.edit_count

	new_size := scene.Vec3{12.5, 4.25, 6.75}
	testing.expect(t, scene.terrain_set_size(&s, &h, id, new_size), "size change succeeds")
	cur := tset_hf(&s, id)
	testing.expect(t, cur.size == new_size, "size is updated")
	testing.expect(t, tset_samples_exact(cur.samples, before), "size change keeps every sample")
	testing.expect(t, cur.res == hf0.res && cur.seed == hf0.seed && cur.roughness == hf0.roughness && cur.sculpted == hf0.sculpted, "size change keeps res/seed/roughness/sculpted")
	testing.expect(t, cur.version == version0 + 1 && s.edit_count == edit0 + 1, "size change bumps version and touches once")
	testing.expect(t, !cur.dirty, "size change does not mark the samples dirty")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "size change is one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_terrain_shape && !e.is_terrain && e.terrain_shape_node == id, "size step is a terrain shape edit for the node")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) == nil && raw_data(e.terrain_shape_after.samples) == nil, "size step carries no sample grids")
	testing.expect(t, e.terrain_shape_before.size == size0 && e.terrain_shape_after.size == new_size, "step records before/after size")

	version_noop, edit_noop := cur.version, s.edit_count
	testing.expect(t, !scene.terrain_set_size(&s, &h, id, new_size), "same size returns false")
	testing.expect(t, h.at == 1 && tset_hf(&s, id).version == version_noop && s.edit_count == edit_noop, "no-op size changes nothing")

	version_undo, edit_undo := tset_hf(&s, id).version, s.edit_count
	testing.expect(t, scene.undo(&s, &h), "undo size")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.size == size0 && tset_samples_exact(cur.samples, before), "undo restores size and keeps samples")
	testing.expect(t, cur.version == version_undo + 1 && s.edit_count == edit_undo + 1, "undo bumps version and touches")
	testing.expect(t, h.at == 0, "undo moves back one step")
	testing.expect(t, scene.redo(&s, &h), "redo size")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.size == new_size && tset_samples_exact(cur.samples, before), "redo restores new size and keeps samples")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "redo stays one step")

	// An existing partial dirty box is not cleared or changed by a size edit.
	hf := tset_hf(&s, id)
	scene.terrain_mark_dirty(&hf, 2, 2, 3, 3)
	scene.find_node(&s, id).kind = scene.Shape(hf)
	testing.expect(t, scene.terrain_set_size(&s, &h, id, {9, 2, 8}), "second size change succeeds")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{2, 2} && cur.dirty_max == [2]int{3, 3}, "size change preserves the existing dirty box")
}

@(test)
terrain_settings_detail_resample_preserves_corners_and_grid_bumps_and_undo_redo :: proc(t: ^testing.T) {
	s, id := tset_fixture(65, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tset_hf(&s, id)
	hf.samples[0] = 0.125
	hf.samples[64] = 0.25
	hf.samples[64 * 65] = 0.375
	hf.samples[64 * 65 + 64] = 0.5
	hf.samples[32 * 65 + 32] = 0.875
	hf.samples[48 * 65 + 16] = 0.625
	scene.find_node(&s, id).kind = scene.Shape(hf)
	before65 := tset_copy_samples(hf)
	defer delete(before65)
	old_size, old_seed, old_rough := hf.size, hf.seed, hf.roughness
	version0, edit0 := hf.version, s.edit_count

	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 129), "65 -> 129 succeeds")
	cur := tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{129, 129} && len(cur.samples) == 129 * 129, "resampled grid is 129x129")
	testing.expect(t, cur.size == old_size && cur.seed == old_seed && cur.roughness == old_rough, "detail keeps size/seed/roughness")
	testing.expect(t, cur.sculpted, "resampled terrain is marked sculpted")
	testing.expect(t, cur.version == version0 + 1 && s.edit_count == edit0 + 1, "detail bumps version and touches once")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{0, 0} && cur.dirty_max == [2]int{128, 128}, "detail marks the full new grid dirty")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "detail change is one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_terrain_shape && !e.is_terrain && e.terrain_shape_node == id, "detail step is a terrain shape edit")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) != nil && raw_data(e.terrain_shape_after.samples) != nil, "detail step holds both grids")
	testing.expect(t, e.terrain_shape_before.res == [2]int{65, 65} && e.terrain_shape_after.res == [2]int{129, 129}, "detail step records before/after res")
	testing.expect(t, cur.samples[0] == 0.125 && cur.samples[128] == 0.25 && cur.samples[128 * 129] == 0.375 && cur.samples[128 * 129 + 128] == 0.5, "corners stay exact")
	testing.expect(t, cur.samples[64 * 129 + 64] == 0.875, "center bump stays exact")
	testing.expect(t, cur.samples[96 * 129 + 32] == 0.625, "even-index bump stays exact")
	aligned := true
	for z in 0 ..< 65 {
		for x in 0 ..< 65 {
			if cur.samples[(2 * z) * 129 + 2 * x] != before65[z * 65 + x] do aligned = false
		}
	}
	testing.expect(t, aligned, "every old sample lands exactly on the new even grid")
	saved129 := tset_copy_samples(cur)
	defer delete(saved129)

	version_undo, edit_undo := cur.version, s.edit_count
	testing.expect(t, scene.undo(&s, &h), "undo 65 -> 129")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{65, 65} && tset_samples_exact(cur.samples, before65), "undo restores the old grid and samples")
	testing.expect(t, !cur.sculpted, "undo restores the sculpted flag")
	testing.expect(t, cur.version == version_undo + 1 && s.edit_count == edit_undo + 1, "undo bumps version and touches")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{0, 0} && cur.dirty_max == [2]int{64, 64}, "undo marks the restored full grid dirty")
	testing.expect(t, scene.redo(&s, &h), "redo 65 -> 129")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{129, 129} && tset_samples_exact(cur.samples, saved129), "redo restores the resampled grid")
	testing.expect(t, cur.sculpted, "redo restores the sculpted flag")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{0, 0} && cur.dirty_max == [2]int{128, 128}, "redo marks the full grid dirty")

	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 257), "129 -> 257 succeeds")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{257, 257} && len(cur.samples) == 257 * 257, "resampled grid is 257x257")
	testing.expect(t, cur.samples[128 * 257 + 128] == 0.875, "center bump stays exact after 129 -> 257")
	testing.expect(t, cur.samples[0] == 0.125 && cur.samples[256] == 0.25 && cur.samples[256 * 257] == 0.375 && cur.samples[256 * 257 + 256] == 0.5, "corners stay exact after 129 -> 257")
	aligned = true
	for z in 0 ..< 129 {
		for x in 0 ..< 129 {
			if cur.samples[(2 * z) * 257 + 2 * x] != saved129[z * 129 + x] do aligned = false
		}
	}
	testing.expect(t, aligned, "every 129 sample lands exactly on the 257 even grid")
	saved257 := tset_copy_samples(cur)
	defer delete(saved257)

	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 129), "257 -> 129 succeeds")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{129, 129} && tset_samples_exact(cur.samples, saved129), "129 -> 257 -> 129 roundtrip is exact")
	testing.expect(t, cur.samples[64 * 129 + 64] == 0.875, "center bump stays exact after roundtrip")
	testing.expect(t, h.at == 3 && len(h.edits) == 3, "each detail resolution change is its own undo step")
	testing.expect(t, scene.undo(&s, &h), "undo 257 -> 129")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{257, 257} && tset_samples_exact(cur.samples, saved257), "undo restores the 257 grid")
	testing.expect(t, scene.redo(&s, &h), "redo 257 -> 129")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.res == [2]int{129, 129} && tset_samples_exact(cur.samples, saved129), "redo restores the 129 grid")
}

@(test)
terrain_settings_flat_zeros_sculpted_and_undo_redo :: proc(t: ^testing.T) {
	s, id := tset_fixture(9, 11, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf0 := tset_hf(&s, id)
	original := tset_copy_samples(hf0)
	defer delete(original)
	nonzero := false
	for v in original do if v != 0 do nonzero = true
	testing.expect(t, nonzero, "fixture starts with non-zero heights")
	old_res, old_size, old_seed, old_rough := hf0.res, hf0.size, hf0.seed, hf0.roughness
	version0, edit0 := hf0.version, s.edit_count

	testing.expect(t, scene.terrain_start_flat(&s, &h, id), "flat succeeds")
	cur := tset_hf(&s, id)
	all_zero := true
	for v in cur.samples do if v != 0 do all_zero = false
	testing.expect(t, all_zero, "flat zeros every sample")
	testing.expect(t, cur.res == old_res && len(cur.samples) == 9 * 9, "flat keeps the same resolution")
	testing.expect(t, cur.size == old_size && cur.seed == old_seed && cur.roughness == old_rough, "flat keeps size/seed/roughness")
	testing.expect(t, cur.sculpted, "flat marks sculpted true")
	testing.expect(t, cur.version == version0 + 1 && s.edit_count == edit0 + 1, "flat bumps version and touches once")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{0, 0} && cur.dirty_max == [2]int{8, 8}, "flat marks the full grid dirty")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "flat is one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_terrain_shape && e.terrain_shape_node == id, "flat step is a terrain shape edit")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) != nil && raw_data(e.terrain_shape_after.samples) != nil, "flat step holds both grids")

	version_noop, edit_noop := cur.version, s.edit_count
	testing.expect(t, !scene.terrain_start_flat(&s, &h, id), "already flat and sculpted returns false")
	testing.expect(t, h.at == 1 && tset_hf(&s, id).version == version_noop && s.edit_count == edit_noop, "no-op flat changes nothing")

	testing.expect(t, scene.undo(&s, &h), "undo flat")
	cur = tset_hf(&s, id)
	testing.expect(t, tset_samples_exact(cur.samples, original), "undo restores the original heights")
	testing.expect(t, !cur.sculpted, "undo restores sculpted false")
	testing.expect(t, cur.version == version_noop + 1 && s.edit_count == edit_noop + 1, "undo bumps version and touches")
	testing.expect(t, h.at == 0, "undo moves back one step")
	testing.expect(t, scene.redo(&s, &h), "redo flat")
	cur = tset_hf(&s, id)
	all_zero = true
	for v in cur.samples do if v != 0 do all_zero = false
	testing.expect(t, all_zero && cur.sculpted, "redo restores flat zero heights and sculpted true")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "redo stays one step")
}

@(test)
terrain_settings_hills_matches_generator_sculpted_false_and_undo_redo :: proc(t: ^testing.T) {
	s, id := tset_fixture(9, 11, 0.55)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect(t, scene.terrain_start_flat(&s, &h, id), "flat before hills")
	hf_flat := tset_hf(&s, id)
	old_res, old_size, old_seed, old_rough := hf_flat.res, hf_flat.size, hf_flat.seed, hf_flat.roughness
	version_before, edit_before := hf_flat.version, s.edit_count

	testing.expect(t, scene.terrain_start_hills(&s, &h, id), "hills regenerates")
	cur := tset_hf(&s, id)
	generated := terrain.generate(9, 11, 0.55)
	defer delete(generated)
	testing.expect(t, tset_samples_exact(cur.samples, generated), "hills matches terrain.generate(res, seed, roughness)")
	testing.expect(t, !cur.sculpted, "hills is unsculpted")
	testing.expect(t, cur.res == old_res && cur.size == old_size && cur.seed == old_seed && cur.roughness == old_rough, "hills keeps res/size/seed/roughness")
	testing.expect(t, cur.version == version_before + 1 && s.edit_count == edit_before + 1, "hills bumps version and touches once")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{0, 0} && cur.dirty_max == [2]int{8, 8}, "hills marks the full grid dirty")
	testing.expect(t, h.at == 2 && len(h.edits) == 2, "hills is one undo step")
	e := h.edits[1]
	testing.expect(t, e.is_terrain_shape && e.terrain_shape_node == id, "hills step is a terrain shape edit")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) != nil && raw_data(e.terrain_shape_after.samples) != nil, "hills step holds both grids")

	version_noop, edit_noop := cur.version, s.edit_count
	testing.expect(t, !scene.terrain_start_hills(&s, &h, id), "already generated and unsculpted returns false")
	testing.expect(t, h.at == 2 && tset_hf(&s, id).version == version_noop && s.edit_count == edit_noop, "no-op hills changes nothing")

	testing.expect(t, scene.undo(&s, &h), "undo hills")
	cur = tset_hf(&s, id)
	all_zero := true
	for v in cur.samples do if v != 0 do all_zero = false
	testing.expect(t, all_zero && cur.sculpted, "undo restores the flat zero sculpted state")
	testing.expect(t, h.at == 1, "undo moves back one step")
	testing.expect(t, scene.redo(&s, &h), "redo hills")
	cur = tset_hf(&s, id)
	testing.expect(t, tset_samples_exact(cur.samples, generated) && !cur.sculpted, "redo restores generated unsculpted heights")
	testing.expect(t, h.at == 2, "redo moves forward one step")

	// Identical samples but sculpted true still needs a step to clear the flag.
	hf := tset_hf(&s, id)
	hf.sculpted = true
	scene.find_node(&s, id).kind = scene.Shape(hf)
	testing.expect(t, scene.terrain_start_hills(&s, &h, id), "hills on identical but sculpted samples records clearing sculpted")
	cur = tset_hf(&s, id)
	testing.expect(t, !cur.sculpted && tset_samples_exact(cur.samples, generated), "identical hills clears sculpted and keeps generated heights")
}

@(test)
terrain_settings_generator_keeps_heights_marks_sculpted_and_undo_redo :: proc(t: ^testing.T) {
	s, id := tset_fixture(9, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf0 := tset_hf(&s, id)
	original := tset_copy_samples(hf0)
	defer delete(original)
	old_res, old_size := hf0.res, hf0.size
	version0, edit0 := hf0.version, s.edit_count

	testing.expect(t, scene.terrain_set_generator(&s, &h, id, 42, 0.9), "generator change succeeds")
	cur := tset_hf(&s, id)
	testing.expect(t, cur.seed == 42 && cur.roughness == 0.9, "seed and roughness are updated")
	testing.expect(t, tset_samples_exact(cur.samples, original), "generator change keeps heights")
	testing.expect(t, cur.sculpted, "generator change marks sculpted true")
	testing.expect(t, cur.res == old_res && cur.size == old_size, "generator change keeps res and size")
	testing.expect(t, cur.version == version0 + 1 && s.edit_count == edit0 + 1, "generator bumps version and touches once")
	testing.expect(t, !cur.dirty, "generator change does not mark samples dirty")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "generator change is one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_terrain_shape && !e.is_terrain && e.terrain_shape_node == id, "generator step is a terrain shape edit")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) == nil && raw_data(e.terrain_shape_after.samples) == nil, "generator step carries no sample grids")
	testing.expect(t, e.terrain_shape_before.seed == 7 && e.terrain_shape_after.seed == 42 && e.terrain_shape_before.roughness == 0.5 && e.terrain_shape_after.roughness == 0.9 && !e.terrain_shape_before.sculpted && e.terrain_shape_after.sculpted, "generator step records settings before/after")

	version_noop, edit_noop := cur.version, s.edit_count
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 42, 0.9), "same seed and roughness returns false")
	testing.expect(t, h.at == 1 && tset_hf(&s, id).version == version_noop && s.edit_count == edit_noop, "no-op generator changes nothing")

	testing.expect(t, scene.undo(&s, &h), "undo generator")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.seed == 7 && cur.roughness == 0.5 && !cur.sculpted, "undo restores generator settings and sculpted flag")
	testing.expect(t, tset_samples_exact(cur.samples, original), "undo keeps heights")
	testing.expect(t, cur.version == version_noop + 1 && s.edit_count == edit_noop + 1, "undo bumps version and touches")
	testing.expect(t, h.at == 0, "undo moves back one step")
	testing.expect(t, scene.redo(&s, &h), "redo generator")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.seed == 42 && cur.roughness == 0.9 && cur.sculpted && tset_samples_exact(cur.samples, original), "redo restores generator state and keeps heights")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "redo stays one step")

	hf := tset_hf(&s, id)
	scene.terrain_mark_dirty(&hf, 1, 1, 2, 2)
	scene.find_node(&s, id).kind = scene.Shape(hf)
	testing.expect(t, scene.terrain_set_generator(&s, &h, id, 43, 0.9), "another generator change")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{1, 1} && cur.dirty_max == [2]int{2, 2}, "generator change preserves the existing dirty box")
}

@(test)
terrain_settings_generator_clamps_roughness_and_rejects_non_finite :: proc(t: ^testing.T) {
	s, id := tset_fixture(7, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	version0, edit0 := tset_hf(&s, id).version, s.edit_count
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 7, math.nan_f32()), "NaN roughness is refused")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 7, math.inf_f32(1)), "positive infinity roughness is refused")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 7, math.inf_f32(-1)), "negative infinity roughness is refused")
	testing.expect(t, h.at == 0 && tset_hf(&s, id).version == version0 && s.edit_count == edit0, "non-finite roughness changes nothing")

	testing.expect(t, scene.terrain_set_generator(&s, &h, id, 7, -2), "negative roughness clamps to 0")
	cur := tset_hf(&s, id)
	testing.expect(t, cur.roughness == 0 && cur.seed == 7 && cur.sculpted, "roughness clamped low to 0")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 7, -5), "already clamped low is unchanged")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "clamped low no-op adds no step")

	testing.expect(t, scene.terrain_set_generator(&s, &h, id, 7, 3), "high roughness clamps to 1")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.roughness == 1, "roughness clamped high to 1")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 7, 9), "already clamped high is unchanged")
	testing.expect(t, h.at == 2 && len(h.edits) == 2, "two clamped changes are recorded")
}

@(test)
terrain_settings_dragging_merge_and_node_drag_exclusion :: proc(t: ^testing.T) {
	s, id := tset_fixture(7, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf0 := tset_hf(&s, id)
	original := tset_copy_samples(hf0)
	defer delete(original)
	size0 := hf0.size
	version0, edit0 := hf0.version, s.edit_count

	testing.expect(t, scene.terrain_set_size(&s, &h, id, {9, 2, 8}, dragging = true), "first size drag move")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "first size drag move records a step")
	testing.expect(t, scene.terrain_set_size(&s, &h, id, {10, 3, 7}, dragging = true), "second size drag move")
	cur := tset_hf(&s, id)
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "dragging merges size changes into one step")
	testing.expect(t, cur.size == scene.Vec3{10, 3, 7}, "size reaches the final drag value")
	testing.expect(t, cur.version == version0 + 2 && s.edit_count == edit0 + 2, "each size drag move bumps version and touches")
	testing.expect(t, tset_samples_exact(cur.samples, original), "size drag keeps samples")
	e := h.edits[0]
	testing.expect(t, e.is_terrain_shape && e.terrain_shape_before.size == size0 && e.terrain_shape_after.size == scene.Vec3{10, 3, 7}, "merged size step keeps first before and last after")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) == nil && raw_data(e.terrain_shape_after.samples) == nil, "merged size step carries no grids")

	// A node drag must not fold into a terrain settings step.
	v := scene.node_values(scene.find_node(&s, id))
	v.xform.position.x += 1
	testing.expect(t, scene.set_node(&s, &h, id, v, dragging = true), "node drag after a size step")
	testing.expect(t, h.at == 2 && len(h.edits) == 2, "node drag adds its own step")
	testing.expect(t, h.edits[0].is_terrain_shape && !h.edits[1].is_terrain_shape && h.edits[1].node == id, "node drag does not merge into the terrain shape step")

	g_version, g_edit := tset_hf(&s, id).version, s.edit_count
	testing.expect(t, scene.terrain_set_generator(&s, &h, id, 10, 0.3, dragging = true), "first generator drag move")
	testing.expect(t, scene.terrain_set_generator(&s, &h, id, 11, 0.7, dragging = true), "second generator drag move")
	cur = tset_hf(&s, id)
	testing.expect(t, h.at == 3 && len(h.edits) == 3, "dragging merges generator changes into one step")
	e = h.edits[2]
	testing.expect(t, e.is_terrain_shape && e.terrain_shape_node == id, "merged generator step is a terrain shape edit")
	testing.expect(t, e.terrain_shape_before.seed == 7 && e.terrain_shape_before.roughness == 0.5 && e.terrain_shape_after.seed == 11 && e.terrain_shape_after.roughness == 0.7, "merged generator step keeps first before and last after")
	testing.expect(t, raw_data(e.terrain_shape_before.samples) == nil && raw_data(e.terrain_shape_after.samples) == nil, "merged generator step carries no grids")
	testing.expect(t, cur.seed == 11 && cur.roughness == 0.7 && cur.sculpted, "generator reaches the final drag value")
	testing.expect(t, tset_samples_exact(cur.samples, original), "generator drag keeps heights")
	testing.expect(t, cur.version == g_version + 2 && s.edit_count == g_edit + 2, "each generator drag move bumps version and touches")

	testing.expect(t, scene.undo(&s, &h), "undo merged generator")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.seed == 7 && cur.roughness == 0.5 && !cur.sculpted, "undo generator drag restores the starting settings")
	testing.expect(t, tset_samples_exact(cur.samples, original), "undo generator drag keeps heights")
	testing.expect(t, scene.redo(&s, &h), "redo merged generator")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.seed == 11 && cur.roughness == 0.7 && cur.sculpted, "redo generator drag restores the final settings")
	testing.expect(t, h.at == 3, "generator drag is one undo/redo step")
	testing.expect(t, scene.undo(&s, &h), "undo generator again")
	testing.expect(t, scene.undo(&s, &h), "undo node drag")
	testing.expect(t, scene.undo(&s, &h), "undo merged size drag")
	cur = tset_hf(&s, id)
	testing.expect(t, cur.size == size0 && h.at == 0, "undoing the merged size drag restores the original size in one step")
}

@(test)
terrain_settings_history_trim_counts_shape_steps :: proc(t: ^testing.T) {
	s, id := tset_fixture(5, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 7), "first detail step")
	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 9), "second detail step")
	testing.expect(t, h.at == 2 && len(h.edits) == 2, "two whole-grid steps are recorded")
	scene.history_trim(&h, 1)
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "terrain shape sample bytes count toward the trim budget")
	testing.expect(t, h.edits[0].is_terrain_shape && h.edits[0].terrain_shape_after.res == [2]int{9, 9}, "the surviving step is the newest terrain shape step")
}

@(test)
terrain_settings_invalid_args_change_nothing :: proc(t: ^testing.T) {
	s, id := tset_fixture(7, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	sphere := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {}, 0)
	bad := scene.add_node(&s, "Bad", scene.Shape(scene.Heightfield{res = {4, 4}, samples = make([]f32, 3)}), {}, 0)
	hf0 := tset_hf(&s, id)
	original := tset_copy_samples(hf0)
	defer delete(original)
	version0, edit0 := hf0.version, s.edit_count

	bad_sizes := [9]scene.Vec3{
		{},
		{0, 2, 8},
		{8, 0, 8},
		{8, 2, 0},
		{8, 2, -1},
		{math.nan_f32(), 2, 8},
		{8, math.nan_f32(), 8},
		{8, 2, math.inf_f32(1)},
		{math.inf_f32(-1), 2, 8},
	}
	for size in bad_sizes do testing.expect(t, !scene.terrain_set_size(&s, &h, id, size), "invalid size is refused")
	testing.expect(t, !scene.terrain_set_size(&s, &h, id, hf0.size), "unchanged size is refused")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, hf0.seed, hf0.roughness), "unchanged generator is refused")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, hf0.seed, math.nan_f32()), "NaN roughness is refused")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, hf0.seed, math.inf_f32(1)), "infinite roughness is refused")
	for res in ([4]int{1, 0, -3, 2049}) do testing.expect(t, !scene.terrain_set_detail(&s, &h, id, res), "out-of-range detail res is refused")
	testing.expect(t, !scene.terrain_set_detail(&s, &h, id, 7), "unchanged detail res is refused")

	bad_nodes := [3]scene.Node_ID{sphere, bad, scene.Node_ID(999)}
	for nid in bad_nodes {
		testing.expect(t, !scene.terrain_set_size(&s, &h, nid, {1, 1, 1}), "size refuses non-terrain or missing node")
		testing.expect(t, !scene.terrain_set_generator(&s, &h, nid, 1, 0.5), "generator refuses non-terrain or missing node")
		testing.expect(t, !scene.terrain_set_detail(&s, &h, nid, 5), "detail refuses non-terrain or missing node")
		testing.expect(t, !scene.terrain_start_flat(&s, &h, nid), "flat refuses non-terrain or missing node")
		testing.expect(t, !scene.terrain_start_hills(&s, &h, nid), "hills refuses non-terrain or missing node")
	}

	scene.find_node(&s, id).hidden = true
	testing.expect(t, !scene.terrain_set_size(&s, &h, id, {9, 2, 8}), "size refuses hidden terrain")
	testing.expect(t, !scene.terrain_set_generator(&s, &h, id, 9, 0.2), "generator refuses hidden terrain")
	testing.expect(t, !scene.terrain_set_detail(&s, &h, id, 9), "detail refuses hidden terrain")
	testing.expect(t, !scene.terrain_start_flat(&s, &h, id), "flat refuses hidden terrain")
	testing.expect(t, !scene.terrain_start_hills(&s, &h, id), "hills refuses hidden terrain")
	scene.find_node(&s, id).hidden = false

	cur := tset_hf(&s, id)
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "no invalid call records history")
	testing.expect(t, cur.version == version0 && s.edit_count == edit0, "invalid calls do not bump version or touch")
	testing.expect(t, cur.size == hf0.size && cur.seed == hf0.seed && cur.roughness == hf0.roughness && cur.res == hf0.res && cur.sculpted == hf0.sculpted, "invalid calls leave terrain metadata alone")
	testing.expect(t, tset_samples_exact(cur.samples, original), "invalid calls leave samples alone")
}

@(test)
terrain_settings_resampled_save_load_roundtrip :: proc(t: ^testing.T) {
	s, id := tset_fixture(7, 13, 0.45)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 9), "resample before save")
	cur := tset_hf(&s, id)
	saved := tset_copy_samples(cur)
	defer delete(saved)

	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-settings-resample.odinray"}, context.temp_allocator)
	side_path := strings.concatenate({tmp, "/odinray-terrain-settings-resample-terrain1.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_path)
	os.remove(scene_path)
	os.remove(side_path)

	testing.expect(t, scenefile.save(scene_path, &s), "resampled scene saves")
	testing.expect(t, os.exists(side_path), "resampled scene writes a heights sidecar")
	raw, raw_err := os.read_entire_file(side_path, context.allocator)
	if testing.expect(t, raw_err == nil, "sidecar can be read") {
		defer delete(raw)
		testing.expect(t, len(raw) == 9 * 9 * 4, "sidecar has exactly res*res raw f32 heights")
	}
	text_bytes, text_err := os.read_entire_file(scene_path, context.allocator)
	if testing.expect(t, text_err == nil, "scene file can be read") {
		defer delete(text_bytes)
		text := string(text_bytes)
		testing.expect(t, strings.contains(text, "terrain res 9 seed 13 roughness 0.45 size 8 2 8"), "scene writes res and preserved settings")
		testing.expect(t, strings.contains(text, "  heights \"odinray-terrain-settings-resample-terrain1.f32\""), "scene names the relative sidecar")
	}

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, ok && msg == "", "resampled scene loads cleanly: %s", msg)
	if !ok do return
	hf_back, is_hf := scene.as_heightfield(back.nodes[0])
	testing.expect(t, is_hf, "resampled terrain node loads")
	if !is_hf do return
	testing.expect(t, hf_back.res == [2]int{9, 9} && hf_back.size == cur.size && hf_back.seed == cur.seed && hf_back.roughness == cur.roughness, "resampled settings survive save/load")
	testing.expect(t, hf_back.sculpted, "resampled terrain stays sculpted")
	testing.expect(t, tset_samples_exact(hf_back.samples, saved), "resampled heights are preserved through the sidecar")
	testing.expect(t, hf_back.version == 1 && hf_back.dirty && hf_back.dirty_min == [2]int{0, 0} && hf_back.dirty_max == [2]int{8, 8}, "loaded resampled terrain is fresh and fully dirty")
}

@(test)
terrain_settings_flat_save_load_roundtrip :: proc(t: ^testing.T) {
	s, id := tset_fixture(5, 3, 0.6)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect(t, scene.terrain_start_flat(&s, &h, id), "flat before save")
	cur := tset_hf(&s, id)
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-settings-flat.odinray"}, context.temp_allocator)
	side_path := strings.concatenate({tmp, "/odinray-terrain-settings-flat-terrain1.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_path)
	os.remove(scene_path)
	os.remove(side_path)

	testing.expect(t, scenefile.save(scene_path, &s), "flat scene saves")
	testing.expect(t, os.exists(side_path), "flat scene writes a heights sidecar")
	raw, raw_err := os.read_entire_file(side_path, context.allocator)
	if testing.expect(t, raw_err == nil, "flat sidecar can be read") {
		defer delete(raw)
		testing.expect(t, len(raw) == 5 * 5 * 4, "flat sidecar has exactly res*res raw f32 heights")
		all_zero := len(raw) == 5 * 5 * 4
		if all_zero {
			for i in 0 ..< 5 * 5 {
				bits := u32(raw[i * 4]) | (u32(raw[i * 4 + 1]) << 8) | (u32(raw[i * 4 + 2]) << 16) | (u32(raw[i * 4 + 3]) << 24)
				if bits != 0 do all_zero = false
			}
		}
		testing.expect(t, all_zero, "flat sidecar contains zero heights")
	}
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, ok && msg == "", "flat scene loads cleanly: %s", msg)
	if !ok do return
	hf_back, is_hf := scene.as_heightfield(back.nodes[0])
	testing.expect(t, is_hf, "flat terrain node loads")
	if !is_hf do return
	all_zero := true
	for v in hf_back.samples do if v != 0 do all_zero = false
	testing.expect(t, all_zero, "flat heights survive save/load as zeros")
	testing.expect(t, hf_back.res == [2]int{5, 5} && hf_back.size == cur.size && hf_back.seed == cur.seed && hf_back.roughness == cur.roughness, "flat settings survive save/load")
	testing.expect(t, hf_back.sculpted, "flat terrain stays sculpted after load")
}

@(test)
terrain_settings_hills_save_load_uses_seed_without_sidecar :: proc(t: ^testing.T) {
	s, id := tset_fixture(9, 11, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	testing.expect(t, scene.terrain_start_flat(&s, &h, id), "flat before hills")
	testing.expect(t, scene.terrain_start_hills(&s, &h, id), "hills before save")
	cur := tset_hf(&s, id)
	generated := terrain.generate(9, 11, 0.5)
	defer delete(generated)

	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-settings-hills.odinray"}, context.temp_allocator)
	side_path := strings.concatenate({tmp, "/odinray-terrain-settings-hills-terrain1.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_path)
	os.remove(scene_path)
	os.remove(side_path)

	testing.expect(t, scenefile.save(scene_path, &s), "hills scene saves")
	testing.expect(t, !os.exists(side_path), "unsculpted hills terrain writes no sidecar")
	text_bytes, text_err := os.read_entire_file(scene_path, context.allocator)
	if testing.expect(t, text_err == nil, "hills scene file can be read") {
		defer delete(text_bytes)
		text := string(text_bytes)
		testing.expect(t, strings.contains(text, "terrain res 9 seed 11 roughness 0.5 size 8 2 8"), "hills writes the seed line")
		testing.expect(t, !strings.contains(text, "heights"), "hills writes no heights property")
	}

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, ok && msg == "", "hills scene loads cleanly: %s", msg)
	if !ok do return
	hf_back, is_hf := scene.as_heightfield(back.nodes[0])
	testing.expect(t, is_hf, "hills terrain node loads")
	if !is_hf do return
	testing.expect(t, tset_samples_exact(hf_back.samples, generated), "loaded hills regenerates the same heights from the seed")
	testing.expect(t, tset_samples_exact(cur.samples, generated), "saved hills heights match the generator")
	testing.expect(t, !hf_back.sculpted && hf_back.version == 0 && !hf_back.dirty && hf_back.res == [2]int{9, 9} && hf_back.size == cur.size && hf_back.seed == cur.seed && hf_back.roughness == cur.roughness, "loaded hills stays untouched and keeps its settings")
}

// A move step keeps the terrain's shape, heights included: changing the detail or starting over
// afterwards must not free the heights that step will put back.
@(test)
terrain_settings_undo_past_detail_to_move_keeps_heights :: proc(t: ^testing.T) {
	s, id := tset_fixture(9, 7, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	before := tset_copy_samples(tset_hf(&s, id))
	defer delete(before)

	v := scene.node_values(scene.find_node(&s, id))
	v.xform.position.x += 2
	testing.expect(t, scene.set_node(&s, &h, id, v), "move")
	testing.expect(t, scene.terrain_set_detail(&s, &h, id, 17), "detail")
	testing.expect(t, scene.terrain_start_flat(&s, &h, id), "flat")
	for _ in 0 ..< 3 do testing.expect(t, scene.undo(&s, &h), "undo")
	hf := tset_hf(&s, id)
	testing.expect_value(t, hf.res, [2]int{9, 9})
	testing.expect(t, tset_samples_exact(hf.samples, before), "the first heights are back")
	for _ in 0 ..< 3 do testing.expect(t, scene.redo(&s, &h), "redo")
	testing.expect_value(t, tset_hf(&s, id).res, [2]int{17, 17})
}
