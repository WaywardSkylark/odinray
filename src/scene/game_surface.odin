// SPDX-License-Identifier: GPL-2.0-or-later
// A plain shape's game surface: what the exported level says a player touches there.
// Kept per node, separate from the mesh attachment tag (node.tag).
package scene

Game_Surface :: enum u8 { Solid, No_Collision, Ladder, Water, Slick, Left_Out }

// UI labels and the keys written in the scene file, in Game_Surface order.
// Variables rather than constants so slicing and indexing work freely.
GAME_SURFACE_NAMES := [6]string{"Solid", "No collision", "Ladder", "Water", "Slick", "Leave out"}
GAME_SURFACE_KEYS := [6]string{"solid", "no_collision", "ladder", "water", "slick", "leave_out"}

game_surface_name :: proc(tag: Game_Surface) -> string {
	if int(tag) >= len(GAME_SURFACE_NAMES) do return GAME_SURFACE_NAMES[0]
	return GAME_SURFACE_NAMES[int(tag)]
}

game_surface_key :: proc(tag: Game_Surface) -> string {
	if int(tag) >= len(GAME_SURFACE_KEYS) do return GAME_SURFACE_KEYS[0]
	return GAME_SURFACE_KEYS[int(tag)]
}

// Read a surface from its scene-file key or UI name: case-insensitive, and spaces or
// hyphens stand for underscores, so "No collision", "no-collision" and "NO_COLLISION"
// all mean No_Collision.
game_surface_from_key :: proc(key: string) -> (Game_Surface, bool) {
	for k, i in GAME_SURFACE_KEYS {
		if game_surface_key_matches(k, key) do return Game_Surface(i), true
	}
	for name, i in GAME_SURFACE_NAMES {
		if game_surface_key_matches(name, key) do return Game_Surface(i), true
	}
	return .Solid, false
}

@(private = "file")
game_surface_key_matches :: proc(expected, given: string) -> bool {
	if len(expected) != len(given) do return false
	for i in 0 ..< len(expected) {
		c := given[i]
		if c >= 'A' && c <= 'Z' do c += 'a' - 'A'
		if c == ' ' || c == '-' do c = '_'
		if c != expected[i] do return false
	}
	return true
}
