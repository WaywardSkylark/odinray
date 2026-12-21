// SPDX-License-Identifier: GPL-2.0-or-later
// Unreal units and axes. Unreal is Z-up and left-handed, so odinray (x, y, z) is Unreal (x, z, y):
// swapping y and z is the whole turn. A UT99 player is 78 units tall, about as tall as Quake's
// 56-unit player at 32 to the odinray unit, so UT99 takes 48; UT2004 maps are 1.25 times bigger.
package unreal

import "core:math"
import "src:games/quake"
import "src:scene"

UT99_SCALE :: f32(48)
UT2004_SCALE :: UT99_SCALE * 1.25
TURN :: 65536   // Unreal angle units in a whole turn

unreal_scale :: proc(game: quake.Item_Game) -> f32 {
	return UT2004_SCALE if game == .UT2004 else UT99_SCALE
}

to_unreal :: proc(p: scene.Vec3, game: quake.Item_Game) -> scene.Vec3 {
	return to_unreal_dir(p) * unreal_scale(game)
}

from_unreal :: proc(p: scene.Vec3, game: quake.Item_Game) -> scene.Vec3 {
	return from_unreal_dir(p) / unreal_scale(game)
}

to_unreal_dir :: proc(d: scene.Vec3) -> scene.Vec3 { return {d.x, d.z, d.y} }
from_unreal_dir :: proc(d: scene.Vec3) -> scene.Vec3 { return {d.x, d.z, d.y} }

// The Yaw that faces a horizontal odinray direction, in 0 ..< TURN.
unreal_yaw :: proc(forward: scene.Vec3) -> i32 {
	u := to_unreal_dir(forward)
	if u.x == 0 && u.y == 0 do return 0
	yaw := i32(math.round(math.atan2(u.y, u.x) / math.TAU * TURN))
	return (yaw % TURN + TURN) % TURN
}

// The horizontal odinray direction a Yaw faces.
forward_from_yaw :: proc(yaw: f32) -> scene.Vec3 {
	a := yaw / TURN * math.TAU
	return from_unreal_dir({math.cos(a), math.sin(a), 0})
}

UNREAL_GRAVITY :: f32(950)   // both games' default fall, in Unreal units per second squared

// How far a jump pad's arc rises above its higher end: Quake's 64 units, in this game's units.
pad_rise :: proc(game: quake.Item_Game) -> f32 {
	return quake.JUMP_RISE * unreal_scale(game) / quake.Q1_SCALE
}

// Where a pad's throw `v` from `from` comes back down to the height it left (Unreal units). A
// throw alone does not say how high it lands, so this is a guess for a pad with no landing named;
// the pads odinray writes name theirs (a JumpSpot).
kick_landing :: proc(from, v: scene.Vec3, game: quake.Item_Game) -> scene.Vec3 {
	if v.z <= 0 do return from + {v.x, v.y, 0} * 0.5   // thrown flat or down: half a second along
	t := 2 * v.z / UNREAL_GRAVITY
	return from + {v.x * t, v.y * t, 0}
}
