// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II .map exporter: Q2-specific texture, face, worldspawn and entity format hooks.
package quake2

import "core:fmt"
import "core:strings"
import "src:games/quake"
import "src:levels"

// Quake II entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

@(private)
q2_write_texture_name :: proc(material: int, dir: string, b: ^strings.Builder) {
	if material < 0 {
		strings.write_string(b, sky_name(dir))
	} else {
		strings.write_string(b, material_name(dir, material))
	}
}

@(private)
q2_write_face_tail :: proc(material: int, transmission: f32, b: ^strings.Builder) {
	switch {
	case material < 0:
		strings.write_string(b, " 0 4 0\n")
	case transmission > 0:
		// Glass: window contents (solid, but vis sees through it) and the closer translucency step.
		fmt.sbprintf(b, " %d %d 0\n", Q2_CONTENTS_WINDOW, q2_glass_flags(transmission))
	case:
		strings.write_string(b, " 0 0 0\n")
	}
}

Q2_CONTENTS_WINDOW :: 2
Q2_SURF_TRANS33 :: 0x10   // the face is a third opaque
Q2_SURF_TRANS66 :: 0x20   // the face is two thirds opaque

// Quake II draws a face 33 or 66 percent opaque; clearer glass takes 33.
q2_glass_flags :: proc(transmission: f32) -> int {
	return Q2_SURF_TRANS33 if transmission >= 0.5 else Q2_SURF_TRANS66
}

// How opaque glass looks in Quake II, for the game preview: 1 for a solid material.
q2_glass_opacity :: proc(transmission: f32) -> f32 {
	if transmission <= 0 do return 1
	return 0.33 if q2_glass_flags(transmission) == Q2_SURF_TRANS33 else 0.66
}

@(private)
q2_write_worldspawn_keys :: proc(b: ^strings.Builder, wad_name: string) {
	_ = wad_name
	strings.write_string(b, "\"sky\" \"unit1_\"\n")
}

q2_map_format :: proc() -> quake.Map_Format {
	return quake.Map_Format{
		write_texture_name = q2_write_texture_name,
		write_face_tail = q2_write_face_tail,
		write_worldspawn_keys = q2_write_worldspawn_keys,
		worldspawn_class = ENTITY_WORLDSPAWN,
		player_start_class = ENTITY_PLAYER_START,
		light_class = ENTITY_LIGHT,
		item_classname = item_classname,
		jump_target_class = "",
		teleport_class = "misc_teleporter",
		teleport_is_point = true,
		teleport_dest_class = "misc_teleporter_dest",
		teleport_dest_drop = 0,   // the destination is the standing point
	}
}

// Build the Quake II map text from a plain level description.  The caller owns the returned text.
build_map :: proc(lvl: ^levels.Level) -> quake.Map_Result {
	return quake.build_map_with_format(lvl, q2_map_format(), "")
}
