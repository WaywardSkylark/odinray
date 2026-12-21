// SPDX-License-Identifier: GPL-2.0-or-later
// Jump pads and teleporters in the .map: trigger_push brushes aimed at their landing, and
// teleporters with their destinations, for Quake, Quake II, Quake III Arena and OpenArena.
package quake

import "core:fmt"
import "core:math"
import "core:strings"
import "src:maths"
import "src:scene"

GRAVITY :: f32(800)           // Quake units per second squared, the same in all four games
STAND_HEIGHT :: f32(24)       // a standing player's origin above the floor
JUMP_PAD_HALF :: f32(32)      // a jump pad's trigger is 64 units square...
JUMP_PAD_TALL :: f32(48)      // ...and this tall, so its middle is at standing height
TELEPORT_HALF :: f32(24)
TELEPORT_TALL :: f32(64)
JUMP_RISE :: f32(64)          // the arc peaks at least this far above its higher end

// A yaw in degrees, 0 to 360, for an odinray horizontal direction.
quake_yaw :: proc(forward: scene.Vec3) -> f32 {
	q := to_quake_dir(forward)
	if math.hypot(q.x, q.y) < 1e-5 do return 0
	a := math.to_degrees(math.atan2(q.y, q.x))
	if a < 0 do a += 360
	if a >= 360 do a -= 360
	return a
}

// The throw that carries a player from `from` to `to` (both standing origins, Quake units)
// under GRAVITY, peaking JUMP_RISE plus a fifth of the distance above the higher end. Returns
// the launch velocity and the top of the arc.
// Other games pass their own gravity and rise, in their own units (Z up).
jump_arc :: proc(from, to: scene.Vec3, gravity := GRAVITY, rise := JUMP_RISE) -> (velocity, apex: scene.Vec3) {
	flat := scene.Vec3{to.x - from.x, to.y - from.y, 0}
	dist := maths.length(flat)
	top := max(from.z, to.z) + rise + dist * 0.2
	t_up := math.sqrt(2 * (top - from.z) / gravity)
	t_down := math.sqrt(2 * (top - to.z) / gravity)
	dir := flat / dist if dist > 1e-4 else scene.Vec3{}
	speed := dist / (t_up + t_down)
	velocity = dir * speed + {0, 0, gravity * t_up}
	apex = from + dir * speed * t_up
	apex.z = top
	return
}

@(private)
jump_trigger :: proc(j: Map_Jump) -> (lo, hi: scene.Vec3) {
	return j.origin - {JUMP_PAD_HALF, JUMP_PAD_HALF, 0}, j.origin + {JUMP_PAD_HALF, JUMP_PAD_HALF, JUMP_PAD_TALL}
}

@(private)
teleport_trigger :: proc(t: Map_Teleport) -> (lo, hi: scene.Vec3) {
	return t.origin - {TELEPORT_HALF, TELEPORT_HALF, 0}, t.origin + {TELEPORT_HALF, TELEPORT_HALF, TELEPORT_TALL}
}

// Keep the triggers, the arcs and the destinations inside the sealed level.
include_links :: proc(b: ^Map_Builder) {
	for j in b.jumps {
		lo, hi := jump_trigger(j)
		include_point(b, lo)
		include_point(b, hi)
		_, apex := jump_arc(j.origin + {0, 0, STAND_HEIGHT}, j.landing)
		include_point(b, apex + {0, 0, STAND_HEIGHT + 8})   // the player's head at the top
		include_point(b, j.landing)
	}
	for t in b.teleports {
		lo, hi := teleport_trigger(t)
		include_point(b, lo)
		include_point(b, hi)
		include_point(b, t.destination)
	}
}

@(private)
write_key :: proc(b: ^strings.Builder, key, value: string) {
	fmt.sbprintf(b, "\"%s\" \"%s\"\n", key, value)
}

@(private)
write_origin :: proc(b: ^strings.Builder, origin: scene.Vec3) {
	strings.write_string(b, "\"origin\" \"")
	wvec3(b, origin)
	strings.write_string(b, "\"\n")
}

write_link_entities :: proc(b: ^strings.Builder, bld: ^Map_Builder) {
	f := bld.format
	for j, i in bld.jumps {
		name := fmt.tprintf("jump%d", i + 1)
		lo, hi := jump_trigger(j)
		v, apex := jump_arc(j.origin + {0, 0, STAND_HEIGHT}, j.landing)
		strings.write_string(b, "{\n")
		write_key(b, "classname", "trigger_push")
		if f.jump_target_class != "" {
			write_key(b, "target", name)
		} else {
			// The game throws at speed x 10 along the angles; a negative pitch points up.
			flat := math.hypot(v.x, v.y)
			pitch := -math.to_degrees(math.atan2(v.z, flat))
			yaw := math.to_degrees(math.atan2(v.y, v.x)) if flat > 1e-4 else 0
			strings.write_string(b, "\"angles\" \"")
			wfloat(b, pitch)
			strings.write_byte(b, ' ')
			wfloat(b, yaw)
			strings.write_string(b, " 0\"\n\"speed\" \"")
			wfloat(b, maths.length(v) / 10)
			strings.write_string(b, "\"\n")
		}
		write_brush(b, axis_box_brush(lo, hi, f.trigger_material), f)
		strings.write_string(b, "}\n")
		if f.jump_target_class != "" {
			strings.write_string(b, "{\n")
			write_key(b, "classname", f.jump_target_class)
			write_key(b, "targetname", name)
			write_origin(b, apex)
			strings.write_string(b, "}\n")
		}
	}
	for t, i in bld.teleports {
		name := fmt.tprintf("teleport%d", i + 1)
		strings.write_string(b, "{\n")
		write_key(b, "classname", f.teleport_class)
		write_key(b, "target", name)
		if f.teleport_is_point {
			write_origin(b, t.origin + {0, 0, STAND_HEIGHT})   // its pad hangs 24 units below the origin
		} else {
			lo, hi := teleport_trigger(t)
			write_brush(b, axis_box_brush(lo, hi, f.trigger_material), f)
		}
		strings.write_string(b, "}\n{\n")
		write_key(b, "classname", f.teleport_dest_class)
		write_key(b, "targetname", name)
		write_origin(b, t.destination - {0, 0, f.teleport_dest_drop})
		strings.write_string(b, "\"angle\" \"")
		wfloat(b, t.angle)
		strings.write_string(b, "\"\n}\n")
	}
}
