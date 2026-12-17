// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II item class names and reverse lookup.
package quake2

import "src:games/quake"
import "src:scene"

// Quake II pickup class names, one per scene.Item_Kind. Kinds Quake II lacks use the closest
// pickup: lightning gun uses the hyperblaster and plasma gun uses the BFG.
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
	.Shells = "item_shells",
	.Bullets = "item_bullets",
	.Grenades = "item_grenades",
	.Rockets = "item_rockets",
	.Cells = "item_cells",
	.Slugs = "item_slugs",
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
