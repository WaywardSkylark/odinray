// SPDX-License-Identifier: GPL-2.0-or-later
// Shared id Tech .map types and format hooks used by the Quake and Quake II exporters.
package quake

import "core:strings"
import "src:scene"
import "src:levels"

// Quake units between the level and the seal's inner faces, and thickness of the sky brush.
SEAL_MARGIN :: f32(32)
SEAL_HEADROOM :: f32(128)   // over the highest thing: a player is 56 high and jumps 45
SEAL_THICKNESS :: f32(32)

Map_Result :: struct {
	text:           string,
	brushes:        int,
	terrain_prisms: int,
	seal_brushes:   int,
	player_starts:  int,
	items:          int,
	jump_pads:      int,
	teleporters:    int,
	lights:         int,
	patches:        int,
	clip_brushes:   int,
}

Map_Brush :: struct {
	faces:         [levels.MAX_SOLID_FACES]Map_Face,
	face_count:    int,
	material:      int,   // material number, or -1 for the seal's sky texture
	surface:       scene.Game_Surface,   // applied to every face of the brush
	detail:        bool,   // solid, but the compiler's search for what sees what goes past it
	texture:       string,     // a texture of the game's own in place of the material's
	texture_shift: [2]f32,     // face texel offset for a patterned material; 0 is plain
	start:         scene.Vec3, // the point that offset is for
	texture_scale: [2]f32,     // face texel scale; 0 means the default 1
	transmission:  f32,   // the material's see-through share, for games that show glass
}

Map_Face :: struct {
	normal:   scene.Vec3,
	point:    scene.Vec3,
	laid:     bool,         // with a picture of its own, laid any way: the rest says how
	material: int,
	u, v:     scene.Vec3,   // texels to a unit along each axis
	shift:    [2]f32,       // the texel at the world's middle
}

Map_Light :: struct {
	origin:     scene.Vec3,
	color:      scene.Vec3,
	brightness: f32,
	aim:        scene.Vec3,   // a spot's way in Quake axes, unit length; spot is its half-angle in radians
	spot:       f32,          // 0: all round
	index:      int,          // its place among the lights, for naming a spot's target
}

Map_Player :: struct {
	origin: scene.Vec3,
	angle:  f32,
}

Map_Item :: struct {
	origin: scene.Vec3,
	kind:   scene.Item_Kind,
}

// A jump pad in Quake units: the pad's floor centre and the landing at standing height.
Map_Jump :: struct {
	origin:  scene.Vec3,
	landing: scene.Vec3,
}

// A teleporter in Quake units: its floor centre, the destination at standing height and the
// way the player faces there.
Map_Teleport :: struct {
	origin:      scene.Vec3,
	destination: scene.Vec3,
	angle:       f32,
}

Map_Format :: struct {
	// Write the texture token for material index (material < 0 means the seal's sky texture).
	write_texture_name: proc(material: int, surface: scene.Game_Surface, dir: string, b: ^strings.Builder),
	tiles:              levels.Tile_Rule,   // the sizes its textures can have
	names_own_textures: bool,   // a face can name a texture of the game's own (levels.Own_Texture)
	valve:       bool,     // faces in the Valve 220 form, which lays a texture any way; filled in by the builder
	texture_dir: string,   // the level's own asset folder (levels.asset_dir); filled in by the builder
	// Write everything after the face projection numbers (offset, offset, rotation, scale, scale).
	write_face_tail: proc(material: int, transmission: f32, surface: scene.Game_Surface, detail: bool, b: ^strings.Builder),
	// Write the extra worldspawn key lines after classname (Q1: wad; Q2: sky, whose name comes as wad_name). wad_name may be "".
	write_worldspawn_keys: proc(b: ^strings.Builder, wad_name: string),
	worldspawn_class:      string,
	// The brush entity that is seen but not touched, for No collision; "" keeps those brushes in the
	// world, for a game whose textures or brushes say it themselves.
	decoration_class:      string,
	// The same for detail brushes, for a game whose faces can't say it (Quake's compiler puts them back
	// into the world); "" leaves it to write_face_tail.
	detail_class:          string,
	player_start_class:    string,
	secondary_player_class: string,   // optional second player class (e.g. Q3 info_player_start)
	light_class:           string,
	// Map one item kind to this game's pickup class name; nil skips item entities.
	item_classname:        proc(kind: scene.Item_Kind) -> string,
	// Jump pads are trigger_push brushes. With jump_target_class set (Quake III) the pad names a
	// point of that class at the top of its arc and the game aims the jump; without it (Quake,
	// Quake II) the pad's angles and speed give the throw.
	jump_target_class:     string,
	// Teleporters: the trigger, whether it is a point entity with its own pad (Quake II's
	// misc_teleporter) rather than a brush, and the destination's class. Quake lifts the
	// destination itself, so teleport_dest_drop lowers it by that much first.
	teleport_class:        string,
	teleport_is_point:     bool,
	teleport_dest_class:   string,
	teleport_dest_drop:    f32,
	// The material jump pad and teleporter trigger brushes are written with. Quake and Quake II
	// never draw a trigger's model, so 0 does there; Quake III gets an invisible trigger shader.
	trigger_material:      int,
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
	jumps:          [dynamic]Map_Jump,
	teleports:      [dynamic]Map_Teleport,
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
