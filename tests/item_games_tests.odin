// SPDX-License-Identifier: GPL-2.0-or-later
// Game item class names: per-game tables, map export/import, BSP entity import and compilers.
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:scene"

@(private="file")
item_games_all := [?]scene.Item_Kind{
	.Health, .Mega_Health, .Armor, .Heavy_Armor,
	.Shotgun, .Machine_Gun, .Grenade_Launcher, .Rocket_Launcher,
	.Lightning_Gun, .Railgun, .Plasma_Gun,
	.Shells, .Bullets, .Grenades, .Rockets, .Cells, .Slugs,
}

@(private="file")
item_games_near :: proc(a, b: scene.Vec3, eps: f32 = 1e-3) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(private="file")
item_games_classname :: proc(game: string, kind: scene.Item_Kind) -> string {
	switch game {
	case "q1": return quake.item_classname(kind)
	case "q2": return quake2.item_classname(kind)
	case "q3", "oa": return quake3.item_classname(kind)
	}
	return ""
}

@(private="file")
item_games_reverse :: proc(game: string, classname: string) -> (kind: scene.Item_Kind, ok: bool) {
	switch game {
	case "q1": return quake.item_kind_for_classname(classname)
	case "q2": return quake2.item_kind_for_classname(classname)
	case "q3", "oa": return quake3.item_kind_for_classname(classname)
	}
	return
}

@(private="file")
item_games_scene_with_items :: proc(s: ^scene.Scene) {
	mat := scene.add_material(s, scene.Material{color = {0.7, 0.35, 0.25}, roughness = 1})
	for kind, i in item_games_all {
		position := scene.Vec3{f32(i) * 0.5 - 4, 0.75, f32(i % 3) * 0.5 - 0.5}
		scene.add_node(s, scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), position, mat)
	}
}

@(private="file")
item_games_compiler_scene :: proc(s: ^scene.Scene) {
	ground := scene.add_material(s, scene.Material{color = {0.45, 0.5, 0.35}, roughness = 1})
	lamp := scene.add_material(s, scene.Material{color = {1, 0.8, 0.5}, roughness = 0.5, emission = {1.5, 1.0, 0.5}})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, ground)
	scene.add_node(s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {3, 2, 0}, lamp)
	scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {1, 0.75, -2}, ground)
	for kind, i in item_games_all {
		x := (f32(i) - 8) * 0.3
		z := f32(-1.5) if i % 2 == 0 else f32(1.5)
		scene.add_node(s, scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), {x, 0.75, z}, ground)
	}
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = 0.785}
	s.sky.top = {0.3, 0.5, 0.9}
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
}

@(test)
item_games_tables_and_map_export_cover_every_kind :: proc(t: ^testing.T) {
	testing.expect(t, quake.item_classname(.Railgun) == "weapon_supernailgun", "Quake 1 falls back to the super nailgun for the railgun")
	testing.expect(t, quake2.item_classname(.Lightning_Gun) == "weapon_hyperblaster", "Quake II falls back to the hyperblaster for the lightning gun")
	testing.expect(t, quake2.item_classname(.Plasma_Gun) == "weapon_bfg", "Quake II falls back to the BFG for the plasma gun")
	testing.expect(t, quake3.item_classname(.Plasma_Gun) == "weapon_plasma", "Quake III / OpenArena use weapon_plasma")
	testing.expect(t, quake3.item_classname(.Lightning_Gun) == "weapon_lightning", "Quake III / OpenArena use weapon_lightning")

	for kind in item_games_all {
		testing.expectf(t, quake.item_classname(kind) != "", "Quake 1 has a class for %v", kind)
		testing.expectf(t, quake2.item_classname(kind) != "", "Quake II has a class for %v", kind)
		testing.expectf(t, quake3.item_classname(kind) != "", "Quake III / OpenArena has a class for %v", kind)
	}

	s: scene.Scene
	defer scene.destroy(&s)
	item_games_scene_with_items(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.items) == len(item_games_all), "scene describes all items: %d", len(lvl.items))

	q1 := quake.build_map(&lvl, "")
	defer delete(q1.text)
	testing.expectf(t, q1.items == len(item_games_all), "Quake 1 map writes every item: %d", q1.items)
	for kind in item_games_all {
		want := fmt.tprintf("\"classname\" \"%s\"", quake.item_classname(kind))
		testing.expectf(t, strings.contains(q1.text, want), "Quake 1 map contains %s", want)
	}

	q2 := quake2.build_map(&lvl)
	defer delete(q2.text)
	testing.expectf(t, q2.items == len(item_games_all), "Quake II map writes every item: %d", q2.items)
	for kind in item_games_all {
		want := fmt.tprintf("\"classname\" \"%s\"", quake2.item_classname(kind))
		testing.expectf(t, strings.contains(q2.text, want), "Quake II map contains %s", want)
	}

	q3 := quake3.build_map(&lvl)
	defer delete(q3.text)
	testing.expectf(t, q3.items == len(item_games_all), "Quake III / OpenArena map writes every item: %d", q3.items)
	for kind in item_games_all {
		want := fmt.tprintf("\"classname\" \"%s\"", quake3.item_classname(kind))
		testing.expectf(t, strings.contains(q3.text, want), "Quake III / OpenArena map contains %s", want)
	}

	// Each game's own map text imports back through the matching table and keeps origin conversion.
	item_games_check_map_import(t, q1.text, "q1", &lvl)
	item_games_check_map_import(t, q2.text, "q2", &lvl)
	item_games_check_map_import(t, q3.text, "q3", &lvl)
}

@(private="file")
item_games_check_map_import :: proc(t: ^testing.T, map_text, game: string, lvl: ^levels.Level) {
	imp, summary, ok, msg := quake.read_map_level(transmute([]u8)map_text)
	defer delete(summary)
	defer if msg != "" do delete(msg)
	if !testing.expectf(t, ok, "%s map imports: %s", game, msg) do return
	defer levels.destroy_imported_level(&imp)
	testing.expectf(t, len(imp.items) == len(lvl.items), "%s map imports all items: got %d want %d", game, len(imp.items), len(lvl.items))
	if len(imp.items) != len(lvl.items) do return
	for it, i in imp.items {
		src := lvl.items[i]
		want_kind, rok := item_games_reverse(game, item_games_classname(game, src.kind))
		testing.expectf(t, rok && it.kind == want_kind, "%s item %d maps %s back to %v, got %v", game, i, item_games_classname(game, src.kind), want_kind, it.kind)
		testing.expectf(t, item_games_near(it.position, src.position, 0.01), "%s item %d keeps its position: %v vs %v", game, i, it.position, src.position)
	}
}

@(test)
item_games_reverse_lookup_first_match_wins :: proc(t: ^testing.T) {
	for game in ([?]string{"q1", "q2", "q3", "oa"}) {
		for kind in item_games_all {
			class := item_games_classname(game, kind)
			got, ok := item_games_reverse(game, class)
			first := scene.Item_Kind.Health
			found := false
			for candidate in item_games_all {
				if item_games_classname(game, candidate) == class {
					first = candidate
					found = true
					break
				}
			}
			testing.expectf(t, ok && found && got == first, "%s reverse lookup of %s gives %v, want first match %v", game, class, got, first)
		}
		_, unknown := item_games_reverse(game, "not_a_pickup")
		testing.expectf(t, !unknown, "%s ignores an unknown pickup class", game)
	}

	// Quake 1 shares class names where it has no matching pickup; the first enum kind wins.
	got_health, health_ok := quake.item_kind_for_classname("ITEM_HEALTH")
	testing.expect(t, health_ok && got_health == .Health, "Quake 1 health reverse lookup is case-insensitive")
	got_spikes, spikes_ok := quake.item_kind_for_classname("item_spikes")
	testing.expect(t, spikes_ok && got_spikes == .Bullets, "Quake 1 spikes reverse to bullets first")
	got_rockets, rockets_ok := quake.item_kind_for_classname("item_rockets")
	testing.expect(t, rockets_ok && got_rockets == .Grenades, "Quake 1 rockets reverse to grenades first")
	got_supernog, super_ok := quake.item_kind_for_classname("weapon_supernailgun")
	testing.expect(t, super_ok && got_supernog == .Railgun, "Quake 1 super nailgun maps back to railgun")

	got_q2_lightning, q2_lightning_ok := quake2.item_kind_for_classname("weapon_hyperblaster")
	testing.expect(t, q2_lightning_ok && got_q2_lightning == .Lightning_Gun, "Quake II hyperblaster maps back to lightning gun")
	got_q2_plasma, q2_plasma_ok := quake2.item_kind_for_classname("weapon_bfg")
	testing.expect(t, q2_plasma_ok && got_q2_plasma == .Plasma_Gun, "Quake II BFG maps back to plasma gun")
	got_q3_plasma, q3_plasma_ok := quake3.item_kind_for_classname("weapon_plasma")
	testing.expect(t, q3_plasma_ok && got_q3_plasma == .Plasma_Gun, "Quake III plasma maps back to plasma gun")
}

@(private="file")
item_games_entity_lump :: proc(game: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for kind, i in item_games_all {
		pos := scene.Vec3{f32(i) - 8, 1, 0}
		q := quake.to_quake(pos)
		fmt.sbprintf(&b, "{\n\"classname\" \"%s\"\n\"origin\" \"%d %d %d\"\n}\n",
			item_games_classname(game, kind), int(q.x), int(q.y), int(q.z))
	}
	return strings.to_string(b)
}

@(private="file")
item_games_bsp_with_entities :: proc(game, entity_text: string) -> []u8 {
	lump_count := 15 if game == "q1" else (19 if game == "q2" else 17)
	header_size := (4 if game == "q1" else 8) + lump_count * 8
	ents := transmute([]u8)entity_text
	buf := make([dynamic]u8, 0, header_size + len(ents), context.temp_allocator)
	if game == "q1" {
		quake.append_le32(&buf, 29)
	} else {
		append(&buf, 'I', 'B', 'S', 'P')
		quake.append_le32(&buf, 38 if game == "q2" else 46)
	}
	for i in 0 ..< lump_count {
		if i == 0 {
			quake.append_le32(&buf, u32(header_size))
			quake.append_le32(&buf, u32(len(ents)))
		} else {
			quake.append_le32(&buf, 0)
			quake.append_le32(&buf, 0)
		}
	}
	append(&buf, ..ents)
	return buf[:]
}

@(test)
item_games_bsp_readers_collect_items :: proc(t: ^testing.T) {
	for game in ([?]string{"q1", "q2", "q3"}) {
		ents := item_games_entity_lump(game)
		data := item_games_bsp_with_entities(game, ents)
		imp: levels.Imported_Level
		ok: bool
		msg: string
		switch game {
		case "q1": imp, ok, msg = quake.read_bsp_level(data, "")
		case "q2": imp, ok, msg = quake2.read_bsp_level(data, "")
		case "q3": imp, ok, msg = quake3.read_bsp_level(data, "")
		}
		if !testing.expectf(t, ok, "%s BSP entity lump reads: %s", game, msg) {
			if msg != "" do delete(msg)
			levels.destroy_imported_level(&imp)
			continue
		}
		if msg != "" do delete(msg)
		testing.expectf(t, len(imp.items) == len(item_games_all), "%s BSP collects all %d items: got %d", game, len(item_games_all), len(imp.items))
		if len(imp.items) == len(item_games_all) {
			for it, i in imp.items {
				want_kind, rok := item_games_reverse(game, item_games_classname(game, item_games_all[i]))
				want_pos := scene.Vec3{f32(i) - 8, 1, 0}
				testing.expectf(t, rok && it.kind == want_kind, "%s BSP item %d kind %v, want %v", game, i, it.kind, want_kind)
				testing.expectf(t, item_games_near(it.position, want_pos), "%s BSP item %d position %v, want %v", game, i, it.position, want_pos)
			}
		}
		levels.destroy_imported_level(&imp)
	}
}

@(test)
item_games_map_import_scene_adds_item_nodes_in_one_undo_step :: proc(t: ^testing.T) {
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-item-map"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/items.map"}, context.temp_allocator)

	src: scene.Scene
	defer scene.destroy(&src)
	item_games_scene_with_items(&src)
	lvl := levels.describe_scene(&src)
	defer levels.destroy_level(&lvl)
	res := quake2.build_map(&lvl)
	defer delete(res.text)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)res.text) == nil, "Quake II items map written")

	dst: scene.Scene
	defer scene.destroy(&dst)
	h: scene.History
	defer scene.history_destroy(&h)
	node, ok, msg := quake.import_map_scene(&dst, &h, path, "")
	testing.expectf(t, ok && node != 0, "map scene import adds items: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return

	item_count := 0
	for &n in dst.nodes {
		item, is_item := n.kind.(scene.Item)
		if !is_item do continue
		item_count += 1
		_, rok := quake2.item_kind_for_classname(quake2.item_classname(item.kind))
		testing.expectf(t, rok && item.kind == item_kind_from_classname_q2(item.kind), "imported item node keeps a known kind %v", item.kind)
		testing.expectf(t, n.name == scene.item_display_name(item.kind), "imported item node uses its display name")
	}
	testing.expectf(t, item_count == len(item_games_all), "map import creates %d item nodes: got %d", len(item_games_all), item_count)
	testing.expect(t, scene.undo(&dst, &h), "one undo reverses the map import")
	visible_after_undo := 0
	for &n in dst.nodes {
		if _, is_item := n.kind.(scene.Item); is_item && !n.hidden do visible_after_undo += 1
	}
	testing.expectf(t, visible_after_undo == 0, "all imported item nodes hide on one undo: %d visible", visible_after_undo)
	testing.expect(t, scene.redo(&dst, &h), "one redo brings the map import back")
	visible_after_redo := 0
	for &n in dst.nodes {
		if _, is_item := n.kind.(scene.Item); is_item && !n.hidden do visible_after_redo += 1
	}
	testing.expectf(t, visible_after_redo == len(item_games_all), "all imported item nodes return on one redo: %d visible", visible_after_redo)
}

@(private="file")
item_kind_from_classname_q2 :: proc(kind: scene.Item_Kind) -> scene.Item_Kind {
	got, ok := quake2.item_kind_for_classname(quake2.item_classname(kind))
	return got if ok else kind
}

@(private="file")
item_games_check_compiled_items :: proc(t: ^testing.T, game: string, imp: ^levels.Imported_Level, lvl: ^levels.Level) {
	testing.expectf(t, len(imp.items) == len(lvl.items), "%s compiled BSP keeps every item entity: got %d want %d", game, len(imp.items), len(lvl.items))
	if len(imp.items) != len(lvl.items) do return
	used := make([]bool, len(lvl.items), context.temp_allocator)
	for it in imp.items {
		matched := false
		for src, i in lvl.items {
			if used[i] do continue
			want_kind, rok := item_games_reverse(game, item_games_classname(game, src.kind))
			if rok && want_kind == it.kind && item_games_near(it.position, src.position, 0.01) {
				used[i] = true
				matched = true
				break
			}
		}
		testing.expectf(t, matched, "%s compiled BSP item %v at %v matches an exported item", game, it.kind, it.position)
	}
}

@(private="file")
item_games_compile_q1_or_q2 :: proc(t: ^testing.T, game: string, lvl: ^levels.Level, out_bsp: string) {
	ok: bool
	msg: string
	if game == "q1" {
		ok, msg = quake.export_level(lvl, out_bsp, "")
	} else {
		ok, msg = quake2.export_level(lvl, out_bsp, "")
	}
	testing.expectf(t, ok, "%s export compiles: %s", game, msg)
	if msg != "" do delete(msg)
	if !ok do return
	imp: levels.Imported_Level
	lok: bool
	lmsg: string
	if game == "q1" {
		imp, lok, lmsg = quake.load_bsp_level(out_bsp, "")
	} else {
		imp, lok, lmsg = quake2.load_bsp_level(out_bsp, "")
	}
	testing.expectf(t, lok, "%s BSP imports: %s", game, lmsg)
	if lmsg != "" do delete(lmsg)
	if !lok do return
	defer levels.destroy_imported_level(&imp)
	item_games_check_compiled_items(t, game, &imp, lvl)
}

@(private="file")
item_games_compile_q3_or_oa :: proc(t: ^testing.T, game: string, lvl: ^levels.Level, out_bsp: string) {
	which := quake3.Game.Quake3 if game == "q3" else quake3.Game.OpenArena
	ok, msg := quake3.export_level(lvl, out_bsp, "", which)
	testing.expectf(t, ok, "%s export compiles: %s", game, msg)
	if msg != "" do delete(msg)
	if !ok do return
	imp, lok, lmsg := quake3.load_bsp_level(out_bsp, "")
	testing.expectf(t, lok, "%s BSP imports: %s", game, lmsg)
	if lmsg != "" do delete(lmsg)
	if !lok do return
	defer levels.destroy_imported_level(&imp)
	item_games_check_compiled_items(t, game, &imp, lvl)
}

@(test)
item_games_real_compilers_keep_items_in_bsp :: proc(t: ^testing.T) {
	q12_tools := quake.find_tool_bin("qbsp") != "" && quake.find_tool_bin("vis") != "" && quake.find_tool_bin("light") != ""
	q3_tools := quake.find_q3map2_bin() != ""
	if !q12_tools && !q3_tools do return

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-item-compilers"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)

	s: scene.Scene
	defer scene.destroy(&s)
	item_games_compiler_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.items) == len(item_games_all), "compiler scene describes all items: %d", len(lvl.items))

	if q12_tools {
		item_games_compile_q1_or_q2(t, "q1", &lvl, strings.concatenate({root, "/q1/level.bsp"}, context.temp_allocator))
		item_games_compile_q1_or_q2(t, "q2", &lvl, strings.concatenate({root, "/q2/level.bsp"}, context.temp_allocator))
	}
	if q3_tools {
		item_games_compile_q3_or_oa(t, "q3", &lvl, strings.concatenate({root, "/q3/level.bsp"}, context.temp_allocator))
		item_games_compile_q3_or_oa(t, "oa", &lvl, strings.concatenate({root, "/oa/level.bsp"}, context.temp_allocator))
	}
}

// The pickups added after the first seventeen: Quake III has every one, under its own class name.
@(test)
item_games_quake3_has_every_pickup :: proc(t: ^testing.T) {
	seen := make(map[string]bool, context.temp_allocator)
	for kind in scene.Item_Kind {
		class := quake3.item_classname(kind)
		testing.expectf(t, class != "" && !seen[class], "%v has its own Quake III class, got %q", kind, class)
		seen[class] = true
		back, ok := quake3.item_kind_for_classname(class)
		testing.expectf(t, ok && back == kind, "%s reads back as %v, got %v", class, kind, back)
	}
	shard, shard_ok := quake3.item_kind_for_classname("item_armor_shard")
	testing.expect(t, shard_ok && shard == .Armor_Shard, "an imported armor shard stays a shard")
	testing.expect_value(t, quake3.item_classname(.Lightning_Ammo), "ammo_lightning")
	testing.expect_value(t, quake3.item_classname(.Small_Health), "item_health_small")
	// Older games: a kind they lack is the closest pickup, or left out; the first kinds keep their lookups.
	testing.expect_value(t, quake.item_classname(.Flight), "")
	testing.expect_value(t, quake2.item_classname(.Armor_Shard), "item_armor_shard")
	health, _ := quake.item_kind_for_classname("item_health")
	testing.expect(t, health == .Health, "Quake item_health is still Health")
	bfg, _ := quake2.item_kind_for_classname("weapon_bfg")
	testing.expect(t, bfg == .Plasma_Gun, "Quake II weapon_bfg still reads as the plasma gun")
}

// A name the game has no spawn function for leaves the place empty, and nothing says so.
@(test)
item_games_write_only_what_the_game_can_spawn :: proc(t: ^testing.T) {
	Q1 := []string{"item_health", "item_armor1", "item_armor2", "item_armorInv", "weapon_supershotgun", "weapon_nailgun",
		"weapon_supernailgun", "weapon_grenadelauncher", "weapon_rocketlauncher", "weapon_lightning", "item_shells", "item_spikes",
		"item_rockets", "item_cells", "item_artifact_super_damage", "item_artifact_invisibility", "item_artifact_envirosuit",
		"item_artifact_invulnerability"}
	Q2 := []string{"item_health", "item_health_small", "item_health_large", "item_health_mega", "item_armor_jacket",
		"item_armor_combat", "item_armor_body", "item_armor_shard", "weapon_shotgun", "weapon_supershotgun", "weapon_machinegun",
		"weapon_chaingun", "weapon_grenadelauncher", "weapon_rocketlauncher", "weapon_hyperblaster", "weapon_railgun", "weapon_bfg",
		"ammo_shells", "ammo_bullets", "ammo_grenades", "ammo_rockets", "ammo_cells", "ammo_slugs", "item_quad", "item_adrenaline",
		"item_invulnerability", "item_enviro", "item_silencer", "item_breather", "item_bandolier", "item_pack"}
	for kind in scene.Item_Kind {
		a, b := quake.item_classname(kind), quake2.item_classname(kind)
		testing.expectf(t, a == "" || slice.contains(Q1, a), "Quake has no %s", a)
		testing.expectf(t, b == "" || slice.contains(Q2, b), "Quake II has no %s", b)
	}
}
