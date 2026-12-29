// SPDX-License-Identifier: GPL-2.0-or-later
// Painted finish: a second picture beside a group's colours, on the same places, that says for every
// spot how shaded, rough, metal and glowing it is (Mesh.group_mask). Its bytes are plain numbers, not
// colours: they never go through the sRGB curve. Where it lies it takes the place of the look's own
// roughness and metal, as Boxer has it.
package scene

import "core:strings"

// What the picture holds, in the order of its channels: red, green, blue, alpha.
Finish :: enum u8 { Shade, Rough, Metal, Glow }   // Shade: 1 in the open, 0 in a deep corner

FINISH_GLOW :: 1.7   // how much brighter than its colour a spot of full glow is, as in Boxer

// The name of a group's finish picture, "" for none.
group_mask :: proc(m: Mesh, group: int) -> string {
	return m.group_mask[group] if group >= 0 && group < len(m.group_mask) else ""
}

group_mask_put :: proc(m: ^Mesh, group: int, name: string) {
	for len(m.group_mask) <= group do append(&m.group_mask, strings.clone(""))
	delete(m.group_mask[group])
	m.group_mask[group] = strings.clone(name)
}

mesh_has_finish :: proc(m: Mesh) -> bool {
	for name in m.group_mask do if name != "" do return true
	return false
}

// Whether any face is in a group.
mesh_group_used :: proc(m: Mesh, group: int) -> bool {
	for f in m.faces do if int(f.group) == group do return true
	return false
}

// What a finish starts from: just what the look says, so nothing changes until it is painted.
finish_of :: proc(look: Material) -> [Finish]f32 {
	return {.Shade = 1, .Rough = clamp(look.roughness, 0, 1), .Metal = clamp(look.metal, 0, 1), .Glow = 1 if look.emission != {} else 0}
}

// Take a mesh's painted finish away, as one undo step: its looks decide again.
finish_remove_step :: proc(s: ^Scene, h: ^History, id: Mesh_ID) -> bool {
	m := find_mesh(s, id)
	if m == nil || !mesh_has_finish(m^) do return false
	before := mesh_edit_begin(s, id)
	for name in m.group_mask do delete(name)
	clear(&m.group_mask)
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

// What a spot of full glow gives off: the look's own glow, or its colour, brightened.
finish_glow :: proc(base, emission: Vec3) -> Vec3 { return emission if emission != {} else base * FINISH_GLOW }

// How much of its light a spot keeps for its shade: never all dark, as in Boxer.
finish_shade :: proc(open: f32) -> f32 { return 0.18 + 0.82 * open }
