// SPDX-License-Identifier: GPL-2.0-or-later
// Shared id Tech .map types and format hooks used by the Quake and Quake II exporters.
package quake

import "core:strings"
import "src:scene"
import "src:levels"

// Quake units between the level and the seal's inner faces, and thickness of the sky brush.
SEAL_MARGIN :: f32(32)
SEAL_THICKNESS :: f32(32)

Map_Result :: struct {
	text:           string,
	brushes:        int,
	terrain_prisms: int,
	seal_brushes:   int,
	player_starts:  int,
	items:          int,
	lights:         int,
	patches:        int,
	clip_brushes:   int,
}

Map_Brush :: struct {
	faces:         [levels.MAX_SOLID_FACES]Map_Face,
	face_count:    int,
	material:      int,   // material number, or -1 for the seal's sky texture
	texture_shift: f32,   // face texel offset for a patterned material; 0 is plain
	texture_scale: f32,   // face texel scale; 0 means the default 1
	transmission:  f32,   // the material's see-through share, for games that show glass
}

Map_Face :: struct {
	normal: scene.Vec3,
	point:  scene.Vec3,
}

Map_Light :: struct {
	origin:     scene.Vec3,
	color:      scene.Vec3,
	brightness: f32,
}

Map_Player :: struct {
	origin: scene.Vec3,
	angle:  f32,
}

Map_Item :: struct {
	origin: scene.Vec3,
	kind:   scene.Item_Kind,
}

Map_Format :: struct {
	// Write the texture token for material index (material < 0 means the seal's sky texture).
	write_texture_name: proc(material: int, b: ^strings.Builder),
	// Write everything after the face projection numbers (offset, offset, rotation, scale, scale).
	write_face_tail: proc(material: int, transmission: f32, b: ^strings.Builder),
	// Write the extra worldspawn key lines after classname (Q1: wad; Q2: sky). wad_name may be "".
	write_worldspawn_keys: proc(b: ^strings.Builder, wad_name: string),
	worldspawn_class:      string,
	player_start_class:    string,
	secondary_player_class: string,   // optional second player class (e.g. Q3 info_player_start)
	light_class:           string,
	// Map one item kind to this game's pickup class name; nil skips item entities.
	item_classname:        proc(kind: scene.Item_Kind) -> string,
	// Optional light entity writer; when nil the shared Quake 1/2 light entity is written.
	write_light:           proc(b: ^strings.Builder, l: Map_Light),
	// Optional worldspawn sun writer; when nil the shared Quake 1/2 _sunlight keys are written.
	write_worldspawn_sun:  proc(b: ^strings.Builder, sun: levels.Sun),
	// Optional generic hooks for formats with extra world content (nil keeps the Quake 1/2 path).
	// keep_solid decides whether a level solid becomes a brush; before_seal runs after bounds and
	// entities are collected but before the seal is added; write_worldspawn_extra writes extra
	// primitives inside worldspawn after its brushes.
	keep_solid:             proc(solid_index: int, user_data: rawptr) -> bool,
	before_seal:            proc(b: ^Map_Builder, user_data: rawptr),
	write_worldspawn_extra: proc(b: ^strings.Builder, bld: ^Map_Builder, user_data: rawptr),
	user_data:              rawptr,
}

Map_Builder :: struct {
	format:         Map_Format,
	brushes:        [dynamic]Map_Brush,
	lights:         [dynamic]Map_Light,
	players:        [dynamic]Map_Player,
	items:          [dynamic]Map_Item,
	terrain_prisms: int,
	seal_brushes:   int,
	patches:        int,
	clip_brushes:   int,
	sun:            levels.Sun,
	have_sun:       bool,
	have_bounds:    bool,
	have_geometry:  bool,
	lo, hi:         scene.Vec3,   // Quake units of the exported content
}
