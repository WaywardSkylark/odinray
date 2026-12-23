// SPDX-License-Identifier: GPL-2.0-or-later
// The Shape tab: name, place, size, terrain settings and sculpting, booleans, and model frames.
package main

import "core:fmt"
import "core:math/linalg"
import "core:math"
import "src:scene"
import "src:terrain"
import "src:ui"
import "src:panellayout"
import "src:sound"

// The item kinds in the order the Kind dropdowns list them: health, armor, weapons, ammo, powerups.
ITEM_KINDS :: [31]scene.Item_Kind{
	.Small_Health, .Health, .Large_Health, .Mega_Health, .Armor_Shard, .Armor, .Heavy_Armor,
	.Shotgun, .Machine_Gun, .Grenade_Launcher, .Rocket_Launcher, .Lightning_Gun, .Railgun, .Plasma_Gun, .BFG,
	.Shells, .Bullets, .Grenades, .Rockets, .Lightning_Ammo, .Cells, .Slugs, .BFG_Ammo,
	.Quad_Damage, .Haste, .Regeneration, .Invisibility, .Battle_Suit, .Flight, .Medkit, .Personal_Teleporter,
}

// Shape tab controls for round shapes' tessellation. 255 and 256 are free widget ids.
TRI_TARGET_FIELD_ID :: 255
SHAPE_SIDES_FIELD_ID :: 256
SHAPE_SIDES_TIP :: "Sides change how smooth round shapes look while you work, how many triangles they use, and how they turn into meshes or level brushes. The raytracer always keeps true round shapes."

// Shape tab controls for the selected thing's Reference guide flag. 260 is unused elsewhere.
REFERENCE_TOGGLE_ID :: 260
COMBINE_LIST_X :: 46   // the list of things to combine with, past its "Combine" heading
SHAPE_REFERENCE_TIP :: "A guide to snap to: not picked by clicks, not rendered or exported"

// Per-window state for the round-shape controls: the Triangles target text buffer and the Sides
// drag. Kept per ui.Context so two windows/tests never share typing or dragging state.
Round_Ui_State :: struct {
	buf:                [16]u8,
	len:                int,
	quality_drag_active: bool,
	quality_drag_value:  int,
	quality_drag_for:    scene.Node_ID,
}
@(thread_local)
round_ui_state_var: Round_Ui_State

round_ui_state :: proc(c: ^ui.Context) -> ^Round_Ui_State {
	_ = c
	return &round_ui_state_var
}

// What the Triangles field currently holds (the typed target while focused, else the live count).
shape_target_text :: proc(c: ^ui.Context) -> string {
	st := round_ui_state(c)
	return string(st.buf[:st.len])
}

shape_target_buf_set :: proc(buf: []u8, length: ^int, triangles: int) {
	text := fmt.bprintf(buf, "%d", triangles)
	length^ = len(text)
}

// Read a positive triangle target typed by the user; empty, zero, negative and unreadable text
// are ignored.
parse_shape_target :: proc(text: string) -> (triangles: int, ok: bool) {
	t := text
	for len(t) > 0 && (t[0] == ' ' || t[0] == '\t') do t = t[1:]
	for len(t) > 0 && (t[len(t) - 1] == ' ' || t[len(t) - 1] == '\t') do t = t[:len(t) - 1]
	if len(t) == 0 do return 0, false
	n := 0
	for i in 0 ..< len(t) {
		ch := t[i]
		if ch < '0' || ch > '9' do return 0, false
		d := int(ch - '0')
		if n > (max(int) - d) / 10 do return 0, false
		n = n * 10 + d
	}
	if n <= 0 do return 0, false
	return n, true
}

// The two tessellation controls of a round shape: the Triangles target on its own row, and Sides
// at the right end of the Reference row below. A typed Sides value commits on Enter or focus loss, a
// drag commits once on release, and the target field fits the shape to the typed triangle count
// as one undo step.
shape_round_controls :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) {
	X := panellayout.content_x(c.w)
	y := panellayout.SHAPE_QUALITY_Y
	h := panellayout.SHAPE_QUALITY_H

	ui_state := round_ui_state(c)
	if ui_state.quality_drag_for != selected {
		ui_state.quality_drag_active = false
		ui_state.quality_drag_value = 0
		ui_state.quality_drag_for = selected
	}
	target_buf := &ui_state.buf
	target_len := &ui_state.len
	current := scene.shape_detail_segments(n.detail)
	shown := ui_state.quality_drag_value if ui_state.quality_drag_active else current
	sides_x, sides_y := (panellayout.SHAPE_SIDES_X + c.w - panellayout.MIN_W), panellayout.SHAPE_SIDES_Y
	sides_w := panellayout.SHAPE_QUALITY_W
	now := ui.drag_number(c, SHAPE_SIDES_FIELD_ID, sides_x, sides_y, sides_w, h,
		panellayout.SHAPE_QUALITY_LABEL, f32(shown),
		f32(scene.SHAPE_DETAIL_MIN_SEGMENTS), f32(scene.SHAPE_DETAIL_MAX_SEGMENTS), 1)
	value := clamp(int(math.round(now)), scene.SHAPE_DETAIL_MIN_SEGMENTS, scene.SHAPE_DETAIL_MAX_SEGMENTS)
	if c.active == SHAPE_SIDES_FIELD_ID && c.pointer.down {
		ui_state.quality_drag_active = true
		ui_state.quality_drag_for = selected
		ui_state.quality_drag_value = value
	} else if ui_state.quality_drag_active {
		ui_state.quality_drag_active = false
		_ = scene.set_shape_segments(s, history, selected, ui_state.quality_drag_value)
		ui_state.quality_drag_value = 0
	} else if now != f32(current) {
		_ = scene.set_shape_segments(s, history, selected, value)
	}
	ui.tooltip(c, sides_x, sides_y, sides_w, h, SHAPE_SIDES_TIP)

	label_x := (panellayout.SHAPE_TARGET_LABEL_X + c.w - panellayout.MIN_W)
	ui.label(c, label_x, y + (h - ui.GLYPH_H) / 2, panellayout.SHAPE_TARGET_LABEL, true)
	field_x := (panellayout.SHAPE_TARGET_FIELD_X + c.w - panellayout.MIN_W)
	field_w := panellayout.SHAPE_TARGET_FIELD_W
	field_rect := ui.Rect{field_x, y, field_w, h}
	was_focused := c.focus_id == TRI_TARGET_FIELD_ID
	if !was_focused do shape_target_buf_set(target_buf[:], target_len, scene.node_triangle_count(s, selected))
	submitted := ui.text_field(c, TRI_TARGET_FIELD_ID, field_x, y, field_w, h, target_buf[:], target_len)
	// ui.text_field reports Enter but not a click elsewhere: commit that too, unless Escape
	// cancelled the typing or a modal is blocking the drawer.
	clicked_away := was_focused && !ui.menu_held(c) && c.pointer.pressed && c.focus_id != TRI_TARGET_FIELD_ID &&
		!ui.inside(field_rect, c.pointer.x, c.pointer.y) && !c.text_input.cancel
	if submitted || clicked_away {
		if budget, ok := parse_shape_target(string(target_buf[:target_len^])); ok {
			if cur := scene.find_node(s, selected); cur != nil {
				if shape, is_shape := cur.kind.(scene.Shape); is_shape {
					segments, _ := scene.target_shape_segments(shape, budget)
					_ = scene.set_shape_segments(s, history, selected, segments)
				}
			}
		}
		shape_target_buf_set(target_buf[:], target_len, scene.node_triangle_count(s, selected))
	}
	ui.tooltip(c, label_x, y, panellayout.SHAPE_TARGET_W, h, panellayout.SHAPE_TARGET_TIP)
}

// The Reference toggle for the selected thing, whatever kind it is. Turning it on or off is
// one undo step through scene.set_reference; the toggle always reflects the live node state.
shape_reference_toggle :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) {
	if selected == 0 do return
	n := scene.find_node(s, selected)
	if n == nil || n.hidden do return
	on := n.reference
	X := panellayout.content_x(c.w)
	now := ui.toggle(c, REFERENCE_TOGGLE_ID, X, panellayout.SHAPE_REFERENCE_Y,
		panellayout.SHAPE_REFERENCE_W, panellayout.SHAPE_REFERENCE_H,
		panellayout.SHAPE_REFERENCE_LABEL, on)
	if now != on do scene.set_reference(s, history, selected, now)
	ui.tooltip(c, X, panellayout.SHAPE_REFERENCE_Y, panellayout.SHAPE_REFERENCE_W,
		panellayout.SHAPE_REFERENCE_H, SHAPE_REFERENCE_TIP)
}

// Change a game item's kind and rename the node to its display name as one undo action.
set_item_kind :: proc(s: ^scene.Scene, history: ^scene.History, id: scene.Node_ID, kind: scene.Item_Kind, name := "") {
	n := scene.find_node(s, id)
	if n == nil do return
	item, is_item := n.kind.(scene.Item)
	if !is_item || item.kind == kind do return
	from := history.at
	v := scene.node_values(n)
	v.kind = scene.Node_Kind(scene.Item{kind = kind})
	scene.set_node(s, history, id, v)
	scene.rename_step(s, history, id, name if name != "" else scene.item_display_name(kind))
	scene.one_action(history, from)
}

shape_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	// Several things chosen with Ctrl+click on the shelf: they can be grouped.
	if selected_also_for == selected && len(selected_also) > 0 {
		ui.label(c, X, CY + 2, fmt.tprintf("%d things chosen", len(selected_also) + 1))
		ui.label(c, X, CY + 14, "Ctrl+click on the shelf", true)
		ui.label(c, X, CY + 24, "adds or takes away", true)
		if ui.button(c, 47, X, CY + 40, W, 18, "Group") {
			ids := make([dynamic]scene.Node_ID, context.temp_allocator)
			append(&ids, selected)
			append(&ids, ..selected_also[:])
			if group := scene.group_nodes(s, history, ids[:]); group != 0 {
				selected = group
				clear(&selected_also)
				sound.play(.Add)
			} else {
				sound.play(.Error)
			}
		}
		ui.tooltip(c, X, CY + 40, W, 18, "Make them one thing that moves, turns and scales together")
		shape_reference_toggle(c, s, history, selected)
		return selected
	}
	_, is_hf := scene.as_heightfield(n^)
	// The name: Enter or a click elsewhere keeps what was typed, Esc puts the old name back.
	if !name_editing {
		name_len = copy(name_buf[:], n.name)
		name_for = selected
	}
	ui.text_field(c, NAME_FIELD, X, panellayout.TERRAIN_NAME_Y, W, panellayout.TERRAIN_NAME_H, name_buf[:], &name_len)
	if name_editing && c.focus_id != NAME_FIELD {
		if was := scene.find_node(s, name_for); was != nil && string(name_buf[:name_len]) != was.name {
			scene.rename_step(s, history, name_for, string(name_buf[:name_len]))
		}
	}
	name_editing = c.focus_id == NAME_FIELD
	if sculpt_mode && is_hf {
		// Sculpt controls replace the transform, scale, turn, tilt and delete rows for terrain.
		gap := panellayout.SCULPT_BRUSH_GAP
		half := (W - gap) / 2
		for label, i in panellayout.SCULPT_BRUSH_LABELS {
			bx := X + (i % 2) * (half + gap)
			by := panellayout.SCULPT_BRUSH_Y if i < 2 else panellayout.SCULPT_BRUSH_ROW2_Y
			brush := scene.Terrain_Brush(i)
			if ui.toggle(c, 206 + i, bx, by, half, panellayout.SCULPT_BRUSH_H, label, sculpt_brush == brush) {
				sculpt_brush = brush
			}
		}
		sculpt_size = ui.slider(c, 211, X, panellayout.SCULPT_SIZE_Y, W,
			panellayout.SCULPT_SLIDER_H, panellayout.SCULPT_SIZE_LABEL, sculpt_size, 4, 256)
		ui.tooltip(c, X, panellayout.SCULPT_SIZE_Y, W, panellayout.SCULPT_SLIDER_H,
			"Brush width in screen pixels")
		sculpt_strength = ui.slider(c, 212, X, panellayout.SCULPT_STRENGTH_Y, W,
			panellayout.SCULPT_SLIDER_H, panellayout.SCULPT_STRENGTH_LABEL, sculpt_strength, 0.05, 1)
		ui.tooltip(c, X, panellayout.SCULPT_STRENGTH_Y, W, panellayout.SCULPT_SLIDER_H,
			"How much each stamp changes the height")
		sculpt_softness = ui.slider(c, 213, X, panellayout.SCULPT_SOFT_Y, W,
			panellayout.SCULPT_SLIDER_H, panellayout.SCULPT_SOFT_LABEL, sculpt_softness, 0, 1)
		ui.tooltip(c, X, panellayout.SCULPT_SOFT_Y, W, panellayout.SCULPT_SLIDER_H,
			"Softness of the brush edge")
		hint_clip := ui.Rect{X, panellayout.SCULPT_HINT_Y, W, ui.GLYPH_H}
		ui.label(c, X, panellayout.SCULPT_HINT_Y, panellayout.SCULPT_HINT, true, &hint_clip)
		now := ui.toggle(c, 210, X, panellayout.SCULPT_TOGGLE_Y, W,
			panellayout.SCULPT_TOGGLE_H, panellayout.SCULPT_LABEL, sculpt_mode)
		if now != sculpt_mode do sculpt_mode = now
		ui.tooltip(c, X, panellayout.SCULPT_TOGGLE_Y, W, panellayout.SCULPT_TOGGLE_H,
			"Leave terrain sculpting")
	} else if is_hf {
		// A selected terrain outside sculpt mode: position, size, grid detail and generator
		// settings. Each row reads the current node before editing so changes in one frame
		// build on each other, and drags pass dragging so they fold into one undo step.
		dragging := c.pointer.down && !c.pointer.pressed
		if cur, ok := visible_heightfield(s, selected); ok {
			v := scene.node_values(cur)
			if now := ui.drag_number(c, 230, X, panellayout.TERRAIN_X_Y, W,
				panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_X_LABEL,
				v.xform.position.x, -1000, 1000, 0.02); now != v.xform.position.x {
				v.xform.position.x = now
				scene.set_node(s, history, selected, v, dragging = dragging)
			}
		}
		if cur, ok := visible_heightfield(s, selected); ok {
			v := scene.node_values(cur)
			if now := ui.drag_number(c, 231, X, panellayout.TERRAIN_Y_Y, W,
				panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_Y_LABEL,
				v.xform.position.y, -1000, 1000, 0.02); now != v.xform.position.y {
				v.xform.position.y = now
				scene.set_node(s, history, selected, v, dragging = dragging)
			}
		}
		if cur, ok := visible_heightfield(s, selected); ok {
			v := scene.node_values(cur)
			if now := ui.drag_number(c, 232, X, panellayout.TERRAIN_Z_Y, W,
				panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_Z_LABEL,
				v.xform.position.z, -1000, 1000, 0.02); now != v.xform.position.z {
				v.xform.position.z = now
				scene.set_node(s, history, selected, v, dragging = dragging)
			}
		}
		if cur, ok := visible_heightfield(s, selected); ok {
			if hf, still_hf := scene.as_heightfield(cur^); still_hf {
				size := hf.size
				if now := ui.drag_number(c, 220, X, panellayout.TERRAIN_WIDTH_Y, W,
					panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_WIDTH_LABEL,
					size.x, 0.5, 500, 0.1); now != size.x {
					size.x = now
					scene.terrain_set_size(s, history, selected, size, dragging = dragging)
				}
			}
		}
		ui.tooltip(c, X, panellayout.TERRAIN_WIDTH_Y, W, panellayout.TERRAIN_ROW_H,
			"Terrain width across X")
		if cur, ok := visible_heightfield(s, selected); ok {
			if hf, still_hf := scene.as_heightfield(cur^); still_hf {
				size := hf.size
				if now := ui.drag_number(c, 221, X, panellayout.TERRAIN_DEPTH_Y, W,
					panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_DEPTH_LABEL,
					size.z, 0.5, 500, 0.1); now != size.z {
					size.z = now
					scene.terrain_set_size(s, history, selected, size, dragging = dragging)
				}
			}
		}
		ui.tooltip(c, X, panellayout.TERRAIN_DEPTH_Y, W, panellayout.TERRAIN_ROW_H,
			"Terrain depth across Z")
		if cur, ok := visible_heightfield(s, selected); ok {
			if hf, still_hf := scene.as_heightfield(cur^); still_hf {
				size := hf.size
				if now := ui.drag_number(c, 222, X, panellayout.TERRAIN_HEIGHT_Y, W,
					panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_HEIGHT_LABEL,
					size.y, 0.1, 100, 0.02); now != size.y {
					size.y = now
					scene.terrain_set_size(s, history, selected, size, dragging = dragging)
				}
			}
		}
		ui.tooltip(c, X, panellayout.TERRAIN_HEIGHT_Y, W, panellayout.TERRAIN_ROW_H,
			"Terrain height of the highest peaks")
		if cur, ok := visible_heightfield(s, selected); ok {
			if hf, still_hf := scene.as_heightfield(cur^); still_hf {
				names := make([dynamic]string, context.temp_allocator)
				for name in panellayout.TERRAIN_DETAIL_NAMES do append(&names, name)
				current := -1
				for choice, i in panellayout.TERRAIN_DETAIL_CHOICES {
					if hf.res[0] == choice && hf.res[1] == choice do current = i
				}
				if current < 0 {
					append(&names, fmt.tprintf("%dx%d", hf.res[0], hf.res[1]))
					current = len(names) - 1
				}
				ui.label(c, X, panellayout.TERRAIN_DETAIL_Y + (panellayout.TERRAIN_ROW_H - ui.GLYPH_H) / 2,
					panellayout.TERRAIN_DETAIL_LABEL)
				detail_w := W - panellayout.TERRAIN_DETAIL_LABEL_W
				choice := ui.dropdown(c, 223, X + panellayout.TERRAIN_DETAIL_LABEL_W,
					panellayout.TERRAIN_DETAIL_Y, detail_w, panellayout.TERRAIN_ROW_H,
					names[:], current)
				if choice != current && choice >= 0 && choice < len(panellayout.TERRAIN_DETAIL_CHOICES) {
					choices := panellayout.TERRAIN_DETAIL_CHOICES
					res := choices[choice]
					if now, still_ok := visible_heightfield(s, selected); still_ok {
						if now_hf, now_hf_ok := scene.as_heightfield(now^); now_hf_ok &&
							(now_hf.res[0] != res || now_hf.res[1] != res) {
							scene.terrain_set_detail(s, history, selected, res)
						}
					}
				}
			}
		}
		ui.tooltip(c, X, panellayout.TERRAIN_DETAIL_Y, W, panellayout.TERRAIN_ROW_H,
			"Grid samples per side: finer looks better and renders slower")
		if cur, ok := visible_heightfield(s, selected); ok {
			if hf, still_hf := scene.as_heightfield(cur^); still_hf {
				was := f32(hf.seed)
				now := ui.drag_number(c, 224, X, panellayout.TERRAIN_SEED_Y, W,
					panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_SEED_LABEL,
					was, 0, panellayout.TERRAIN_SEED_MAX, 1)
				if now != was {
					seed := u64(math.round(clamp(now, 0, f32(panellayout.TERRAIN_SEED_MAX))))
					if seed != hf.seed {
						scene.terrain_set_generator(s, history, selected, seed, hf.roughness,
							dragging = dragging)
					}
				}
			}
		}
		ui.tooltip(c, X, panellayout.TERRAIN_SEED_Y, W, panellayout.TERRAIN_ROW_H,
			"Seed for Hills; takes effect with Start over: Hills")
		if cur, ok := visible_heightfield(s, selected); ok {
			if hf, still_hf := scene.as_heightfield(cur^); still_hf {
				was := hf.roughness
				now := ui.drag_number(c, 225, X, panellayout.TERRAIN_ROUGHNESS_Y, W,
					panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_ROUGHNESS_LABEL,
					was, 0.05, 0.95, 0.005)
				if now != was {
					roughness := clamp(now, 0.05, 0.95)
					if roughness != hf.roughness {
						scene.terrain_set_generator(s, history, selected, hf.seed, roughness,
							dragging = dragging)
					}
				}
			}
		}
		ui.tooltip(c, X, panellayout.TERRAIN_ROUGHNESS_Y, W, panellayout.TERRAIN_ROW_H,
			"Roughness for Hills; takes effect with Start over: Hills")
		gap := panellayout.TERRAIN_HALF_GAP
		// Start over label and its two buttons share one row; the buttons split what
		// remains after the label and still fit Flat/Hills with padding.
		ui.label(c, X,
			panellayout.TERRAIN_START_Y + (panellayout.TERRAIN_ROW_H - ui.GLYPH_H) / 2,
			panellayout.TERRAIN_START_LABEL)
		start_x := X + panellayout.TERRAIN_START_LABEL_W
		start_w := W - panellayout.TERRAIN_START_LABEL_W
		flat_w := (start_w - gap) / 2
		hills_w := start_w - flat_w - gap
		if ui.button(c, 226, start_x, panellayout.TERRAIN_START_Y, flat_w,
			panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_FLAT_LABEL) {
			scene.terrain_start_flat(s, history, selected)
		}
		ui.tooltip(c, start_x, panellayout.TERRAIN_START_Y, flat_w, panellayout.TERRAIN_ROW_H,
			"Start over: Flat clears all heights")
		if ui.button(c, 227, start_x + flat_w + gap, panellayout.TERRAIN_START_Y, hills_w,
			panellayout.TERRAIN_ROW_H, panellayout.TERRAIN_HILLS_LABEL) {
			scene.terrain_start_hills(s, history, selected)
		}
		ui.tooltip(c, start_x + flat_w + gap, panellayout.TERRAIN_START_Y, hills_w,
			panellayout.TERRAIN_ROW_H, "Start over: Hills regenerates from Seed and Roughness")
		half := (W - gap) / 2
		other_half := W - half - gap
		if ui.button(c, 228, X, panellayout.TERRAIN_DELETE_Y, half, panellayout.TERRAIN_ROW_H,
			panellayout.TERRAIN_DELETE_LABEL) {
			if scene.remove_node(s, history, selected) do sound.play(.Delete)
			selected = 0
		}
		ui.tooltip(c, X, panellayout.TERRAIN_DELETE_Y, half, panellayout.TERRAIN_ROW_H,
			"Remove this terrain")
		if ui.button(c, 229, X + half + gap, panellayout.TERRAIN_DELETE_Y, other_half,
			panellayout.TERRAIN_ROW_H, panellayout.SCULPT_LABEL) {
			sculpt_mode = true
		}
		ui.tooltip(c, X + half + gap, panellayout.TERRAIN_DELETE_Y, other_half, panellayout.TERRAIN_ROW_H,
			"Sculpt this terrain's heights")
		hint_clip := ui.Rect{X, panellayout.TERRAIN_HINT_Y, W, ui.GLYPH_H}
		ui.label(c, X, panellayout.TERRAIN_HINT_Y, panellayout.TERRAIN_HINT, true, &hint_clip)
	} else if _, is_lamp := n.kind.(scene.Lamp); is_lamp {
		lamp_controls(c, s, history, selected)
		if ui.button(c, 55, X, CY + 118, W, 18, "Delete") {
			if scene.remove_node(s, history, selected) do sound.play(.Delete)
			selected = 0
		}
	} else {
		item, is_item := n.kind.(scene.Item)
		shape, is_shape := n.kind.(scene.Shape)
		round := is_shape && scene.shape_detail_applies(shape)
		v := scene.node_values(n)
		p := &v.xform.position
		x_y := panellayout.ITEM_X_Y if is_item else CY + 20
		y_y := panellayout.ITEM_Y_Y if is_item else CY + 39
		z_y := panellayout.ITEM_Z_Y if is_item else CY + 58
		p.x = ui.drag_number(c, 10, X, x_y, W, 18, "X", p.x, -1000, 1000, 0.02)
		p.y = ui.drag_number(c, 20, X, y_y, W, 18, "Y", p.y, -1000, 1000, 0.02)
		p.z = ui.drag_number(c, 30, X, z_y, W, 18, "Z", p.z, -1000, 1000, 0.02)
		if is_item {
			// Dragging a position field is one undo step. The kind dropdown comes after, so its
			// kind and rename edits build on the position already set.
			scene.set_node(s, history, selected, v, dragging = c.pointer.down && !c.pointer.pressed)
			// The Level drawer's game's pickups, under its own names (item_list.odin), the whole width.
			items, current := item_kind_choices(s.level.game, item.kind)
			names := make([dynamic]string, 0, len(items), context.temp_allocator)
			for it in items do append(&names, it.name)
			choice := ui.dropdown(c, 94, X, panellayout.ITEM_KIND_Y, W, panellayout.ITEM_ROW_H, names[:], current)
			if choice != current && choice >= 0 && choice < len(items) {
				set_item_kind(s, history, selected, items[choice].kind, items[choice].name)
			}
			ui.tooltip(c, X, panellayout.ITEM_KIND_Y, W, panellayout.ITEM_ROW_H,
				fmt.tprintf("Kind: which %s pickup this is (the Level drawer's game)", game_display_name(game_code_for_index(s.level.game))))
		} else {
			is_plane := false
			if is_shape {
				_, is_plane = shape.(scene.Plane)
			}
			is_player := scene.is_level_marker(n)   // a place and a facing, no size
			if !is_plane {
				if !is_player {
					// One number for all three axes; a shape stretched in a file keeps its proportions.
					was := v.xform.scale.y
					now := ui.drag_number(c, 34, X, CY + 77, W, 18, "Scale", was, 0.05, 100, 0.01)
					if now != was do v.xform.scale *= now / was
					shape_size_row(c, &v, CY + 96)
				}
				// Turn spins the shape about the upright axis and Tilt leans it. Each drag applies the
				// change on top of the rotation, so the angles shown may jump but the shape never does.
				// They share a row, below the size row; a level marker has Turn alone, under Z.
				turn, tilt, _ := linalg.euler_angles_yxz_from_quaternion_f32(v.xform.rotation)
				turn_deg, tilt_deg := math.to_degrees(turn) + 0, math.to_degrees(tilt) + 0   // + 0 turns -0 into 0
				half := W / 2
				if now := ui.drag_number(c, 36, X, CY + 115 if !is_player else CY + 77, half if !is_player else W, 18, "Turn", turn_deg, -720, 720, 1, snap = 15); now != turn_deg {
					v.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians(now - turn_deg)) * v.xform.rotation
				}
				if !is_player {
					if now := ui.drag_number(c, 38, X + half, CY + 115, W - half, 18, "Tilt", tilt_deg, -720, 720, 1, snap = 15); now != tilt_deg {
						v.xform.rotation = linalg.quaternion_from_euler_angle_x_f32(math.to_radians(now - tilt_deg)) * v.xform.rotation
					}
				}
				v.xform.rotation = linalg.normalize(v.xform.rotation)
			}
			// Dragging a field is one undo step, like dragging the shape. Does nothing when no field changed.
			scene.set_node(s, history, selected, v, dragging = c.pointer.down && !c.pointer.pressed)
			if round {
				shape_round_controls(c, s, history, selected, n)
			}
		}
		_, plain_shape := n.kind.(scene.Shape)
		is_pstart := scene.is_level_marker(n)
		can_split := !plain_shape && !is_pstart && !is_item && n.parent == 0   // a boolean or group shares the row with Take apart
		can_edit := can_edit_shape(n)   // a mesh, or a shape with a mesh form, shares it with Edit shape
		delete_y := panellayout.ITEM_DELETE_Y if is_item else CY + 136
		if ui.button(c, 40, X, delete_y, W / 2 if can_split || can_edit else W, 18, "Delete") {
			if scene.remove_node(s, history, selected) do sound.play(.Delete)
			selected = 0
		}
		if is_item {
			ui.tooltip(c, X, delete_y, W, 18, "Remove this pickup")
		}
		if can_split {
			_, is_group := n.kind.(scene.Group)
			if ui.button(c, 42, X + W / 2, CY + 136, W - W / 2, 18, "Ungroup" if is_group else "Take apart") {
				scene.take_apart(s, history, selected)
				selected = 0
			}
			ui.tooltip(c, X + W / 2, CY + 136, W - W / 2, 18, "Free the things inside, where they are" if is_group else "Free the shapes inside")
		}
		if can_edit {
			if ui.button(c, 43, X + W / 2, CY + 136, W - W / 2, 18, "Edit shape") {
				make_editable(s, history, selected)
				edit_enter(s, selected)
			}
			ui.tooltip(c, X + W / 2, CY + 136, W - W / 2, 18, "Move its points, edges and faces (Tab)")
		}
		// Booleans: pick another free-standing object, then join the two, cut it out of this one,
		// or keep only where they overlap.
		// A mesh with animation frames: look through them. (Meshes take no part in booleans.)
		if ref, is_mesh := mesh_ref_of(n); is_mesh {
			if m := scene.find_mesh(s, ref.mesh); m != nil && len(m.frames) > 0 {
				last := len(m.frames)
				f := int(math.round(ui.slider(c, 91, X, CY + 158, W, 18, "Frame", f32(m.shown), 0, f32(last))))
				if f != m.shown do scene.mesh_show_frame(s, ref.mesh, f)
				playing = ui.toggle(c, 92, X, CY + 178, W / 2, 18, "Play", playing)
				name := m.frame_names[m.shown] if m.shown < len(m.frame_names) else ""
				ui.label(c, X + W / 2 + 4, CY + 183, fmt.tprintf("%d/%d %s", m.shown, last, name), true)
			} else if n.parent == 0 {
				// Another free-standing model to join into this one.
				others := make([dynamic]string, context.temp_allocator)
				other_ids := make([dynamic]scene.Node_ID, context.temp_allocator)
				for &o in s.nodes {
					if o.hidden || o.parent != 0 || o.id == selected do continue
					if _, other_is_mesh := mesh_ref_of(&o); other_is_mesh {
						append(&others, o.name)
						append(&other_ids, o.id)
					}
				}
				if len(others) > 0 {
					ui.label(c, X, CY + 163, "Combine")
					combine_with = clamp(combine_with, 0, len(others) - 1)
					if ui.button(c, 44, X, CY + 178, W, 18, "Join into this one") do attach_nodes(s, history, selected, other_ids[combine_with])
					ui.tooltip(c, X, CY + 178, W, 18, "Make the two one model (animated ones need the same frames)")
					combine_with = ui.dropdown(c, 90, X + COMBINE_LIST_X, CY + 158, W - COMBINE_LIST_X, 18, others[:], combine_with)   // last, so its list opens over the button
				}
			}
		} else if !is_item && n.parent == 0 && can_combine(n) {
			others := make([dynamic]string, context.temp_allocator)
			other_ids := make([dynamic]scene.Node_ID, context.temp_allocator)
			for &o in s.nodes do if !o.hidden && o.parent == 0 && o.id != selected && can_combine(&o) {
				if _, other_is_mesh := mesh_ref_of(&o); other_is_mesh do continue   // booleans do not take models yet
				append(&others, o.name)
				append(&other_ids, o.id)
			}
			if len(others) > 0 {
				ui.label(c, X, CY + 163, "Combine")   // a heading over its buttons; the whole tab has to fit a 360-pixel-high window
				combine_with = clamp(combine_with, 0, len(others) - 1)
				third := 44   // Join and Cut; Overlap takes the rest, its name being the longest
				Op :: struct { label, name: string, op: scene.CSG_Op }
				for o, i in ([3]Op{{"Join", "Joined", .Union}, {"Cut", "Cut", .Difference}, {"Overlap", "Overlap", .Intersection}}) {
					if ui.button(c, 44 + i, X + i * third, CY + 178, third if i < 2 else W - 2 * third, 18, o.label) {
						if made := scene.combine(s, history, selected, other_ids[combine_with], o.op, o.name); made != 0 do selected = made
					}
				}
				ui.tooltip(c, X, CY + 178, third, 18, "Make the two one object")
				ui.tooltip(c, X + third, CY + 178, third, 18, "Remove the other from this one")
				ui.tooltip(c, X + 2 * third, CY + 178, W - 2 * third, 18, "Keep only where they overlap")
				combine_with = ui.dropdown(c, 90, X + COMBINE_LIST_X, CY + 158, W - COMBINE_LIST_X, 18, others[:], combine_with)   // last, so its list opens over the buttons
			}
		}
	}
	// A child of a tagged mesh can ride one of the parent's tags. The bottom row splits
	// between that choice and Look at it so every Shape tab widget still fits.
	if attach_mesh, can_attach := parent_mesh_tags(s, n); can_attach {
		names := make([dynamic]string, context.temp_allocator)
		append(&names, "None")
		current := 0
		for t in attach_mesh.tags {
			append(&names, t.name)
			if n.tag != "" && n.tag == t.name do current = len(names) - 1
		}
		look_x := X + panellayout.ATTACH_W + panellayout.SHAPE_ROW_GAP
		look_w := W - panellayout.ATTACH_W - panellayout.SHAPE_ROW_GAP
		if ui.button(c, 146, look_x, panellayout.LOOK_Y, look_w, panellayout.LOOK_H, "Look at it") {
			request_focus(s, selected, c.w, c.h)
		}
		ui.tooltip(c, look_x, panellayout.LOOK_Y, look_w, panellayout.LOOK_H, "Point the camera at it (F)")
		choice := ui.dropdown(c, 93, X, panellayout.LOOK_Y, panellayout.ATTACH_W, panellayout.LOOK_H, names[:], current)
		if choice != current do scene.set_tag(s, history, selected, names[choice] if choice > 0 else "")
		ui.tooltip(c, X, panellayout.LOOK_Y, panellayout.ATTACH_W, panellayout.LOOK_H, "Attach at a tag on the parent mesh")
	} else {
		look_w := W
		if n := scene.find_node(s, selected); can_edit_shape(n) {
			look_w = W / 2 - 1
			if ui.button(c, ID_BUILD + 18, X + W / 2, panellayout.LOOK_Y, W - W / 2, panellayout.LOOK_H, "Build...") do build_open()
			ui.tooltip(c, X + W / 2, panellayout.LOOK_Y, W - W / 2, panellayout.LOOK_H, "Copies in a row, a circle or a grid, or a smoother shape; and its numbers again later")
		}
		if ui.button(c, 146, X, panellayout.LOOK_Y, look_w, panellayout.LOOK_H, "Look at it") {
			request_focus(s, selected, c.w, c.h)
		}
		ui.tooltip(c, X, panellayout.LOOK_Y, look_w, panellayout.LOOK_H, "Point the camera at it (F)")
	}
	if n := scene.find_node(s, selected); n != nil {
		if _, is_mesh := mesh_ref_of(n); is_mesh {   // where a round shape has its Sides
			if ui.button(c, CHECK_BUTTON_ID, (panellayout.SHAPE_SIDES_X + c.w - panellayout.MIN_W), panellayout.SHAPE_REFERENCE_Y, panellayout.SHAPE_QUALITY_W, panellayout.SHAPE_REFERENCE_H, "Check") do check_open(selected)
			ui.tooltip(c, (panellayout.SHAPE_SIDES_X + c.w - panellayout.MIN_W), panellayout.SHAPE_REFERENCE_Y, panellayout.SHAPE_QUALITY_W, panellayout.SHAPE_REFERENCE_H, "Look for holes, backward faces and other faults, and mend them")
		}
	}
	shape_reference_toggle(c, s, history, selected)
	return selected
}

// The size row under Scale: Width, Height and Depth for a box, Radius and Height for a tube or
// cone, Radius for a sphere; nothing for other things. The numbers are the size as shown, the
// shape's own size times its scale, so they match what the picture shows.
shape_size_row :: proc(c: ^ui.Context, v: ^scene.Node_Values, y: int) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	shape, is_shape := v.kind.(scene.Shape)
	if !is_shape do return
	sc := v.xform.scale
	field :: proc(c: ^ui.Context, id, x, y, w: int, name: string, size: ^f32, scale: f32) {
		if scale <= 0 do return
		shown := size^ * scale
		if now := ui.drag_number(c, id, x, y, w, 18, name, shown, 0.01, 1000, 0.02); now != shown do size^ = now / scale
	}
	third, half := W / 3, W / 2
	#partial switch &k in shape {
	case scene.Box:
		field(c, 240, X, y, third, "W", &k.size.x, sc.x)
		field(c, 241, X + third, y, third, "H", &k.size.y, sc.y)
		field(c, 242, X + 2 * third, y, W - 2 * third, "D", &k.size.z, sc.z)
	case scene.Cylinder:
		field(c, 243, X, y, half, "Radius", &k.radius, sc.x)
		field(c, 244, X + half, y, W - half, "Height", &k.height, sc.y)
	case scene.Cone:
		field(c, 243, X, y, half, "Radius", &k.radius, sc.x)
		field(c, 244, X + half, y, W - half, "Height", &k.height, sc.y)
	case scene.Sphere:
		field(c, 243, X, y, half, "Radius", &k.radius, sc.x)
	}
	v.kind = scene.Node_Kind(shape)
}

// A lamp's rows in the Shape drawer, between the name and Delete: where it is (X, Height, Z),
// then Turn and Tilt to aim a spot. Its colour, brightness, size and spot are in Light > Lamps.
// Dragging a field is one undo step.
lamp_controls :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	v := scene.node_values(scene.find_node(s, selected))
	p := &v.xform.position
	p.x = ui.drag_number(c, 10, X, CY + 20, W, 18, "X", p.x, -1000, 1000, 0.02)
	p.y = ui.drag_number(c, 20, X, CY + 39, W, 18, "Height", p.y, -1000, 1000, 0.02)
	p.z = ui.drag_number(c, 30, X, CY + 58, W, 18, "Z", p.z, -1000, 1000, 0.02)
	turn, tilt, _ := linalg.euler_angles_yxz_from_quaternion_f32(v.xform.rotation)
	turn_deg, tilt_deg := math.to_degrees(turn) + 0, math.to_degrees(tilt) + 0
	if now := ui.drag_number(c, 53, X, CY + 77, W, 18, "Turn", turn_deg, -720, 720, 1, snap = 15); now != turn_deg {
		v.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians(now - turn_deg)) * v.xform.rotation
	}
	if now := ui.drag_number(c, 54, X, CY + 96, W, 18, "Tilt", tilt_deg, -720, 720, 1, snap = 15); now != tilt_deg {
		v.xform.rotation = linalg.quaternion_from_euler_angle_x_f32(math.to_radians(now - tilt_deg)) * v.xform.rotation
	}
	v.xform.rotation = linalg.normalize(v.xform.rotation)
	ui.tooltip(c, X, CY + 96, W, 18, "Tip a spot away from straight down")
	scene.set_node(s, history, selected, v, dragging = c.pointer.down && !c.pointer.pressed)
	ui.label(c, X, CY + 140, "Colour, brightness:", true)
	ui.label(c, X, CY + 140 + ui.GLYPH_H + 1, "Light tab, Lamps", true)
}
