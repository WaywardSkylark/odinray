// SPDX-License-Identifier: GPL-2.0-or-later
// Per-frame UI drawing, immediate-mode input handling, canvas, and modal dialogs.
package suitewindow

import "base:runtime"
import "core:fmt"
import "core:math"
import "src:texsuite"
import "src:ui"

pointer_from_input :: proc(input: ^Input) -> ui.Pointer {
	return ui.Pointer{
		x = int(math.floor(input.mouse_x)),
		y = int(math.floor(input.mouse_y)),
		down = input.held,
		pressed = input.pressed,
		released = input.released,
		wheel = int(math.round(input.wheel)),
		ctrl = input.ctrl,
		middle = input.other_held == 2,
		right_pressed = input.other_pressed == 3,
	}
}

text_input_from :: proc(input: ^Input) -> ui.Text_Input {
	n := clamp(input.text_len, 0, len(input.text))
	return ui.Text_Input{
		bytes = input.text[:n],
		backspace = input.backspace,
		submit = input.enter,
		cancel = input.escape || input.leave,
	}
}

frame :: proc(s: ^State, raw: Input, fb: []u32, w, h: int, now: f32) -> bool {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD() // the host has temp memory of its own in use
	s.host_changed = false
	input := raw
	if !input.held {
		s.drag_undo_active = false
		s.atlas_drag_undo_active = false
		s.shader_drag_undo_active = false
	}

	if !s.quit_requested && input.quit {
		shader_commit_active_edit(s) // text still being typed counts as unsaved
		if s.modal != .None || s.native_pending || s.dialog_pending {
			input.quit = false
		} else if has_unsaved(s) {
			input.quit = false
			begin_quit_flow(s)
		} else {
			return true
		}
	}

	shader_update_preview_time(s, now)
	shader_sync_edit_focus(s)
	if s.mode == .Shader {
		if shader_sync_open_texture(s) {
			refresh_shader_preview(s)
		}
	}

	mc := &s.ctx
	mc.framebuffer = fb
	mc.w = w
	mc.h = h
	mc.time = now
	mc.over_text = false

	modal_start := s.modal != .None
	if modal_start {
		mc.modal = true
		mc.modal_all = true
		if mc.focus_id != 0 || mc.open_id != 0 || mc.picker.id != 0 || mc.number_focus {
			reset_ctx_interaction(mc)
			mc.framebuffer = fb
			mc.w = w
			mc.h = h
			mc.time = now
		}
	} else {
		mc.modal = false
		mc.modal_all = false
	}

	ui.fill_rect(fb, w, h, 0, 0, w, h, ui.COLORS.background)

	if s.modal == .None {
		typing_now := typing(s)
		if !typing_now {
			if input.leave && mc.open_id != 0 {
				ui.menu_close(mc)
			}
			switch s.mode {
			case .Texture:
				if !s.stroke_active && !s.pan_drag {
					if input.undo do do_undo(s, mc)
					if input.redo do do_redo(s, mc)
				}
			case .Atlas:
				if !s.atlas_drag_undo_active {
					if input.undo do do_atlas_undo(s, mc)
					if input.redo do do_atlas_redo(s, mc)
				}
			case .Shader:
				if !s.shader_drag_undo_active {
					if input.undo { _ = shader_undo(s, mc) }
					if input.redo { _ = shader_redo(s, mc) }
				}
			}
			if input.open && !s.native_pending && !s.dialog_pending {
				switch s.mode {
				case .Texture: request_open_action(s)
				case .Atlas:   request_open_atlas_action(s)
				case .Shader:  shader_request_open_action(s)
				}
			}
			if input.save && !s.native_pending && !s.dialog_pending {
				switch s.mode {
				case .Texture: save_document(s, false)
				case .Atlas:   save_atlas(s, false)
				case .Shader:  shader_save(s, false)
				}
			}
			if input.save_as && !s.native_pending && !s.dialog_pending {
				switch s.mode {
				case .Texture: save_document(s, true)
				case .Atlas:   save_atlas(s, true)
				case .Shader:  shader_save(s, true)
				}
			}
		} else if s.mode == .Shader {
			if !s.shader_drag_undo_active {
				if input.undo { _ = shader_undo(s, mc) }
				if input.redo { _ = shader_redo(s, mc) }
			}
			if input.open && !s.native_pending && !s.dialog_pending do shader_request_open_action(s)
			if input.save && !s.native_pending && !s.dialog_pending do shader_save(s, false)
			if input.save_as && !s.native_pending && !s.dialog_pending do shader_save(s, true)
		}
		if s.modal != .None {
			mc.modal = true
			mc.modal_all = true
			reset_ctx_interaction(mc)
		}
	}

	mc.pointer = pointer_from_input(&input)
	mc.text_input = text_input_from(&input)
	defer mc.text_input = {}
	mc.over_text = false

	draw_ui(s, mc, &input)
	ui.overlays(mc)
	if s.shader_text_undo_active && (s.mode != .Shader || mc.focus_id != s.shader_text_edit_id) {
		s.shader_text_undo_active = false
		s.shader_text_edit_id = 0
	}

	if s.modal != .None {
		draw_modal(s, &input, fb, w, h, now)
	}
	defer s.quit_requested = false // told once: a window shown again starts afresh
	return s.quit_requested
}

// ---------------------------------------------------------------------------
// Main layout.

draw_ui :: proc(s: ^State, c: ^ui.Context, input: ^Input) {
	draw_top_bar(s, c)
	switch s.mode {
	case .Texture:
		draw_left_panel(s, c)
		draw_center_panel(s, c, input)
		draw_right_panel(s, c)
	case .Atlas:
		draw_atlas_left_panel(s, c)
		draw_atlas_center_panel(s, c, input)
		draw_atlas_right_panel(s, c)
	case .Shader:
		draw_shader_left_panel(s, c)
		draw_shader_center_panel(s, c)
		draw_shader_right_panel(s, c)
	}
	if s.mode != .Texture do draw_cache(s) // the canvas does it there
	draw_status_bar(s, c)
}

draw_top_bar :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	ui.draw_bevel(c, view, ui.Rect{0, 0, c.w, TOP_H}, ui.COLORS.background, true)
	ui.text_at(c, view, 8, (TOP_H - ui.GLYPH_H) / 2, TITLE, ui.COLORS.text)

	switch s.mode {
	case .Texture:
		if ui.button(c, ID_NEW, TOP_NEW_RECT.x, TOP_NEW_RECT.y, TOP_NEW_RECT.w, TOP_NEW_RECT.h, "New...") do request_new_action(s)
		if ui.button(c, ID_OPEN, TOP_OPEN_RECT.x, TOP_OPEN_RECT.y, TOP_OPEN_RECT.w, TOP_OPEN_RECT.h, "Open") do request_open_action(s)
		if ui.button(c, ID_SAVE, TOP_SAVE_RECT.x, TOP_SAVE_RECT.y, TOP_SAVE_RECT.w, TOP_SAVE_RECT.h, "Save") do save_document(s, false)
		if ui.button(c, ID_SAVE_AS, TOP_SAVE_AS_RECT.x, TOP_SAVE_AS_RECT.y, TOP_SAVE_AS_RECT.w, TOP_SAVE_AS_RECT.h, "Save as...") do save_document(s, true)
		if ui.button(c, ID_EXPORT, TOP_EXPORT_RECT.x, TOP_EXPORT_RECT.y, TOP_EXPORT_RECT.w, TOP_EXPORT_RECT.h, "Export...") do open_modal(s, .Export)

		can_undo := texsuite.history_can_undo(&s.history)
		if ui.button(c, ID_UNDO, TOP_UNDO_RECT.x, TOP_UNDO_RECT.y, TOP_UNDO_RECT.w, TOP_UNDO_RECT.h, "Undo", nil, can_undo) do do_undo(s, c)
		can_redo := texsuite.history_can_redo(&s.history)
		if ui.button(c, ID_REDO, TOP_REDO_RECT.x, TOP_REDO_RECT.y, TOP_REDO_RECT.w, TOP_REDO_RECT.h, "Redo", nil, can_redo) do do_redo(s, c)
		ui.tooltip(c, TOP_UNDO_RECT.x, TOP_UNDO_RECT.y, TOP_UNDO_RECT.w, TOP_UNDO_RECT.h, "Undo the last change (Ctrl+Z)")
		ui.tooltip(c, TOP_REDO_RECT.x, TOP_REDO_RECT.y, TOP_REDO_RECT.w, TOP_REDO_RECT.h, "Redo the last change (Ctrl+Y)")

		seed_in := f32(s.doc.seed)
		seed_out := ui.drag_number(c, ID_SEED, TOP_SEED_RECT.x, TOP_SEED_RECT.y, TOP_SEED_RECT.w, TOP_SEED_RECT.h, "Seed", seed_in, 0, 999999, 1.0)
		if seed_out != seed_in {
			set_seed(s, clamp(int(math.round(seed_out)), 0, 999999))
		}
		ui.tooltip(c, TOP_SEED_RECT.x, TOP_SEED_RECT.y, TOP_SEED_RECT.w, TOP_SEED_RECT.h, "Document seed: drag to change, click the number to type")
	case .Atlas:
		if ui.button(c, ID_ATLAS_OPEN, ATLAS_TOP_OPEN_RECT.x, ATLAS_TOP_OPEN_RECT.y, ATLAS_TOP_OPEN_RECT.w, ATLAS_TOP_OPEN_RECT.h, "Open atlas") do request_open_atlas_action(s)
		if ui.button(c, ID_ATLAS_SAVE, ATLAS_TOP_SAVE_RECT.x, ATLAS_TOP_SAVE_RECT.y, ATLAS_TOP_SAVE_RECT.w, ATLAS_TOP_SAVE_RECT.h, "Save atlas") do save_atlas(s, false)
		if ui.button(c, ID_ATLAS_SAVE_AS, ATLAS_TOP_SAVE_AS_RECT.x, ATLAS_TOP_SAVE_AS_RECT.y, ATLAS_TOP_SAVE_AS_RECT.w, ATLAS_TOP_SAVE_AS_RECT.h, "Save as...") do save_atlas(s, true)
		if ui.button(c, ID_ATLAS_EXPORT, ATLAS_TOP_EXPORT_RECT.x, ATLAS_TOP_EXPORT_RECT.y, ATLAS_TOP_EXPORT_RECT.w, ATLAS_TOP_EXPORT_RECT.h, "Export atlas...") do open_modal(s, .Export_Atlas)

		can_undo := texsuite.atlas_history_can_undo(&s.atlas_history)
		if ui.button(c, ID_ATLAS_UNDO, ATLAS_TOP_UNDO_RECT.x, ATLAS_TOP_UNDO_RECT.y, ATLAS_TOP_UNDO_RECT.w, ATLAS_TOP_UNDO_RECT.h, "Undo", nil, can_undo) do do_atlas_undo(s, c)
		can_redo := texsuite.atlas_history_can_redo(&s.atlas_history)
		if ui.button(c, ID_ATLAS_REDO, ATLAS_TOP_REDO_RECT.x, ATLAS_TOP_REDO_RECT.y, ATLAS_TOP_REDO_RECT.w, ATLAS_TOP_REDO_RECT.h, "Redo", nil, can_redo) do do_atlas_redo(s, c)
		ui.tooltip(c, ATLAS_TOP_UNDO_RECT.x, ATLAS_TOP_UNDO_RECT.y, ATLAS_TOP_UNDO_RECT.w, ATLAS_TOP_UNDO_RECT.h, "Undo the last change (Ctrl+Z)")
		ui.tooltip(c, ATLAS_TOP_REDO_RECT.x, ATLAS_TOP_REDO_RECT.y, ATLAS_TOP_REDO_RECT.w, ATLAS_TOP_REDO_RECT.h, "Redo the last change (Ctrl+Y)")
	case .Shader:
		if ui.button(c, ID_SHADER_OPEN, SHADER_TOP_OPEN_RECT.x, SHADER_TOP_OPEN_RECT.y, SHADER_TOP_OPEN_RECT.w, SHADER_TOP_OPEN_RECT.h, "Open shader") do shader_request_open_action(s)
		if ui.button(c, ID_SHADER_SAVE, SHADER_TOP_SAVE_RECT.x, SHADER_TOP_SAVE_RECT.y, SHADER_TOP_SAVE_RECT.w, SHADER_TOP_SAVE_RECT.h, "Save shader") do shader_save(s, false)
		if ui.button(c, ID_SHADER_SAVE_AS, SHADER_TOP_SAVE_AS_RECT.x, SHADER_TOP_SAVE_AS_RECT.y, SHADER_TOP_SAVE_AS_RECT.w, SHADER_TOP_SAVE_AS_RECT.h, "Save as...") do shader_save(s, true)
		can_undo := shader_can_undo(s)
		if ui.button(c, ID_SHADER_UNDO, SHADER_TOP_UNDO_RECT.x, SHADER_TOP_UNDO_RECT.y, SHADER_TOP_UNDO_RECT.w, SHADER_TOP_UNDO_RECT.h, "Undo", nil, can_undo) { _ = shader_undo(s, c) }
		can_redo := shader_can_redo(s)
		if ui.button(c, ID_SHADER_REDO, SHADER_TOP_REDO_RECT.x, SHADER_TOP_REDO_RECT.y, SHADER_TOP_REDO_RECT.w, SHADER_TOP_REDO_RECT.h, "Redo", nil, can_redo) { _ = shader_redo(s, c) }
		ui.tooltip(c, SHADER_TOP_UNDO_RECT.x, SHADER_TOP_UNDO_RECT.y, SHADER_TOP_UNDO_RECT.w, SHADER_TOP_UNDO_RECT.h, "Undo the last change (Ctrl+Z)")
		ui.tooltip(c, SHADER_TOP_REDO_RECT.x, SHADER_TOP_REDO_RECT.y, SHADER_TOP_REDO_RECT.w, SHADER_TOP_REDO_RECT.h, "Redo the last change (Ctrl+Y)")
	}

	texture_on := s.mode == .Texture
	new_texture := ui.toggle(c, ID_MODE_TEXTURE, TOP_TEXTURE_MODE_RECT.x, TOP_TEXTURE_MODE_RECT.y, TOP_TEXTURE_MODE_RECT.w, TOP_TEXTURE_MODE_RECT.h, "Texture", texture_on)
	if new_texture != texture_on {
		if new_texture && s.mode != .Texture {
			shader_commit_active_edit(s)
			s.mode = .Texture
			reset_ctx_interaction(c)
		}
	}
	atlas_on := s.mode == .Atlas
	new_atlas := ui.toggle(c, ID_MODE_ATLAS, TOP_ATLAS_MODE_RECT.x, TOP_ATLAS_MODE_RECT.y, TOP_ATLAS_MODE_RECT.w, TOP_ATLAS_MODE_RECT.h, "Atlas", atlas_on)
	if new_atlas != atlas_on {
		if new_atlas && s.mode != .Atlas {
			shader_commit_active_edit(s)
			s.mode = .Atlas
			reset_ctx_interaction(c)
		}
	}
	shader_on := s.mode == .Shader
	new_shader := ui.toggle(c, ID_MODE_SHADER, TOP_SHADER_MODE_RECT.x, TOP_SHADER_MODE_RECT.y, TOP_SHADER_MODE_RECT.w, TOP_SHADER_MODE_RECT.h, "Shader", shader_on)
	if new_shader != shader_on {
		if new_shader && s.mode != .Shader {
			shader_commit_active_edit(s)
			s.mode = .Shader
			reset_ctx_interaction(c)
			refresh_shader_preview(s)
		}
	}
}

// ---------------------------------------------------------------------------
// Left panel: layers and layer settings.

draw_left_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, LEFT_X, LEFT_Y, LEFT_W, LEFT_H, "Layers")
	blocked := s.modal != .None
	draw_layer_list(s, c, blocked)

	x := LEFT_INNER_X

	kind_idx := int(s.add_kind)
	new_kind := ui.dropdown(c, ID_KIND, x, ADD_ROW_Y, 140, 20, KIND_NAMES[:], kind_idx)
	if new_kind != kind_idx && new_kind >= 0 && new_kind < len(KIND_NAMES) {
		s.add_kind = texsuite.Layer_Kind(new_kind)
	}
	if ui.button(c, ID_ADD_LAYER, 156, ADD_ROW_Y, 78, 20, "Add layer") do add_layer_action(s)

	has_layer := s.selected_layer >= 0 && s.selected_layer < len(s.doc.layers)
	remove_enabled := has_layer
	up_enabled := has_layer && s.selected_layer < len(s.doc.layers) - 1
	down_enabled := has_layer && s.selected_layer > 0
	if ui.button(c, ID_REMOVE_LAYER, x, LAYER_BUTTONS_ROW_Y, 72, 20, "Remove", nil, remove_enabled) do remove_selected_layer(s)
	if ui.button(c, ID_MOVE_UP, x + 75, LAYER_BUTTONS_ROW_Y, 72, 20, "Up", nil, up_enabled) do move_selected_layer(s, 1)
	if ui.button(c, ID_MOVE_DOWN, x + 150, LAYER_BUTTONS_ROW_Y, 72, 20, "Down", nil, down_enabled) do move_selected_layer(s, -1)

	sel := s.selected_layer
	if sel >= 0 && sel < len(s.doc.layers) {
		draw_layer_settings(s, c, sel)
	} else {
		ui.label(c, x, LAYER_CONTROLS_Y, "No layer selected.", true)
	}
}

draw_layer_list :: proc(s: ^State, c: ^ui.Context, blocked: bool) {
	r := ui.Rect{LEFT_INNER_X, LAYERS_Y, LEFT_INNER_W, LAYERS_LIST_H}
	view := ui.viewport(c)
	ui.draw_bevel(c, view, r, ui.COLORS.field, false)
	inner := ui.Rect{r.x + 2, r.y + 2, r.w - 4, r.h - 4}

	n := len(s.doc.layers)
	content_h := n * LAYER_ROW_H
	max_scroll := max(0, content_h - inner.h)
	s.layer_scroll = clamp(s.layer_scroll, 0, max_scroll)
	if !blocked && ui.inside(r, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.layer_scroll = clamp(s.layer_scroll - c.pointer.wheel * LAYER_ROW_H, 0, max_scroll)
	}

	clip := inner
	if n == 0 {
		ui.label(c, inner.x + 4, inner.y + (inner.h - ui.GLYPH_H) / 2, "No layers.", true, &clip)
		return
	}
	target, _, _ := paint_target(s)
	for i in 0 ..< n {
		layer_idx := n - 1 - i
		ry := inner.y + i * LAYER_ROW_H - s.layer_scroll
		if ry + LAYER_ROW_H <= inner.y || ry >= inner.y + inner.h do continue
		row := ui.Rect{inner.x, ry, inner.w, LAYER_ROW_H}
		if layer_idx == s.selected_layer {
			ui.fill_at(c, clip, row.x, row.y, row.w, row.h, ui.COLORS.accent)
		} else if !blocked && ui.inside(row, c.pointer.x, c.pointer.y) {
			ui.fill_at(c, clip, row.x, row.y, row.w, row.h, ui.COLORS.hover)
		}
		if !blocked && !ui.pointer_held(c) && c.pointer.pressed && ui.inside(row, c.pointer.x, c.pointer.y) {
			select_layer_index(s, c, layer_idx)
		}
		on := s.doc.layers[layer_idx].on
		new_on := ui.toggle(c, ID_LAYER_TOGGLE_BASE + layer_idx, row.x + 2, row.y + (LAYER_ROW_H - 16) / 2, 20, 16, "", on, &clip)
		if new_on != on do set_layer_on(s, layer_idx, new_on)
		ui.text_at(c, clip, row.x + 28, row.y + (LAYER_ROW_H - ui.GLYPH_H) / 2, layer_display_name(s.doc.layers[layer_idx].kind), ui.COLORS.text)
		if marked := s.tool != .Pick && layer_idx == target; marked {
			ui.text_at(c, clip, row.x + row.w - ui.text_width(PAINT_MARK) - 4, row.y + (LAYER_ROW_H - ui.GLYPH_H) / 2, PAINT_MARK, ui.COLORS.text)
		}
	}
}

draw_layer_settings :: proc(s: ^State, c: ^ui.Context, sel: int) {
	x := LEFT_INNER_X
	w := LEFT_INNER_W

	on := s.doc.layers[sel].on
	new_on := ui.toggle(c, ID_LAYER_ON, x, LAYER_ON_ROW_Y, 78, 20, "On", on)
	if new_on != on do set_layer_on(s, sel, new_on)
	ui.label(c, x + 88, LAYER_ON_ROW_Y + 6, "Layer settings", true)

	ui.label(c, x, BLEND_ROW_Y + 6, "Blend", false)
	blend_idx := int(s.doc.layers[sel].blend)
	new_blend := ui.dropdown(c, ID_BLEND, x + 48, BLEND_ROW_Y, 174, 20, BLEND_NAMES[:], blend_idx)
	if new_blend != blend_idx && new_blend >= 0 && new_blend < len(BLEND_NAMES) {
		set_layer_blend(s, sel, new_blend)
	}

	old_strength := s.doc.layers[sel].strength
	new_strength := ui.slider(c, ID_STRENGTH, x, STRENGTH_ROW_Y, w, 18, "Strength", old_strength, 0, 1)
	if new_strength != old_strength {
		ensure_change_undo(s)
		s.doc.layers[sel].strength = new_strength
		doc_changed(s)
	}

	y := LAYER_CONTROLS_Y
	switch s.doc.layers[sel].kind {
	case .Flat:
		in_lin := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_lin := ui.color_field(c, ID_COLOR_A, x, y, w, "Colour", in_lin)
		update_layer_colour(s, sel, true, out_lin, in_lin)

	case .Noise:
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Dark colour", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		in_b := core_colour_to_linear(s.doc.layers[sel].color_b)
		out_b := ui.color_field(c, ID_COLOR_B, x, y, w, "Light colour", in_b)
		update_layer_colour(s, sel, false, out_b, in_b)
		y += ui.COLOR_FIELD_H + 2
		old_scale := s.doc.layers[sel].scale
		out_scale := ui.drag_number(c, ID_SCALE, x, y, w, 20, "Scale", old_scale, 1, 32, 0.25, nil, 1)
		if out_scale != old_scale {
			new_scale := clamp(int(math.round(out_scale)), 1, 32)
			if f32(new_scale) != old_scale {
				ensure_change_undo(s)
				s.doc.layers[sel].scale = f32(new_scale)
				doc_changed(s)
			}
		}
		y += 24
		old_detail := s.doc.layers[sel].detail
		new_detail := ui.slider(c, ID_DETAIL, x, y, w, 18, "Roughness", old_detail, 0, 1)
		if new_detail != old_detail {
			ensure_change_undo(s)
			s.doc.layers[sel].detail = new_detail
			doc_changed(s)
		}

	case .Bricks:
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Brick colour", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		in_b := core_colour_to_linear(s.doc.layers[sel].color_b)
		out_b := ui.color_field(c, ID_COLOR_B, x, y, w, "Mortar colour", in_b)
		update_layer_colour(s, sel, false, out_b, in_b)
		y += ui.COLOR_FIELD_H + 2
		old_cx := f32(s.doc.layers[sel].cells_x)
		out_cx := ui.drag_number(c, ID_CELLS_X, x, y, 108, 20, "Across", old_cx, 1, 32, 0.2, nil, 1)
		if out_cx != old_cx {
			new_cx := clamp(int(math.round(out_cx)), 1, 32)
			if f32(new_cx) != old_cx {
				ensure_change_undo(s)
				s.doc.layers[sel].cells_x = new_cx
				doc_changed(s)
			}
		}
		old_cy := f32(s.doc.layers[sel].cells_y)
		out_cy := ui.drag_number(c, ID_CELLS_Y, x + 114, y, 108, 20, "Down", old_cy, 1, 32, 0.2, nil, 1)
		if out_cy != old_cy {
			new_cy := clamp(int(math.round(out_cy)), 1, 32)
			if f32(new_cy) != old_cy {
				ensure_change_undo(s)
				s.doc.layers[sel].cells_y = new_cy
				doc_changed(s)
			}
		}
		y += 24
		old_mortar := s.doc.layers[sel].mortar
		new_mortar := ui.slider(c, ID_MORTAR, x, y, w, 18, "Mortar width", old_mortar, 0, 0.45)
		if new_mortar != old_mortar {
			ensure_change_undo(s)
			s.doc.layers[sel].mortar = new_mortar
			doc_changed(s)
		}
		y += 22
		old_var := s.doc.layers[sel].variation
		new_var := ui.slider(c, ID_VARIATION, x, y, w, 18, "Variation", old_var, 0, 1)
		if new_var != old_var {
			ensure_change_undo(s)
			s.doc.layers[sel].variation = new_var
			doc_changed(s)
		}

	case .Tiles:
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Tile colour", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		in_b := core_colour_to_linear(s.doc.layers[sel].color_b)
		out_b := ui.color_field(c, ID_COLOR_B, x, y, w, "Grout colour", in_b)
		update_layer_colour(s, sel, false, out_b, in_b)
		y += ui.COLOR_FIELD_H + 2
		old_cx := f32(s.doc.layers[sel].cells_x)
		out_cx := ui.drag_number(c, ID_CELLS_X, x, y, 108, 20, "Across", old_cx, 1, 32, 0.2, nil, 1)
		if out_cx != old_cx {
			new_cx := clamp(int(math.round(out_cx)), 1, 32)
			if f32(new_cx) != old_cx {
				ensure_change_undo(s)
				s.doc.layers[sel].cells_x = new_cx
				doc_changed(s)
			}
		}
		old_cy := f32(s.doc.layers[sel].cells_y)
		out_cy := ui.drag_number(c, ID_CELLS_Y, x + 114, y, 108, 20, "Down", old_cy, 1, 32, 0.2, nil, 1)
		if out_cy != old_cy {
			new_cy := clamp(int(math.round(out_cy)), 1, 32)
			if f32(new_cy) != old_cy {
				ensure_change_undo(s)
				s.doc.layers[sel].cells_y = new_cy
				doc_changed(s)
			}
		}
		y += 24
		old_mortar := s.doc.layers[sel].mortar
		new_mortar := ui.slider(c, ID_MORTAR, x, y, w, 18, "Grout width", old_mortar, 0, 0.45)
		if new_mortar != old_mortar {
			ensure_change_undo(s)
			s.doc.layers[sel].mortar = new_mortar
			doc_changed(s)
		}
		y += 22
		old_var := s.doc.layers[sel].variation
		new_var := ui.slider(c, ID_VARIATION, x, y, w, 18, "Variation", old_var, 0, 1)
		if new_var != old_var {
			ensure_change_undo(s)
			s.doc.layers[sel].variation = new_var
			doc_changed(s)
		}

	case .Grime:
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Grime colour", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		old_scale := s.doc.layers[sel].scale
		out_scale := ui.drag_number(c, ID_SCALE, x, y, w, 20, "Scale", old_scale, 1, 16, 0.25, nil, 1)
		if out_scale != old_scale {
			new_scale := clamp(int(math.round(out_scale)), 1, 16)
			if f32(new_scale) != old_scale {
				ensure_change_undo(s)
				s.doc.layers[sel].scale = f32(new_scale)
				doc_changed(s)
			}
		}
		y += 24
		old_detail := s.doc.layers[sel].detail
		new_detail := ui.slider(c, ID_DETAIL, x, y, w, 18, "Coverage", old_detail, 0, 1)
		if new_detail != old_detail {
			ensure_change_undo(s)
			s.doc.layers[sel].detail = new_detail
			doc_changed(s)
		}

	case .Edge_Wear:
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Wear colour", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		old_scale := s.doc.layers[sel].scale
		out_scale := ui.drag_number(c, ID_SCALE, x, y, w, 20, "Width", old_scale, 1, 6, 0.1, nil, 1)
		if out_scale != old_scale {
			new_scale := clamp(int(math.round(out_scale)), 1, 6)
			if f32(new_scale) != old_scale {
				ensure_change_undo(s)
				s.doc.layers[sel].scale = f32(new_scale)
				doc_changed(s)
			}
		}
		y += 24
		old_detail := s.doc.layers[sel].detail
		new_detail := ui.slider(c, ID_DETAIL, x, y, w, 18, "Roughness", old_detail, 0, 1)
		if new_detail != old_detail {
			ensure_change_undo(s)
			s.doc.layers[sel].detail = new_detail
			doc_changed(s)
		}

	case .Corrosion:
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Light rust", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		in_b := core_colour_to_linear(s.doc.layers[sel].color_b)
		out_b := ui.color_field(c, ID_COLOR_B, x, y, w, "Dark rust", in_b)
		update_layer_colour(s, sel, false, out_b, in_b)
		y += ui.COLOR_FIELD_H + 2
		old_amount := s.doc.layers[sel].corrosion_amount
		new_amount := ui.slider(c, ID_CORROSION_AMOUNT, x, y, w, 18, "Amount", old_amount, 0, 1)
		if new_amount != old_amount {
			ensure_change_undo(s)
			s.doc.layers[sel].corrosion_amount = new_amount
			doc_changed(s)
		}
		y += 22
		old_size := s.doc.layers[sel].corrosion_size
		out_size := ui.drag_number(c, ID_CORROSION_SIZE, x, y, w, 20, "Patches", old_size, 1, 16, 0.2, nil, 1)
		if out_size != old_size {
			new_size := clamp(int(math.round(out_size)), 1, 16)
			if f32(new_size) != old_size {
				ensure_change_undo(s)
				s.doc.layers[sel].corrosion_size = f32(new_size)
				doc_changed(s)
			}
		}
		y += 24
		old_roughness := s.doc.layers[sel].corrosion_roughness
		new_roughness := ui.slider(c, ID_CORROSION_ROUGHNESS, x, y, w, 18, "Roughness", old_roughness, 0, 1)
		if new_roughness != old_roughness {
			ensure_change_undo(s)
			s.doc.layers[sel].corrosion_roughness = new_roughness
			doc_changed(s)
		}
		y += 22
		old_streaks := s.doc.layers[sel].corrosion_streaks
		new_streaks := ui.slider(c, ID_CORROSION_STREAKS, x, y, w, 18, "Streaks", old_streaks, 0, 1)
		if new_streaks != old_streaks {
			ensure_change_undo(s)
			s.doc.layers[sel].corrosion_streaks = new_streaks
			doc_changed(s)
		}

	case .Details:
		old_kind := s.doc.layers[sel].detail_kind
		ui.label(c, x, y + 6, "Kind", false)
		new_kind_idx := ui.dropdown(c, ID_DETAILS_KIND, x + 48, y, 174, 20, DETAIL_KIND_NAMES[:], int(old_kind))
		if new_kind_idx != int(old_kind) && new_kind_idx >= 0 && new_kind_idx < len(DETAIL_KIND_NAMES) {
			new_kind := texsuite.Details_Kind(new_kind_idx)
			push_undo(s)
			s.doc.layers[sel].detail_kind = new_kind
			switch new_kind {
			case .Rivets:
				s.doc.layers[sel].detail_size = 4
				s.doc.layers[sel].detail_spacing = 16
			case .Scratches:
				s.doc.layers[sel].detail_size = 16
				s.doc.layers[sel].detail_count = 8
			case .Cracks:
				s.doc.layers[sel].detail_size = 28
				s.doc.layers[sel].detail_count = 3
			case .Panel_Lines:
				s.doc.layers[sel].detail_size = 2
				s.doc.layers[sel].detail_spacing = 16
			}
			s.doc.layers[sel].color_a = texsuite.details_kind_default_color(new_kind)
			doc_changed(s)
		}
		y += 24
		in_a := core_colour_to_linear(s.doc.layers[sel].color_a)
		out_a := ui.color_field(c, ID_COLOR_A, x, y, w, "Colour", in_a)
		update_layer_colour(s, sel, true, out_a, in_a)
		y += ui.COLOR_FIELD_H + 2
		old_size := s.doc.layers[sel].detail_size
		out_size := ui.drag_number(c, ID_DETAILS_SIZE, x, y, w, 20, "Size", old_size, 1, 64, 0.2, nil, 1)
		if out_size != old_size {
			new_size := f32(clamp(int(math.round(out_size)), 1, 64))
			if new_size != old_size {
				ensure_change_undo(s)
				s.doc.layers[sel].detail_size = new_size
				doc_changed(s)
			}
		}
		y += 24
		switch s.doc.layers[sel].detail_kind {
		case .Rivets, .Panel_Lines:
			old_spacing := s.doc.layers[sel].detail_spacing
			out_spacing := ui.drag_number(c, ID_DETAILS_SPACING, x, y, w, 20, "Spacing", old_spacing, 4, 64, 0.2, nil, 1)
			if out_spacing != old_spacing {
				new_spacing := f32(clamp(int(math.round(out_spacing)), 4, 64))
				if new_spacing != old_spacing {
					ensure_change_undo(s)
					s.doc.layers[sel].detail_spacing = new_spacing
					doc_changed(s)
				}
			}
		case .Scratches, .Cracks:
			old_count := f32(s.doc.layers[sel].detail_count)
			out_count := ui.drag_number(c, ID_DETAILS_COUNT, x, y, w, 20, "Count", old_count, 1, 32, 0.2, nil, 1)
			if out_count != old_count {
				new_count := clamp(int(math.round(out_count)), 1, 32)
				if new_count != s.doc.layers[sel].detail_count {
					ensure_change_undo(s)
					s.doc.layers[sel].detail_count = new_count
					doc_changed(s)
				}
			}
		}
		y += 24
		old_depth := s.doc.layers[sel].detail_depth
		out_depth := ui.drag_number(c, ID_DETAILS_DEPTH, x, y, w, 20, "Depth", old_depth, 0, 8, 0.1, nil, 0)
		if out_depth != old_depth {
			new_depth := clamp(out_depth, 0, 8)
			if new_depth != old_depth {
				ensure_change_undo(s)
				s.doc.layers[sel].detail_depth = new_depth
				doc_changed(s)
			}
		}

	case .Paint:
		ui.label(c, x, y, "Use the brush, eraser or fill", false)
		ui.label(c, x, y + 14, "on this layer.", false)
	}
}

// ---------------------------------------------------------------------------
// Center panel: tools, zoom and canvas.

draw_center_panel :: proc(s: ^State, c: ^ui.Context, input: ^Input) {
	ui.panel(c, CENTER_X, CENTER_Y, CENTER_W, CENTER_H, "Canvas")

	// Tools row.
	brush_on := s.tool == .Brush
	new_brush := ui.toggle(c, ID_TOOL_BRUSH, 252, 62, 76, 22, "Brush", brush_on)
	if new_brush != brush_on {
		if new_brush do s.tool = .Brush
	}
	eraser_on := s.tool == .Eraser
	new_eraser := ui.toggle(c, ID_TOOL_ERASER, 332, 62, 80, 22, "Eraser", eraser_on)
	if new_eraser != eraser_on {
		if new_eraser do s.tool = .Eraser
	}
	fill_on := s.tool == .Fill
	new_fill := ui.toggle(c, ID_TOOL_FILL, 416, 62, 64, 22, "Fill", fill_on)
	if new_fill != fill_on {
		if new_fill do s.tool = .Fill
	}
	pick_on := s.tool == .Pick
	new_pick := ui.toggle(c, ID_TOOL_PICK, 484, 62, 68, 22, "Pick", pick_on)
	if new_pick != pick_on {
		if new_pick do s.tool = .Pick
	}
	size_in := f32(s.brush_size)
	size_out := ui.drag_number(c, ID_BRUSH_SIZE, 560, 62, 124, 22, "Size", size_in, 1, 16, 0.2, nil, 1)
	if size_out != size_in {
		s.brush_size = clamp(int(math.round(size_out)), 1, 16)
	}
	ui.tooltip(c, 560, 62, 124, 22, "Brush size (1 to 16)")

	// Zoom row.
	if ui.button(c, ID_ZOOM_OUT, 252, 88, 66, 22, "Zoom -") do s.zoom = zoom_step(s.zoom, false)
	if ui.button(c, ID_ZOOM_IN, 322, 88, 66, 22, "Zoom +") do s.zoom = zoom_step(s.zoom, true)
	if ui.button(c, ID_ZOOM_FIT, 392, 88, 50, 22, "Fit") do fit_view(s)
	zoom_text := fmt.tprintf("Zoom %dx", s.zoom) if s.zoom > 0 else fmt.tprintf("Zoom 1/%d", -s.zoom)
	ui.label(c, 450, 88 + (22 - ui.GLYPH_H) / 2, zoom_text, false)

	process_canvas_input(s, input, c)
	draw_paint_note(s, c)
	draw_canvas(s, c)
}

// The painted layer the brush, eraser and fill work on: the chosen one, else the topmost; or a new one.
paint_target :: proc(s: ^State) -> (idx: int, create: bool, ok: bool) {
	sel := s.selected_layer
	if sel >= 0 && sel < len(s.doc.layers) && s.doc.layers[sel].kind == .Paint do return sel, false, true
	if existing := texsuite.doc_find_paint(&s.doc); existing >= 0 do return existing, false, true
	if len(s.doc.layers) >= texsuite.MAX_LAYERS do return -1, false, false
	return -1, true, true
}

resolve_paint_target :: proc(s: ^State, ctx: ^ui.Context) -> (idx: int, create: bool, ok: bool) {
	idx, create, ok = paint_target(s)
	if !ok {
		set_status(s, "At most 16 layers.")
	} else if !create {
		select_layer_index(s, ctx, idx)
	}
	return
}

// What a stroke would do, for the line by the tools and its tip.
paint_note :: proc(s: ^State) -> (note, tip: string) {
	if s.tool == .Pick do return "", ""
	idx, create, ok := paint_target(s)
	switch {
	case !ok:                    return "No room for a layer", "Painting needs a layer of its own, and there are 16 already: remove one"
	case create:                 return "Makes a new layer", "The chosen layer cannot be painted on: a stroke adds a layer of painted pixels on top"
	case idx == s.selected_layer: return "Paints on this layer", "A stroke lands on the chosen layer"
	}
	return "Paints on marked layer", "The chosen layer cannot be painted on: a stroke lands on the layer marked in the list"
}

draw_paint_note :: proc(s: ^State, c: ^ui.Context) {
	note, tip := paint_note(s)
	if note == "" do return
	r := PAINT_NOTE_RECT
	ui.label(c, r.x, r.y + (r.h - ui.GLYPH_H) / 2, note)
	ui.tooltip(c, r.x, r.y, r.w, r.h, tip)
}

paint_line :: proc(s: ^State, layer_idx, x0, y0, x1, y1: int, erase: bool) {
	if layer_idx < 0 || layer_idx >= len(s.doc.layers) do return
	if s.doc.layers[layer_idx].kind != .Paint do return
	texsuite.brush_line(&s.doc.layers[layer_idx], s.doc.width, s.doc.height, x0, y0, x1, y1, s.brush_size, s.current_colour, erase)
	doc_changed(s)
}

begin_paint_stroke :: proc(s: ^State, ctx: ^ui.Context, px, py: int) {
	idx, create, ok := resolve_paint_target(s, ctx)
	if !ok do return
	if create {
		push_undo(s)
		new_idx := texsuite.doc_add_layer(&s.doc, .Paint)
		if new_idx < 0 {
			set_status(s, "At most 16 layers.")
			return
		}
		idx = new_idx
		if s.selected_layer != idx {
			s.selected_layer = idx
			ui.clear_number_focus(ctx)
			ctx.focus_id = 0
			ctx.text_fresh = false
			ctx.picker = {}
		}
	} else {
		push_undo(s)
	}
	s.stroke_active = true
	s.stroke_layer = idx
	s.stroke_last_x = px
	s.stroke_last_y = py
	s.stroke_erase = s.tool == .Eraser
	paint_line(s, idx, px, py, px, py, s.stroke_erase)
}

do_fill :: proc(s: ^State, ctx: ^ui.Context, px, py: int) {
	idx, create, ok := resolve_paint_target(s, ctx)
	if !ok do return
	if create {
		push_undo(s)
		new_idx := texsuite.doc_add_layer(&s.doc, .Paint)
		if new_idx < 0 {
			set_status(s, "At most 16 layers.")
			return
		}
		idx = new_idx
		if s.selected_layer != idx {
			s.selected_layer = idx
			ui.clear_number_focus(ctx)
			ctx.focus_id = 0
			ctx.text_fresh = false
			ctx.picker = {}
		}
		_ = texsuite.flood_fill(&s.doc.layers[idx], s.doc.width, s.doc.height, px, py, s.current_colour)
		doc_changed(s)
		return
	}
	need := s.doc.width * s.doc.height * 4
	pixels := s.doc.layers[idx].pixels
	if len(pixels) >= need {
		wx := texsuite.wrap_index(px, s.doc.width)
		wy := texsuite.wrap_index(py, s.doc.height)
		i := (wy * s.doc.width + wx) * 4
		colour := s.current_colour
		if pixels[i + 3] == 255 && pixels[i] == colour[0] && pixels[i + 1] == colour[1] && pixels[i + 2] == colour[2] {
			return
		}
	}
	push_undo(s)
	_ = texsuite.flood_fill(&s.doc.layers[idx], s.doc.width, s.doc.height, px, py, s.current_colour)
	doc_changed(s)
}

do_pick :: proc(s: ^State, px, py: int) {
	ensure_cache(s)
	if len(s.cached) < s.doc.width * s.doc.height * 4 do return
	if colour, ok := texsuite.pick_colour(s.cached, s.doc.width, s.doc.height, px, py); ok {
		s.current_colour = colour
		s.selected_palette = palette_index_of(s, colour)
	}
}

process_canvas_input :: proc(s: ^State, input: ^Input, c: ^ui.Context) {
	if s.modal != .None do return
	mx := int(math.floor(input.mouse_x))
	my := int(math.floor(input.mouse_y))
	canvas := ui.Rect{CANVAS_X, CANVAS_Y, CANVAS_W, CANVAS_H}
	menu := ui.menu_held(c)

	if ui.inside(canvas, mx, my) && !menu && input.wheel != 0 && !s.pan_drag && !s.stroke_active {
		if input.wheel > 0 {
			s.zoom = zoom_step(s.zoom, true)
		} else if input.wheel < 0 {
			s.zoom = zoom_step(s.zoom, false)
		}
	}

	if (input.other_pressed == 2 || input.other_pressed == 3) && ui.inside(canvas, mx, my) && !menu && !s.stroke_active {
		s.pan_drag = true
		s.pan_last_x = input.mouse_x
		s.pan_last_y = input.mouse_y
	}
	if s.pan_drag {
		if input.other_held == 0 {
			s.pan_drag = false
		} else {
			dx := input.mouse_x - s.pan_last_x
			dy := input.mouse_y - s.pan_last_y
			s.pan_x += int(math.round(dx))
			s.pan_y += int(math.round(dy))
			s.pan_last_x = input.mouse_x
			s.pan_last_y = input.mouse_y
		}
	}

	ox, oy := canvas_origin(s)

	if s.stroke_active {
		if s.stroke_layer >= 0 && s.stroke_layer < len(s.doc.layers) && s.doc.layers[s.stroke_layer].kind == .Paint {
			px := canvas_pixel(mx - ox, s.doc.width, s.zoom)
			py := canvas_pixel(my - oy, s.doc.height, s.zoom)
			if (input.held || input.released) && (px != s.stroke_last_x || py != s.stroke_last_y) {
				paint_line(s, s.stroke_layer, s.stroke_last_x, s.stroke_last_y, px, py, s.stroke_erase)
				s.stroke_last_x = px
				s.stroke_last_y = py
			}
		}
	} else if !menu && input.pressed && ui.inside(canvas, mx, my) {
		px := canvas_pixel(mx - ox, s.doc.width, s.zoom)
		py := canvas_pixel(my - oy, s.doc.height, s.zoom)
		switch s.tool {
		case .Brush, .Eraser:
			begin_paint_stroke(s, c, px, py)
		case .Fill:
			do_fill(s, c, px, py)
		case .Pick:
			do_pick(s, px, py)
		}
	}

	if s.stroke_active && !input.held {
		s.stroke_active = false
		s.drag_undo_active = false
	}
}

// An RGBA pixel as the window shows it at x, y: over grey squares where it can be seen through.
shown_colour :: proc(p: []u8, x, y: int) -> u32 {
	if p[3] == 255 do return u32(p[0]) << 16 | u32(p[1]) << 8 | u32(p[2])
	back := 0x99 if (x / 8 + y / 8) % 2 == 0 else 0x66
	a := int(p[3])
	mix :: proc(v: u8, back, a: int) -> u32 { return u32((int(v) * a + back * (255 - a) + 127) / 255) }
	return mix(p[0], back, a) << 16 | mix(p[1], back, a) << 8 | mix(p[2], back, a)
}

// The middle colour of a square of pixels, for a zoom below 1x.
shown_block :: proc(pixels: []u8, w, h, x0, y0, side, x, y: int) -> u32 {
	sum: [4]int
	n := 0
	for py in y0 ..< min(y0 + side, h) do for px in x0 ..< min(x0 + side, w) {
		p := pixels[(py * w + px) * 4:][:4]
		a := int(p[3])
		sum += {int(p[0]) * a, int(p[1]) * a, int(p[2]) * a, a}
		n += 1
	}
	if sum[3] == 0 || n == 0 do return shown_colour({0, 0, 0, 0}, x, y)
	half := sum[3] / 2
	return shown_colour({u8((sum[0] + half) / sum[3]), u8((sum[1] + half) / sum[3]), u8((sum[2] + half) / sum[3]), u8((sum[3] + n / 2) / n)}, x, y)
}

draw_canvas :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	canvas := ui.Rect{CANVAS_X, CANVAS_Y, CANVAS_W, CANVAS_H}
	ui.draw_bevel(c, view, canvas, ui.COLORS.bevel_dark, false)
	draw_cache(s)

	tw, th := s.doc.width, s.doc.height
	z := s.zoom
	ox, oy := canvas_origin(s)
	tex := ui.Rect{ox, oy, zoomed(tw, z), zoomed(th, z)}
	vis := ui.intersect(canvas, tex)
	fb := c.framebuffer
	if vis.w > 0 && vis.h > 0 && len(s.cached) >= tw * th * 4 && len(fb) >= c.w * c.h {
		for py in vis.y ..< vis.y + vis.h {
			for px in vis.x ..< vis.x + vis.w {
				if z > 0 {
					fb[py * c.w + px] = shown_colour(s.cached[(((py - oy) / z) * tw + (px - ox) / z) * 4:], px, py)
				} else {
					fb[py * c.w + px] = shown_block(s.cached, tw, th, (px - ox) * -z, (py - oy) * -z, -z, px, py)
				}
			}
		}
		if z >= 8 {
			gx := ox + ((vis.x - ox + z - 1) / z) * z
			for gx < vis.x + vis.w {
				for py in vis.y ..< vis.y + vis.h {
					idx := py * c.w + gx
					fb[idx] = (fb[idx] >> 1) & 0x007F7F7F
				}
				gx += z
			}
			gy := oy + ((vis.y - oy + z - 1) / z) * z
			for gy < vis.y + vis.h {
				for px in vis.x ..< vis.x + vis.w {
					idx := gy * c.w + px
					fb[idx] = (fb[idx] >> 1) & 0x007F7F7F
				}
				gy += z
			}
		}
	}

	if s.modal == .None && z > 0 && !ui.menu_held(c) && ui.inside(canvas, c.pointer.x, c.pointer.y) {
		hx := floor_div(c.pointer.x - ox, z)
		hy := floor_div(c.pointer.y - oy, z)
		if hx >= 0 && hx < tw && hy >= 0 && hy < th {
			pr := ui.Rect{ox + hx * z, oy + hy * z, z, z}
			ui.draw_border(c, canvas, pr, 0x00101018)
			if pr.w >= 3 && pr.h >= 3 {
				ui.draw_border(c, canvas, ui.Rect{pr.x + 1, pr.y + 1, pr.w - 2, pr.h - 2}, 0x00FFFFFF)
			}
		}
	}
	ui.draw_border(c, view, canvas, ui.COLORS.border)
}

// ---------------------------------------------------------------------------
// Right panel: 3 x 3 preview and palette.

draw_right_panel :: proc(s: ^State, c: ^ui.Context) {
	draw_preview_panel(s, c)
	draw_palette_panel(s, c)
}

blit_preview_tile :: proc(c: ^ui.Context, dx, dy, tile_w: int, tile: []u8) {
	fb := c.framebuffer
	if len(fb) < c.w * c.h || len(tile) < tile_w * tile_w * 4 do return
	for y in 0 ..< tile_w {
		py := dy + y
		if py < 0 || py >= c.h do continue
		for x in 0 ..< tile_w {
			px := dx + x
			if px < 0 || px >= c.w do continue
			si := (y * tile_w + x) * 4
			fb[py * c.w + px] = shown_colour(tile[si:], px, py)
		}
	}
}

draw_preview_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, RIGHT_X, RIGHT_Y, RIGHT_W, RIGHT_PREVIEW_H, "3 x 3 preview")
	px := RIGHT_X + (RIGHT_W - PREVIEW_SIZE) / 2
	py := RIGHT_PREVIEW_Y
	view := ui.viewport(c)
	if len(s.preview) >= PREVIEW_TILE * PREVIEW_TILE * 4 {
		for ty in 0 ..< 3 {
			for tx in 0 ..< 3 {
				blit_preview_tile(c, px + tx * PREVIEW_TILE, py + ty * PREVIEW_TILE, PREVIEW_TILE, s.preview)
			}
		}
	} else {
		ui.fill_at(c, view, px, py, PREVIEW_SIZE, PREVIEW_SIZE, ui.COLORS.bevel_dark)
	}
	ui.draw_border(c, view, ui.Rect{px - 1, py - 1, PREVIEW_SIZE + 2, PREVIEW_SIZE + 2}, ui.COLORS.border)

	ur, lr := USE_ON_SELECTED_RECT, ADD_TO_LIBRARY_RECT
	if ui.button(c, ID_USE_ON_SELECTED, ur.x, ur.y, ur.w, ur.h, "Use on selected", nil, s.host_selected) do s.picture_request = .Use_On_Selected
	ui.tooltip(c, ur.x, ur.y, ur.w, ur.h, "Put this picture on the selected object" if s.host_selected else "Select an object in the scene first")
	if ui.button(c, ID_ADD_TO_LIBRARY, lr.x, lr.y, lr.w, lr.h, "Add to library") do s.picture_request = .Add_To_Library
	ui.tooltip(c, lr.x, lr.y, lr.w, lr.h, "Keep this picture in the library")
	pr := INTO_PACKAGE_RECT
	if ui.button(c, ID_INTO_PACKAGE, pr.x, pr.y, pr.w, pr.h, "Into package") do s.picture_request = .Into_Package
	ui.tooltip(c, pr.x, pr.y, pr.w, pr.h, "Put this picture into the open package")
}

draw_palette_panel :: proc(s: ^State, c: ^ui.Context) {
	panel_h := RIGHT_H - (PALETTE_PANEL_Y - RIGHT_Y)
	ui.panel(c, RIGHT_X, PALETTE_PANEL_Y, RIGHT_W, panel_h, "Palette")
	blocked := s.modal != .None
	view := ui.viewport(c)

	grid_x0 := RIGHT_X + 6
	grid_w := RIGHT_W - 12
	grid := ui.Rect{grid_x0, PALETTE_GRID_Y, grid_w, PALETTE_GRID_H}
	ui.draw_bevel(c, view, grid, ui.COLORS.field, false)
	clip := ui.Rect{grid.x + 2, grid.y + 2, grid.w - 4, grid.h - 4}

	n := len(s.doc.palette)
	rows := (n + PALETTE_COLS - 1) / PALETTE_COLS
	content_h := rows * PALETTE_STEP_Y
	max_scroll := max(0, content_h - clip.h)
	s.palette_scroll = clamp(s.palette_scroll, 0, max_scroll)
	if !blocked && ui.inside(grid, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.palette_scroll = clamp(s.palette_scroll - c.pointer.wheel * PALETTE_STEP_Y, 0, max_scroll)
	}
	if n == 0 {
		ui.label(c, grid.x + 8, grid.y + (grid.h - ui.GLYPH_H) / 2, "No colours.", true, &clip)
	}
	swatch_row_w := PALETTE_COLS * PALETTE_STEP_X - 2
	grid_x := grid.x + (grid.w - swatch_row_w) / 2
	for i in 0 ..< n {
		col := i % PALETTE_COLS
		row := i / PALETTE_COLS
		sx := grid_x + col * PALETTE_STEP_X
		sy := clip.y + 1 + row * PALETTE_STEP_Y - s.palette_scroll
		if sy + PALETTE_TILE_H <= clip.y || sy >= clip.y + clip.h do continue
		sw := ui.Rect{sx, sy, PALETTE_TILE_W, PALETTE_TILE_H}
		selected := i == s.selected_palette || s.doc.palette[i] == s.current_colour
		ui.fill_at(c, clip, sw.x, sw.y, sw.w, sw.h, rgb_u32(s.doc.palette[i]))
		if selected {
			ui.draw_border(c, clip, ui.Rect{sw.x - 1, sw.y - 1, sw.w + 2, sw.h + 2}, ui.COLORS.accent)
			ui.draw_border(c, clip, ui.Rect{sw.x, sw.y, sw.w, sw.h}, ui.COLORS.accent)
		} else {
			ui.draw_border(c, clip, sw, ui.COLORS.border)
		}
		visible := ui.intersect(clip, sw)
		if !blocked && !ui.menu_held(c) && c.pointer.pressed && ui.inside(visible, c.pointer.x, c.pointer.y) {
			s.current_colour = s.doc.palette[i]
			s.selected_palette = i
		}
	}

	in_lin := bytes_colour_to_linear(s.current_colour)
	out_lin := ui.color_field(c, ID_CURRENT_COLOUR, grid_x0, PALETTE_CURRENT_Y, grid_w, "Current colour", in_lin)
	if out_lin != in_lin {
		s.current_colour = linear_to_bytes_colour(out_lin)
		s.selected_palette = palette_index_of(s, s.current_colour)
	}

	half := (grid_w - 6) / 2
	if ui.button(c, ID_PAL_LOAD, grid_x0, PALETTE_BUTTONS_Y, half, 20, "Load palette") do request_dialog(s, .Load_Palette, "")
	if ui.button(c, ID_PAL_SAVE, grid_x0 + half + 6, PALETTE_BUTTONS_Y, half, 20, "Save palette") do save_palette(s)
	if ui.button(c, ID_PAL_ADD, grid_x0, PALETTE_BUTTONS2_Y, half, 20, "Add colour") do palette_add_current(s)
	can_remove := s.selected_palette >= 0 && s.selected_palette < len(s.doc.palette)
	if ui.button(c, ID_PAL_REMOVE, grid_x0 + half + 6, PALETTE_BUTTONS2_Y, half, 20, "Remove colour", nil, can_remove) {
		palette_remove_selected(s)
	}

	on := s.doc.use_palette
	new_on := ui.toggle(c, ID_USE_PALETTE, grid_x0, PALETTE_REDUCE_Y, grid_w, 20, "Reduce to palette", on)
	if new_on != on do set_use_palette(s, new_on)

	hint := "Add colours to use this option." if len(s.doc.palette) == 0 else "On uses only palette colours."
	ui.label(c, grid_x0 + 4, PALETTE_HINT_Y, hint, true)
}

// ---------------------------------------------------------------------------
// Status bar.

draw_status_bar :: proc(s: ^State, c: ^ui.Context) {
	view := ui.viewport(c)
	r := ui.Rect{STATUS_X, STATUS_Y, STATUS_W, STATUS_H}
	ui.draw_bevel(c, view, r, ui.COLORS.field, false)
	y := STATUS_Y + (STATUS_H - ui.GLYPH_H) / 2
	right_x := STATUS_X + STATUS_W - 8

	active_dirty := s.dirty
	active_path := current_path_string(s)
	switch s.mode {
	case .Texture:
	case .Atlas:
		active_dirty = s.atlas_dirty
		active_path = atlas_path_string(s)
	case .Shader:
		active_dirty = s.shader_dirty
		active_path = shader_path_string(s)
	}
	if active_dirty {
		dirty_text := "Unsaved changes"
		right_x -= ui.text_width(dirty_text)
		ui.text_at(c, view, right_x, y, dirty_text, ui.COLORS.text)
		right_x -= 12
	}
	if len(active_path) > 0 {
		name := base_name(active_path)
		display := ui.path_end(name, 180)
		right_x -= ui.text_width(display)
		ui.text_at(c, view, right_x, y, display, ui.COLORS.dim)
		right_x -= 12
	}

	text := status_string(s)
	if text == "" {
		switch s.mode {
		case .Texture: text = DEFAULT_HINT
		case .Atlas:   text = DEFAULT_ATLAS_HINT
		case .Shader:  text = DEFAULT_SHADER_HINT
		}
	}
	status_clip := ui.Rect{STATUS_X + 6, STATUS_Y + 4, max(right_x - (STATUS_X + 12), 40), STATUS_H - 8}
	ui.text_at(c, status_clip, STATUS_X + 6, y, text, ui.COLORS.text)
}

// ---------------------------------------------------------------------------
// Modal dialogs.

Modal_Ui_Result :: struct {
	export_clicked:    bool,
	cancel_clicked:    bool,
	choose_clicked:    bool,
	replace_clicked:   bool,
	save_clicked:      bool,
	dont_save_clicked: bool,
	create_clicked:    bool,
	escape_pressed:    bool,
}

dim_framebuffer :: proc(fb: []u32, w, h: int) {
	limit := min(len(fb), w * h)
	for i in 0 ..< limit {
		px := fb[i]
		fb[i] = (px >> 1) & 0x007F7F7F
	}
}

draw_modal :: proc(s: ^State, input: ^Input, fb: []u32, w, h: int, now: f32) {
	if s.modal == .None do return
	mc := &s.modal_ctx
	mc.framebuffer = fb
	mc.w = w
	mc.h = h
	mc.time = now
	mc.pointer = pointer_from_input(input)
	mc.text_input = text_input_from(input)
	defer mc.text_input = {}
	mc.modal = false
	mc.modal_all = false
	mc.over_text = false

	dim_framebuffer(fb, w, h)

	res: Modal_Ui_Result
	switch s.modal {
	case .Export:
		res = draw_export_modal(s, mc, input)
		ui.overlays(mc)
		handle_export_result(s, res)
	case .Export_Atlas:
		res = draw_atlas_export_modal(s, mc, input)
		ui.overlays(mc)
		handle_atlas_export_result(s, res)
	case .Confirm_Replace_Document, .Confirm_Replace_Palette, .Confirm_Replace_Export, .Confirm_Replace_Atlas, .Confirm_Replace_Atlas_Export, .Confirm_Replace_Shader:
		res = draw_confirm_modal(s, mc, input)
		ui.overlays(mc)
		handle_confirm_result(s, res)
	case .Confirm_Unsaved:
		res = draw_unsaved_modal(mc, input)
		ui.overlays(mc)
		handle_unsaved_result(s, res)
	case .New_Texture:
		res = draw_new_modal(s, mc, input)
		ui.overlays(mc)
		handle_new_result(s, res)
	case .None:
	}
	if s.modal == .None {
		reset_ctx_interaction(mc)
	}
}

draw_export_modal :: proc(s: ^State, c: ^ui.Context, input: ^Input) -> Modal_Ui_Result {
	res: Modal_Ui_Result
	focus_before := c.focus_id != 0
	ui.panel(c, MODAL_X, MODAL_Y, MODAL_W, MODAL_H, "Export PNG and TGA")
	x0 := MODAL_X + 14
	ui.label(c, x0, 180, "Sizes", true)
	for i in 0 ..< len(EXPORT_SIZE_VALUES) {
		tx := x0 + i * 73
		on := s.export_sizes_on[i]
		new_on := ui.toggle(c, ID_EXP_SIZE_BASE + i, tx, 194, 67, 22, EXPORT_SIZE_LABELS[i], on)
		if new_on != on do s.export_sizes_on[i] = new_on
	}
	ui.label(c, x0, 237, "Base name", false)
	_ = ui.text_field(c, ID_EXP_BASE, EXPORT_BASE_X, EXPORT_BASE_Y, EXPORT_BASE_W, EXPORT_ROW_H, s.export_base_buf[:], &s.export_base_len)
	ui.label(c, x0, 267, "Folder", false)
	_ = ui.text_field(c, ID_EXP_FOLDER, EXPORT_FOLDER_X, EXPORT_FOLDER_Y, EXPORT_FOLDER_W, EXPORT_ROW_H, s.export_folder_buf[:], &s.export_folder_len)
	if ui.button(c, ID_EXP_CHOOSE_FOLDER, EXPORT_CHOOSE_X, EXPORT_FOLDER_Y, EXPORT_CHOOSE_W, EXPORT_ROW_H, "Choose folder...") {
		res.choose_clicked = true
	}
	ui.label(c, x0, 292, "The ticked size is the longer side. Writes PNG and TGA files.", false)
	if ui.button(c, ID_EXP_EXPORT, 448, 326, 120, 24, "Export") do res.export_clicked = true
	if ui.button(c, ID_EXP_CANCEL, 576, 326, 120, 24, "Cancel") do res.cancel_clicked = true
	res.escape_pressed = (input.escape || input.leave) && !focus_before
	return res
}

draw_confirm_modal :: proc(s: ^State, c: ^ui.Context, input: ^Input) -> Modal_Ui_Result {
	res: Modal_Ui_Result
	focus_before := c.focus_id != 0
	ui.panel(c, CONFIRM_X, CONFIRM_Y, CONFIRM_W, CONFIRM_H, "Confirm")
	msg := "That file already exists. Replace it?"
	if s.modal == .Confirm_Replace_Export || s.modal == .Confirm_Replace_Atlas_Export {
		msg = "Some files already exist. Replace them?"
	}
	tw := ui.text_width(msg)
	mx := CONFIRM_X + max((CONFIRM_W - tw) / 2, 8)
	ui.label(c, mx, CONFIRM_Y + 54, msg, false)
	if ui.button(c, ID_CONFIRM_REPLACE, CONFIRM_REPLACE_RECT.x, CONFIRM_REPLACE_RECT.y, CONFIRM_REPLACE_RECT.w, CONFIRM_REPLACE_RECT.h, "Replace") do res.replace_clicked = true
	if ui.button(c, ID_CONFIRM_CANCEL, CONFIRM_CANCEL_RECT.x, CONFIRM_CANCEL_RECT.y, CONFIRM_CANCEL_RECT.w, CONFIRM_CANCEL_RECT.h, "Cancel") do res.cancel_clicked = true
	res.escape_pressed = (input.escape || input.leave) && !focus_before
	return res
}

handle_export_result :: proc(s: ^State, res: Modal_Ui_Result) {
	if res.escape_pressed || res.cancel_clicked {
		cancel_modal(s)
		return
	}
	if res.choose_clicked {
		request_dialog(s, .Export_Folder, "")
		return
	}
	if res.export_clicked {
		try_export(s)
	}
}

handle_confirm_result :: proc(s: ^State, res: Modal_Ui_Result) {
	if res.escape_pressed || res.cancel_clicked {
		cancel_modal(s)
		return
	}
	if res.replace_clicked {
		confirm_replace(s)
	}
}

draw_unsaved_modal :: proc(c: ^ui.Context, input: ^Input) -> Modal_Ui_Result {
	res: Modal_Ui_Result
	focus_before := c.focus_id != 0
	ui.panel(c, UNSAVED_MODAL_X, UNSAVED_MODAL_Y, UNSAVED_MODAL_W, UNSAVED_MODAL_H, "Unsaved changes")
	msg := "You have unsaved changes."
	tw := ui.text_width(msg)
	mx := UNSAVED_MODAL_X + max((UNSAVED_MODAL_W - tw) / 2, 8)
	ui.label(c, mx, UNSAVED_MODAL_Y + 58, msg, false)
	if ui.button(c, ID_UNSAVED_SAVE, UNSAVED_SAVE_RECT.x, UNSAVED_SAVE_RECT.y, UNSAVED_SAVE_RECT.w, UNSAVED_SAVE_RECT.h, "Save") {
		res.save_clicked = true
	}
	if ui.button(c, ID_UNSAVED_DONT_SAVE, UNSAVED_DONT_SAVE_RECT.x, UNSAVED_DONT_SAVE_RECT.y, UNSAVED_DONT_SAVE_RECT.w, UNSAVED_DONT_SAVE_RECT.h, "Don't save") {
		res.dont_save_clicked = true
	}
	if ui.button(c, ID_UNSAVED_CANCEL, UNSAVED_CANCEL_RECT.x, UNSAVED_CANCEL_RECT.y, UNSAVED_CANCEL_RECT.w, UNSAVED_CANCEL_RECT.h, "Cancel") {
		res.cancel_clicked = true
	}
	res.escape_pressed = (input.escape || input.leave) && !focus_before
	return res
}

draw_new_modal :: proc(s: ^State, c: ^ui.Context, input: ^Input) -> Modal_Ui_Result {
	res: Modal_Ui_Result
	focus_before := c.focus_id != 0
	ui.panel(c, NEW_MODAL_X, NEW_MODAL_Y, NEW_MODAL_W, NEW_MODAL_H, "New texture")
	x0 := NEW_MODAL_X + 14
	ui.label(c, x0, NEW_WIDTH_LABEL_Y, "Width", false)
	for i in 0 ..< len(NEW_SIZES) {
		size := NEW_SIZES[i]
		r := NEW_WIDTH_RECTS[i]
		on := s.new_width_choice == size
		new_on := ui.toggle(c, ID_NEW_WIDTH_BASE + i, r.x, r.y, r.w, r.h, NEW_SIZE_LABELS[i], on)
		if new_on != on {
			if new_on do s.new_width_choice = size
		}
	}
	ui.label(c, x0, NEW_HEIGHT_LABEL_Y, "Height", false)
	for i in 0 ..< len(NEW_SIZES) {
		size := NEW_SIZES[i]
		r := NEW_HEIGHT_RECTS[i]
		on := s.new_height_choice == size
		new_on := ui.toggle(c, ID_NEW_HEIGHT_BASE + i, r.x, r.y, r.w, r.h, NEW_SIZE_LABELS[i], on)
		if new_on != on {
			if new_on do s.new_height_choice = size
		}
	}
	if ui.button(c, ID_NEW_CREATE, NEW_MODAL_CREATE_RECT.x, NEW_MODAL_CREATE_RECT.y, NEW_MODAL_CREATE_RECT.w, NEW_MODAL_CREATE_RECT.h, "Create") {
		res.create_clicked = true
	}
	if ui.button(c, ID_NEW_CANCEL, NEW_MODAL_CANCEL_RECT.x, NEW_MODAL_CANCEL_RECT.y, NEW_MODAL_CANCEL_RECT.w, NEW_MODAL_CANCEL_RECT.h, "Cancel") {
		res.cancel_clicked = true
	}
	res.escape_pressed = (input.escape || input.leave) && !focus_before
	return res
}

handle_unsaved_result :: proc(s: ^State, res: Modal_Ui_Result) {
	if res.escape_pressed || res.cancel_clicked {
		cancel_modal(s)
		return
	}
	if res.save_clicked {
		// Keep the pending action alive through the save dialog and overwrite confirmation.
		mode := s.unsaved_mode
		close_modal(s)
		switch mode {
		case .Texture: save_document(s, false)
		case .Atlas:   save_atlas(s, false)
		case .Shader:  shader_save(s, false)
		}
		return
	}
	if res.dont_save_clicked {
		action := s.pending_action
		mode := s.unsaved_mode
		picture := take_pending_picture(s)
		if action == .Quit {
			close_modal(s)
			if mode == .Atlas {
				s.quit_skip_atlas = true
			} else if mode == .Shader {
				s.quit_skip_shader = true
			} else {
				s.quit_skip_texture = true
			}
			continue_quit_after_resolution(s)
			return
		}
		clear_pending_action(s)
		close_modal(s)
		switch action {
		case .None:
		case .Quit:
		case .Open:
			request_dialog(s, .Open_Document, "")
		case .Open_Atlas:
			request_dialog(s, .Open_Atlas, "")
		case .Open_Shader:
			request_dialog(s, .Open_Shader, "")
		case .New:
			open_new_modal(s)
		case .Open_Picture:
			show_picture(s, picture)
		}
	}
}

handle_new_result :: proc(s: ^State, res: Modal_Ui_Result) {
	if res.escape_pressed || res.cancel_clicked {
		cancel_modal(s)
		return
	}
	if res.create_clicked {
		create_new_document(s, s.new_width_choice, s.new_height_choice)
	}
}

// ---------------------------------------------------------------------------
// Atlas mode: pictures, packed canvas, info, and export modal.

atlas_canvas_geometry :: proc(s: ^State) -> (ox, oy, disp_w, disp_h: int) {
	if !s.atlas_pack_ok || s.atlas_pack.width <= 0 || s.atlas_pack.height <= 0 do return 0, 0, 0, 0
	fx := ATLAS_CANVAS_RECT.x + ATLAS_FIT_MARGIN
	fy := ATLAS_CANVAS_RECT.y + ATLAS_FIT_MARGIN
	fw := max(ATLAS_CANVAS_RECT.w - 2 * ATLAS_FIT_MARGIN, 1)
	fh := max(ATLAS_CANVAS_RECT.h - 2 * ATLAS_FIT_MARGIN, 1)
	pw, ph := s.atlas_pack.width, s.atlas_pack.height
	scale := f32(fw) / f32(pw)
	sy := f32(fh) / f32(ph)
	if sy < scale do scale = sy
	if scale >= 1 {
		si := int(math.floor(scale))
		if si >= 1 do scale = f32(si)
	}
	disp_w = max(int(math.floor(f32(pw) * scale)), 1)
	disp_h = max(int(math.floor(f32(ph) * scale)), 1)
	if disp_w > fw do disp_w = fw
	if disp_h > fh do disp_h = fh
	ox = fx + (fw - disp_w) / 2
	oy = fy + (fh - disp_h) / 2
	return
}

atlas_placement_screen_rect :: proc(pl: texsuite.Atlas_Placement, ox, oy, disp_w, disp_h, pack_w, pack_h: int) -> ui.Rect {
	if pack_w <= 0 || pack_h <= 0 || disp_w <= 0 || disp_h <= 0 do return {}
	x0 := ox + (pl.x * disp_w) / pack_w
	y0 := oy + (pl.y * disp_h) / pack_h
	x1 := ox + ((pl.x + pl.w) * disp_w) / pack_w
	y1 := oy + ((pl.y + pl.h) * disp_h) / pack_h
	if x1 <= x0 do x1 = x0 + 1
	if y1 <= y0 do y1 = y0 + 1
	if x0 < ox do x0 = ox
	if y0 < oy do y0 = oy
	if x1 > ox + disp_w do x1 = ox + disp_w
	if y1 > oy + disp_h do y1 = oy + disp_h
	return ui.Rect{x0, y0, max(x1 - x0, 0), max(y1 - y0, 0)}
}

draw_canvas_message :: proc(c: ^ui.Context, area: ui.Rect, msg: string, color: u32) {
	if msg == "" || area.w <= 8 || area.h <= 8 do return
	lines := ui.tooltip_lines(msg, area.w - 8)
	line_h := ui.GLYPH_H + 2
	total := len(lines) * line_h
	y0 := area.y + max((area.h - total) / 2, 4)
	for line, i in lines {
		tw := ui.text_width(line)
		x := area.x + max((area.w - tw) / 2, 4)
		ui.text_at(c, area, x, y0 + i * line_h, line, color)
	}
}

draw_wrapped_info :: proc(c: ^ui.Context, x, y, w: int, text: string, dim: bool, max_y: int) -> int {
	if text == "" do return y
	lines := ui.tooltip_lines(text, max(w, 8))
	cy := y
	color := ui.COLORS.dim if dim else ui.COLORS.text
	for line in lines {
		if cy + ui.GLYPH_H > max_y do break
		ui.text_at(c, ui.viewport(c), x, cy, line, color)
		cy += ui.GLYPH_H + 2
	}
	return cy + 2
}

draw_atlas_left_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, LEFT_X, LEFT_Y, LEFT_W, LEFT_H, "Pictures")
	blocked := s.modal != .None
	view := ui.viewport(c)

	list := ATLAS_PICTURES_LIST_RECT
	ui.draw_bevel(c, view, list, ui.COLORS.field, false)
	inner := ui.Rect{list.x + 2, list.y + 2, list.w - 4, list.h - 4}
	clip := inner
	n := len(s.atlas.pictures)
	row_h := ATLAS_ROW_H
	content_h := n * row_h
	max_scroll := max(0, content_h - inner.h)
	s.atlas_scroll = clamp(s.atlas_scroll, 0, max_scroll)
	if !blocked && ui.inside(list, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.atlas_scroll = clamp(s.atlas_scroll - c.pointer.wheel * row_h, 0, max_scroll)
	}
	if n == 0 {
		ui.label(c, inner.x + 4, inner.y + (inner.h - ui.GLYPH_H) / 2, "No pictures.", true, &clip)
	} else {
		for i in 0 ..< n {
			pic := s.atlas.pictures[i]
			ry := inner.y + i * row_h - s.atlas_scroll
			if ry + row_h <= inner.y || ry >= inner.y + inner.h do continue
			row := ui.Rect{inner.x, ry, inner.w, row_h}
			if i == s.selected_picture {
				ui.fill_at(c, clip, row.x, row.y, row.w, row.h, ui.COLORS.accent)
			} else if !blocked && ui.inside(row, c.pointer.x, c.pointer.y) {
				ui.fill_at(c, clip, row.x, row.y, row.w, row.h, ui.COLORS.hover)
			}
			if !blocked && !ui.pointer_held(c) && c.pointer.pressed && ui.inside(row, c.pointer.x, c.pointer.y) {
				s.selected_picture = i
			}
			row_text := fmt.tprintf("%s  %d x %d", pic.name, pic.width, pic.height)
			ui.text_at(c, clip, row.x + 4, ry + (row_h - ui.GLYPH_H) / 2, row_text, ui.COLORS.text)
		}
	}

	add_r := ATLAS_LEFT_ADD_RECT
	rem_r := ATLAS_LEFT_REMOVE_RECT
	if ui.button(c, ID_ATLAS_LEFT_ADD, add_r.x, add_r.y, add_r.w, add_r.h, "Add pictures...") {
		request_dialog(s, .Add_Pictures, "")
	}
	can_remove := s.selected_picture >= 0 && s.selected_picture < len(s.atlas.pictures)
	if ui.button(c, ID_ATLAS_REMOVE, rem_r.x, rem_r.y, rem_r.w, rem_r.h, "Remove", nil, can_remove) {
		remove_selected_picture(s)
	}

	ui.label(c, LEFT_INNER_X, 222, "Atlas size", false)
	size_r := ATLAS_SIZE_DROPDOWN_RECT
	cur_idx := atlas_size_index(s)
	new_idx := ui.dropdown(c, ID_ATLAS_SIZE, size_r.x, size_r.y, size_r.w, size_r.h, ATLAS_SIZE_NAMES[:], cur_idx)
	if new_idx != cur_idx && new_idx >= 0 && new_idx < len(ATLAS_SIZE_NAMES) {
		set_atlas_size_index(s, new_idx)
	}

	pad_r := ATLAS_PADDING_RECT
	old_pad := f32(s.atlas.padding)
	out_pad := ui.drag_number(c, ID_ATLAS_PADDING, pad_r.x, pad_r.y, pad_r.w, pad_r.h, "Padding", old_pad, 0, texsuite.ATLAS_MAX_PADDING, 0.1, nil, 1)
	if out_pad != old_pad {
		new_pad := clamp(int(math.round(out_pad)), 0, texsuite.ATLAS_MAX_PADDING)
		if new_pad != s.atlas.padding do set_atlas_padding(s, new_pad)
	}
}

draw_atlas_center_panel :: proc(s: ^State, c: ^ui.Context, input: ^Input) {
	ui.panel(c, CENTER_X, CENTER_Y, CENTER_W, CENTER_H, "Atlas")
	view := ui.viewport(c)
	canvas := ATLAS_CANVAS_RECT
	ui.draw_bevel(c, view, canvas, ui.COLORS.bevel_dark, false)
	ensure_atlas_cache(s)

	blocked := s.modal != .None
	mx := int(math.floor(input.mouse_x))
	my := int(math.floor(input.mouse_y))
	if !blocked && !ui.menu_held(c) && input.pressed && ui.inside(canvas, mx, my) {
		hit := false
		if s.atlas_pack_ok {
			ox, oy, dw, dh := atlas_canvas_geometry(s)
			if dw > 0 && dh > 0 {
				for pl in s.atlas_pack.placements {
					r := atlas_placement_screen_rect(pl, ox, oy, dw, dh, s.atlas_pack.width, s.atlas_pack.height)
					if ui.inside(r, mx, my) {
						s.selected_picture = pl.index
						hit = true
						break
					}
				}
			}
		}
		if !hit do s.selected_picture = -1
	}

	if len(s.atlas.pictures) == 0 || !s.atlas_pack_ok {
		msg := atlas_fit_message_string(s)
		if msg == "" {
			if len(s.atlas.pictures) == 0 {
				msg = "Add pictures to make an atlas."
			} else {
				msg = "Could not pack the atlas."
			}
		}
		fit := ui.Rect{
			canvas.x + ATLAS_FIT_MARGIN,
			canvas.y + ATLAS_FIT_MARGIN,
			max(canvas.w - 2 * ATLAS_FIT_MARGIN, 1),
			max(canvas.h - 2 * ATLAS_FIT_MARGIN, 1),
		}
		draw_canvas_message(c, fit, msg, 0x00FFFFFF)
	} else {
		ox, oy, dw, dh := atlas_canvas_geometry(s)
		pw, ph := s.atlas_pack.width, s.atlas_pack.height
		fb := c.framebuffer
		if dw > 0 && dh > 0 && pw > 0 && ph > 0 && len(s.atlas_pixels) >= pw * ph * 4 && len(fb) >= c.w * c.h {
			for py in 0 ..< dh {
				screen_y := oy + py
				if screen_y < canvas.y || screen_y >= canvas.y + canvas.h do continue
				sy := clamp((py * ph) / dh, 0, ph - 1)
				for px in 0 ..< dw {
					screen_x := ox + px
					if screen_x < canvas.x || screen_x >= canvas.x + canvas.w do continue
					sx := clamp((px * pw) / dw, 0, pw - 1)
					si := (sy * pw + sx) * 4
					fb[screen_y * c.w + screen_x] = u32(s.atlas_pixels[si]) << 16 | u32(s.atlas_pixels[si + 1]) << 8 | u32(s.atlas_pixels[si + 2])
				}
			}
			for pl in s.atlas_pack.placements {
				if pl.index < 0 || pl.index >= len(s.atlas.pictures) do continue
				r := atlas_placement_screen_rect(pl, ox, oy, dw, dh, pw, ph)
				if r.w <= 0 || r.h <= 0 do continue
				if pl.index == s.selected_picture {
					ui.draw_border(c, canvas, r, ui.COLORS.accent)
					if r.w >= 3 && r.h >= 3 do ui.draw_border(c, canvas, ui.Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}, 0x00FFFFFF)
				} else {
					ui.draw_border(c, canvas, r, 0x00101018)
					if r.w >= 3 && r.h >= 3 do ui.draw_border(c, canvas, ui.Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}, 0x00FFFFFF)
				}
				lbl_clip := ui.intersect(canvas, r)
				if lbl_clip.w >= 6 && lbl_clip.h >= ui.GLYPH_H + 4 {
					pic := s.atlas.pictures[pl.index]
					if pic.name != "" {
						max_box_w := max(lbl_clip.w - 4, 0)
						tw := ui.text_width(pic.name) + 4
						box_w := min(tw, max_box_w)
						if box_w > 0 {
							bx := lbl_clip.x + 2
							by := lbl_clip.y + 2
							ui.fill_at(c, lbl_clip, bx, by, box_w, ui.GLYPH_H + 4, 0x00101018)
							ui.text_at(c, lbl_clip, bx + 2, by + 2, pic.name, 0x00FFFFFF)
						}
					}
				}
			}
		}
	}
	ui.draw_border(c, view, canvas, ui.COLORS.border)
}

draw_atlas_right_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, RIGHT_X, RIGHT_Y, RIGHT_W, RIGHT_H, "Atlas info")
	ensure_atlas_cache(s)
	x := RIGHT_X + 8
	w := RIGHT_W - 16
	y := RIGHT_Y + 24
	max_y := RIGHT_Y + RIGHT_H - 8

	y = draw_wrapped_info(c, x, y, w, fmt.tprintf("Pictures: %d", len(s.atlas.pictures)), false, max_y)
	if len(s.atlas.pictures) == 0 {
		y = draw_wrapped_info(c, x, y, w, "Add pictures to make an atlas.", false, max_y)
	} else if !s.atlas_pack_ok {
		msg := atlas_fit_message_string(s)
		if msg == "" do msg = "Could not pack the atlas."
		y = draw_wrapped_info(c, x, y, w, msg, false, max_y)
	} else {
		y = draw_wrapped_info(c, x, y, w, fmt.tprintf("Packed into %d x %d", s.atlas_pack.width, s.atlas_pack.height), false, max_y)
	}
	size_text := "Atlas size: Auto"
	if s.atlas.size_mode == .Fixed do size_text = fmt.tprintf("Atlas size: %d", s.atlas.fixed_size)
	y = draw_wrapped_info(c, x, y, w, size_text, false, max_y)
	y = draw_wrapped_info(c, x, y, w, fmt.tprintf("Padding: %d", s.atlas.padding), false, max_y)
	y += 6
	y = draw_wrapped_info(c, x, y, w, "Selected picture", true, max_y)
	sel := s.selected_picture
	if sel >= 0 && sel < len(s.atlas.pictures) {
		pic := s.atlas.pictures[sel]
		y = draw_wrapped_info(c, x, y, w, pic.name, false, max_y)
		y = draw_wrapped_info(c, x, y, w, fmt.tprintf("Size: %d x %d", pic.width, pic.height), false, max_y)
		packed := false
		pos_x, pos_y := 0, 0
		if s.atlas_pack_ok {
			for pl in s.atlas_pack.placements {
				if pl.index == sel {
					pos_x, pos_y = pl.x, pl.y
					packed = true
					break
				}
			}
		}
		if packed {
			y = draw_wrapped_info(c, x, y, w, fmt.tprintf("Position: %d, %d", pos_x, pos_y), false, max_y)
		} else {
			y = draw_wrapped_info(c, x, y, w, "Not packed", false, max_y)
		}
		if y + ui.GLYPH_H <= max_y {
			display := ui.path_end(pic.path, w)
			ui.text_at(c, ui.viewport(c), x, y, display, ui.COLORS.dim)
		}
	} else {
		y = draw_wrapped_info(c, x, y, w, "No picture selected.", true, max_y)
	}
}

draw_atlas_export_modal :: proc(s: ^State, c: ^ui.Context, input: ^Input) -> Modal_Ui_Result {
	res: Modal_Ui_Result
	focus_before := c.focus_id != 0
	ui.panel(c, MODAL_X, MODAL_Y, MODAL_W, MODAL_H, "Export atlas")
	x0 := MODAL_X + 14
	ui.label(c, x0, 237, "Base name", false)
	br := ATLAS_EXPORT_MODAL_BASE_RECT
	_ = ui.text_field(c, ID_EXP_BASE, br.x, br.y, br.w, br.h, s.atlas_export_base_buf[:], &s.atlas_export_base_len)
	ui.label(c, x0, 267, "Folder", false)
	fr := ATLAS_EXPORT_MODAL_FOLDER_RECT
	_ = ui.text_field(c, ID_EXP_FOLDER, fr.x, fr.y, fr.w, fr.h, s.atlas_export_folder_buf[:], &s.atlas_export_folder_len)
	cr := ATLAS_EXPORT_MODAL_CHOOSE_RECT
	if ui.button(c, ID_EXP_CHOOSE_FOLDER, cr.x, cr.y, cr.w, cr.h, "Choose folder...") do res.choose_clicked = true
	ui.label(c, x0, 292, "Writes PNG, TGA and JSON files.", false)
	er := ATLAS_EXPORT_MODAL_EXPORT_RECT
	if ui.button(c, ID_EXP_EXPORT, er.x, er.y, er.w, er.h, "Export") do res.export_clicked = true
	can := ATLAS_EXPORT_MODAL_CANCEL_RECT
	if ui.button(c, ID_EXP_CANCEL, can.x, can.y, can.w, can.h, "Cancel") do res.cancel_clicked = true
	res.escape_pressed = (input.escape || input.leave) && !focus_before
	return res
}

handle_atlas_export_result :: proc(s: ^State, res: Modal_Ui_Result) {
	if res.escape_pressed || res.cancel_clicked {
		cancel_modal(s)
		return
	}
	if res.choose_clicked {
		request_dialog(s, .Atlas_Export_Folder, "")
		return
	}
	if res.export_clicked {
		try_export_atlas(s)
	}
}
