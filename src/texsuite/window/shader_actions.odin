// SPDX-License-Identifier: GPL-2.0-or-later
// Shader document actions, undo/redo, preview synchronization, and file I/O.
package suitewindow

import "core:fmt"
import "core:os"
import "src:texsuite"
import "src:ui"

Shader_Change_Mode :: enum {
	Discrete,
	Drag,
	Text,
}

shader_trim_ws :: proc(text: string) -> string {
	a := 0
	b := len(text)
	for a < b {
		c := text[a]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f' {
			a += 1
		} else {
			break
		}
	}
	for b > a {
		c := text[b - 1]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f' {
			b -= 1
		} else {
			break
		}
	}
	return text[a:b]
}

shader_path_dir :: proc(path: string) -> string {
	i := len(path)
	for i > 0 {
		c := path[i - 1]
		if c == '/' || c == '\\' {
			if i == 1 do return path[:1]
			return path[:i - 1]
		}
		i -= 1
	}
	return ""
}

shader_current_block :: proc(s: ^State) -> ^texsuite.Shader_Block {
	if s == nil do return nil
	return texsuite.shader_file_shader_at(&s.shader_file, s.selected_shader)
}

shader_current_stage :: proc(s: ^State) -> ^texsuite.Shader_Stage {
	block := shader_current_block(s)
	if block == nil do return nil
	return texsuite.shader_block_stage_at(block, s.selected_stage)
}

shader_clamp_selection :: proc(s: ^State) {
	n := texsuite.shader_file_shader_count(&s.shader_file)
	if n <= 0 {
		s.selected_shader = -1
		s.selected_stage = -1
		s.selected_surfaceparm = -1
		s.selected_tcmod = -1
		return
	}
	if s.selected_shader < 0 do s.selected_shader = 0
	if s.selected_shader >= n do s.selected_shader = n - 1
	block := texsuite.shader_file_shader_at(&s.shader_file, s.selected_shader)
	stages := texsuite.shader_block_stage_count(block)
	if stages <= 0 {
		s.selected_stage = -1
	} else {
		if s.selected_stage < 0 do s.selected_stage = 0
		if s.selected_stage >= stages do s.selected_stage = stages - 1
	}
	parms := texsuite.shader_block_surfaceparm_count(block)
	if parms <= 0 {
		s.selected_surfaceparm = -1
	} else {
		if s.selected_surfaceparm >= parms do s.selected_surfaceparm = parms - 1
		if s.selected_surfaceparm < -1 do s.selected_surfaceparm = -1
	}
	stage := texsuite.shader_block_stage_at(block, s.selected_stage)
	if stage == nil {
		s.selected_tcmod = -1
	} else {
		tcs := texsuite.shader_stage_tcmod_count(stage)
		if tcs <= 0 {
			s.selected_tcmod = -1
		} else {
			if s.selected_tcmod >= tcs do s.selected_tcmod = tcs - 1
			if s.selected_tcmod < -1 do s.selected_tcmod = -1
		}
	}
}

// ---------------------------------------------------------------------------
// Text field buffers, focus handling, and commit validation.

shader_is_text_field_id :: proc(id: int) -> bool {
	switch id {
	case ID_SHADER_NAME, ID_SHADER_EDITORIMAGE, ID_SHADER_MAP_PATH, ID_SHADER_MAP_FRAMES, ID_SHADER_BLEND_SRC, ID_SHADER_BLEND_DST:
		return true
	}
	return false
}

shader_join_frames_into :: proc(buf: []u8, frames: []string) -> int {
	pos := 0
	for f, i in frames {
		if i > 0 && pos < len(buf) {
			buf[pos] = ','
			pos += 1
			if pos < len(buf) {
				buf[pos] = ' '
				pos += 1
			}
		}
		n := min(len(f), len(buf) - pos)
		for j in 0 ..< n do buf[pos + j] = f[j]
		pos += n
	}
	return clamp(pos, 0, len(buf))
}

shader_sync_text_field_buffers :: proc(s: ^State) {
	block := shader_current_block(s)
	if s.shader_edit_field != ID_SHADER_NAME {
		val := block.name if block != nil else ""
		s.shader_name_len = copy_text(s.shader_name_buf[:], val)
	}
	if s.shader_edit_field != ID_SHADER_EDITORIMAGE {
		val := texsuite.shader_block_get_editorimage(block) if block != nil else ""
		s.shader_editorimage_len = copy_text(s.shader_editorimage_buf[:], val)
	}
	stage := shader_current_stage(s)
	if s.shader_edit_field != ID_SHADER_MAP_PATH {
		val := ""
		if stage != nil {
			item := texsuite.shader_stage_find_item(stage, .Map)
			if item != nil && (item.map_data.kind == .Map || item.map_data.kind == .ClampMap) {
				val = item.map_data.path
			}
		}
		s.shader_map_path_len = copy_text(s.shader_map_path_buf[:], val)
	}
	if s.shader_edit_field != ID_SHADER_MAP_FRAMES {
		n := 0
		if stage != nil {
			item := texsuite.shader_stage_find_item(stage, .Map)
			if item != nil && item.map_data.kind == .AnimMap {
				n = shader_join_frames_into(s.shader_frames_buf[:], item.map_data.frames[:])
			}
		}
		s.shader_frames_len = n
	}
	if s.shader_edit_field != ID_SHADER_BLEND_SRC {
		val := ""
		if stage != nil {
			blend := texsuite.shader_stage_get_blend(stage)
			if blend.kind == .GlPair do val = blend.src
		}
		s.shader_blend_src_len = copy_text(s.shader_blend_src_buf[:], val)
	}
	if s.shader_edit_field != ID_SHADER_BLEND_DST {
		val := ""
		if stage != nil {
			blend := texsuite.shader_stage_get_blend(stage)
			if blend.kind == .GlPair do val = blend.dst
		}
		s.shader_blend_dst_len = copy_text(s.shader_blend_dst_buf[:], val)
	}
}

shader_commit_edit_field :: proc(s: ^State) {
	id := s.shader_edit_field
	if id == 0 do return
	s.shader_edit_field = 0
	switch id {
	case ID_SHADER_NAME:
		_ = shader_set_name(s, buf_string(s.shader_name_buf[:], s.shader_name_len))
	case ID_SHADER_EDITORIMAGE:
		_ = shader_set_editorimage(s, buf_string(s.shader_editorimage_buf[:], s.shader_editorimage_len))
	case ID_SHADER_MAP_PATH:
		_ = shader_set_map_path(s, buf_string(s.shader_map_path_buf[:], s.shader_map_path_len))
	case ID_SHADER_MAP_FRAMES:
		_ = shader_set_map_frames_text(s, buf_string(s.shader_frames_buf[:], s.shader_frames_len))
	case ID_SHADER_BLEND_SRC:
		_ = shader_set_blend_src(s, buf_string(s.shader_blend_src_buf[:], s.shader_blend_src_len))
	case ID_SHADER_BLEND_DST:
		_ = shader_set_blend_dst(s, buf_string(s.shader_blend_dst_buf[:], s.shader_blend_dst_len))
	}
	s.shader_text_undo_active = false
	s.shader_text_edit_id = 0
	shader_sync_text_field_buffers(s)
}

shader_commit_active_edit :: proc(s: ^State) {
	if s.shader_edit_field != 0 do shader_commit_edit_field(s)
}

shader_after_text_field :: proc(s: ^State, field_id: int, committed: bool) {
	if committed {
		if s.shader_edit_field == 0 && s.ctx.focus_id == 0 do s.shader_edit_field = field_id
		if s.shader_edit_field == field_id {
			shader_commit_edit_field(s)
		} else if s.shader_edit_field != 0 && s.ctx.focus_id != s.shader_edit_field {
			shader_commit_edit_field(s)
		}
		return
	}
	if s.shader_edit_field == 0 && s.ctx.focus_id == field_id {
		s.shader_edit_field = field_id
		s.shader_text_undo_active = false
		s.shader_text_edit_id = 0
		return
	}
	if s.shader_edit_field != 0 && s.ctx.focus_id != s.shader_edit_field {
		shader_commit_edit_field(s)
	}
}

shader_sync_edit_focus :: proc(s: ^State) {
	focus := s.ctx.focus_id
	if s.shader_edit_field != 0 && focus != s.shader_edit_field {
		shader_commit_edit_field(s)
	}
	if s.mode != .Shader do return
	if s.shader_edit_field == 0 && shader_is_text_field_id(focus) {
		shader_sync_text_field_buffers(s)
		s.shader_edit_field = focus
		s.shader_text_undo_active = false
		s.shader_text_edit_id = 0
	} else {
		shader_sync_text_field_buffers(s)
	}
}

// ---------------------------------------------------------------------------
// Status and preview synchronization.

shader_append_missing_status :: proc(s: ^State) {
	if s.shader_missing_len == 0 do return
	buf := s.status_buf[:]
	pos := clamp(s.status_len, 0, len(buf))
	if pos > 0 && pos < len(buf) {
		pos = append_status_piece(buf, pos, len(buf), "; ")
	}
	pos = append_status_piece(buf, pos, len(buf), shader_missing_string(s))
	s.status_len = clamp(pos, 0, len(buf))
}

shader_finish_status :: proc(s: ^State, text: string) {
	s.status_len = copy_text(s.status_buf[:], text)
	shader_append_missing_status(s)
}

shader_finish_status_verb_base :: proc(s: ^State, verb, path: string) {
	text := fmt.bprintf(s.status_buf[:], "%s %s", verb, base_name(path))
	s.status_len = clamp(len(text), 0, len(s.status_buf))
	shader_append_missing_status(s)
}

shader_rebuild_missing :: proc(s: ^State) {
	s.shader_missing_len = 0
	n := texsuite.shader_preview_missing_count(&s.shader_preview)
	if n <= 0 do return
	buf := s.shader_missing_buf[:]
	pos := 0
	pos = append_status_piece(buf, pos, len(buf), "Missing: ")
	for i in 0 ..< n {
		if i > 0 do pos = append_status_piece(buf, pos, len(buf), ", ")
		tok := texsuite.shader_preview_missing_at(&s.shader_preview, i)
		pos = append_status_piece(buf, pos, len(buf), tok)
	}
	s.shader_missing_len = clamp(pos, 0, len(buf))
}

shader_sync_open_texture :: proc(s: ^State) -> bool {
	if s.shader_open_synced || !draw_cache(s) do return false
	texsuite.shader_preview_set_open(&s.shader_preview, s.cached, s.doc.width, s.doc.height)
	s.shader_open_synced = true
	s.shader_preview_dirty = true
	return true
}

refresh_shader_preview :: proc(s: ^State) {
	_ = shader_sync_open_texture(s)
	dir := shader_path_dir(shader_path_string(s))
	texsuite.shader_preview_set_shader_dir(&s.shader_preview, dir)
	block := shader_current_block(s)
	_, _ = texsuite.shader_preview_prepare(&s.shader_preview, block)
	shader_rebuild_missing(s)
	s.shader_preview_dirty = true
	if s.shader_missing_len > 0 {
		s.status_len = copy_text(s.status_buf[:], shader_missing_string(s))
	}
}

shader_doc_changed :: proc(s: ^State) {
	shader_clamp_selection(s)
	s.shader_dirty = !texsuite.shader_file_equal(&s.shader_file, &s.shader_saved)
	refresh_shader_preview(s)
}

shader_after_edit :: proc(s: ^State, status: string) {
	shader_doc_changed(s)
	shader_finish_status(s, status)
}

shader_update_preview_time :: proc(s: ^State, now: f32) {
	if s.mode != .Shader {
		s.shader_preview_last_now = now
		return
	}
	if !s.shader_preview_paused {
		dt := now - s.shader_preview_last_now
		if dt > 0 {
			s.shader_preview_time += dt
			s.shader_preview_dirty = true
		}
	}
	s.shader_preview_last_now = now
}

needs_redraw :: proc(s: ^State) -> bool {
	if s == nil do return false
	if s.host_changed || (!s.cache_valid && !draws_whole(s)) do return true
	// A tooltip shows after a delay with the pointer still: draw until that frame is out.
	c := &s.ctx if s.modal == .None else &s.modal_ctx
	if c.tooltip_rect.w > 0 && c.time - c.tooltip_start < ui.TOOLTIP_DELAY do return true
	return s.mode == .Shader && !s.shader_preview_paused && shader_current_block(s) != nil
}

// ---------------------------------------------------------------------------
// Undo/redo history.

shader_clear_redo :: proc(s: ^State) {
	for i in 0 ..< len(s.shader_redo) {
		texsuite.shader_file_destroy(&s.shader_redo[i])
	}
	clear(&s.shader_redo)
}

shader_clear_undo_redo :: proc(s: ^State) {
	for i in 0 ..< len(s.shader_undo) {
		texsuite.shader_file_destroy(&s.shader_undo[i])
	}
	clear(&s.shader_undo)
	shader_clear_redo(s)
}

shader_push_redo :: proc(s: ^State, snap: texsuite.Shader_File) {
	append(&s.shader_redo, snap)
	if len(s.shader_redo) > SHADER_UNDO_LIMIT {
		texsuite.shader_file_destroy(&s.shader_redo[0])
		ordered_remove(&s.shader_redo, 0)
	}
}

shader_push_undo_snapshot :: proc(s: ^State, snap: texsuite.Shader_File) {
	append(&s.shader_undo, snap)
	if len(s.shader_undo) > SHADER_UNDO_LIMIT {
		texsuite.shader_file_destroy(&s.shader_undo[0])
		ordered_remove(&s.shader_undo, 0)
	}
}

shader_push_undo :: proc(s: ^State) {
	shader_push_undo_snapshot(s, texsuite.shader_file_clone(&s.shader_file))
	shader_clear_redo(s)
}

shader_begin_change :: proc(s: ^State, mode: Shader_Change_Mode, edit_id := 0) {
	switch mode {
	case .Discrete:
		shader_push_undo(s)
		s.shader_drag_undo_active = false
		s.shader_text_undo_active = false
		s.shader_text_edit_id = 0
	case .Drag:
		if !s.ctx.pointer.down {
			shader_push_undo(s)
			s.shader_drag_undo_active = false
		} else if !s.shader_drag_undo_active {
			shader_push_undo(s)
			s.shader_drag_undo_active = true
		}
	case .Text:
		if !s.shader_text_undo_active || s.shader_text_edit_id != edit_id {
			shader_push_undo(s)
			s.shader_text_undo_active = true
			s.shader_text_edit_id = edit_id
		}
	}
}

shader_after_history_change :: proc(s: ^State, ctx: ^ui.Context) {
	s.shader_drag_undo_active = false
	s.shader_text_undo_active = false
	s.shader_text_edit_id = 0
	s.shader_edit_field = 0
	shader_clamp_selection(s)
	s.shader_dirty = !texsuite.shader_file_equal(&s.shader_file, &s.shader_saved)
	refresh_shader_preview(s)
	shader_sync_text_field_buffers(s)
	if ctx != nil {
		reset_ctx_interaction(ctx)
	} else {
		reset_ctx_interaction(&s.ctx)
	}
}

shader_undo :: proc(s: ^State, ctx: ^ui.Context = nil) -> bool {
	if s == nil do return false
	shader_commit_active_edit(s)
	if len(s.shader_undo) == 0 do return false
	prev := pop(&s.shader_undo)
	cur := texsuite.shader_file_clone(&s.shader_file)
	shader_push_redo(s, cur)
	texsuite.shader_file_destroy(&s.shader_file)
	s.shader_file = prev
	shader_after_history_change(s, ctx)
	shader_finish_status(s, "Undid the last change.")
	return true
}

shader_redo :: proc(s: ^State, ctx: ^ui.Context = nil) -> bool {
	if s == nil do return false
	shader_commit_active_edit(s)
	if len(s.shader_redo) == 0 do return false
	next := pop(&s.shader_redo)
	cur := texsuite.shader_file_clone(&s.shader_file)
	shader_push_undo_snapshot(s, cur)
	texsuite.shader_file_destroy(&s.shader_file)
	s.shader_file = next
	shader_after_history_change(s, ctx)
	shader_finish_status(s, "Redid the last change.")
	return true
}

shader_can_undo :: proc(s: ^State) -> bool {
	return s != nil && len(s.shader_undo) > 0
}

shader_can_redo :: proc(s: ^State) -> bool {
	return s != nil && len(s.shader_redo) > 0
}

// ---------------------------------------------------------------------------
// Selection actions.

shader_select_shader :: proc(s: ^State, index: int) -> bool {
	shader_commit_active_edit(s)
	n := texsuite.shader_file_shader_count(&s.shader_file)
	if index < 0 || index >= n do return false
	if s.selected_shader == index do return true
	s.selected_shader = index
	block := texsuite.shader_file_shader_at(&s.shader_file, index)
	s.selected_stage = 0 if texsuite.shader_block_stage_count(block) > 0 else -1
	s.selected_surfaceparm = -1
	s.selected_tcmod = -1
	s.shader_parm_scroll = 0
	s.shader_stage_scroll = 0
	s.shader_tcmod_scroll = 0
	refresh_shader_preview(s)
	shader_sync_text_field_buffers(s)
	shader_finish_status(s, "Shader selected.")
	return true
}

shader_select_stage :: proc(s: ^State, index: int) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	stages := texsuite.shader_block_stage_count(block)
	if index < 0 || index >= stages do return false
	if s.selected_stage == index do return true
	s.selected_stage = index
	s.selected_tcmod = -1
	s.shader_tcmod_scroll = 0
	refresh_shader_preview(s)
	shader_sync_text_field_buffers(s)
	shader_finish_status(s, "Stage selected.")
	return true
}

shader_select_surfaceparm :: proc(s: ^State, index: int) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	n := texsuite.shader_block_surfaceparm_count(block)
	if index < 0 || index >= n do return false
	s.selected_surfaceparm = index
	return true
}

shader_select_tcmod :: proc(s: ^State, index: int) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	n := texsuite.shader_stage_tcmod_count(stage)
	if index < 0 || index >= n do return false
	s.selected_tcmod = index
	return true
}

// ---------------------------------------------------------------------------
// Shader block and stage structure.

shader_add_shader :: proc(s: ^State, name := "textures/new_shader") -> int {
	shader_commit_active_edit(s)
	shader_begin_change(s, .Discrete)
	idx := texsuite.shader_file_add_shader(&s.shader_file, name)
	if idx < 0 do return -1
	block := texsuite.shader_file_shader_at(&s.shader_file, idx)
	if block != nil {
		_ = texsuite.shader_block_add_stage(block)
	}
	s.selected_shader = idx
	s.selected_stage = 0 if block != nil && texsuite.shader_block_stage_count(block) > 0 else -1
	s.selected_surfaceparm = -1
	s.selected_tcmod = -1
	s.shader_parm_scroll = 0
	s.shader_stage_scroll = 0
	s.shader_tcmod_scroll = 0
	shader_after_edit(s, "Shader added.")
	shader_sync_text_field_buffers(s)
	return idx
}

shader_remove_shader :: proc(s: ^State, index := -1) -> bool {
	shader_commit_active_edit(s)
	n := texsuite.shader_file_shader_count(&s.shader_file)
	idx := index if index >= 0 else s.selected_shader
	if idx < 0 || idx >= n do return false
	shader_begin_change(s, .Discrete)
	if !texsuite.shader_file_remove_shader(&s.shader_file, idx) do return false
	n = texsuite.shader_file_shader_count(&s.shader_file)
	if n == 0 {
		s.selected_shader = -1
		s.selected_stage = -1
		s.selected_surfaceparm = -1
		s.selected_tcmod = -1
	} else {
		if s.selected_shader > idx do s.selected_shader -= 1
		if s.selected_shader >= n do s.selected_shader = n - 1
		if s.selected_shader < 0 do s.selected_shader = 0
		block := texsuite.shader_file_shader_at(&s.shader_file, s.selected_shader)
		stages := texsuite.shader_block_stage_count(block)
		if s.selected_stage < 0 || s.selected_stage >= stages {
			s.selected_stage = 0 if stages > 0 else -1
		}
		s.selected_surfaceparm = -1
		s.selected_tcmod = -1
	}
	s.shader_parm_scroll = 0
	s.shader_stage_scroll = 0
	s.shader_tcmod_scroll = 0
	shader_after_edit(s, "Shader removed.")
	shader_sync_text_field_buffers(s)
	return true
}

shader_add_stage :: proc(s: ^State) -> int {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return -1
	shader_begin_change(s, .Discrete)
	idx := texsuite.shader_block_add_stage(block)
	if idx < 0 do return -1
	s.selected_stage = idx
	s.selected_tcmod = -1
	s.shader_tcmod_scroll = 0
	shader_after_edit(s, "Stage added.")
	shader_sync_text_field_buffers(s)
	return idx
}

shader_remove_stage :: proc(s: ^State, index := -1) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	n := texsuite.shader_block_stage_count(block)
	idx := index if index >= 0 else s.selected_stage
	if idx < 0 || idx >= n do return false
	shader_begin_change(s, .Discrete)
	if !texsuite.shader_block_remove_stage(block, idx) do return false
	n = texsuite.shader_block_stage_count(block)
	if n == 0 {
		s.selected_stage = -1
		s.selected_tcmod = -1
	} else {
		if s.selected_stage > idx do s.selected_stage -= 1
		if s.selected_stage >= n do s.selected_stage = n - 1
		if s.selected_stage < 0 do s.selected_stage = 0
		s.selected_tcmod = -1
	}
	s.shader_tcmod_scroll = 0
	shader_after_edit(s, "Stage removed.")
	shader_sync_text_field_buffers(s)
	return true
}

shader_move_stage_impl :: proc(s: ^State, index, delta: int) -> bool {
	if delta == 0 do return false
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	n := texsuite.shader_block_stage_count(block)
	if index < 0 || index >= n do return false
	target := index + delta
	if target < 0 || target >= n do return false
	shader_begin_change(s, .Discrete)
	if !texsuite.shader_block_move_stage(block, index, delta) do return false
	if s.selected_stage == index {
		s.selected_stage = target
	} else if delta > 0 {
		if s.selected_stage > index && s.selected_stage <= target do s.selected_stage -= 1
	} else if delta < 0 {
		if s.selected_stage < index && s.selected_stage >= target do s.selected_stage += 1
	}
	if s.selected_stage < 0 || s.selected_stage >= n do s.selected_stage = clamp(s.selected_stage, 0, n - 1)
	shader_after_edit(s, "Stage moved up." if delta < 0 else "Stage moved down.")
	return true
}

// Supports both (s, delta) for the selected stage and (s, index, delta).
shader_move_stage :: proc(s: ^State, index_or_delta: int, delta_arg := 0) -> bool {
	if delta_arg == 0 {
		return shader_move_stage_impl(s, s.selected_stage, index_or_delta)
	}
	return shader_move_stage_impl(s, index_or_delta, delta_arg)
}

shader_move_selected_stage :: proc(s: ^State, delta: int) -> bool {
	if delta == 0 do return false
	return shader_move_stage(s, s.selected_stage, delta)
}

// ---------------------------------------------------------------------------
// Block fields and surfaceparms.

shader_set_name :: proc(s: ^State, name: string) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	if !texsuite.shader_is_valid_word(name) {
		shader_finish_status(s, "Name must be one word without spaces, braces or comments.")
		return false
	}
	if block.name == name do return false
	shader_begin_change(s, .Discrete)
	texsuite.shader_block_set_name(block, name)
	shader_after_edit(s, "Shader name changed.")
	shader_sync_text_field_buffers(s)
	return true
}

shader_set_cull :: proc(s: ^State, cull: string) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	if !texsuite.shader_is_valid_word(cull) {
		shader_finish_status(s, "Cull must be one word without spaces, braces or comments.")
		return false
	}
	if texsuite.shader_block_get_cull(block) == cull do return false
	shader_begin_change(s, .Discrete)
	texsuite.shader_block_set_cull(block, cull)
	shader_after_edit(s, "Cull changed.")
	return true
}

shader_set_editorimage :: proc(s: ^State, path: string) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	if len(path) > 0 && !texsuite.shader_is_valid_word(path) {
		shader_finish_status(s, "Picture paths must be one word without spaces, braces or comments.")
		return false
	}
	if texsuite.shader_block_get_editorimage(block) == path do return false
	shader_begin_change(s, .Discrete)
	texsuite.shader_block_set_editorimage(block, path)
	shader_after_edit(s, "Editor image changed.")
	shader_sync_text_field_buffers(s)
	return true
}

shader_add_surfaceparm :: proc(s: ^State, name := "") -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	input := name
	if input == "" do input = buf_string(s.shader_parm_input_buf[:], s.shader_parm_input_len)
	if !texsuite.shader_is_valid_word(input) {
		shader_finish_status(s, "Surfaceparm must be one word without spaces, braces or comments.")
		return false
	}
	shader_begin_change(s, .Discrete)
	if !texsuite.shader_block_add_surfaceparm(block, input) {
		shader_finish_status(s, "Surfaceparm must be one word without spaces, braces or comments.")
		return false
	}
	s.selected_surfaceparm = texsuite.shader_block_surfaceparm_count(block) - 1
	shader_after_edit(s, "Surfaceparm added.")
	return true
}

shader_remove_surfaceparm :: proc(s: ^State, index := -1) -> bool {
	shader_commit_active_edit(s)
	block := shader_current_block(s)
	if block == nil do return false
	n := texsuite.shader_block_surfaceparm_count(block)
	idx := index if index >= 0 else s.selected_surfaceparm
	if idx < 0 || idx >= n do return false
	shader_begin_change(s, .Discrete)
	if !texsuite.shader_block_remove_surfaceparm(block, idx) do return false
	n = texsuite.shader_block_surfaceparm_count(block)
	if n == 0 {
		s.selected_surfaceparm = -1
	} else if s.selected_surfaceparm == idx {
		if idx >= n {
			s.selected_surfaceparm = n - 1
		} else {
			s.selected_surfaceparm = idx
		}
	} else if s.selected_surfaceparm > idx {
		s.selected_surfaceparm -= 1
	}
	if s.selected_surfaceparm < -1 do s.selected_surfaceparm = -1
	shader_after_edit(s, "Surfaceparm removed.")
	return true
}

// ---------------------------------------------------------------------------
// Map edits.

shader_map_equal :: proc(a, b: texsuite.Shader_Map) -> bool {
	if a.kind != b.kind || a.path != b.path || a.freq != b.freq do return false
	if len(a.frames) != len(b.frames) do return false
	for i in 0 ..< len(a.frames) {
		if a.frames[i] != b.frames[i] do return false
	}
	return true
}

shader_frames_equal :: proc(a, b: []string) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		if a[i] != b[i] do return false
	}
	return true
}

shader_validate_frames_text :: proc(text: string) -> bool {
	if len(text) == 0 do return false
	start := 0
	count := 0
	for i := 0; i <= len(text); i += 1 {
		if i == len(text) || text[i] == ',' {
			tok := shader_trim_ws(text[start:i])
			if !texsuite.shader_is_valid_word(tok) do return false
			count += 1
			start = i + 1
		}
	}
	return count > 0
}

shader_parse_frames_text :: proc(text: string) -> [dynamic]string {
	out := make([dynamic]string, 0, 4)
	start := 0
	for i := 0; i <= len(text); i += 1 {
		if i == len(text) || text[i] == ',' {
			tok := shader_trim_ws(text[start:i])
			if len(tok) > 0 do append(&out, tok)
			start = i + 1
		}
	}
	return out
}

shader_apply_map :: proc(s: ^State, new_map: texsuite.Shader_Map, mode: Shader_Change_Mode, edit_id := 0, status := "Map changed.") -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	item := texsuite.shader_stage_find_item(stage, .Map)
	if item != nil {
		if shader_map_equal(item.map_data, new_map) do return false
	} else if new_map.kind == .None {
		return false
	}
	shader_begin_change(s, mode, edit_id)
	texsuite.shader_stage_set_map(stage, new_map)
	shader_after_edit(s, status)
	return true
}

shader_fill_anim_frames :: proc(old: texsuite.Shader_Map, has_old: bool, tmp: ^[dynamic]string) -> f32 {
	freq: f32 = 0
	if has_old && old.kind == .AnimMap {
		freq = old.freq
		if len(old.frames) > 0 {
			for f in old.frames do append(tmp, f)
			return freq
		}
	}
	frame := "$whiteimage"
	if has_old && (old.kind == .Map || old.kind == .ClampMap) && len(old.path) > 0 && texsuite.shader_is_valid_word(old.path) {
		frame = old.path
	}
	append(tmp, frame)
	return freq
}

shader_path_fallback :: proc(old: texsuite.Shader_Map, has_old, allow_open: bool) -> string {
	if has_old {
		if old.kind == .Map || old.kind == .ClampMap {
			if len(old.path) > 0 && texsuite.shader_is_valid_word(old.path) && (allow_open || old.path != "$open") {
				return old.path
			}
		}
		if old.kind == .AnimMap {
			for frame in old.frames {
				if texsuite.shader_is_valid_word(frame) do return frame
			}
		}
	}
	return "$whiteimage"
}

shader_set_map_ui_kind :: proc(s: ^State, choice: int) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	if choice < 0 || choice > 5 do return false
	item := texsuite.shader_stage_find_item(stage, .Map)
	old: texsuite.Shader_Map
	if item != nil do old = item.map_data
	tmp := make([dynamic]string)
	defer delete(tmp)
	new_map: texsuite.Shader_Map
	switch choice {
	case 0:
		new_map.kind = .Map
		new_map.path = shader_path_fallback(old, item != nil, false)
	case 1:
		new_map.kind = .ClampMap
		new_map.path = shader_path_fallback(old, item != nil, true)
	case 2:
		new_map.kind = .Lightmap
	case 3:
		new_map.kind = .Whiteimage
	case 4:
		new_map.kind = .AnimMap
		new_map.freq = shader_fill_anim_frames(old, item != nil, &tmp)
		new_map.frames = tmp
	case 5:
		new_map.kind = .Map
		new_map.path = "$open"
	}
	changed := shader_apply_map(s, new_map, .Discrete, 0, "Map kind changed.")
	shader_sync_text_field_buffers(s)
	return changed
}

shader_set_map_path :: proc(s: ^State, path: string) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	if !texsuite.shader_is_valid_word(path) {
		shader_finish_status(s, "Picture paths must be one word without spaces, braces or comments.")
		return false
	}
	item := texsuite.shader_stage_find_item(stage, .Map)
	kind := texsuite.Shader_Map_Kind.Map
	if item != nil && (item.map_data.kind == .Map || item.map_data.kind == .ClampMap) {
		kind = item.map_data.kind
	}
	new_map := texsuite.Shader_Map{kind = kind, path = path}
	changed := shader_apply_map(s, new_map, .Discrete, 0, "Map path changed.")
	shader_sync_text_field_buffers(s)
	return changed
}

shader_set_map_frames_text :: proc(s: ^State, text: string) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	if !shader_validate_frames_text(text) {
		shader_finish_status(s, "Frames must be one or more picture paths separated by commas.")
		return false
	}
	frames := shader_parse_frames_text(text)
	defer delete(frames)
	item := texsuite.shader_stage_find_item(stage, .Map)
	freq: f32 = 0
	if item != nil && item.map_data.kind == .AnimMap {
		freq = item.map_data.freq
		if shader_frames_equal(item.map_data.frames[:], frames[:]) do return false
	}
	tmp := make([dynamic]string, 0, len(frames))
	defer delete(tmp)
	for f in frames do append(&tmp, f)
	new_map := texsuite.Shader_Map{kind = .AnimMap, frames = tmp, freq = freq}
	changed := shader_apply_map(s, new_map, .Discrete, 0, "Map frames changed.")
	shader_sync_text_field_buffers(s)
	return changed
}

shader_set_map_freq :: proc(s: ^State, freq: f32, mode: Shader_Change_Mode = .Discrete) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	item := texsuite.shader_stage_find_item(stage, .Map)
	if item != nil && item.map_data.kind == .AnimMap && len(item.map_data.frames) > 0 && item.map_data.freq == freq do return false
	tmp := make([dynamic]string)
	defer delete(tmp)
	new_map := texsuite.Shader_Map{kind = .AnimMap, freq = freq}
	if item != nil && item.map_data.kind == .AnimMap && len(item.map_data.frames) > 0 {
		new_map.frames = item.map_data.frames
	} else {
		old: texsuite.Shader_Map
		if item != nil do old = item.map_data
		_ = shader_fill_anim_frames(old, item != nil, &tmp)
		new_map.frames = tmp
	}
	shader_begin_change(s, mode)
	texsuite.shader_stage_set_map(stage, new_map)
	shader_after_edit(s, "Map frequency changed.")
	return true
}

// ---------------------------------------------------------------------------
// Blend edits.

shader_blend_equal :: proc(a, b: texsuite.Shader_Blend) -> bool {
	if a.kind != b.kind do return false
	if a.kind != .GlPair do return true
	return a.src == b.src && a.dst == b.dst
}

shader_apply_blend :: proc(s: ^State, blend: texsuite.Shader_Blend, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	if blend.kind == .GlPair {
		if !texsuite.shader_is_valid_word(blend.src) || !texsuite.shader_is_valid_word(blend.dst) {
			shader_finish_status(s, "Blend names must be one word without spaces, braces or comments.")
			return false
		}
	}
	old := texsuite.shader_stage_get_blend(stage)
	if shader_blend_equal(old, blend) do return false
	shader_begin_change(s, mode, edit_id)
	texsuite.shader_stage_set_blend(stage, blend)
	shader_after_edit(s, "Blend changed.")
	return true
}

shader_set_blend_kind :: proc(s: ^State, kind: texsuite.Shader_Blend_Kind) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_blend(stage)
	new_blend := texsuite.Shader_Blend{kind = kind}
	if kind == .GlPair {
		if old.kind == .GlPair && len(old.src) > 0 {
			new_blend.src = old.src
		} else {
			new_blend.src = "GL_SRC_ALPHA"
		}
		if old.kind == .GlPair && len(old.dst) > 0 {
			new_blend.dst = old.dst
		} else {
			new_blend.dst = "GL_ONE_MINUS_SRC_ALPHA"
		}
	}
	changed := shader_apply_blend(s, new_blend, .Discrete)
	shader_sync_text_field_buffers(s)
	return changed
}

shader_set_blend_gl :: proc(s: ^State, src, dst: string) -> bool {
	shader_commit_active_edit(s)
	changed := shader_apply_blend(s, texsuite.Shader_Blend{kind = .GlPair, src = src, dst = dst}, .Discrete)
	shader_sync_text_field_buffers(s)
	return changed
}

shader_set_blend_src :: proc(s: ^State, src: string) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_blend(stage)
	dst := old.dst if old.kind == .GlPair && len(old.dst) > 0 else "GL_ONE_MINUS_SRC_ALPHA"
	return shader_set_blend_gl(s, src, dst)
}

shader_set_blend_dst :: proc(s: ^State, dst: string) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_blend(stage)
	src := old.src if old.kind == .GlPair && len(old.src) > 0 else "GL_SRC_ALPHA"
	return shader_set_blend_gl(s, src, dst)
}

// ---------------------------------------------------------------------------
// rgbGen edits.

shader_rgb_gen_equal :: proc(a, b: texsuite.Shader_RgbGen) -> bool {
	if a.kind != b.kind do return false
	switch a.kind {
	case .Const:
		return a.color == b.color
	case .Wave:
		return a.func == b.func && a.base == b.base && a.amp == b.amp && a.phase == b.phase && a.freq == b.freq
	case .Unknown:
		return a.unknown == b.unknown
	case .None, .Identity, .Vertex, .ExactVertex, .LightingDiffuse, .Entity, .IdentityLighting, .OneMinusVertex, .OneMinusEntity:
		return true
	}
	return true
}

shader_apply_rgb_gen :: proc(s: ^State, rgb: texsuite.Shader_RgbGen, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_rgb_gen(stage)
	if shader_rgb_gen_equal(old, rgb) do return false
	shader_begin_change(s, mode, edit_id)
	texsuite.shader_stage_set_rgb_gen(stage, rgb)
	shader_after_edit(s, "rgbGen changed.")
	return true
}

shader_set_rgb_gen_kind :: proc(s: ^State, kind: texsuite.Shader_RgbGen_Kind) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_rgb := texsuite.shader_stage_get_rgb_gen(stage)
	// A tint or wave of all zeros would turn the stage black.
	if kind == .Const && new_rgb.kind != .Const do new_rgb.color = {1, 1, 1}
	if kind == .Wave && new_rgb.kind != .Wave do new_rgb.func, new_rgb.base, new_rgb.amp, new_rgb.phase, new_rgb.freq = .Sin, 0.5, 0.5, 0, 1
	new_rgb.kind = kind
	if kind != .Unknown do new_rgb.unknown = ""
	return shader_apply_rgb_gen(s, new_rgb, .Discrete)
}

shader_set_rgb_const :: proc(s: ^State, r, g, b: f32, mode: Shader_Change_Mode = .Discrete) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_rgb := texsuite.shader_stage_get_rgb_gen(stage)
	new_rgb.kind = .Const
	new_rgb.unknown = ""
	new_rgb.color = [3]f32{r, g, b}
	return shader_apply_rgb_gen(s, new_rgb, mode)
}

shader_apply_rgb_wave_func :: proc(s: ^State, fn: texsuite.Shader_Wave_Func, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_rgb := texsuite.shader_stage_get_rgb_gen(stage)
	new_rgb.kind = .Wave
	new_rgb.unknown = ""
	new_rgb.func = fn
	return shader_apply_rgb_gen(s, new_rgb, mode, edit_id)
}

shader_apply_rgb_wave_param :: proc(s: ^State, which: int, value: f32, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_rgb := texsuite.shader_stage_get_rgb_gen(stage)
	new_rgb.kind = .Wave
	new_rgb.unknown = ""
	switch which {
	case 0: new_rgb.base = value
	case 1: new_rgb.amp = value
	case 2: new_rgb.phase = value
	case 3: new_rgb.freq = value
	}
	return shader_apply_rgb_gen(s, new_rgb, mode, edit_id)
}

// ---------------------------------------------------------------------------
// alphaGen edits.

shader_alpha_gen_equal :: proc(a, b: texsuite.Shader_AlphaGen) -> bool {
	if a.kind != b.kind do return false
	switch a.kind {
	case .Const:
		return a.alpha == b.alpha
	case .Wave:
		return a.func == b.func && a.base == b.base && a.amp == b.amp && a.phase == b.phase && a.freq == b.freq
	case .Unknown:
		return a.unknown == b.unknown
	case .None, .Identity, .Vertex, .Portal, .OneMinusVertex:
		return true
	}
	return true
}

shader_apply_alpha_gen :: proc(s: ^State, alpha: texsuite.Shader_AlphaGen, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_alpha_gen(stage)
	if shader_alpha_gen_equal(old, alpha) do return false
	shader_begin_change(s, mode, edit_id)
	texsuite.shader_stage_set_alpha_gen(stage, alpha)
	shader_after_edit(s, "alphaGen changed.")
	return true
}

shader_set_alpha_gen_kind :: proc(s: ^State, kind: texsuite.Shader_AlphaGen_Kind) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_alpha := texsuite.shader_stage_get_alpha_gen(stage)
	if kind == .Const && new_alpha.kind != .Const do new_alpha.alpha = 1
	if kind == .Wave && new_alpha.kind != .Wave do new_alpha.func, new_alpha.base, new_alpha.amp, new_alpha.phase, new_alpha.freq = .Sin, 0.5, 0.5, 0, 1
	new_alpha.kind = kind
	if kind != .Unknown do new_alpha.unknown = ""
	return shader_apply_alpha_gen(s, new_alpha, .Discrete)
}

shader_set_alpha_const :: proc(s: ^State, alpha: f32, mode: Shader_Change_Mode = .Discrete) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_alpha := texsuite.shader_stage_get_alpha_gen(stage)
	new_alpha.kind = .Const
	new_alpha.unknown = ""
	new_alpha.alpha = alpha
	return shader_apply_alpha_gen(s, new_alpha, mode)
}

shader_apply_alpha_wave_func :: proc(s: ^State, fn: texsuite.Shader_Wave_Func, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_alpha := texsuite.shader_stage_get_alpha_gen(stage)
	new_alpha.kind = .Wave
	new_alpha.unknown = ""
	new_alpha.func = fn
	return shader_apply_alpha_gen(s, new_alpha, mode, edit_id)
}

shader_apply_alpha_wave_param :: proc(s: ^State, which: int, value: f32, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	new_alpha := texsuite.shader_stage_get_alpha_gen(stage)
	new_alpha.kind = .Wave
	new_alpha.unknown = ""
	switch which {
	case 0: new_alpha.base = value
	case 1: new_alpha.amp = value
	case 2: new_alpha.phase = value
	case 3: new_alpha.freq = value
	}
	return shader_apply_alpha_gen(s, new_alpha, mode, edit_id)
}

shader_set_alpha_func :: proc(s: ^State, value := "") -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_alpha_func(stage)
	clean := shader_trim_ws(value)
	new_af: texsuite.Shader_AlphaFunc
	if len(clean) == 0 || texsuite.shader_eq_ci(clean, "none") {
		new_af = texsuite.Shader_AlphaFunc{has = false}
	} else {
		new_af = texsuite.Shader_AlphaFunc{has = true, func = clean}
	}
	if old.has == new_af.has && (!old.has || old.func == new_af.func) do return false
	shader_begin_change(s, .Discrete)
	texsuite.shader_stage_set_alpha_func(stage, new_af)
	shader_after_edit(s, "alphaFunc changed.")
	return true
}

// ---------------------------------------------------------------------------
// tcGen and tcMod edits.

shader_set_tc_gen :: proc(s: ^State, kind: texsuite.Shader_TcGen_Kind) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	old := texsuite.shader_stage_get_tc_gen(stage)
	if old == kind do return false
	shader_begin_change(s, .Discrete)
	texsuite.shader_stage_set_tc_gen(stage, kind)
	shader_after_edit(s, "tcGen changed.")
	return true
}

shader_tcmod_equal :: proc(a, b: texsuite.Shader_TcMod) -> bool {
	if a.kind != b.kind do return false
	switch a.kind {
	case .Scroll, .Scale:
		return a.s == b.s && a.t == b.t
	case .Rotate:
		return a.angle == b.angle
	case .Stretch:
		return a.func == b.func && a.base == b.base && a.amp == b.amp && a.phase == b.phase && a.freq == b.freq
	case .Turb:
		return a.base == b.base && a.amp == b.amp && a.phase == b.phase && a.freq == b.freq
	}
	return true
}

shader_default_tcmod :: proc(kind: texsuite.Shader_TcMod_Kind) -> texsuite.Shader_TcMod {
	switch kind {
	case .Scroll:
		return texsuite.Shader_TcMod{kind = .Scroll, s = 0.1, t = 0}
	case .Scale:
		return texsuite.Shader_TcMod{kind = .Scale, s = 1, t = 1}
	case .Rotate:
		return texsuite.Shader_TcMod{kind = .Rotate, angle = 45}
	case .Stretch:
		return texsuite.Shader_TcMod{kind = .Stretch, func = .Sin, base = 1, amp = 0.1, phase = 0, freq = 0.5}
	case .Turb:
		return texsuite.Shader_TcMod{kind = .Turb, func = .Sin, base = 0.125, amp = 0.25, phase = 0.375, freq = 0.5}
	}
	return texsuite.Shader_TcMod{}
}

shader_apply_tcmod :: proc(s: ^State, index: int, tc_mod: texsuite.Shader_TcMod, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	n := texsuite.shader_stage_tcmod_count(stage)
	if index < 0 || index >= n do return false
	old := texsuite.shader_stage_tcmod_at(stage, index)
	if shader_tcmod_equal(old, tc_mod) do return false
	shader_begin_change(s, mode, edit_id)
	texsuite.shader_stage_set_tcmod(stage, index, tc_mod)
	shader_after_edit(s, "tcMod changed.")
	return true
}

shader_add_tcmod :: proc(s: ^State, kind: texsuite.Shader_TcMod_Kind = .Scroll) -> int {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return -1
	shader_begin_change(s, .Discrete)
	texsuite.shader_stage_add_tcmod(stage, shader_default_tcmod(kind))
	idx := texsuite.shader_stage_tcmod_count(stage) - 1
	s.selected_tcmod = idx
	shader_after_edit(s, "tcMod added.")
	return idx
}

shader_remove_tcmod :: proc(s: ^State, index := -1) -> bool {
	shader_commit_active_edit(s)
	stage := shader_current_stage(s)
	if stage == nil do return false
	n := texsuite.shader_stage_tcmod_count(stage)
	idx := index if index >= 0 else s.selected_tcmod
	if idx < 0 || idx >= n do return false
	shader_begin_change(s, .Discrete)
	if !texsuite.shader_stage_remove_tcmod(stage, idx) do return false
	n = texsuite.shader_stage_tcmod_count(stage)
	if n == 0 {
		s.selected_tcmod = -1
	} else if s.selected_tcmod == idx {
		if idx >= n {
			s.selected_tcmod = n - 1
		} else {
			s.selected_tcmod = idx
		}
	} else if s.selected_tcmod > idx {
		s.selected_tcmod -= 1
	}
	if s.selected_tcmod < -1 do s.selected_tcmod = -1
	shader_after_edit(s, "tcMod removed.")
	return true
}

shader_apply_tcmod_param :: proc(s: ^State, which: int, value: f32, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	idx := s.selected_tcmod
	n := texsuite.shader_stage_tcmod_count(stage)
	if idx < 0 || idx >= n do return false
	new_mod := texsuite.shader_stage_tcmod_at(stage, idx)
	switch which {
	case 0: new_mod.s = value
	case 1: new_mod.t = value
	case 2: new_mod.angle = value
	case 3: new_mod.base = value
	case 4: new_mod.amp = value
	case 5: new_mod.phase = value
	case 6: new_mod.freq = value
	}
	return shader_apply_tcmod(s, idx, new_mod, mode, edit_id)
}

shader_apply_tcmod_func :: proc(s: ^State, fn: texsuite.Shader_Wave_Func, mode: Shader_Change_Mode, edit_id := 0) -> bool {
	stage := shader_current_stage(s)
	if stage == nil do return false
	idx := s.selected_tcmod
	n := texsuite.shader_stage_tcmod_count(stage)
	if idx < 0 || idx >= n do return false
	new_mod := texsuite.shader_stage_tcmod_at(stage, idx)
	new_mod.func = fn
	return shader_apply_tcmod(s, idx, new_mod, mode, edit_id)
}

// ---------------------------------------------------------------------------
// Menu builders and current-label helpers.

shader_build_cull_menu :: proc(block: ^texsuite.Shader_Block, names: []string, current: ^int) -> int {
	for i in 0 ..< len(SHADER_CULL_NAMES) {
		if i < len(names) do names[i] = SHADER_CULL_NAMES[i]
	}
	raw := "" if block == nil else texsuite.shader_block_get_cull(block)
	if len(raw) == 0 {
		if len(names) > 0 do names[0] = "front (default)"
		current^ = 0
		return len(SHADER_CULL_NAMES)
	}
	for i in 0 ..< len(SHADER_CULL_NAMES) {
		if texsuite.shader_eq_ci(raw, SHADER_CULL_NAMES[i]) {
			current^ = i
			return len(SHADER_CULL_NAMES)
		}
	}
	if len(names) > len(SHADER_CULL_NAMES) {
		names[len(SHADER_CULL_NAMES)] = raw
		current^ = len(SHADER_CULL_NAMES)
		return len(SHADER_CULL_NAMES) + 1
	}
	current^ = 0
	return len(SHADER_CULL_NAMES)
}

shader_build_rgb_gen_menu :: proc(stage: ^texsuite.Shader_Stage, names: []string, current: ^int) -> int {
	for i in 0 ..< len(SHADER_RGBGEN_NAMES) {
		if i < len(names) do names[i] = SHADER_RGBGEN_NAMES[i]
	}
	if stage == nil {
		current^ = len(SHADER_RGBGEN_NAMES) - 1
		return len(SHADER_RGBGEN_NAMES)
	}
	rgb := texsuite.shader_stage_get_rgb_gen(stage)
	if rgb.kind == .Unknown {
		label := rgb.unknown if len(rgb.unknown) > 0 else "unknown"
		if len(names) > len(SHADER_RGBGEN_NAMES) {
			names[len(SHADER_RGBGEN_NAMES)] = label
			current^ = len(SHADER_RGBGEN_NAMES)
			return len(SHADER_RGBGEN_NAMES) + 1
		}
	}
	for i in 0 ..< len(SHADER_RGBGEN_KINDS) {
		if SHADER_RGBGEN_KINDS[i] == rgb.kind {
			current^ = i
			return len(SHADER_RGBGEN_NAMES)
		}
	}
	current^ = len(SHADER_RGBGEN_NAMES) - 1
	return len(SHADER_RGBGEN_NAMES)
}

shader_build_alpha_gen_menu :: proc(stage: ^texsuite.Shader_Stage, names: []string, current: ^int) -> int {
	for i in 0 ..< len(SHADER_ALPHAGEN_NAMES) {
		if i < len(names) do names[i] = SHADER_ALPHAGEN_NAMES[i]
	}
	if stage == nil {
		current^ = len(SHADER_ALPHAGEN_NAMES) - 1
		return len(SHADER_ALPHAGEN_NAMES)
	}
	alpha := texsuite.shader_stage_get_alpha_gen(stage)
	if alpha.kind == .Unknown {
		label := alpha.unknown if len(alpha.unknown) > 0 else "unknown"
		if len(names) > len(SHADER_ALPHAGEN_NAMES) {
			names[len(SHADER_ALPHAGEN_NAMES)] = label
			current^ = len(SHADER_ALPHAGEN_NAMES)
			return len(SHADER_ALPHAGEN_NAMES) + 1
		}
	}
	for i in 0 ..< len(SHADER_ALPHAGEN_KINDS) {
		if SHADER_ALPHAGEN_KINDS[i] == alpha.kind {
			current^ = i
			return len(SHADER_ALPHAGEN_NAMES)
		}
	}
	current^ = len(SHADER_ALPHAGEN_NAMES) - 1
	return len(SHADER_ALPHAGEN_NAMES)
}

shader_build_tc_gen_menu :: proc(stage: ^texsuite.Shader_Stage, names: []string, current: ^int) -> int {
	for i in 0 ..< len(SHADER_TCGEN_NAMES) {
		if i < len(names) do names[i] = SHADER_TCGEN_NAMES[i]
	}
	if stage == nil {
		current^ = 0
		return len(SHADER_TCGEN_NAMES)
	}
	tcg := texsuite.shader_stage_get_tc_gen(stage)
	if tcg == .Unknown {
		text := texsuite.shader_stage_get_tc_gen_unknown(stage)
		label := text if len(text) > 0 else "unknown"
		if len(names) > len(SHADER_TCGEN_NAMES) {
			names[len(SHADER_TCGEN_NAMES)] = label
			current^ = len(SHADER_TCGEN_NAMES)
			return len(SHADER_TCGEN_NAMES) + 1
		}
	}
	current^ = 1 if tcg == .Environment else 0
	return len(SHADER_TCGEN_NAMES)
}

// ---------------------------------------------------------------------------
// Shader file open and save flows.

shader_request_open_action :: proc(s: ^State) {
	if s.native_pending || s.dialog_pending do return
	shader_commit_active_edit(s)
	if s.shader_dirty {
		s.pending_action = .Open_Shader
		s.unsaved_mode = .Shader
		open_modal(s, .Confirm_Unsaved)
		return
	}
	clear_pending_action(s)
	request_dialog(s, .Open_Shader, "")
}

shader_open_path :: proc(s: ^State, path: string) -> bool {
	shader_commit_active_edit(s)
	loaded, ok, msg := texsuite.shader_file_read(path)
	if !ok {
		set_status(s, message_or(msg, "Could not open the shader."))
		return false
	}
	texsuite.shader_file_destroy(&s.shader_file)
	s.shader_file = loaded
	shader_clear_undo_redo(s)
	texsuite.shader_file_destroy(&s.shader_saved)
	s.shader_saved = texsuite.shader_file_clone(&s.shader_file)
	s.shader_dirty = false
	clear_pending_action(s)
	s.shader_path_len = copy_text(s.shader_path_buf[:], path)
	s.shader_drag_undo_active = false
	s.shader_text_undo_active = false
	s.shader_text_edit_id = 0
	s.shader_edit_field = 0
	n := texsuite.shader_file_shader_count(&s.shader_file)
	s.selected_shader = 0 if n > 0 else -1
	block := texsuite.shader_file_shader_at(&s.shader_file, s.selected_shader)
	s.selected_stage = 0 if block != nil && texsuite.shader_block_stage_count(block) > 0 else -1
	s.selected_surfaceparm = -1
	s.selected_tcmod = -1
	s.shader_list_scroll = 0
	s.shader_parm_scroll = 0
	s.shader_stage_scroll = 0
	s.shader_tcmod_scroll = 0
	reset_ctx_interaction(&s.ctx)
	refresh_shader_preview(s)
	shader_sync_text_field_buffers(s)
	shader_finish_status_verb_base(s, "Opened", path)
	return true
}

shader_save :: proc(s: ^State, save_as := false) {
	shader_commit_active_edit(s)
	if save_as || s.shader_path_len == 0 {
		request_dialog(s, .Save_Shader, "shader.shader")
		return
	}
	path := shader_path_string(s)
	if path == "" {
		request_dialog(s, .Save_Shader, "shader.shader")
		return
	}
	if os.exists(path) {
		s.pending_shader_len = copy_text(s.pending_shader_buf[:], path)
		open_modal(s, .Confirm_Replace_Shader)
	} else {
		shader_save_to(s, path, false)
	}
}

shader_save_to :: proc(s: ^State, path: string, overwrite := false) {
	ok, msg := texsuite.shader_file_write(&s.shader_file, path, overwrite)
	if ok {
		old_dir_len := len(shader_path_dir(shader_path_string(s)))
		old_dir := shader_path_dir(shader_path_string(s))
		new_dir := shader_path_dir(path)
		same_dir := old_dir_len == len(new_dir)
		if same_dir {
			for i in 0 ..< len(old_dir) {
				if old_dir[i] != new_dir[i] {
					same_dir = false
					break
				}
			}
		}
		s.shader_path_len = copy_text(s.shader_path_buf[:], path)
		texsuite.shader_file_destroy(&s.shader_saved)
		s.shader_saved = texsuite.shader_file_clone(&s.shader_file)
		s.shader_dirty = false
		if !same_dir {
			refresh_shader_preview(s)
		} else {
			texsuite.shader_preview_set_shader_dir(&s.shader_preview, shader_path_dir(shader_path_string(s)))
		}
		shader_finish_status_verb_base(s, "Saved", path)
		if s.pending_action != .None do execute_pending_after_save(s)
	} else {
		clear_pending_action(s)
		shader_finish_status(s, message_or(msg, "Could not save the shader."))
	}
}

shader_toggle_pause :: proc(s: ^State) {
	s.shader_preview_paused = !s.shader_preview_paused
	s.shader_preview_dirty = true
}
