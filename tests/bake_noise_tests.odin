// SPDX-License-Identifier: GPL-2.0-or-later
// Baked light has no dots: a lamp near a surface makes a small bright place that must reach every
// point of the room, not only those whose rays happen to hit it.
package tests

import "core:math"
import "core:testing"
import "src:scene"
import "src:trace"

// A closed room with a glowing box just under its ceiling, and a glowing ball near a wall.
@(private = "file")
lamp_room :: proc() -> scene.Scene {
	s: scene.Scene
	grey := scene.add_material(&s, {color = {0.5, 0.5, 0.5}, roughness = 1})
	glow := scene.add_material(&s, {color = {1, 1, 1}, emission = {4, 4, 4}, roughness = 1})
	wall :: proc(s: ^scene.Scene, size, at: scene.Vec3, m: scene.Material_ID) { scene.add_node(s, "Wall", scene.Shape(scene.Box{size = size}), at, m) }
	wall(&s, {6, 0.2, 6}, {0, -0.1, 0}, grey)
	wall(&s, {6, 0.2, 6}, {0, 3.1, 0}, grey)
	wall(&s, {0.2, 3, 6}, {-2.9, 1.5, 0}, grey)
	wall(&s, {0.2, 3, 6}, {2.9, 1.5, 0}, grey)
	wall(&s, {6, 3, 0.2}, {0, 1.5, -2.9}, grey)
	wall(&s, {6, 3, 0.2}, {0, 1.5, 2.9}, grey)
	wall(&s, {0.8, 0.1, 0.8}, {0, 2.9, 0}, glow)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.1}), {-2.65, 1, 1}, glow)
	return s
}

@(test)
baked_light_near_a_lamp_has_no_dots :: proc(t: ^testing.T) {
	s := lamp_room()
	defer scene.destroy(&s)
	N :: 200
	points, normals: [N]scene.Vec3
	for i in 0 ..< N {
		a, b := f32(i % 20) / 20 * 5 - 2.4, f32(i / 20) / 10
		switch i % 3 {
		case 0: points[i], normals[i] = {a, 0, b * 5 - 2.4}, {0, 1, 0}
		case 1: points[i], normals[i] = {a, 0.2 + b * 2.6, -2.8}, {0, 0, 1}
		case 2: points[i], normals[i] = {-2.8, 0.2 + b * 2.6, a}, {1, 0, 0}
		}
	}
	light: [2][N]scene.Vec3
	for rays, k in ([2]int{trace.BAKE_SAMPLES, 1500}) {
		b := trace.bake_prepare(&s, rays, u64(k) + 1)
		defer trace.bake_free(b)
		testing.expect(t, trace.bake_points(b, points[:], normals[:], light[k][:]))
	}
	squares, worst, sum, right := f32(0), f32(0), f32(0), f32(0)
	for i in 0 ..< N {
		off := abs(light[0][i].x / light[1][i].x - 1)
		squares += off * off
		worst = max(worst, off)
		sum += light[0][i].x
		right += light[1][i].x
	}
	testing.expectf(t, math.sqrt(squares / N) < 0.12 && worst < 0.5, "off by %.3f, at worst %.3f", math.sqrt(squares / N), worst)
	testing.expectf(t, abs(sum / right - 1) < 0.02, "%.4f times as bright as with many rays", sum / right)
}

// What each way of finding light brings must add up to the light there is.
@(test)
baked_light_of_a_ball_is_what_geometry_says :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	glow := scene.add_material(&s, {color = {1, 1, 1}, emission = {5, 5, 5}, roughness = 1})
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 0.5}), {0, 2, 0}, glow)
	b := trace.bake_prepare(&s, 1024)
	defer trace.bake_free(b)
	for distance in ([]f32{0.51, 0.6, 1, 2, 5}) {   // from the middle of the ball, straight below it
		got, want := trace.bake_point(b, {0, 2 - distance, 0}, {0, 1, 0}, 1).x, 5 * 0.25 / (distance * distance)
		testing.expectf(t, abs(got / want - 1) < 0.02, "at %.2f: %.4f, should be %.4f", distance, got, want)
	}
}
