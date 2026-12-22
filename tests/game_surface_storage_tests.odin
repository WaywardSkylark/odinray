// SPDX-License-Identifier: GPL-2.0-or-later
// Game surface per plain shape: enum keys and aliases, node storage with undo, scene-file
// round-trip and old files, without_removed, and the Level drawer row's layout.
package tests

import "core:strings"
import "core:testing"
import "src:panellayout"
import "src:scene"
import "src:scenefile"
import "src:ui"
import app "src:."

@(test)
game_surface_names_keys_and_aliases :: proc(t: ^testing.T) {
	names := [6]string{"Solid", "No collision", "Ladder", "Water", "Slick", "Leave out"}
	keys := [6]string{"solid", "no_collision", "ladder", "water", "slick", "leave_out"}
	tags := [6]scene.Game_Surface{.Solid, .No_Collision, .Ladder, .Water, .Slick, .Left_Out}
	for tag, i in tags {
		testing.expectf(t, scene.game_surface_name(tag) == names[i], "name for %v is %q, got %q", tag, names[i], scene.game_surface_name(tag))
		testing.expectf(t, scene.game_surface_key(tag) == keys[i], "key for %v is %q, got %q", tag, keys[i], scene.game_surface_key(tag))
		from_key, ok := scene.game_surface_from_key(keys[i])
		testing.expectf(t, ok && from_key == tag, "key %q reads as %v", keys[i], tag)
		from_name, name_ok := scene.game_surface_from_key(names[i])
		testing.expectf(t, name_ok && from_name == tag, "name %q reads as %v", names[i], tag)
	}
	upper := [5]struct { key: string, tag: scene.Game_Surface }{
		{"SOLID", .Solid},
		{"NO_COLLISION", .No_Collision},
		{"LADDER", .Ladder},
		{"WATER", .Water},
		{"SLICK", .Slick},
	}
	for entry in upper {
		tag, ok := scene.game_surface_from_key(entry.key)
		testing.expectf(t, ok && tag == entry.tag, "upper-case key %q reads as %v", entry.key, entry.tag)
	}
	aliases := [6]string{"no collision", "no-collision", "no_collision", "NO COLLISION", "No-Collision", "No Collision"}
	for alias in aliases {
		tag, ok := scene.game_surface_from_key(alias)
		testing.expectf(t, ok && tag == .No_Collision, "alias %q means No_Collision", alias)
	}
	_, bad := scene.game_surface_from_key("lava")
	testing.expect(t, !bad, "an unknown key is refused")
	testing.expect(t, scene.GAME_SURFACE_NAMES[2] == "Ladder" && scene.GAME_SURFACE_KEYS[4] == "slick",
		"the name and key tables index and slice as arrays")
}

@(test)
game_surface_default_and_undo_redo :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.Node_ID(2)   // the Sphere from default_scene
	n := scene.find_node(&s, id)
	testing.expect(t, n != nil && n.game_surface == .Solid, "a node's game surface defaults to Solid")

	before_edits := s.edit_count
	testing.expect(t, scene.set_game_surface(&s, &h, id, .Water), "setting the surface succeeds")
	testing.expect_value(t, h.at, 1)
	testing.expect(t, s.edit_count == before_edits + 1, "setting a new surface is an edit")
	testing.expect_value(t, scene.find_node(&s, id).game_surface, scene.Game_Surface.Water)

	testing.expect(t, scene.set_game_surface(&s, &h, id, .Water), "setting the same surface returns true")
	testing.expect_value(t, h.at, 1)
	testing.expect(t, s.edit_count == before_edits + 1, "an unchanged surface is no edit and adds no step")

	testing.expect(t, scene.set_game_surface(&s, &h, id, .Ladder), "a second surface is another step")
	testing.expect_value(t, h.at, 2)
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, id).game_surface == .Water, "undo returns to Water")
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, id).game_surface == .Solid, "undo returns to Solid")
	testing.expect(t, scene.redo(&s, &h) && scene.find_node(&s, id).game_surface == .Water, "redo brings Water back")
	testing.expect(t, scene.redo(&s, &h) && scene.find_node(&s, id).game_surface == .Ladder, "redo brings Ladder back")

	// The ordinary node_values/set_node path carries the surface too.
	v := scene.node_values(scene.find_node(&s, id))
	v.game_surface = .Slick
	testing.expect(t, scene.set_node(&s, &h, id, v), "set_node changes the surface")
	testing.expect_value(t, scene.find_node(&s, id).game_surface, scene.Game_Surface.Slick)
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, id).game_surface == .Ladder, "set_node's surface undoes")
	testing.expect(t, !scene.set_game_surface(&s, &h, scene.Node_ID(99), .Slick), "a missing node is refused")
}

@(test)
game_surface_scene_file_round_trip_and_old_files :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, distance = 6, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	parent := scene.add_node(&s, "Parent", scene.Group{}, {0, 0, 0}, mat)
	child := scene.add_node(&s, "Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
	cn := scene.find_node(&s, child)
	cn.parent = parent
	cn.tag = strings.clone("tag_torso")
	h: scene.History
	defer scene.history_destroy(&h)
	testing.expect(t, scene.set_game_surface(&s, &h, child, .Water), "set the child's game surface")

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "  tag tag_torso"), "the attach tag is still written")
	testing.expect(t, strings.contains(text, "  surface water"), "a non-solid surface is written")
	testing.expect(t, !strings.contains(text, "surface solid"), "Solid is the default and is not written")

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	if msg != "" do delete(msg)
	testing.expectf(t, ok, "the scene reads back")
	if ok {
		testing.expect_value(t, len(back.nodes), 2)
		if len(back.nodes) == 2 {
			got := back.nodes[1]
			testing.expect_value(t, got.game_surface, scene.Game_Surface.Water)
			testing.expect(t, got.tag == "tag_torso" && got.parent == 1, "attach tag and parent survive beside the surface")
		}
	}

	old_text := `odinray scene 1
camera target 0 1 0 yaw 0 pitch 0 distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
material color 1 1 1 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Box" box size 1 1 1
`
	old_scene: scene.Scene
	defer scene.destroy(&old_scene)
	ok, msg = scenefile.read(old_text, &old_scene)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "a file without a surface line still reads")
	if ok {
		testing.expect_value(t, old_scene.nodes[0].game_surface, scene.Game_Surface.Solid)
	}

	bad_text, _ := strings.replace(text, "surface water", "surface lava", 1, context.temp_allocator)
	bad_scene: scene.Scene
	defer scene.destroy(&bad_scene)
	ok, msg = scenefile.read(bad_text, &bad_scene)
	testing.expectf(t, !ok, "an unknown surface key is refused")
	testing.expectf(t, strings.contains(msg, "line ") && strings.contains(msg, "unknown surface \"lava\""),
		"the bad surface gives a plain error naming the line and key, got %q", msg)
	if msg != "" do delete(msg)
}

@(test)
without_removed_keeps_game_surface :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.Node_ID(2)
	testing.expect(t, scene.set_game_surface(&s, &h, id, .Slick), "set the surface before saving")
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect_value(t, len(kept.nodes), len(s.nodes))
	if len(kept.nodes) == len(s.nodes) {
		testing.expect_value(t, kept.nodes[1].game_surface, scene.Game_Surface.Slick)
		testing.expect_value(t, kept.nodes[0].game_surface, scene.Game_Surface.Solid)
	}
}

@(test)
level_surface_row_layout_and_plain_shape_helper :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.LEVEL_EXPORT_Y + panellayout.LEVEL_EXPORT_H <= panellayout.LEVEL_STATUS_Y,
		"Export clears the status line")
	testing.expectf(t, panellayout.LEVEL_STATUS_Y + ui.GLYPH_H <= panellayout.LEVEL_DETAIL_Y,
		"the status line clears the detail line")
	testing.expectf(t, panellayout.LEVEL_ITEM_ADD_Y + panellayout.LEVEL_ROW_H <= panellayout.LEVEL_SURFACE_Y,
		"in Things, Add item clears the Surface row")
	testing.expectf(t, panellayout.LEVEL_SURFACE_Y + panellayout.LEVEL_SURFACE_H <= panellayout.PANEL_BOTTOM && panellayout.LEVEL_DETAIL_Y + ui.GLYPH_H <= panellayout.LEVEL_PLAY_Y,
		"Surface stays in the panel; in Export, the detail line clears Play/Engine")
	testing.expectf(t, panellayout.LEVEL_PLAY_Y + panellayout.LEVEL_PLAY_H <= panellayout.LEVEL_ENGINE_PATH_Y,
		"Play/Engine clear the engine path")
	testing.expectf(t, panellayout.LEVEL_ENGINE_PATH_Y + ui.GLYPH_H <= panellayout.LEVEL_PLAY_MESSAGE_Y,
		"the engine path clears the play message")
	testing.expectf(t, panellayout.LEVEL_FOOT_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM,
		"the Level tab's last row stays above the panel bottom")
	testing.expectf(t, panellayout.LEVEL_SURFACE_LABEL_Y >= panellayout.LEVEL_SURFACE_Y &&
		panellayout.LEVEL_SURFACE_LABEL_Y + ui.GLYPH_H <= panellayout.LEVEL_SURFACE_Y + panellayout.LEVEL_SURFACE_H,
		"the Surface label sits inside its row")
	testing.expectf(t, ui.text_width(panellayout.LEVEL_SURFACE_LABEL) <= panellayout.LEVEL_SURFACE_LABEL_W,
		"the Surface label fits its width")
	testing.expectf(t, panellayout.LEVEL_SURFACE_LABEL_W < panellayout.CONTENT_W,
		"the Surface dropdown keeps a positive width beside its label")
	testing.expectf(t, ui.text_width("Surface: select a shape") <= panellayout.CONTENT_W,
		"the placeholder message fits the drawer")

	plain_nodes := []scene.Node{
		{kind = scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1}))},
		{kind = scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}}))},
		{kind = scene.Node_Kind(scene.Shape(scene.Cylinder{radius = 1, height = 2}))},
		{kind = scene.Node_Kind(scene.Shape(scene.Cone{radius = 1, height = 2}))},
		{kind = scene.Node_Kind(scene.Shape(scene.Plane{}))},
		{kind = scene.Node_Kind(scene.Shape(scene.Heightfield{res = {2, 2}, size = {1, 1, 1}}))},
		{kind = scene.Node_Kind(scene.Shape(scene.Torus{major = 2, minor = 0.5}))},
	}
	for &node in plain_nodes {
		testing.expect(t, app.level_surface_shape(&node), "every plain shape can carry a game surface")
	}
	mesh_node := scene.Node{kind = scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = 1}))}
	testing.expect(t, app.level_surface_shape(&mesh_node), "a model goes into levels too")
	group_node := scene.Node{kind = scene.Node_Kind(scene.Group{})}
	testing.expect(t, !app.level_surface_shape(&group_node), "a group has no surface row")
	item_node := scene.Node{kind = scene.Node_Kind(scene.Item{kind = .Health})}
	testing.expect(t, !app.level_surface_shape(&item_node), "an item has no surface row")
	testing.expect(t, !app.level_surface_shape(nil), "no selection has no surface row")
}
