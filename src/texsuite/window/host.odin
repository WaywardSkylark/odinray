// SPDX-License-Identifier: GPL-2.0-or-later
// What the program that shows this window calls, beside frame, needs_redraw and the dialog requests.
//
// frame returns true, once, when the window may close: the questions about unsaved changes are
// answered. What was not saved is still in the state, so destroy it, or the next close asks again.
package suitewindow

import "core:fmt"
import "src:texsuite"

Picture_Request :: enum {
	None,
	Use_On_Selected,
	Add_To_Library,
	Into_Package,
}

// A finished picture: RGBA rows, top first. The pixels and the name are lent until the next call
// into this package.
Picture :: struct {
	width, height: int,
	pixels:        []u8,
	name:          string,
}

// The button pressed since the last call, with the picture to use; ask after each frame.
take_picture_request :: proc(s: ^State) -> (request: Picture_Request, picture: Picture) {
	request = s.picture_request
	if request == .None do return
	if !picture_done(s) do return .None, {} // a large picture still being drawn: the button waits for it
	s.picture_request = .None
	return request, finished_picture(s)
}

finished_picture :: proc(s: ^State) -> Picture {
	ensure_cache(s)
	return {s.doc.width, s.doc.height, s.cached, picture_name(s)}
}

// Whether nothing of the picture waits to be drawn: a large one takes a few frames after a change.
picture_done :: proc(s: ^State) -> bool { return s.cache_valid || draws_whole(s) }

// Goes up whenever the finished picture changes, also when another texture is opened. A large
// picture that is redrawn over several frames counts once it is finished.
picture_version :: proc(s: ^State) -> u64 {
	if draws_whole(s) do ensure_cache(s)
	return s.picture_version
}

// Goes up when another texture is opened or a new one made.
texture_number :: proc(s: ^State) -> u64 { return s.texture_number }

// The texture that was open before this one; the caller owns it.
take_replaced :: proc(s: ^State) -> texsuite.Document {
	defer s.replaced = {}
	return s.replaced
}

// The open texture, for when the window goes; the caller owns it. Only state_destroy may follow.
take_document :: proc(s: ^State) -> texsuite.Document {
	defer s.doc = {}
	return s.doc
}

// Whether a picture or texture waits for the answer about unsaved changes.
picture_waiting :: proc(s: ^State) -> bool { return s.pending_picture.layers != nil }

// Whether closing would ask, and whether a question or file dialog is open.
has_unsaved :: proc(s: ^State) -> bool { return texture_unsaved(s) || s.atlas_dirty || s.shader_dirty }
texture_unsaved :: proc(s: ^State) -> bool { return s.dirty && !s.texture_kept }
is_asking :: proc(s: ^State) -> bool { return s.modal != .None || s.native_pending || s.dialog_pending }

// Whether only a file dialog keeps the window busy.
dialog_out :: proc(s: ^State) -> bool { return s.modal == .None && (s.native_pending || s.dialog_pending) }

// Whether the open texture is safe without a file; tell it before opening another or closing.
set_texture_kept :: proc(s: ^State, kept: bool) { s.texture_kept = kept }

// Whether the host has something selected that can take a picture.
set_selected :: proc(s: ^State, selected: bool) {
	if s.host_selected == selected do return
	s.host_selected = selected
	s.host_changed = true
}

// Shows a message in the status line.
show_message :: proc(s: ^State, text: string) {
	set_status(s, text)
	s.host_changed = true
}

// The open texture's name: its file's without the ending, or the picture's it was made from.
picture_name :: proc(s: ^State) -> string {
	if s.current_path_len > 0 do return file_stem(current_path_string(s))
	if s.picture_name_len > 0 do return buf_string(s.picture_name_buf[:], s.picture_name_len)
	return "texture"
}

file_stem :: proc(path: string) -> string {
	base := base_name(path)
	#reverse for ch, i in base do if ch == '.' && i > 0 do return base[:i]
	return base if base != "" else "texture"
}

// Opens a picture (RGBA rows, top first; copied) as a new texture with the picture as a painted
// layer, see-through pixels and all. Unsaved changes are asked about first, so the texture may come
// a few frames later.
open_picture :: proc(s: ^State, width, height: int, rgba: []u8, name: string) -> (ok: bool, message: string) {
	LIMIT :: texsuite.MAX_TEXTURE_SIZE
	if width < 1 || height < 1 || len(rgba) != width * height * 4 do return false, "The picture cannot be read."
	if width > LIMIT || height > LIMIT {
		return false, fmt.tprintf("The picture is %d x %d; the Texture suite takes up to %d x %d.", width, height, LIMIT, LIMIT)
	}
	doc := texsuite.doc_init(width, height, 1)
	doc.see_through = true
	texsuite.doc_add_layer(&doc, .Paint)
	copy(doc.layers[0].pixels, rgba)
	for colour in DEFAULT_PALETTE do append(&doc.palette, colour)
	return open_document(s, doc, name)
}

// The same for a texture with its layers, which is taken over, also when it is refused.
open_document :: proc(s: ^State, doc: texsuite.Document, name: string) -> (ok: bool, message: string) {
	doc := doc
	if s.modal != .None || s.native_pending || s.dialog_pending {
		texsuite.doc_destroy(&doc)
		return false, "Answer the question in the Texture suite first."
	}
	texsuite.doc_destroy(&s.pending_picture)
	s.pending_picture = doc
	s.pending_picture_name_len = copy_text(s.pending_picture_buf[:], file_stem(name))
	s.host_changed = true
	if texture_unsaved(s) {
		s.pending_action = .Open_Picture
		s.unsaved_mode = .Texture
		open_modal(s, .Confirm_Unsaved)
		return true, ""
	}
	show_picture(s, take_pending_picture(s))
	return true, ""
}

@(private)
take_pending_picture :: proc(s: ^State) -> texsuite.Document {
	defer s.pending_picture = {}
	return s.pending_picture
}

@(private)
show_picture :: proc(s: ^State, picture: texsuite.Document) {
	shader_commit_active_edit(s)
	s.mode = .Texture
	replace_document(s, picture)
	s.picture_name_len = copy_text(s.picture_name_buf[:], buf_string(s.pending_picture_buf[:], s.pending_picture_name_len))
	text := fmt.bprintf(s.status_buf[:], "Opened %s", picture_name(s))
	s.status_len = len(text)
}
