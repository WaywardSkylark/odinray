// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III Arena / OpenArena .map exporter hooks for the shared id Tech map builder.
package quake3

import "core:strings"
import "src:games/quake"
import "src:levels"

// Quake III entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_DEATHMATCH :: "info_player_deathmatch"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

@(private)
q3_write_texture_name :: proc(material: int, b: ^strings.Builder) {
	if material < 0 {
		strings.write_string(b, SKY_MAP_NAME)
	} else {
		strings.write_string(b, material_map_name(material))
	}
}

@(private)
q3_write_face_tail :: proc(material: int, b: ^strings.Builder) {
	_ = material
	strings.write_string(b, " 0 0 0\n")
}

@(private)
q3_write_worldspawn_keys :: proc(b: ^strings.Builder, wad_name: string) {
	_ = b
	_ = wad_name
}

@(private)
q3_write_worldspawn_sun :: proc(b: ^strings.Builder, sun: levels.Sun) {
	_ = b
	_ = sun
}

@(private)
q3_write_light :: proc(b: ^strings.Builder, l: quake.Map_Light) {
	mx := max(l.color.x, max(l.color.y, l.color.z))
	if mx <= 0 do return
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, ENTITY_LIGHT)
	strings.write_string(b, "\"\n\"origin\" \"")
	quake.wvec3(b, l.origin)
	strings.write_string(b, "\"\n\"light\" \"")
	quake.wfloat(b, l.brightness)
	strings.write_string(b, "\"\n\"_color\" \"")
	quake.wfloat(b, l.color.x / mx)
	strings.write_byte(b, ' ')
	quake.wfloat(b, l.color.y / mx)
	strings.write_byte(b, ' ')
	quake.wfloat(b, l.color.z / mx)
	strings.write_string(b, "\"\n}\n")
}

q3_map_format :: proc() -> quake.Map_Format {
	return quake.Map_Format{
		write_texture_name = q3_write_texture_name,
		write_face_tail = q3_write_face_tail,
		write_worldspawn_keys = q3_write_worldspawn_keys,
		worldspawn_class = ENTITY_WORLDSPAWN,
		player_start_class = ENTITY_PLAYER_DEATHMATCH,
		secondary_player_class = ENTITY_PLAYER_START,
		light_class = ENTITY_LIGHT,
		write_light = q3_write_light,
		write_worldspawn_sun = q3_write_worldspawn_sun,
	}
}

// Build the Quake III map text from a plain level description. Caller owns the returned text.
build_map :: proc(lvl: ^levels.Level) -> quake.Map_Result {
	return quake.build_map_with_format(lvl, q3_map_format(), "")
}
