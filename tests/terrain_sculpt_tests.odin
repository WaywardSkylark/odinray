// SPDX-License-Identifier: GPL-2.0-or-later
// Terrain sculpt brushes, sparse stroke undo/redo/cancel, and sculpted-terrain sidecar save/load.
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:scene"
import "src:scenefile"
import "src:terrain"

@(private)
tsc_setup_valid_scene :: proc(s: ^scene.Scene) {
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = 0.785398}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.8}, horizon = {0.8, 0.87, 0.95}}
}

@(private)
tsc_fixture :: proc(res: int = 7, seed: int = 7, roughness: f32 = 0.5) -> (s: scene.Scene, id: scene.Node_ID) {
	tsc_setup_valid_scene(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	hf := scene.Heightfield{res = {res, res}, size = {8, 2, 8}, seed = u64(seed), roughness = roughness}
	hf.samples = terrain.generate(res, hf.seed, hf.roughness)
	id = scene.add_node(&s, "Hills", scene.Shape(hf), {}, mat)
	return
}

@(private)
tsc_hf :: proc(s: ^scene.Scene, id: scene.Node_ID) -> scene.Heightfield {
	n := scene.find_node(s, id)
	if n == nil do return {}
	hf, ok := scene.as_heightfield(n^)
	if !ok do return {}
	return hf
}

@(private)
tsc_fill :: proc(hf: scene.Heightfield, v: f32) {
	for &x in hf.samples do x = v
}

@(private)
tsc_near :: proc(a, b: f32) -> bool {
	return abs(a - b) < 1e-5
}

@(private)
tsc_put_f32_le :: proc(buf: []byte, at: int, v: f32) {
	bits := transmute(u32)v
	buf[at] = byte(bits & 0xFF)
	buf[at + 1] = byte((bits >> 8) & 0xFF)
	buf[at + 2] = byte((bits >> 16) & 0xFF)
	buf[at + 3] = byte((bits >> 24) & 0xFF)
}

@(private)
tsc_put_bits_le :: proc(buf: []byte, at: int, bits: u32) {
	buf[at] = byte(bits & 0xFF)
	buf[at + 1] = byte((bits >> 8) & 0xFF)
	buf[at + 2] = byte((bits >> 16) & 0xFF)
	buf[at + 3] = byte((bits >> 24) & 0xFF)
}

@(private)
tsc_get_f32_le :: proc(buf: []byte, at: int) -> f32 {
	bits := u32(buf[at]) | (u32(buf[at + 1]) << 8) | (u32(buf[at + 2]) << 16) | (u32(buf[at + 3]) << 24)
	return transmute(f32)bits
}

@(private)
tsc_variance :: proc(vals: []f32) -> f32 {
	mean := f32(0)
	for v in vals do mean += v
	mean /= f32(len(vals))
	total := f32(0)
	for v in vals {
		d := v - mean
		total += d * d
	}
	return total / f32(len(vals))
}

// A 5x5 fixture whose centre is a spike (0.95) surrounded by neighbours averaging 0.45.
@(private)
tsc_prep_smooth_peak :: proc(hf: scene.Heightfield) {
	tsc_fill(hf, 0.0)
	center := 2 * 5 + 2
	hf.samples[center] = 0.95
	neighbor_values := [8]f32{0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8}
	k := 0
	for dz in -1 ..= 1 {
		for dx in -1 ..= 1 {
			if dx == 0 && dz == 0 do continue
			hf.samples[(2 + dz) * 5 + (2 + dx)] = neighbor_values[k]
			k += 1
		}
	}
}

@(test)
terrain_sculpt_dirty_helpers_union_and_clear :: proc(t: ^testing.T) {
	hf: scene.Heightfield
	scene.terrain_mark_dirty(&hf, 2, 3, 4, 5)
	testing.expect(t, hf.dirty && hf.dirty_min == [2]int{2, 3} && hf.dirty_max == [2]int{4, 5}, "first mark sets the box")
	scene.terrain_mark_dirty(&hf, 1, 6, 3, 8)
	testing.expect(t, hf.dirty && hf.dirty_min == [2]int{1, 3} && hf.dirty_max == [2]int{4, 8}, "later marks union the box")
	scene.terrain_dirty_clear(&hf)
	testing.expect(t, !hf.dirty, "clear drops the dirty flag")
	scene.terrain_mark_dirty(&hf, 7, 8, 9, 10)
	testing.expect(t, hf.dirty && hf.dirty_min == [2]int{7, 8} && hf.dirty_max == [2]int{9, 10}, "a mark after clear starts a fresh box")
}

@(test)
terrain_sculpt_begin_validates_and_leaves_scene_alone :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	before := make([]f32, len(hf.samples))
	defer delete(before)
	copy(before, hf.samples)
	version0, edit0 := hf.version, s.edit_count

	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "a visible terrain with samples begins a stroke")
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "begin records no history")
	after := tsc_hf(&s, id)
	testing.expect(t, after.version == version0 && s.edit_count == edit0 && !after.dirty && !after.sculpted, "begin does not change the scene")
	for v, i in before do testing.expect(t, after.samples[i] == v, "begin leaves samples alone")
	scene.terrain_sculpt_cancel(&s, &stroke)

	// Hidden terrain, a non-terrain node, and a terrain without valid samples are refused.
	scene.find_node(&s, id).hidden = true
	_, hidden_ok := scene.terrain_sculpt_begin(&s, id)
	scene.find_node(&s, id).hidden = false
	testing.expect(t, !hidden_ok, "a hidden terrain cannot be sculpted")

	sphere := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {}, 0)
	_, sphere_ok := scene.terrain_sculpt_begin(&s, sphere)
	testing.expect(t, !sphere_ok, "a sphere is not a terrain")

	bad := scene.add_node(&s, "Bad", scene.Shape(scene.Heightfield{res = {4, 4}, samples = make([]f32, 3)}), {}, 0)
	_, bad_ok := scene.terrain_sculpt_begin(&s, bad)
	testing.expect(t, !bad_ok, "a terrain whose sample count is too short is refused")
	_, missing_ok := scene.terrain_sculpt_begin(&s, scene.Node_ID(999))
	testing.expect(t, !missing_ok, "a missing node is refused")
}

@(test)
terrain_sculpt_raise_lower_clamp_and_invalid_hits :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.5)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	center := u32(2 * 5 + 2)
	rate := scene.TERRAIN_SCULPT_RATE_PER_PX
	version0, edit0 := tsc_hf(&s, id).version, s.edit_count
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = center, falloff = 1}}, 0.5, 0), "raise stamp applies with default 1px distance")
	cur := tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[center], 0.5 + 0.5 * 1 * rate), "raise adds strength*falloff*distance_px*rate_per_px (got %v)", cur.samples[center])
	testing.expect(t, cur.version == version0 + 1 && s.edit_count == edit0 + 1, "a stamp bumps version and touches once")
	testing.expect(t, cur.sculpted && cur.dirty && cur.dirty_min == [2]int{2, 2} && cur.dirty_max == [2]int{2, 2}, "dirty box covers the changed sample")

	version1 := cur.version
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Lower,
		[]scene.Terrain_Hit{{sample = center, falloff = 1}}, 1, 0), "lower stamp applies")
	cur = tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[center], 0.5 + 0.5 * rate - rate), "lower subtracts strength*falloff*distance_px*rate_per_px (got %v)", cur.samples[center])
	testing.expect(t, cur.version == version1 + 1, "each stamp bumps version")

	// Clamp high and low, and ignore invalid/zero-falloff hits without touching.
	hf = tsc_hf(&s, id)
	hf.samples[0] = 0.98
	hf.samples[1] = 0.02
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 0, falloff = 1}}, 1, 0, 100), "raise clamps high")
	cur = tsc_hf(&s, id)
	testing.expect(t, cur.samples[0] == 1, "raise clamps at 1")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Lower,
		[]scene.Terrain_Hit{{sample = 1, falloff = 1}}, 1, 0, 100), "lower clamps low")
	cur = tsc_hf(&s, id)
	testing.expect(t, cur.samples[1] == 0, "lower clamps at 0")

	version_before_bad, edit_before_bad := cur.version, s.edit_count
	bad_hits := []scene.Terrain_Hit{
		{sample = 999, falloff = 1},
		{sample = 2, falloff = 0},
		{sample = 2, falloff = -2},
	}
	testing.expect(t, !scene.terrain_sculpt_stamp(&s, &stroke, .Raise, bad_hits, 1, 0), "invalid and non-positive hits change nothing")
	cur = tsc_hf(&s, id)
	testing.expect(t, cur.version == version_before_bad && s.edit_count == edit_before_bad, "an ignored stamp does not bump version or touch")
	testing.expect(t, !scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 2, falloff = 1}}, 0, 0), "zero strength changes nothing")
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "stroke ends")
}

@(test)
terrain_sculpt_falloff_and_strength_scaling :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.5)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	rate := scene.TERRAIN_SCULPT_RATE_PER_PX
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 12, falloff = 0.5}}, 1, 0), "half falloff stamp")
	cur := tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[12], 0.5 + 0.5 * rate), "falloff scales the step (got %v)", cur.samples[12])
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 13, falloff = 1}}, 0.5, 0), "half strength stamp")
	cur = tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[13], 0.5 + 0.5 * rate), "strength scales the step the same way (got %v)", cur.samples[13])
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 14, falloff = 3}}, 0.5, 0), "falloff above one is clamped")
	cur = tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[14], 0.5 + 0.5 * rate), "falloff clamps to 1 (got %v)", cur.samples[14])
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 16, falloff = 1}}, 3, 0), "strength above one is clamped")
	cur = tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[16], 0.5 + rate), "strength clamps to 1 (got %v)", cur.samples[16])
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "stroke ends")
}

@(test)
terrain_sculpt_smooth_averages_and_reduces_variance :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	tsc_prep_smooth_peak(hf)
	center := 2 * 5 + 2
	before := make([]f32, len(hf.samples))
	defer delete(before)
	copy(before, hf.samples)
	var_before := tsc_variance(before)

	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	smooth_t := 1 - math.exp(-1 * scene.TERRAIN_SCULPT_LERP_PER_PX)
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Smooth,
		[]scene.Terrain_Hit{{sample = u32(center), falloff = 1}}, 1, 0), "smooth stamp applies")
	cur := tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[center], 0.95 + (0.45 - 0.95) * smooth_t), "smooth approaches the 8-neighbour average gradually (got %v)", cur.samples[center])
	testing.expect(t, cur.samples[center] < before[center] && cur.samples[center] > 0.45, "the center moved partway toward the average")
	testing.expect(t, tsc_variance(cur.samples) < var_before, "smoothing reduces the height variance")
	testing.expect(t, cur.sculpted && cur.dirty && cur.dirty_min == [2]int{2, 2} && cur.dirty_max == [2]int{2, 2}, "smooth marks the sample dirty")
	version_after_smooth := cur.version
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Smooth,
		[]scene.Terrain_Hit{{sample = u32(center), falloff = 1}}, 1, 0), "a second smooth stamp keeps approaching")
	cur = tsc_hf(&s, id)
	testing.expect(t, cur.version == version_after_smooth + 1, "a changing smooth stamp bumps version")
	testing.expectf(t, tsc_near(cur.samples[center], 0.95 + (0.45 - 0.95) * (1 - math.exp(-2 * scene.TERRAIN_SCULPT_LERP_PER_PX))), "two default smooth stamps compose exponentially (got %v)", cur.samples[center])
	// A smooth stamp whose neighbourhood already matches the sample is a no-op.
	hf = tsc_hf(&s, id)
	hf.samples[0] = 0.3
	hf.samples[1] = 0.3
	hf.samples[5] = 0.3
	hf.samples[6] = 0.3
	version_before_noop := tsc_hf(&s, id).version
	testing.expect(t, !scene.terrain_sculpt_stamp(&s, &stroke, .Smooth,
		[]scene.Terrain_Hit{{sample = 0, falloff = 1}}, 1, 0), "smoothing an already uniform sample is unchanged")
	testing.expect(t, tsc_hf(&s, id).version == version_before_noop, "an unchanged smooth stamp does not bump version")
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "stroke ends")
}

@(test)
terrain_sculpt_flatten_moves_toward_clamped_target :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.1)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	center := u32(2 * 5 + 2)
	flatten_t := 1 - math.exp(-0.5 * scene.TERRAIN_SCULPT_LERP_PER_PX)
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Flatten,
		[]scene.Terrain_Hit{{sample = center, falloff = 1}}, 0.5, 0.8), "flatten stamp applies")
	cur := tsc_hf(&s, id)
	testing.expectf(t, tsc_near(cur.samples[center], 0.1 + (0.8 - 0.1) * flatten_t), "flatten approaches the target gradually (got %v)", cur.samples[center])
	testing.expect(t, cur.samples[center] > 0.1 && cur.samples[center] < 0.8, "flatten moves partway toward the target")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Flatten,
		[]scene.Terrain_Hit{{sample = 13, falloff = 1}}, 1, 2.5, 100000), "flatten clamps target above 1")
	cur = tsc_hf(&s, id)
	testing.expect(t, tsc_near(cur.samples[13], 1), "target 2.5 clamps to 1")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Flatten,
		[]scene.Terrain_Hit{{sample = 14, falloff = 1}}, 1, -2, 100000), "flatten clamps target below 0")
	cur = tsc_hf(&s, id)
	testing.expect(t, tsc_near(cur.samples[14], 0), "target -2 clamps to 0")
	for v in cur.samples do testing.expect(t, v >= 0 && v <= 1, "all heights stay in 0..1")
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "stroke ends")
}

@(test)
terrain_sculpt_distance_scales_raise_and_lower_and_is_spacing_independent :: proc(t: ^testing.T) {
	rate := scene.TERRAIN_SCULPT_RATE_PER_PX
	center := u32(2 * 5 + 2)
	hits := []scene.Terrain_Hit{{sample = center, falloff = 1}}
	for brush in ([2]scene.Terrain_Brush{.Raise, .Lower}) {
		s1, id1 := tsc_fixture(5)
		s2, id2 := tsc_fixture(5)
		hf1, hf2 := tsc_hf(&s1, id1), tsc_hf(&s2, id2)
		tsc_fill(hf1, 0.5)
		tsc_fill(hf2, 0.5)
		stroke1, ok1 := scene.terrain_sculpt_begin(&s1, id1)
		stroke2, ok2 := scene.terrain_sculpt_begin(&s2, id2)
		testing.expect(t, ok1 && ok2, "both strokes begin")

		testing.expect(t, scene.terrain_sculpt_stamp(&s1, &stroke1, brush, hits, 0.5, 0, 12), "one distance-12 stamp applies")
		for _ in 0 ..< 4 {
			testing.expect(t, scene.terrain_sculpt_stamp(&s2, &stroke2, brush, hits, 0.5, 0, 3), "each distance-3 stamp applies")
		}
		a := tsc_hf(&s1, id1).samples[center]
		b := tsc_hf(&s2, id2).samples[center]
		sign := f32(1)
		if brush == .Lower do sign = -1
		expected := f32(0.5) + sign * 0.5 * 12 * rate
		testing.expectf(t, tsc_near(a, expected), "one distance-12 stamp matches strength*falloff*distance*rate (got %v, want %v)", a, expected)
		testing.expectf(t, tsc_near(a, b), "four distance-3 stamps equal one distance-12 stamp (got %v vs %v)", b, a)

		scene.terrain_sculpt_cancel(&s1, &stroke1)
		scene.terrain_sculpt_cancel(&s2, &stroke2)
		scene.destroy(&s1)
		scene.destroy(&s2)
	}
}

@(test)
terrain_sculpt_distance_spacing_independent_for_smooth_and_flatten :: proc(t: ^testing.T) {
	center := u32(2 * 5 + 2)
	hits := []scene.Terrain_Hit{{sample = center, falloff = 1}}
	t_12 := 1 - math.exp(-12 * scene.TERRAIN_SCULPT_LERP_PER_PX)
	for brush in ([2]scene.Terrain_Brush{.Smooth, .Flatten}) {
		s1, id1 := tsc_fixture(5)
		s2, id2 := tsc_fixture(5)
		hf1, hf2 := tsc_hf(&s1, id1), tsc_hf(&s2, id2)
		old := f32(0.1)
		target := f32(0.8)
		if brush == .Smooth {
			tsc_prep_smooth_peak(hf1)
			tsc_prep_smooth_peak(hf2)
			old, target = 0.95, 0.45
		} else {
			tsc_fill(hf1, 0.1)
			tsc_fill(hf2, 0.1)
		}
		stroke1, ok1 := scene.terrain_sculpt_begin(&s1, id1)
		stroke2, ok2 := scene.terrain_sculpt_begin(&s2, id2)
		testing.expect(t, ok1 && ok2, "both strokes begin")

		testing.expect(t, scene.terrain_sculpt_stamp(&s1, &stroke1, brush, hits, 1, target, 12), "one distance-12 stamp applies")
		for _ in 0 ..< 4 {
			testing.expect(t, scene.terrain_sculpt_stamp(&s2, &stroke2, brush, hits, 1, target, 3), "each distance-3 stamp applies")
		}
		a := tsc_hf(&s1, id1).samples[center]
		b := tsc_hf(&s2, id2).samples[center]
		expected := old + (target - old) * t_12
		testing.expectf(t, tsc_near(a, expected), "distance-12 stamp follows the exponential approach (got %v, want %v)", a, expected)
		testing.expectf(t, tsc_near(a, b), "four distance-3 stamps equal one distance-12 stamp within tolerance (got %v vs %v)", b, a)
		testing.expectf(t, (a > old && a < target) || (a < old && a > target), "one stamp moves gradually, not instantly (got %v)", a)

		scene.terrain_sculpt_cancel(&s1, &stroke1)
		scene.terrain_sculpt_cancel(&s2, &stroke2)
		scene.destroy(&s1)
		scene.destroy(&s2)
	}
}

@(test)
terrain_sculpt_invalid_distance_changes_nothing :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.5)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	center := u32(2 * 5 + 2)
	hits := []scene.Terrain_Hit{{sample = center, falloff = 1}}
	version0, edit0 := tsc_hf(&s, id).version, s.edit_count
	bad_distances := [3]f32{0, -3, math.nan_f32()}
	for brush in scene.Terrain_Brush {
		for distance in bad_distances {
			applied := scene.terrain_sculpt_stamp(&s, &stroke, brush, hits, 1, 0.2, distance)
			testing.expect(t, !applied, "zero, negative or NaN distance is refused")
		}
	}
	cur := tsc_hf(&s, id)
	testing.expect(t, cur.samples[center] == 0.5, "invalid distance leaves the sample alone")
	testing.expect(t, cur.version == version0 && s.edit_count == edit0 && !cur.dirty && !cur.sculpted, "invalid distance does not bump version, touch or paint")
	scene.terrain_sculpt_cancel(&s, &stroke)
}

@(test)
terrain_sculpt_default_like_pass_raises_centre_by_about_seven_percent :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.5)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	center := u32(2 * 5 + 2)
	hits := []scene.Terrain_Hit{{sample = center, falloff = 1}}
	// Model a default-like pass: Strength 0.5 at full centre falloff over 44 px of pointer travel,
	// emitted as eleven 4 px stamps.
	for _ in 0 ..< 11 {
		testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise, hits, 0.5, 0, 4), "default-like stamp applies")
	}
	cur := tsc_hf(&s, id)
	delta := cur.samples[center] - 0.5
	testing.expectf(t, delta >= 0.05 && delta <= 0.10, "default-like pass raises the centre by 5-10%% of height (got %v)", delta)
	testing.expectf(t, tsc_near(delta, 0.5 * 44 * scene.TERRAIN_SCULPT_RATE_PER_PX), "the raise is proportional to dragged distance (got %v)", delta)
	scene.terrain_sculpt_cancel(&s, &stroke)
}

@(test)
terrain_sculpt_multi_stamp_stroke_is_one_sparse_undo_step :: proc(t: ^testing.T) {
	s, id := tsc_fixture(7)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	original := make([]f32, len(hf.samples))
	defer delete(original)
	copy(original, hf.samples)
	version0, edit0 := hf.version, s.edit_count

	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	hits1 := []scene.Terrain_Hit{
		{sample = 8, falloff = 1},
		{sample = 9, falloff = 0.5},
		{sample = 70, falloff = 1},   // out of bounds for 7x7
	}
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise, hits1, 1, 0), "first stamp applies")
	cur := tsc_hf(&s, id)
	testing.expect(t, cur.version == version0 + 1 && s.edit_count == edit0 + 1 && h.at == 0, "stamp touches once and records no step yet")
	testing.expect(t, cur.dirty_min == [2]int{1, 1} && cur.dirty_max == [2]int{2, 1}, "first stamp dirty box covers its samples")

	hits2 := []scene.Terrain_Hit{
		{sample = 8, falloff = 1},
		{sample = 24, falloff = 1},
		{sample = 9, falloff = 0},
	}
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Lower, hits2, 0.5, 0), "second stamp applies")
	cur = tsc_hf(&s, id)
	testing.expect(t, cur.version == version0 + 2 && s.edit_count == edit0 + 2 && h.at == 0, "second stamp touches once and still records no step")
	sculpted := make([]f32, len(cur.samples))
	defer delete(sculpted)
	copy(sculpted, cur.samples)

	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "end records the stroke")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "multiple stamps make exactly one undo step")
	e := h.edits[0]
	testing.expect(t, e.is_terrain && !e.is_mesh_shape && !e.is_mesh && !e.is_paint && e.terrain_node == id, "the step is a sparse terrain edit")
	testing.expect(t, len(e.terrain_indices) == 3 && len(e.terrain_before) == 3 && len(e.terrain_after) == 3, "only the three changed samples are recorded, not the whole grid")
	testing.expect(t, len(e.terrain_indices) < len(cur.samples), "the step is much smaller than the grid")
	testing.expect(t, len(e.mesh_before.positions) == 0 && len(e.mesh_after.positions) == 0, "no mesh copy is carried")
	if len(e.terrain_indices) == 3 {
		seen: [3]bool
		for idx, p in e.terrain_indices {
			si := int(idx)
			testing.expect(t, si == 8 || si == 9 || si == 24, "only hit samples are recorded")
			if si == 8 do seen[0] = true
			if si == 9 do seen[1] = true
			if si == 24 do seen[2] = true
			testing.expect(t, e.terrain_before[p] == original[si], "before value is from before the stroke")
			testing.expect(t, e.terrain_after[p] == sculpted[si], "after value matches the live sample")
			testing.expect(t, e.terrain_before[p] != e.terrain_after[p], "only changed samples are kept")
		}
		testing.expect(t, seen[0] && seen[1] && seen[2], "each changed sample is recorded once")
	}

	// Undo restores exactly the original samples and sculpted flag, bumps version, marks the
	// changed sample box dirty, and touches the scene.
	hf = tsc_hf(&s, id)
	scene.terrain_dirty_clear(&hf)
	scene.find_node(&s, id).kind = scene.Shape(hf)
	version_before_undo, edit_before_undo := tsc_hf(&s, id).version, s.edit_count
	testing.expect(t, scene.undo(&s, &h), "undo the terrain stroke")
	cur = tsc_hf(&s, id)
	for v, i in original do testing.expect(t, cur.samples[i] == v, "undo restores the exact sample values")
	testing.expect(t, !cur.sculpted, "undo restores the sculpted flag")
	testing.expect(t, cur.version > version_before_undo && s.edit_count > edit_before_undo, "undo bumps version and touches")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{1, 1} && cur.dirty_max == [2]int{3, 3}, "undo marks the recorded sample box dirty")
	testing.expect(t, h.at == 0, "undo steps back one undo step")

	// Redo restores exactly the sculpted samples and flag.
	hf = tsc_hf(&s, id)
	scene.terrain_dirty_clear(&hf)
	scene.find_node(&s, id).kind = scene.Shape(hf)
	version_before_redo, edit_before_redo := tsc_hf(&s, id).version, s.edit_count
	testing.expect(t, scene.redo(&s, &h), "redo the terrain stroke")
	cur = tsc_hf(&s, id)
	for v, i in sculpted do testing.expect(t, cur.samples[i] == v, "redo restores the exact sculpted samples")
	testing.expect(t, cur.sculpted, "redo restores the sculpted flag")
	testing.expect(t, cur.version > version_before_redo && s.edit_count > edit_before_redo, "redo bumps version and touches")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{1, 1} && cur.dirty_max == [2]int{3, 3}, "redo marks the recorded sample box dirty")
	testing.expect(t, h.at == 1, "redo moves forward one step")

	// A node drag must not fold into a terrain step.
	stroke2, ok2 := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok2, "second stroke begins")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke2, .Raise,
		[]scene.Terrain_Hit{{sample = 1, falloff = 1}}, 1, 0), "second stroke changes another sample")
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke2), "second stroke ends")
	testing.expect(t, h.at == 2, "second stroke is a second undo step")
	second_len := len(h.edits[1].terrain_indices)
	v := scene.node_values(scene.find_node(&s, id))
	v.xform.position.x += 1
	testing.expect(t, scene.set_node(&s, &h, id, v, dragging = true), "node drag after terrain edit")
	testing.expect(t, h.at == 3, "node drag adds its own step")
	testing.expect(t, h.edits[1].is_terrain && len(h.edits[1].terrain_indices) == second_len, "node drag does not merge into the terrain edit")
	testing.expect(t, !h.edits[2].is_terrain && h.edits[2].node == id, "the drag step is a node edit")
}

@(test)
terrain_sculpt_cancel_restores_everything_and_records_no_history :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)

	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.5)
	original := make([]f32, len(hf.samples))
	defer delete(original)
	copy(original, hf.samples)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 0, falloff = 1}, {sample = 1, falloff = 1}, {sample = 2, falloff = 1}}, 1, 0), "stamp changes samples")

	hf = tsc_hf(&s, id)
	scene.terrain_dirty_clear(&hf)
	scene.find_node(&s, id).kind = scene.Shape(hf)
	version_before, edit_before := tsc_hf(&s, id).version, s.edit_count
	scene.terrain_sculpt_cancel(&s, &stroke)
	cur := tsc_hf(&s, id)
	for v, i in original do testing.expect(t, cur.samples[i] == v, "cancel restores every changed sample")
	testing.expect(t, !cur.sculpted, "cancel restores the sculpted flag")
	testing.expect(t, cur.version > version_before && s.edit_count > edit_before, "cancel bumps version and touches")
	testing.expect(t, cur.dirty && cur.dirty_min == [2]int{0, 0} && cur.dirty_max == [2]int{2, 0}, "cancel marks the restored box dirty")
	testing.expect(t, h.at == 0 && len(h.edits) == 0, "cancel records no history")
	testing.expect(t, !scene.terrain_sculpt_end(&s, &h, &stroke), "end after cancel adds no step")
	testing.expect(t, h.at == 0, "no step was added after cancel")

	// An empty stroke adds no step and does not touch or bump version.
	empty, empty_ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, empty_ok, "empty stroke begins")
	version_empty, edit_empty := tsc_hf(&s, id).version, s.edit_count
	testing.expect(t, !scene.terrain_sculpt_end(&s, &h, &empty), "empty end returns false")
	cur = tsc_hf(&s, id)
	testing.expect(t, h.at == 0 && cur.version == version_empty && s.edit_count == edit_empty, "empty end changes nothing")
}

@(test)
terrain_sculpt_history_trim_counts_terrain_steps :: proc(t: ^testing.T) {
	s, id := tsc_fixture(5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	hf := tsc_hf(&s, id)
	tsc_fill(hf, 0.5)

	for n in 0 ..< 2 {
		stroke, ok := scene.terrain_sculpt_begin(&s, id)
		testing.expect(t, ok, "stroke begins")
		testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
			[]scene.Terrain_Hit{{sample = u32(n), falloff = 1}}, 1, 0), "stroke changes a sample")
		testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "stroke ends")
	}
	testing.expect(t, h.at == 2 && len(h.edits) == 2, "two terrain steps are recorded")
	scene.history_trim(&h, 1)
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "terrain edit bytes count toward the trim budget")
	testing.expect(t, h.edits[0].is_terrain, "the surviving step is the newest terrain step")
}

@(test)
terrain_sculpt_sculpted_terrain_save_load_round_trip :: proc(t: ^testing.T) {
	s, id := tsc_fixture(9, 11, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 40, falloff = 1}, {sample = 41, falloff = 0.5}, {sample = 31, falloff = 1}}, 1, 0), "sculpt stamp applies")
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "sculpt stroke ends")
	cur := tsc_hf(&s, id)
	seed := terrain.generate(9, 11, 0.5)
	defer delete(seed)
	different := false
	for v, i in seed do if v != cur.samples[i] do different = true
	testing.expect(t, different, "the terrain really differs from its seed")

	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-sculpt-roundtrip.odinray"}, context.temp_allocator)
	side_path := strings.concatenate({tmp, "/odinray-terrain-sculpt-roundtrip-terrain1.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_path)
	os.remove(scene_path)
	os.remove(side_path)

	// Direct write keeps the seed line and adds a heights line using the default stem.
	direct := scenefile.write(&s)
	defer delete(direct)
	testing.expect(t, strings.contains(direct, "terrain res 9 seed 11 roughness 0.5 size 8 2 8"), "the seed line is still written")
	testing.expect(t, strings.contains(direct, "  heights \"scene-terrain1.f32\""), "direct write uses the scene stem fallback")

	testing.expect(t, scenefile.save(scene_path, &s), "save writes scene and side file")
	testing.expect(t, os.exists(side_path), "the side file sits beside the scene")
	raw, read_err := os.read_entire_file(side_path, context.allocator)
	if testing.expect(t, read_err == nil, "the side file can be read") {
		defer delete(raw)
		testing.expect(t, len(raw) == 9 * 9 * 4, "side file has exactly res[0]*res[1] raw f32 values")
		if len(raw) == 9 * 9 * 4 {
			exact := true
			for v, i in cur.samples do if tsc_get_f32_le(raw, i * 4) != v do exact = false
			testing.expect(t, exact, "side file is row-major little-endian f32 values")
		}
	}
	text_bytes, text_err := os.read_entire_file(scene_path, context.allocator)
	if testing.expect(t, text_err == nil, "the scene file can be read") {
		defer delete(text_bytes)
		text := string(text_bytes)
		testing.expect(t, strings.contains(text, "  heights \"odinray-terrain-sculpt-roundtrip-terrain1.f32\""), "the scene names the side file relative to itself")
	}

	back: scene.Scene
	defer scene.destroy(&back)
	load_ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, load_ok, "sculpted scene loads: %s", msg)
	testing.expect(t, msg == "", "a good side file produces no warning")
	if !load_ok do return
	hf_back, is_hf := scene.as_heightfield(back.nodes[0])
	testing.expect(t, is_hf, "the terrain node came back")
	if !is_hf do return
	testing.expect(t, len(hf_back.samples) == len(cur.samples), "all samples are loaded")
	if len(hf_back.samples) == len(cur.samples) {
		for v, i in cur.samples do testing.expect(t, hf_back.samples[i] == v, "loaded samples are exact")
	}
	testing.expect(t, hf_back.sculpted, "loaded terrain is marked sculpted")
	testing.expect(t, hf_back.version == 1, "load sets version 1")
	testing.expect(t, hf_back.dirty && hf_back.dirty_min == [2]int{0, 0} && hf_back.dirty_max == [2]int{8, 8}, "load marks the whole grid dirty")
}

@(test)
terrain_sculpt_untouched_terrain_writes_seed_line_and_no_side_file :: proc(t: ^testing.T) {
	s, id := tsc_fixture(17, 7, 0.5)
	defer scene.destroy(&s)
	_ = id
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-untouched-test.odinray"}, context.temp_allocator)
	side_path := strings.concatenate({tmp, "/odinray-terrain-untouched-test-terrain1.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_path)
	os.remove(scene_path)
	os.remove(side_path)

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "terrain res 17 seed 7 roughness 0.5 size 8 2 8"), "untouched terrain writes the old seed line")
	testing.expect(t, !strings.contains(text, "heights"), "untouched terrain has no heights property")
	testing.expect(t, scenefile.save(scene_path, &s), "untouched terrain saves")
	testing.expect(t, !os.exists(side_path), "untouched terrain writes no side file")

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, ok && msg == "", "untouched terrain loads cleanly: %s", msg)
	if !ok do return
	hf, is_hf := scene.as_heightfield(back.nodes[0])
	testing.expect(t, is_hf && !hf.sculpted && hf.version == 0 && !hf.dirty, "untouched terrain stays unsculpted")
}

@(private)
tsc_expect_seed_fallback :: proc(t: ^testing.T, scene_path: string, seed: []f32, what: string) {
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, ok, "%s: load still succeeds", what)
	testing.expectf(t, msg != "", "%s: a diagnostic message is returned", what)
	testing.expectf(t, strings.contains(msg, "terrain heights file"), "%s: message names the heights file: %s", what, msg)
	testing.expectf(t, !strings.contains(msg, "%!"), "%s: message is plain text: %s", what, msg)
	testing.expectf(t, !strings.contains(msg, "\n"), "%s: message is a single plain line: %s", what, msg)
	if !ok do return
	hf, is_hf := scene.as_heightfield(back.nodes[0])
	testing.expectf(t, is_hf, "%s: terrain node is present", what)
	if !is_hf do return
	testing.expectf(t, !hf.sculpted, "%s: fallback terrain is not sculpted", what)
	testing.expectf(t, hf.version == 0 && !hf.dirty, "%s: fallback terrain keeps fresh metadata", what)
	testing.expectf(t, len(hf.samples) == len(seed), "%s: seed sample count stays", what)
	if len(hf.samples) == len(seed) {
		same := true
		for v, i in seed do if hf.samples[i] != v do same = false
		testing.expectf(t, same, "%s: seed samples are unchanged", what)
	}
}

@(test)
terrain_sculpt_bad_heights_files_fall_back_to_seed_with_message :: proc(t: ^testing.T) {
	s, id := tsc_fixture(9, 11, 0.5)
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "stroke begins")
	testing.expect(t, scene.terrain_sculpt_stamp(&s, &stroke, .Raise,
		[]scene.Terrain_Hit{{sample = 40, falloff = 1}}, 1, 0), "terrain is sculpted")
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "stroke ends")

	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-bad-test.odinray"}, context.temp_allocator)
	side_path := strings.concatenate({tmp, "/odinray-terrain-bad-test-terrain1.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side_path)
	os.remove(scene_path)
	os.remove(side_path)

	text := scenefile.write(&s, context.allocator, tmp, "odinray-terrain-bad-test")
	defer delete(text)
	testing.expect(t, strings.contains(text, "  heights \"odinray-terrain-bad-test-terrain1.f32\""), "fixture scene points at the side file")
	testing.expect(t, os.write_entire_file(scene_path, text) == nil, "fixture scene file is written")
	seed := terrain.generate(9, 11, 0.5)
	defer delete(seed)
	expected := 9 * 9 * 4

	// Missing.
	os.remove(side_path)
	tsc_expect_seed_fallback(t, scene_path, seed, "missing")

	// Truncated / wrong size.
	truncated := make([]byte, expected / 2)
	defer delete(truncated)
	testing.expect(t, os.write_entire_file(side_path, truncated) == nil, "truncated side file is written")
	tsc_expect_seed_fallback(t, scene_path, seed, "truncated")

	oversized := make([]byte, expected + 4)
	defer delete(oversized)
	testing.expect(t, os.write_entire_file(side_path, oversized) == nil, "oversized side file is written")
	tsc_expect_seed_fallback(t, scene_path, seed, "wrong size")

	// Garbage that decodes as non-finite values.
	garbage := make([]byte, expected)
	defer delete(garbage)
	for &b in garbage do b = 0xFF
	testing.expect(t, os.write_entire_file(side_path, garbage) == nil, "non-finite side file is written")
	tsc_expect_seed_fallback(t, scene_path, seed, "non-finite")

	// One value past 1.
	high := make([]byte, expected)
	defer delete(high)
	for i in 0 ..< 9 * 9 do tsc_put_f32_le(high, i * 4, 0.5)
	tsc_put_f32_le(high, 10 * 4, 1.25)
	testing.expect(t, os.write_entire_file(side_path, high) == nil, "out-of-range-high side file is written")
	tsc_expect_seed_fallback(t, scene_path, seed, "out of range high")

	// One value below 0.
	low := make([]byte, expected)
	defer delete(low)
	for i in 0 ..< 9 * 9 do tsc_put_f32_le(low, i * 4, 0.5)
	tsc_put_f32_le(low, 3 * 4, -0.01)
	testing.expect(t, os.write_entire_file(side_path, low) == nil, "out-of-range-low side file is written")
	tsc_expect_seed_fallback(t, scene_path, seed, "out of range low")

	// A NaN among otherwise valid values.
	nan_buf := make([]byte, expected)
	defer delete(nan_buf)
	for i in 0 ..< 9 * 9 do tsc_put_f32_le(nan_buf, i * 4, 0.5)
	tsc_put_bits_le(nan_buf, 7 * 4, 0x7FC00000)
	testing.expect(t, os.write_entire_file(side_path, nan_buf) == nil, "NaN side file is written")
	tsc_expect_seed_fallback(t, scene_path, seed, "NaN")
}

@(test)
terrain_sculpt_multiple_bad_heights_and_skipped_lines_all_reported :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	tsc_setup_valid_scene(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	hf1 := scene.Heightfield{res = {3, 3}, size = {1, 1, 1}, seed = 1, roughness = 0.5, sculpted = true}
	hf1.samples = terrain.generate(3, 1, 0.5)
	hf2 := scene.Heightfield{res = {3, 3}, size = {1, 1, 1}, seed = 2, roughness = 0.5, sculpted = true}
	hf2.samples = terrain.generate(3, 2, 0.5)
	scene.add_node(&s, "A", scene.Shape(hf1), {}, mat)
	scene.add_node(&s, "B", scene.Shape(hf2), {}, mat)

	tmp := os.temp_directory(context.temp_allocator) or_else ""
	scene_path := strings.concatenate({tmp, "/odinray-terrain-multi-bad.odinray"}, context.temp_allocator)
	side1 := strings.concatenate({tmp, "/odinray-terrain-multi-bad-terrain1.f32"}, context.temp_allocator)
	side2 := strings.concatenate({tmp, "/odinray-terrain-multi-bad-terrain2.f32"}, context.temp_allocator)
	defer os.remove(scene_path)
	defer os.remove(side1)
	defer os.remove(side2)
	os.remove(scene_path)
	os.remove(side1)
	os.remove(side2)

	text := scenefile.write(&s, context.allocator, tmp, "odinray-terrain-multi-bad")
	defer delete(text)
	with_unknown := strings.concatenate({text, "future 1 2 3\n"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(scene_path, with_unknown) == nil, "multi-terrain fixture is written")

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.load(scene_path, &back)
	defer delete(msg)
	testing.expectf(t, ok, "both bad side files still load the scene: %s", msg)
	testing.expect(t, strings.contains(msg, "skipped 1 unknown line"), "the skipped-line warning is combined: %s", msg)
	testing.expectf(t, strings.count(msg, "terrain heights file") == 2, "both terrain warnings are accumulated: %s", msg)
	testing.expect(t, !strings.contains(msg, "%!") && !strings.contains(msg, "\n"), "combined message is plain text: %s", msg)
	if !ok do return
	for i in 0 ..< 2 {
		hf, is_hf := scene.as_heightfield(back.nodes[i])
		testing.expect(t, is_hf && !hf.sculpted, "each fallback terrain stays unsculpted")
		if !is_hf do continue
		seed := terrain.generate(3, u64(i + 1), 0.5)
		defer delete(seed)
		same := len(hf.samples) == len(seed)
		if same do for v, k in seed do if hf.samples[k] != v do same = false
		testing.expect(t, same, "each fallback terrain keeps its own seed samples")
	}
}
