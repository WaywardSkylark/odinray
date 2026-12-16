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
	// A model file: OBJ or a Quake model, by its ending.
	ui.label(c, X, 226, "Model file")
	ui.text_field(c, IMPORT_FIELD, X, 238, W, 18, import_buf[:], &import_len)
	if ui.button(c, 61, X, 260, W, 18, "Import") && import_len > 0 {
		path := string(import_buf[:import_len])
		node, message := import_model(s, history, path)
		if node != 0 {
			selected = node
			edit_message = fmt.bprintf(edit_message_buf[:], "imported %s", path)
		} else {
			edit_message = fmt.bprintf(edit_message_buf[:], "could not import %s: %s", path, message)
		}
	}
	ui.tooltip(c, X, 260, W, 18, "Bring in an .obj, .gltf, .glb, .md3, .md2 or .mdl model")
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
		}
	}
	if ui.button(c, 58, X, 200, W, 18, "Terrain") {
		// A new landscape each time: the seed is the node's number.
		hf := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, seed = u64(len(s.nodes) + 1), roughness = 0.5}
		hf.samples = terrain.generate(hf.res[0], hf.seed, hf.roughness)
		material := scene.add_material(s, {color = {0.45, 0.55, 0.35}, roughness = 1})
		selected = scene.add_node_step(s, history, "Terrain", scene.Shape(hf), {s.camera.target.x, 0, s.camera.target.z}, material)
	}
	if ui.button(c, 63, X, 304, W, 18, "Player start") {
		// A player start origin sits 0.75 odinray units above the floor.
		at := maths.Vec3{s.camera.target.x, 0.75, s.camera.target.z}
		material := scene.Material_ID(0)
		if len(s.materials) == 0 do material = scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
		selected = scene.add_node_step(s, history, "Player start", scene.Node_Kind(scene.Player_Start{}), at, material)
	}
	ui.tooltip(c, X, 304, W, 18, "Where the player starts in an exported Quake level")
	if ui.button(c, 64, X, 326, W, 18, "Level room") {
		// A sealed starter room with its own light and player start, placed under the camera target.
		at := maths.Vec3{s.camera.target.x, 0, s.camera.target.z}
		material := scene.Material_ID(0)
		have_material := false
		for m, i in s.materials {
			if m.emission == {} {
				material = scene.Material_ID(i)
				have_material = true
				break
			}
		}
		if !have_material do material = scene.add_material(s, scene.Material{color = {0.62, 0.6, 0.56}, roughness = 0.85})
		selected = scene.add_room_node(s, history, at, material)
		edit_message = fmt.bprintf(edit_message_buf[:], "added Level room")
	}
	ui.tooltip(c, X, 326, W, 18, "A sealed room with a light and a player start")
	return selected
}
