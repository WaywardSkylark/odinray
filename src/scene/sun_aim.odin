// SPDX-License-Identifier: GPL-2.0-or-later
// Mapping the sun between a dome/compass handle and a light direction.
package scene

import "core:math"
import "src:maths"

// The dome's u runs 0..1 all the way around (heading = u * 2*pi), and v runs 0..1 from the
// zenith down to the horizon. The result points from the scene toward the sun.
sun_direction_from_dome :: proc(u, v: f32) -> Vec3 {
	u := clamp(u, 0, 1)
	v := clamp(v, 0, 1)
	heading := u * 2 * math.PI
	elevation := (1 - v) * (math.PI * 0.5)
	ce := math.cos(elevation)
	d := Vec3{ce * math.cos(heading), math.sin(elevation), ce * math.sin(heading)}
	l := maths.length(d)
	return d / l if l > 1e-12 else Vec3{0, 1, 0}
}

// Where a light direction sits on the dome. A zero direction is the zenith, and directions
// below the horizon are clamped to it (v = 1).
sun_dome_from_direction :: proc(dir: Vec3) -> (u, v: f32) {
	n := Vec3{0, 1, 0}
	l := maths.length(dir)
	if l > 1e-12 && !math.is_nan(l) do n = dir / l
	heading := math.atan2(n.z, n.x)
	if heading < 0 do heading += 2 * math.PI
	if heading >= 2 * math.PI do heading -= 2 * math.PI
	elevation := clamp(math.asin(clamp(n.y, -1, 1)), 0, math.PI * 0.5)
	u = heading / (2 * math.PI)
	if u < 0 do u += 1
	if u >= 1 do u = 0
	v = clamp(1 - elevation / (math.PI * 0.5), 0, 1)
	return
}

// The sun behind the camera, so light travels along the current view from the eye to the target.
sun_from_camera :: proc(cam: Camera) -> Vec3 {
	d := camera_eye(cam) - cam.target
	l := maths.length(d)
	if !(l > 1e-12) do return {0, 1, 0}
	return d / l
}
