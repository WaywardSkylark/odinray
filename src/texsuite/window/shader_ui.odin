// SPDX-License-Identifier: GPL-2.0-or-later
// Shader-mode panels: shader list and fields, live preview, stages, and stage settings.
package suitewindow

import "core:fmt"
import "src:texsuite"
import "src:ui"

shader_wave_func_name :: proc(fn: texsuite.Shader_Wave_Func) -> string {
	i := int(fn)
	if i < 0 || i >= len(SHADER_WAVE_FUNC_NAMES) do return "sin"
	return SHADER_WAVE_FUNC_NAMES[i]
}

shader_stage_map_summary :: proc(stage: ^texsuite.Shader_Stage) -> string {
	item := texsuite.shader_stage_find_item(stage, .Map)
	if item == nil do return "no map"
	m := item.map_data
	switch m.kind {
	case .None:
		return "no map"
	case .Map:
		return fmt.tprintf("map %s", m.path)
	case .ClampMap:
		return fmt.tprintf("clampmap %s", m.path)
	case .Lightmap:
		return "map $lightmap"
	case .Whiteimage:
		return "map $whiteimage"
	case .AnimMap:
		if len(m.frames) > 0 do return fmt.tprintf("animMap %.3g %d frames", m.freq, len(m.frames))
		return fmt.tprintf("animMap %.3g", m.freq)
	}
	return "no map"
}

shader_stage_summary :: proc(stage: ^texsuite.Shader_Stage) -> string {
	map_s := shader_stage_map_summary(stage)
	blend := texsuite.shader_stage_get_blend(stage)
	blend_s := ""
	switch blend.kind {
	case .None:
	case .Add:
		blend_s = "blend add"
	case .Filter:
		blend_s = "blend filter"
	case .Blend:
		blend_s = "blend blend"
	case .GlPair:
		blend_s = fmt.tprintf("blend %s %s", blend.src, blend.dst)
	}
	if blend_s == "" do return map_s
	return fmt.tprintf("%s  %s", map_s, blend_s)
}

shader_tcmod_summary :: proc(m: texsuite.Shader_TcMod) -> string {
	switch m.kind {
	case .Scroll:
		return fmt.tprintf("scroll %.3g %.3g", m.s, m.t)
	case .Scale:
		return fmt.tprintf("scale %.3g %.3g", m.s, m.t)
	case .Rotate:
		return fmt.tprintf("rotate %.3g", m.angle)
	case .Stretch:
		return fmt.tprintf("stretch %s %.3g %.3g %.3g %.3g", shader_wave_func_name(m.func), m.base, m.amp, m.phase, m.freq)
	case .Turb:
		return fmt.tprintf("turb %.3g %.3g %.3g %.3g", m.base, m.amp, m.phase, m.freq)
	}
	return "tcMod"
}

shader_left_label :: proc(c: ^ui.Context, y: int, text: string) {
	ui.label(c, LEFT_INNER_X, y - 12, text, false)
}

shader_right_label :: proc(c: ^ui.Context, y: int, text: string) {
	ui.label(c, RIGHT_X + 8, y + (20 - ui.GLYPH_H) / 2, text, false)
}

shader_fit_rect :: proc(area: ui.Rect, pw, ph: int) -> ui.Rect {
	if pw <= 0 || ph <= 0 || area.w <= 0 || area.h <= 0 do return {}
	dw, dh: int
	if area.w * ph <= area.h * pw {
		dw = area.w
		dh = max(1, (area.w * ph) / pw)
	} else {
		dh = area.h
		dw = max(1, (area.h * pw) / ph)
	}
	if dw > area.w do dw = area.w
	if dh > area.h do dh = area.h
	return ui.Rect{area.x + (area.w - dw) / 2, area.y + (area.h - dh) / 2, dw, dh}
}

shader_draw_pixels :: proc(c: ^ui.Context, area: ui.Rect, pixels: []u8, pw, ph: int) {
	if pw <= 0 || ph <= 0 do return
	if len(pixels) < pw * ph * 4 do return
	dst := shader_fit_rect(area, pw, ph)
	if dst.w <= 0 || dst.h <= 0 do return
	fb := c.framebuffer
	if len(fb) < c.w * c.h do return
	for y in 0 ..< dst.h {
		sy := (y * ph) / dst.h
		if sy >= ph do sy = ph - 1
		py := dst.y + y
		if py < 0 || py >= c.h do continue
		for x in 0 ..< dst.w {
			sx := (x * pw) / dst.w
			if sx >= pw do sx = pw - 1
			px := dst.x + x
			if px < 0 || px >= c.w do continue
			si := (sy * pw + sx) * 4
			fb[py * c.w + px] = u32(pixels[si]) << 16 | u32(pixels[si + 1]) << 8 | u32(pixels[si + 2])
		}
	}
}

draw_shader_left_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, LEFT_X, LEFT_Y, LEFT_W, LEFT_H, "Shaders")
	blocked := s.modal != .None
	view := ui.viewport(c)

	list := SHADER_LIST_RECT
	ui.draw_bevel(c, view, list, ui.COLORS.field, false)
	inner := ui.Rect{list.x + 2, list.y + 2, list.w - 4, list.h - 4}
	clip := inner
	n := texsuite.shader_file_shader_count(&s.shader_file)
	row_h := SHADER_LIST_ROW_H
	content_h := n * row_h
	max_scroll := max(0, content_h - inner.h)
	s.shader_list_scroll = clamp(s.shader_list_scroll, 0, max_scroll)
	if !blocked && ui.inside(list, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.shader_list_scroll = clamp(s.shader_list_scroll - c.pointer.wheel * row_h, 0, max_scroll)
	}
	if n == 0 {
		ui.label(c, inner.x + 4, inner.y + (inner.h - ui.GLYPH_H) / 2, "No shaders.", true, &clip)
	} else {
		for i in 0 ..< n {
			ry := inner.y + i * row_h - s.shader_list_scroll
			if ry + row_h <= inner.y || ry >= inner.y + inner.h do continue
			row := ui.Rect{inner.x, ry, inner.w, row_h}
			if i == s.selected_shader {
				ui.fill_at(c, clip, row.x, row.y, row.w, row.h, ui.COLORS.accent)
			} else if !blocked && ui.inside(row, c.pointer.x, c.pointer.y) {
				ui.fill_at(c, clip, row.x, row.y, row.w, row.h, ui.COLORS.hover)
			}
			if !blocked && !ui.pointer_held(c) && c.pointer.pressed && ui.inside(row, c.pointer.x, c.pointer.y) {
				_ = shader_select_shader(s, i)
			}
			blk := texsuite.shader_file_shader_at(&s.shader_file, i)
			name := blk.name if blk != nil else ""
			ui.text_at(c, clip, row.x + 4, ry + (row_h - ui.GLYPH_H) / 2, name, ui.COLORS.text)
		}
	}

	if ui.button(c, ID_SHADER_ADD, SHADER_ADD_RECT.x, SHADER_ADD_RECT.y, SHADER_ADD_RECT.w, SHADER_ADD_RECT.h, "Add shader") {
		_ = shader_add_shader(s)
	}
	remove_enabled := s.selected_shader >= 0 && s.selected_shader < texsuite.shader_file_shader_count(&s.shader_file)
	if ui.button(c, ID_SHADER_REMOVE, SHADER_REMOVE_RECT.x, SHADER_REMOVE_RECT.y, SHADER_REMOVE_RECT.w, SHADER_REMOVE_RECT.h, "Remove shader", nil, remove_enabled) {
		_ = shader_remove_shader(s)
	}

	block := shader_current_block(s)
	if block == nil {
		ui.label(c, LEFT_INNER_X, SHADER_NAME_RECT.y + 4, "No shader selected.", true)
		return
	}

	ui.label(c, LEFT_INNER_X, SHADER_NAME_RECT.y - 12, "Name", false)
	committed := ui.text_field(c, ID_SHADER_NAME, SHADER_NAME_RECT.x, SHADER_NAME_RECT.y, SHADER_NAME_RECT.w, SHADER_NAME_RECT.h, s.shader_name_buf[:], &s.shader_name_len)
	shader_after_text_field(s, ID_SHADER_NAME, committed)

	block = shader_current_block(s)
	if block == nil do return
	shader_left_label(c, SHADER_CULL_RECT.y, "Cull")
	cull_names: [6]string
	cull_idx := 0
	cull_count := shader_build_cull_menu(block, cull_names[:], &cull_idx)
	new_cull_idx := ui.dropdown(c, ID_SHADER_CULL, SHADER_CULL_RECT.x, SHADER_CULL_RECT.y, SHADER_CULL_RECT.w, SHADER_CULL_RECT.h, cull_names[:cull_count], cull_idx)
	if new_cull_idx != cull_idx && new_cull_idx >= 0 && new_cull_idx < cull_count {
		_ = shader_set_cull(s, cull_names[new_cull_idx])
	}

	block = shader_current_block(s)
	if block == nil do return
	ui.label(c, LEFT_INNER_X, SHADER_EDITORIMAGE_RECT.y - 12, "Editor image", false)
	committed = ui.text_field(c, ID_SHADER_EDITORIMAGE, SHADER_EDITORIMAGE_RECT.x, SHADER_EDITORIMAGE_RECT.y, SHADER_EDITORIMAGE_RECT.w, SHADER_EDITORIMAGE_RECT.h, s.shader_editorimage_buf[:], &s.shader_editorimage_len)
	shader_after_text_field(s, ID_SHADER_EDITORIMAGE, committed)

	block = shader_current_block(s)
	if block == nil do return
	ui.label(c, LEFT_INNER_X, SHADER_PARM_LIST_RECT.y - 12, "Surfaceparms", false)
	parm_list := SHADER_PARM_LIST_RECT
	ui.draw_bevel(c, view, parm_list, ui.COLORS.field, false)
	parm_inner := ui.Rect{parm_list.x + 2, parm_list.y + 2, parm_list.w - 4, parm_list.h - 4}
	parm_clip := parm_inner
	parms := texsuite.shader_block_surfaceparm_count(block)
	parm_content := parms * SHADER_LIST_ROW_H
	parm_max_scroll := max(0, parm_content - parm_inner.h)
	s.shader_parm_scroll = clamp(s.shader_parm_scroll, 0, parm_max_scroll)
	if !blocked && ui.inside(parm_list, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.shader_parm_scroll = clamp(s.shader_parm_scroll - c.pointer.wheel * SHADER_LIST_ROW_H, 0, parm_max_scroll)
	}
	if parms == 0 {
		ui.label(c, parm_inner.x + 4, parm_inner.y + (parm_inner.h - ui.GLYPH_H) / 2, "No surfaceparms.", true, &parm_clip)
	} else {
		for i in 0 ..< parms {
			ry := parm_inner.y + i * SHADER_LIST_ROW_H - s.shader_parm_scroll
			if ry + SHADER_LIST_ROW_H <= parm_inner.y || ry >= parm_inner.y + parm_inner.h do continue
			row := ui.Rect{parm_inner.x, ry, parm_inner.w, SHADER_LIST_ROW_H}
			if i == s.selected_surfaceparm {
				ui.fill_at(c, parm_clip, row.x, row.y, row.w, row.h, ui.COLORS.accent)
			} else if !blocked && ui.inside(row, c.pointer.x, c.pointer.y) {
				ui.fill_at(c, parm_clip, row.x, row.y, row.w, row.h, ui.COLORS.hover)
			}
			if !blocked && !ui.pointer_held(c) && c.pointer.pressed && ui.inside(row, c.pointer.x, c.pointer.y) {
				_ = shader_select_surfaceparm(s, i)
			}
			parm_name := texsuite.shader_block_surfaceparm_at(block, i)
			ui.text_at(c, parm_clip, row.x + 4, ry + (SHADER_LIST_ROW_H - ui.GLYPH_H) / 2, parm_name, ui.COLORS.text)
		}
	}

	_ = ui.text_field(c, ID_SHADER_PARM_INPUT, SHADER_PARM_INPUT_RECT.x, SHADER_PARM_INPUT_RECT.y, SHADER_PARM_INPUT_RECT.w, SHADER_PARM_INPUT_RECT.h, s.shader_parm_input_buf[:], &s.shader_parm_input_len)
	if ui.button(c, ID_SHADER_PARM_ADD, SHADER_PARM_ADD_RECT.x, SHADER_PARM_ADD_RECT.y, SHADER_PARM_ADD_RECT.w, SHADER_PARM_ADD_RECT.h, "Add") {
		if shader_add_surfaceparm(s, buf_string(s.shader_parm_input_buf[:], s.shader_parm_input_len)) {
			s.shader_parm_input_len = 0
		}
	}
	block = shader_current_block(s)
	parm_count := 0
	if block != nil do parm_count = texsuite.shader_block_surfaceparm_count(block)
	parm_remove_enabled := s.selected_surfaceparm >= 0 && s.selected_surfaceparm < parm_count
	if ui.button(c, ID_SHADER_PARM_REMOVE, SHADER_PARM_REMOVE_RECT.x, SHADER_PARM_REMOVE_RECT.y, SHADER_PARM_REMOVE_RECT.w, SHADER_PARM_REMOVE_RECT.h, "Remove surfaceparm", nil, parm_remove_enabled) {
		_ = shader_remove_surfaceparm(s, s.selected_surfaceparm)
	}
}

draw_shader_center_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, SHADER_PREVIEW_RECT.x, SHADER_PREVIEW_RECT.y, SHADER_PREVIEW_RECT.w, SHADER_PREVIEW_RECT.h, "Shader preview")
	view := ui.viewport(c)
	blocked := s.modal != .None

	pause_label := "Play" if s.shader_preview_paused else "Pause"
	if ui.button(c, ID_SHADER_PAUSE, SHADER_PAUSE_RECT.x, SHADER_PAUSE_RECT.y, SHADER_PAUSE_RECT.w, SHADER_PAUSE_RECT.h, pause_label) {
		shader_toggle_pause(s)
	}

	block := shader_current_block(s)
	area := SHADER_PREVIEW_IMAGE_RECT
	ui.fill_at(c, view, area.x, area.y, area.w, area.h, ui.COLORS.bevel_dark)
	if block == nil {
		draw_canvas_message(c, area, "No shader selected.", 0x00FFFFFF)
	} else {
		if s.shader_preview_panel != s.shader_preview_pixels_panel {
			s.shader_preview_dirty = true
		}
		if s.shader_preview_dirty {
			pixels := texsuite.shader_preview_render(&s.shader_preview, block, s.shader_preview_time, s.shader_preview_panel)
			s.shader_preview_draws += 1
			if pixels != nil {
				if s.shader_preview_pixels != nil do delete(s.shader_preview_pixels)
				s.shader_preview_pixels = pixels
				s.shader_preview_pixels_panel = s.shader_preview_panel
				s.shader_preview_dirty = false
			}
		}
		if len(s.shader_preview_pixels) > 0 && s.shader_preview_pixels_panel > 0 {
			pw := s.shader_preview_pixels_panel * 2
			ph := s.shader_preview_pixels_panel
			shader_draw_pixels(c, area, s.shader_preview_pixels, pw, ph)
		}
		left_caption := "Flat square"
		right_caption := "Turning ball"
		lw := ui.text_width(left_caption)
		rw := ui.text_width(right_caption)
		left_half := area.x + area.w / 4
		right_half := area.x + (area.w * 3) / 4
		ui.text_at(c, view, left_half - lw / 2, area.y + area.h + 2, left_caption, ui.COLORS.text)
		ui.text_at(c, view, right_half - rw / 2, area.y + area.h + 2, right_caption, ui.COLORS.text)
	}
	ui.draw_border(c, view, area, ui.COLORS.border)

	state_text := "Paused" if s.shader_preview_paused else "Playing"
	ui.label(c, SHADER_PAUSE_RECT.x + SHADER_PAUSE_RECT.w + 8, SHADER_PAUSE_RECT.y + (SHADER_PAUSE_RECT.h - ui.GLYPH_H) / 2, state_text, true)
	if s.shader_missing_len > 0 {
		_ = draw_wrapped_info(c, area.x, 292, area.w, shader_missing_string(s), false, 332)
	}

	// Stages panel.
	ui.panel(c, SHADER_STAGES_PANEL_RECT.x, SHADER_STAGES_PANEL_RECT.y, SHADER_STAGES_PANEL_RECT.w, SHADER_STAGES_PANEL_RECT.h, "Stages")
	stage_list := SHADER_STAGES_LIST_RECT
	ui.draw_bevel(c, view, stage_list, ui.COLORS.field, false)
	stage_inner := ui.Rect{stage_list.x + 2, stage_list.y + 2, stage_list.w - 4, stage_list.h - 4}
	stage_clip := stage_inner
	block = shader_current_block(s)
	stages := 0
	if block != nil do stages = texsuite.shader_block_stage_count(block)
	stage_content := stages * SHADER_STAGE_ROW_H
	stage_max_scroll := max(0, stage_content - stage_inner.h)
	s.shader_stage_scroll = clamp(s.shader_stage_scroll, 0, stage_max_scroll)
	if !blocked && ui.inside(stage_list, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.shader_stage_scroll = clamp(s.shader_stage_scroll - c.pointer.wheel * SHADER_STAGE_ROW_H, 0, stage_max_scroll)
	}
	if stages == 0 {
		ui.label(c, stage_inner.x + 4, stage_inner.y + (stage_inner.h - ui.GLYPH_H) / 2, "No stages.", true, &stage_clip)
	} else {
		for i in 0 ..< stages {
			ry := stage_inner.y + i * SHADER_STAGE_ROW_H - s.shader_stage_scroll
			if ry + SHADER_STAGE_ROW_H <= stage_inner.y || ry >= stage_inner.y + stage_inner.h do continue
			row := ui.Rect{stage_inner.x, ry, stage_inner.w, SHADER_STAGE_ROW_H}
			if i == s.selected_stage {
				ui.fill_at(c, stage_clip, row.x, row.y, row.w, row.h, ui.COLORS.accent)
			} else if !blocked && ui.inside(row, c.pointer.x, c.pointer.y) {
				ui.fill_at(c, stage_clip, row.x, row.y, row.w, row.h, ui.COLORS.hover)
			}
			if !blocked && !ui.pointer_held(c) && c.pointer.pressed && ui.inside(row, c.pointer.x, c.pointer.y) {
				_ = shader_select_stage(s, i)
			}
			stage := texsuite.shader_block_stage_at(block, i)
			summary := shader_stage_summary(stage)
			row_text := fmt.tprintf("%d  %s", i + 1, summary)
			ui.text_at(c, stage_clip, row.x + 4, ry + (SHADER_STAGE_ROW_H - ui.GLYPH_H) / 2, row_text, ui.COLORS.text)
		}
	}

	block = shader_current_block(s)
	if ui.button(c, ID_SHADER_STAGE_ADD, SHADER_STAGE_ADD_RECT.x, SHADER_STAGE_ADD_RECT.y, SHADER_STAGE_ADD_RECT.w, SHADER_STAGE_ADD_RECT.h, "Add stage", nil, block != nil) {
		_ = shader_add_stage(s)
	}
	block = shader_current_block(s)
	stages = 0
	if block != nil do stages = texsuite.shader_block_stage_count(block)
	has_stage := block != nil && s.selected_stage >= 0 && s.selected_stage < stages
	up_enabled := has_stage && s.selected_stage > 0
	down_enabled := has_stage && s.selected_stage < stages - 1
	if ui.button(c, ID_SHADER_STAGE_REMOVE, SHADER_STAGE_REMOVE_RECT.x, SHADER_STAGE_REMOVE_RECT.y, SHADER_STAGE_REMOVE_RECT.w, SHADER_STAGE_REMOVE_RECT.h, "Remove stage", nil, has_stage) {
		_ = shader_remove_stage(s, s.selected_stage)
	}
	if ui.button(c, ID_SHADER_STAGE_UP, SHADER_STAGE_UP_RECT.x, SHADER_STAGE_UP_RECT.y, SHADER_STAGE_UP_RECT.w, SHADER_STAGE_UP_RECT.h, "Up", nil, up_enabled) {
		_ = shader_move_selected_stage(s, -1)
	}
	if ui.button(c, ID_SHADER_STAGE_DOWN, SHADER_STAGE_DOWN_RECT.x, SHADER_STAGE_DOWN_RECT.y, SHADER_STAGE_DOWN_RECT.w, SHADER_STAGE_DOWN_RECT.h, "Down", nil, down_enabled) {
		_ = shader_move_selected_stage(s, 1)
	}
}

shader_map_choice_index :: proc(stage: ^texsuite.Shader_Stage) -> int {
	item := texsuite.shader_stage_find_item(stage, .Map)
	if item == nil do return 0
	m := item.map_data
	switch m.kind {
	case .None:      return 0
	case .Map:       return 5 if m.path == "$open" else 0
	case .ClampMap:  return 1
	case .Lightmap:  return 2
	case .Whiteimage: return 3
	case .AnimMap:   return 4
	}
	return 0
}

draw_shader_right_panel :: proc(s: ^State, c: ^ui.Context) {
	ui.panel(c, RIGHT_X, RIGHT_Y, RIGHT_W, RIGHT_H, "Stage settings")
	view := ui.viewport(c)
	blocked := s.modal != .None
	stage := shader_current_stage(s)
	if stage == nil {
		ui.label(c, RIGHT_X + 8, RIGHT_Y + 30, "No stage selected.", true)
		return
	}

	// Map.
	map_choice := shader_map_choice_index(stage)
	shader_right_label(c, SHADER_MAP_KIND_RECT.y, "Map")
	new_map_choice := ui.dropdown(c, ID_SHADER_MAP_KIND, SHADER_MAP_KIND_RECT.x, SHADER_MAP_KIND_RECT.y, SHADER_MAP_KIND_RECT.w, SHADER_MAP_KIND_RECT.h, SHADER_MAP_KIND_NAMES[:], map_choice)
	if new_map_choice != map_choice && new_map_choice >= 0 && new_map_choice < len(SHADER_MAP_KIND_NAMES) {
		_ = shader_set_map_ui_kind(s, new_map_choice)
	}
	stage = shader_current_stage(s)
	if stage == nil do return
	item := texsuite.shader_stage_find_item(stage, .Map)
	if item == nil {
		shader_right_label(c, SHADER_MAP_PATH_RECT.y, "Path")
		committed := ui.text_field(c, ID_SHADER_MAP_PATH, SHADER_MAP_PATH_RECT.x, SHADER_MAP_PATH_RECT.y, SHADER_MAP_PATH_RECT.w, SHADER_MAP_PATH_RECT.h, s.shader_map_path_buf[:], &s.shader_map_path_len)
		shader_after_text_field(s, ID_SHADER_MAP_PATH, committed)
	} else {
		m := item.map_data
		switch m.kind {
		case .Map, .ClampMap:
			if m.kind == .Map && m.path == "$open" {
				shader_right_label(c, SHADER_MAP_PATH_RECT.y, "Map")
				ui.label(c, 762, SHADER_MAP_PATH_RECT.y + 6, "Open texture $open", false)
			} else {
				shader_right_label(c, SHADER_MAP_PATH_RECT.y, "Path")
				committed := ui.text_field(c, ID_SHADER_MAP_PATH, SHADER_MAP_PATH_RECT.x, SHADER_MAP_PATH_RECT.y, SHADER_MAP_PATH_RECT.w, SHADER_MAP_PATH_RECT.h, s.shader_map_path_buf[:], &s.shader_map_path_len)
				shader_after_text_field(s, ID_SHADER_MAP_PATH, committed)
			}
		case .Lightmap:
			shader_right_label(c, SHADER_MAP_PATH_RECT.y, "Map")
			ui.label(c, 762, SHADER_MAP_PATH_RECT.y + 6, "Map $lightmap", false)
		case .Whiteimage:
			shader_right_label(c, SHADER_MAP_PATH_RECT.y, "Map")
			ui.label(c, 762, SHADER_MAP_PATH_RECT.y + 6, "Map $whiteimage", false)
		case .AnimMap:
			shader_right_label(c, SHADER_MAP_FRAMES_RECT.y, "Frames")
			committed := ui.text_field(c, ID_SHADER_MAP_FRAMES, SHADER_MAP_FRAMES_RECT.x, SHADER_MAP_FRAMES_RECT.y, SHADER_MAP_FRAMES_RECT.w, SHADER_MAP_FRAMES_RECT.h, s.shader_frames_buf[:], &s.shader_frames_len)
			shader_after_text_field(s, ID_SHADER_MAP_FRAMES, committed)
			item2 := texsuite.shader_stage_find_item(stage, .Map)
			freq: f32 = 0
			if item2 != nil do freq = item2.map_data.freq
			new_freq := ui.drag_number(c, ID_SHADER_MAP_FREQ, SHADER_MAP_FREQ_RECT.x, SHADER_MAP_FREQ_RECT.y, SHADER_MAP_FREQ_RECT.w, SHADER_MAP_FREQ_RECT.h, "Freq", freq, SHADER_ANIM_FREQ_MIN, SHADER_ANIM_FREQ_MAX, 0.05, nil, 0)
			if new_freq != freq {
				_ = shader_set_map_freq(s, new_freq, .Drag)
			}
		case .None:
			shader_right_label(c, SHADER_MAP_PATH_RECT.y, "Map")
			ui.label(c, 762, SHADER_MAP_PATH_RECT.y + 6, "No map", true)
		}
	}

	// Blend.
	stage = shader_current_stage(s)
	if stage == nil do return
	blend := texsuite.shader_stage_get_blend(stage)
	blend_idx := 0
	switch blend.kind {
	case .None:   blend_idx = 0
	case .Add:    blend_idx = 1
	case .Filter: blend_idx = 2
	case .Blend:  blend_idx = 3
	case .GlPair: blend_idx = 4
	}
	shader_right_label(c, SHADER_BLEND_RECT.y, "Blend")
	new_blend_idx := ui.dropdown(c, ID_SHADER_BLEND, SHADER_BLEND_RECT.x, SHADER_BLEND_RECT.y, SHADER_BLEND_RECT.w, SHADER_BLEND_RECT.h, SHADER_BLEND_NAMES[:], blend_idx)
	if new_blend_idx != blend_idx && new_blend_idx >= 0 && new_blend_idx < len(SHADER_BLEND_NAMES) {
		kind := texsuite.Shader_Blend_Kind.None
		switch new_blend_idx {
		case 0: kind = .None
		case 1: kind = .Add
		case 2: kind = .Filter
		case 3: kind = .Blend
		case 4: kind = .GlPair
		}
		_ = shader_set_blend_kind(s, kind)
	}
	blend = texsuite.shader_stage_get_blend(stage)
	if blend.kind == .GlPair {
		shader_right_label(c, SHADER_BLEND_SRC_RECT.y, "Blend src")
		committed := ui.text_field(c, ID_SHADER_BLEND_SRC, SHADER_BLEND_SRC_RECT.x, SHADER_BLEND_SRC_RECT.y, SHADER_BLEND_SRC_RECT.w, SHADER_BLEND_SRC_RECT.h, s.shader_blend_src_buf[:], &s.shader_blend_src_len)
		shader_after_text_field(s, ID_SHADER_BLEND_SRC, committed)
		blend = texsuite.shader_stage_get_blend(stage)
		shader_right_label(c, SHADER_BLEND_DST_RECT.y, "Blend dst")
		committed = ui.text_field(c, ID_SHADER_BLEND_DST, SHADER_BLEND_DST_RECT.x, SHADER_BLEND_DST_RECT.y, SHADER_BLEND_DST_RECT.w, SHADER_BLEND_DST_RECT.h, s.shader_blend_dst_buf[:], &s.shader_blend_dst_len)
		shader_after_text_field(s, ID_SHADER_BLEND_DST, committed)
	}

	// rgbGen.
	rgb := texsuite.shader_stage_get_rgb_gen(stage)
	rgb_names: [12]string
	rgb_idx := 0
	rgb_count := shader_build_rgb_gen_menu(stage, rgb_names[:], &rgb_idx)
	shader_right_label(c, SHADER_RGBGEN_RECT.y, "rgbGen")
	new_rgb_idx := ui.dropdown(c, ID_SHADER_RGBGEN, SHADER_RGBGEN_RECT.x, SHADER_RGBGEN_RECT.y, SHADER_RGBGEN_RECT.w, SHADER_RGBGEN_RECT.h, rgb_names[:rgb_count], rgb_idx)
	if new_rgb_idx != rgb_idx && new_rgb_idx >= 0 && new_rgb_idx < len(SHADER_RGBGEN_KINDS) {
		_ = shader_set_rgb_gen_kind(s, SHADER_RGBGEN_KINDS[new_rgb_idx])
		rgb = texsuite.shader_stage_get_rgb_gen(stage)
	}
	if rgb.kind == .Const {
		shader_right_label(c, SHADER_RGB_RECT.y, "Constant")
		old_r := rgb.color[0]
		old_g := rgb.color[1]
		old_b := rgb.color[2]
		new_r := ui.drag_number(c, ID_SHADER_RGB_R, SHADER_RGB_RECT.x, SHADER_RGB_RECT.y, SHADER_RGB_RECT.w, SHADER_RGB_RECT.h, "R", old_r, 0, 1, 0.005, nil, 0)
		new_g := ui.drag_number(c, ID_SHADER_RGB_G, SHADER_RGB_G_RECT.x, SHADER_RGB_G_RECT.y, SHADER_RGB_G_RECT.w, SHADER_RGB_G_RECT.h, "G", old_g, 0, 1, 0.005, nil, 0)
		new_b := ui.drag_number(c, ID_SHADER_RGB_B, SHADER_RGB_B_RECT.x, SHADER_RGB_B_RECT.y, SHADER_RGB_B_RECT.w, SHADER_RGB_B_RECT.h, "B", old_b, 0, 1, 0.005, nil, 0)
		if new_r != old_r || new_g != old_g || new_b != old_b {
			_ = shader_set_rgb_const(s, new_r, new_g, new_b, .Drag)
		}
	}
	if rgb.kind == .Wave {
		shader_right_label(c, SHADER_RGB_WAVE_FUNC_RECT.y, "Wave")
		fn_idx := clamp(int(rgb.func), 0, len(SHADER_WAVE_FUNC_NAMES) - 1)
		new_fn_idx := ui.dropdown(c, ID_SHADER_RGB_WAVE_FUNC, SHADER_RGB_WAVE_FUNC_RECT.x, SHADER_RGB_WAVE_FUNC_RECT.y, SHADER_RGB_WAVE_FUNC_RECT.w, SHADER_RGB_WAVE_FUNC_RECT.h, SHADER_WAVE_FUNC_NAMES[:], fn_idx)
		if new_fn_idx != fn_idx && new_fn_idx >= 0 && new_fn_idx < len(SHADER_WAVE_FUNC_NAMES) {
			_ = shader_apply_rgb_wave_func(s, texsuite.Shader_Wave_Func(new_fn_idx), .Discrete)
			rgb = texsuite.shader_stage_get_rgb_gen(stage)
		}
		shader_right_label(c, SHADER_RGB_WAVE_BASE_RECT.y, "Params")
		old_base := rgb.base
		old_amp := rgb.amp
		new_base := ui.drag_number(c, ID_SHADER_RGB_WAVE_BASE, SHADER_RGB_WAVE_BASE_RECT.x, SHADER_RGB_WAVE_BASE_RECT.y, SHADER_RGB_WAVE_BASE_RECT.w, SHADER_RGB_WAVE_BASE_RECT.h, "Base", old_base, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
		new_amp := ui.drag_number(c, ID_SHADER_RGB_WAVE_AMP, SHADER_RGB_WAVE_AMP_RECT.x, SHADER_RGB_WAVE_AMP_RECT.y, SHADER_RGB_WAVE_AMP_RECT.w, SHADER_RGB_WAVE_AMP_RECT.h, "Amp", old_amp, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
		if new_base != old_base { _ = shader_apply_rgb_wave_param(s, 0, new_base, .Drag) }
		if new_amp != old_amp { _ = shader_apply_rgb_wave_param(s, 1, new_amp, .Drag) }
		shader_right_label(c, SHADER_RGB_WAVE_PHASE_RECT.y, "Params")
		old_phase := rgb.phase
		old_freq := rgb.freq
		new_phase := ui.drag_number(c, ID_SHADER_RGB_WAVE_PHASE, SHADER_RGB_WAVE_PHASE_RECT.x, SHADER_RGB_WAVE_PHASE_RECT.y, SHADER_RGB_WAVE_PHASE_RECT.w, SHADER_RGB_WAVE_PHASE_RECT.h, "Phase", old_phase, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
		new_freq := ui.drag_number(c, ID_SHADER_RGB_WAVE_FREQ, SHADER_RGB_WAVE_FREQ_RECT.x, SHADER_RGB_WAVE_FREQ_RECT.y, SHADER_RGB_WAVE_FREQ_RECT.w, SHADER_RGB_WAVE_FREQ_RECT.h, "Freq", old_freq, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.02, nil, 0)
		if new_phase != old_phase { _ = shader_apply_rgb_wave_param(s, 2, new_phase, .Drag) }
		if new_freq != old_freq { _ = shader_apply_rgb_wave_param(s, 3, new_freq, .Drag) }
	}

	// alphaGen.
	alpha := texsuite.shader_stage_get_alpha_gen(stage)
	alpha_names: [8]string
	alpha_idx := 0
	alpha_count := shader_build_alpha_gen_menu(stage, alpha_names[:], &alpha_idx)
	shader_right_label(c, SHADER_ALPHAGEN_RECT.y, "alphaGen")
	new_alpha_idx := ui.dropdown(c, ID_SHADER_ALPHAGEN, SHADER_ALPHAGEN_RECT.x, SHADER_ALPHAGEN_RECT.y, SHADER_ALPHAGEN_RECT.w, SHADER_ALPHAGEN_RECT.h, alpha_names[:alpha_count], alpha_idx)
	if new_alpha_idx != alpha_idx && new_alpha_idx >= 0 && new_alpha_idx < len(SHADER_ALPHAGEN_KINDS) {
		_ = shader_set_alpha_gen_kind(s, SHADER_ALPHAGEN_KINDS[new_alpha_idx])
		alpha = texsuite.shader_stage_get_alpha_gen(stage)
	}
	if alpha.kind == .Const {
		shader_right_label(c, SHADER_ALPHA_RECT.y, "Const")
		old_alpha := alpha.alpha
		new_alpha := ui.drag_number(c, ID_SHADER_ALPHA, SHADER_ALPHA_RECT.x, SHADER_ALPHA_RECT.y, SHADER_ALPHA_RECT.w, SHADER_ALPHA_RECT.h, "Alpha", old_alpha, 0, 1, 0.005, nil, 0)
		if new_alpha != old_alpha {
			_ = shader_set_alpha_const(s, new_alpha, .Drag)
		}
	}
	if alpha.kind == .Wave {
		shader_right_label(c, SHADER_ALPHA_WAVE_FUNC_RECT.y, "Wave")
		fn_idx := clamp(int(alpha.func), 0, len(SHADER_WAVE_FUNC_NAMES) - 1)
		new_fn_idx := ui.dropdown(c, ID_SHADER_ALPHA_WAVE_FUNC, SHADER_ALPHA_WAVE_FUNC_RECT.x, SHADER_ALPHA_WAVE_FUNC_RECT.y, SHADER_ALPHA_WAVE_FUNC_RECT.w, SHADER_ALPHA_WAVE_FUNC_RECT.h, SHADER_WAVE_FUNC_NAMES[:], fn_idx)
		if new_fn_idx != fn_idx && new_fn_idx >= 0 && new_fn_idx < len(SHADER_WAVE_FUNC_NAMES) {
			_ = shader_apply_alpha_wave_func(s, texsuite.Shader_Wave_Func(new_fn_idx), .Discrete)
			alpha = texsuite.shader_stage_get_alpha_gen(stage)
		}
		shader_right_label(c, SHADER_ALPHA_WAVE_BASE_RECT.y, "Params")
		old_base := alpha.base
		old_amp := alpha.amp
		new_base := ui.drag_number(c, ID_SHADER_ALPHA_WAVE_BASE, SHADER_ALPHA_WAVE_BASE_RECT.x, SHADER_ALPHA_WAVE_BASE_RECT.y, SHADER_ALPHA_WAVE_BASE_RECT.w, SHADER_ALPHA_WAVE_BASE_RECT.h, "Base", old_base, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
		new_amp := ui.drag_number(c, ID_SHADER_ALPHA_WAVE_AMP, SHADER_ALPHA_WAVE_AMP_RECT.x, SHADER_ALPHA_WAVE_AMP_RECT.y, SHADER_ALPHA_WAVE_AMP_RECT.w, SHADER_ALPHA_WAVE_AMP_RECT.h, "Amp", old_amp, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
		if new_base != old_base { _ = shader_apply_alpha_wave_param(s, 0, new_base, .Drag) }
		if new_amp != old_amp { _ = shader_apply_alpha_wave_param(s, 1, new_amp, .Drag) }
		shader_right_label(c, SHADER_ALPHA_WAVE_PHASE_RECT.y, "Params")
		old_phase := alpha.phase
		old_freq := alpha.freq
		new_phase := ui.drag_number(c, ID_SHADER_ALPHA_WAVE_PHASE, SHADER_ALPHA_WAVE_PHASE_RECT.x, SHADER_ALPHA_WAVE_PHASE_RECT.y, SHADER_ALPHA_WAVE_PHASE_RECT.w, SHADER_ALPHA_WAVE_PHASE_RECT.h, "Phase", old_phase, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
		new_freq := ui.drag_number(c, ID_SHADER_ALPHA_WAVE_FREQ, SHADER_ALPHA_WAVE_FREQ_RECT.x, SHADER_ALPHA_WAVE_FREQ_RECT.y, SHADER_ALPHA_WAVE_FREQ_RECT.w, SHADER_ALPHA_WAVE_FREQ_RECT.h, "Freq", old_freq, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.02, nil, 0)
		if new_phase != old_phase { _ = shader_apply_alpha_wave_param(s, 2, new_phase, .Drag) }
		if new_freq != old_freq { _ = shader_apply_alpha_wave_param(s, 3, new_freq, .Drag) }
	}

	// alphaFunc.
	af := texsuite.shader_stage_get_alpha_func(stage)
	af_names: [5]string
	af_count := len(SHADER_ALPHAFUNC_NAMES)
	for i in 0 ..< len(SHADER_ALPHAFUNC_NAMES) do af_names[i] = SHADER_ALPHAFUNC_NAMES[i]
	af_idx := 0
	if af.has && len(af.func) > 0 {
		found := false
		for i in 1 ..< len(SHADER_ALPHAFUNC_NAMES) {
			if texsuite.shader_eq_ci(af.func, SHADER_ALPHAFUNC_NAMES[i]) {
				af_idx = i
				found = true
				break
			}
		}
		if !found {
			af_names[4] = af.func
			af_count = 5
			af_idx = 4
		}
	}
	shader_right_label(c, SHADER_ALPHAFUNC_RECT.y, "alphaFunc")
	new_af_idx := ui.dropdown(c, ID_SHADER_ALPHAFUNC, SHADER_ALPHAFUNC_RECT.x, SHADER_ALPHAFUNC_RECT.y, SHADER_ALPHAFUNC_RECT.w, SHADER_ALPHAFUNC_RECT.h, af_names[:af_count], af_idx)
	if new_af_idx != af_idx && new_af_idx >= 0 && new_af_idx < af_count {
		value := "" if new_af_idx == 0 else af_names[new_af_idx]
		_ = shader_set_alpha_func(s, value)
	}

	// tcGen.
	tcg_names: [3]string
	tcg_idx := 0
	tcg_count := shader_build_tc_gen_menu(stage, tcg_names[:], &tcg_idx)
	shader_right_label(c, SHADER_TCGEN_RECT.y, "tcGen")
	new_tcg_idx := ui.dropdown(c, ID_SHADER_TCGEN, SHADER_TCGEN_RECT.x, SHADER_TCGEN_RECT.y, SHADER_TCGEN_RECT.w, SHADER_TCGEN_RECT.h, tcg_names[:tcg_count], tcg_idx)
	if new_tcg_idx != tcg_idx && new_tcg_idx >= 0 && new_tcg_idx < len(SHADER_TCGEN_NAMES) {
		kind := texsuite.Shader_TcGen_Kind.Environment if new_tcg_idx == 1 else texsuite.Shader_TcGen_Kind.Base
		_ = shader_set_tc_gen(s, kind)
	}

	// tcMods list.
	tcs := texsuite.shader_stage_tcmod_count(stage)
	shader_right_label(c, SHADER_TCMOD_LIST_RECT.y + 6, "tcMods")
	tc_list := SHADER_TCMOD_LIST_RECT
	ui.draw_bevel(c, view, tc_list, ui.COLORS.field, false)
	tc_inner := ui.Rect{tc_list.x + 2, tc_list.y + 2, tc_list.w - 4, tc_list.h - 4}
	tc_clip := tc_inner
	tc_content := tcs * SHADER_TCMOD_ROW_H
	tc_max_scroll := max(0, tc_content - tc_inner.h)
	s.shader_tcmod_scroll = clamp(s.shader_tcmod_scroll, 0, tc_max_scroll)
	if !blocked && ui.inside(tc_list, c.pointer.x, c.pointer.y) && !ui.menu_held(c) && c.pointer.wheel != 0 {
		s.shader_tcmod_scroll = clamp(s.shader_tcmod_scroll - c.pointer.wheel * SHADER_TCMOD_ROW_H, 0, tc_max_scroll)
	}
	if tcs == 0 {
		ui.label(c, tc_inner.x + 4, tc_inner.y + (tc_inner.h - ui.GLYPH_H) / 2, "No tcMods.", true, &tc_clip)
	} else {
		for i in 0 ..< tcs {
			ry := tc_inner.y + i * SHADER_TCMOD_ROW_H - s.shader_tcmod_scroll
			if ry + SHADER_TCMOD_ROW_H <= tc_inner.y || ry >= tc_inner.y + tc_inner.h do continue
			row := ui.Rect{tc_inner.x, ry, tc_inner.w, SHADER_TCMOD_ROW_H}
			if i == s.selected_tcmod {
				ui.fill_at(c, tc_clip, row.x, row.y, row.w, row.h, ui.COLORS.accent)
			} else if !blocked && ui.inside(row, c.pointer.x, c.pointer.y) {
				ui.fill_at(c, tc_clip, row.x, row.y, row.w, row.h, ui.COLORS.hover)
			}
			if !blocked && !ui.pointer_held(c) && c.pointer.pressed && ui.inside(row, c.pointer.x, c.pointer.y) {
				_ = shader_select_tcmod(s, i)
			}
			tc := texsuite.shader_stage_tcmod_at(stage, i)
			ui.text_at(c, tc_clip, row.x + 4, ry + (SHADER_TCMOD_ROW_H - ui.GLYPH_H) / 2, shader_tcmod_summary(tc), ui.COLORS.text)
		}
	}

	// tcMod type, add, remove.
	type_choice := clamp(s.shader_tcmod_type_choice, 0, len(SHADER_TCMOD_NAMES) - 1)
	shader_right_label(c, SHADER_TCMOD_TYPE_RECT.y, "tcMod")
	new_type_choice := ui.dropdown(c, ID_SHADER_TCMOD_TYPE, SHADER_TCMOD_TYPE_RECT.x, SHADER_TCMOD_TYPE_RECT.y, SHADER_TCMOD_TYPE_RECT.w, SHADER_TCMOD_TYPE_RECT.h, SHADER_TCMOD_NAMES[:], type_choice)
	if new_type_choice != type_choice && new_type_choice >= 0 && new_type_choice < len(SHADER_TCMOD_NAMES) {
		s.shader_tcmod_type_choice = new_type_choice
	}
	if ui.button(c, ID_SHADER_TCMOD_ADD, SHADER_TCMOD_ADD_RECT.x, SHADER_TCMOD_ADD_RECT.y, SHADER_TCMOD_ADD_RECT.w, SHADER_TCMOD_ADD_RECT.h, "Add") {
		add_choice := clamp(s.shader_tcmod_type_choice, 0, len(SHADER_TCMOD_NAMES) - 1)
		_ = shader_add_tcmod(s, texsuite.Shader_TcMod_Kind(add_choice))
	}
	tcs = texsuite.shader_stage_tcmod_count(stage)
	can_remove_tc := s.selected_tcmod >= 0 && s.selected_tcmod < tcs
	if ui.button(c, ID_SHADER_TCMOD_REMOVE, SHADER_TCMOD_REMOVE_RECT.x, SHADER_TCMOD_REMOVE_RECT.y, SHADER_TCMOD_REMOVE_RECT.w, SHADER_TCMOD_REMOVE_RECT.h, "Remove", nil, can_remove_tc) {
		_ = shader_remove_tcmod(s, s.selected_tcmod)
	}

	// Selected tcMod parameters.
	tcs = texsuite.shader_stage_tcmod_count(stage)
	if s.selected_tcmod >= 0 && s.selected_tcmod < tcs {
		m := texsuite.shader_stage_tcmod_at(stage, s.selected_tcmod)
		switch m.kind {
		case .Scroll, .Scale:
			label := "Scroll" if m.kind == .Scroll else "Scale"
			shader_right_label(c, SHADER_TCMOD_S_RECT.y, label)
			step: f32 = 0.005
			if m.kind == .Scale do step = 0.01
			old_s := m.s
			old_t := m.t
			new_s := ui.drag_number(c, ID_SHADER_TCMOD_S, SHADER_TCMOD_S_RECT.x, SHADER_TCMOD_S_RECT.y, SHADER_TCMOD_S_RECT.w, SHADER_TCMOD_S_RECT.h, "S", old_s, SHADER_VALUE_MIN, SHADER_VALUE_MAX, step, nil, 0)
			new_t := ui.drag_number(c, ID_SHADER_TCMOD_T, SHADER_TCMOD_T_RECT.x, SHADER_TCMOD_T_RECT.y, SHADER_TCMOD_T_RECT.w, SHADER_TCMOD_T_RECT.h, "T", old_t, SHADER_VALUE_MIN, SHADER_VALUE_MAX, step, nil, 0)
			if new_s != old_s { _ = shader_apply_tcmod_param(s, 0, new_s, .Drag) }
			if new_t != old_t { _ = shader_apply_tcmod_param(s, 1, new_t, .Drag) }
		case .Rotate:
			shader_right_label(c, SHADER_TCMOD_ANGLE_RECT.y, "Rotate")
			old_angle := m.angle
			new_angle := ui.drag_number(c, ID_SHADER_TCMOD_ANGLE, SHADER_TCMOD_ANGLE_RECT.x, SHADER_TCMOD_ANGLE_RECT.y, SHADER_TCMOD_ANGLE_RECT.w, SHADER_TCMOD_ANGLE_RECT.h, "Angle", old_angle, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.5, nil, 0)
			if new_angle != old_angle {
				_ = shader_apply_tcmod_param(s, 2, new_angle, .Drag)
			}
		case .Stretch:
			shader_right_label(c, SHADER_TCMOD_STRETCH_FUNC_RECT.y, "Stretch")
			fn_idx := clamp(int(m.func), 0, len(SHADER_WAVE_FUNC_NAMES) - 1)
			new_fn_idx := ui.dropdown(c, ID_SHADER_TCMOD_STRETCH_FUNC, SHADER_TCMOD_STRETCH_FUNC_RECT.x, SHADER_TCMOD_STRETCH_FUNC_RECT.y, SHADER_TCMOD_STRETCH_FUNC_RECT.w, SHADER_TCMOD_STRETCH_FUNC_RECT.h, SHADER_WAVE_FUNC_NAMES[:], fn_idx)
			if new_fn_idx != fn_idx && new_fn_idx >= 0 && new_fn_idx < len(SHADER_WAVE_FUNC_NAMES) {
				_ = shader_apply_tcmod_func(s, texsuite.Shader_Wave_Func(new_fn_idx), .Discrete)
			}
			old_base := m.base
			old_amp := m.amp
			new_base := ui.drag_number(c, ID_SHADER_TCMOD_BASE, SHADER_TCMOD_BASE_RECT.x, SHADER_TCMOD_BASE_RECT.y, SHADER_TCMOD_BASE_RECT.w, SHADER_TCMOD_BASE_RECT.h, "Base", old_base, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.01, nil, 0)
			new_amp := ui.drag_number(c, ID_SHADER_TCMOD_AMP, SHADER_TCMOD_AMP_RECT.x, SHADER_TCMOD_AMP_RECT.y, SHADER_TCMOD_AMP_RECT.w, SHADER_TCMOD_AMP_RECT.h, "Amp", old_amp, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
			if new_base != old_base { _ = shader_apply_tcmod_param(s, 3, new_base, .Drag) }
			if new_amp != old_amp { _ = shader_apply_tcmod_param(s, 4, new_amp, .Drag) }
			old_phase := m.phase
			old_freq := m.freq
			new_phase := ui.drag_number(c, ID_SHADER_TCMOD_PHASE, SHADER_TCMOD_PHASE_RECT.x, SHADER_TCMOD_PHASE_RECT.y, SHADER_TCMOD_PHASE_RECT.w, SHADER_TCMOD_PHASE_RECT.h, "Phase", old_phase, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.01, nil, 0)
			new_freq := ui.drag_number(c, ID_SHADER_TCMOD_FREQ, SHADER_TCMOD_FREQ_RECT.x, SHADER_TCMOD_FREQ_RECT.y, SHADER_TCMOD_FREQ_RECT.w, SHADER_TCMOD_FREQ_RECT.h, "Freq", old_freq, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.02, nil, 0)
			if new_phase != old_phase { _ = shader_apply_tcmod_param(s, 5, new_phase, .Drag) }
			if new_freq != old_freq { _ = shader_apply_tcmod_param(s, 6, new_freq, .Drag) }
		case .Turb:
			shader_right_label(c, SHADER_TCMOD_BASE_RECT.y, "Turb")
			old_base := m.base
			old_amp := m.amp
			new_base := ui.drag_number(c, ID_SHADER_TCMOD_BASE, SHADER_TCMOD_BASE_RECT.x, SHADER_TCMOD_BASE_RECT.y, SHADER_TCMOD_BASE_RECT.w, SHADER_TCMOD_BASE_RECT.h, "Base", old_base, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.01, nil, 0)
			new_amp := ui.drag_number(c, ID_SHADER_TCMOD_AMP, SHADER_TCMOD_AMP_RECT.x, SHADER_TCMOD_AMP_RECT.y, SHADER_TCMOD_AMP_RECT.w, SHADER_TCMOD_AMP_RECT.h, "Amp", old_amp, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.005, nil, 0)
			if new_base != old_base { _ = shader_apply_tcmod_param(s, 3, new_base, .Drag) }
			if new_amp != old_amp { _ = shader_apply_tcmod_param(s, 4, new_amp, .Drag) }
			old_phase := m.phase
			old_freq := m.freq
			new_phase := ui.drag_number(c, ID_SHADER_TCMOD_PHASE, SHADER_TCMOD_PHASE_RECT.x, SHADER_TCMOD_PHASE_RECT.y, SHADER_TCMOD_PHASE_RECT.w, SHADER_TCMOD_PHASE_RECT.h, "Phase", old_phase, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.01, nil, 0)
			new_freq := ui.drag_number(c, ID_SHADER_TCMOD_FREQ, SHADER_TCMOD_FREQ_RECT.x, SHADER_TCMOD_FREQ_RECT.y, SHADER_TCMOD_FREQ_RECT.w, SHADER_TCMOD_FREQ_RECT.h, "Freq", old_freq, SHADER_VALUE_MIN, SHADER_VALUE_MAX, 0.02, nil, 0)
			if new_phase != old_phase { _ = shader_apply_tcmod_param(s, 5, new_phase, .Drag) }
			if new_freq != old_freq { _ = shader_apply_tcmod_param(s, 6, new_freq, .Drag) }
		}
	} else {
		ui.label(c, RIGHT_X + 8, SHADER_TCMOD_S_RECT.y + 6, "No tcMod selected.", true)
	}
}
