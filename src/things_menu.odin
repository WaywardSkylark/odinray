// SPDX-License-Identifier: GPL-2.0-or-later
// The Things shelf's right-click menu and its keys: edit (in the tool for its kind), rename in place, look at, cut, copy, paste,
// duplicate, group, ungroup and delete, on the chosen thing or the Ctrl+click selection.
package main

import "core:math/linalg"
import "src:maths"
import "src:scene"
import "src:sound"
import "src:ui"

ID_THING_MENU :: 710
ID_THING_RENAME :: 711   // the name field a chip turns into while it is renamed

Thing_Action :: enum { Edit, Nodes, Texture, Rename, Look_At, Cut, Copy, Paste, Duplicate, Group, Ungroup, Delete }
THING_MENU_NAMES := [Thing_Action]string{
	.Edit = "Edit", .Nodes = "Edit nodes", .Texture = "Edit texture", .Rename = "Rename", .Look_At = "Look at", .Cut = "Cut", .Copy = "Copy", .Paste = "Paste",
	.Duplicate = "Duplicate", .Group = "Group", .Ungroup = "Ungroup", .Delete = "Delete",
}
THING_MENU_KEYS := [Thing_Action]string{
	.Edit = "", .Nodes = "", .Texture = "", .Rename = "F2", .Look_At = "F", .Cut = "Ctrl+X", .Copy = "Ctrl+C", .Paste = "Ctrl+V", .Duplicate = "", .Group = "", .Ungroup = "", .Delete = "Del",
}

thing_menu_x, thing_menu_y: int
thing_menu_on: scene.Node_ID   // the chip right-clicked; 0 for empty shelf space
thing_clip: scene.Scene        // what Cut and Copy took; Paste puts a fresh copy of it in
thing_clip_copied: bool        // Copy took it (the original is still there), not Cut
shelf_rename: scene.Node_ID    // the thing whose chip is a name field, or 0
shelf_rename_buf: [64]u8
shelf_rename_len: int

// The things an action works on: the selection and, when it has them, its Ctrl+click companions.
chosen_things :: proc(s: ^scene.Scene, selected: scene.Node_ID) -> []scene.Node_ID {
	out := make([dynamic]scene.Node_ID, context.temp_allocator)
	if n := scene.find_node(s, selected); n == nil || n.hidden do return out[:]
	append(&out, selected)
	if selected_also_for == selected {
		for id in selected_also do if n := scene.find_node(s, id); n != nil && !n.hidden do append(&out, id)
	}
	return out[:]
}

is_group :: proc(n: ^scene.Node) -> bool {
	if n == nil || n.hidden do return false
	_, ok := n.kind.(scene.Group)
	return ok
}

thing_action_applies :: proc(s: ^scene.Scene, a: Thing_Action, selected: scene.Node_ID) -> bool {
	things := chosen_things(s, selected)
	switch a {
	case .Edit, .Rename: return len(things) == 1
	case .Nodes:    return len(things) == 1 && nodes_model(s, things[0]) != nil
	case .Texture:  return len(things) == 1 && takes_look(scene.find_node(s, things[0]))
	case .Look_At, .Cut, .Copy, .Duplicate, .Delete: return len(things) > 0
	case .Paste:    return len(thing_clip.nodes) > 0
	case .Group:
		count := 0
		for id in things do if scene.can_group(scene.find_node(s, id)) do count += 1
		return count >= 2
	case .Ungroup:
		n := scene.find_node(s, selected)
		return len(things) == 1 && is_group(n) && n.parent == 0
	}
	return false
}

// Select what an action made: the first thing, with the rest as its Ctrl+click companions.
select_things :: proc(ids: []scene.Node_ID) -> scene.Node_ID {
	clear(&selected_also)
	if len(ids) == 0 do return 0
	append(&selected_also, ..ids[1:])
	selected_also_for = ids[0]
	return ids[0]
}

// Do one of the menu's actions. `on` is the chip right-clicked (a group there takes a paste
// inside it), 0 from a key or empty shelf space. Returns the selection after it.
thing_do :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, a: Thing_Action, selected: scene.Node_ID, on: scene.Node_ID = 0) -> scene.Node_ID {
	if !thing_action_applies(s, a, selected) do return selected
	things := chosen_things(s, selected)
	ui.clear_number_focus(c)
	switch a {
	case .Edit: thing_edit(s, h, selected)
	case .Nodes: nodes_edit_shown(s, selected)
	case .Texture: suite_edit_shown(s, h, suite_place_of(s, scene.find_node(s, selected)))
	case .Rename:
		n := scene.find_node(s, selected)
		if !shelf_open do set_folds(drawer = drawer_open, tray = tray_open, shelf = true)
		shelf_rename = selected
		shelf_rename_len = min(len(n.name), len(shelf_rename_buf))
		copy(shelf_rename_buf[:], n.name)
		c.focus_id, c.text_fresh = ID_THING_RENAME, true   // as a click on a field: typing replaces it
		c.text_start_len = min(shelf_rename_len, len(c.text_start))
		copy(c.text_start[:], shelf_rename_buf[:c.text_start_len])
	case .Look_At:
		lo, hi: maths.Vec3
		ok := false
		for id in things {
			l, u, got := node_bounds(s, id)
			if !got do continue
			if ok do lo, hi = linalg.min(lo, l), linalg.max(hi, u)
			else do lo, hi = l, u
			ok = true
		}
		if ok do focus_on_bounds(s, lo, hi, c.w, c.h)
	case .Copy:
		scene.destroy(&thing_clip)
		thing_clip = scene.copy_nodes(s, things)
		thing_clip_copied = true
	case .Cut:
		scene.destroy(&thing_clip)
		thing_clip = scene.copy_nodes(s, things)
		thing_clip_copied = false
		if scene.remove_nodes(s, h, things) do sound.play(.Delete)
		return select_things(nil)
	case .Paste:
		// A copy's paste sits a little off, each one further, so it shows; a cut's goes back where it was.
		if thing_clip_copied do for &n in thing_clip.nodes do if n.parent == 0 do n.xform.position += scene.DUPLICATE_OFFSET
		parent := on if is_group(scene.find_node(s, on)) else 0
		return select_things(scene.paste_nodes(s, h, &thing_clip, parent))
	case .Duplicate:
		return select_things(scene.duplicate_nodes(s, h, things))
	case .Group:
		if g := scene.group_nodes(s, h, things); g != 0 do return select_things({g})
	case .Ungroup:
		if scene.take_apart(s, h, selected) do return select_things(nil)
	case .Delete:
		if scene.remove_nodes(s, h, things) do sound.play(.Delete)
		return select_things(nil)
	}
	return selected
}

// The menu itself, drawn by the shelf while it is open; does the row chosen.
thing_menu :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	names, keys: [len(Thing_Action)]string
	off: [len(Thing_Action)]bool
	for a in Thing_Action {
		names[a], keys[a] = THING_MENU_NAMES[a], THING_MENU_KEYS[a]
		off[a] = !thing_action_applies(s, a, selected)
	}
	row := ui.menu(c, ID_THING_MENU, thing_menu_x, thing_menu_y, names[:], keys[:], off[:])
	if row < 0 do return selected
	return thing_do(c, s, h, Thing_Action(row), selected, thing_menu_on)
}

// Right-click on a chip (on = its thing) or on empty shelf space (on = 0): the menu opens at the
// pointer. A chip outside the selection becomes the selection; one inside it keeps it all.
thing_menu_open :: proc(c: ^ui.Context, on: scene.Node_ID, selected: scene.Node_ID) -> scene.Node_ID {
	selected := selected
	if on != 0 && on != selected && !(selected_also_for == selected && is_selected_also(on)) {
		selected = on
		clear(&selected_also)
	}
	thing_menu_x, thing_menu_y, thing_menu_on = c.pointer.x, c.pointer.y, on
	ui.menu_open(c, ID_THING_MENU)
	return selected
}
