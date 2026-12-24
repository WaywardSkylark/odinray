// SPDX-License-Identifier: GPL-2.0-or-later
// Quake 1 item class names and the game-agnostic table/reverse-lookup helpers.
package quake

import "core:strings"
import "src:scene"

// Which game's item table to use when importing a .map or reading a BSP (and an Unreal map).
Item_Game :: enum { Quake1, Quake2, Quake3, UT99, UT2004 }

// Quake 1 pickup class names, one per scene.Item_Kind. Kinds Quake 1 lacks use the closest
// pickup: mega health shares item_health, the railgun uses the super nailgun and its slugs use
// nail ammo, the plasma gun uses the lightning gun, while grenade and rocket ammo both use item_rockets.
// The shotgun is the double-barrelled one, for the player starts with the other. Small and large health, regeneration and the medkit are item_health, a shard is green armor, the
// BFG is the rocket launcher, lightning and BFG ammo are cells. Haste, flight and the personal
// teleporter have none (an empty name: left out of the level).
ITEM_CLASSNAMES := [scene.Item_Kind]string{
	.Health = "item_health",
	.Mega_Health = "item_health",
	.Armor = "item_armor1",
	.Heavy_Armor = "item_armorInv",
	.Shotgun = "weapon_supershotgun",
	.Machine_Gun = "weapon_nailgun",
	.Grenade_Launcher = "weapon_grenadelauncher",
	.Rocket_Launcher = "weapon_rocketlauncher",
	.Lightning_Gun = "weapon_lightning",
	.Railgun = "weapon_supernailgun",
	.Plasma_Gun = "weapon_lightning",
	.Shells = "item_shells",
	.Bullets = "item_spikes",
	.Grenades = "item_rockets",
	.Rockets = "item_rockets",
	.Cells = "item_cells",
	.Slugs = "item_spikes",
	.Small_Health = "item_health",
	.Large_Health = "item_health",
	.Armor_Shard = "item_armor1",
	.BFG = "weapon_rocketlauncher",
	.Lightning_Ammo = "item_cells",
	.BFG_Ammo = "item_cells",
	.Quad_Damage = "item_artifact_super_damage",
	.Haste = "",
	.Regeneration = "item_health",
	.Invisibility = "item_artifact_invisibility",
	.Battle_Suit = "item_artifact_envirosuit",
	.Flight = "",
	.Medkit = "item_health",
	.Personal_Teleporter = "",
}

@(private)
item_tables: [Item_Game]^[scene.Item_Kind]string

// Game packages other than Quake 1 register their table at startup; Quake 1's table lives here.
register_item_table :: proc "contextless" (game: Item_Game, table: ^[scene.Item_Kind]string) {
	item_tables[game] = table
}

item_table_for_game :: proc(game: Item_Game) -> ^[scene.Item_Kind]string {
	if game == .Quake1 do return &ITEM_CLASSNAMES
	return item_tables[game]
}

// Reverse lookup over one table; when several kinds share a class name, the first enum kind wins.
item_kind_in_table :: proc(table: ^[scene.Item_Kind]string, classname: string) -> (kind: scene.Item_Kind, ok: bool) {
	if table == nil || classname == "" do return
	for c, k in table^ {
		if c != "" && strings.equal_fold(c, classname) do return k, true
	}
	return
}

item_classname :: proc(kind: scene.Item_Kind) -> string {
	return ITEM_CLASSNAMES[kind]
}

item_kind_for_classname :: proc(classname: string) -> (scene.Item_Kind, bool) {
	return item_kind_in_table(&ITEM_CLASSNAMES, classname)
}

item_kind_for_game_classname :: proc(game: Item_Game, classname: string) -> (scene.Item_Kind, bool) {
	return item_kind_in_table(item_table_for_game(game), classname)
}
