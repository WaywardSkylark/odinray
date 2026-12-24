// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"
import "src:ui"

@(private = "file")
atlas_rect_center :: proc(r: ui.Rect) -> (x, y: int) {
	return r.x + r.w / 2, r.y + r.h / 2
}

@(private = "file")
atlas_app_frame :: proc(s: ^suitewindow.State, fb: []u32, input: suitewindow.Input) -> bool {
	return suitewindow.frame(s, input, fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, 0.016)
}

@(private = "file")
atlas_app_click_at :: proc(s: ^suitewindow.State, fb: []u32, x, y: int) -> bool {
	mx := f32(x) + 0.5
	my := f32(y) + 0.5
	first := atlas_app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, pressed = true, held = true})
	second := atlas_app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, released = true})
	return first || second
}

@(private = "file")
atlas_app_click_rect :: proc(s: ^suitewindow.State, fb: []u32, r: ui.Rect) -> bool {
	x, y := atlas_rect_center(r)
	return atlas_app_click_at(s, fb, x, y)
}

@(private = "file")
atlas_app_neutral :: proc(s: ^suitewindow.State, fb: []u32) -> bool {
	return atlas_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
}

@(private = "file")
atlas_app_make_texture_dirty :: proc(s: ^suitewindow.State) {
	s.doc.seed += 3
	suitewindow.doc_changed(s)
}

@(private = "file")
atlas_app_write_artifacts_if_requested :: proc(t: ^testing.T) {
	shots := os.get_env("TEXSUITE_ATLAS_SHOTS", context.temp_allocator)
	if len(shots) == 0 do return
	_ = os.make_directory_all(shots)
	if !testing.expectf(t, os.is_dir(shots), "could not create TEXSUITE_ATLAS_SHOTS directory %q", shots) do return

	dir := suite_temp_dir("atlas_artifacts_src")
	defer suite_temp_cleanup(dir)
	paths: [5]string
	bricks_path, bricks_ok := atlas_test_make_doc_file(dir, "bricks 64x32.texlab", 64, 32, 1001, .Bricks)
	paths[0] = bricks_path
	tiles_path, tiles_ok := atlas_test_make_doc_file(dir, "tiles 32x64.texlab", 32, 64, 1002, .Tiles)
	paths[1] = tiles_path
	noise_path, noise_ok := atlas_test_make_doc_file(dir, "noise 48x48.texlab", 48, 48, 1003, .Noise)
	paths[2] = noise_path
	flat_path, flat_ok := atlas_test_make_doc_file(dir, "flat 16x16.texlab", 16, 16, 1004, .Flat)
	paths[3] = flat_path
	edge_path := fmt.aprintf("%s/edge 80x24.texlab", dir)
	paths[4] = edge_path
	if testing.expect(t, bricks_ok && tiles_ok && noise_ok && flat_ok, "could not create artifact pictures") {
		doc := texsuite.doc_init(80, 24, 1005)
		_ = texsuite.doc_add_layer(&doc, .Flat)
		doc.layers[0].color_a = {0.45, 0.35, 0.25}
		_ = texsuite.doc_add_layer(&doc, .Bricks)
		doc.layers[1].strength = 0.5
		_ = texsuite.doc_add_layer(&doc, .Grime)
		doc.layers[2].strength = 0.6
		_ = texsuite.doc_add_layer(&doc, .Edge_Wear)
		doc.layers[3].strength = 0.7
		saved, message := texsuite.save_doc(&doc, edge_path, false)
		testing.expectf(t, saved && len(message) == 0, "could not save edge artifact picture: %s", message)
		texsuite.doc_destroy(&doc)
	}
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 2
	a.size_mode = .Auto
	for path in paths {
		idx, ok, msg := texsuite.atlas_add_picture(&a, path)
		testing.expectf(t, ok && idx >= 0, "could not add artifact picture %s: %s", path, msg)
	}
	export_ok, export_msg := texsuite.atlas_export(&a, shots, "atlas", true)
	testing.expectf(t, export_ok, "could not export atlas artifacts: %s", export_msg)
	for path in paths do delete(path)
}

@(test)
atlas_window_env_gated_artifacts_when_requested :: proc(t: ^testing.T) {
	atlas_app_write_artifacts_if_requested(t)
}

@(test)
atlas_window_switch_mode_empty_draw_and_texture_preserved :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	atlas_app_make_texture_dirty(&s)
	texture_snapshot := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&texture_snapshot)
	testing.expect(t, s.mode == .Texture && s.dirty, "default state is a dirty texture document")

	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	testing.expectf(t, s.mode == .Atlas, "Atlas mode toggle gave mode %v", s.mode)
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "atlas mode clips a label: %q", s.ctx.label_cut)
	testing.expect(t, len(s.atlas.pictures) == 0, "new atlas has no pictures")
	testing.expect(t, s.atlas_pack_valid && !s.atlas_pack_ok, "empty atlas cache records no valid pack")
	testing.expectf(t, strings.contains(suitewindow.atlas_fit_message_string(&s), "Add pictures"),
		"empty atlas message is %q", suitewindow.atlas_fit_message_string(&s))
	testing.expect(t, !s.atlas_dirty, "new atlas is clean")

	// Clicking the empty canvas must not crash and has no picture to select.
	_ = atlas_app_click_at(&s, fb, suitewindow.ATLAS_CANVAS_RECT.x + 4, suitewindow.ATLAS_CANVAS_RECT.y + 4)
	testing.expect(t, s.selected_picture == -1, "empty atlas canvas click keeps no selection")
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "empty atlas frame clips a label: %q", s.ctx.label_cut)

	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_TEXTURE_MODE_RECT)
	testing.expectf(t, s.mode == .Texture, "Texture mode toggle gave mode %v", s.mode)
	testing.expect(t, suite_document_equal(&s.doc, &texture_snapshot), "switching modes preserves the texture document")
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "texture frame after switching clips a label: %q", s.ctx.label_cut)
}

@(test)
atlas_window_add_pictures_undo_redo_remove_and_canvas_selection :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_add")
	defer suite_temp_cleanup(dir)
	p1, ok1 := atlas_test_make_doc_file(dir, "bricks piece.texlab", 16, 8, 201, .Noise)
	defer delete(p1)
	png_unused, tga_unused, ok2 := atlas_test_export_picture_files(dir, "tiles piece", 8, 12, 202, .Tiles)
	defer delete(png_unused)
	defer delete(tga_unused)
	// Use the PNG file of the "tiles piece" export and the TGA file of a "noise piece" export.
	png_unused2, tga_path, ok3 := atlas_test_export_picture_files(dir, "noise piece", 12, 12, 203, .Noise)
	defer delete(png_unused2)
	defer delete(tga_path)
	broken := fmt.aprintf("%s/broken image.png", dir)
	defer delete(broken)
	testing.expect(t, suite_write_text(broken, "not an image"), "write broken picture")
	missing := fmt.aprintf("%s/missing piece.png", dir)
	defer delete(missing)
	if !testing.expect(t, ok1 && ok2 && ok3, "could not create app picture files") do return

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	if !testing.expect(t, s.mode == .Atlas) do return

	add_click := atlas_app_click_rect(&s, fb, suitewindow.ATLAS_LEFT_ADD_RECT)
	testing.expect(t, !add_click, "Add pictures button does not quit")
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Add_Pictures, "Add pictures button requested %v", kind)

	paths := [5]string{p1, missing, png_unused, broken, tga_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths[:], false, "")
	testing.expectf(t, len(s.atlas.pictures) == 3, "mixed add should add 3 pictures, got %d", len(s.atlas.pictures))
	if len(s.atlas.pictures) == 3 {
		testing.expectf(t, s.atlas.pictures[0].name == "bricks piece" && s.atlas.pictures[0].width == 16 && s.atlas.pictures[0].height == 8,
			"first picture is %q %dx%d", s.atlas.pictures[0].name, s.atlas.pictures[0].width, s.atlas.pictures[0].height)
		testing.expectf(t, s.atlas.pictures[1].name == "tiles piece-8x12" && s.atlas.pictures[1].width == 8 && s.atlas.pictures[1].height == 12,
			"second picture is %q %dx%d", s.atlas.pictures[1].name, s.atlas.pictures[1].width, s.atlas.pictures[1].height)
		testing.expectf(t, s.atlas.pictures[2].name == "noise piece-12x12" && s.atlas.pictures[2].width == 12 && s.atlas.pictures[2].height == 12,
			"third picture is %q %dx%d", s.atlas.pictures[2].name, s.atlas.pictures[2].width, s.atlas.pictures[2].height)
	}
	testing.expect(t, s.atlas_dirty, "adding pictures makes the atlas dirty")
	testing.expectf(t, s.selected_picture == 0, "first added picture is selected, got %d", s.selected_picture)
	testing.expect(t, texsuite.atlas_history_can_undo(&s.atlas_history), "adding pictures pushes undo")
	testing.expectf(t, len(s.atlas_history.undo_stack) == 1, "adding 3 pictures is one undo step, stack %d", len(s.atlas_history.undo_stack))
	status := suitewindow.status_string(&s)
	testing.expectf(t, strings.contains(status, "Added 3"), "status should say Added 3: %q", status)
	testing.expectf(t, strings.contains(status, "missing piece.png") && strings.contains(status, "broken image.png"),
		"status should name failed files: %q", status)

	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.atlas_pack_valid && s.atlas_pack_ok, "added pictures pack")
	testing.expectf(t, s.ctx.labels_cut == 0, "atlas frame with pictures clips a label: %q", s.ctx.label_cut)
	if s.atlas_pack_ok do atlas_test_expect_pack(t, &s.atlas, &s.atlas_pack, "app added pictures")

	// Undo and redo through the top bar buttons.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_UNDO_RECT)
	testing.expectf(t, len(s.atlas.pictures) == 0, "undo removes all added pictures, got %d", len(s.atlas.pictures))
	testing.expect(t, !s.atlas_dirty, "undo back to empty saved atlas is clean")
	testing.expect(t, s.selected_picture == -1, "undo clamps selection to -1")
	testing.expect(t, texsuite.atlas_history_can_redo(&s.atlas_history), "undo enables redo")
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_REDO_RECT)
	testing.expectf(t, len(s.atlas.pictures) == 3, "redo restores 3 pictures, got %d", len(s.atlas.pictures))
	testing.expect(t, s.atlas_dirty, "redo restores dirty state")
	_ = atlas_app_neutral(&s, fb)

	// Canvas click selects the placement under the pointer; empty canvas deselects.
	ox, oy, dw, dh := suitewindow.atlas_canvas_geometry(&s)
	testing.expectf(t, dw > 0 && dh > 0 && s.atlas_pack_ok, "atlas canvas geometry should be valid")
	if s.atlas_pack_ok && dw > 0 && dh > 0 {
		pl := s.atlas_pack.placements[1]
		r := suitewindow.atlas_placement_screen_rect(pl, ox, oy, dw, dh, s.atlas_pack.width, s.atlas_pack.height)
		testing.expectf(t, r.w > 0 && r.h > 0, "placement screen rect is %v", r)
		_ = atlas_app_click_rect(&s, fb, r)
		testing.expectf(t, s.selected_picture == pl.index, "canvas click selected %d, expected %d", s.selected_picture, pl.index)
		_ = atlas_app_click_at(&s, fb, suitewindow.ATLAS_CANVAS_RECT.x + 2, suitewindow.ATLAS_CANVAS_RECT.y + 2)
		testing.expectf(t, s.selected_picture == -1, "empty canvas click should deselect, got %d", s.selected_picture)
		_ = atlas_app_click_rect(&s, fb, r)
		testing.expect(t, s.selected_picture == pl.index, "canvas click selects again")
	}
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "atlas frame with outlines/names clips a label: %q", s.ctx.label_cut)

	// Remove selected via the left panel button, then undo/redo.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_LEFT_REMOVE_RECT)
	testing.expectf(t, len(s.atlas.pictures) == 2, "remove selected leaves 2 pictures, got %d", len(s.atlas.pictures))
	if len(s.atlas.pictures) == 2 {
		testing.expectf(t, s.atlas.pictures[0].name == "bricks piece" && s.atlas.pictures[1].name == "noise piece-12x12",
			"remove kept the other two pictures in order")
	}
	testing.expect(t, s.atlas_dirty && s.selected_picture == 1, "remove clamps selection and marks dirty")
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_UNDO_RECT)
	testing.expectf(t, len(s.atlas.pictures) == 3, "undo remove restores 3 pictures, got %d", len(s.atlas.pictures))
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_REDO_RECT)
	testing.expectf(t, len(s.atlas.pictures) == 2, "redo remove leaves 2 pictures, got %d", len(s.atlas.pictures))

	// All-bad add does nothing and records no history.
	s2 := suitewindow.state_init()
	defer suitewindow.state_destroy(&s2)
	fb2 := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb2)
	_ = atlas_app_click_rect(&s2, fb2, suitewindow.TOP_ATLAS_MODE_RECT)
	bad_paths := [2]string{missing, broken}
	suitewindow.dialog_result_many(&s2, suitewindow.Dialog_Kind.Add_Pictures, bad_paths[:], false, "")
	testing.expectf(t, len(s2.atlas.pictures) == 0, "all-bad add should add nothing, got %d", len(s2.atlas.pictures))
	testing.expect(t, !s2.atlas_dirty, "all-bad add leaves atlas clean")
	testing.expect(t, !texsuite.atlas_history_can_undo(&s2.atlas_history), "all-bad add pushes no undo")
	bad_status := suitewindow.status_string(&s2)
	testing.expectf(t, len(bad_status) > 0 && strings.contains(bad_status, "missing piece.png"),
		"all-bad status should name failures: %q", bad_status)
	_ = atlas_app_neutral(&s2, fb2)
	testing.expectf(t, s2.ctx.labels_cut == 0, "empty atlas after bad add clips a label: %q", s2.ctx.label_cut)
}

@(test)
atlas_window_settings_padding_size_pack_failure_and_undo :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_settings")
	defer suite_temp_cleanup(dir)
	big_path, big_ok := atlas_test_make_doc_file(dir, "big piece.texlab", 32, 32, 301, .Noise)
	defer delete(big_path)
	small_path, small_ok := atlas_test_make_doc_file(dir, "small piece.texlab", 16, 16, 302, .Flat)
	defer delete(small_path)
	if !testing.expect(t, big_ok && small_ok, "could not create setting picture files") do return

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	paths := [2]string{big_path, small_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths[:], false, "")
	testing.expect(t, len(s.atlas.pictures) == 2 && s.atlas_dirty, "two pictures added and dirty")
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, s.atlas_pack_ok, "fixture packs")

	saved_path := fmt.aprintf("%s/settings atlas.texatlas", dir)
	defer delete(saved_path)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_SAVE_RECT)
	kind, default_name, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Atlas && default_name == "atlas.texatlas",
		"Save atlas requested %v with default %q", kind, default_name)
	save_paths := [1]string{saved_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Save_Atlas, save_paths[:], false, "")
	testing.expect(t, os.exists(saved_path) && !s.atlas_dirty && suitewindow.atlas_path_string(&s) == saved_path,
		"Save_Atlas result saves the atlas and clears dirty")
	if testing.expect(t, len(s.atlas.pictures) > 0 && len(s.saved_atlas.pictures) > 0) {
		testing.expectf(t, s.atlas.pictures[0].pixels_ref != nil &&
			s.atlas.pictures[0].pixels_ref == s.saved_atlas.pictures[0].pixels_ref,
			"app atlas and saved atlas share the pixels_ref pointer")
		testing.expectf(t, raw_data(s.atlas.pictures[0].pixels) == raw_data(s.saved_atlas.pictures[0].pixels),
			"app atlas and saved atlas share the pixel buffer")
		testing.expectf(t, texsuite.atlas_picture_refs(&s.atlas.pictures[0]) > 1,
			"app atlas picture is shared with saved_atlas, refs=%d", texsuite.atlas_picture_refs(&s.atlas.pictures[0]))
	}

	// Padding change through exported action: dirty, pack invalidated, undo/redo.
	suitewindow.set_atlas_padding(&s, 5)
	testing.expectf(t, s.atlas.padding == 5 && s.atlas_dirty && !s.atlas_pack_valid,
		"padding change not reflected: pad=%d dirty=%v valid=%v", s.atlas.padding, s.atlas_dirty, s.atlas_pack_valid)
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, s.atlas_pack_ok, "padded atlas packs")
	suitewindow.do_atlas_undo(&s, &s.ctx)
	testing.expectf(t, s.atlas.padding == 2 && !s.atlas_dirty, "undo padding gave pad=%d dirty=%v", s.atlas.padding, s.atlas_dirty)
	_ = atlas_app_neutral(&s, fb)
	suitewindow.do_atlas_redo(&s, &s.ctx)
	testing.expectf(t, s.atlas.padding == 5 && s.atlas_dirty, "redo padding gave pad=%d dirty=%v", s.atlas.padding, s.atlas_dirty)
	_ = atlas_app_neutral(&s, fb)
	suitewindow.do_atlas_undo(&s, &s.ctx)
	testing.expect(t, s.atlas.padding == 2 && !s.atlas_dirty, "undo padding restores saved state")
	_ = atlas_app_neutral(&s, fb)

	// Fixed size 128 packs into exactly 128x128.
	suitewindow.set_atlas_size_index(&s, 4)   // 128
	testing.expectf(t, s.atlas.size_mode == .Fixed && s.atlas.fixed_size == 128 && s.atlas_dirty,
		"fixed size change not applied: mode=%v size=%d", s.atlas.size_mode, s.atlas.fixed_size)
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.atlas_pack_ok && s.atlas_pack.width == 128 && s.atlas_pack.height == 128,
		"fixed 128 pack is %dx%d ok=%v", s.atlas_pack.width, s.atlas_pack.height, s.atlas_pack_ok)
	if s.atlas_pack_ok do atlas_test_expect_pack(t, &s.atlas, &s.atlas_pack, "fixed 128 app")

	// Fixed size 16 is too small: the message names a picture and the size.
	suitewindow.set_atlas_size_index(&s, 1)   // 16
	testing.expectf(t, s.atlas.size_mode == .Fixed && s.atlas.fixed_size == 16 && s.atlas_dirty,
		"fixed size 16 not applied: mode=%v size=%d", s.atlas.size_mode, s.atlas.fixed_size)
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, !s.atlas_pack_ok, "fixed 16 should fail to pack 32x32 and 16x16 pictures with padding 2")
	fit_msg := suitewindow.atlas_fit_message_string(&s)
	testing.expectf(t, strings.contains(fit_msg, "big piece") && strings.contains(fit_msg, "16 x 16") &&
		strings.contains(fit_msg, "does not fit"), "fit failure message is %q", fit_msg)
	testing.expectf(t, s.ctx.labels_cut == 0, "fit failure frame clips a label: %q", s.ctx.label_cut)
	if s.atlas_pack_ok do atlas_test_expect_pack(t, &s.atlas, &s.atlas_pack, "fixed 16 app")

	// Undo restores the fixed 128 pack; Auto fits again.
	suitewindow.do_atlas_undo(&s, &s.ctx)
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.atlas.size_mode == .Fixed && s.atlas.fixed_size == 128 && s.atlas_pack_ok &&
		s.atlas_pack.width == 128, "undo fixed size restores 128 pack")
	suitewindow.set_atlas_size_index(&s, 0)   // Auto
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.atlas.size_mode == .Auto && s.atlas_pack_ok && s.atlas_pack.width <= 128,
		"Auto mode fits again: mode=%v ok=%v width=%d", s.atlas.size_mode, s.atlas_pack_ok, s.atlas_pack.width)
	testing.expectf(t, s.ctx.labels_cut == 0, "settings frame clips a label: %q", s.ctx.label_cut)
}

@(test)
atlas_window_save_overwrite_confirmation :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_save")
	defer suite_temp_cleanup(dir)
	pic_path, pic_ok := atlas_test_make_doc_file(dir, "single.texlab", 10, 6, 351, .Noise)
	defer delete(pic_path)
	if !testing.expect(t, pic_ok) do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	paths := [1]string{pic_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths[:], false, "")
	testing.expect(t, len(s.atlas.pictures) == 1 && s.atlas_dirty, "fixture atlas dirty")

	path := fmt.aprintf("%s/saved atlas.texatlas", dir)
	defer delete(path)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_SAVE_RECT)
	kind, default_name, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Atlas && default_name == "atlas.texatlas",
		"unsaved Save requested %v default %q", kind, default_name)
	save_paths := [1]string{path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Save_Atlas, save_paths[:], false, "")
	testing.expectf(t, os.exists(path) && !s.atlas_dirty && suitewindow.atlas_path_string(&s) == path,
		"Save_Atlas wrote the file and cleared dirty")

	suitewindow.set_atlas_padding(&s, 4)
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, s.atlas_dirty, "padding change makes saved atlas dirty")
	before, before_err := os.read_entire_file(path, context.allocator)
	defer delete(before)
	if !testing.expect(t, before_err == nil) do return

	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_SAVE_RECT)
	testing.expectf(t, s.modal == .Confirm_Replace_Atlas, "saving over existing file opened modal %v", s.modal)
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "overwrite confirmation does not request a dialog")
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "replace atlas confirm clips a label: %q", s.modal_ctx.label_cut)
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.atlas_dirty, "Cancel closes confirm and stays dirty")
	after_cancel, cancel_err := os.read_entire_file(path, context.allocator)
	defer delete(after_cancel)
	testing.expect(t, cancel_err == nil && string(after_cancel) == string(before), "Cancel leaves file bytes unchanged")

	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_SAVE_RECT)
	testing.expect(t, s.modal == .Confirm_Replace_Atlas, "save over existing file prompts again")
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT)
	testing.expect(t, s.modal == .None && !s.atlas_dirty, "Replace saves and closes confirm")
	after_replace, replace_err := os.read_entire_file(path, context.allocator)
	defer delete(after_replace)
	testing.expect(t, replace_err == nil && strings.contains(string(after_replace), "padding 4"),
		"Replace wrote the updated atlas")
}

@(test)
atlas_window_open_while_dirty_cancel_save_dont_save_and_missing_picture :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_open")
	defer suite_temp_cleanup(dir)
	pic_path, pic_ok := atlas_test_make_doc_file(dir, "open pic.texlab", 12, 8, 401, .Bricks)
	defer delete(pic_path)
	if !testing.expect(t, pic_ok) do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	paths := [1]string{pic_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths[:], false, "")
	saved_path := fmt.aprintf("%s/open atlas.texatlas", dir)
	defer delete(saved_path)
	save_paths := [1]string{saved_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Save_Atlas, save_paths[:], false, "")
	testing.expect(t, os.exists(saved_path) && !s.atlas_dirty && suitewindow.atlas_path_string(&s) == saved_path,
		"fixture atlas saved")
	suitewindow.set_atlas_padding(&s, 4)
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, s.atlas_dirty, "fixture atlas dirty")

	// Cancel stays open and dirty with no dialog request.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	testing.expectf(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Atlas && s.unsaved_mode == .Atlas,
		"dirty Open atlas prompt modal=%v pending=%v mode=%v", s.modal, s.pending_action, s.unsaved_mode)
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "no dialog before prompt answered")
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.atlas_dirty, "Cancel keeps atlas open and dirty")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "Cancel does not request Open_Atlas")

	// Save branch with existing path: confirm replace Cancel leaves file and dirty state.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Atlas, "prompt opens again")
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	testing.expectf(t, s.modal == .Confirm_Replace_Atlas && s.pending_action == .Open_Atlas,
		"Save from prompt asks to replace existing atlas, modal=%v pending=%v", s.modal, s.pending_action)
	before_save, before_err := os.read_entire_file(saved_path, context.allocator)
	defer delete(before_save)
	testing.expect(t, before_err == nil, "read saved atlas before replace cancel")
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.atlas_dirty, "Cancel replace keeps open/dirty")
	after_cancel, cancel_err := os.read_entire_file(saved_path, context.allocator)
	defer delete(after_cancel)
	testing.expect(t, cancel_err == nil && string(after_cancel) == string(before_save), "Cancel replace leaves file unchanged")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "Cancel replace does not request Open_Atlas")

	// Save branch Replace saves, then requests Open_Atlas.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	testing.expect(t, s.modal == .Confirm_Replace_Atlas, "replace confirm reopens")
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT)
	testing.expectf(t, !s.atlas_dirty && s.modal == .None && s.pending_action == .None,
		"Replace saves and clears pending")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Atlas, "after Replace, Open_Atlas dialog requested, got %v", kind)
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Open_Atlas, save_paths[:], false, "")
	testing.expectf(t, !s.atlas_dirty && s.atlas.padding == 4 && suitewindow.atlas_path_string(&s) == saved_path,
		"opening the saved atlas clears dirty and restores its padding")
	testing.expect(t, !texsuite.atlas_history_can_undo(&s.atlas_history) && !texsuite.atlas_history_can_redo(&s.atlas_history),
		"opening an atlas clears history")
	testing.expect(t, s.selected_picture == -1, "opening resets selection")

	// Don't save branch requests Open_Atlas, then loads the file.
	suitewindow.set_atlas_padding(&s, 6)
	_ = atlas_app_neutral(&s, fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Atlas, "dirty prompt for Don't save")
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.atlas_dirty, "Don't save closes prompt, still dirty")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Atlas, "Don't save requests Open_Atlas, got %v", kind)
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Open_Atlas, save_paths[:], false, "")
	expected, expected_ok, expected_msg := texsuite.atlas_load(saved_path)
	defer texsuite.atlas_destroy(&expected)
	testing.expectf(t, expected_ok && len(expected_msg) == 0, "expected atlas load failed: %s", expected_msg)
	testing.expect(t, !s.atlas_dirty && s.atlas.padding == 4 && suitewindow.atlas_path_string(&s) == saved_path &&
		atlas_test_content_equal(&s.atlas, &expected, false), "Don't save then Open_Atlas loads saved atlas")
	testing.expect(t, !texsuite.atlas_history_can_undo(&s.atlas_history), "open clears history after Don't save")

	// Missing referenced picture on open names the file and keeps the old atlas.
	snapshot := texsuite.atlas_clone(&s.atlas)
	defer texsuite.atlas_destroy(&snapshot)
	gone_pic, gone_ok := atlas_test_make_doc_file(dir, "to delete.texlab", 6, 6, 909, .Noise)
	defer delete(gone_pic)
	if !testing.expect(t, gone_ok) do return
	missing_atlas_path := fmt.aprintf("%s/missing picture atlas.texatlas", dir)
	defer delete(missing_atlas_path)
	ma := texsuite.atlas_init()
	add_idx, add_ok, add_msg := texsuite.atlas_add_picture(&ma, gone_pic)
	testing.expectf(t, add_ok && add_idx == 0, "could not build missing-picture atlas: %s", add_msg)
	msave_ok, msave_msg := texsuite.atlas_save(&ma, missing_atlas_path, false)
	texsuite.atlas_destroy(&ma)
	testing.expectf(t, msave_ok && len(msave_msg) == 0, "could not save missing-picture atlas: %s", msave_msg)
	_ = os.remove(gone_pic)

	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Atlas && s.modal == .None, "clean Open atlas requests Open_Atlas, got %v", kind)
	missing_paths := [1]string{missing_atlas_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Open_Atlas, missing_paths[:], false, "")
	status := suitewindow.status_string(&s)
	testing.expectf(t, strings.contains(status, "to delete.texlab"), "missing picture open message is %q", status)
	testing.expect(t, s.modal == .None && !s.atlas_dirty && suitewindow.atlas_path_string(&s) == saved_path,
		"failed open keeps old atlas path and clean state")
	testing.expect(t, atlas_test_content_equal(&s.atlas, &snapshot, false), "failed open keeps the old atlas")
}

@(test)
atlas_window_quit_unsaved_atlas_and_both_dirty_order :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_quit")
	defer suite_temp_cleanup(dir)
	pic_path, pic_ok := atlas_test_make_doc_file(dir, "quit pic.texlab", 8, 8, 501, .Noise)
	defer delete(pic_path)
	pic2_path, pic2_ok := atlas_test_make_doc_file(dir, "quit pic2.texlab", 6, 10, 502, .Tiles)
	defer delete(pic2_path)
	if !testing.expect(t, pic_ok && pic2_ok) do return

	// Atlas-only dirty quit: prompt, Cancel, Save dialog cancel/failure, then Don't save quits.
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	paths := [1]string{pic_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths[:], false, "")
	testing.expect(t, s.atlas_dirty && s.atlas_path_len == 0, "dirty unsaved atlas fixture")

	quit_frame := atlas_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expectf(t, !quit_frame && s.modal == .Confirm_Unsaved && s.pending_action == .Quit && s.unsaved_mode == .Atlas,
		"atlas quit prompt state modal=%v pending=%v mode=%v", s.modal, s.pending_action, s.unsaved_mode)
	testing.expect(t, !s.quit_requested, "quit is not requested before answer")
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.atlas_dirty && !s.quit_requested,
		"Cancel keeps dirty atlas open")

	_ = atlas_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit, "quitting prompts again")
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	testing.expectf(t, s.modal == .None && s.pending_action == .Quit, "Save from quit prompt asks for Save_Atlas dialog")
	kind, default_name, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Atlas && default_name == "atlas.texatlas",
		"Save with no path requested %v default %q", kind, default_name)
	no_paths: []string
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Save_Atlas, no_paths, true, "")
	// Cancelled Save_Atlas returns to the open application with the dirty atlas intact.
	testing.expect(t, s.atlas_dirty && !s.quit_requested && s.modal == .None && s.pending_action == .None,
		"cancelled Save_Atlas stays open with dirty atlas")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "cancelled Save_Atlas clears dialog request")

	_ = atlas_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT)
	bad_path := fmt.aprintf("%s/missing folder/atlas.texatlas", dir)
	defer delete(bad_path)
	bad_paths := [1]string{bad_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Save_Atlas, bad_paths[:], false, "")
	testing.expectf(t, !s.quit_requested && s.atlas_dirty && s.modal == .None && s.pending_action == .None,
		"failed atlas save stays open and dirty")
	testing.expect(t, !os.exists(bad_path), "failed atlas save creates no file")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "failed Save_Atlas requests no further dialog")

	_ = atlas_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit, "final quit prompts")
	dont_quit := atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, dont_quit && s.modal == .None, "Don't save lets quit frame return true")

	// Both texture and atlas dirty: Don't save on one prompts the other before quitting.
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_TEXTURE_MODE_RECT)
	atlas_app_make_texture_dirty(&s)
	tex_snapshot := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&tex_snapshot)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	paths2 := [1]string{pic2_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths2[:], false, "")
	atlas_snapshot := texsuite.atlas_clone(&s.atlas)
	defer texsuite.atlas_destroy(&atlas_snapshot)
	testing.expect(t, s.dirty && s.atlas_dirty && s.mode == .Atlas, "both documents are dirty in Atlas mode")

	first_quit := atlas_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expectf(t, !first_quit && s.modal == .Confirm_Unsaved && s.pending_action == .Quit && s.unsaved_mode == .Atlas,
		"first quit prompts for Atlas, got modal=%v mode=%v", s.modal, s.unsaved_mode)
	first_dont := atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expectf(t, !first_dont && s.modal == .Confirm_Unsaved && s.pending_action == .Quit && s.unsaved_mode == .Texture,
		"Don't save on atlas must prompt for dirty texture, got modal=%v mode=%v", s.modal, s.unsaved_mode)
	testing.expect(t, s.dirty && s.atlas_dirty && !s.quit_requested, "neither document is lost or quit yet")
	testing.expect(t, suite_document_equal(&s.doc, &tex_snapshot) && atlas_test_content_equal(&s.atlas, &atlas_snapshot, false),
		"both documents unchanged while prompting")

	// Cancel on the second prompt keeps both dirty and open.
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.dirty && s.atlas_dirty && !s.quit_requested,
		"Cancel on second prompt keeps both dirty documents open")
	testing.expect(t, suite_document_equal(&s.doc, &tex_snapshot) && atlas_test_content_equal(&s.atlas, &atlas_snapshot, false),
		"both documents still unchanged after Cancel")

	// Resolve both with Don't save: Atlas prompt then Texture prompt then quit.
	_ = atlas_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true})
	testing.expect(t, s.modal == .Confirm_Unsaved && s.unsaved_mode == .Atlas, "quit prompts Atlas first in Atlas mode")
	_ = atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.unsaved_mode == .Texture && s.pending_action == .Quit,
		"then prompts Texture")
	final_quit := atlas_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT)
	testing.expectf(t, final_quit && s.modal == .None, "second Don't save quits")
	testing.expect(t, suite_document_equal(&s.doc, &tex_snapshot) && atlas_test_content_equal(&s.atlas, &atlas_snapshot, false),
		"Don't save quit leaves both documents unchanged")
}

@(test)
atlas_window_export_modal_files_conflicts_and_fit_failure :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_export")
	defer suite_temp_cleanup(dir)
	wide_path, wide_ok := atlas_test_make_doc_file(dir, "wide piece.texlab", 20, 10, 601, .Noise)
	defer delete(wide_path)
	tall_path, tall_ok := atlas_test_make_doc_file(dir, "tall piece.texlab", 10, 20, 602, .Bricks)
	defer delete(tall_path)
	if !testing.expect(t, wide_ok && tall_ok) do return

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	pics := [2]string{wide_path, tall_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, pics[:], false, "")
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, s.atlas_pack_ok, "export fixture packs")

	export_dir := suite_temp_dir("atlas_app_export_out")
	defer suite_temp_cleanup(export_dir)

	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_EXPORT_RECT)
	testing.expectf(t, s.modal == .Export_Atlas, "Export atlas button opened %v", s.modal)
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "atlas export modal clips a label: %q", s.modal_ctx.label_cut)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_EXPORT_MODAL_CHOOSE_RECT)
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Atlas_Export_Folder && s.modal == .Export_Atlas,
		"Choose folder requested %v, modal %v", kind, s.modal)
	folder_paths := [1]string{export_dir}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Atlas_Export_Folder, folder_paths[:], false, "")
	testing.expectf(t, suitewindow.atlas_export_folder_string(&s) == export_dir && s.modal == .Export_Atlas,
		"atlas export folder set to %q", suitewindow.atlas_export_folder_string(&s))
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_EXPORT_MODAL_EXPORT_RECT)
	testing.expectf(t, s.modal == .None, "successful atlas export closes modal, got %v", s.modal)
	png_path := fmt.aprintf("%s/atlas.png", export_dir)
	defer delete(png_path)
	tga_path := fmt.aprintf("%s/atlas.tga", export_dir)
	defer delete(tga_path)
	json_path := fmt.aprintf("%s/atlas.json", export_dir)
	defer delete(json_path)
	testing.expect(t, os.exists(png_path) && os.exists(tga_path) && os.exists(json_path),
		"atlas export wrote atlas.png, atlas.tga and atlas.json")
	testing.expectf(t, strings.contains(suitewindow.status_string(&s), "Exported 3"),
		"export status is %q", suitewindow.status_string(&s))

	// Conflict: Cancel leaves existing file and writes nothing; Replace overwrites all three.
	testing.expect(t, suite_write_text(png_path, "old atlas png"), "write conflicting atlas png")
	_ = os.remove(tga_path)
	_ = os.remove(json_path)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_EXPORT_RECT)
	_ = atlas_app_neutral(&s, fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_EXPORT_MODAL_EXPORT_RECT)
	testing.expectf(t, s.modal == .Confirm_Replace_Atlas_Export, "export conflict opened %v", s.modal)
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "atlas export confirm clips a label: %q", s.modal_ctx.label_cut)
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_CANCEL_RECT)
	testing.expect(t, s.modal == .None, "Cancel closes export conflict confirm")
	unchanged, unchanged_err := os.read_entire_file(png_path, context.allocator)
	defer delete(unchanged)
	testing.expect(t, unchanged_err == nil && string(unchanged) == "old atlas png", "conflicting PNG unchanged on Cancel")
	testing.expect(t, !os.exists(tga_path) && !os.exists(json_path), "Cancel writes no missing export files")

	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_EXPORT_RECT)
	_ = atlas_app_neutral(&s, fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_EXPORT_MODAL_EXPORT_RECT)
	testing.expect(t, s.modal == .Confirm_Replace_Atlas_Export, "export conflict confirm shows again")
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT)
	testing.expect(t, s.modal == .None, "Replace closes export conflict confirm")
	for p in ([3]string{png_path, tga_path, json_path}) {
		testing.expectf(t, os.exists(p), "overwritten atlas export exists: %s", p)
	}
	replaced, replaced_err := os.read_entire_file(png_path, context.allocator)
	defer delete(replaced)
	testing.expect(t, replaced_err == nil && len(replaced) > 8 && replaced[0] == 0x89 && replaced[1] == 'P',
		"Replace wrote a real PNG over the conflicting file")

	// Fit failure: the modal reports a message naming the picture, writes nothing.
	suitewindow.set_atlas_size_index(&s, 1)   // fixed 16
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, !s.atlas_pack_ok, "fixed 16 should not fit 20x10 and 10x20 with padding 2")
	fit_msg := suitewindow.atlas_fit_message_string(&s)
	testing.expectf(t, (strings.contains(fit_msg, "wide piece") || strings.contains(fit_msg, "tall piece")) &&
		strings.contains(fit_msg, "16 x 16") && strings.contains(fit_msg, "does not fit"),
		"export fixture fit message is %q", fit_msg)
	fit_dir := fmt.aprintf("%s/fit fail", export_dir)
	defer delete(fit_dir)
	_ = os.make_directory_all(fit_dir)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_EXPORT_RECT)
	testing.expect(t, s.modal == .Export_Atlas, "export modal opens even when packing fails")
	_ = atlas_app_neutral(&s, fb)
	testing.expectf(t, s.modal_ctx.labels_cut == 0, "export modal on fit failure clips a label: %q", s.modal_ctx.label_cut)
	fit_folder_paths := [1]string{fit_dir}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Atlas_Export_Folder, fit_folder_paths[:], false, "")
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_EXPORT_MODAL_EXPORT_RECT)
	fail_status := suitewindow.status_string(&s)
	testing.expectf(t, (strings.contains(fail_status, "wide piece") || strings.contains(fail_status, "tall piece")) &&
		strings.contains(fail_status, "does not fit"), "fit failure status is %q", fail_status)
	files, derr := os.read_all_directory_by_path(fit_dir, context.temp_allocator)
	testing.expectf(t, derr == nil && len(files) == 0, "fit failure wrote %d files (err %v)", len(files), derr)
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_EXPORT_MODAL_CANCEL_RECT)
	testing.expect(t, s.modal == .None, "Cancel closes the atlas export modal after failure")
}

@(test)
atlas_window_partial_open_forces_dirty_through_undo_and_save_clears :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_app_partial_open")
	defer suite_temp_cleanup(dir)
	p1, ok1 := atlas_test_make_doc_file(dir, "keep one.texlab", 8, 6, 701, .Noise)
	defer delete(p1)
	p2, ok2 := atlas_test_make_doc_file(dir, "keep two.texlab", 6, 8, 702, .Bricks)
	defer delete(p2)
	p3, ok3 := atlas_test_make_doc_file(dir, "gone picture.texlab", 5, 5, 703, .Tiles)
	defer delete(p3)
	if !testing.expect(t, ok1 && ok2 && ok3, "could not create partial-open picture files") do return

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	_ = atlas_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT)
	add_paths := [3]string{p1, p2, p3}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, add_paths[:], false, "")
	testing.expect(t, len(s.atlas.pictures) == 3 && s.atlas_dirty, "partial-open fixture has three pictures")
	saved_path := fmt.aprintf("%s/partial live atlas.texatlas", dir)
	defer delete(saved_path)
	save_paths := [1]string{saved_path}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Save_Atlas, save_paths[:], false, "")
	testing.expect(t, os.exists(saved_path) && !s.atlas_dirty && suitewindow.atlas_path_string(&s) == saved_path,
		"partial-open fixture saved")
	_ = os.remove(p3)

	// Clean Open atlas loads the two readable pictures, keeps the path and is forced dirty.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Atlas && s.modal == .None, "clean Open atlas requests Open_Atlas, got %v", kind)
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Open_Atlas, save_paths[:], false, "")
	testing.expectf(t, len(s.atlas.pictures) == 2, "partial open loads 2 readable pictures, got %d", len(s.atlas.pictures))
	if len(s.atlas.pictures) == 2 {
		testing.expectf(t, s.atlas.pictures[0].name == "keep one" && s.atlas.pictures[1].name == "keep two",
			"partial open preserves readable picture names/order: %q, %q", s.atlas.pictures[0].name, s.atlas.pictures[1].name)
	}
	testing.expect(t, suitewindow.atlas_path_string(&s) == saved_path, "partial open sets the current atlas path")
	testing.expect(t, s.atlas_force_dirty && s.atlas_dirty, "partial open forces the atlas dirty")
	testing.expect(t, texsuite.atlas_equal(&s.atlas, &s.saved_atlas), "loaded readable set equals saved_atlas but stays dirty")
	testing.expect(t, !texsuite.atlas_history_can_undo(&s.atlas_history), "partial open clears history")
	status := suitewindow.status_string(&s)
	testing.expectf(t, strings.contains(status, "gone picture.texlab"), "partial open status names missing picture: %q", status)
	if len(s.atlas.pictures) > 0 && len(s.saved_atlas.pictures) > 0 {
		testing.expectf(t, s.atlas.pictures[0].pixels_ref == s.saved_atlas.pictures[0].pixels_ref &&
			texsuite.atlas_picture_refs(&s.atlas.pictures[0]) > 1, "partial open shares pixels with saved_atlas")
	}

	// A padding change and undo back to the saved settings still leaves forced dirty set.
	suitewindow.set_atlas_padding(&s, 5)
	_ = atlas_app_neutral(&s, fb)
	testing.expect(t, s.atlas.padding == 5 && s.atlas_dirty && s.atlas_force_dirty, "padding change is dirty")
	suitewindow.do_atlas_undo(&s, &s.ctx)
	testing.expectf(t, s.atlas.padding == 2 && s.atlas_force_dirty && s.atlas_dirty,
		"undo padding should keep forced dirty: pad=%d force=%v dirty=%v", s.atlas.padding, s.atlas_force_dirty, s.atlas_dirty)
	testing.expect(t, texsuite.atlas_equal(&s.atlas, &s.saved_atlas), "undo back equals saved atlas but stays dirty")
	_ = atlas_app_neutral(&s, fb)
	suitewindow.do_atlas_redo(&s, &s.ctx)
	testing.expectf(t, s.atlas.padding == 5 && s.atlas_dirty, "redo padding stays dirty")
	_ = atlas_app_neutral(&s, fb)
	suitewindow.do_atlas_undo(&s, &s.ctx)
	testing.expectf(t, s.atlas.padding == 2 && s.atlas_force_dirty && s.atlas_dirty,
		"second undo still forced dirty: pad=%d force=%v dirty=%v", s.atlas.padding, s.atlas_force_dirty, s.atlas_dirty)
	_ = atlas_app_neutral(&s, fb)

	// Replacing the saved file clears forced dirty and writes the complete two-picture atlas.
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_SAVE_RECT)
	testing.expect(t, s.modal == .Confirm_Replace_Atlas, "saving partial atlas over existing file asks to replace")
	_ = atlas_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT)
	testing.expectf(t, s.modal == .None && !s.atlas_dirty && !s.atlas_force_dirty,
		"saving clears forced dirty: modal=%v dirty=%v force=%v", s.modal, s.atlas_dirty, s.atlas_force_dirty)
	loaded, lok, lmsg := texsuite.atlas_load(saved_path)
	defer texsuite.atlas_destroy(&loaded)
	testing.expectf(t, lok && len(lmsg) == 0 && len(loaded.pictures) == 2,
		"saved partial atlas now loads cleanly with 2 pictures: ok=%v msg=%q count=%d", lok, lmsg, len(loaded.pictures))

	// A damaged atlas file via the app still fails and keeps the old clean atlas.
	snapshot := texsuite.atlas_clone(&s.atlas)
	defer texsuite.atlas_destroy(&snapshot)
	damaged := fmt.aprintf("%s/damaged atlas.texatlas", dir)
	defer delete(damaged)
	testing.expect(t, suite_write_text(damaged, "this is not a texatlas file\n"), "write damaged atlas")
	_ = atlas_app_click_rect(&s, fb, suitewindow.ATLAS_TOP_OPEN_RECT)
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Atlas && s.modal == .None, "clean Open requests Open_Atlas before damaged file, got %v", kind)
	damaged_paths := [1]string{damaged}
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Open_Atlas, damaged_paths[:], false, "")
	testing.expect(t, s.modal == .None && !s.atlas_dirty && !s.atlas_force_dirty &&
		suitewindow.atlas_path_string(&s) == saved_path, "damaged atlas open keeps old path and clean state")
	testing.expect(t, atlas_test_content_equal(&s.atlas, &snapshot, false), "damaged atlas open keeps the old atlas")
	testing.expectf(t, strings.contains(suitewindow.status_string(&s), "texatlas"),
		"damaged atlas open shows a message: %q", suitewindow.status_string(&s))
}
