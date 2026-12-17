// SPDX-License-Identifier: GPL-2.0-or-later
// Camera framing for "look at it": target the bounds' middle and pull back until the bounds
// fill about two thirds of the view, keeping the camera's yaw and pitch.
package focus

import "core:math"
import "src:maths"
import "src:scene"

FILL :: f32(2.0 / 3.0)

// panel_w pixels on the left and right_w on the right are covered by the interface; the bounds
// land in the middle of what is left.
frame_camera :: proc(cam: scene.Camera, lo, hi: maths.Vec3, w, h: int, panel_w: int = 0, fill: f32 = FILL, right_w: int = 0) -> (target: maths.Vec3, distance: f32) {
	mid := (lo + hi) * 0.5
	aspect := max(f32(w) / f32(max(h, 1)), 1e-4)
	visible := clamp(1 - f32(panel_w + right_w) / f32(max(w, 1)), 0.05, 1)
	center_ndc := f32(panel_w - right_w) / f32(max(w, 1))
	cp := math.cos(cam.pitch)
	dir := maths.Vec3{math.sin(cam.yaw) * cp, math.sin(cam.pitch), math.cos(cam.yaw) * cp}
	f := -dir
	r := maths.cross(f, {0, 1, 0})
	if maths.length(r) < 1e-6 do r = {1, 0, 0}
	r = maths.normalize(r)
	up := maths.cross(r, f)
	h := math.tan(cam.fov_y * 0.5)
	fill := clamp(fill, 0.05, 1.0)
	distance = 0
	corners: [8]maths.Vec3 = {
		{lo.x, lo.y, lo.z}, {hi.x, lo.y, lo.z}, {lo.x, hi.y, lo.z}, {hi.x, hi.y, lo.z},
		{lo.x, lo.y, hi.z}, {hi.x, lo.y, hi.z}, {lo.x, hi.y, hi.z}, {hi.x, hi.y, hi.z},
	}
	for corner in corners {
		d := corner - mid
		x := maths.dot(d, r)
		y := maths.dot(d, up)
		z := maths.dot(d, f)
		// The shape fits two thirds of the visible width (the panel covers the left part).
		rx := abs(x) / (fill * visible * h * aspect) - z
		ry := abs(y) / (fill * h) - z
		distance = max(distance, max(rx, ry))
	}
	definitely := max(hi.x - lo.x, max(hi.y - lo.y, hi.z - lo.z))
	distance = max(distance, max(definitely * 0.25, 0.25))
	// Slide the target left of the bounds middle so the middle lands at the centre of the
	// visible part of the window instead of behind the panel.
	target = mid - r * (center_ndc * distance * h * aspect)
	return target, distance
}
