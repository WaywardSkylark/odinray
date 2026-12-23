// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the game-item Add row, Shape tab controls and viewport marker. No game data.
package tests

import "core:testing"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:trace"
import "src:ui"
import app "src:."

@(private="file")
item_ui_canvas_make :: proc(w, h: int) -> []u32 {
	return make([]u32, w * h)
}

@(private="file")
item_ui_press :: proc(c: ^ui.Context, x, y: int) {
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
}

@(private="file")
item_ui_release :: proc(c: ^ui.Context, x, y: int) {
	c.pointer = ui.Pointer{x = x, y = y, down = false, released = true}
}

@(private="file")
item_ui_clear_pointer :: proc(c: ^ui.Context) {
	c.pointer = ui.Pointer{x = -1, y = -1}
}

@(private="file")
item_ui_count_color :: proc(pixels: []u32, color: u32) -> int {
	n := 0
	for p in pixels do if p == color do n += 1
	return n
}

@(test)
item_ui_layout_rows_fit_360 :: proc(t: ^testing.T) {
	inner := panellayout.PANEL_W - 8

	// Add tab: Import, then Import whole player (for a player part), Lamp and Lathe.
	testing.expectf(t, panellayout.ADD_IMPORT_Y + panellayout.ADD_BUTTON_H <= panellayout.ADD_PLAYER_Y,
		"Import clears the next row")
	testing.expectf(t, panellayout.ADD_LAST_Y + panellayout.ADD_BUTTON_H <= panellayout.PANEL_BOTTOM,
		"the last Add row fits above the panel bottom, got %d", panellayout.ADD_LAST_Y + panellayout.ADD_BUTTON_H)
	testing.expectf(t, panellayout.PANEL_BOTTOM <= 360, "the panel bottom fits a 360 px window")
	_ = inner

	// Shape tab item rows: X/Y/Z, Kind dropdown, then Delete; no overlap and above Look at it.
	testing.expectf(t, panellayout.ITEM_X_Y == panellayout.CONTENT_Y + 20 && panellayout.ITEM_Y_Y == panellayout.CONTENT_Y + 39 && panellayout.ITEM_Z_Y == panellayout.CONTENT_Y + 58,
		"item position rows match the Shape tab X/Y/Z rows")
	testing.expectf(t, panellayout.ITEM_Z_Y + panellayout.ITEM_ROW_H <= panellayout.ITEM_KIND_Y,
		"item Z clears the Kind row")
	testing.expectf(t, panellayout.ITEM_KIND_Y + panellayout.ITEM_ROW_H <= panellayout.ITEM_DELETE_Y,
		"the Kind row clears Delete")
	testing.expectf(t, panellayout.ITEM_DELETE_Y + panellayout.ITEM_ROW_H <= panellayout.LOOK_Y,
		"item Delete clears Look at it")
	testing.expectf(t, panellayout.ITEM_DELETE_Y + panellayout.ITEM_ROW_H <= panellayout.PANEL_BOTTOM,
		"item Delete stays inside the panel")
	testing.expectf(t, ui.text_width(panellayout.ITEM_KIND_LABEL) + ui.PAD <= panellayout.ITEM_KIND_LABEL_W,
		"the Kind label fits its %d px column", panellayout.ITEM_KIND_LABEL_W)

	// The dropdown lists all 31 display names, grouped: health, armor, weapons, ammo, powerups.
	expected := [31]string{
		"Small health", "Health", "Large health", "Mega health", "Armor shard", "Armor", "Heavy armor",
		"Shotgun", "Machine gun", "Grenade launcher", "Rocket launcher", "Lightning gun", "Railgun", "Plasma gun", "BFG",
		"Shells", "Bullets", "Grenades", "Rockets", "Lightning", "Cells", "Slugs", "BFG ammo",
		"Quad damage", "Haste", "Regeneration", "Invisibility", "Battle suit", "Flight", "Medkit", "Hand teleporter",
	}
	kinds := app.ITEM_KINDS
	testing.expectf(t, len(kinds) == len(expected) && len(kinds) == len(scene.Item_Kind), "every item kind is in the dropdown once, got %d", len(kinds))
	testing.expectf(t, ui.MAX_DROPDOWN_ROWS >= len(expected),
		"the dropdown can show all 31 item kinds, has %d rows", ui.MAX_DROPDOWN_ROWS)
	testing.expectf(t, len(expected) * ui.ROW_H <= 360, "the whole list fits the smallest window")
	kind_w := inner - panellayout.ITEM_KIND_LABEL_W
	testing.expectf(t, kind_w > 0, "the item Kind dropdown has positive width")
	for kind, i in kinds {
		name := scene.item_display_name(kind)
		testing.expectf(t, name == expected[i], "item kind %d is %s, got %s", i, expected[i], name)
		needed := ui.text_width(name) + 2 * ui.PAD + ui.GLYPH_W
		testing.expectf(t, kind_w >= needed,
			"the item Kind dropdown needs %d px for %s, has %d px", needed, name, kind_w)
	}
}



@(test)
item_ui_add_helper_placement_and_undo :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := app.add_game_item(&s, &h, .Rocket_Launcher, {1.5, 0.35, -2})
	node := scene.find_node(&s, id)
	testing.expect(t, node != nil, "add_game_item creates a node")
	if node == nil do return
	item, is_item := node.kind.(scene.Item)
	testing.expect(t, is_item && item.kind == .Rocket_Launcher, "helper keeps the requested kind")
	testing.expect(t, node.name == "Rocket launcher", "node is named after the item, got %s", node.name)
	testing.expectf(t, node.xform.position == scene.Vec3{1.5, 0.35, -2},
		"helper places the item at the given position, got %v", node.xform.position)
	testing.expectf(t, h.at == 1, "adding an item is one undo step, at %d", h.at)
	testing.expect(t, scene.undo(&s, &h) && node.hidden, "undo hides the item")
	testing.expect(t, scene.redo(&s, &h) && !node.hidden, "redo shows the item")
}

@(test)
item_ui_shape_kind_dropdown_rename_one_action :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := app.add_game_item(&s, &h, .Health, {0, 0.5, 0})
	node := scene.find_node(&s, id)
	if node == nil do return
	canvas := item_ui_canvas_make(200, 360)
	defer delete(canvas)
	c := ui.Context{framebuffer = canvas, w = 200, h = 360, pointer = {x = -1, y = -1}}

	// Open the Kind dropdown with a click on its control.
	// the whole width: it lists the Level drawer's game's pickups (Quake's here) by their own names
	control_x := panellayout.content_x(c.w) + panellayout.CONTENT_W / 2
	control_y := panellayout.ITEM_KIND_Y + panellayout.ITEM_ROW_H / 2
	item_ui_press(&c, control_x, control_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	item_ui_release(&c, control_x, control_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	testing.expect(t, c.open_id == 94, "the Kind dropdown opens")

	// The whole list shows; pick the Rocket Launcher.
	list := ui.dropdown_list_rect(&c, c.overlay)
	choices, _ := app.item_kind_choices(s.level.game, .Health)
	testing.expectf(t, list.h == len(choices) * ui.ROW_H, "the whole list shows: %d px", list.h)
	rocket := 0
	for it, i in choices do if it.kind == .Rocket_Launcher do rocket = i
	row_y := list.y + rocket * ui.ROW_H + ui.ROW_H / 2
	row_x := list.x + 20
	item_ui_press(&c, row_x, row_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	ui.overlays(&c)
	item_ui_release(&c, row_x, row_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	ui.overlays(&c)
	item_ui_clear_pointer(&c)
	_ = app.shape_tab(&c, &s, &h, id, node)

	node = scene.find_node(&s, id)
	kind, is_item := node.kind.(scene.Item)
	testing.expect(t, is_item && kind.kind == .Rocket_Launcher, "choosing a row changes the item kind")
	testing.expectf(t, node.name == "Rocket Launcher", "changing kind renames the node, got %s", node.name)
	testing.expectf(t, h.at == 3, "kind change and rename are recorded together as one action (at %d)", h.at)

	testing.expect(t, scene.undo(&s, &h), "one undo works")
	testing.expectf(t, h.at == 1, "one undo reverts the whole kind change action, at %d", h.at)
	node = scene.find_node(&s, id)
	kind, is_item = node.kind.(scene.Item)
	testing.expect(t, is_item && kind.kind == .Health, "undo restores the old kind")
	testing.expectf(t, node.name == "Health", "undo restores the old name, got %s", node.name)
	testing.expect(t, scene.redo(&s, &h), "redo works")
	node = scene.find_node(&s, id)
	kind, is_item = node.kind.(scene.Item)
	testing.expect(t, is_item && kind.kind == .Rocket_Launcher && node.name == "Rocket Launcher",
		"redo restores the new kind and name")
}

@(test)
item_ui_shape_position_and_delete :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	id := scene.add_node(&s, "Armor", scene.Node_Kind(scene.Item{kind = .Armor}), {0, 0.5, 0}, mat)
	node := scene.find_node(&s, id)
	if node == nil do return
	canvas := item_ui_canvas_make(200, 360)
	defer delete(canvas)
	c := ui.Context{framebuffer = canvas, w = 200, h = 360, pointer = {x = -1, y = -1}}

	// Drag the X label: the item moves and the whole drag is one undo step.
	x_y := panellayout.ITEM_X_Y + panellayout.ITEM_ROW_H / 2
	at_before := h.at
	item_ui_press(&c, panellayout.content_x(c.w) + 6, x_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	c.pointer = ui.Pointer{x = panellayout.content_x(c.w) + 16, y = x_y, down = true}
	_ = app.shape_tab(&c, &s, &h, id, node)
	item_ui_release(&c, panellayout.content_x(c.w) + 16, x_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	node = scene.find_node(&s, id)
	testing.expectf(t, abs(node.xform.position.x - 0.2) < 1e-4,
		"dragging X moves the item, got %v", node.xform.position.x)
	testing.expectf(t, h.at == at_before + 1, "dragging one position field is one undo step, at %d", h.at)
	testing.expect(t, scene.undo(&s, &h), "undo moves the item back")
	node = scene.find_node(&s, id)
	testing.expectf(t, abs(node.xform.position.x) < 1e-4, "undo restores X, got %v", node.xform.position.x)

	// Items have no Scale, Turn or Tilt: dragging those old rows changes nothing.
	item_ui_clear_pointer(&c)
	scale_before := node.xform.scale
	rot_before := node.xform.rotation
	// Where Scale and Tilt used to sit; the Kind row is a list the whole width now.
	for y in ([2]int{panellayout.ITEM_KIND_Y + panellayout.ITEM_ROW_H / 2, panellayout.CONTENT_Y + 115}) {
		item_ui_press(&c, panellayout.content_x(c.w) + 6, y)
		_ = app.shape_tab(&c, &s, &h, id, node)
		c.pointer = ui.Pointer{x = panellayout.content_x(c.w) + 26, y = y, down = true}
		_ = app.shape_tab(&c, &s, &h, id, node)
		item_ui_release(&c, panellayout.content_x(c.w) + 26, y)
		_ = app.shape_tab(&c, &s, &h, id, node)
	}
	node = scene.find_node(&s, id)
	testing.expect(t, node.xform.scale == scale_before, "item Scale is unchanged")
	testing.expect(t, node.xform.rotation == rot_before, "item Turn and Tilt are unchanged")
	testing.expectf(t, h.at == at_before, "those drags add no undo step, at %d", h.at)
	ui.menu_close(&c)   // a press on the Kind row opened its list
	ui.overlays(&c)     // the frame's end, as in the window: the button is up, so the click is over

	// Delete uses remove_node and is undoable.
	item_ui_clear_pointer(&c)
	del_x := panellayout.content_x(c.w) + (panellayout.PANEL_W - 8) / 2
	del_y := panellayout.ITEM_DELETE_Y + panellayout.ITEM_ROW_H / 2
	at_del := h.at
	item_ui_press(&c, del_x, del_y)
	_ = app.shape_tab(&c, &s, &h, id, node)
	item_ui_release(&c, del_x, del_y)
	selected := app.shape_tab(&c, &s, &h, id, node)
	testing.expect(t, selected == 0 && node.hidden, "Delete removes the item and clears the selection")
	testing.expectf(t, h.at == at_del + 1, "Delete is one undo step, at %d", h.at)
	testing.expect(t, scene.undo(&s, &h) && !node.hidden, "undo brings the deleted item back")
}

@(private="file")
item_ui_draw_marker :: proc(kind: scene.Item_Kind, selected: bool) -> (base_n, sel_n: int) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	id := scene.add_node(&s, scene.item_display_name(kind), scene.Node_Kind(scene.Item{kind = kind}), {0, 0.5, 0}, mat)
	s.camera = scene.Camera{target = {0, 0.5, 0}, yaw = 0, pitch = 0, distance = 3, fov_y = 0.9}
	v := raster.target_make(96, 72)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s, id if selected else 0)
	base := raster.item_marker_color(kind, false)
	sel := raster.item_marker_color(kind, true)
	return item_ui_count_color(v.color[:], base), item_ui_count_color(v.color[:], sel)
}

@(test)
item_ui_raster_marker_groups_selection_and_hash :: proc(t: ^testing.T) {
	health := raster.item_marker_color(.Health, false)
	armor := raster.item_marker_color(.Armor, false)
	weapon := raster.item_marker_color(.Shotgun, false)
	ammo := raster.item_marker_color(.Shells, false)
	testing.expect(t, health == raster.item_marker_color(.Mega_Health, false), "health items share a colour")
	testing.expect(t, armor == raster.item_marker_color(.Heavy_Armor, false), "armor items share a colour")
	testing.expect(t, weapon == raster.item_marker_color(.Railgun, false), "weapons share a colour")
	testing.expect(t, ammo == raster.item_marker_color(.Slugs, false), "ammo shares a colour")
	testing.expect(t, health != armor && health != weapon && health != ammo &&
		armor != weapon && armor != ammo && weapon != ammo, "the four item groups have distinct colours")
	testing.expect(t, raster.item_marker_color(.Health, true) != health, "a selected item is brighter")
	kinds := app.ITEM_KINDS
	for kind in kinds {
		base := raster.item_marker_color(kind, false)
		sel := raster.item_marker_color(kind, true)
		base_sum := ((base >> 16) & 0xff) + ((base >> 8) & 0xff) + (base & 0xff)
		sel_sum := ((sel >> 16) & 0xff) + ((sel >> 8) & 0xff) + (sel & 0xff)
		testing.expectf(t, sel_sum > base_sum, "selected colour is brighter for %s", scene.item_display_name(kind))
	}

	// The viewport draws each group's marker, and the selected marker uses the brighter colour.
	for kind in ([4]scene.Item_Kind{.Health, .Armor, .Shotgun, .Shells}) {
		base_n, sel_n := item_ui_draw_marker(kind, false)
		testing.expectf(t, base_n > 0 && sel_n == 0,
			"unselected marker draws group colour for %s (%d/%d)", scene.item_display_name(kind), base_n, sel_n)
		base_n, sel_n = item_ui_draw_marker(kind, true)
		testing.expectf(t, base_n == 0 && sel_n > 0,
			"selected marker draws bright colour for %s (%d/%d)", scene.item_display_name(kind), base_n, sel_n)
	}

	// The viewport cache signature changes when an item's kind or position changes.
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	id := scene.add_node(&s, "Health", scene.Node_Kind(scene.Item{kind = .Health}), {0, 0.5, 0}, mat)
	sig := raster.scene_signature(&s)
	testing.expect(t, raster.scene_signature(&s) == sig, "signature is stable when nothing changes")
	h: scene.History
	defer scene.history_destroy(&h)
	app.set_item_kind(&s, &h, id, .Shotgun)
	sig_kind := raster.scene_signature(&s)
	testing.expectf(t, sig_kind != sig, "changing item kind invalidates the viewport cache")
	scene.find_node(&s, id).xform.position.x = 2
	scene.touch(&s)
	testing.expect(t, raster.scene_signature(&s) != sig_kind, "moving an item invalidates the viewport cache")

	// The raytracer ignores items: a ray aimed through one picks the shape behind it.
	ts: scene.Scene
	defer scene.destroy(&ts)
	tmat := scene.add_material(&ts, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	box := scene.add_node(&ts, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0.5, 0}, tmat)
	_ = scene.add_node(&ts, "Armor", scene.Node_Kind(scene.Item{kind = .Armor}), {0, 0.5, 2}, tmat)
	hit, _, _ := trace.pick_part(&ts, scene.Ray{origin = {0, 0.5, 5}, dir = {0, 0, -1}})
	testing.expectf(t, hit == box, "the raytracer ignores the item in front of the box (hit %d, box %d)", hit, box)
}


