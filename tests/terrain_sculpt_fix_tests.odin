// SPDX-License-Identifier: GPL-2.0-or-later
// Integration checks for distance-based terrain sculpting with real screen-space brush hits.
package tests

import "core:math"
import "core:strings"
import "core:testing"
import "src:raster"
import "src:scene"
import "src:terrain"

@(private)
tsf_scene :: proc() -> (s: scene.Scene, id: scene.Node_ID) {
	s.camera = scene.Camera{
		target = {0, 2, 0},
		yaw = 0.6,
		pitch = 0.35,
		distance = 33,
		fov_y = math.to_radians_f32(45),
	}
	s.sky = scene.Sky{top = {0.3, 0.5, 0.8}, horizon = {0.8, 0.87, 0.95}}
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
	mat := scene.add_material(&s, scene.Material{color = {0.45, 0.55, 0.35}, roughness = 1})
	hf := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, seed = 7, roughness = 0.5}
	hf.samples = terrain.generate(129, hf.seed, hf.roughness)
	id = scene.add_node(&s, "Hills", scene.Shape(hf), {0, 0, 0}, mat)
	return s, id
}

@(private)
tsf_hf :: proc(s: ^scene.Scene, id: scene.Node_ID) -> scene.Heightfield {
	n := scene.find_node(s, id)
	if n == nil do return {}
	hf, _ := scene.as_heightfield(n^)
	return hf
}

@(test)
terrain_sculpt_one_default_pass_stays_between_five_and_ten_percent :: proc(t: ^testing.T) {
	s, id := tsf_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	n := scene.find_node(&s, id)
	w, h_px := 640, 360
	y := 180
	first, last := -1, -1
	for x in 0 ..< w {
		if _, _, ok := raster.terrain_pick(&s, n, x, y, w, h_px); ok {
			if first < 0 do first = x
			last = x
		}
	}
	testing.expect(t, first >= 0 && last - first > 150, "the terrain covers most of the view row")
	if first < 0 do return
	start_x := first + 20
	end_x := last - 20

	hf0 := tsf_hf(&s, id)
	before := make([]f32, len(hf0.samples))
	copy(before, hf0.samples[:])
	defer delete(before)
	stroke, ok := scene.terrain_sculpt_begin(&s, id)
	testing.expect(t, ok, "sculpt stroke begins")
	hits: [dynamic]scene.Terrain_Hit
	defer delete(hits)
	step := 3
	for x := start_x; x <= end_x; x += step {
		clear(&hits)
		if raster.terrain_brush_hits(&s, n, x, y, w, h_px, 64, 0.5, &hits) && len(hits) > 0 {
			_ = scene.terrain_sculpt_stamp(&s, &stroke, .Raise, hits[:], 0.5, 0, f32(step))
		}
	}
	testing.expect(t, scene.terrain_sculpt_end(&s, &h, &stroke), "one stroke records one step")
	cur := tsf_hf(&s, id)
	max_lift := f32(0)
	for v, i in cur.samples do max_lift = max(max_lift, v - before[i])
	testing.expectf(t, max_lift >= 0.05 && max_lift <= 0.10,
		"one default pass lifts the centre 5-10%% of the height (got %.4f)", max_lift)
}
