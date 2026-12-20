// SPDX-License-Identifier: GPL-2.0-or-later
// The Add tab: new shapes, meshes, terrain, a player start, and imported models.
package main

import "core:fmt"
import "src:maths"
import "src:scene"
import "src:terrain"
import "src:ui"
import "src:panellayout"
import "src:sound"
import "src:games/quake"

// Add a game item as one undo step. The node is named after the pickup, as exports show it.
add_game_item :: proc(s: ^scene.Scene, history: ^scene.History, kind: scene.Item_Kind, at: maths.Vec3) -> scene.Node_ID {
	material := scene.Material_ID(0)
	if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	return scene.add_node_step(s, history, scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), at, material)
}

add_item_kind: int = 1   // the Add drawer's pickup choice, an index into ITEM_KINDS; starts on Health

add_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	// Import opens a real file dialog; the last chosen path is kept for the player button.
	label_clip := ui.Rect{X, panellayout.ADD_LABEL_Y, W, ui.GLYPH_H}
	if import_len > 0 {
		ui.label(c, X, panellayout.ADD_LABEL_Y, ui.path_end(string(import_buf[:import_len]), W), true, &label_clip)
	} else {
		ui.label(c, X, panellayout.ADD_LABEL_Y, "Model or level file", true, &label_clip)
	}
	if ui.button(c, 61, X, panellayout.ADD_IMPORT_Y, W, 18, "Import...") {
		request_file_dialog(.Import_Model, "")
	}
	ui.tooltip(c, X, panellayout.ADD_IMPORT_Y, W, 18, "Open a model or level file (.obj, .gltf, .glb, .md3, .md2, .mdl, a compiled .bsp level, a .map or an Unreal .t3d map)")
	// The rows under Import follow it with no gaps; Import whole player shows only for a player part.
	y := panellayout.ADD_PLAYER_Y
	if import_len > 0 {
		if _, is_player := quake.player_files(string(import_buf[:import_len])); is_player {
			if ui.button(c, 62, X, panellayout.ADD_PLAYER_Y, W, panellayout.ADD_BUTTON_H, "Import whole player") {
				path := string(import_buf[:import_len])
				node, message := quake.import_player(s, history, path)
				if node != 0 {
					selected = node
					sound.play(.Add)
					edit_message = fmt.bprintf(edit_message_buf[:], "imported whole player %s", path)
				} else {
					edit_message = fmt.bprintf(edit_message_buf[:], "could not import player %s: %s", path, message)
				}
			}
			ui.tooltip(c, X, panellayout.ADD_PLAYER_Y, W, panellayout.ADD_BUTTON_H, "Import lower.md3, upper.md3 and head.md3 as one player")
			y += panellayout.ADD_ROW_STEP
		}
	}
	if ui.button(c, 63, X, y, W, panellayout.ADD_BUTTON_H, "Player start") {
		// A player start origin sits 0.75 odinray units above the floor.
		at := maths.Vec3{s.camera.target.x, 0.75, s.camera.target.z}
		material := scene.Material_ID(0)
		if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
		selected = scene.add_node_step(s, history, "Player start", scene.Node_Kind(scene.Player_Start{}), at, material)
		sound.play(.Add)
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "Where the player starts in an exported Quake level")
	y += panellayout.ADD_ROW_STEP
	// Game item adds the kind chosen beside it, standing just above the floor at the camera target.
	item_w := panellayout.ADD_ITEM_BTN_W
	if ui.button(c, 65, X, y, item_w, panellayout.ADD_BUTTON_H, "Game item") {
		at := maths.Vec3{s.camera.target.x, 0.5, s.camera.target.z}
		kinds := ITEM_KINDS
		selected = add_game_item(s, history, kinds[clamp(add_item_kind, 0, len(kinds) - 1)], at)
		sound.play(.Add)
	}
	ui.tooltip(c, X, y, item_w, panellayout.ADD_BUTTON_H, "Add the pickup chosen beside it, for exported levels")
	item_names: [len(ITEM_KINDS)]string
	for kind, i in ITEM_KINDS do item_names[i] = scene.item_display_name(kind)
	add_item_y := y
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, 64, X, y, W, panellayout.ADD_BUTTON_H, "Level room") {
		// A sealed starter room with its own light and player start, placed under the camera target.
		at := maths.Vec3{s.camera.target.x, 0, s.camera.target.z}
		// Its own plain wall material, so the room never picks up a glass or mirror look.
		material := scene.add_material(s, scene.Material{color = {0.62, 0.6, 0.56}, roughness = 0.85})
		selected = scene.add_room_node(s, history, at, material)
		sound.play(.Add)
		edit_message = fmt.bprintf(edit_message_buf[:], "added Level room")
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "A sealed room with a light and a player start")
	y += panellayout.ADD_ROW_STEP
	// A jump pad or teleporter on the floor where the camera looks, its arrival a little further on.
	half := (W - 2) / 2
	for teleporter, i in ([2]bool{false, true}) {
		bx := X + i * (half + 2)
		bw := half if i == 0 else W - half - 2
		if ui.button(c, 56 + i, bx, y, bw, panellayout.ADD_BUTTON_H, "Teleporter" if teleporter else "Jump pad") {
			material := scene.Material_ID(0)
			if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
			forward := s.camera.target - scene.camera_eye(s.camera)
			forward.y = 0
			forward = maths.normalize(forward) if maths.length(forward) > 1e-4 else maths.Vec3{1, 0, 0}
			selected = scene.add_link_pair(s, history, teleporter, s.camera.target, forward, material)
			sound.play(.Add)
		}
		ui.tooltip(c, bx, y, bw, panellayout.ADD_BUTTON_H,
			"A teleporter, and where it sends the player" if teleporter else "A jump pad, and where it lands the player")
	}
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, 59, X, y, W, panellayout.ADD_BUTTON_H, "Lamp") {
		material := scene.Material_ID(0)
		if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
		selected = scene.add_node_step(s, history, "Lamp", scene.Node_Kind(scene.LAMP_DEFAULT), s.camera.target + {0, scene.LAMP_LIFT, 0}, material)
		sound.play(.Add)
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "A light for the render: pick its colour, brightness and spot in Shape")
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, ID_LATHE + 7, X, y, W, panellayout.ADD_BUTTON_H, "Lathe...") do lathe_open(s)
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "Draw an outline and spin it round into a vase, a goblet or a chess piece")
	// Last, so its list opens over the rows below.
	kind_x := X + item_w + 2
	add_item_kind = ui.dropdown(c, 58, kind_x, add_item_y, W - item_w - 2, panellayout.ADD_BUTTON_H, item_names[:], add_item_kind)
	ui.tooltip(c, kind_x, add_item_y, W - item_w - 2, panellayout.ADD_BUTTON_H, "Which pickup Game item adds: health, armor, a weapon or ammo")
	return selected
}
