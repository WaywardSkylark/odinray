// SPDX-License-Identifier: GPL-2.0-or-later
// Unreal Tournament (UT99) and UT2004 pickup classes, one per scene.Item_Kind. Kinds a game
// lacks use the closest pickup, as the Quake tables do; "" means none (left out of the level).
package unreal

import "core:strings"
import "src:games/quake"
import "src:scene"

// UT99: the shotgun is the flak cannon, grenades the bio rifle, the railgun the shock rifle,
// lightning and plasma the pulse gun, the BFG the redeemer; armour is thigh pads and body armour.
UT99_CLASSES := [scene.Item_Kind]string{
	.Health = "MedBox",
	.Mega_Health = "HealthPack",
	.Armor = "ThighPads",
	.Heavy_Armor = "Armor2",
	.Shotgun = "UT_FlakCannon",
	.Machine_Gun = "minigun2",
	.Grenade_Launcher = "ut_biorifle",
	.Rocket_Launcher = "UT_Eightball",
	.Lightning_Gun = "PulseGun",
	.Railgun = "ShockRifle",
	.Plasma_Gun = "PulseGun",
	.Shells = "FlakAmmo",
	.Bullets = "Miniammo",
	.Grenades = "BioAmmo",
	.Rockets = "RocketPack",
	.Cells = "PAmmo",
	.Slugs = "ShockCore",
	.Small_Health = "HealthVial",
	.Large_Health = "MedBox",
	.Armor_Shard = "ThighPads",
	.BFG = "WarheadLauncher",
	.Lightning_Ammo = "PAmmo",
	.BFG_Ammo = "WarheadAmmo",
	.Quad_Damage = "UDamage",
	.Haste = "",
	.Regeneration = "HealthPack",
	.Invisibility = "UT_invisibility",
	.Battle_Suit = "UT_ShieldBelt",
	.Flight = "UT_JumpBoots",
	.Medkit = "MedBox",
	.Personal_Teleporter = "",
}

// UT2004: as UT99 with its own names; the link gun stands for lightning and plasma, adrenaline
// for regeneration and invisibility (both are adrenaline combos there).
UT2004_CLASSES := [scene.Item_Kind]string{
	.Health = "HealthPack",
	.Mega_Health = "SuperHealthPack",
	.Armor = "ShieldPack",
	.Heavy_Armor = "SuperShieldPack",
	.Shotgun = "FlakCannonPickup",
	.Machine_Gun = "MinigunPickup",
	.Grenade_Launcher = "BioRiflePickup",
	.Rocket_Launcher = "RocketLauncherPickup",
	.Lightning_Gun = "LinkGunPickup",
	.Railgun = "ShockRiflePickup",
	.Plasma_Gun = "LinkGunPickup",
	.Shells = "FlakAmmoPickup",
	.Bullets = "MinigunAmmoPickup",
	.Grenades = "BioAmmoPickup",
	.Rockets = "RocketAmmoPickup",
	.Cells = "LinkAmmoPickup",
	.Slugs = "ShockAmmoPickup",
	.Small_Health = "MiniHealthPack",
	.Large_Health = "HealthPack",
	.Armor_Shard = "ShieldPack",
	.BFG = "RedeemerPickup",
	.Lightning_Ammo = "LinkAmmoPickup",
	.BFG_Ammo = "",
	.Quad_Damage = "UDamagePack",
	.Haste = "",
	.Regeneration = "AdrenalinePickup",
	.Invisibility = "AdrenalinePickup",
	.Battle_Suit = "SuperShieldPack",
	.Flight = "",
	.Medkit = "HealthPack",
	.Personal_Teleporter = "",
}

// The class a game places for an item kind; "" when it has none.
item_class :: proc(game: quake.Item_Game, kind: scene.Item_Kind) -> string {
	table := quake.item_table_for_game(game)
	return table[kind] if table != nil else ""
}

// The item kind of a class, bare ("HealthPack") or with its package ("XPickups.HealthPack"),
// from the game's own table and then the other one. The game matters: HealthPack is the big
// +100 keg in UT99 and the plain +25 pack in UT2004.
item_kind_for_class :: proc(name: string, game := quake.Item_Game.UT99) -> (scene.Item_Kind, bool) {
	class := name[strings.last_index_byte(name, '.') + 1:]
	other := quake.Item_Game.UT99 if game == .UT2004 else .UT2004
	if kind, ok := quake.item_kind_for_game_classname(game, class); ok do return kind, true
	if kind, ok := quake.item_kind_for_game_classname(other, class); ok do return kind, true
	for alias in UT99_ALIASES do if strings.equal_fold(alias.class, class) do return alias.kind, true
	return {}, false
}

// Pickup classes stock UT99 maps place that the tables above do not write: UT99's own sniper
// rifle, ripper and enforcer with their ammo, and older Unreal pickups still in some maps.
// Read only; an export writes the one class per kind above.
UT99_ALIASES := [?]struct { class: string, kind: scene.Item_Kind }{
	{"SniperRifle", .Railgun},
	{"BulletBox", .Slugs},
	{"RifleShell", .Slugs},
	{"ripper", .Plasma_Gun},
	{"BladeHopper", .Cells},
	{"RazorAmmo", .Cells},
	{"enforcer", .Machine_Gun},
	{"EClip", .Bullets},
	{"ShellBox", .Bullets},
	{"ShieldBelt", .Battle_Suit},
	{"Armor", .Heavy_Armor},
	{"Invisibility", .Invisibility},
	{"FlakBox", .Shells},
	{"RocketCan", .Rockets},
	{"Eightball", .Rocket_Launcher},
	{"GESBioRifle", .Grenade_Launcher},
	{"Bandages", .Small_Health},
}

@(private)
@(init)
register_items :: proc "contextless" () {
	quake.register_item_table(.UT99, &UT99_CLASSES)
	quake.register_item_table(.UT2004, &UT2004_CLASSES)
}
