// SPDX-License-Identifier: GPL-2.0-or-later
// Quake 1 .map exporter: Q1-specific format hooks and wrapper around the shared builder.
package quake

import "core:fmt"
import "core:strings"
import "src:levels"
import "src:scene"

// Quake units between the level and the seal's inner faces, and thickness of the sky brush.
Q1_SEAL_MARGIN :: SEAL_MARGIN
Q1_SEAL_THICKNESS :: SEAL_THICKNESS
// Original Quake BSP29 engine limits: 4096 brushes, 32767 planes/nodes/clipnodes,
// 8192 leafs, 4096 texinfo, 65535 faces/verts/marksurfaces, 256000 edges, 1 MiB lightdata.
Q1_MAX_BRUSHES :: 4096
Q1_MAX_FACES :: 65535
Q1_MAX_VERTS :: 65535
Q1_MAX_LEAFS :: 8192
Q1_MAX_TEXINFO :: 4096
Q1_MAX_LIGHTING :: 1024 * 1024

// Quake entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

// Compatibility aliases for the shared entity structs.
Q1_Light :: Map_Light
Q1_Player :: Map_Player

Q1_WATER_TEXTURE :: "*water"
Q1_SURFACES_SUPPORTED :: bit_set[scene.Game_Surface]{.Solid, .No_Collision, .Water}

// Quake 1 can target Water and No collision (a func_illusionary); the other surfaces fall back to solid brushes.
skipped_surface_note :: proc(lvl: ^levels.Level, allocator := context.allocator) -> string {
	return levels.surface_note(lvl, Q1_SURFACES_SUPPORTED, {.Tiles}, allocator)
}

@(private)
q1_write_texture_name :: proc(material: int, surface: scene.Game_Surface, dir: string, b: ^strings.Builder) {
	_ = dir   // Quake's textures go inside the .bsp, so names need no folder
	if surface == .Water {
		strings.write_string(b, Q1_WATER_TEXTURE)
	} else if material < 0 {
		strings.write_string(b, "sky")
	} else {
		strings.write_string(b, "mat")
		fmt.sbprintf(b, "%d", material)
	}
}

@(private)
q1_write_face_tail :: proc(material: int, transmission: f32, surface: scene.Game_Surface, detail: bool, b: ^strings.Builder) {
	_, _, _, _ = material, transmission, surface, detail   // Quake has no see-through walls: glass stays a solid brush
	strings.write_string(b, "\n")
}

@(private)
q1_write_worldspawn_keys :: proc(b: ^strings.Builder, wad_name: string) {
	strings.write_string(b, "\"wad\" \"")
	for ci in 0 ..< len(wad_name) {
		c := wad_name[ci]
		if c == '"' || c == '\\' do strings.write_byte(b, '\\')
		strings.write_byte(b, c)
	}
	strings.write_string(b, "\"\n")
}

q1_map_format :: proc() -> Map_Format {
	return Map_Format{
		tiles = Q1_TILES,
		write_texture_name = q1_write_texture_name,
		write_face_tail = q1_write_face_tail,
		write_worldspawn_keys = q1_write_worldspawn_keys,
		worldspawn_class = ENTITY_WORLDSPAWN,
		decoration_class = "func_illusionary",
		detail_class = "func_detail",
		player_start_class = ENTITY_PLAYER_START,
		light_class = ENTITY_LIGHT,
		item_classname = item_classname,
		jump_target_class = "",
		teleport_class = "trigger_teleport",
		teleport_is_point = false,
		teleport_dest_class = "info_teleport_destination",
		teleport_dest_drop = 27,   // Quake raises a teleport destination 27 units itself
	}
}

// Build the Quake map text from a plain level description.  The caller owns the returned text.
build_map :: proc(lvl: ^levels.Level, wad_name: string) -> Map_Result {
	return build_map_with_format(lvl, q1_map_format(), wad_name)
}

// Quake has no translucent walls: glass is exported, and previewed, as solid.
q1_glass_opacity :: proc(transmission: f32) -> f32 {
	_ = transmission
	return 1
}
