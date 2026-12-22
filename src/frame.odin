// SPDX-License-Identifier: GPL-2.0-or-later
// The window's frame: the title bar, the tool column, the drawer the chosen tool's controls
// sit in, the Things shelf, and the tray of stamps with the helper's speech bubble.
// panellayout says where each part goes; this file draws them and acts on their clicks.
package main

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "src:maths"
import "src:raster"
import "src:panellayout"
import "src:scene"
import "src:terrain"
import "src:trace"
import "src:ui"
import "src:sound"

shelf_open := true         // the Things shelf is open; its > button folds it to a strip
drawer_open := true        // the drawer is open; a click on the tool already chosen folds it
tray_open := true          // the tray is open; its v button folds it to a strip
folds_settings_path: string   // where the folds are remembered; "" (as in tests) remembers nothing
ID_TRAY_FOLD :: 330

// The part of the window the picture shows through, with the panels as they are folded now:
// the one place the view, the camera's lens, picking and the boxes over the view go by.
view_area :: proc(w, h: int) -> ui.Rect {
	return panellayout.view_rect(w, h, shelf_open, drawer_open, tray_open)
}

// Open the drawer on a tool (what needs a folded drawer opens it).
show_tool :: proc(tab: int) {
	panel_tab = tab
	if !drawer_open do set_folds(drawer = true, tray = tray_open, shelf = shelf_open)
}

// Fold or open the panels, and remember it in the settings file.
set_folds :: proc(drawer, tray, shelf: bool) {
	changed := drawer != drawer_open || tray != tray_open || shelf != shelf_open
	drawer_open, tray_open, shelf_open = drawer, tray, shelf
	if !changed || folds_settings_path == "" do return
	settings, ok := sound.read_settings(folds_settings_path)
	if !ok do return   // a file that can't be read is not written over with defaults
	settings.drawer_folded, settings.tray_folded, settings.shelf_folded = !drawer, !tray, !shelf
	sound.save_settings(folds_settings_path, settings)
}
shelf_scroll: int
want_render_toggle: bool   // the title bar's Render! button, acted on like the R key next frame
want_game_press: bool      // the title bar's Game! (Cancel, Back) button, acted on next frame

// The cartoon look's list: one row for each count from scene.CEL_BANDS_MIN to CEL_BANDS_MAX.
CEL_BAND_NAMES :: [scene.CEL_BANDS_MAX - scene.CEL_BANDS_MIN + 1]string{"2 bands", "3 bands", "4 bands", "5 bands"}

// Widget ids for the frame, clear of the tools' own (which stay below 300).
ID_TOOL :: 600       // 600..606
ID_UNDO :: 610
ID_REDO :: 611
ID_RENDER :: 612
ID_KEYS :: 613
ID_GAME :: 614
ID_BUDGET :: 617     // the title bar's triangle budget field
ID_FILE :: 200       // the File menu keeps its old id
ID_FOLD :: 619
ID_CEL :: 620        // the Sky tray's Cartoon look switch
ID_CEL_BANDS :: 621  // and its list of bands
ID_OUTLINE :: 622    // the Outline switch beside it
ID_STAMP :: 640      // 640..659: shape and quality stamps
ID_BALL :: 660       // 660..679: material stamps
ID_SWATCH :: 680     // 680..689: paint colours
ID_THING :: 1000     // 1000 + row: a chip on the Things shelf
ID_SHELF_FOLD :: 3000   // 3000 + row: a group's fold button on the shelf
ID_SHELF_SEARCH :: 690
SHELF_ARROW_W :: 9   // the fold arrow's room at the left of every shelf row
SHELF_INDENT :: 4    // how far each level of the shelf's tree steps in
SHELF_MARKER_SIZE :: 4   // the little square markers at a chip's right edge
SHELF_ANIMATED_DX :: 7   // animated markers sit 7 px in from the chip's right edge
SHELF_REFERENCE_DX :: 13   // reference guides sit beside them, 6 px further left
SHELF_REFERENCE_TIP :: "Reference: a guide to snap to, not picked by clicks, not rendered or exported"

// The shelf's search text: rows whose name holds it are shown, each under its parents.
shelf_query_buf: [32]u8
shelf_query_len: int
// The groups (and other parents) opened on the shelf to show the things inside; folded by default.
shelf_unfolded: [dynamic]scene.Node_ID
// Things selected along with `selected` by Ctrl+click on the shelf, for Group. Kept only while
// `selected` is the thing it was picked with (selected_also_for).
selected_also: [dynamic]scene.Node_ID
selected_also_for: scene.Node_ID

// Whether id is selected along with the main selection.
is_selected_also :: proc(id: scene.Node_ID) -> bool {
	for a in selected_also do if a == id do return true
	return false
}

// One row of the shelf: a thing, how deep it sits, whether it holds things of its own and they
// are shown under it, whether it moves (a model with bone keys or frames), and whether it is a
// Reference guide.
Shelf_Row :: struct {
	node:      ^scene.Node,
	depth:     int,
	kids:      bool,
	open:      bool,
	animated:  bool,
	reference: bool,
}

// The shelf's rows: a tree, each free-standing thing followed by what it holds when it is
// opened. With a search, only the things whose name holds it, each under its parents, which are
// shown opened (the fold state itself is left as it was).
shelf_rows :: proc(s: ^scene.Scene, query: string) -> []Shelf_Row {
	rows := make([dynamic]Shelf_Row, context.temp_allocator)
	found: map[scene.Node_ID]bool   // with a search: the matches and everything above them
	found.allocator = context.temp_allocator
	if query != "" {
		q := strings.to_lower(query, context.temp_allocator)
		for &n in s.nodes do if !n.hidden && strings.contains(strings.to_lower(n.name, context.temp_allocator), q) {
			p := &n
			for _ in 0 ..< len(s.nodes) {   // bounded, so a parent loop cannot hang the shelf
				if p == nil || p.hidden || p.id in found do break
				found[p.id] = true
				p = scene.find_node(s, p.parent) if p.parent != 0 else nil
			}
		}
	}
	walk :: proc(s: ^scene.Scene, rows: ^[dynamic]Shelf_Row, found: ^map[scene.Node_ID]bool, searching: bool, parent: scene.Node_ID, depth: int) {
		for &n in s.nodes do if !n.hidden && n.parent == parent && (!searching || n.id in found) {
			kids := false
			for &k in s.nodes do if !k.hidden && k.parent == n.id && (!searching || k.id in found) do kids = true
			open := searching
			if !searching do for u in shelf_unfolded do if u == n.id do open = true
			append(rows, Shelf_Row{node = &n, depth = depth, kids = kids, open = kids && open,
				animated = node_animated(s, &n), reference = n.reference})
			if kids && open && depth < 8 do walk(s, rows, found, searching, n.id, depth + 1)
		}
	}
	walk(s, &rows, &found, query != "", 0, 0)
	return rows[:]
}

// Whether a thing moves: a model with keys on its bones or frames past the first.
node_animated :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	r, ok := mesh_ref_of(n)
	if !ok do return false
	m := scene.find_mesh(s, r.mesh)
	return m != nil && (len(m.keys) > 0 || len(m.frames) > 0)
}

// Whether the interface covers pixel x, y of a w by h window: the title bar, the tool column
// and drawer, the shelf and the tray. Everything else is the picture.
ui_covers :: proc(x, y, w, h: int) -> bool {
	v := view_area(w, h)
	return !(x >= v.x && y >= v.y && x < v.x + v.w && y < v.y + v.h)
}

// The picture each kind of node gets on the shelf.
node_icon :: proc(n: ^scene.Node) -> ui.Icon {
	switch k in n.kind {
	case scene.Shape:
		switch _ in k {
		case scene.Sphere:      return .Sphere
		case scene.Box:         return .Box
		case scene.Cylinder:    return .Cylinder
		case scene.Torus:       return .Torus
		case scene.Cone:        return .Cone
		case scene.Plane:       return .Plane
		case scene.Heightfield: return .Terrain
		case scene.Mesh_Ref:    return .Mesh
		}
	case scene.CSG_Op:       return .Group
	case scene.Group:        return .Group
	case scene.Player_Start: return .Player
	case scene.Item:         return .Item
	case scene.Jump_Pad:     return .Jump_Pad
	case scene.Teleporter:   return .Teleporter
	case scene.Arrival:      return .Arrival
	case scene.Lamp:         return .Lamp
	}
	return .Box
}

// A node's own colour for its shelf picture, or 0 for the picture's usual one.
node_tint :: proc(s: ^scene.Scene, n: ^scene.Node) -> u32 {
	#partial switch _ in n.kind {
	case scene.Player_Start, scene.Item, scene.CSG_Op, scene.Group, scene.Jump_Pad, scene.Teleporter, scene.Arrival: return 0
	case scene.Lamp: return 0
	}
	if int(n.material) >= len(s.materials) do return 0
	return ui.linear_rgb_u32(s.materials[n.material].color)
}

// The title bar's triangle count and budget field. The buffer follows the scene's budget while
// the field is not taking typing, so undo, redo and opening a scene refresh it.
budget_buf: [24]u8
budget_len: int

// The selection the panel drew last: lets draw_top_bar count the selected thing when its caller
// has not passed `selected` explicitly.
panel_selected: scene.Node_ID
TOP_BAR_SELECTED_FROM_PANEL :: scene.Node_ID(0xFFFFFFFF)

TRIANGLE_WARNING_COLOR :: 0x00FF4F4F

// A triangle count's colour in the title bar: bright warning red past a live budget, normal
// title text within it or when the budget is off.
triangle_count_color :: proc(count, budget: int) -> u32 {
	if budget > 0 && count > budget do return TRIANGLE_WARNING_COLOR
	return ui.COLORS.title_text
}

budget_buf_set :: proc(buf: []u8, length: ^int, budget: int) {
	if budget <= 0 {
		length^ = 0
		return
	}
	text := fmt.bprintf(buf, "%d", budget)
	length^ = len(text)
}

// The budget that committing the field's text should set: blank or "off" turns it off (0), a
// number is parsed, and anything unreadable leaves `current` alone and reports false so the
// caller puts the current budget's text back.
budget_edit_commit :: proc(text: string, current: int) -> (budget: int, ok: bool) {
	trimmed := strings.trim_space(text)
	if trimmed == "" || strings.equal_fold(trimmed, "off") do return scene.TRIANGLE_BUDGET_OFF, true
	value, parsed := scene.parse_triangle_budget(trimmed)
	if !parsed || value < scene.TRIANGLE_BUDGET_OFF || value > scene.TRIANGLE_BUDGET_MAX do return current, false
	return value, true
}

// The title bar: the scene's name, File, Undo and Redo, the triangle counts and budget field,
// and on the right Game!, Render! and Keys. While Game! shows the compiled level everything
// but its Back button waits.
draw_top_bar :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, dirty, rendering: bool, game: Game_View_State = .Off, selected: scene.Node_ID = TOP_BAR_SELECTED_FROM_PANEL) {
	sel := selected
	if sel == TOP_BAR_SELECTED_FROM_PANEL do sel = panel_selected
	modal_before := c.modal
	if game == .Showing do c.modal = true
	ui.title_strip(c, {0, 0, c.w, panellayout.TOP_H})
	name := filepath.stem(string(path_buf[:path_len])) if path_len > 0 else "untitled"
	title := fmt.tprintf("%s%s", name, "*" if dirty else "")
	// The app's name in the display font, with a shadow: the light is top left.
	ui.display_text_at(c, ui.viewport(c), 5, 6, "odinray", ui.COLORS.border)
	ui.display_text_at(c, ui.viewport(c), 4, 5, "odinray", ui.COLORS.title_text)
	name_x := 4 + ui.display_width("odinray") + 5
	title_clip := ui.Rect{name_x, 0, panellayout.TOP_FILE_X - 1 - name_x, panellayout.TOP_H}
	ui.text_at(c, title_clip, title_clip.x, 6, ui.path_end(title, title_clip.w), ui.COLORS.hover)

	file_labels: [8]string
	file_menu_labels(&file_labels)   // the Sounds and Colours items show their current settings
	file_pick := ui.dropdown(c, ID_FILE, panellayout.TOP_FILE_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_FILE_W, panellayout.TOP_BUTTON_H, file_labels[:], 0)
	ui.tooltip(c, panellayout.TOP_FILE_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_FILE_W, panellayout.TOP_BUTTON_H,
		"New Ctrl+N; Open Ctrl+O; Save Ctrl+S; Save as Ctrl+Shift+S; Import...")
	if file_pick > 0 do want_file_action = File_Action(file_pick)

	can_undo := history.at > 0
	can_redo := history.at < len(history.edits)
	if ui.block_button(c, ID_UNDO, {panellayout.TOP_UNDO_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_UNDO_W, panellayout.TOP_BUTTON_H}, "Undo", enabled = can_undo) && scene.undo(s, history) do sound.play(.Undo)
	ui.tooltip(c, panellayout.TOP_UNDO_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_UNDO_W, panellayout.TOP_BUTTON_H, "Undo (Ctrl+Z)")
	if ui.block_button(c, ID_REDO, {panellayout.TOP_REDO_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_REDO_W, panellayout.TOP_BUTTON_H}, "Redo", enabled = can_redo) && scene.redo(s, history) do sound.play(.Redo)
	ui.tooltip(c, panellayout.TOP_REDO_X, panellayout.TOP_BUTTON_Y, panellayout.TOP_REDO_W, panellayout.TOP_BUTTON_H, "Redo (Ctrl+Y)")

	// Triangle counts, always visible between Redo and the budget field, clipped so they never
	// run into the budget control or Game! even at the smallest window.
	counts := scene.triangle_counts(s, sel)
	budget := s.triangle_budget
	stats_clip := ui.Rect{panellayout.TOP_STATS_X, 0, panellayout.top_stats_w(c.w), panellayout.TOP_H}
	stats_y := 6
	// Whole words where they fit; the short forms keep both numbers visible in a narrow window.
	total_text := fmt.tprintf("Triangles %d", counts.total)
	sel_text := fmt.tprintf("Selected %d", counts.selected)
	if ui.text_width(total_text) + 2 * ui.GLYPH_W + ui.text_width(sel_text) > stats_clip.w {
		total_text = fmt.tprintf("Tris %d", counts.total)
		sel_text = fmt.tprintf("Sel %d", counts.selected)
	}
	ui.text_at(c, stats_clip, panellayout.TOP_STATS_X, stats_y, total_text, triangle_count_color(counts.total, budget))
	sel_x := panellayout.TOP_STATS_X + ui.text_width(total_text) + 2 * ui.GLYPH_W
	ui.text_at(c, stats_clip, sel_x, stats_y, sel_text, triangle_count_color(counts.selected, budget))

	// The budget control: a "Budget" label and a compact field just left of Game!. Its field is
	// drawn before c.modal is restored, so while Game! shows it waits like the other controls.
	budget_label_x := panellayout.top_budget_label_x(c.w)
	budget_field_x := panellayout.top_budget_field_x(c.w)
	ui.text_at(c, ui.Rect{budget_label_x, 0, panellayout.TOP_BUDGET_LABEL_W, panellayout.TOP_H},
		budget_label_x, stats_y, "Budget", ui.COLORS.title_text)
	was_focused := c.focus_id == ID_BUDGET
	if !was_focused do budget_buf_set(budget_buf[:], &budget_len, budget)
	field_rect := ui.Rect{budget_field_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_BUDGET_FIELD_W, panellayout.TOP_BUTTON_H}
	submitted := ui.text_field(c, ID_BUDGET, budget_field_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_BUDGET_FIELD_W,
		panellayout.TOP_BUTTON_H, budget_buf[:], &budget_len)
	// ui.text_field reports Enter but not a click elsewhere: commit that too, unless Escape
	// cancelled the typing or a modal dialog is blocking the bar.
	clicked_away := was_focused && !c.modal && c.pointer.pressed && c.focus_id != ID_BUDGET &&
		!ui.inside(field_rect, c.pointer.x, c.pointer.y) && !c.text_input.cancel
	if submitted || clicked_away {
		value, ok := budget_edit_commit(string(budget_buf[:budget_len]), budget)
		if ok && value != budget do _ = scene.set_triangle_budget(s, history, value)
		budget_buf_set(budget_buf[:], &budget_len, s.triangle_budget)
	}
	if c.focus_id != ID_BUDGET && budget_len == 0 {
		ui.text_at(c, field_rect, budget_field_x + ui.PAD, panellayout.TOP_BUTTON_Y + (panellayout.TOP_BUTTON_H - ui.GLYPH_H) / 2,
			"off", ui.COLORS.dim)
	}
	ui.tooltip(c, budget_label_x, panellayout.TOP_BUTTON_Y,
		budget_field_x + panellayout.TOP_BUDGET_FIELD_W - budget_label_x, panellayout.TOP_BUTTON_H,
		"Triangle budget: a number, or off; the count turns red and the helper warns past it")

	keys_x := panellayout.top_keys_x(c.w)
	render_x := panellayout.top_render_x(c.w)
	if ui.block_button(c, ID_RENDER, {render_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_RENDER_W, panellayout.TOP_BUTTON_H},
		"Back" if rendering else "Render!", ui.COLORS.accent) {
		want_render_toggle = true
	}
	ui.tooltip(c, render_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_RENDER_W, panellayout.TOP_BUTTON_H,
		"Back to the quick view (R)" if rendering else "Raytrace a proper picture (R)")
	if ui.block_button(c, ID_KEYS, {keys_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_KEYS_W, panellayout.TOP_BUTTON_H}, "Keys") do show_help = !show_help
	ui.tooltip(c, keys_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_KEYS_W, panellayout.TOP_BUTTON_H, "Every key and mouse move (F1)")
	c.modal = modal_before
	game_x := panellayout.top_game_x(c.w)
	game_labels := [Game_View_State]string{.Off = "Game!", .Compiling = "Cancel", .Showing = "Back"}
	game_tips := [Game_View_State]string{
		.Off       = "See it as the game lights it: compiled for the Level drawer's game",
		.Compiling = "Stop compiling (Esc)",
		.Showing   = "Back to your scene (R or Esc)",
	}
	if ui.block_button(c, ID_GAME, {game_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_GAME_W, panellayout.TOP_BUTTON_H}, game_labels[game], ui.COLORS.accent) {
		want_game_press = true
	}
	ui.tooltip(c, game_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_GAME_W, panellayout.TOP_BUTTON_H, game_tips[game])
}

// The tool column. While a shape is being edited the tools wait, greyed, with Shape chosen.
draw_tool_column :: proc(c: ^ui.Context, editing: bool) {
	clip := ui.viewport(c)
	bottom := panellayout.tray_top(c.h, tray_open)
	ui.fill_at(c, clip, 0, panellayout.TOP_H, panellayout.TOOL_W, bottom - panellayout.TOP_H, ui.COLORS.bevel_dark)
	for name, i in panellayout.PANEL_TAB_NAMES {
		r := panellayout.tool_rect(i)
		if r.y + r.h > bottom do break
		chosen := panellayout.TAB_SHAPE == i if editing else panel_tab == i
		if ui.picture_button(c, ID_TOOL + i, r, panellayout.PANEL_TAB_ICONS[i], panellayout.PANEL_TAB_LABELS[i], chosen, enabled = !editing || chosen) {
			// The tool already on, clicked again, folds the drawer away; any tool opens it.
			if chosen && drawer_open do set_folds(drawer = false, tray = tray_open, shelf = shelf_open)
			else do show_tool(panellayout.TAB_SHAPE if editing else i)
		}
		tip := fmt.tprintf("%s: click again to fold the drawer away for a bigger picture", name) if chosen && drawer_open else fmt.tprintf("Open the drawer on %s", name)
		ui.tooltip(c, r.x, r.y, r.w, r.h, tip, beside = panellayout.DRAWER_X + (panellayout.PANEL_W if drawer_open else 0) + ui.PAD)
	}
}

// The drawer's background and heading.
draw_drawer :: proc(c: ^ui.Context, title, blurb: string) {
	clip := ui.viewport(c)
	r := ui.Rect{panellayout.DRAWER_X, panellayout.TOP_H, panellayout.PANEL_W, panellayout.tray_top(c.h, tray_open) - panellayout.TOP_H}
	if ui.inside(r, c.pointer.x, c.pointer.y) do c.over = true
	ui.draw_bevel(c, clip, r, ui.COLORS.background, true)
	ui.heading(c, panellayout.CONTENT_X + 2, panellayout.HEADING_Y, panellayout.CONTENT_W - 2, title, blurb)
	ui.fill_at(c, clip, panellayout.CONTENT_X, panellayout.CONTENT_Y - 4, panellayout.CONTENT_W, 1, ui.COLORS.bevel_dark)
	ui.fill_at(c, clip, panellayout.CONTENT_X, panellayout.CONTENT_Y - 3, panellayout.CONTENT_W, 1, ui.COLORS.bevel_light)
}

// The Things shelf: every shown node as a chip with its picture. A click selects it; a right-click
// opens its menu (things_menu.odin).
draw_shelf :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	selected := selected
	clip := ui.viewport(c)
	bottom := panellayout.tray_top(c.h, tray_open)
	x := c.w - panellayout.shelf_w(shelf_open)
	r := ui.Rect{x, panellayout.TOP_H, panellayout.shelf_w(shelf_open), bottom - panellayout.TOP_H}
	if ui.inside(r, c.pointer.x, c.pointer.y) do c.over = true
	ui.draw_bevel(c, clip, r, ui.COLORS.background, true)
	if !shelf_open {
		if ui.block_button(c, ID_FOLD, {x + 2, panellayout.TOP_H + 4, panellayout.SHELF_FOLDED_W - 6, 14}, "<") do set_folds(drawer = drawer_open, tray = tray_open, shelf = true)
		ui.tooltip(c, x + 2, panellayout.TOP_H + 4, panellayout.SHELF_FOLDED_W - 6, 14, "Show the Things shelf")
		return selected
	}
	ui.text_at(c, clip, x + 6, panellayout.TOP_H + 7, "THINGS", ui.COLORS.text)
	fold := ui.Rect{x + panellayout.SHELF_W - 20, panellayout.TOP_H + 4, 14, 14}
	if ui.block_button(c, ID_FOLD, fold, ">") do set_folds(drawer = drawer_open, tray = tray_open, shelf = false)
	ui.tooltip(c, fold.x, fold.y, fold.w, fold.h, "Fold the shelf away for a bigger picture")

	search := ui.Rect{x + 4, panellayout.SHELF_SEARCH_Y, panellayout.SHELF_W - 8, panellayout.SHELF_SEARCH_H}
	_ = ui.text_field(c, ID_SHELF_SEARCH, search.x, search.y, search.w, search.h, shelf_query_buf[:], &shelf_query_len)
	if shelf_query_len == 0 && c.focus_id != ID_SHELF_SEARCH {
		ui.text_at(c, search, search.x + ui.PAD, search.y + (search.h - ui.GLYPH_H) / 2, "Find", ui.COLORS.dim)
	}
	ui.tooltip(c, search.x, search.y, search.w, search.h, "Type part of a name to show only the things it fits")
	list := ui.Rect{x + 3, panellayout.SHELF_ROW_Y, panellayout.SHELF_W - 6, bottom - panellayout.SHELF_ROW_Y - 3}
	rows := shelf_rows(s, string(shelf_query_buf[:shelf_query_len]))
	shown := len(rows)
	content := shown * panellayout.SHELF_ROW_STEP
	if ui.inside(list, c.pointer.x, c.pointer.y) && c.pointer.wheel != 0 && !c.modal && content > list.h {
		shelf_scroll -= c.pointer.wheel * panellayout.SHELF_ROW_STEP
		c.changed = true
	}
	shelf_scroll = clamp(shelf_scroll, 0, max(content - list.h, 0))
	right_on := scene.Node_ID(0)   // the chip right-clicked this frame
	rename_shown := false
	arrows := 0   // the arrows' room, only when some row has one, so a flat list keeps full names
	for r in rows do if r.kids do arrows = SHELF_ARROW_W
	for r, row in rows {
		n := r.node
		y := list.y + row * panellayout.SHELF_ROW_STEP - shelf_scroll
		if y + panellayout.SHELF_ROW_H + ui.SHADOW <= list.y || y >= list.y + list.h do continue
		// A tree like the Rig tab's bone list: a fold arrow's room at the left, then each level
		// steps in under its parent (capped, so names still fit the narrow shelf).
		indent := arrows + min(r.depth, 3) * SHELF_INDENT
		chip := ui.Rect{list.x + 1 + indent, y, list.w - 2 - ui.SHADOW - indent, panellayout.SHELF_ROW_H}
		chosen := n.id == selected || (selected_also_for == selected && is_selected_also(n.id))
		if c.pointer.right_pressed && !c.modal_all && ui.inside(ui.intersect(list, chip), c.pointer.x, c.pointer.y) {
			right_on = n.id
		}
		if n.id == shelf_rename {
			// Renaming: the chip is a name field. Enter keeps the name, Esc puts the old one back
			// (so the rename below changes nothing), and a click elsewhere keeps it too.
			_ = ui.text_field(c, ID_THING_RENAME, chip.x, chip.y, chip.w, chip.h, shelf_rename_buf[:], &shelf_rename_len, &list)
			if c.focus_id != ID_THING_RENAME {
				scene.rename_step(s, h, n.id, string(shelf_rename_buf[:shelf_rename_len]))
				shelf_rename = 0
			}
			rename_shown = true
			continue
		}
		if ui.thing_chip(c, ID_THING + row, chip, list, node_icon(n), node_tint(s, n), n.name, chosen) {
			if c.pointer.ctrl && selected != 0 && n.id != selected {
				// Ctrl+click adds the thing to the selection, or takes it out again.
				if selected_also_for != selected do clear(&selected_also)
				selected_also_for = selected
				found := -1
				for a, i in selected_also do if a == n.id do found = i
				if found >= 0 do ordered_remove(&selected_also, found)
				else do append(&selected_also, n.id)
			} else {
				selected = n.id
				clear(&selected_also)
			}
		}
		if r.reference {
			// A hollow dark square, beside (not over) the filled animated marker.
			mark := ui.Rect{chip.x + chip.w - SHELF_REFERENCE_DX, chip.y + 3, SHELF_MARKER_SIZE, SHELF_MARKER_SIZE}
			ui.draw_border(c, list, mark, ui.COLORS.dim)
			ui.tooltip(c, mark.x - 2, mark.y - 2, mark.w + 4, mark.h + 4, SHELF_REFERENCE_TIP)
		}
		if r.animated {
			mark := ui.Rect{chip.x + chip.w - SHELF_ANIMATED_DX, chip.y + 3, SHELF_MARKER_SIZE, SHELF_MARKER_SIZE}
			ui.fill_at(c, list, mark.x, mark.y, mark.w, mark.h, ui.COLORS.title)
			ui.tooltip(c, mark.x - 2, mark.y - 2, mark.w + 4, mark.h + 4, "It moves: it has animation keys or frames")
		}
		if r.kids && shelf_query_len == 0 {
			// While finding, every row on a found thing's path is open and the arrows rest.
			at := -1
			for u, i in shelf_unfolded do if u == n.id do at = i
			fold := ui.Rect{chip.x - SHELF_ARROW_W, chip.y + 4, SHELF_ARROW_W - 1, 11}
			if ui.block_button(c, ID_SHELF_FOLD + row, fold, "v" if at >= 0 else ">") {
				if at >= 0 do ordered_remove(&shelf_unfolded, at)
				else do append(&shelf_unfolded, n.id)
			}
			ui.tooltip(c, fold.x, fold.y, fold.w, fold.h, "Fold away what it holds" if at >= 0 else "Show what it holds")
		}
	}
	if shown == 0 do ui.text_at(c, list, list.x + 3, list.y + 4, "Nothing found" if shelf_query_len > 0 else "Nothing yet", ui.COLORS.dim)
	if shelf_rename != 0 && !rename_shown {   // its row is not on show (scrolled or found away, removed): no rename
		if c.focus_id == ID_THING_RENAME do c.focus_id = 0
		shelf_rename = 0
	}
	if c.pointer.right_pressed && !c.modal_all && ui.inside(list, c.pointer.x, c.pointer.y) {
		selected = thing_menu_open(c, right_on, selected)
	}
	return thing_menu(c, s, h, selected)
}

// Add one of the tray's shape stamps where the camera is looking, resting on the ground.
add_stamp_shape :: proc(s: ^scene.Scene, history: ^scene.History, i: int) -> scene.Node_ID {
	at := maths.Vec3{s.camera.target.x, 1, s.camera.target.z}
	palette := PALETTE
	switch i {
	case 0 ..= 4:
		kinds := [5]scene.Shape{
			scene.Sphere{radius = 1},
			scene.Box{size = {1.5, 1.5, 1.5}},
			scene.Cylinder{radius = 0.7, height = 2},
			scene.Torus{major = 1, minor = 0.35},
			scene.Cone{radius = 0.8, height = 2},
		}
		material := scene.add_material(s, {color = palette[len(s.nodes) % len(palette)], roughness = 0.6})
		return scene.add_node_step(s, history, ADD_STAMPS[i].node_name, kinds[i], at, material)
	case 5:   // a box made of faces you can edit, not the plain Box shape
		id := scene.add_mesh(s, scene.mesh_box({1.5, 1.5, 1.5}))
		material := scene.add_material(s, {color = {0.7, 0.7, 0.72}, roughness = 0.7})
		return scene.add_node_step(s, history, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = id}), {at.x, 0.75, at.z}, material)
	case 6:   // a new landscape each time: the seed is the node's number
		hf := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, seed = u64(len(s.nodes) + 1), roughness = 0.5}
		hf.samples = terrain.generate(hf.res[0], hf.seed, hf.roughness)
		material := scene.add_material(s, {color = {0.45, 0.55, 0.35}, roughness = 1})
		return scene.add_node_step(s, history, "Terrain", scene.Shape(hf), {at.x, 0, at.z}, material)
	}
	return 0
}

Add_Stamp :: struct { icon: ui.Icon, label, node_name, hint: string }
ADD_STAMPS := [7]Add_Stamp{
	{.Sphere,   "Sphere", "Sphere",   "A round ball"},
	{.Box,      "Box",    "Box",      "A box"},
	{.Cylinder, "Tube",   "Tube",     "A tube: round, with flat ends"},
	{.Torus,    "Ring",   "Torus",    "A torus: a ring like a doughnut"},
	{.Cone,     "Cone",   "Cone",     "A cone"},
	{.Mesh,     "Mesh",   "Mesh",     "A box made of faces you can edit point by point (Tab)"},
	{.Terrain,  "Hills",  "Terrain",  "A landscape of hills you can sculpt"},
}

// The tray's favourite materials, by index into MATERIAL_PRESETS, with short names.
// `shown` is the ball's colour: what the material looks like, since chrome, glass and a lamp
// would all be white by their base colour alone.
TRAY_PRESETS := [9]struct { preset: int, name: string, shown: u32 }{
	{0, "Plastic", 0x00E03828}, {1, "Rubber", 0x00303030}, {2, "Ceramic", 0x00F4F0E4},
	{3, "Chrome", 0x00A8B8C8}, {5, "Gold", 0x00FFC040}, {7, "Copper", 0x00E08850},
	{8, "Glass", 0x00C0ECFF}, {10, "Car", 0x002848B0}, {11, "Lamp", 0x00FFF080},
}

// The tray along the bottom: the chosen tool's stamps, then the helper saying `hint`.
draw_tray :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node, hint: string, editing: bool) -> scene.Node_ID {
	selected := selected
	panel_selected = selected
	counts := scene.triangle_counts(s, selected)
	warning := scene.triangle_budget_warning(counts.total, counts.selected, s.triangle_budget, context.temp_allocator)
	shown_hint := hint
	if warning != "" do shown_hint = warning
	defer if warning != "" do delete(warning, context.temp_allocator)
	clip := ui.viewport(c)
	ty := panellayout.tray_top(c.h, tray_open)
	r := ui.Rect{0, ty, c.w, c.h - ty}
	if ui.inside(r, c.pointer.x, c.pointer.y) do c.over = true
	ui.draw_bevel(c, clip, r, ui.COLORS.bevel_dark, true)
	// Its fold button, at the right end: v folds it to a strip, ^ on the strip brings it back.
	fold := ui.Rect{c.w - 18, ty + 1, 14, 10} if !tray_open else ui.Rect{c.w - 18, ty + 3, 14, 12}
	if ui.block_button(c, ID_TRAY_FOLD, fold, "^" if !tray_open else "v") do set_folds(drawer = drawer_open, tray = !tray_open, shelf = shelf_open)
	ui.tooltip(c, fold.x, fold.y, fold.w, fold.h, "Show the tray" if !tray_open else "Fold the tray away for a bigger picture")
	if !tray_open do return selected
	room := panellayout.stamp_room(c.w)
	used := 0
	used_x := 0   // where the paint swatches end, which are narrower than stamps
	stamp :: proc(i, ty: int) -> ui.Rect { return {panellayout.stamp_x(i), ty + panellayout.STAMP_Y_IN, panellayout.STAMP_W, panellayout.STAMP_H} }
	if !editing {
		switch panel_tab {
		case panellayout.TAB_ADD:
			for st, i in ADD_STAMPS {
				if i >= room do break
				sr := stamp(i, ty)
				if ui.picture_button(c, ID_STAMP + i, sr, st.icon, st.label) {
					if id := add_stamp_shape(s, history, i); id != 0 {
						selected = id
						sound.play(.Add)
					}
				}
				ui.tooltip(c, sr.x, sr.y, sr.w, sr.h, st.hint)
				used = i + 1
			}
		case panellayout.TAB_SURFACE:
			if surface_part != .Material {
				// Paint, Edit flat and the tile sheet draw in the paint colour.
				for i in 0 ..< panellayout.PAINT_SWATCH_COUNT {
					sx := 6 + i * panellayout.PAINT_SWATCH_STEP
					if sx + panellayout.PAINT_SWATCH_STEP + panellayout.HELPER_MIN_W > c.w do break
					sr := ui.Rect{sx, ty + panellayout.STAMP_Y_IN, panellayout.PAINT_SWATCH_W, panellayout.STAMP_H}
					col := paint_swatch(i)
					chosen := abs(paint_color.x - col.x) < 0.002 && abs(paint_color.y - col.y) < 0.002 && abs(paint_color.z - col.z) < 0.002
					if ui.colour_block(c, ID_SWATCH + i, sr, ui.PRESET_SRGB[i], chosen) do paint_color = col
					used_x = sx + panellayout.PAINT_SWATCH_STEP
				}
			} else if n != nil && int(n.material) < len(s.materials) {
				for p, i in TRAY_PRESETS {
					if i >= room do break
					m := MATERIAL_PRESETS[p.preset]
					sr := stamp(i, ty)
					if ui.ball_stamp(c, ID_BALL + i, sr, p.shown, p.name) {
						scene.set_material(s, history, n.material, m)
					}
					ui.tooltip(c, sr.x, sr.y, sr.w, sr.h, fmt.tprintf("Make it %s", MATERIAL_PRESET_NAMES[p.preset + 1]))
					used = i + 1
				}
			}
		case panellayout.TAB_SKY:
			names := [3]string{"Draft", "Normal", "Fine"}
			icons := [3]ui.Icon{.Draft, .Normal, .Fine}
			hints := [3]string{"Render fast and blocky", "Render at the usual quality", "Render slowly and cleanly"}
			for name, i in names {
				if i >= room do break
				sr := stamp(i, ty)
				if ui.picture_button(c, ID_STAMP + i, sr, icons[i], name, int(quality) == i) do quality = trace.Quality(i)
				ui.tooltip(c, sr.x, sr.y, sr.w, sr.h, hints[i])
				used = i + 1
			}
			// Picture size, beside the quality stamps: one list of sizes.
			if used == len(names) && panellayout.render_size_fits(c.w) {
				sx := panellayout.stamp_x(used) + 2
				ui.label(c, sx, ty + panellayout.RENDER_SIZE_LABEL_Y_IN, panellayout.RENDER_SIZE_LABEL)
				size_names := RENDER_SIZE_NAMES
				sy := ty + panellayout.RENDER_SIZE_Y_IN
				render_size = Render_Size(ui.dropdown(c, ID_RENDER_SIZE, sx, sy, panellayout.RENDER_SIZE_W, panellayout.RENDER_SIZE_H, size_names[:], int(render_size)))
				ui.tooltip(c, sx, sy, panellayout.RENDER_SIZE_W, panellayout.RENDER_SIZE_H, "How big the picture is. Bigger takes longer.")
				used_x = sx + panellayout.RENDER_SIZE_W
				// The cartoon look: on or off, and how many bands of light. Saved with the scene.
				if panellayout.cel_fits(c.w) {
					k := s.sky
					cx := panellayout.cel_x()
					ty1, ty2 := ty + panellayout.CEL_TOGGLE_Y_IN, ty + panellayout.CEL_BANDS_Y_IN
					k.cel = ui.toggle(c, ID_CEL, cx, ty1, panellayout.CEL_W, panellayout.CEL_TOGGLE_H, panellayout.CEL_LABEL, k.cel)
					ui.tooltip(c, cx, ty1, panellayout.CEL_W, panellayout.CEL_TOGGLE_H, "Light in a few flat bands, like a cartoon")
					band_names := CEL_BAND_NAMES
					bands := k.cel_bands if k.cel_bands != 0 else scene.CEL_BANDS_DEFAULT
					picked := ui.dropdown(c, ID_CEL_BANDS, cx, ty2, panellayout.CEL_BANDS_W, panellayout.CEL_BANDS_H, band_names[:], bands - scene.CEL_BANDS_MIN) + scene.CEL_BANDS_MIN
					ui.tooltip(c, cx, ty2, panellayout.CEL_BANDS_W, panellayout.CEL_BANDS_H, "How many bands of light the cartoon look has")
					ox := cx + panellayout.OUTLINE_X_IN
					k.outline = ui.toggle(c, ID_OUTLINE, ox, ty2 + 1, panellayout.OUTLINE_W, panellayout.CEL_TOGGLE_H, panellayout.OUTLINE_LABEL, k.outline)
					ui.tooltip(c, ox, ty2 + 1, panellayout.OUTLINE_W, panellayout.CEL_TOGGLE_H, "A dark line round every thing, in the view and the render")
					if picked != bands do k.cel_bands, k.cel = picked, true   // choosing bands turns the look on
					scene.set_sky(s, history, k)
					used_x = cx + panellayout.CEL_COLUMN_W
				}
			}
		}
	}
	bx := panellayout.stamp_x(used) + (4 if used > 0 else 0)
	if used_x > 0 do bx = used_x + 4
	ui.speech_bubble(c, {bx, ty + 5, c.w - bx - 22, panellayout.TRAY_H - 9}, shown_hint)
	return selected
}

// What the helper says when the main loop has nothing newer to report.
tool_hint :: proc(s: ^scene.Scene, n: ^scene.Node, editing: bool) -> string {
	if editing do return "Click points, edges or faces to pick them, then drag to move them. Tab or Esc when done."
	switch panel_tab {
	case panellayout.TAB_ADD:   return "Click in the pad to draw half an outline; it spins round the dotted line. Done makes it." if lathe.on else "Click a stamp to drop it where you're looking."
	case panellayout.TAB_SHAPE: return "Drag a thing to slide it; right-drag lifts it. F looks at it." if n != nil else "Click a thing to move, size or turn it."
	case panellayout.TAB_SURFACE:
		switch surface_part {
		case .Material: return "Try a ready-made look, then tweak it." if n != nil else "Click a thing to change how it looks."
		case .Picture:  return picture_hint(s, n)
		case .Paint:    return paint_hint(s, n)
		}
	case panellayout.TAB_RIG:   return "Give a model bones, then bend them to pose it."
	case panellayout.TAB_SKY:   return "Pick how good and how big, then press Render! Bigger takes longer."
	case panellayout.TAB_LEVEL: return "Pick a game, then Export level to play it."
	}
	return ""
}

// A press that moves less than this many pixels before it is let go is a click, not a drag.
GRAB_SLOP :: f32(4)

// What a click at pixel x, y of the last viewport picture would pick: the shape there, or the
// boolean it is inside. The ground plane is never picked, so it is never ringed.
hover_target :: proc(s: ^scene.Scene, view: ^raster.Target, x, y: int) -> scene.Node_ID {
	if x < 0 || y < 0 || x >= view.w || y >= view.h do return 0
	pid := scene.Node_ID(view.ids[y * view.w + x])
	n := scene.find_node(s, pid)
	if n == nil || n.hidden do return 0
	if sh, is_shape := n.kind.(scene.Shape); is_shape {
		if _, is_plane := sh.(scene.Plane); is_plane do return 0
	}
	picked := pid
	for up := n.parent; up != 0; {
		p := scene.find_node(s, up)
		if p == nil do break
		if _, is_op := p.kind.(scene.CSG_Op); is_op do picked = p.id
		up = p.parent
	}
	return picked
}

// The selected thing's name on a lemon tag just above it in the picture (below it when there is
// no room above), kept inside the picture's part of the window.
draw_name_tag :: proc(c: ^ui.Context, s: ^scene.Scene, selected: scene.Node_ID, view: ^raster.Target) {
	if !view.sel_visible do return
	n := scene.find_node(s, selected)
	if n == nil || n.hidden || n.name == "" do return
	v := view_area(c.w, c.h)
	b := view.sel_box
	tw := min(ui.text_width(n.name), 120)
	tag := ui.Rect{(b[0] + b[2]) / 2 - (tw + 8) / 2, b[1] - 6 - 14, tw + 8, 14}
	if tag.y < v.y + 2 do tag.y = b[3] + 6
	if tag.y + tag.h > v.y + v.h - 2 do tag.y = v.y + v.h / 2
	tag.x = clamp(tag.x, v.x + 2, max(v.x + v.w - tag.w - 2 - ui.SHADOW, v.x + 2))
	clip := ui.intersect(ui.viewport(c), v)
	ui.drop_shadow(c, clip, tag)
	ui.fill_at(c, clip, tag.x, tag.y, tag.w, tag.h, ui.COLORS.hover)
	ui.draw_border(c, clip, tag, ui.COLORS.border)
	text_clip := ui.intersect(clip, {tag.x + 4, tag.y, tw, tag.h})
	ui.text_at(c, text_clip, tag.x + 4, tag.y + 4, n.name, ui.COLORS.text)
}

// What the helper says in Surface's Paint part.
paint_hint :: proc(s: ^scene.Scene, n: ^scene.Node) -> string {
	if paint_kind == .Colours && paint_target_of(s, n) == .Paintable do return "Drag on the model to colour its corners; the colours blend across each face. Ctrl+Z undoes a stroke."
	switch paint_target_of(s, n) {
	case .None:        return "Click a thing in the picture to paint it."
	case .Paintable:   return "Drag on the model to brush on colour. Ctrl+Z undoes a stroke."
	case .Convertible: return "Press Make it paintable, then drag on it to paint."
	case .Unpaintable: return "That can't take paint. Click a model or a plain shape."
	}
	return ""
}

// What the helper says in Surface's Picture part.
picture_hint :: proc(s: ^scene.Scene, n: ^scene.Node) -> string {
	if texture_kind == .Tiles && tile_lay > 0 {
		corner := [4]string{"", "top left", "top right", "bottom left"}
		return fmt.tprintf("Lay flat: click on the model where the tile's %s corner goes. Esc stops.", corner[clamp(tile_lay, 1, 3)])
	}
	target := paint_target_of(s, n)
	if texture_kind == .Tiles && target == .Paintable do return "Click a tile on the sheet, then click faces of the model. Drag across faces to tile a row."
	if target == .None do return "Click a thing to put a picture or tiles on it."
	if texture_kind == .Tiles && target == .Convertible do return "Press Make it paintable, then click its faces to tile them."
	return "Put a picture on it from a file, or Draw one. Size sets how big it shows."
}
