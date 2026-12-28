// SPDX-License-Identifier: GPL-2.0-or-later
// The title bar's File menu: New, Open, Save, Save as, Import, Export (a second menu: the model as
// OBJ, glTF or into a package, the player, the picture, the level) and Settings (sounds, colours, export folders).
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "src:meshio"
import "src:panellayout"
import "src:scene"
import "src:games/quake3"
import "src:levels"
import "src:ui"

ID_FILE_BUTTON :: 735
ID_EXPORT_MENU :: 734

File_Row :: enum { New, Open, Save, Save_As, Import, Export, Settings }
// The rows in File_Row's order, and each one's key.
FILE_ROW_NAMES :: [len(File_Row)]string{"New", "Open...", "Save", "Save as...", "Import...", "Export", "Settings..."}
FILE_ROW_KEYS :: [len(File_Row)]string{"Ctrl+N", "Ctrl+O", "Ctrl+S", "Ctrl+Shift+S", "", ">", ""}

Export_Row :: enum { Model_OBJ, Model_GLTF, Player, Picture, Level, Package }
// The rows in Export_Row's order, and what each one writes.
EXPORT_ROW_NAMES :: [len(Export_Row)]string{"Model as OBJ", "Model as glTF", "Player", "Picture", "Level", "Model into package"}
EXPORT_ROW_KEYS :: [len(Export_Row)]string{".obj", ".glb", ".pk3", "F12", "", ".md3"}

export_menu_x, export_menu_y: int

// Whether an Export row can do anything for the selected thing.
export_row_applies :: proc(s: ^scene.Scene, row: Export_Row, selected: scene.Node_ID) -> bool {
	n := scene.find_node(s, selected)
	switch row {
	case .Model_OBJ, .Model_GLTF, .Package:
		return n != nil && !n.hidden && can_edit_shape(n)
	case .Player:
		if n == nil || n.hidden do return false
		ref, is_mesh := mesh_ref_of(n)
		if !is_mesh do return false
		m := scene.find_mesh(s, ref.mesh)
		if m == nil || len(m.bones) == 0 do return false
		_, why := quake3.player_bones(m^)
		return why == ""
	case .Picture, .Level:
		return true
	}
	return false
}

// The File button, its menu and the Export menu beside it. Picks go to the main loop through
// want_file_action, want_save_picture and want_export; model and player exports run at once and
// say how they went on the status line.
file_menu :: proc(c: ^ui.Context, s: ^scene.Scene, selected: scene.Node_ID) {
	r := ui.Rect{panellayout.TOP_FILE_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_FILE_W, panellayout.TOP_BUTTON_H}
	open := c.open_id == ID_FILE || c.open_id == ID_EXPORT_MENU
	if ui.block_button(c, ID_FILE_BUTTON, r, "File", ui.COLORS.hover if open else ui.COLORS.button) {
		ui.menu_open(c, ID_FILE)
	}
	// No tip while a menu is open: it would cover the first row.
	if !open do ui.tooltip(c, r.x, r.y, r.w, r.h, "New, Open, Save, Import, Export and Settings")

	names, keys := FILE_ROW_NAMES, FILE_ROW_KEYS
	row := ui.menu(c, ID_FILE, r.x, panellayout.TOP_H, names[:], keys[:], nil)   // under the title bar
	if row >= 0 {
		switch File_Row(row) {
		case .New:      want_file_action = .New
		case .Open:     want_file_action = .Open
		case .Save:     want_file_action = .Save
		case .Save_As:  want_file_action = .Save_As
		case .Import:   want_file_action = .Import
		case .Export:
			// Beside the File list's Export row; the kit shows one list at a time, so this one replaces it.
			o := ui.Overlay{rect = {r.x, panellayout.TOP_H, 0, 0}, clip = ui.viewport(c), count = len(names)}
			for i in 0 ..< len(names) do o.names[i], o.hints[i] = names[i], keys[i]
			list := ui.dropdown_list_rect(c, o)
			export_menu_x, export_menu_y = list.x + list.w, list.y + int(File_Row.Export) * ui.ROW_H
			ui.menu_open(c, ID_EXPORT_MENU)
		case .Settings: settings_open()
		}
	}

	ex_names, ex_keys := EXPORT_ROW_NAMES, EXPORT_ROW_KEYS
	off: [len(Export_Row)]bool
	for e in Export_Row do off[int(e)] = !export_row_applies(s, e, selected)
	pick := ui.menu(c, ID_EXPORT_MENU, export_menu_x, export_menu_y, ex_names[:], ex_keys[:], off[:])
	if pick >= 0 do export_do(s, Export_Row(pick), selected)
}

export_do :: proc(s: ^scene.Scene, row: Export_Row, selected: scene.Node_ID) {
	n := scene.find_node(s, selected)
	if row != .Picture && row != .Level && export_held(s, row, selected) do return
	switch row {
	case .Model_OBJ, .Model_GLTF:
		if n == nil do return
		m, owned := export_mesh_of(s, n)
		if m == nil do return
		edit_message = export_mesh(s, n, m) if row == .Model_OBJ else export_mesh_gltf(s, m, n)
		if row == .Model_OBJ do edit_message = nodes_left_out(s, n, edit_message)
		if owned do scene.mesh_destroy(m)
	case .Player:
		ref, is_mesh := mesh_ref_of(n)
		if !is_mesh do return
		if m := scene.find_mesh(s, ref.mesh); m != nil {
			edit_message = nodes_left_out(s, n, rig_export_player(s, n, m^))
			rig_player_for, rig_player_status = selected, edit_message   // Rig's own line says it too
		}
	case .Package:
		if n != nil do edit_message = fmt.bprintf(edit_message_buf[:], "%s", pakdin_put_model(s, n))
	case .Picture: want_save_picture = true
	case .Level:   want_export = true
	}
}

// A thing's material as a game export takes it.
export_look :: proc(s: ^scene.Scene, n: ^scene.Node) -> levels.Material {
	return material_export(s, n.material)
}

@(private = "file")
material_export :: proc(s: ^scene.Scene, id: scene.Material_ID) -> levels.Material {
	if int(id) >= len(s.materials) do return {color = {1, 1, 1}}
	m := s.materials[id]
	look := levels.Material{color = m.color, pattern = m.pattern, graph = m.graph}
	if s.level.game == GAME_BOXER {
		look.metal, look.roughness, look.transmission = m.metal, m.roughness, m.transmission
		look.glows = m.emission != {}
	}
	return look
}

// The same for each group of its mesh. Temp memory.
export_looks :: proc(s: ^scene.Scene, n: ^scene.Node, m: ^scene.Mesh) -> []levels.Material {
	looks := make([]levels.Material, max(len(m.groups), 1), context.temp_allocator)
	for &look, g in looks {
		id := scene.face_material(n, m, g)
		look = material_export(s, id)
		if g < len(m.group_shaders) && m.group_shaders[g] != "" && int(id) < len(s.materials) {
			// Imported models start with a neutral tint and roughness 0.7.
			a := s.materials[id]
			neutral := a.color == scene.Vec3{1,1,1} || a.color == scene.Vec3{0.7,0.7,0.7}
			look.changed_look = scene.group_look(m^, g) != 0 || !neutral || a.roughness != 0.7 || a.metal != 0 ||
				a.transmission != 0 || a.emission != {} || a.pattern.kind != .None || a.graph.count != 0
		}
	}
	return looks
}

// The material of each group of a mesh with several looks, nil when it has one. Temp memory.
mesh_looks :: proc(s: ^scene.Scene, n: ^scene.Node, m: ^scene.Mesh) -> []scene.Material {
	if len(m.group_look) == 0 do return nil
	looks := make([]scene.Material, len(m.groups), context.temp_allocator)
	for &look, g in looks {
		if id := int(scene.face_material(n, m, g)); id < len(s.materials) do look = s.materials[id]
	}
	return looks
}

// Whether a thing's material is made of nodes.
@(private = "file")
node_material :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	for id in scene.node_looks(s, n) do if int(id) < len(s.materials) && s.materials[id].graph.count > 0 do return true
	return false
}

// An export's message, saying so when its format has no place for the material's nodes.
@(private = "file")
nodes_left_out :: proc(s: ^scene.Scene, n: ^scene.Node, message: string) -> string {
	if !node_material(s, n) || !(strings.has_prefix(message, "wrote ") || strings.has_prefix(message, "Wrote ")) do return message
	return fmt.bprintf(edit_message_buf[:], "%s", fmt.tprintf("%s, without its material's nodes (glTF keeps them, as pictures)", message))
}

@(private = "file")
shape_mesh: scene.Mesh

// The mesh a thing exports as: its own, or one made from a plain shape (owned: the caller
// destroys it).
export_mesh_of :: proc(s: ^scene.Scene, n: ^scene.Node) -> (m: ^scene.Mesh, owned: bool) {
	if ref, is_mesh := mesh_ref_of(n); is_mesh do return scene.find_mesh(s, ref.mesh), false
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return nil, false
	made, ok := scene.mesh_from_shape(shape, n.detail)
	if !ok do return nil, false
	shape_mesh = made
	return &shape_mesh, true
}

// Write the mesh as "<name>.glb" where models go, in the thing's colour. Replacing a file takes a
// second pick, like Save OBJ.
export_mesh_gltf :: proc(s: ^scene.Scene, m: ^scene.Mesh, n: ^scene.Node) -> string {
	clean, _ := strings.replace_all(n.name if n.name != "" else "mesh", "/", "_", context.temp_allocator)
	clean, _ = strings.replace_all(clean, "\\", "_", context.temp_allocator)
	path, path_ok, why := export_path(.Model, fmt.tprintf("%s.glb", clean))
	if !path_ok do return fmt.bprintf(edit_message_buf[:], "%s", why)
	if os.exists(path) && path != export_armed {
		export_armed = string(export_armed_buf[:copy(export_armed_buf[:], path)])
		return fmt.bprintf(edit_message_buf[:], "%s exists: pick Export > Model as glTF again to replace it", path)
	}
	export_armed = ""
	ok, message := write_mesh_gltf(path, m^, mesh_look(s, n, m^), scene.node_world_xform(s, n), mesh_looks(s, n, m))
	if !ok do return fmt.bprintf(edit_message_buf[:], "COULD NOT WRITE %s: %s", path, message)
	if message != "" do return fmt.bprintf(edit_message_buf[:], "wrote %s: %s", path, message)
	return fmt.bprintf(edit_message_buf[:], "wrote %s", path)
}

// The material a thing's mesh is written in.
mesh_look :: proc(s: ^scene.Scene, n: ^scene.Node, m: scene.Mesh) -> scene.Material {
	if int(n.material) >= 0 && int(n.material) < len(s.materials) do return s.materials[int(n.material)]
	return {color = m.import_color if m.has_import_color else {1, 1, 1}, roughness = 1}
}

write_mesh_gltf :: proc(path: string, m: scene.Mesh, look: scene.Material, placed: scene.Transform, looks: []scene.Material = nil) -> (ok: bool, message: string) {
	if look.graph.count > 0 do ok, message = meshio.save_glb_nodes(path, m, look, placed, looks)
	else {
		bake := meshio.Nodes_Bake{metal = look.metal, roughness = look.roughness}
		if len(looks) > 0 do bake.glow = look.emission   // as its other looks have theirs
		ok, message = meshio.save_glb(path, m, look.color, &bake, looks = looks)
	}
	// shortcut: a picked faces' look made of nodes is written as its colour, until bake_nodes can take a part of a mesh
	for l, g in looks do if ok && message == "" && l.graph.count > 0 && scene.group_look(m, g) != 0 do message = "a look made of nodes on some of its faces became a plain colour"
	return
}

// The MD3 of a thing and its pictures, as Quake III takes them, under the name `stem` in a package (see quake3.build_model).
model_files :: proc(s: ^scene.Scene, n: ^scene.Node, m: ^scene.Mesh, stem: string) -> (files: [dynamic]quake3.Zip_Entry, ok: bool, message: string) {
	mesh := m^
	baked: scene.Mesh
	defer scene.mesh_destroy(&baked)
	if len(m.keys) > 0 {
		baked = scene.mesh_bake_keys(m^)
		mesh = baked
	}
	looks := export_looks(s, n, m)
	ref, is_mesh := mesh_ref_of(n)
	return quake3.build_model(quake3.model_to_export(mesh, looks, scene.node_world_xform(s, n).scale, model_game(s.level.game)), looks, stem, !is_mesh || check_optimized(ref.mesh), model_game(s.level.game), is_mesh && check_far(ref.mesh))
}
