// SPDX-License-Identifier: GPL-2.0-or-later
// Camera framing for "look at it": target the bounds' middle and pull back until the bounds
// fill about two thirds of the view, keeping the camera's yaw and pitch.
package focus

import "core:math"
import "src:maths"
import "src:scene"

FILL :: f32(2.0 / 3.0)

// w and h are the size of the camera's lens part of the window.
frame_camera :: proc(cam: scene.Camera, lo, hi: maths.Vec3, w, h: int, fill: f32 = FILL) -> (target: maths.Vec3, distance: f32) {
	mid := (lo + hi) * 0.5
	aspect := max(f32(w) / f32(max(h, 1)), 1e-4)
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
		rx := abs(x) / (fill * h * aspect) - z
		ry := abs(y) / (fill * h) - z
		distance = max(distance, max(rx, ry))
	}
	definitely := max(hi.x - lo.x, max(hi.y - lo.y, hi.z - lo.z))
	distance = max(distance, max(definitely * 0.25, 0.25))
	return mid, distance
}
