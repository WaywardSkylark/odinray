// SPDX-License-Identifier: GPL-2.0-or-later
// Where each game keeps the model of a pickup, by the pickup's class: the names its own files have.
package games

import "core:strings"

@(private = "file")
Item_Model :: struct { class, path: string }

// Health and ammo are small levels in Quake; the number after # is a model's skin.
@(private = "file", rodata)
Q1 := [?]Item_Model{
	{"item_health", "maps/b_bh25.bsp"},
	{"item_armor1", "progs/armor.mdl"},
	{"item_armorInv", "progs/armor.mdl#2"},
	{"weapon_shotgun", "progs/g_shot.mdl"},
	{"weapon_nailgun", "progs/g_nail.mdl"},
	{"weapon_supernailgun", "progs/g_nail2.mdl"},
	{"weapon_grenadelauncher", "progs/g_rock.mdl"},
	{"weapon_rocketlauncher", "progs/g_rock2.mdl"},
	{"weapon_lightning", "progs/g_light.mdl"},
	{"item_shells", "maps/b_shell0.bsp"},
	{"item_spikes", "maps/b_nail0.bsp"},
	{"item_rockets", "maps/b_rock0.bsp"},
	{"item_cells", "maps/b_batt0.bsp"},
	{"item_artifact_super_damage", "progs/quaddama.mdl"},
	{"item_artifact_invisibility", "progs/invisibl.mdl"},
	{"item_artifact_envirosuit", "progs/suit.mdl"},
}

@(private = "file", rodata)
Q2 := [?]Item_Model{
	{"item_health", "models/items/healing/medium/tris.md2"},
	{"item_health_small", "models/items/healing/stimpack/tris.md2"},
	{"item_health_large", "models/items/healing/large/tris.md2"},
	{"item_health_mega", "models/items/mega_h/tris.md2"},
	{"item_armor_jacket", "models/items/armor/jacket/tris.md2"},
	{"item_armor_body", "models/items/armor/body/tris.md2"},
	{"item_armor_shard", "models/items/armor/shard/tris.md2"},
	{"weapon_shotgun", "models/weapons/g_shotg/tris.md2"},
	{"weapon_machinegun", "models/weapons/g_machn/tris.md2"},
	{"weapon_grenadelauncher", "models/weapons/g_launch/tris.md2"},
	{"weapon_rocketlauncher", "models/weapons/g_rocket/tris.md2"},
	{"weapon_hyperblaster", "models/weapons/g_hyperb/tris.md2"},
	{"weapon_railgun", "models/weapons/g_rail/tris.md2"},
	{"weapon_bfg", "models/weapons/g_bfg/tris.md2"},
	{"item_shells", "models/items/ammo/shells/medium/tris.md2"},
	{"item_bullets", "models/items/ammo/bullets/medium/tris.md2"},
	{"item_grenades", "models/items/ammo/grenades/medium/tris.md2"},
	{"item_rockets", "models/items/ammo/rockets/medium/tris.md2"},
	{"item_cells", "models/items/ammo/cells/medium/tris.md2"},
	{"item_slugs", "models/items/ammo/slugs/medium/tris.md2"},
	{"item_quad", "models/items/quaddama/tris.md2"},
	{"item_adrenaline", "models/items/adrenal/tris.md2"},
	{"item_invulnerability", "models/items/invulner/tris.md2"},
	{"item_enviro", "models/items/enviro/tris.md2"},
}

// OpenArena's files have Quake III's names. shortcut: a pickup made of several models is its main one
// (health is the cross without its ball, a gun has no barrel of its own); list them all to add the rest.
@(private = "file", rodata)
Q3 := [?]Item_Model{
	{"item_health_small", "models/powerups/health/small_cross.md3"},
	{"item_health", "models/powerups/health/medium_cross.md3"},
	{"item_health_large", "models/powerups/health/large_cross.md3"},
	{"item_health_mega", "models/powerups/health/mega_cross.md3"},
	{"item_armor_shard", "models/powerups/armor/shard.md3"},
	{"item_armor_combat", "models/powerups/armor/armor_yel.md3"},
	{"item_armor_body", "models/powerups/armor/armor_red.md3"},
	{"weapon_shotgun", "models/weapons2/shotgun/shotgun.md3"},
	{"weapon_machinegun", "models/weapons2/machinegun/machinegun.md3"},
	{"weapon_grenadelauncher", "models/weapons2/grenadel/grenadel.md3"},
	{"weapon_rocketlauncher", "models/weapons2/rocketl/rocketl.md3"},
	{"weapon_lightning", "models/weapons2/lightning/lightning.md3"},
	{"weapon_railgun", "models/weapons2/railgun/railgun.md3"},
	{"weapon_plasma", "models/weapons2/plasma/plasma.md3"},
	{"weapon_bfg", "models/weapons2/bfg/bfg.md3"},
	{"ammo_shells", "models/powerups/ammo/shotgunam.md3"},
	{"ammo_bullets", "models/powerups/ammo/machinegunam.md3"},
	{"ammo_grenades", "models/powerups/ammo/grenadeam.md3"},
	{"ammo_rockets", "models/powerups/ammo/rocketam.md3"},
	{"ammo_lightning", "models/powerups/ammo/lightningam.md3"},
	{"ammo_cells", "models/powerups/ammo/plasmaam.md3"},
	{"ammo_slugs", "models/powerups/ammo/railgunam.md3"},
	{"ammo_bfg", "models/powerups/ammo/bfgam.md3"},
	{"item_quad", "models/powerups/instant/quad.md3"},
	{"item_haste", "models/powerups/instant/haste.md3"},
	{"item_regen", "models/powerups/instant/regen.md3"},
	{"item_invis", "models/powerups/instant/invis.md3"},
	{"item_enviro", "models/powerups/instant/enviro.md3"},
	{"item_flight", "models/powerups/instant/flight.md3"},
	{"holdable_medkit", "models/powerups/holdable/medkit.md3"},
	{"holdable_teleporter", "models/powerups/holdable/teleporter.md3"},
}

@(private = "file", rodata)
UT2004 := [?]Item_Model{
	{"MiniHealthPack", "StaticMeshes/XGame_StaticMeshes.usx#MiniHealth2"},
	{"HealthPack", "StaticMeshes/E_Pickups.usx#Health.MidHealth"},
	{"SuperHealthPack", "StaticMeshes/E_Pickups.usx#Health.SuperKeg"},
	{"ShieldPack", "StaticMeshes/E_Pickups.usx#General.RegShield"},
	{"SuperShieldPack", "StaticMeshes/E_Pickups.usx#General.SuperShield"},
	{"UDamagePack", "StaticMeshes/E_Pickups.usx#General.Udamage"},
	{"FlakCannonPickup", "StaticMeshes/WeaponStaticMesh.usx#FlakCannonPickup"},
	{"MinigunPickup", "StaticMeshes/WeaponStaticMesh.usx#MinigunPickup"},
	{"BioRiflePickup", "StaticMeshes/WeaponStaticMesh.usx#BioRiflePickup"},
	{"RocketLauncherPickup", "StaticMeshes/WeaponStaticMesh.usx#RocketLauncherPickup"},
	{"RedeemerPickup", "StaticMeshes/WeaponStaticMesh.usx#RedeemerPickup"},
	{"LinkGunPickup", "StaticMeshes/NewWeaponPickups.usx#LinkPickupSM"},
	{"ShockRiflePickup", "StaticMeshes/NewWeaponPickups.usx#ShockPickupSM"},
	{"FlakAmmoPickup", "StaticMeshes/WeaponStaticMesh.usx#FlakAmmoPickup"},
	{"MinigunAmmoPickup", "StaticMeshes/WeaponStaticMesh.usx#MinigunAmmoPickup"},
	{"BioAmmoPickup", "StaticMeshes/WeaponStaticMesh.usx#BioAmmoPickup"},
	{"RocketAmmoPickup", "StaticMeshes/WeaponStaticMesh.usx#RocketAmmoPickup"},
	{"LinkAmmoPickup", "StaticMeshes/WeaponStaticMesh.usx#LinkAmmoPickup"},
	{"ShockAmmoPickup", "StaticMeshes/WeaponStaticMesh.usx#ShockAmmoPickup"},
}

// The name a scene keeps for the model of a game's pickup; the caller owns it. "": odinray knows none.
item_model :: proc(code, class: string) -> string {
	table: []Item_Model
	switch code {
	case "q1":       table = Q1[:]
	case "q2":       table = Q2[:]
	case "q3", "oa": table = Q3[:]
	case "ut2004":   table = UT2004[:]
	}
	for m in table do if strings.equal_fold(m.class, class) do return ref(code, m.path)
	return ""
}
