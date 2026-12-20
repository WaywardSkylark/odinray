// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III Arena / OpenArena item class names and reverse lookup.
package quake3

import "src:games/quake"
import "src:scene"

// Quake III pickup class names, one per scene.Item_Kind; OpenArena has the same pickups and
// uses this same table.
ITEM_CLASSNAMES := [scene.Item_Kind]string{
	.Health = "item_health",
	.Mega_Health = "item_health_mega",
	.Armor = "item_armor_combat",
	.Heavy_Armor = "item_armor_body",
	.Shotgun = "weapon_shotgun",
	.Machine_Gun = "weapon_machinegun",
	.Grenade_Launcher = "weapon_grenadelauncher",
	.Rocket_Launcher = "weapon_rocketlauncher",
	.Lightning_Gun = "weapon_lightning",
	.Railgun = "weapon_railgun",
	.Plasma_Gun = "weapon_plasma",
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
	.Lightning_Ammo = "ammo_lightning",
	.BFG_Ammo = "ammo_bfg",
	.Quad_Damage = "item_quad",
	.Haste = "item_haste",
	.Regeneration = "item_regen",
	.Invisibility = "item_invis",
	.Battle_Suit = "item_enviro",
	.Flight = "item_flight",
	.Medkit = "holdable_medkit",
	.Personal_Teleporter = "holdable_teleporter",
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
	quake.register_item_table(.Quake3, &ITEM_CLASSNAMES)
}
