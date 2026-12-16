// SPDX-License-Identifier: GPL-2.0-or-later
// The viewport's ground grid: faint lines on the ground, hidden behind objects.
package tests

import "core:math"
import "core:testing"
import "src:raster"
import "src:scene"

@(test)
ground_grid_marks_the_ground_but_not_objects_in_front :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.3, pitch = 0.6, distance = 8, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {1, 1, 1}, horizon = {1, 1, 1}}
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 1.5, 0}, mat)
	plain := raster.target_make(160, 90)
	defer raster.target_destroy(&plain)
	raster.draw(&plain, &s)
	grid := raster.target_make(160, 90)
	defer raster.target_destroy(&grid)
	raster.draw(&grid, &s)
	raster.draw_ground_grid(&grid, &s)
	changed, on_ball := 0, 0
	for p, i in grid.color do if p != plain.color[i] {
		changed += 1
		if grid.ids[i] != 0 do on_ball += 1
	}
	testing.expectf(t, changed > 100, "grid lines show on the ground: %d pixels", changed)
	testing.expectf(t, on_ball == 0, "no grid line is drawn over the ball: %d pixels", on_ball)
}
