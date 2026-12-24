// SPDX-License-Identifier: GPL-2.0-or-later
// Window logic tests that run headlessly: the pure app package draws into a framebuffer
// and handles synthetic pointer and keyboard input without opening an SDL window.
package tests

import "core:fmt"
import "core:image/png"
import "core:image/tga"
import "core:os"
import "core:slice"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"
import "src:ui"

@(private = "file")
rect_center :: proc(r: ui.Rect) -> (x, y: int) {
	return r.x + r.w / 2, r.y + r.h / 2
}

@(private = "file")
app_frame :: proc(s: ^suitewindow.State, fb: []u32, input: suitewindow.Input) -> bool {
	return suitewindow.frame(s, input, fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, 0.016)
}

@(private = "file")
app_click_at :: proc(s: ^suitewindow.State, fb: []u32, x, y: int) -> bool {
	mx := f32(x) + 0.5
	my := f32(y) + 0.5
	first := app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, pressed = true, held = true})
	second := app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, released = true})
	return first || second
}

@(private = "file")
app_click :: proc(s: ^suitewindow.State, fb: []u32, x, y: int) {
	_ = app_click_at(s, fb, x, y)
}

@(private = "file")
app_click_rect :: proc(s: ^suitewindow.State, fb: []u32, r: ui.Rect) -> bool {
	x, y := rect_center(r)
	return app_click_at(s, fb, x, y)
}

@(private = "file")
app_make_dirty :: proc(s: ^suitewindow.State) {
	s.doc.seed += 1
	suitewindow.doc_changed(s)
}

@(private = "file")
app_paint_dab :: proc(s: ^suitewindow.State, fb: []u32) {
	_ = app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	ox, oy := suitewindow.canvas_origin(s)
	z := s.zoom
	app_click(s, fb, ox + 5 * z + z / 2, oy + 5 * z + z / 2)
}

@(private = "file")
write_artifacts_if_requested :: proc(t: ^testing.T) {
	shots := os.get_env("TEXSUITE_SHOTS", context.temp_allocator)
	if len(shots) == 0 do return
	_ = os.make_directory_all(shots)
	if !testing.expectf(t, os.is_dir(shots), "could not create TEXSUITE_SHOTS directory %q", shots) do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	start_sizes := [1]int{64}
	ok64, msg64 := texsuite.export_all(&s.doc, shots, "start", start_sizes[:], true)
	testing.expectf(t, ok64, "could not write the start artifact: %s", msg64)
	big_sizes := [1]int{256}
	ok256, msg256 := texsuite.export_all(&s.doc, shots, "export256", big_sizes[:], true)
	testing.expectf(t, ok256, "could not write the 256 artifact: %s", msg256)
}

@(test)
window_frames_draw_and_labels_fit :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	neutral := suitewindow.Input{mouse_x = -10, mouse_y = -10}
	testing.expect(t, !app_frame(&s, fb, neutral), "a plain frame does not quit")
	testing.expectf(t, s.ctx.labels_cut == 0, "a button or toggle label is clipped: %q", s.ctx.label_cut)
	testing.expect(t, len(s.doc.layers) == 4, "starter document has four layers")
	testing.expect(t, !s.dirty, "a new document is clean")

	// The drawing is not blank: several colours appear in the framebuffer.
	first := fb[0]
	different := 0
	for px in fb {
		if px != first do different += 1
	}
	testing.expectf(t, different > 10000, "only %d pixels differ from the background: the window did not draw", different)

	// Quit input asks the loop to stop.
	testing.expect(t, app_frame(&s, fb, suitewindow.Input{quit = true}), "quit input stops the loop")
}

@(test)
window_modal_and_pointer_controls_draw_without_clipped_labels :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	// Click Export... in the top bar and check the export modal opens with readable labels.
	app_click_rect(&s, fb, suitewindow.TOP_EXPORT_RECT)
	testing.expectf(t, s.modal == .Export, "Export button opened modal %v", s.modal)
	neutral := suitewindow.Input{mouse_x = -10, mouse_y = -10}
	_ = app_frame(&s, fb, neutral)
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "export modal clips a label: %q", s.modal_ctx.label_cut)

	// A frame with the export modal open still blocks the canvas.
	testing.expect(t, s.modal == .Export, "modal stays open until canceled")
	app_click(&s, fb, 636, 338)   // Cancel
	testing.expectf(t, s.modal == .None, "Cancel closed the modal, got %v", s.modal)

	// Color picker and dropdown overlays draw without clipped labels or crashes.
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = 30, mouse_y = 180, pressed = true, held = true})
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = 30, mouse_y = 180, released = true})
	_ = app_frame(&s, fb, neutral)
	testing.expectf(t, s.ctx.labels_cut == 0, "open dropdown clips a label: %q", s.ctx.label_cut)
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, leave = true})
	_ = app_frame(&s, fb, neutral)
}

@(test)
window_brush_auto_paint_layer_and_undo_redo :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	ox, oy := suitewindow.canvas_origin(&s)
	z := s.zoom
	sx := ox + 5 * z + z / 2
	sy := oy + 5 * z + z / 2

	app_click(&s, fb, sx, sy)
	testing.expectf(t, len(s.doc.layers) == 5, "brush should add one painted layer, got %d", len(s.doc.layers))
	testing.expectf(t, s.doc.layers[s.selected_layer].kind == .Paint, "painted layer selected")
	paint_idx := texsuite.doc_find_paint(&s.doc)
	if testing.expect(t, paint_idx >= 0, "a painted layer exists") {
		pixels := s.doc.layers[paint_idx].pixels
		i := (5 * s.doc.width + 5) * 4
		got := [4]u8{pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]}
		want := [4]u8{s.current_colour[0], s.current_colour[1], s.current_colour[2], 255}
		testing.expectf(t, got == want, "brushed pixel is %v, expected %v", got, want)
	}

	// Ctrl+Z removes the auto-created layer and stroke; Ctrl+Y brings both back.
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, undo = true})
	testing.expectf(t, len(s.doc.layers) == 4, "undo should restore 4 layers, got %d", len(s.doc.layers))
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, redo = true})
	testing.expectf(t, len(s.doc.layers) == 5, "redo should restore 5 layers, got %d", len(s.doc.layers))
	redone_idx := texsuite.doc_find_paint(&s.doc)
	if testing.expect(t, redone_idx >= 0, "redo restored the painted layer") {
		pixels := s.doc.layers[redone_idx].pixels
		i := (5 * s.doc.width + 5) * 4
		testing.expectf(t, pixels[i + 3] == 255, "redone stroke still paints pixel 5,5")
	}
}

@(test)
window_save_asks_before_replacing_a_file :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	dir := suite_temp_dir("app_save_confirm")
	defer suite_temp_cleanup(dir)
	path := fmt.aprintf("%s/existing.texlab", dir)
	defer delete(path)
	testing.expect(t, suite_write_text(path, "old contents"), "write existing file")

	// A Save dialog result pointing at an existing file must ask, not write.
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, path, cancelled = false, failure = "")
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	testing.expectf(t, s.modal == .Confirm_Replace_Document, "expected overwrite confirmation, got %v", s.modal)
	old_bytes, _ := os.read_entire_file(path, context.allocator)
	testing.expect(t, string(old_bytes) == "old contents", "file is untouched before the answer")
	delete(old_bytes)

	// Cancel keeps the old file and shuts the modal.
	app_click(&s, fb, 556, 323)
	testing.expectf(t, s.modal == .None, "Cancel closes the confirm modal, got %v", s.modal)
	old_bytes, _ = os.read_entire_file(path, context.allocator)
	testing.expect(t, string(old_bytes) == "old contents", "Cancel leaves the file untouched")
	delete(old_bytes)

	// Replace writes the document.
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, path, cancelled = false, failure = "")
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	testing.expect(t, s.modal == .Confirm_Replace_Document, "confirmation shows again")
	app_click(&s, fb, 404, 323)
	testing.expectf(t, s.modal == .None, "Replace closes the confirm modal, got %v", s.modal)
	loaded, load_ok, load_msg := texsuite.load_doc(path)
	testing.expectf(t, load_ok, "Replace wrote a valid document: %s", load_msg)
	testing.expectf(t, loaded.seed == s.doc.seed && len(loaded.layers) == len(s.doc.layers), "saved document matches")
	texsuite.doc_destroy(&loaded)
}

@(test)
window_export_writes_files_and_asks_on_conflicts :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	dir := suite_temp_dir("app_export")
	defer suite_temp_cleanup(dir)
	copy(s.export_folder_buf[:], transmute([]u8)dir)
	s.export_folder_len = len(dir)
	s.export_sizes_on = [6]bool{false, true, false, false, false, false}   // 64 only

	png_path := fmt.aprintf("%s/texture-64x64.png", dir)
	defer delete(png_path)
	tga_path := fmt.aprintf("%s/texture-64x64.tga", dir)
	defer delete(tga_path)

	// Open Export..., click Export: two files are written and the modal closes.
	app_click_rect(&s, fb, suitewindow.TOP_EXPORT_RECT)
	testing.expectf(t, s.modal == .Export, "export modal opened, got %v", s.modal)
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	app_click(&s, fb, 508, 338)
	testing.expectf(t, s.modal == .None, "successful export closes modal, got %v", s.modal)
	testing.expect(t, os.exists(png_path) && os.exists(tga_path), "PNG and TGA were written")

	// Put an old file in place: Export asks first, and Cancel keeps it.
	testing.expect(t, suite_write_text(png_path, "old png"), "replace png with marker")
	app_click_rect(&s, fb, suitewindow.TOP_EXPORT_RECT)
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	app_click(&s, fb, 508, 338)
	testing.expectf(t, s.modal == .Confirm_Replace_Export, "conflict shows overwrite confirmation, got %v", s.modal)
	old_png, _ := os.read_entire_file(png_path, context.allocator)
	testing.expect(t, string(old_png) == "old png", "existing file is untouched before the answer")
	delete(old_png)
	app_click(&s, fb, 556, 323)   // Cancel
	testing.expectf(t, s.modal == .None, "Cancel closes the export confirm, got %v", s.modal)
	old_png, _ = os.read_entire_file(png_path, context.allocator)
	testing.expect(t, string(old_png) == "old png", "Cancel keeps the existing file")
	delete(old_png)

	// Again and Replace: the file is overwritten with a real PNG.
	app_click_rect(&s, fb, suitewindow.TOP_EXPORT_RECT)
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	app_click(&s, fb, 508, 338)
	testing.expect(t, s.modal == .Confirm_Replace_Export, "confirmation shows again")
	app_click(&s, fb, 404, 323)   // Replace
	testing.expectf(t, s.modal == .None, "Replace closes the export confirm, got %v", s.modal)
	new_png, _ := os.read_entire_file(png_path, context.allocator)
	defer delete(new_png)
	testing.expect(t, len(new_png) > 8 && new_png[0] == 0x89 && new_png[1] == 'P', "replaced PNG has a PNG header")
}

@(test)
window_env_gated_artifacts_when_requested :: proc(t: ^testing.T) {
	write_artifacts_if_requested(t)
}

@(test)
window_quit_prompts_when_dirty_and_clean_quits_at_once :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	clean_quit := app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, clean_quit, "clean quit returns true immediately")
	testing.expect(t, s.modal == .None && s.pending_action == .None && !s.quit_requested,
		"clean quit does not open a modal")

	app_make_dirty(&s)
	snapshot := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&snapshot)
	quit_while_dirty := app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, !quit_while_dirty, "dirty quit frame does not stop immediately")
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit && s.dirty,
		"dirty quit opens Confirm_Unsaved with pending Quit")
	testing.expect(t, suite_document_equal(&s.doc, &snapshot), "dirty quit leaves the document unchanged")

	cancel_result := app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT)
	testing.expect(t, !cancel_result, "Cancel does not quit")
	testing.expect(t, s.modal == .None && s.pending_action == .None && !s.quit_requested && s.dirty,
		"Cancel closes the prompt, stays open and keeps the document dirty")
	testing.expect(t, suite_document_equal(&s.doc, &snapshot), "Cancel leaves the document unchanged")

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit, "quit prompts again")
	dont_save_result := app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, dont_save_result, "Don't save lets the quit frame return true")
	testing.expect(t, s.modal == .None, "Don't save closes the modal")
}

@(test)
window_unsaved_open_cancel_and_dont_save_request_open_dialog :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	app_make_dirty(&s)

	open_frame_result := app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, open = true})
	testing.expect(t, !open_frame_result, "dirty open frame does not quit")
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open,
		"input.open on a dirty document prompts with pending Open")
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "no dialog is requested before the prompt is answered")

	_ = app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.dirty && !s.quit_requested,
		"Cancel keeps the dirty document open")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "Cancel does not request an Open dialog")

	open_click_result := app_click_rect(&s, fb, suitewindow.TOP_OPEN_RECT)
	testing.expect(t, !open_click_result, "Open button on a dirty document does not quit")
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open,
		"Open button on a dirty document prompts with pending Open")
	dont_save_result := app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, !dont_save_result, "Don't save for Open does not quit")
	testing.expect(t, s.modal == .None && s.pending_action == .None, "Don't save closes the prompt")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Document, "Don't save for Open requests Open_Document, got %v", kind)
}

@(test)
window_unsaved_open_save_dialog_cancel_or_failure_stays_dirty :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	dir := suite_temp_dir("app_missing_folder")
	defer suite_temp_cleanup(dir)
	app_make_dirty(&s)

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, open = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open, "dirty open prompt is open")
	_ = app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	testing.expect(t, s.modal == .None, "Save from the prompt closes the unsaved modal")
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Document, "Save with no current path requests Save_Document, got %v", kind)

	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, "", cancelled = true, failure = "")
	testing.expect(t, !s.quit_requested, "cancelled Save_Document does not quit")
	testing.expect(t, s.dirty, "cancelled Save_Document keeps the document dirty")
	testing.expect(t, s.modal == .None && s.pending_action == .None, "cancelled Save_Document clears the modal and pending action")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .None, "cancelled Save_Document does not request Open_Document, got %v", kind)

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, open = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open, "dirty open prompt reopens")
	_ = app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Document, "second Save with no current path requests Save_Document, got %v", kind)

	bad_path := fmt.aprintf("%s/missing/sub/out.texlab", dir)
	defer delete(bad_path)
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, bad_path, cancelled = false, failure = "")
	testing.expect(t, !s.quit_requested, "failed Save_Document does not quit")
	testing.expect(t, s.dirty, "failed Save_Document keeps the document dirty")
	testing.expect(t, s.modal == .None && s.pending_action == .None, "failed Save_Document clears the modal and pending action")
	testing.expect(t, !os.exists(bad_path), "failed Save_Document writes no file")
	testing.expect(t, suitewindow.current_path_string(&s) == "", "failed Save_Document does not set a current path")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .None, "failed Save_Document does not request Open_Document, got %v", kind)
}

@(test)
window_unsaved_open_save_success_requests_open_and_opens_a_file :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	dir := suite_temp_dir("app_open_save_success")
	defer suite_temp_cleanup(dir)
	app_make_dirty(&s)

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, open = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open, "dirty open prompt is open")
	_ = app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Document, "Save with no current path requests Save_Document, got %v", kind)

	fresh_path := fmt.aprintf("%s/fresh.texlab", dir)
	defer delete(fresh_path)
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, fresh_path, cancelled = false, failure = "")
	testing.expect(t, os.exists(fresh_path), "fresh path save wrote the document")
	testing.expect(t, !s.dirty, "successful save clears dirty")
	testing.expect(t, suitewindow.current_path_string(&s) == fresh_path, "successful save sets the current path")
	testing.expect(t, s.modal == .None && s.pending_action == .None, "successful save clears modal and pending action")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Document, "after saving for Open, Open_Document is requested, got %v", kind)

	target_path := fmt.aprintf("%s/next.texlab", dir)
	defer delete(target_path)
	prepared := texsuite.doc_init(48, 32, u64(4321))
	defer texsuite.doc_destroy(&prepared)
	_ = texsuite.doc_add_layer(&prepared, .Flat)
	save_ok, save_message := texsuite.save_doc(&prepared, target_path, false)
	testing.expectf(t, save_ok && len(save_message) == 0, "could not prepare file to open: %s", save_message)
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Open_Document, target_path, cancelled = false, failure = "")
	testing.expect(t, !s.dirty, "opening a file clears dirty")
	testing.expect(t, s.modal == .None && s.pending_action == .None, "opening clears modal and pending action")
	testing.expect(t, suitewindow.current_path_string(&s) == target_path, "opening sets the current path")
	testing.expect(t, s.doc.width == 48 && s.doc.height == 32 && s.doc.seed == 4321, "opened document has the file's size and seed")
	testing.expect(t, suite_document_equal(&s.doc, &prepared), "opened document matches the prepared file")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .None, "opening consumes the dialog request, got %v", kind)
}

@(test)
window_quit_save_existing_file_confirms_replace_and_cancels_or_replaces :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	dir := suite_temp_dir("app_quit_save_replace")
	defer suite_temp_cleanup(dir)
	path := fmt.aprintf("%s/existing.texlab", dir)
	defer delete(path)

	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, path, cancelled = false, failure = "")
	testing.expect(t, !s.dirty && suitewindow.current_path_string(&s) == path && os.exists(path), "initial save establishes the current path")
	app_paint_dab(&s, fb)
	testing.expect(t, s.dirty, "painting makes the saved document dirty")

	saved_bytes, saved_err := os.read_entire_file(path, context.allocator)
	defer delete(saved_bytes)
	if !testing.expect(t, saved_err == nil) do return

	quit_while_dirty := app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, !quit_while_dirty && s.modal == .Confirm_Unsaved && s.pending_action == .Quit,
		"dirty quit opens Confirm_Unsaved with pending Quit")
	_ = app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	testing.expect(t, s.modal == .Confirm_Replace_Document && s.dirty && !s.quit_requested,
		"Save from quit prompt asks to replace the existing file")

	cancel_result := app_click_at(&s, fb, 556, 323)
	testing.expect(t, !cancel_result && s.modal == .None && s.pending_action == .None && s.dirty && !s.quit_requested,
		"Cancel on replace confirmation stays open and dirty")
	testing.expect(t, suitewindow.current_path_string(&s) == path, "Cancel keeps the current path")
	after_cancel, after_cancel_err := os.read_entire_file(path, context.allocator)
	defer delete(after_cancel)
	testing.expect(t, after_cancel_err == nil && slice.equal(after_cancel, saved_bytes),
		"Cancel on replace confirmation leaves the file unchanged")

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit, "quit prompts again after Cancel")
	_ = app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	testing.expect(t, s.modal == .Confirm_Replace_Document, "replace confirmation shows again")
	replace_result := app_click_at(&s, fb, 404, 323)
	testing.expect(t, replace_result, "Replace lets the quit frame return true")
	testing.expect(t, s.modal == .None && !s.dirty, "Replace closes the modal and saves")
	testing.expect(t, suitewindow.current_path_string(&s) == path, "Replace keeps the current path")

	loaded, load_ok, load_message := texsuite.load_doc(path)
	defer texsuite.doc_destroy(&loaded)
	testing.expectf(t, load_ok && len(load_message) == 0, "saved file after Replace loads: %s", load_message)
	testing.expect(t, suite_document_equal(&s.doc, &loaded), "saved file after Replace matches the document")
}

@(test)
window_new_from_clean_opens_modal_and_cancel_escape_keep_document :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	original := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&original)

	new_result := app_click_rect(&s, fb, suitewindow.TOP_NEW_RECT)
	testing.expect(t, !new_result && s.modal == .New_Texture && s.pending_action == .None && !s.dirty,
		"New on a clean document opens New_Texture directly")
	testing.expect(t, s.new_width_choice == 64 && s.new_height_choice == 64, "default size choices match the document")
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	testing.expectf(t, s.modal_ctx.labels_cut == 0 && s.ctx.labels_cut == 0,
		"New modal labels fit: %q", s.modal_ctx.label_cut)

	cancel_result := app_click_rect(&s, fb, suitewindow.NEW_MODAL_CANCEL_RECT)
	testing.expect(t, !cancel_result && s.modal == .None && s.pending_action == .None,
		"Cancel closes the New modal")
	testing.expect(t, suite_document_equal(&s.doc, &original), "Cancel keeps the old document")

	_ = app_click_rect(&s, fb, suitewindow.TOP_NEW_RECT)
	testing.expect(t, s.modal == .New_Texture, "New opens again")
	escape_result := app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, escape = true})
	testing.expect(t, !escape_result && s.modal == .None, "Escape closes the New modal")
	testing.expect(t, suite_document_equal(&s.doc, &original), "Escape keeps the old document")
}

@(test)
window_new_dirty_flow_asymmetric_create_and_export :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	app_paint_dab(&s, fb)
	testing.expect(t, s.dirty && s.current_path_len == 0, "paint makes a dirty unsaved document")
	dirty_snapshot := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&dirty_snapshot)

	_ = app_click_rect(&s, fb, suitewindow.TOP_NEW_RECT)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .New && s.dirty,
		"New on a dirty document opens Confirm_Unsaved with pending New")
	dont_save_result := app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, !dont_save_result && s.modal == .New_Texture && s.pending_action == .None,
		"Don't save opens New_Texture")
	testing.expect(t, suite_document_equal(&s.doc, &dirty_snapshot), "document is unchanged until Create")

	_ = app_click_rect(&s, fb, suitewindow.NEW_WIDTH_RECTS[3])   // 128
	_ = app_click_rect(&s, fb, suitewindow.NEW_HEIGHT_RECTS[1])  // 32
	testing.expect(t, s.new_width_choice == 128 && s.new_height_choice == 32,
		"width and height choices are 128 and 32")
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	testing.expect(t, s.modal == .New_Texture, "New modal stays open while choosing sizes")
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "New modal clips a label: %q", s.modal_ctx.label_cut)

	create_result := app_click_rect(&s, fb, suitewindow.NEW_MODAL_CREATE_RECT)
	testing.expect(t, !create_result, "Create does not quit")
	testing.expect(t, s.doc.width == 128 && s.doc.height == 32, "Create makes a 128x32 document")
	testing.expectf(t, len(s.doc.layers) == 4, "new document has %d layers, expected 4", len(s.doc.layers))
	if len(s.doc.layers) == 4 {
		testing.expect(t, s.doc.layers[0].kind == .Flat && s.doc.layers[1].kind == .Bricks &&
			s.doc.layers[2].kind == .Grime && s.doc.layers[3].kind == .Edge_Wear,
			"new document has Flat, Bricks, Grime and Edge wear layers")
	}
	testing.expect(t, s.doc.seed == 1, "new document seed is 1")
	testing.expect(t, !s.dirty, "new document is clean")
	testing.expect(t, s.current_path_len == 0, "new document has no current path")
	testing.expect(t, !texsuite.history_can_undo(&s.history), "new document history cannot undo")
	testing.expect(t, s.modal == .None, "Create closes the New modal")
	testing.expect(t, !s.cache_valid, "Create invalidates the cache")
	testing.expect(t, len(s.doc.palette) == len(suitewindow.DEFAULT_PALETTE), "new document gets the default palette")

	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	testing.expectf(t, s.ctx.labels_cut == 0 && s.modal_ctx.labels_cut == 0,
		"labels fit after creating: %q", s.ctx.label_cut)

	export_dir := suite_temp_dir("app_export_asymmetric")
	defer suite_temp_cleanup(export_dir)
	copy(s.export_folder_buf[:], transmute([]u8)export_dir)
	s.export_folder_len = len(export_dir)
	s.export_sizes_on = [6]bool{false, true, false, false, false, false}   // 64 only

	_ = app_click_rect(&s, fb, suitewindow.TOP_EXPORT_RECT)
	testing.expectf(t, s.modal == .Export, "Export button opened %v", s.modal)
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "export modal clips a label: %q", s.modal_ctx.label_cut)
	export_result := app_click_at(&s, fb, 508, 338)
	testing.expect(t, !export_result && s.modal == .None, "successful asymmetric export closes the modal")

	png_path := fmt.aprintf("%s/texture-64x16.png", export_dir)
	defer delete(png_path)
	tga_path := fmt.aprintf("%s/texture-64x16.tga", export_dir)
	defer delete(tga_path)
	square_path := fmt.aprintf("%s/texture-64x64.png", export_dir)
	defer delete(square_path)
	testing.expect(t, os.exists(png_path) && os.exists(tga_path),
		"asymmetric 128x32 export writes texture-64x16.png and .tga")
	testing.expect(t, !os.exists(square_path), "asymmetric export does not use square 64x64 names")

	pimg, perr := png.load_from_file(png_path)
	if perr == nil && pimg != nil {
		testing.expectf(t, pimg.width == 64 && pimg.height == 16, "app PNG is %dx%d, expected 64x16", pimg.width, pimg.height)
		png.destroy(pimg)
	} else {
		testing.expectf(t, false, "app PNG decode failed: %v", perr)
		if pimg != nil {
			png.destroy(pimg)
		}
	}
	timg, terr := tga.load_from_file(tga_path)
	if terr == nil && timg != nil {
		testing.expectf(t, timg.width == 64 && timg.height == 16, "app TGA is %dx%d, expected 64x16", timg.width, timg.height)
		tga.destroy(timg)
	} else {
		testing.expectf(t, false, "app TGA decode failed: %v", terr)
		if timg != nil {
			tga.destroy(timg)
		}
	}

	// Exporting again must detect the non-square names as conflicts.
	_ = app_click_rect(&s, fb, suitewindow.TOP_EXPORT_RECT)
	testing.expect(t, s.modal == .Export, "export modal opens again")
	_ = app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
	_ = app_click_at(&s, fb, 508, 338)
	testing.expectf(t, s.modal == .Confirm_Replace_Export,
		"second asymmetric export should ask to replace non-square files, got %v", s.modal)
	cancel_confirm := app_click_at(&s, fb, 556, 323)
	testing.expect(t, !cancel_confirm && s.modal == .None, "Cancel closes the export replace confirmation")
}
