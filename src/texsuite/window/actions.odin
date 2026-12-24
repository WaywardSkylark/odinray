// SPDX-License-Identifier: GPL-2.0-or-later
// Editing actions, file/palette I/O, export, and dialog results.
package suitewindow

import "core:fmt"
import "core:os"
import "src:texsuite"
import "src:ui"

push_undo :: proc(s: ^State) {
	texsuite.history_push(&s.history, &s.doc)
}

// One snapshot per pointer drag or typing commit: set drag_undo_active on the first change
// while the pointer is down; the frame loop clears it when the pointer comes up.
ensure_change_undo :: proc(s: ^State) {
	if s.drag_undo_active do return
	texsuite.history_push(&s.history, &s.doc)
	s.drag_undo_active = true
}

mark_saved :: proc(s: ^State) {
	texsuite.doc_destroy(&s.saved_doc)
	s.saved_doc = texsuite.doc_clone(&s.doc)
	s.dirty = false
}

after_history_change :: proc(s: ^State, ctx: ^ui.Context) {
	s.cache_valid = false
	s.shader_open_synced = false
	s.shader_preview_dirty = true
	s.stroke_active = false
	s.pan_drag = false
	s.drag_undo_active = false
	n := len(s.doc.layers)
	if n == 0 {
		s.selected_layer = -1
	} else {
		if s.selected_layer < 0 do s.selected_layer = n - 1
		if s.selected_layer >= n do s.selected_layer = n - 1
	}
	pn := len(s.doc.palette)
	if pn == 0 {
		s.selected_palette = -1
	} else if s.selected_palette >= pn {
		s.selected_palette = pn - 1
	}
	s.dirty = !doc_equal(&s.doc, &s.saved_doc)
	ui.clear_number_focus(ctx)
	ctx.focus_id = 0
	ctx.text_fresh = false
	ctx.picker = {}
}

do_undo :: proc(s: ^State, ctx: ^ui.Context) {
	if !texsuite.history_undo(&s.history, &s.doc) do return
	after_history_change(s, ctx)
	set_status(s, "Undid the last change.")
}

do_redo :: proc(s: ^State, ctx: ^ui.Context) {
	if !texsuite.history_redo(&s.history, &s.doc) do return
	after_history_change(s, ctx)
	set_status(s, "Redid the last change.")
}

// ---------------------------------------------------------------------------
// Guarded document actions: quit, open, and new prompt when a document is dirty.

clear_pending_action :: proc(s: ^State) {
	s.pending_action = .None
	texsuite.doc_destroy(&s.pending_picture)
	s.quit_skip_texture = false
	s.quit_skip_atlas = false
	s.quit_skip_shader = false
}

shader_next_dirty_unsaved_mode :: proc(s: ^State) -> (mode: Mode, found: bool) {
	if s.mode == .Texture {
		if texture_unsaved(s) && !s.quit_skip_texture {
			return .Texture, true
		} else if s.atlas_dirty && !s.quit_skip_atlas {
			return .Atlas, true
		} else if s.shader_dirty && !s.quit_skip_shader {
			return .Shader, true
		}
	} else if s.mode == .Atlas {
		if s.atlas_dirty && !s.quit_skip_atlas {
			return .Atlas, true
		} else if texture_unsaved(s) && !s.quit_skip_texture {
			return .Texture, true
		} else if s.shader_dirty && !s.quit_skip_shader {
			return .Shader, true
		}
	} else {
		if s.shader_dirty && !s.quit_skip_shader {
			return .Shader, true
		} else if texture_unsaved(s) && !s.quit_skip_texture {
			return .Texture, true
		} else if s.atlas_dirty && !s.quit_skip_atlas {
			return .Atlas, true
		}
	}
	return .Texture, false
}

begin_quit_flow :: proc(s: ^State) {
	s.quit_skip_texture = false
	s.quit_skip_atlas = false
	s.quit_skip_shader = false
	s.pending_action = .Quit
	continue_quit_after_resolution(s)
}

continue_quit_after_resolution :: proc(s: ^State) {
	mode, found := shader_next_dirty_unsaved_mode(s)
	if found {
		s.pending_action = .Quit
		s.unsaved_mode = mode
		open_modal(s, .Confirm_Unsaved)
		return
	}
	s.pending_action = .None
	s.quit_skip_texture = false
	s.quit_skip_atlas = false
	s.quit_skip_shader = false
	s.quit_requested = true
}

execute_pending_after_save :: proc(s: ^State) {
	action := s.pending_action
	picture := take_pending_picture(s)
	if action != .Quit {
		clear_pending_action(s)
	} else {
		s.pending_action = .None
	}
	if s.modal != .None do close_modal(s)
	switch action {
	case .None:
	case .Quit:
		if s.unsaved_mode == .Atlas {
			s.quit_skip_atlas = true
		} else if s.unsaved_mode == .Shader {
			s.quit_skip_shader = true
		} else {
			s.quit_skip_texture = true
		}
		continue_quit_after_resolution(s)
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

open_new_modal :: proc(s: ^State) {
	s.new_width_choice = 64
	s.new_height_choice = 64
	for size in NEW_SIZES {
		if s.doc.width == size do s.new_width_choice = size
		if s.doc.height == size do s.new_height_choice = size
	}
	open_modal(s, .New_Texture)
}

request_open_action :: proc(s: ^State) {
	if s.native_pending || s.dialog_pending do return
	if s.dirty {
		s.pending_action = .Open
		s.unsaved_mode = .Texture
		open_modal(s, .Confirm_Unsaved)
		return
	}
	clear_pending_action(s)
	request_dialog(s, .Open_Document, "")
}

request_open_atlas_action :: proc(s: ^State) {
	if s.native_pending || s.dialog_pending do return
	if s.atlas_dirty {
		s.pending_action = .Open_Atlas
		s.unsaved_mode = .Atlas
		open_modal(s, .Confirm_Unsaved)
		return
	}
	clear_pending_action(s)
	request_dialog(s, .Open_Atlas, "")
}

request_new_action :: proc(s: ^State) {
	if s.native_pending || s.dialog_pending do return
	if s.dirty {
		s.pending_action = .New
		s.unsaved_mode = .Texture
		open_modal(s, .Confirm_Unsaved)
		return
	}
	clear_pending_action(s)
	open_new_modal(s)
}

// Puts another texture in the place of the open one, which it takes over: saved, with nothing to undo.
replace_document :: proc(s: ^State, fresh: texsuite.Document) {
	texsuite.doc_destroy(&s.replaced)
	s.replaced = s.doc
	s.texture_number += 1
	s.doc = fresh
	texsuite.history_clear(&s.history)
	texsuite.doc_destroy(&s.saved_doc)
	s.saved_doc = texsuite.doc_clone(&s.doc)
	s.dirty = false
	clear_pending_action(s)
	s.current_path_len = 0
	s.palette_path_len = 0
	s.picture_name_len = 0
	s.selected_layer = len(s.doc.layers) - 1
	s.stroke_active = false
	s.pan_drag = false
	s.drag_undo_active = false
	fit_view(s)
	invalidate_cache(s)
	reset_ctx_interaction(&s.ctx)
}

create_new_document :: proc(s: ^State, width, height: int) {
	fresh := texsuite.doc_init(width, height, 1)
	if fresh.width < 1 || fresh.height < 1 do return
	_ = texsuite.doc_add_layer(&fresh, .Flat)
	_ = texsuite.doc_add_layer(&fresh, .Bricks)
	_ = texsuite.doc_add_layer(&fresh, .Grime)
	_ = texsuite.doc_add_layer(&fresh, .Edge_Wear)
	fresh.palette = make([dynamic][3]u8, 0, len(DEFAULT_PALETTE))
	for colour in DEFAULT_PALETTE do append(&fresh.palette, colour)
	fresh.use_palette = false

	replace_document(s, fresh)
	s.selected_palette = 6
	s.current_colour = DEFAULT_PALETTE[6]
	s.layer_scroll = 0
	s.palette_scroll = 0
	close_modal(s)
	text := fmt.bprintf(s.status_buf[:], "New %d x %d texture.", width, height)
	s.status_len = len(text)
}

// ---------------------------------------------------------------------------
// Atlas edits, history, saving, opening, and export.

push_atlas_undo :: proc(s: ^State) {
	texsuite.atlas_history_push(&s.atlas_history, &s.atlas)
}

ensure_atlas_change_undo :: proc(s: ^State) {
	if s.atlas_drag_undo_active do return
	push_atlas_undo(s)
	s.atlas_drag_undo_active = true
}

after_atlas_history_change :: proc(s: ^State, ctx: ^ui.Context) {
	s.atlas_drag_undo_active = false
	n := len(s.atlas.pictures)
	if n == 0 {
		s.selected_picture = -1
	} else {
		if s.selected_picture < -1 do s.selected_picture = -1
		if s.selected_picture >= n do s.selected_picture = n - 1
	}
	invalidate_atlas_pack(s)
	update_atlas_dirty(s)
	ui.clear_number_focus(ctx)
	ctx.focus_id = 0
	ctx.text_fresh = false
	ctx.picker = {}
}

do_atlas_undo :: proc(s: ^State, ctx: ^ui.Context) {
	if !texsuite.atlas_history_undo(&s.atlas_history, &s.atlas) do return
	after_atlas_history_change(s, ctx)
	set_status(s, "Undid the last change.")
}

do_atlas_redo :: proc(s: ^State, ctx: ^ui.Context) {
	if !texsuite.atlas_history_redo(&s.atlas_history, &s.atlas) do return
	after_atlas_history_change(s, ctx)
	set_status(s, "Redid the last change.")
}

mark_atlas_saved :: proc(s: ^State) {
	texsuite.atlas_destroy(&s.saved_atlas)
	s.saved_atlas = texsuite.atlas_clone(&s.atlas)
	s.atlas_force_dirty = false
	s.atlas_dirty = false
}

atlas_size_index :: proc(s: ^State) -> int {
	if s.atlas.size_mode == .Auto do return 0
	for value, i in ATLAS_SIZE_VALUES {
		if i > 0 && value == s.atlas.fixed_size do return i
	}
	return 0
}

set_atlas_size_index :: proc(s: ^State, idx: int) {
	if idx < 0 || idx >= len(ATLAS_SIZE_VALUES) do return
	if idx == 0 {
		if s.atlas.size_mode == .Auto do return
		push_atlas_undo(s)
		s.atlas.size_mode = .Auto
		atlas_doc_changed(s)
		return
	}
	size := ATLAS_SIZE_VALUES[idx]
	if s.atlas.size_mode == .Fixed && s.atlas.fixed_size == size do return
	push_atlas_undo(s)
	s.atlas.size_mode = .Fixed
	s.atlas.fixed_size = size
	atlas_doc_changed(s)
}

set_atlas_padding :: proc(s: ^State, padding: int) {
	pad := clamp(padding, 0, texsuite.ATLAS_MAX_PADDING)
	if s.atlas.padding == pad do return
	ensure_atlas_change_undo(s)
	s.atlas.padding = pad
	atlas_doc_changed(s)
}

remove_selected_picture :: proc(s: ^State) {
	idx := s.selected_picture
	if idx < 0 || idx >= len(s.atlas.pictures) do return
	push_atlas_undo(s)
	if !texsuite.atlas_remove_picture(&s.atlas, idx) do return
	n := len(s.atlas.pictures)
	if n == 0 {
		s.selected_picture = -1
	} else if idx >= n {
		s.selected_picture = n - 1
	} else {
		s.selected_picture = idx
	}
	atlas_doc_changed(s)
	set_status(s, "Picture removed.")
}

save_atlas :: proc(s: ^State, save_as: bool) {
	if save_as || s.atlas_path_len == 0 {
		request_dialog(s, .Save_Atlas, "atlas.texatlas")
		return
	}
	path := atlas_path_string(s)
	if path == "" {
		request_dialog(s, .Save_Atlas, "atlas.texatlas")
		return
	}
	if os.exists(path) {
		s.pending_atlas_len = copy_text(s.pending_atlas_buf[:], path)
		open_modal(s, .Confirm_Replace_Atlas)
	} else {
		save_atlas_to(s, path, false)
	}
}

save_atlas_to :: proc(s: ^State, path: string, overwrite: bool) {
	ok, msg := texsuite.atlas_save(&s.atlas, path, overwrite)
	if ok {
		s.atlas_path_len = copy_text(s.atlas_path_buf[:], path)
		mark_atlas_saved(s)
		text := fmt.bprintf(s.status_buf[:], "Saved %s", base_name(path))
		s.status_len = len(text)
		if s.pending_action != .None do execute_pending_after_save(s)
	} else {
		clear_pending_action(s)
		set_status(s, message_or(msg, "Could not save the atlas."))
	}
}

open_atlas_path :: proc(s: ^State, path: string) {
	loaded, ok, msg := texsuite.atlas_load(path)
	if !ok {
		set_status(s, message_or(msg, "Could not open the atlas."))
		return
	}
	texsuite.atlas_destroy(&s.atlas)
	s.atlas = loaded
	texsuite.atlas_history_clear(&s.atlas_history)
	texsuite.atlas_destroy(&s.saved_atlas)
	s.saved_atlas = texsuite.atlas_clone(&s.atlas)
	clear_pending_action(s)
	s.atlas_path_len = copy_text(s.atlas_path_buf[:], path)
	s.selected_picture = -1
	s.atlas_scroll = 0
	s.atlas_drag_undo_active = false
	invalidate_atlas_pack(s)
	reset_ctx_interaction(&s.ctx)
	if msg != "" {
		s.atlas_force_dirty = true
		s.atlas_dirty = true
		text := fmt.bprintf(s.status_buf[:], "Opened %s; %s", base_name(path), msg)
		s.status_len = len(text)
	} else {
		s.atlas_force_dirty = false
		s.atlas_dirty = false
		text := fmt.bprintf(s.status_buf[:], "Opened %s", base_name(path))
		s.status_len = len(text)
	}
}

atlas_export_success_status :: proc(s: ^State, folder: string) {
	display_folder := folder if folder != "" else "."
	text := fmt.bprintf(s.status_buf[:], "Exported %d files to %s", ATLAS_EXPORT_FILE_COUNT, display_folder)
	s.status_len = len(text)
}

try_export_atlas :: proc(s: ^State) {
	base := atlas_export_base_string(s)
	folder := atlas_export_folder_string(s)
	conflicts := texsuite.atlas_export_conflicts(folder, base)
	has_conflict := len(conflicts) > 0
	for path in conflicts do delete(path)
	delete(conflicts)
	if has_conflict {
		open_modal(s, .Confirm_Replace_Atlas_Export)
		return
	}
	ok, msg := texsuite.atlas_export(&s.atlas, folder, base, overwrite=false)
	if ok {
		atlas_export_success_status(s, folder)
		close_modal(s)
	} else {
		set_status(s, message_or(msg, "Could not export the atlas."))
	}
}

replace_atlas_export :: proc(s: ^State) {
	base := atlas_export_base_string(s)
	folder := atlas_export_folder_string(s)
	ok, msg := texsuite.atlas_export(&s.atlas, folder, base, overwrite=true)
	if ok {
		atlas_export_success_status(s, folder)
		close_modal(s)
	} else {
		set_status(s, message_or(msg, "Could not export the atlas."))
		open_modal(s, .Export_Atlas)
	}
}

append_status_piece :: proc(buf: []u8, pos, limit: int, text: string) -> int {
	if pos >= limit || pos >= len(buf) do return pos
	room := min(limit, len(buf)) - pos
	if room <= 0 do return pos
	n := min(len(text), room)
	for i in 0 ..< n do buf[pos + i] = text[i]
	return pos + n
}

set_status_pictures_added :: proc(s: ^State, added: int, failures: []string, left_out: int) {
	buf := s.status_buf[:]
	buf_len := len(buf)
	left := max(left_out, 0)
	left_text := ""
	if left == 1 {
		left_text = "1 file was left out."
	} else if left > 1 {
		left_text = fmt.tprintf("%d files were left out.", left)
	}
	pos := 0
	if left == 0 && len(failures) == 0 {
		if added == 0 {
			pos = copy_text(buf, "No pictures were added.")
		} else {
			prefix := fmt.tprintf("Added %d", added)
			suffix := " picture." if added == 1 else " pictures."
			pos = copy_text(buf, prefix)
			pos = append_status_piece(buf, pos, buf_len, suffix)
		}
		s.status_len = clamp(pos, 0, buf_len)
		return
	}
	if added > 0 {
		if left > 0 {
			plural := "" if added == 1 else "s"
			prefix := fmt.tprintf("Added %d picture%s", added, plural)
			pos = copy_text(buf, prefix)
		} else {
			prefix := fmt.tprintf("Added %d", added)
			pos = copy_text(buf, prefix)
		}
	} else if left > 0 {
		pos = copy_text(buf, "0 pictures added")
	}
	if len(failures) > 0 {
		if pos > 0 do pos = append_status_piece(buf, pos, buf_len, "; ")
		if left > 0 {
			suffix := fmt.tprintf("; %s", left_text)
			limit := max(buf_len - len(suffix), pos)
			limit = min(limit, buf_len)
			for msg, i in failures {
				if pos >= limit do break
				pos = append_status_piece(buf, pos, limit, msg)
				if i + 1 < len(failures) && pos < limit {
					pos = append_status_piece(buf, pos, limit, "; ")
				}
			}
			pos = append_status_piece(buf, pos, buf_len, suffix)
		} else {
			for msg, i in failures {
				if pos >= buf_len do break
				pos = append_status_piece(buf, pos, buf_len, msg)
				if i + 1 < len(failures) && pos < buf_len {
					pos = append_status_piece(buf, pos, buf_len, "; ")
				}
			}
		}
	} else if left > 0 {
		suffix := fmt.tprintf("; %s", left_text)
		pos = append_status_piece(buf, pos, buf_len, suffix)
	}
	if pos == 0 {
		pos = copy_text(buf, "No pictures were added.")
	}
	s.status_len = clamp(pos, 0, buf_len)
}

add_pictures_from_paths :: proc(s: ^State, paths: []string, left_out := 0) {
	loaded := make([dynamic]texsuite.Atlas_Picture, 0, len(paths))
	defer delete(loaded)
	failures := make([dynamic]string, 0, len(paths))
	defer delete(failures)
	left := max(left_out, 0)
	max_pics := texsuite.ATLAS_MAX_PICTURES
	for path, i in paths {
		if len(s.atlas.pictures) + len(loaded) >= max_pics {
			left += len(paths) - i
			break
		}
		pic, ok, msg := texsuite.atlas_load_picture(path)
		if !ok {
			if msg == "" {
				append(&failures, fmt.tprintf("%s: could not load picture", base_name(path)))
			} else {
				append(&failures, msg)
			}
			continue
		}
		append(&loaded, pic)
	}
	added := 0
	if len(loaded) > 0 {
		push_atlas_undo(s)
		first_idx := -1
		for pic in loaded {
			idx := texsuite.atlas_append_picture(&s.atlas, pic)
			if idx >= 0 {
				if first_idx < 0 do first_idx = idx
				added += 1
			} else {
				left += 1
			}
		}
		if added > 0 {
			s.selected_picture = first_idx
			atlas_doc_changed(s)
		}
	}
	set_status_pictures_added(s, added, failures[:], left)
}

// ---------------------------------------------------------------------------
// Layer edits.

add_layer_action :: proc(s: ^State) {
	if len(s.doc.layers) >= texsuite.MAX_LAYERS {
		set_status(s, "At most 16 layers.")
		return
	}
	push_undo(s)
	idx := texsuite.doc_add_layer(&s.doc, s.add_kind)
	if idx < 0 {
		set_status(s, "At most 16 layers.")
		return
	}
	s.selected_layer = idx
	doc_changed(s)
	text := fmt.bprintf(s.status_buf[:], "Added %s.", layer_display_name(s.add_kind))
	s.status_len = len(text)
}

remove_selected_layer :: proc(s: ^State) {
	idx := s.selected_layer
	if idx < 0 || idx >= len(s.doc.layers) do return
	push_undo(s)
	_ = texsuite.doc_remove_layer(&s.doc, idx)
	n := len(s.doc.layers)
	if n == 0 {
		s.selected_layer = -1
	} else if idx >= n {
		s.selected_layer = n - 1
	} else {
		s.selected_layer = idx
	}
	doc_changed(s)
	set_status(s, "Layer removed.")
}

move_selected_layer :: proc(s: ^State, delta: int) {
	idx := s.selected_layer
	n := len(s.doc.layers)
	if idx < 0 || idx >= n do return
	target := idx + delta
	if target < 0 || target >= n do return
	push_undo(s)
	if !texsuite.doc_move_layer(&s.doc, idx, delta) do return
	s.selected_layer = target
	doc_changed(s)
	if delta > 0 {
		set_status(s, "Layer moved up.")
	} else {
		set_status(s, "Layer moved down.")
	}
}

set_layer_on :: proc(s: ^State, idx: int, on: bool) {
	if idx < 0 || idx >= len(s.doc.layers) do return
	if s.doc.layers[idx].on == on do return
	push_undo(s)
	s.doc.layers[idx].on = on
	doc_changed(s)
}

set_layer_blend :: proc(s: ^State, idx, blend_index: int) {
	if idx < 0 || idx >= len(s.doc.layers) do return
	mode := texsuite.Blend_Mode(blend_index)
	if s.doc.layers[idx].blend == mode do return
	push_undo(s)
	s.doc.layers[idx].blend = mode
	doc_changed(s)
}

update_layer_colour :: proc(s: ^State, idx: int, use_a: bool, new_linear, old_linear: [3]f32) {
	if idx < 0 || idx >= len(s.doc.layers) do return
	if new_linear == old_linear do return
	ensure_change_undo(s)
	col := linear_to_core_colour(new_linear)
	if use_a {
		s.doc.layers[idx].color_a = col
	} else {
		s.doc.layers[idx].color_b = col
	}
	doc_changed(s)
}

// ---------------------------------------------------------------------------
// Seed edit.

set_seed :: proc(s: ^State, new_seed: int) {
	seed := clamp(new_seed, 0, 999999)
	if u64(seed) == s.doc.seed do return
	ensure_change_undo(s)
	s.doc.seed = u64(seed)
	doc_changed(s)
}

// ---------------------------------------------------------------------------
// Saving and opening documents.

save_document :: proc(s: ^State, save_as: bool) {
	if save_as || s.current_path_len == 0 {
		request_dialog(s, .Save_Document, fmt.tprintf("%s.texlab", picture_name(s)))
		return
	}
	path := current_path_string(s)
	if path == "" {
		request_dialog(s, .Save_Document, fmt.tprintf("%s.texlab", picture_name(s)))
		return
	}
	if os.exists(path) {
		s.pending_doc_len = copy_text(s.pending_doc_buf[:], path)
		open_modal(s, .Confirm_Replace_Document)
	} else {
		save_doc_to(s, path, false)
	}
}

save_doc_to :: proc(s: ^State, path: string, overwrite: bool) {
	ok, msg := texsuite.save_doc(&s.doc, path, overwrite)
	if ok {
		s.current_path_len = copy_text(s.current_path_buf[:], path)
		mark_saved(s)
		text := fmt.bprintf(s.status_buf[:], "Saved %s", base_name(path))
		s.status_len = len(text)
		if s.pending_action != .None do execute_pending_after_save(s)
	} else {
		clear_pending_action(s)
		set_status(s, message_or(msg, "Could not save the file."))
	}
}

open_doc_path :: proc(s: ^State, path: string) {
	loaded, ok, msg := texsuite.load_doc(path)
	if !ok {
		set_status(s, message_or(msg, "Could not open the file."))
		return
	}
	replace_document(s, loaded)
	s.current_path_len = copy_text(s.current_path_buf[:], path)
	s.selected_palette = palette_index_of(s, s.current_colour)
	text := fmt.bprintf(s.status_buf[:], "Opened %s", base_name(path))
	s.status_len = len(text)
}

// ---------------------------------------------------------------------------
// Palette edits and palette files.

palette_add_current :: proc(s: ^State) {
	if palette_index_of(s, s.current_colour) >= 0 {
		s.selected_palette = palette_index_of(s, s.current_colour)
		set_status(s, "That colour is already in the palette.")
		return
	}
	if len(s.doc.palette) >= texsuite.MAX_PALETTE {
		set_status(s, "The palette is full.")
		return
	}
	push_undo(s)
	idx := texsuite.palette_add(&s.doc.palette, s.current_colour)
	if idx < 0 {
		set_status(s, "The palette is full.")
		return
	}
	s.selected_palette = idx
	doc_changed(s)
	set_status(s, "Colour added.")
}

palette_remove_selected :: proc(s: ^State) {
	idx := s.selected_palette
	if idx < 0 || idx >= len(s.doc.palette) do return
	push_undo(s)
	_ = texsuite.palette_remove(&s.doc.palette, idx)
	if len(s.doc.palette) == 0 {
		s.selected_palette = -1
	} else if idx >= len(s.doc.palette) {
		s.selected_palette = len(s.doc.palette) - 1
	}
	doc_changed(s)
	set_status(s, "Colour removed.")
}

set_use_palette :: proc(s: ^State, on: bool) {
	if s.doc.use_palette == on do return
	if on && len(s.doc.palette) == 0 {
		set_status(s, "The palette is empty")
		return
	}
	push_undo(s)
	s.doc.use_palette = on
	doc_changed(s)
	if on {
		set_status(s, "Using palette colours.")
	} else {
		set_status(s, "Palette colours off.")
	}
}

load_palette_path :: proc(s: ^State, path: string) {
	pal, ok, msg := texsuite.palette_load(path)
	if !ok {
		set_status(s, message_or(msg, "Could not load the palette."))
		return
	}
	push_undo(s)
	delete(s.doc.palette)
	s.doc.palette = pal
	s.selected_palette = -1
	s.palette_path_len = copy_text(s.palette_path_buf[:], path)
	doc_changed(s)
	text := fmt.bprintf(s.status_buf[:], "Loaded palette %s", base_name(path))
	s.status_len = len(text)
}

save_palette :: proc(s: ^State) {
	if len(s.doc.palette) == 0 {
		set_status(s, "The palette is empty")
		return
	}
	if s.palette_path_len == 0 {
		request_dialog(s, .Save_Palette, "palette.gpl")
		return
	}
	path := palette_path_string(s)
	if path == "" {
		request_dialog(s, .Save_Palette, "palette.gpl")
		return
	}
	if os.exists(path) {
		s.pending_palette_len = copy_text(s.pending_palette_buf[:], path)
		open_modal(s, .Confirm_Replace_Palette)
	} else {
		save_palette_to(s, path, false)
	}
}

save_palette_to :: proc(s: ^State, path: string, overwrite: bool) {
	if len(s.doc.palette) == 0 {
		set_status(s, "The palette is empty")
		return
	}
	ok, msg := texsuite.palette_save(path, s.doc.palette[:], overwrite)
	if ok {
		s.palette_path_len = copy_text(s.palette_path_buf[:], path)
		text := fmt.bprintf(s.status_buf[:], "Saved palette %s", base_name(path))
		s.status_len = len(text)
	} else {
		set_status(s, message_or(msg, "Could not save the palette."))
	}
}

// ---------------------------------------------------------------------------
// Export.

export_sizes_selected :: proc(s: ^State, out: ^[6]int) -> int {
	n := 0
	for i in 0 ..< len(EXPORT_SIZE_VALUES) {
		if s.export_sizes_on[i] {
			out[n] = EXPORT_SIZE_VALUES[i]
			n += 1
		}
	}
	return n
}

export_success_status :: proc(s: ^State, folder: string, file_count: int) {
	display_folder := folder if folder != "" else "."
	text := fmt.bprintf(s.status_buf[:], "Exported %d files to %s", file_count, display_folder)
	s.status_len = len(text)
}

try_export :: proc(s: ^State) {
	sizes: [6]int
	n := export_sizes_selected(s, &sizes)
	if n == 0 {
		set_status(s, "Pick at least one size")
		return
	}
	base := export_base_string(s)
	folder := export_folder_string(s)
	conflicts := texsuite.export_conflicts(folder, base, sizes[:n], s.doc.width, s.doc.height)
	has_conflict := len(conflicts) > 0
	for path in conflicts do delete(path)
	delete(conflicts)
	if has_conflict {
		s.pending_export_count = n
		for i in 0 ..< n do s.pending_export_sizes[i] = sizes[i]
		open_modal(s, .Confirm_Replace_Export)
		return
	}
	ok, msg := texsuite.export_all(&s.doc, folder, base, sizes[:n], overwrite=false)
	if ok {
		export_success_status(s, folder, n * 2)
		close_modal(s)
	} else {
		set_status(s, message_or(msg, "Could not export the files."))
	}
}

replace_export :: proc(s: ^State) {
	sizes: [6]int
	n := s.pending_export_count
	if n < 0 do n = 0
	n = min(n, len(EXPORT_SIZE_VALUES))
	for i in 0 ..< n do sizes[i] = s.pending_export_sizes[i]
	base := export_base_string(s)
	folder := export_folder_string(s)
	ok, msg := texsuite.export_all(&s.doc, folder, base, sizes[:n], overwrite=true)
	if ok {
		export_success_status(s, folder, n * 2)
		close_modal(s)
	} else {
		set_status(s, message_or(msg, "Could not export the files."))
		open_modal(s, .Export)
	}
}

// ---------------------------------------------------------------------------
// Overwrite confirmations.

confirm_replace :: proc(s: ^State) {
	switch s.modal {
	case .Confirm_Replace_Document:
		path := buf_string(s.pending_doc_buf[:], s.pending_doc_len)
		close_modal(s)
		save_doc_to(s, path, true)
	case .Confirm_Replace_Palette:
		path := buf_string(s.pending_palette_buf[:], s.pending_palette_len)
		close_modal(s)
		save_palette_to(s, path, true)
	case .Confirm_Replace_Export:
		replace_export(s)
	case .Confirm_Replace_Atlas:
		path := buf_string(s.pending_atlas_buf[:], s.pending_atlas_len)
		close_modal(s)
		save_atlas_to(s, path, true)
	case .Confirm_Replace_Atlas_Export:
		replace_atlas_export(s)
	case .Confirm_Replace_Shader:
		path := buf_string(s.pending_shader_buf[:], s.pending_shader_len)
		close_modal(s)
		shader_save_to(s, path, true)
	case .None, .Export, .Confirm_Unsaved, .New_Texture, .Export_Atlas:
	}
}

cancel_modal :: proc(s: ^State) {
	clear_pending_action(s)
	set_status(s, "Canceled")
	close_modal(s)
}

// ---------------------------------------------------------------------------
// Native dialog results, called by the main loop after polling the platform.

dialog_result :: proc(s: ^State, kind: Dialog_Kind, path: string, cancelled: bool, failure: string) {
	one: [1]string
	one[0] = path
	dialog_result_many(s, kind, one[:], cancelled, failure)
}

dialog_result_many :: proc(s: ^State, kind: Dialog_Kind, paths: []string, cancelled: bool, failure: string, left_out := 0) {
	s.dialog_pending = false
	s.native_pending = false
	s.native_kind = .None
	if failure != "" {
		clear_pending_action(s)
		set_status(s, failure)
		return
	}
	if cancelled {
		clear_pending_action(s)
		set_status(s, "Canceled")
		return
	}
	path := ""
	if len(paths) > 0 do path = paths[0]
	switch kind {
	case .None:
		return
	case .Open_Document:
		if len(path) > PATH_CAP {
			set_status(s, "The path is too long.")
			return
		}
		open_doc_path(s, path)
	case .Save_Document:
		if len(path) == 0 {
			clear_pending_action(s)
			set_status(s, "Canceled")
			return
		}
		if len(path) > PATH_CAP {
			clear_pending_action(s)
			set_status(s, "The path is too long.")
			return
		}
		if os.exists(path) {
			s.pending_doc_len = copy_text(s.pending_doc_buf[:], path)
			open_modal(s, .Confirm_Replace_Document)
		} else {
			save_doc_to(s, path, false)
		}
	case .Load_Palette:
		if len(path) > PATH_CAP {
			set_status(s, "The path is too long.")
			return
		}
		load_palette_path(s, path)
	case .Save_Palette:
		if len(path) == 0 {
			set_status(s, "Canceled")
			return
		}
		if len(path) > PATH_CAP {
			set_status(s, "The path is too long.")
			return
		}
		if len(s.doc.palette) == 0 {
			set_status(s, "The palette is empty")
			return
		}
		if os.exists(path) {
			s.pending_palette_len = copy_text(s.pending_palette_buf[:], path)
			open_modal(s, .Confirm_Replace_Palette)
		} else {
			save_palette_to(s, path, false)
		}
	case .Export_Folder:
		if len(path) > EXPORT_FOLDER_CAP {
			set_status(s, "The folder path is too long.")
			return
		}
		s.export_folder_len = copy_text(s.export_folder_buf[:], path)
		set_status(s, "Folder set.")
	case .Add_Pictures:
		add_pictures_from_paths(s, paths, left_out)
	case .Open_Atlas:
		if len(path) > PATH_CAP {
			set_status(s, "The path is too long.")
			return
		}
		open_atlas_path(s, path)
	case .Save_Atlas:
		if len(path) == 0 {
			clear_pending_action(s)
			set_status(s, "Canceled")
			return
		}
		if len(path) > PATH_CAP {
			clear_pending_action(s)
			set_status(s, "The path is too long.")
			return
		}
		if os.exists(path) {
			s.pending_atlas_len = copy_text(s.pending_atlas_buf[:], path)
			open_modal(s, .Confirm_Replace_Atlas)
		} else {
			save_atlas_to(s, path, false)
		}
	case .Atlas_Export_Folder:
		if len(path) > EXPORT_FOLDER_CAP {
			set_status(s, "The folder path is too long.")
			return
		}
		s.atlas_export_folder_len = copy_text(s.atlas_export_folder_buf[:], path)
		set_status(s, "Folder set.")
	case .Open_Shader:
		if len(path) > PATH_CAP {
			set_status(s, "The path is too long.")
			return
		}
		shader_open_path(s, path)
	case .Save_Shader:
		if len(path) == 0 {
			clear_pending_action(s)
			set_status(s, "Canceled")
			return
		}
		if len(path) > PATH_CAP {
			clear_pending_action(s)
			set_status(s, "The path is too long.")
			return
		}
		if os.exists(path) {
			s.pending_shader_len = copy_text(s.pending_shader_buf[:], path)
			open_modal(s, .Confirm_Replace_Shader)
		} else {
			shader_save_to(s, path, false)
		}
	}
}
