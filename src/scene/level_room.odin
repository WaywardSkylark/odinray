// SPDX-License-Identifier: GPL-2.0-or-later
// A small sealed starter room: six boxes in one group, a glowing lamp and a player start.
package scene

// Interior size in scene units and wall thickness.  The floor top is the group's own y=0.
ROOM_INTERIOR :: Vec3{8, 4, 8}
ROOM_WALL :: f32(0.25)
ROOM_PLAYER_HEIGHT :: f32(0.75)
ROOM_LAMP_RADIUS :: f32(0.5)   // big enough to light the room in odinray's render, not just glow

@(private)
room_child :: proc(s: ^Scene, h: ^History, name: string, kind: Node_Kind, local: Vec3, material: Material_ID, parent: Node_ID) -> Node_ID {
	id := add_node_step(s, h, name, kind, local, material)
	v := node_values(find_node(s, id))
	v.parent = parent
	set_node(s, h, id, v)
	return id
}

// Add a sealed room under one Group so the room moves as one object.  `at` is the centre of the
// floor's top face.  All nodes are one undo action; the light gets its own emissive material.
add_room_node :: proc(s: ^Scene, h: ^History, at: Vec3, material: Material_ID) -> Node_ID {
	from := h.at
	room := add_node_step(s, h, "Room", Node_Kind(Group{}), at, material)
	wall := ROOM_WALL
	hx := ROOM_INTERIOR.x * 0.5
	hy := ROOM_INTERIOR.y
	hz := ROOM_INTERIOR.z * 0.5
	ox := hx + wall
	oz := hz + wall
	wall_h := hy + wall * 2
	// Floor and ceiling span the outer footprint; walls overlap both and each other at the corners
	// so the interior is closed for BSP compilation.
	boxes := [6]struct{ name: string, size: Vec3, center: Vec3 }{
		{"Floor",   {ox * 2, wall, oz * 2},   {0, -wall * 0.5, 0}},
		{"Ceiling", {ox * 2, wall, oz * 2},   {0, hy + wall * 0.5, 0}},
		{"Wall -X", {wall, wall_h, oz * 2},   {-hx - wall * 0.5, hy * 0.5, 0}},
		{"Wall +X", {wall, wall_h, oz * 2},   { hx + wall * 0.5, hy * 0.5, 0}},
		{"Wall -Z", {ox * 2, wall_h, wall},   {0, hy * 0.5, -hz - wall * 0.5}},
		{"Wall +Z", {ox * 2, wall_h, wall},   {0, hy * 0.5,  hz + wall * 0.5}},
	}
	for b in boxes do room_child(s, h, b.name, Shape(Box{size = b.size}), b.center, material, room)
	// A warm lamp sphere near the ceiling; levels describes its emission as a point light.
	// Exported as a Quake light of about 348 (levels.LIGHT_PER_AREA); brighter washes the room out.
	lamp := add_material_step(s, h, Material{color = {1, 0.84, 0.6}, roughness = 0.4, emission = {40, 28.8, 16}})
	room_child(s, h, "Light", Shape(Sphere{radius = ROOM_LAMP_RADIUS}), {0, hy - 0.15 - ROOM_LAMP_RADIUS, 0}, lamp, room)
	room_child(s, h, "Player start", Node_Kind(Player_Start{}), {0, ROOM_PLAYER_HEIGHT, 0}, material, room)
	one_action(h, from)
	return room
}
