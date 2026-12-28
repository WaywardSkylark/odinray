// SPDX-License-Identifier: GPL-2.0-or-later
// The game items one game has, under that game's own names, in five groups. An entry stands for
// one pickup the export writes: kinds that share a pickup in that game are one entry, and kinds
// the game has none for are not listed.
package main

import "core:strings"
import "src:games/quake"
import "src:scene"

Item_Group :: enum { Health, Armour, Weapons, Ammo, Power_ups }
ITEM_GROUP_NAMES := [Item_Group]string{.Health = "Health", .Armour = "Armour", .Weapons = "Weapons", .Ammo = "Ammo", .Power_ups = "Power-ups"}

Game_Item :: struct {
	kind: scene.Item_Kind,
	name: string,
}

item_group :: proc(kind: scene.Item_Kind) -> Item_Group {
	switch kind {
	case .Health, .Mega_Health, .Small_Health, .Large_Health:
		return .Health
	case .Armor, .Heavy_Armor, .Armor_Shard:
		return .Armour
	case .Shotgun, .Machine_Gun, .Grenade_Launcher, .Rocket_Launcher, .Lightning_Gun, .Railgun, .Plasma_Gun, .BFG:
		return .Weapons
	case .Shells, .Bullets, .Grenades, .Rockets, .Cells, .Slugs, .Lightning_Ammo, .BFG_Ammo:
		return .Ammo
	case .Quad_Damage, .Haste, .Regeneration, .Invisibility, .Battle_Suit, .Flight, .Medkit, .Personal_Teleporter:
		return .Power_ups
	}
	return .Health
}

// The item table a Level drawer game (GAME_Q1 ...) writes from; OpenArena uses Quake III's.
item_game_for_index :: proc(index: int) -> quake.Item_Game {
	switch index {
	case GAME_Q2:          return .Quake2
	case GAME_Q3, GAME_OA, GAME_BOXER: return .Quake3
	case GAME_UT99:        return .UT99
	case GAME_UT2004:      return .UT2004
	}
	return .Quake1
}

// The game's items in a group, in the drawer's order (smallest health first, and so on), written
// into buf. Each pickup once, in the group of the first kind (in that order) that writes it.
game_items :: proc(game_index: int, group: Item_Group, buf: []Game_Item) -> []Game_Item {
	game := item_game_for_index(game_index)
	table := quake.item_table_for_game(game)
	n := 0
	kinds := ITEM_KINDS
	outer: for kind in kinds {
		if item_group(kind) != group || n >= len(buf) do continue
		class := table[kind] if table != nil else ""
		if class == "" do continue
		// a pickup shared by several kinds is listed once, with the first of them (in any group)
		for k in kinds {
			if k == kind do break
			if strings.equal_fold(table[k], class) do continue outer
		}
		buf[n] = {kind = kind, name = item_game_name(game_index, kind)}
		n += 1
	}
	return buf[:n]
}

// What the game calls the pickup a kind becomes there (the export's class), or odinray's own name
// when this list has none.
item_game_name :: proc(game_index: int, kind: scene.Item_Kind) -> string {
	game := item_game_for_index(game_index)
	table := quake.item_table_for_game(game)
	class := strings.to_lower(table[kind] if table != nil else "", context.temp_allocator)
	name := ""
	switch game {
	case .Quake1:
		switch class {
		case "item_health":                 name = "Health"
		case "item_armor1":                 name = "Green Armor"
		case "item_armorinv":               name = "Red Armor"
		case "weapon_supershotgun":         name = "Super Shotgun"
		case "weapon_nailgun":              name = "Nailgun"
		case "weapon_supernailgun":         name = "Super Nailgun"
		case "weapon_grenadelauncher":      name = "Grenade Launcher"
		case "weapon_rocketlauncher":       name = "Rocket Launcher"
		case "weapon_lightning":            name = "Thunderbolt"
		case "item_shells":                 name = "Shells"
		case "item_spikes":                 name = "Nails"
		case "item_rockets":                name = "Rockets"
		case "item_cells":                  name = "Cells"
		case "item_artifact_super_damage":  name = "Quad Damage"
		case "item_artifact_invisibility":  name = "Ring of Shadows"
		case "item_artifact_envirosuit":    name = "Biosuit"
		}
	case .Quake2:
		switch class {
		case "item_health":            name = "Medkit"
		case "item_health_mega":       name = "Mega Health"
		case "item_health_small":      name = "Stimpack"
		case "item_health_large":      name = "Large Medkit"
		case "item_armor_jacket":      name = "Jacket Armor"
		case "item_armor_body":        name = "Body Armor"
		case "item_armor_shard":       name = "Armor Shard"
		case "weapon_shotgun":         name = "Shotgun"
		case "weapon_machinegun":      name = "Machinegun"
		case "weapon_grenadelauncher": name = "Grenade Launcher"
		case "weapon_rocketlauncher":  name = "Rocket Launcher"
		case "weapon_hyperblaster":    name = "HyperBlaster"
		case "weapon_railgun":         name = "Railgun"
		case "weapon_bfg":             name = "BFG10K"
		case "ammo_shells":            name = "Shells"
		case "ammo_bullets":           name = "Bullets"
		case "ammo_grenades":          name = "Grenades"
		case "ammo_rockets":           name = "Rockets"
		case "ammo_cells":             name = "Cells"
		case "ammo_slugs":             name = "Slugs"
		case "item_quad":              name = "Quad Damage"
		case "item_adrenaline":        name = "Adrenaline"
		case "item_invulnerability":   name = "Invulnerability"
		case "item_enviro":            name = "Environment Suit"
		}
	case .Quake3:
		switch class {
		case "item_health_small":   name = "5 Health"
		case "item_health":         name = "25 Health"
		case "item_health_large":   name = "50 Health"
		case "item_health_mega":    name = "Mega Health"
		case "item_armor_shard":    name = "Armor Shard"
		case "item_armor_combat":   name = "Combat Armor"
		case "item_armor_body":     name = "Heavy Armor"
		case "weapon_shotgun":      name = "Shotgun"
		case "weapon_machinegun":   name = "Machinegun"
		case "weapon_grenadelauncher": name = "Grenade Launcher"
		case "weapon_rocketlauncher": name = "Rocket Launcher"
		case "weapon_lightning":    name = "Lightning Gun"
		case "weapon_railgun":      name = "Railgun"
		case "weapon_plasma":       name = "Plasma Gun"
		case "weapon_bfg":          name = "BFG10K"
		case "ammo_shells":         name = "Shells"
		case "ammo_bullets":        name = "Bullets"
		case "ammo_grenades":       name = "Grenades"
		case "ammo_rockets":        name = "Rockets"
		case "ammo_lightning":      name = "Lightning"
		case "ammo_cells":          name = "Cells"
		case "ammo_slugs":          name = "Slugs"
		case "ammo_bfg":            name = "BFG Ammo"
		case "item_quad":           name = "Quad Damage"
		case "item_haste":          name = "Haste"
		case "item_regen":          name = "Regeneration"
		case "item_invis":          name = "Invisibility"
		case "item_enviro":         name = "Battle Suit"
		case "item_flight":         name = "Flight"
		case "holdable_medkit":     name = "Medkit"
		case "holdable_teleporter": name = "Personal Teleporter"
		}
	case .UT99:
		switch class {
		case "healthvial":      name = "Health Vial"
		case "medbox":          name = "Health Pack"
		case "healthpack":      name = "Big Keg o' Health"
		case "thighpads":       name = "Thigh Pads"
		case "armor2":          name = "Body Armor"
		case "ut_flakcannon":   name = "Flak Cannon"
		case "minigun2":        name = "Minigun"
		case "ut_biorifle":     name = "GES Bio Rifle"
		case "ut_eightball":    name = "Rocket Launcher"
		case "pulsegun":        name = "Pulse Gun"
		case "shockrifle":      name = "Shock Rifle"
		case "warheadlauncher": name = "Redeemer"
		case "flakammo":        name = "Flak Shells"
		case "miniammo":        name = "Large Bullets"
		case "bioammo":         name = "Biosludge Ammo"
		case "rocketpack":      name = "Rocket Pack"
		case "pammo":           name = "Pulse Cell"
		case "shockcore":       name = "Shock Core"
		case "warheadammo":     name = "Redeemer Missile"
		case "udamage":         name = "Damage Amplifier"
		case "ut_invisibility": name = "Invisibility"
		case "ut_shieldbelt":   name = "Shield Belt"
		case "ut_jumpboots":    name = "Jump Boots"
		}
	case .UT2004:
		switch class {
		case "minihealthpack":       name = "Health Vial"
		case "healthpack":           name = "Health Pack"
		case "superhealthpack":      name = "Big Keg o' Health"
		case "shieldpack":           name = "Shield Pack"
		case "supershieldpack":      name = "Super Shield Pack"
		case "flakcannonpickup":     name = "Flak Cannon"
		case "minigunpickup":        name = "Minigun"
		case "bioriflepickup":       name = "Bio-Rifle"
		case "rocketlauncherpickup": name = "Rocket Launcher"
		case "linkgunpickup":        name = "Link Gun"
		case "shockriflepickup":     name = "Shock Rifle"
		case "redeemerpickup":       name = "Redeemer"
		case "flakammopickup":       name = "Flak Shells"
		case "minigunammopickup":    name = "Minigun Bullets"
		case "bioammopickup":        name = "Bio-Rifle Ammo"
		case "rocketammopickup":     name = "Rocket Pack"
		case "linkammopickup":       name = "Link Ammo"
		case "shockammopickup":      name = "Shock Core"
		case "udamagepack":          name = "Double Damage"
		case "adrenalinepickup":     name = "Adrenaline"
		}
	}
	return name if name != "" else scene.item_display_name(kind)
}

// The Shape drawer's Kind list for an item: every pickup the game has, group by group, and which
// one the item is now (the entry that writes the same pickup). An item the game has none for is
// listed first under odinray's own name, so the list still shows what it is.
item_kind_choices :: proc(game_index: int, now: scene.Item_Kind) -> (items: []Game_Item, current: int) {
	out := make([dynamic]Game_Item, 0, len(scene.Item_Kind) + 1, context.temp_allocator)
	buf: [len(scene.Item_Kind)]Game_Item
	for group in Item_Group do append(&out, ..game_items(game_index, group, buf[:]))
	table := quake.item_table_for_game(item_game_for_index(game_index))
	class := table[now] if table != nil else ""
	for it, i in out do if it.kind == now || (class != "" && strings.equal_fold(table[it.kind], class)) do return out[:], i
	inject_at(&out, 0, Game_Item{kind = now, name = scene.item_display_name(now)})
	return out[:], 0
}
