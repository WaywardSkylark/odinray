// SPDX-License-Identifier: GPL-2.0-or-later
// Placing a jump pad or a teleporter: each comes with the arrival it sends the player to.
package scene

ARRIVAL_HEIGHT :: f32(0.75)    // an arrival stands at a player's standing height, like a player start
LINK_REACH :: f32(6)           // how far ahead of the pad or teleporter its arrival is placed

// Add a jump pad (teleporter false) or a teleporter on the floor at `at`, and its arrival
// LINK_REACH ahead along `forward` (horizontal), as one undo step. Returns the pad's id.
add_link_pair :: proc(s: ^Scene, h: ^History, teleporter: bool, at, forward: Vec3, material: Material_ID) -> Node_ID {
	from := h.at
	floor := Vec3{at.x, 0, at.z}
	name := "Teleporter" if teleporter else "Jump pad"
	kind: Node_Kind = Teleporter{} if teleporter else Jump_Pad{}
	pad := add_node_step(s, h, name, kind, floor, material)
	arrival_name := "Destination" if teleporter else "Landing"
	arrival := add_node_step(s, h, arrival_name, Node_Kind(Arrival{}), floor + forward * LINK_REACH + {0, ARRIVAL_HEIGHT, 0}, material)
	v := node_values(find_node(s, pad))
	v.kind = Teleporter{destination = arrival} if teleporter else Jump_Pad{landing = arrival}
	set_node(s, h, pad, v)
	one_action(h, from)
	return pad
}
