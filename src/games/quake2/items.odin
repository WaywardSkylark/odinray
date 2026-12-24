// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II item class names and reverse lookup.
package quake2

import "src:games/quake"
import "src:scene"

// Quake II pickup class names, one per scene.Item_Kind. Kinds Quake II lacks use the closest
// pickup: lightning gun uses the hyperblaster and plasma gun uses the BFG; lightning and BFG ammo
// are cells, regeneration and the medkit are adrenaline, invisibility is invulnerability. Haste,
// flight and the personal teleporter have none (an empty name: left out of the level).
ITEM_CLASSNAMES := [scene.Item_Kind]string{
	.Health = "item_health",
	.Mega_Health = "item_health_mega",
	.Armor = "item_armor_jacket",
	.Heavy_Armor = "item_armor_body",
	.Shotgun = "weapon_shotgun",
	.Machine_Gun = "weapon_machinegun",
	.Grenade_Launcher = "weapon_grenadelauncher",
	.Rocket_Launcher = "weapon_rocketlauncher",
	.Lightning_Gun = "weapon_hyperblaster",
	.Railgun = "weapon_railgun",
	.Plasma_Gun = "weapon_bfg",
	.Shells = "ammo_shells",
	.Bullets = "ammo_bullets",
	.Grenades = "ammo_grenades",
	.Rockets = "ammo_rockets",
	.Cells = "ammo_cells",
	.Slugs = "ammo_slugs",
	.Small_Health = "item_health_small",
	.Large_Health = "item_health_large",
	.Armor_Shard = "item_armor_shard",
	.BFG = "weapon_bfg",
	.Lightning_Ammo = "ammo_cells",
	.BFG_Ammo = "ammo_cells",
	.Quad_Damage = "item_quad",
	.Haste = "",
	.Regeneration = "item_adrenaline",
	.Invisibility = "item_invulnerability",
	.Battle_Suit = "item_enviro",
	.Flight = "",
	.Medkit = "item_adrenaline",
	.Personal_Teleporter = "",
}

item_classname :: proc(kind: scene.Item_Kind) -> string {
	return ITEM_CLASSNAMES[kind]
}

item_kind_for_classname :: proc(classname: string) -> (scene.Item_Kind, bool) {
	return quake.item_kind_in_table(&ITEM_CLASSNAMES, classname)
}

@(private)
@(init)
register_items :: proc "contextless" () {
	quake.register_item_table(.Quake2, &ITEM_CLASSNAMES)
}
