// SPDX-License-Identifier: GPL-2.0-or-later
// What the texture suite's window tells the program that shows it, and takes from it.
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:texsuite"
import suitewindow "src:texsuite/window"
import "src:ui"

@(private = "file")
Bench :: struct {
	s:  suitewindow.State,
	fb: []u32,
}

@(private = "file")
bench_make :: proc() -> ^Bench {
	b := new(Bench)
	b.s = suitewindow.state_init()
	b.fb = make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	return b
}

@(private = "file")
bench_free :: proc(b: ^Bench) {
	suitewindow.state_destroy(&b.s)
	delete(b.fb)
	free(b)
}

@(private = "file")
step :: proc(b: ^Bench, input := suitewindow.Input{mouse_x = -9, mouse_y = -9}, now := f32(0)) -> bool {
	return suitewindow.frame(&b.s, input, b.fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, now)
}

@(private = "file")
click :: proc(b: ^Bench, r: ui.Rect) -> bool {
	x, y := f32(r.x + r.w / 2), f32(r.y + r.h / 2)
	first := step(b, {mouse_x = x, mouse_y = y, pressed = true, held = true})
	return step(b, {mouse_x = x, mouse_y = y, released = true}) || first
}

// One dab of the tool in use, at a pixel of the texture.
@(private = "file")
dab :: proc(b: ^Bench, px, py: int) {
	ox, oy := suitewindow.canvas_origin(&b.s)
	z := b.s.zoom
	click(b, {ox + px * z, oy + py * z, z, z})
}

// Every pixel another colour, all of them opaque.
@(private = "file")
test_picture :: proc(w, h: int) -> []u8 {
	out := make([]u8, w * h * 4, context.temp_allocator)
	for i in 0 ..< w * h do out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = u8(i), u8(i >> 8), u8(i * 7), 255
	return out
}

@(test)
suite_buttons_leave_a_request_for_the_host :: proc(t: ^testing.T) {
	b := bench_make()
	defer bench_free(b)
	kept := fmt.tprintf("the host's own text %d", 7)
	use, add := suitewindow.USE_ON_SELECTED_RECT, suitewindow.ADD_TO_LIBRARY_RECT

	click(b, use)
	request, _ := suitewindow.take_picture_request(&b.s)
	testing.expect_value(t, request, suitewindow.Picture_Request.None)
	testing.expect_value(t, b.s.ctx.tooltip_text, "Select an object in the scene first")

	suitewindow.set_selected(&b.s, true)
	testing.expect(t, suitewindow.needs_redraw(&b.s), "a new selection redraws the button")
	click(b, use)
	picture: suitewindow.Picture
	request, picture = suitewindow.take_picture_request(&b.s)
	testing.expect_value(t, request, suitewindow.Picture_Request.Use_On_Selected)
	want := texsuite.render(&b.s.doc)
	defer delete(want)
	testing.expect(t, picture.width == 64 && picture.height == 64 && slice.equal(picture.pixels, want), "the finished picture comes along")
	testing.expect_value(t, picture.name, "texture")
	request, _ = suitewindow.take_picture_request(&b.s)
	testing.expect_value(t, request, suitewindow.Picture_Request.None)

	b.s.current_path_len = copy(b.s.current_path_buf[:], "some/folder/old.wall.texlab")
	click(b, add)
	request, picture = suitewindow.take_picture_request(&b.s)
	testing.expect_value(t, request, suitewindow.Picture_Request.Add_To_Library)
	testing.expect_value(t, picture.name, "old.wall")

	suitewindow.show_message(&b.s, "Added to the library")
	testing.expect(t, suitewindow.needs_redraw(&b.s), "a message is drawn")
	testing.expect_value(t, suitewindow.status_string(&b.s), "Added to the library")
	testing.expect_value(t, kept, "the host's own text 7")
}

@(test)
suite_picture_version_goes_up_only_with_the_picture :: proc(t: ^testing.T) {
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	step(b)
	last := suitewindow.picture_version(s)
	step(b)
	testing.expect_value(t, suitewindow.picture_version(s), last)

	s.add_kind = .Paint
	suitewindow.add_layer_action(s)   // an empty layer: the picture stays
	testing.expect_value(t, suitewindow.picture_version(s), last)

	dab(b, 10, 10)
	painted := suitewindow.picture_version(s)
	testing.expect(t, painted > last, "a stroke")
	suitewindow.do_undo(s, &s.ctx)
	undone := suitewindow.picture_version(s)
	testing.expect(t, undone > painted, "its undo")
	suitewindow.set_seed(s, 99)
	seeded := suitewindow.picture_version(s)
	testing.expect(t, seeded > undone, "a setting")
	suitewindow.create_new_document(s, 32, 64)
	testing.expect(t, suitewindow.picture_version(s) > seeded, "another texture")
}

@(test)
suite_opens_a_picture_as_a_painted_layer :: proc(t: ^testing.T) {
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	s.mode = .Atlas
	pixels := test_picture(48, 20)
	ok, message := suitewindow.open_picture(s, 48, 20, pixels, "textures/wall.png")
	testing.expect(t, ok, message)
	testing.expect(t, suitewindow.needs_redraw(s))
	testing.expect_value(t, s.mode, suitewindow.Mode.Texture)
	testing.expect_value(t, len(s.doc.layers), 1)
	testing.expect_value(t, s.doc.layers[0].kind, texsuite.Layer_Kind.Paint)
	picture := suitewindow.finished_picture(s)
	testing.expect(t, picture.width == 48 && picture.height == 20 && slice.equal(picture.pixels, pixels), "the same picture comes out")
	testing.expect_value(t, picture.name, "wall")
	testing.expect(t, !s.dirty)
	suitewindow.save_document(s, false)
	_, name, _ := suitewindow.dialog_request(s)
	testing.expect_value(t, name, "wall.texlab")
	ok, message = suitewindow.open_picture(s, 48, 20, pixels, "later")
	testing.expect(t, !ok && message != "", "not while a file dialog is open")
	suitewindow.dialog_result(s, .Save_Document, "", true, "")

	LIMIT :: texsuite.MAX_TEXTURE_SIZE
	ok, message = suitewindow.open_picture(s, LIMIT, LIMIT, test_picture(LIMIT, LIMIT), "largest")
	testing.expect(t, ok, message)
	ok, message = suitewindow.open_picture(s, LIMIT + 1, 4, test_picture(LIMIT + 1, 4), "wide")
	testing.expect(t, !ok && strings.contains(message, "1025 x 4") && strings.contains(message, "1024 x 1024"), message)
	ok, _ = suitewindow.open_picture(s, 8, 8, pixels, "short")
	testing.expect(t, !ok, "a size that does not match the pixels")
	testing.expect_value(t, suitewindow.picture_name(s), "largest")
}

@(test)
suite_open_picture_asks_about_unsaved_changes :: proc(t: ^testing.T) {
	dir := suite_temp_dir("open_picture")
	defer suite_temp_cleanup(dir)
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	pixels := test_picture(16, 16)
	dirty_seed :: proc(s: ^suitewindow.State, seed: int) {
		suitewindow.set_seed(s, seed)
		s.drag_undo_active = false
	}

	dirty_seed(s, 5)
	ok, _ := suitewindow.open_picture(s, 16, 16, pixels, "wall")
	testing.expect(t, ok && s.modal == .Confirm_Unsaved && s.doc.width == 64, "the question comes first")
	again, _ := suitewindow.open_picture(s, 16, 16, pixels, "other")
	testing.expect(t, !again, "not over an open question")
	click(b, suitewindow.UNSAVED_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.doc.width == 64 && s.doc.seed == 5 && s.dirty, "Cancel keeps the texture")
	testing.expect(t, s.pending_picture.layers == nil, "Cancel lets the picture go")

	suitewindow.open_picture(s, 16, 16, pixels, "wall")
	click(b, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, s.doc.width == 16 && !s.dirty && slice.equal(suitewindow.finished_picture(s).pixels, pixels), "Don't save opens it")

	dirty_seed(s, 6)
	suitewindow.open_picture(s, 16, 16, pixels, "second")
	click(b, suitewindow.UNSAVED_SAVE_RECT)
	kind, _, serial := suitewindow.dialog_request(s)
	testing.expect_value(t, kind, suitewindow.Dialog_Kind.Save_Document)
	suitewindow.dialog_request_ack(s, serial)
	path := fmt.tprintf("%s/kept.texlab", dir)
	suitewindow.dialog_result(s, .Save_Document, path, false, "")
	testing.expect(t, os.exists(path), "Save writes the old texture")
	testing.expect_value(t, suitewindow.picture_name(s), "second")
	testing.expect_value(t, s.current_path_len, 0)
	saved, loaded, _ := texsuite.load_doc(path)
	defer texsuite.doc_destroy(&saved)
	testing.expect(t, loaded && saved.seed == 6)
}

@(test)
suite_shows_where_a_stroke_lands_and_undo_takes_it_back :: proc(t: ^testing.T) {
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	// A stroke with each tool, from the state as it is: it lands where the note said, and one undo
	// brings back every layer and pixel.
	check :: proc(t: ^testing.T, b: ^Bench, want_note: string, want_layer, want_count: int) {
		s := &b.s
		chosen := s.selected_layer
		for tool in ([]suitewindow.Tool{.Brush, .Eraser, .Fill}) {
			s.tool, s.selected_layer = tool, chosen
			step(b)
			note, tip := suitewindow.paint_note(s)
			testing.expectf(t, note == want_note && tip != "", "%v: the note is %q", tool, note)
			before := texsuite.doc_clone(&s.doc)
			defer texsuite.doc_destroy(&before)
			undos := texsuite.history_undo_count(&s.history)
			dab(b, 9, 9)
			testing.expectf(t, len(s.doc.layers) == want_count, "%v: %d layers", tool, len(s.doc.layers))
			if want_layer < 0 {
				testing.expectf(t, suitewindow.doc_equal(&s.doc, &before) && texsuite.history_undo_count(&s.history) == undos, "%v: nothing is painted", tool)
				continue
			}
			testing.expectf(t, s.selected_layer == want_layer, "%v: landed on layer %d", tool, s.selected_layer)
			if tool != .Eraser {
				at := (9 * s.doc.width + 9) * 4
				testing.expectf(t, slice.equal(s.doc.layers[want_layer].pixels[at:][:3], s.current_colour[:]), "%v: the colour is on layer %d", tool, want_layer)
			}
			testing.expectf(t, texsuite.history_undo_count(&s.history) == undos + 1, "%v: one undo step", tool)
			suitewindow.do_undo(s, &s.ctx)
			testing.expectf(t, suitewindow.doc_equal(&s.doc, &before), "%v: undo brings back the exact layers", tool)
		}
		s.tool, s.selected_layer = .Brush, chosen
	}

	s.selected_layer = 1
	check(t, b, "Makes a new layer", 4, 5)

	s.add_kind = .Paint
	suitewindow.add_layer_action(s)
	dab(b, 20, 20)
	check(t, b, "Paints on this layer", 4, 5)
	s.selected_layer = 1
	check(t, b, "Paints on marked layer", 4, 5)

	s.tool = .Pick
	note, _ := suitewindow.paint_note(s)
	testing.expect_value(t, note, "")

	suitewindow.create_new_document(s, 32, 32)
	for len(s.doc.layers) < texsuite.MAX_LAYERS do texsuite.doc_add_layer(&s.doc, .Flat)
	check(t, b, "No room for a layer", -1, texsuite.MAX_LAYERS)
}

@(test)
suite_labels_keep_their_letters_in_every_look :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	old := ui.current_palette()
	defer ui.set_palette(old)
	for look, i in ui.LOOKS {
		ui.set_palette(i)
		b := bench_make()
		defer bench_free(b)
		s := &b.s
		s.tool = .Pick
		for mode in suitewindow.Mode {
			s.mode = mode
			for kind in texsuite.Layer_Kind {
				if mode == .Texture do s.doc.layers[s.selected_layer].kind = kind
				step(b)
				testing.expectf(t, s.ctx.labels_cut == 0, "%s, %v, %v: %q is cut", look.name, mode, kind, s.ctx.label_cut)
				s.ctx.labels_cut = 0
			}
		}
		for modal in suitewindow.Modal_Kind {
			if modal == .None do continue
			suitewindow.open_modal(s, modal)
			step(b)
			testing.expectf(t, s.modal_ctx.labels_cut == 0, "%s, %v: %q is cut", look.name, modal, s.modal_ctx.label_cut)
			s.modal_ctx.labels_cut = 0
			suitewindow.close_modal(s)
		}
		s.mode, s.tool = .Texture, .Brush
		for note in ([]string{"No room for a layer", "Paints on marked layer"}) {
			testing.expectf(t, ui.text_width(note) <= suitewindow.PAINT_NOTE_RECT.w, "%q fits by the tools", note)
		}
	}
}

@(test)
suite_close_is_told_to_the_host_once :: proc(t: ^testing.T) {
	b := bench_make()
	defer bench_free(b)
	s := &b.s
	quit := suitewindow.Input{mouse_x = -9, mouse_y = -9, quit = true}
	testing.expect(t, step(b, quit), "nothing to save: it closes")
	testing.expect(t, !step(b), "told once")

	suitewindow.set_seed(s, 77)
	testing.expect(t, !step(b, quit) && s.modal == .Confirm_Unsaved, "it asks first")
	testing.expect(t, !click(b, suitewindow.UNSAVED_CANCEL_RECT) && s.modal == .None, "Cancel stays open")
	step(b, quit)
	testing.expect(t, click(b, suitewindow.UNSAVED_DONT_SAVE_RECT), "Don't save closes")
	testing.expect(t, !step(b), "told once")
}
