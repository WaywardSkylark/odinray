// SPDX-License-Identifier: GPL-2.0-or-later
// The Things shelf as a tree of looks: each thing's material, pictures and level shaders under it,
// the materials nothing shows at the end, dragging them onto things, and Edit for every row.
package main

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:sound"
import "src:texture"
import "src:trace"
import "src:ui"

ID_SHELF_TREE :: 712
ID_LOOK_MENU :: 713

shelf_tree: bool   // the tree of looks is on; remembered in the settings file

set_shelf_tree :: proc(on: bool) {
	if on == shelf_tree do return
	shelf_tree = on
	if folds_settings_path == "" do return
	settings, ok := sound.read_settings(folds_settings_path)
	if !ok do return   // a file that can't be read is not written over with defaults
	settings.things_tree = on
	sound.save_settings(folds_settings_path, settings)
}

// What a shelf row is. Heading is the line above the materials nothing shows.
Shelf_What :: enum { Thing, Material, Picture, Shader, Heading }

// One material, picture or shader row, kept from frame to frame: the one picked, dragged or right-clicked.
Look_Ref :: struct {
	what:     Shelf_What,       // Thing: none
	node:     scene.Node_ID,    // the thing it is under; 0 for one nothing shows
	material: scene.Material_ID,
	group:    int,              // the model's group it is on, or -1: the material's
	key:      u32,              // the picture's interned key (see Shelf_Row.key)
}
shelf_look: Look_Ref       // the row picked, while its thing is the selection
look_menu_on: Look_Ref
shelf_drag: struct { look: Look_Ref, label: [32]u8, label_len: int, press: [2]int, on, moving: bool }
shelf_over: struct { on: bool, node: scene.Node_ID }   // the pointer is on the open shelf's list, and on whose row

// Whether a material or picture shows on it: shapes and models, not groups, lamps or markers.
takes_look :: proc(n: ^scene.Node) -> bool {
	if n == nil || n.hidden do return false
	_, is_shape := n.kind.(scene.Shape)
	return is_shape
}

// What tells a model group's picture apart: its file or name, never a whole picture held in the text.
@(private = "file")
group_picture :: proc(m: ^scene.Mesh, g: int) -> string {
	img := m.group_images[g] if g < len(m.group_images) else ""
	path := m.group_texture_paths[g] if g < len(m.group_texture_paths) else ""
	if path != "" && !strings.has_prefix(path, "data:") do return path
	return img if img != "" || path == "" else m.groups[g]
}

// The rows of one thing's looks.
look_rows :: proc(s: ^scene.Scene, rows: ^[dynamic]Shelf_Row, n: ^scene.Node, depth: int) {
	if !takes_look(n) do return
	for id in scene.node_looks(s, n) do if int(id) < len(s.materials) do material_rows(s, rows, n, id, depth)
	ref, is_mesh := mesh_ref_of(n)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	if m == nil do return
	first := len(rows)
	next: for name, g in m.groups {
		key := group_picture(m, g)
		if key == "" do continue
		for r in rows[first:] do if r.key == key do continue next
		// An imported level's group is named after its shader, which may show another picture.
		path := m.group_texture_paths[g] if g < len(m.group_texture_paths) else ""
		img := m.group_images[g] if g < len(m.group_images) else ""
		label := picture_short_name(img if img != "" else key)
		depth := depth
		if img == name && key == path && !texture.is_game_picture(path) {
			short := picture_short_name(name)
			if file := picture_short_name(path); !strings.equal_fold(filepath.stem(file), filepath.stem(short)) {
				append(rows, Shelf_Row{what = .Shader, node = n, depth = depth, group = g, key = fmt.tprintf("shader %s", name), label = short})
				depth += 1
				label = file
			}
		}
		append(rows, Shelf_Row{what = .Picture, node = n, depth = depth, group = g, key = key, label = label})
	}
}

@(private = "file")
material_rows :: proc(s: ^scene.Scene, rows: ^[dynamic]Shelf_Row, n: ^scene.Node, id: scene.Material_ID, depth: int) {
	m := &s.materials[id]
	append(rows, Shelf_Row{what = .Material, node = n, depth = depth, material = id, group = -1, label = material_label(m^, id)})
	first := len(rows)
	next: for p in scene.material_pictures(m) {
		key := scene.picture_name(p.picture)
		if key == "" do continue
		for r in rows[first:] do if r.key == key do continue next
		append(rows, Shelf_Row{what = .Picture, node = n, depth = depth + 1, material = id, group = -1, key = key, label = picture_short_name(key)})
	}
}

// Materials have no names: a ready-made one is called what the Preset list calls it.
material_label :: proc(m: scene.Material, id: scene.Material_ID) -> string {
	for p, i in MATERIAL_PRESETS do if m == p do return MATERIAL_PRESET_NAMES[i + 1]
	return fmt.tprintf("Material %d", int(id) + 1)
}

// Whether no thing on show has the material.
material_unused :: proc(s: ^scene.Scene, id: scene.Material_ID) -> bool {
	for &n in s.nodes do if takes_look(&n) && scene.node_wears(s, &n, id) do return false
	return true
}

// The materials nothing shows, under a heading at the end.
unused_rows :: proc(s: ^scene.Scene, rows: ^[dynamic]Shelf_Row) {
	used := make([]bool, len(s.materials), context.temp_allocator)
	for &n in s.nodes do if takes_look(&n) {
		if int(n.material) < len(used) do used[n.material] = true
		for id in scene.node_looks(s, &n) do if int(id) < len(used) do used[id] = true
	}
	headed := false
	for m, i in s.materials {
		if used[i] || m.gone do continue
		if !headed do append(rows, Shelf_Row{what = .Heading, label = "Not used"})
		headed = true
		material_rows(s, rows, nil, scene.Material_ID(i), 0)
	}
}

// Mark the rows whose material, picture or shader more than one thing has.
mark_shared :: proc(s: ^scene.Scene, rows: []Shelf_Row) {
	any := false
	for r in rows do if r.what != .Thing do any = true
	if !any do return
	Use :: struct { things: int, last: scene.Node_ID }
	materials := make([]int, len(s.materials), context.temp_allocator)
	pictures := make(map[string]Use, context.temp_allocator)
	count :: proc(pictures: ^map[string]Use, key: string, id: scene.Node_ID) {
		if key == "" do return
		u := pictures[key]
		if u.last != id do pictures[key] = {u.things + 1, id}
	}
	for &n in s.nodes do if takes_look(&n) {
		for id in scene.node_looks(s, &n) do if int(id) < len(materials) {
			materials[id] += 1
			for p in scene.material_pictures(&s.materials[id]) do count(&pictures, scene.picture_name(p.picture), n.id)
		}
		ref, is_mesh := mesh_ref_of(&n)
		m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
		if m == nil do continue
		for g in 0 ..< len(m.groups) {
			count(&pictures, group_picture(m, g), n.id)
		}
	}
	for &r in rows {
		#partial switch r.what {
		case .Material: r.shared = materials[r.material]
		case .Picture:  r.shared = pictures[r.key].things
		}
	}
}

look_ref :: proc(r: Shelf_Row) -> Look_Ref {
	return {what = r.what, node = r.node.id if r.node != nil else 0, material = r.material, group = r.group, key = scene.picture_intern(r.key)}
}

// Whether a row shows what is picked: every row of a shared one does.
look_chosen :: proc(r: Shelf_Row) -> bool {
	if r.what != shelf_look.what do return false
	if r.what == .Material do return r.material == shelf_look.material
	return r.key != "" && r.key == scene.picture_name(shelf_look.key)
}

// The thing Surface works on: the selection, or a stand-in for a material picked under Not used, or
// for one that only some faces of the selection wear.
look_node :: proc(s: ^scene.Scene, selected: scene.Node_ID) -> ^scene.Node {
	@(static) stand_in: scene.Node
	if n := scene.find_node(s, selected); n != nil {
		if n.hidden do return nil
		if shelf_look.what != .Material || shelf_look.node != n.id || shelf_look.material == n.material || !scene.node_wears(s, n, shelf_look.material) do return n
		stand_in = n^
		stand_in.material = shelf_look.material
		return &stand_in
	}
	if shelf_look.what == .Thing || shelf_look.node != 0 || int(shelf_look.material) >= len(s.materials) || s.materials[shelf_look.material].gone do return nil
	stand_in = {name = material_label(s.materials[shelf_look.material], shelf_look.material), kind = scene.Shape(scene.Plane{}), xform = scene.IDENTITY, material = shelf_look.material}
	return &stand_in
}

look_icon :: proc(what: Shelf_What) -> ui.Icon {
	#partial switch what {
	case .Material: return .Sphere   // a ball in its colour
	case .Shader:   return .Paint
	}
	return .Textures
}

look_tip :: proc(r: Shelf_Row) -> string {
	kind := "Material" if r.what == .Material else ("Shader" if r.what == .Shader else "Picture")
	if r.shared > 1 do return fmt.tprintf("%s %s: the same one is on %d things. Drag it onto another", kind, r.label, r.shared)
	return fmt.tprintf("%s %s: click to open it, or drag it onto a thing", kind, r.label)
}

// A click on a row: its thing is selected and the look opens in Surface. Nothing in the scene changes.
look_open :: proc(look: Look_Ref) -> scene.Node_ID {
	shelf_look = look
	if edit.on do edit_leave()
	if look.what == .Material do surface_show(.Material)
	else do textures_show(.Picture)
	return look.node
}

// Edit on a material row opens it in Surface > Material; on a picture or shader, Edit flat.
look_edit :: proc(s: ^scene.Scene, h: ^scene.History, look: Look_Ref) -> scene.Node_ID {
	selected := look_open(look)
	if look.what == .Material do return selected
	ok := false
	why := "it can't be read"
	if look.group >= 0 do ok = flat_open(s, h, scene.find_node(s, look.node), look.group)
	else if int(look.material) < len(s.materials) && s.materials[look.material].pattern.picture == look.key do ok, why = look_edit_flat(s, h, look.material)
	else do why = "it is part of the material's nodes"
	if !ok do edit_message = fmt.bprintf(edit_message_buf[:], "Edit flat can't open this picture: %s", why)
	return selected
}

// Put a row's material or picture on a thing: one undo step.
look_drop :: proc(s: ^scene.Scene, h: ^scene.History, look: Look_Ref, on: scene.Node_ID) -> (ok: bool, why: string) {
	n := scene.find_node(s, on)
	if !takes_look(n) do return false, "let it go on a shape or a model"
	if look.what == .Material {
		v := scene.node_values(n)
		v.material = look.material
		return scene.set_node(s, h, on, v, false), ""
	}
	path := scene.picture_name(look.key)
	if look.group >= 0 {
		ref, is_mesh := mesh_ref_of(scene.find_node(s, look.node))
		m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
		if m == nil || look.group >= len(m.groups) do return false, "its model is gone"
		path = m.group_images[look.group] if look.group < len(m.group_images) else ""
		if !texture.texture_is_painted(path) do path = texture.resolve_mesh_group_image(m, look.group)
	}
	return look_drop_picture(s, h, on, path)
}

// The thing a material or picture let go at x, y goes on; `thing` is false on the shelf's empty space.
look_drop_at :: proc(c: ^ui.Context, s: ^scene.Scene, x, y: int) -> (id: scene.Node_ID, thing: bool) {
	if shelf_over.on do return shelf_over.node, shelf_over.node != 0
	ray := scene.camera_ray(s.camera, f32(x) / f32(c.w), f32(y) / f32(c.h), f32(c.w) / f32(c.h))
	_, id, _ = trace.pick_part(s, ray, planes = true)   // the shape itself, not the group it is in
	return id, true
}

// Whether a material or picture is being dragged, from the shelf or the library.
look_dragging :: proc(c: ^ui.Context) -> (on, from_library: bool) {
	if shelf_drag.on && abs(c.pointer.x - shelf_drag.press.x) + abs(c.pointer.y - shelf_drag.press.y) > 4 do shelf_drag.moving = true
	return look_carried()
}
look_carried :: proc() -> (on, from_library: bool) {
	if shelf_drag.moving do return true, false
	if !library.dragging do return false, false
	item := library_find(library.picked)
	return item != nil && (item.kind == .Material || item.kind == .Picture), true
}

// The thing at pixel x, y of the last viewport picture that would take what is dragged, ground too:
// it is ringed. 0 when nothing would.
drop_target :: proc(s: ^scene.Scene, view: ^raster.Target, x, y: int) -> scene.Node_ID {
	if x < 0 || y < 0 || x >= view.w || y >= view.h do return 0
	if drops_in_sky(1) do return 0   // a game's sky goes nowhere else
	n := scene.find_node(s, scene.Node_ID(view.ids[y * view.w + x]))
	return n.id if takes_look(n) && !n.reference else 0
}

// Whether what is dragged out of the library goes in the sky when it is let go on this thing (0: past everything).
drops_in_sky :: proc(on: scene.Node_ID) -> bool {
	item := library_find(library.picked)
	return library.dragging && item != nil && (item.sky || item.kind == .Picture && on == 0)
}

// Its name above the pointer: a ground that fills the view has no edge to ring.
draw_drop_name :: proc(c: ^ui.Context, s: ^scene.Scene, id: scene.Node_ID) {
	n := scene.find_node(s, id)
	if carried, _ := look_carried(); !carried || ui_covers(c.pointer.x, c.pointer.y, c.w, c.h) do return
	text := "in the sky"
	if n != nil do text = fmt.tprintf("on %s", shelf_label(n.name, 120))
	else if on, _ := look_drop_at(c, s, c.pointer.x, c.pointer.y); !drops_in_sky(on) do return
	r := ui.Rect{c.pointer.x + 8, c.pointer.y - 16, ui.text_width(text) + 8, 14}
	ui.fill_at(c, ui.viewport(c), r.x, r.y, r.w, r.h, ui.COLORS.accent)
	ui.text_at(c, r, r.x + 4, r.y + 4, text, ui.COLORS.text)
}

// A press on a look's row: moving away from there drags it.
look_press :: proc(c: ^ui.Context, r: Shelf_Row) {
	shelf_drag = {look = look_ref(r), press = {c.pointer.x, c.pointer.y}, on = true}
	shelf_drag.label_len = copy(shelf_drag.label[:], shelf_label(r.label, 90))
}

// The dragged row's name follows the pointer; letting go over a thing's row or a thing in the view
// puts it there.
look_drag :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	if !shelf_drag.on do return selected
	x, y := c.pointer.x, c.pointer.y
	if c.pointer.down && !c.pointer.released {
		if !shelf_drag.moving do return selected
		label := string(shelf_drag.label[:shelf_drag.label_len])
		r := ui.Rect{x + 8, y + 4, ui.text_width(label) + 8, panellayout.SHELF_ROW_H - 4}
		ui.draw_bevel(c, ui.viewport(c), r, ui.COLORS.field, true)
		ui.text_at(c, r, r.x + 4, r.y + 4, label, ui.COLORS.text)
		return selected
	}
	dropped := shelf_drag.moving && c.pointer.released && !ui.pointer_held(c)
	look := shelf_drag.look
	shelf_drag = {}
	if !dropped || !shelf_over.on && ui_covers(x, y, c.w, c.h) do return selected
	on, thing := look_drop_at(c, s, x, y)
	if !thing || shelf_over.on && on == look.node do return selected   // let go where it was
	ok, why := look_drop(s, h, look, on)
	sound.play(.Add if ok else .Error)
	if !ok {
		edit_message = fmt.bprintf(edit_message_buf[:], "it can't go there: %s", why)
		return selected
	}
	clear(&selected_also)
	return on
}

// The right-click menu of a material, picture or shader row.
look_menu :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	id := look_menu_on.material
	spare := look_menu_on.what == .Material && int(id) < len(s.materials)
	for &n in s.nodes do if !n.hidden && scene.node_wears(s, &n, id) do spare = false
	switch ui.menu(c, ID_LOOK_MENU, thing_menu_x, thing_menu_y, {"Edit", "Edit texture", "Delete"}, {"", "", ""}, {false, look_menu_on.what == .Material, !spare}) {
	case 0: return look_edit(s, h, look_menu_on)
	case 1:
		look := look_menu_on
		if look.group >= 0 {
			if ref, is_mesh := mesh_ref_of(scene.find_node(s, look.node)); is_mesh do suite_edit_shown(s, h, {on = true, material = -1, mesh = ref.mesh, group = look.group})
		} else if int(id) < len(s.materials) && s.materials[id].pattern.kind == .Picture && s.materials[id].pattern.picture == look.key {
			suite_edit_shown(s, h, {on = true, material = int(id)})
		} else do edit_message = "This picture is part of the material's nodes: the Texture suite can't open it"
	case 2:
		if !spare do break
		m := s.materials[id]
		m.gone = true
		scene.set_material(s, h, id, m)
		sound.play(.Delete)
	}
	return selected
}

// Open the tool a thing is changed with.
thing_edit :: proc(s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID) {
	n := scene.find_node(s, id)
	if n == nil || n.hidden do return
	if edit.on do edit_leave()
	if build.on do build_close()   // it would stay over Shape
	switch k in n.kind {
	case scene.Shape:
		if _, terrain := k.(scene.Heightfield); terrain {
			show_tool(panellayout.TAB_SHAPE)
			sculpt_mode = true
			return
		}
		if ref, is_mesh := k.(scene.Mesh_Ref); is_mesh {
			if m := scene.find_mesh(s, ref.mesh); m != nil && len(m.bones) > 0 {
				show_tool(panellayout.TAB_RIG)
				return
			}
		}
		show_tool(panellayout.TAB_SHAPE)   // all there is for a ground plane
		if can_edit_shape(n) && make_editable(s, h, id) do edit_enter(s, id)
	case scene.CSG_Op, scene.Group:
		show_tool(panellayout.TAB_SHAPE)
	case scene.Lamp:
		show_tool(panellayout.TAB_SKY)
		light_part = .Lamps
	case scene.Player_Start, scene.Item, scene.Jump_Pad, scene.Teleporter, scene.Arrival:
		show_tool(panellayout.TAB_LEVEL)
		level_part = .Things
	}
}
