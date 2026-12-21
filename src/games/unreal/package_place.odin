// SPDX-License-Identifier: GPL-2.0-or-later
// Where an Unreal actor stands and how its brush or mesh is placed: units, axes, turns, light.
package unreal

import "core:math"
import "src:games/quake"
import "src:levels"
import "src:scene"

// Which of the two games a package is from, for units (t3d_units.odin) and pickup names.
package_game :: proc(p: ^Package) -> quake.Item_Game {
	return .UT2004 if is_ue2(p) else .UT99
}

// How an actor's brush or mesh is placed in the world, as its properties give it.
Placement :: struct {
	location:   [3]f32,
	pre_pivot:  [3]f32,
	main_scale: [3]f32,   // applied before the turn
	post_scale: [3]f32,   // applied after it
	rotation:   [3]int,   // pitch, yaw, roll; 65536 to the turn
}

// A "Scale" struct property: its three factors (the shear beside them is not read). UT99
// stores the struct as plain bytes, UT2004 as a property list of its own.
@(private)
prop_scale :: proc(p: ^Package, props: []Prop, name: string) -> [3]f32 {
	pr := prop_find(props, name)
	if pr == nil do return {1, 1, 1}
	r := Reader{data = pr.data}
	if p.version >= 118 do return prop_vec(read_props(p, &r), "Scale", {1, 1, 1})
	v := r_vec(&r)
	return {1, 1, 1} if r.bad else v
}

// Brushes scale with MainScale and PostScale, UT2004 meshes with DrawScale and DrawScale3D.
placement_of :: proc(p: ^Package, props: []Prop) -> Placement {
	draw := prop_float(props, "DrawScale", 1)
	return {
		location = prop_vec(props, "Location"),
		pre_pivot = prop_vec(props, "PrePivot"),
		main_scale = prop_scale(p, props, "MainScale") * prop_vec(props, "DrawScale3D", {1, 1, 1}) * draw,
		post_scale = prop_scale(p, props, "PostScale"),
		rotation = prop_rot(props, "Rotation"),
	}
}

// Turn a vector by an Unreal rotator: roll about X, then pitch, then yaw about Z.
rotate :: proc(v: [3]f32, rot: [3]int) -> [3]f32 {
	if rot == {} do return v
	turn :: proc(a: int) -> (s, c: f32) {
		r := f32(a & 0xffff) * (math.TAU / 65536)
		return math.sin(r), math.cos(r)
	}
	sp, cp := turn(rot[0])
	sy, cy := turn(rot[1])
	sr, cr := turn(rot[2])
	x := [3]f32{cp * cy, cp * sy, sp}
	y := [3]f32{sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp}
	z := [3]f32{-(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp}
	return x * v.x + y * v.y + z * v.z
}

// A local point of the actor's brush or mesh, in Unreal world space.
place_point :: proc(pl: Placement, v: [3]f32) -> [3]f32 {
	return rotate((v - pl.pre_pivot) * pl.main_scale, pl.rotation) * pl.post_scale + pl.location
}

// A light's colour from Unreal's hue (0 red, 85 green, 170 blue) and its saturation, where 255
// is white and 0 the full colour. The largest part is 1.
light_colour :: proc(hue, saturation: int) -> scene.Vec3 {
	h := f32(hue & 255)
	c: scene.Vec3
	switch {
	case h < 86:  c = {(85 - h) / 85, h / 85, 0}
	case h < 171: c = {0, (170 - h) / 85, (h - 85) / 85}
	case:         c = {(h - 170) / 85, 0, (255 - h) / 84}
	}
	c += f32(clamp(saturation, 0, 255)) / 255 * (scene.Vec3{1, 1, 1} - c)
	if mx := max(c.x, c.y, c.z); mx > 0 do c /= mx
	return c
}

// How bright odinray's lamp is for an Unreal light. An Unreal light ends at 25 units for each
// step of LightRadius; odinray's lamp fades with the square of the distance and never ends, so
// its strength goes with the square of that reach. 64 is Unreal's everyday brightness. The
// factor is by eye: a map of several hundred lights (UT2004's DM-Rankin) raytraced washed out
// at six times this and dark at a third of it.
UNREAL_LAMP_PER_REACH :: f32(0.018)
light_brightness :: proc(brightness, radius: int, scale: f32) -> f32 {
	reach := 25 * f32(radius + 1) / scale   // in odinray units
	lamp := UNREAL_LAMP_PER_REACH * reach * reach * f32(brightness) / 64
	return clamp(lamp, 0, 1000) * levels.LAMP_LIGHT
}
