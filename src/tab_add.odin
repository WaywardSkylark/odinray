// SPDX-License-Identifier: GPL-2.0-or-later
// The Add tab: imported models, a lamp, the lathe and Build (shapes are the tray's stamps; level markers
// and game items are in the Level tab).
package main

import "core:fmt"
import "src:maths"
import "src:scene"
import "src:terrain"
import "src:ui"
import "src:panellayout"
import "src:sound"
import "src:games/quake"

// Add a game item as one undo step. The node is named after the pickup (the game's own name when
// given, else odinray's).
add_game_item :: proc(s: ^scene.Scene, history: ^scene.History, kind: scene.Item_Kind, at: maths.Vec3, name := "") -> scene.Node_ID {
	return scene.add_node_step(s, history, name if name != "" else scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), at, marker_material(s))
}

add_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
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
	if ui.button(c, 59, X, y, W, panellayout.ADD_BUTTON_H, "Lamp") {
		material := scene.Material_ID(0)
		if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
		selected = scene.add_node_step(s, history, "Lamp", scene.Node_Kind(scene.LAMP_DEFAULT), s.camera.target + {0, scene.LAMP_LIFT, 0}, material)
		sound.play(.Add)
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "A light for the render: pick its colour, brightness and spot in Light > Lamps")
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, ID_LATHE + 7, X, y, W, panellayout.ADD_BUTTON_H, "Lathe...") do lathe_open(s)
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "Draw an outline and spin it round into a vase, a goblet or a chess piece")
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, ID_BUILD + 17, X, y, W / 2 - 1, panellayout.ADD_BUTTON_H, "Build...") do build_open()
	ui.tooltip(c, X, y, W / 2 - 1, panellayout.ADD_BUTTON_H, "Copies in a row, a circle or a grid, smooth shapes, pipes, springs and stairs")
	if ui.button(c, ID_BUILD + 19, X + W / 2 + 1, y, W - W / 2 - 1, panellayout.ADD_BUTTON_H, "Nodes...") do nodes_show()
	ui.tooltip(c, X + W / 2 + 1, y, W - W / 2 - 1, panellayout.ADD_BUTTON_H, "Shapes from connected nodes with sliders, in a window of its own")
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, ID_LIBRARY + 19, X, y, W, panellayout.ADD_BUTTON_H, "Library...") do library_open()
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "Your folders of models, materials, pictures and scenes, with a picture of each")
	return selected
}
