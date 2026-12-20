// SPDX-License-Identifier: GPL-2.0-or-later
// Game item core: scene kind, scene file, level description and level import.
package tests

import "core:strings"
import "core:testing"
import "src:levels"
import "src:scene"
import "src:scenefile"

@(private="file")
item_core_near :: proc(a, b: scene.Vec3, eps: f32 = 1e-4) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(test)
item_scenefile_round_trips_every_kind_and_rejects_unknown_names :: proc(t: ^testing.T) {
	all := [?]scene.Item_Kind{
		.Health, .Mega_Health, .Armor, .Heavy_Armor,
		.Shotgun, .Machine_Gun, .Grenade_Launcher, .Rocket_Launcher,
		.Lightning_Gun, .Railgun, .Plasma_Gun,
		.Shells, .Bullets, .Grenades, .Rockets, .Cells, .Slugs,
		.Small_Health, .Large_Health, .Armor_Shard, .BFG, .Lightning_Ammo, .BFG_Ammo, .Quad_Damage, .Haste, .Regeneration, .Invisibility, .Battle_Suit, .Flight, .Medkit, .Personal_Teleporter,
	}
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0, pitch = 0, distance = 6, fov_y = 0.785398}
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	for kind, i in all {
		position := scene.Vec3{f32(i), 0.5, f32(-i)}
		scene.add_node(&s, scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), position, mat)
	}
	testing.expect(t, scene.item_display_name(.Rocket_Launcher) == "Rocket launcher", "rocket launcher display name")
	testing.expect(t, scene.item_display_name(.Mega_Health) == "Mega health", "mega health display name")
	testing.expect(t, scene.item_display_name(.Heavy_Armor) == "Heavy armor", "heavy armor display name")

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "item rocket_launcher"), "the file stores the snake_case item name")
	testing.expect(t, strings.contains(text, "item mega_health"), "compound item names use underscores")
	testing.expect(t, strings.contains(text, "item railgun"), "single-word item names stay lowercase")

	back: scene.Scene
	ok, msg := scenefile.read(text, &back)
	defer delete(msg)
	if !testing.expect(t, ok, msg) do return
	defer scene.destroy(&back)
	testing.expectf(t, len(back.nodes) == len(all), "all item nodes read back: %d", len(back.nodes))
	for kind, i in all {
		if i >= len(back.nodes) do break
		n := back.nodes[i]
		item, is_item := n.kind.(scene.Item)
		testing.expectf(t, is_item && item.kind == kind, "node %d keeps kind %v", i, kind)
		testing.expectf(t, n.name == scene.item_display_name(kind), "node %d keeps name %s", i, scene.item_display_name(kind))
		testing.expectf(t, item_core_near(n.xform.position, {f32(i), 0.5, f32(-i)}), "node %d keeps position", i)
	}

	bad_text := `odinray scene 1
camera target 0 1 0 yaw 0 pitch 0 distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
material color 1 1 1 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Bad" item laser_gun
`
	bad: scene.Scene
	ok_bad, msg_bad := scenefile.read(bad_text, &bad)
	defer delete(msg_bad)
	testing.expect(t, !ok_bad, "an unknown item name is a read error")
	testing.expect(t, strings.contains(msg_bad, "unknown item") && strings.contains(msg_bad, "line 5"), msg_bad)
	scene.destroy(&bad)
}

@(test)
item_kind_change_is_one_undo_step :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_node_step(&s, &h, "Health", scene.Node_Kind(scene.Item{kind = .Health}), {0, 0.5, 0}, 0)
	v := scene.node_values(scene.find_node(&s, id))
	v.kind = scene.Node_Kind(scene.Item{kind = .Rocket_Launcher})
	testing.expect(t, scene.set_node(&s, &h, id, v), "changing an item kind is a node edit")
	item, is_item := scene.find_node(&s, id).kind.(scene.Item)
	testing.expect(t, is_item && item.kind == .Rocket_Launcher, "the item now has the new kind")
	testing.expect(t, len(h.edits) == 2, "the kind change is one undo step after the add")
	testing.expect(t, scene.undo(&s, &h), "undo the kind change")
	back, back_item := scene.find_node(&s, id).kind.(scene.Item)
	testing.expect(t, back_item && back.kind == .Health, "undo restores the old kind")
	testing.expect(t, scene.redo(&s, &h), "redo the kind change")
	again, again_item := scene.find_node(&s, id).kind.(scene.Item)
	testing.expect(t, again_item && again.kind == .Rocket_Launcher, "redo restores the new kind")
}

@(test)
item_describe_collects_visible_items_and_skips_hidden_and_boolean_children :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0, pitch = 0, distance = 5}
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0, 0}, mat)
	visible := scene.add_node(&s, "Health", scene.Node_Kind(scene.Item{kind = .Health}), {6, 1, 2}, mat)
	hidden := scene.add_node(&s, "Hidden armor", scene.Node_Kind(scene.Item{kind = .Armor}), {20, 1, 20}, mat)
	scene.find_node(&s, hidden).hidden = true
	op := scene.add_node(&s, "Union", scene.Node_Kind(scene.CSG_Op.Union), {0, 1, 0}, mat)
	inside := scene.add_node(&s, "Shotgun in boolean", scene.Node_Kind(scene.Item{kind = .Shotgun}), {30, 1, 30}, mat)
	scene.find_node(&s, inside).parent = op
	_ = visible

	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.items) == 1, "one visible non-boolean item: %d", len(lvl.items))
	if len(lvl.items) == 1 {
		testing.expect(t, lvl.items[0].kind == .Health, "the visible item keeps its kind")
		testing.expectf(t, item_core_near(lvl.items[0].position, {6, 1, 2}), "the visible item keeps its position: %v", lvl.items[0].position)
	}
	// Bounds cover the visible item and ignore the hidden/boolean items far away.
	testing.expect(t, lvl.have_bounds, "items give the level bounds")
	testing.expectf(t, lvl.lo.x <= 0 && lvl.lo.y <= 0 && lvl.lo.z <= 0 && lvl.hi.x >= 6 && lvl.hi.y >= 1 && lvl.hi.z >= 2,
		"bounds include the visible item: %v %v", lvl.lo, lvl.hi)
	testing.expectf(t, lvl.hi.x < 10 && lvl.hi.z < 10, "hidden and boolean items do not stretch bounds: %v", lvl.hi)
}

@(test)
item_describe_plane_slab_covers_items_like_spawns :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0, 0}, mat)
	scene.add_node(&s, "Health", scene.Node_Kind(scene.Item{kind = .Health}), {6, 1, 2}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 1, "one plane slab solid: %d", len(lvl.solids))
	if len(lvl.solids) != 1 do return
	// The projected item extends the slab to x=6 and z=2, plus the 2-unit plane margin.
	lo := scene.Vec3{1e30, 1e30, 1e30}
	hi := scene.Vec3{-1e30, -1e30, -1e30}
	sol := lvl.solids[0]
	for f in sol.faces[:sol.face_count] {
		p := f.point
		lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
		hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
	}
	testing.expectf(t, item_core_near(lo, {-2, -0.25, -2}, 1e-3) && item_core_near(hi, {8, 0, 4}, 1e-3),
		"plane slab covers item bounds plus margin: %v %v", lo, hi)
}

@(test)
item_import_adds_nodes_in_one_undo_step_with_offset :: proc(t: ^testing.T) {
	imp: levels.Imported_Level
	defer levels.destroy_imported_level(&imp)
	append(&imp.items,
		levels.Imported_Item{kind = .Health, position = {1, 0.5, 2}},
		levels.Imported_Item{kind = .Rocket_Launcher, position = {-2, 0.25, 4}},
	)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	res, ok, msg := levels.add_imported_level(&s, &h, &imp, levels.Import_Options{at = {10, 0, -5}})
	defer levels.destroy_import_result(&res)
	if msg != "" do delete(msg)
	if !testing.expect(t, ok, msg) do return
	testing.expectf(t, len(res.nodes) == 2 && len(s.nodes) == 2, "two imported item nodes: result %d scene %d", len(res.nodes), len(s.nodes))
	if len(s.nodes) != 2 do return
	n0, n1 := s.nodes[0], s.nodes[1]
	i0, ok0 := n0.kind.(scene.Item)
	i1, ok1 := n1.kind.(scene.Item)
	testing.expect(t, ok0 && i0.kind == .Health, "first node is the health item")
	testing.expect(t, ok1 && i1.kind == .Rocket_Launcher, "second node is the rocket launcher item")
	testing.expect(t, n0.name == "Health" && n1.name == "Rocket launcher", "item nodes use their display names")
	testing.expectf(t, item_core_near(n0.xform.position, {11, 0.5, -3}), "first item position is offset: %v", n0.xform.position)
	testing.expectf(t, item_core_near(n1.xform.position, {8, 0.25, -1}), "second item position is offset: %v", n1.xform.position)
	testing.expect(t, n0.material == n1.material && int(n0.material) < len(s.materials), "items share the white material")
	if int(n0.material) < len(s.materials) {
		testing.expect(t, s.materials[int(n0.material)].color == scene.Vec3{1, 1, 1}, "shared item material is white")
	}
	testing.expect(t, scene.undo(&s, &h), "one undo reverses the import")
	hidden_count := 0
	for &n in s.nodes do if n.hidden do hidden_count += 1
	testing.expectf(t, hidden_count == 2, "all imported item nodes are hidden by one undo: %d", hidden_count)
	testing.expect(t, scene.redo(&s, &h), "one redo brings the import back")
	shown := 0
	for &n in s.nodes do if !n.hidden do shown += 1
	testing.expectf(t, shown == 2, "all imported item nodes return after one redo: %d", shown)
	if len(s.nodes) >= 1 {
		testing.expectf(t, item_core_near(s.nodes[0].xform.position, {11, 0.5, -3}), "redo keeps the offset position: %v", s.nodes[0].xform.position)
	}
}
