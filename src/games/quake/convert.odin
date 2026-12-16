// SPDX-License-Identifier: GPL-2.0-or-later
// Quake 1 unit and axis conversion.  odinray is Y-up in scene units; Quake is Z-up in
// 32-unit blocks, so odinray (x, y, z) becomes Quake (x, -z, y) multiplied by 32.
package quake

import "src:scene"

Q1_SCALE :: f32(32)

to_quake :: proc(p: scene.Vec3) -> scene.Vec3 {
	return {p.x * Q1_SCALE, -p.z * Q1_SCALE, p.y * Q1_SCALE}
}

to_quake_dir :: proc(d: scene.Vec3) -> scene.Vec3 {
	return {d.x, -d.z, d.y}
}

from_quake_dir :: proc(d: scene.Vec3) -> scene.Vec3 {
	return {d.x, d.z, -d.y}
}

from_quake :: proc(p: scene.Vec3) -> scene.Vec3 {
	return {p.x / Q1_SCALE, p.z / Q1_SCALE, -p.y / Q1_SCALE}
}
