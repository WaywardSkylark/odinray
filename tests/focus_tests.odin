// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:testing"
import "src:focus"
import "src:editlayout"
import "src:panellayout"
import "src:scene"

@(test)
focus_frames_a_unit_box_to_two_thirds_and_keeps_angles :: proc(t: ^testing.T) {
	cam := scene.Camera{yaw = 0, pitch = 0, fov_y = math.to_radians_f32(90), distance = 10, target = {5, 5, 5}}
	lo := scene.Vec3{-1, -1, -1}
	hi := scene.Vec3{1, 1, 1}
	target, distance := focus.frame_camera(cam, lo, hi, 360, 360, 0)
	testing.expectf(t, math.abs(target.x) < 1e-6 && math.abs(target.y) < 1e-6 && math.abs(target.z) < 1e-6,
		"the target is the bounds middle, got %v", target)
	// With a 90 degree vertical FOV and square view, the front face half-extent 1 fills 2/3
	// when the eye is at z = 2.5 (nearer corner at z = 1.5: 1 / 1.5 = 2/3).
	testing.expectf(t, abs(distance - 2.5) < 1e-4, "distance for a 2x2x2 box is 2.5, got %v", distance)
	testing.expect(t, cam.yaw == 0 && cam.pitch == 0, "yaw and pitch are untouched")
}

@(test)
look_at_button_rows_stay_clear :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.SHAPE_LAST_ROW_END <= panellayout.LOOK_Y,
		"the Shape tab Look row clears the row above")
	testing.expectf(t, panellayout.LOOK_Y + panellayout.LOOK_H <= panellayout.PANEL_BOTTOM,
		"the Shape tab Look row stays inside the panel")
	row := editlayout.ROW_Y[6]
	half := (panellayout.PANEL_W - 8 - 2) / 2
	testing.expectf(t, row + editlayout.ROW_H <= editlayout.PANEL_BOTTOM, "edit Look/Done row stays inside")
	testing.expect(t, half + 2 + half <= panellayout.PANEL_W - 8, "edit Look and Done fit side by side")
}

@(test)
focus_centres_in_the_visible_viewport_not_the_panel :: proc(t: ^testing.T) {
	cam := scene.Camera{yaw = 0, pitch = 0, fov_y = math.to_radians_f32(90), distance = 10, target = {5, 5, 5}}
	w, h, panel := 640, 360, 150
	target, distance := focus.frame_camera(cam, {-1, -1, -1}, {1, 1, 1}, w, h, panel)
	aspect := f32(w) / f32(h)
	// yaw 0: eye is target + (0, 0, distance), right is +X. The bounds middle projects at
	// the middle of the visible region (panel_w .. w).
	ndc_x := -target.x / (distance * aspect)
	visible_center := f32(panel) / f32(w)
	testing.expectf(t, abs(ndc_x - visible_center) < 1e-4, "bounds middle at visible centre: ndc %v want %v", ndc_x, visible_center)
	testing.expect(t, target.x < -0.1, "the target moves left of the shape so the shape sits right")
}
