// SPDX-License-Identifier: GPL-2.0-or-later
// Small maths for the edit-panel position fields: the middle of picked points and the world
// offset that takes an axis value to a typed/dragged one.
package numeric

import "src:maths"

middle :: proc(points: []maths.Vec3) -> (m: maths.Vec3, ok: bool) {
	if len(points) == 0 do return {}, false
	for p in points do m += p
	m /= f32(len(points))
	return m, true
}

delta :: proc(middle: maths.Vec3, axis: int, value: f32) -> maths.Vec3 {
	d: maths.Vec3
	switch axis {
	case 1: d.x = value - middle.x
	case 2: d.y = value - middle.y
	case 3: d.z = value - middle.z
	}
	return d
}
