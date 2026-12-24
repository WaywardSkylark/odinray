// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II .map exporter: Q2-specific texture, face, worldspawn and entity format hooks.
package quake2

import "core:fmt"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

// Quake II entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

@(private)
q2_write_texture_name :: proc(material: int, surface: scene.Game_Surface, dir: string, b: ^strings.Builder) {
	_ = surface   // Quake II keeps the material texture; the face tail carries the surface
	if material < 0 {
		strings.write_string(b, sky_name(dir))
	} else {
		strings.write_string(b, material_name(dir, material))
	}
}

@(private)
q2_write_face_tail :: proc(material: int, transmission: f32, surface: scene.Game_Surface, detail: bool, b: ^strings.Builder) {
	more := Q2_CONTENTS_DETAIL if detail else 0
	switch surface {
	case .Ladder:
		fmt.sbprintf(b, " %d 0 0\n", Q2_CONTENTS_LADDER | more)
	case .Water:
		fmt.sbprintf(b, " %d %d 0\n", Q2_CONTENTS_WATER, Q2_SURF_WARP)
	case .Slick:
		fmt.sbprintf(b, " %d %d 0\n", more, Q2_SURF_SLICK)
	case .No_Collision:
		fmt.sbprintf(b, " %d 0 0\n", Q2_CONTENTS_MIST | Q2_CONTENTS_DETAIL)
	case .Solid, .Left_Out:   // (what is left out never gets here)
		switch {
		case material < 0:
			strings.write_string(b, " 0 4 0\n")
		case transmission > 0:
			// Glass: window contents (solid, but vis sees through it) and the closer translucency step.
			fmt.sbprintf(b, " %d %d 0\n", Q2_CONTENTS_WINDOW | more, q2_glass_flags(transmission))
		case:
			fmt.sbprintf(b, " %d 0 0\n", more)
		}
	}
}

Q2_CONTENTS_WINDOW :: 2
Q2_CONTENTS_LADDER :: 0x20000000
Q2_CONTENTS_WATER :: 32
Q2_CONTENTS_MIST :: 64   // seen, but nothing touches it
Q2_CONTENTS_DETAIL :: 0x8000000
Q2_SURF_WARP :: 8
Q2_SURF_SLICK :: 2
Q2_SURF_TRANS33 :: 0x10   // the face is a third opaque
Q2_SURF_TRANS66 :: 0x20   // the face is two thirds opaque

Q2_SURFACES_SUPPORTED :: bit_set[scene.Game_Surface]{.Solid, .No_Collision, .Ladder, .Water, .Slick}

skipped_surface_note :: proc(lvl: ^levels.Level, allocator := context.allocator) -> string {
	return levels.surface_note(lvl, Q2_SURFACES_SUPPORTED, {.Tiles, .Wide, .Box}, allocator)
}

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
	fmt.sbprintf(b, "\"sky\" \"%s\"\n", wad_name if wad_name != "" else "unit1_")
}

q2_map_format :: proc() -> quake.Map_Format {
	return quake.Map_Format{
		write_texture_name = q2_write_texture_name,
		tiles = Q2_TILES,
		names_own_textures = true,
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
	return quake.build_map_with_format(lvl, q2_map_format(), sky_box_name(levels.asset_dir(lvl)) if lvl.sky.image != "" else "")
}
