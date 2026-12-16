// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II .map exporter: Q2-specific texture, face, worldspawn and entity format hooks.
package quake2

import "core:strings"
import "src:games/quake"
import "src:levels"

// Quake II entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

@(private)
q2_write_texture_name :: proc(material: int, b: ^strings.Builder) {
	if material < 0 {
		strings.write_string(b, SKY_NAME)
	} else {
		strings.write_string(b, material_name(material))
	}
}

@(private)
q2_write_face_tail :: proc(material: int, b: ^strings.Builder) {
	if material < 0 {
		strings.write_string(b, " 0 4 0\n")
	} else {
		strings.write_string(b, " 0 0 0\n")
	}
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
	}
}

// Build the Quake II map text from a plain level description.  The caller owns the returned text.
build_map :: proc(lvl: ^levels.Level) -> quake.Map_Result {
	return quake.build_map_with_format(lvl, q2_map_format(), "")
}
