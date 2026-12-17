// SPDX-License-Identifier: GPL-2.0-or-later
// The Add tab: new shapes, meshes, terrain, a player start, and imported models.
package main

import "core:fmt"
import "src:maths"
import "src:scene"
import "src:terrain"
import "src:ui"
import "src:panellayout"
import "src:games/quake"

// Add a game item as one undo step. The node is named after the pickup, as exports show it.
add_game_item :: proc(s: ^scene.Scene, history: ^scene.History, kind: scene.Item_Kind, at: maths.Vec3) -> scene.Node_ID {
	material := scene.Material_ID(0)
	if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	return scene.add_node_step(s, history, scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), at, material)
}

add_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: PANEL_X
	W :: PANEL_W - 2 * X
	Choice :: struct { label, name: string, kind: scene.Shape }
	choices := [5]Choice{
		{"Sphere", "Sphere", scene.Sphere{radius = 1}},
		{"Box", "Box", scene.Box{size = {1.5, 1.5, 1.5}}},
		{"Cylinder", "Cylinder", scene.Cylinder{radius = 0.7, height = 2}},
		{"Torus", "Torus", scene.Torus{major = 1, minor = 0.35}},
		{"Cone", "Cone", scene.Cone{radius = 0.8, height = 2}},
	}
	for ch, i in choices {
		half := (W - 2) / 2
		if ui.button(c, 50 + i, X + (i % 2) * (half + 2), 138 + (i / 2) * 20, half, 18, ch.label) {
			// New shapes appear where the camera is looking, resting on the ground.
			at := maths.Vec3{s.camera.target.x, 1, s.camera.target.z}
			palette := PALETTE
			material := scene.add_material(s, {color = palette[len(s.nodes) % len(palette)], roughness = 0.6})
			selected = scene.add_node_step(s, history, ch.name, ch.kind, at, material)
		}
	}
	// A box made of faces you will be able to edit, not the plain Box shape.
	if ui.button(c, 59, X + W / 2 + 1, 178, W - W / 2 - 1, 18, "Mesh box") {
		id := scene.add_mesh(s, scene.mesh_box({1.5, 1.5, 1.5}))
		material := scene.add_material(s, {color = {0.7, 0.7, 0.72}, roughness = 0.7})
		selected = scene.add_node_step(s, history, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = id}), {s.camera.target.x, 0.75, s.camera.target.z}, material)
	}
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
	ui.tooltip(c, X, panellayout.ADD_IMPORT_Y, W, 18, "Open a model or level file (.obj, .gltf, .glb, .md3, .md2, .mdl, a compiled .bsp level or a .map file)")
	// The rows under Import follow it with no gaps; Import whole player shows only for a player part.
	y := panellayout.ADD_PLAYER_Y
	if import_len > 0 {
		if _, is_player := quake.player_files(string(import_buf[:import_len])); is_player {
			if ui.button(c, 62, X, panellayout.ADD_PLAYER_Y, W, panellayout.ADD_BUTTON_H, "Import whole player") {
				path := string(import_buf[:import_len])
				node, message := quake.import_player(s, history, path)
				if node != 0 {
					selected = node
					edit_message = fmt.bprintf(edit_message_buf[:], "imported whole player %s", path)
				} else {
					edit_message = fmt.bprintf(edit_message_buf[:], "could not import player %s: %s", path, message)
				}
			}
			ui.tooltip(c, X, panellayout.ADD_PLAYER_Y, W, panellayout.ADD_BUTTON_H, "Import lower.md3, upper.md3 and head.md3 as one player")
			y += panellayout.ADD_ROW_STEP
		}
	}
	if ui.button(c, 58, X, 200, W, 18, "Terrain") {
		// A new landscape each time: the seed is the node's number.
		hf := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, seed = u64(len(s.nodes) + 1), roughness = 0.5}
		hf.samples = terrain.generate(hf.res[0], hf.seed, hf.roughness)
		material := scene.add_material(s, {color = {0.45, 0.55, 0.35}, roughness = 1})
		selected = scene.add_node_step(s, history, "Terrain", scene.Shape(hf), {s.camera.target.x, 0, s.camera.target.z}, material)
	}
	if ui.button(c, 63, X, y, W, panellayout.ADD_BUTTON_H, "Player start") {
		// A player start origin sits 0.75 odinray units above the floor.
		at := maths.Vec3{s.camera.target.x, 0.75, s.camera.target.z}
		material := scene.Material_ID(0)
		if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
		selected = scene.add_node_step(s, history, "Player start", scene.Node_Kind(scene.Player_Start{}), at, material)
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "Where the player starts in an exported Quake level")
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, 65, X, y, W, panellayout.ADD_BUTTON_H, "Game item") {
		// A health pickup standing just above the floor at the camera target; the Shape tab
		// changes its kind to armor, a weapon or ammo.
		at := maths.Vec3{s.camera.target.x, 0.5, s.camera.target.z}
		selected = add_game_item(s, history, .Health, at)
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "A pickup for exported levels: health, armor, weapons or ammo")
	y += panellayout.ADD_ROW_STEP
	if ui.button(c, 64, X, y, W, panellayout.ADD_BUTTON_H, "Level room") {
		// A sealed starter room with its own light and player start, placed under the camera target.
		at := maths.Vec3{s.camera.target.x, 0, s.camera.target.z}
		// Its own plain wall material, so the room never picks up a glass or mirror look.
		material := scene.add_material(s, scene.Material{color = {0.62, 0.6, 0.56}, roughness = 0.85})
		selected = scene.add_room_node(s, history, at, material)
		edit_message = fmt.bprintf(edit_message_buf[:], "added Level room")
		want_focus = true
	}
	ui.tooltip(c, X, y, W, panellayout.ADD_BUTTON_H, "A sealed room with a light and a player start")
	return selected
}
