// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"

@(test)
shader_app_open_save_overwrite_and_failed_open :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_set_name(&s, "textures/save_flow"), "edit before save")
	testing.expect(t, s.shader_dirty && s.shader_path_len == 0, "shader is dirty with no path")

	suitewindow.shader_save(&s, false)
	kind, default_name, _ := suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Shader && default_name == "shader.shader",
		"Save with no path requested kind=%v default=%s", kind, default_name)
	testing.expect(t, s.modal == .None, "Save dialog does not open a modal")

	dir := suite_temp_dir("shader_app_save")
	defer suite_temp_cleanup(dir)
	existing_path := fmt.aprintf("%s/existing.shader", dir)
	defer delete(existing_path)
	testing.expect(t, suite_write_text(existing_path, "old shader bytes"), "write existing sentinel")
	existing_paths: [1]string
	existing_paths[0] = existing_path

	suitewindow.dialog_result_many(&s, .Save_Shader, existing_paths[:], false, "")
	testing.expectf(t, s.modal == .Confirm_Replace_Shader, "existing target asks overwrite, got %v", s.modal)
	testing.expect(t, s.shader_dirty && s.shader_path_len == 0, "overwrite prompt leaves shader dirty with no path")
	old_bytes, old_err := os.read_entire_file(existing_path, context.allocator)
	defer delete(old_bytes)
	testing.expect(t, old_err == nil && shader_bytes_are_text(old_bytes, "old shader bytes"), "file untouched before confirmation")

	_ = shader_app_click_rect(&s, fb, suitewindow.CONFIRM_CANCEL_RECT, now)
	testing.expect(t, s.modal == .None && s.shader_dirty && s.shader_path_len == 0, "Cancel overwrite keeps state")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "Cancel overwrite leaves no dialog request")
	after_cancel, cancel_err := os.read_entire_file(existing_path, context.allocator)
	defer delete(after_cancel)
	testing.expect(t, cancel_err == nil && shader_bytes_are_text(after_cancel, "old shader bytes"), "Cancel overwrite leaves file untouched")

	suitewindow.shader_save(&s, false)
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .Save_Shader, "second Save requests Save_Shader dialog")
	suitewindow.dialog_result_many(&s, .Save_Shader, existing_paths[:], false, "")
	testing.expectf(t, s.modal == .Confirm_Replace_Shader, "overwrite prompt shows again, got %v", s.modal)
	_ = shader_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT, now)
	testing.expect(t, s.modal == .None && !s.shader_dirty && suitewindow.shader_path_string(&s) == existing_path,
		"Replace writes file and clears dirty/path")
	shader_app_expect_file_matches_state(t, &s, existing_path, "overwrite save writes edited shader")

	suitewindow.shader_save(&s, true)
	kind, default_name, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Shader && default_name == "shader.shader",
		"Save as requests Save_Shader: kind=%v default=%s", kind, default_name)
	empty_paths: []string
	suitewindow.dialog_result_many(&s, .Save_Shader, empty_paths, true, "")
	testing.expect(t, !s.shader_dirty && suitewindow.shader_path_string(&s) == existing_path, "cancelled Save as keeps path and clean state")

	testing.expect(t, suitewindow.shader_set_name(&s, "textures/save_as_edit"), "edit before Save as button")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TOP_SAVE_AS_RECT, now)
	kind, default_name, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Save_Shader && default_name == "shader.shader",
		"Save as button requests dialog: kind=%v default=%s", kind, default_name)
	suitewindow.dialog_result_many(&s, .Save_Shader, empty_paths, true, "")
	testing.expect(t, s.shader_dirty && suitewindow.shader_path_string(&s) == existing_path, "cancelled Save as button keeps dirty path")

	new_path := fmt.aprintf("%s/new.shader", dir)
	defer delete(new_path)
	new_paths: [1]string
	new_paths[0] = new_path
	suitewindow.shader_save(&s, true)
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .Save_Shader, "Save as requests dialog again")
	suitewindow.dialog_result_many(&s, .Save_Shader, new_paths[:], false, "")
	testing.expect(t, !s.shader_dirty && suitewindow.shader_path_string(&s) == new_path, "Save as writes new path")
	shader_app_expect_file_matches_state(t, &s, new_path, "save as writes current shader")

	testing.expect(t, suitewindow.shader_set_name(&s, "textures/keep_me"), "edit before failed open")
	before_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(before_text)
	missing_path := fmt.aprintf("%s/missing.shader", dir)
	defer delete(missing_path)
	testing.expect(t, !suitewindow.shader_open_path(&s, missing_path), "missing shader open fails")
	testing.expect(t, len(suitewindow.status_string(&s)) > 0, "failed open sets a status message")
	testing.expect(t, s.shader_dirty && suitewindow.shader_path_string(&s) == new_path, "failed open keeps path and dirty state")
	kept_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(kept_text)
	testing.expect(t, kept_text == before_text, "failed open keeps current shader text")
	missing_paths: [1]string
	missing_paths[0] = missing_path
	suitewindow.dialog_result_many(&s, .Open_Shader, missing_paths[:], false, "")
	testing.expect(t, s.shader_dirty && suitewindow.shader_path_string(&s) == new_path, "failed Open_Shader dialog result keeps old shader")
	kept_again := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(kept_again)
	testing.expect(t, kept_again == before_text, "failed dialog open leaves text unchanged")

	target_path := fmt.aprintf("%s/target.shader", dir)
	defer delete(target_path)
	target_text := `textures/target_a {
    cull back
    {
        map textures/target_one.tga
    }
}
textures/target_b {
    {
        map $whiteimage
    }
}
`
	testing.expect(t, suite_write_text(target_path, target_text), "write target shader")
	target_paths: [1]string
	target_paths[0] = target_path
	suitewindow.dialog_result_many(&s, .Open_Shader, target_paths[:], false, "")
	testing.expect(t, !s.shader_dirty && suitewindow.shader_path_string(&s) == target_path, "successful open sets path and clears dirty")
	testing.expect(t, s.selected_shader == 0 && s.selected_stage == 0, "open resets selection")
	testing.expect(t, s.selected_surfaceparm == -1 && s.selected_tcmod == -1, "open resets sub-selection")
	testing.expect(t, len(s.shader_undo) == 0 && len(s.shader_redo) == 0, "open clears shader history")
	testing.expect(t, s.shader_preview.shader_dir == dir, "open syncs preview directory")
	opened_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(opened_text)
	testing.expect(t, opened_text == target_text, "opened shader text matches file")
	testing.expect(t, shader_contains(suitewindow.status_string(&s), "Opened"), "open status names action")
}

@(test)
shader_app_unsaved_open_save_dont_save_cancel_and_overwrite :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_app_unsaved_open")
	defer suite_temp_cleanup(dir)
	saved_path := fmt.aprintf("%s/saved.shader", dir)
	defer delete(saved_path)
	target_path := fmt.aprintf("%s/target.shader", dir)
	defer delete(target_path)
	saved_text := `textures/saved {
    cull back
    {
        map $whiteimage
    }
}
`
	target_text := `textures/target {
    cull front
    {
        map textures/target.tga
    }
}
`
	if !testing.expect(t, suite_write_text(saved_path, saved_text), "write saved shader") do return
	if !testing.expect(t, suite_write_text(target_path, target_text), "write target shader") do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_open_path(&s, saved_path), "open saved shader")
	testing.expect(t, suitewindow.shader_set_name(&s, "textures/saved_dirty"), "edit dirty shader")
	snapshot := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(snapshot)

	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TOP_OPEN_RECT, now)
	testing.expectf(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Shader && s.unsaved_mode == .Shader,
		"dirty open asks unsaved changes: modal=%v pending=%v mode=%v", s.modal, s.pending_action, s.unsaved_mode)
	testing.expect(t, s.shader_dirty, "dirty open prompt keeps dirty")
	kind, _, _ := suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "no dialog requested before answering prompt")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.modal_ctx.labels_cut == 0 && s.ctx.labels_cut == 0,
		"unsaved prompt clips labels: modal=%q main=%q", s.modal_ctx.label_cut, s.ctx.label_cut)
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT, now)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.shader_dirty, "Cancel keeps dirty shader open")
	testing.expect(t, suitewindow.shader_path_string(&s) == saved_path, "Cancel keeps current path")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "Cancel requests no Open_Shader dialog")
	cancel_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(cancel_text)
	testing.expect(t, cancel_text == snapshot, "Cancel leaves shader text unchanged")

	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, open = true}, now)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Shader, "dirty open input prompts again")
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT, now)
	testing.expect(t, s.modal == .None && s.pending_action == .None, "Don't save closes prompt")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Shader, "Don't save requests Open_Shader, got %v", kind)
	target_paths: [1]string
	target_paths[0] = target_path
	suitewindow.dialog_result_many(&s, .Open_Shader, target_paths[:], false, "")
	testing.expect(t, !s.shader_dirty && suitewindow.shader_path_string(&s) == target_path, "Open_Shader dialog opens target")
	opened := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(opened)
	testing.expect(t, opened == target_text, "opened target text matches file")

	// Save from dirty open prompt with an existing path: overwrite confirm then Open_Shader dialog.
	testing.expect(t, suitewindow.shader_open_path(&s, saved_path), "reopen saved shader")
	testing.expect(t, suitewindow.shader_set_name(&s, "textures/saved_dirty2"), "edit dirty shader again")
	dirty_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(dirty_text)
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TOP_OPEN_RECT, now)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Shader, "dirty open prompt for save branch")
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT, now)
	testing.expectf(t, s.modal == .Confirm_Replace_Shader && s.pending_action == .Open_Shader && s.shader_dirty,
		"Save on dirty open prompts overwrite: modal=%v pending=%v dirty=%v", s.modal, s.pending_action, s.shader_dirty)
	old_file, old_err := os.read_entire_file(saved_path, context.allocator)
	defer delete(old_file)
	testing.expect(t, old_err == nil && shader_bytes_are_text(old_file, saved_text), "file untouched while overwrite prompt is open")
	_ = shader_app_click_rect(&s, fb, suitewindow.CONFIRM_CANCEL_RECT, now)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.shader_dirty, "Cancel overwrite stays dirty")
	testing.expect(t, suitewindow.shader_path_string(&s) == saved_path, "Cancel overwrite keeps saved path")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expect(t, kind == .None, "Cancel overwrite requests no Open_Shader dialog")

	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, open = true}, now)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Open_Shader, "dirty open prompts again")
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT, now)
	testing.expect(t, s.modal == .Confirm_Replace_Shader && s.pending_action == .Open_Shader, "overwrite prompt shows again")
	_ = shader_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT, now)
	testing.expectf(t, s.modal == .None && s.pending_action == .None && !s.shader_dirty && suitewindow.shader_path_string(&s) == saved_path,
		"Replace saves and clears prompt: modal=%v pending=%v dirty=%v", s.modal, s.pending_action, s.shader_dirty)
	shader_app_expect_file_matches_state(t, &s, saved_path, "Replace saves edited shader")
	kind, _, _ = suitewindow.dialog_request(&s)
	testing.expectf(t, kind == .Open_Shader, "after Replace, Open_Shader dialog requested, got %v", kind)
	suitewindow.dialog_result_many(&s, .Open_Shader, target_paths[:], false, "")
	testing.expect(t, suitewindow.shader_path_string(&s) == target_path && !s.shader_dirty, "pending Open_Shader loads target")
	loaded_target := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(loaded_target)
	testing.expect(t, loaded_target == target_text, "pending open loaded target text")
}

@(test)
shader_app_quit_prompts_and_both_dirty_modes_do_not_lose_changes :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0

	clean_quit := shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, now)
	testing.expect(t, clean_quit, "clean quit returns true immediately")
	testing.expect(t, s.modal == .None && s.pending_action == .None && !s.quit_requested, "clean quit opens no modal")

	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_set_name(&s, "textures/quit_dirty"), "make shader dirty before quit")
	shader_snapshot := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(shader_snapshot)
	dirty_quit := shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, now)
	testing.expectf(t, !dirty_quit && s.modal == .Confirm_Unsaved && s.pending_action == .Quit && s.unsaved_mode == .Shader,
		"dirty shader quit prompts: modal=%v pending=%v mode=%v", s.modal, s.pending_action, s.unsaved_mode)
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT, now)
	testing.expect(t, s.modal == .None && s.pending_action == .None && s.shader_dirty && !s.quit_requested,
		"Cancel quit keeps dirty shader open")
	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, now)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.unsaved_mode == .Shader, "second quit prompts shader again")
	dont_quit := shader_app_click_rect(&s, fb, suitewindow.UNSAVED_DONT_SAVE_RECT, now)
	testing.expect(t, dont_quit && s.modal == .None, "Don't save on shader quit requests quit")
	kept_shader := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(kept_shader)
	testing.expect(t, kept_shader == shader_snapshot, "Don't save quit leaves shader content intact for discard")

	// Quit -> Save -> existing path overwrite confirm -> Replace -> quit.
	dir := suite_temp_dir("shader_app_quit")
	defer suite_temp_cleanup(dir)
	save_path := fmt.aprintf("%s/quit.shader", dir)
	defer delete(save_path)
	save_paths: [1]string
	save_paths[0] = save_path
	suitewindow.dialog_result_many(&s, .Save_Shader, save_paths[:], false, "")
	testing.expect(t, !s.shader_dirty && suitewindow.shader_path_string(&s) == save_path, "save establishes path for quit test")
	testing.expect(t, suitewindow.shader_set_name(&s, "textures/quit_saved"), "make shader dirty for save quit")
	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, now)
	testing.expect(t, s.modal == .Confirm_Unsaved && s.pending_action == .Quit && s.unsaved_mode == .Shader, "quit prompts before saving")
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_SAVE_RECT, now)
	testing.expectf(t, s.modal == .Confirm_Replace_Shader && s.pending_action == .Quit,
		"Save in quit flow asks overwrite: modal=%v pending=%v", s.modal, s.pending_action)
	replaced := shader_app_click_rect(&s, fb, suitewindow.CONFIRM_REPLACE_RECT, now)
	testing.expectf(t, s.modal == .None && s.pending_action == .None && replaced && !s.shader_dirty,
		"Replace saves and quits: modal=%v pending=%v quit=%v dirty=%v", s.modal, s.pending_action, replaced, s.shader_dirty)
	shader_app_expect_file_matches_state(t, &s, save_path, "quit Replace writes shader")

	// Both Shader and Texture dirty: both prompt before quitting, no silent loss.
	both := suitewindow.state_init()
	defer suitewindow.state_destroy(&both)
	both_fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(both_fb)
	both_now: f32 = 0
	_ = shader_app_click_rect(&both, both_fb, suitewindow.TOP_SHADER_MODE_RECT, both_now)
	testing.expect(t, suitewindow.shader_set_name(&both, "textures/both_dirty"), "make shader dirty for both-dirty quit")
	both.doc.seed += 55
	suitewindow.doc_changed(&both)
	testing.expect(t, both.shader_dirty && both.dirty, "both shader and texture are dirty")
	doc_snapshot := texsuite.doc_clone(&both.doc)
	defer texsuite.doc_destroy(&doc_snapshot)
	both_shader_snapshot := texsuite.shader_file_to_string(&both.shader_file)
	defer delete(both_shader_snapshot)

	first_quit := shader_app_frame(&both, both_fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, both_now)
	testing.expectf(t, !first_quit && both.modal == .Confirm_Unsaved && both.pending_action == .Quit && both.unsaved_mode == .Shader,
		"both-dirty quit prompts Shader first: modal=%v pending=%v mode=%v", both.modal, both.pending_action, both.unsaved_mode)
	_ = shader_app_click_rect(&both, both_fb, suitewindow.UNSAVED_DONT_SAVE_RECT, both_now)
	testing.expectf(t, both.modal == .Confirm_Unsaved && both.pending_action == .Quit && both.unsaved_mode == .Texture && !both.quit_requested,
		"both-dirty quit then prompts Texture: modal=%v pending=%v mode=%v", both.modal, both.pending_action, both.unsaved_mode)
	_ = shader_app_click_rect(&both, both_fb, suitewindow.UNSAVED_CANCEL_RECT, both_now)
	testing.expect(t, both.modal == .None && both.pending_action == .None && both.shader_dirty && both.dirty && !both.quit_requested,
		"Cancel second prompt keeps both dirty and open")

	_ = shader_app_frame(&both, both_fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, both_now)
	testing.expect(t, both.modal == .Confirm_Unsaved && both.unsaved_mode == .Shader, "both-dirty quit prompts Shader again")
	_ = shader_app_click_rect(&both, both_fb, suitewindow.UNSAVED_DONT_SAVE_RECT, both_now)
	testing.expect(t, both.modal == .Confirm_Unsaved && both.unsaved_mode == .Texture, "both-dirty quit then prompts Texture again")
	final_quit := shader_app_click_rect(&both, both_fb, suitewindow.UNSAVED_DONT_SAVE_RECT, both_now)
	testing.expect(t, final_quit && both.modal == .None, "second Don't save quits")
	testing.expect(t, suite_document_equal(&both.doc, &doc_snapshot), "quit leaves texture document unchanged")
	after_both_shader := texsuite.shader_file_to_string(&both.shader_file)
	defer delete(after_both_shader)
	testing.expect(t, after_both_shader == both_shader_snapshot, "quit leaves shader document unchanged")

	_ = shader_app_click_rect(&both, both_fb, suitewindow.TOP_TEXTURE_MODE_RECT, both_now)
	testing.expectf(t, both.mode == .Texture && both.modal == .None, "mode switch while dirty does not prompt: mode=%v modal=%v", both.mode, both.modal)
	texture_quit := shader_app_frame(&both, both_fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, both_now)
	testing.expectf(t, !texture_quit && both.modal == .Confirm_Unsaved && both.unsaved_mode == .Texture && both.pending_action == .Quit,
		"Texture-mode both-dirty quit prompts Texture first: modal=%v mode=%v", both.modal, both.unsaved_mode)
	_ = shader_app_click_rect(&both, both_fb, suitewindow.UNSAVED_DONT_SAVE_RECT, both_now)
	testing.expect(t, both.modal == .Confirm_Unsaved && both.unsaved_mode == .Shader, "Texture-mode both-dirty quit then prompts Shader")
	_ = shader_app_click_rect(&both, both_fb, suitewindow.UNSAVED_CANCEL_RECT, both_now)
	testing.expect(t, both.modal == .None && both.pending_action == .None && !both.quit_requested && both.shader_dirty && both.dirty,
		"Cancel on Shader prompt keeps everything open and dirty")
}

@(test)
shader_app_labels_fit_in_shader_frames_and_modals :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "shader frame clips a label: %q", s.ctx.label_cut)

	_ = suitewindow.shader_add_shader(&s, "textures/label_extra")
	_ = suitewindow.shader_add_stage(&s)
	_ = suitewindow.shader_add_tcmod(&s, .Scroll)
	_ = suitewindow.shader_apply_tcmod_param(&s, 0, 0.25, .Discrete)
	_ = suitewindow.shader_apply_tcmod_param(&s, 1, 0.5, .Discrete)
	_ = suitewindow.shader_set_map_frames_text(&s, "textures/a.tga, textures/b.tga")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "populated shader frame clips a label: %q", s.ctx.label_cut)

	dir := suite_temp_dir("shader_app_labels")
	defer suite_temp_cleanup(dir)
	existing_path := fmt.aprintf("%s/existing.shader", dir)
	defer delete(existing_path)
	testing.expect(t, suite_write_text(existing_path, "old"), "write existing for modal labels")
	expecting_paths: [1]string
	expecting_paths[0] = existing_path
	suitewindow.dialog_result_many(&s, .Save_Shader, expecting_paths[:], false, "")
	testing.expect(t, s.modal == .Confirm_Replace_Shader, "confirm replace modal opens")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.modal_ctx.labels_cut == 0 && s.ctx.labels_cut == 0,
		"confirm modal clips labels: modal=%q main=%q", s.modal_ctx.label_cut, s.ctx.label_cut)
	_ = shader_app_click_rect(&s, fb, suitewindow.CONFIRM_CANCEL_RECT, now)
	testing.expect(t, s.modal == .None, "confirm modal cancel closes")

	testing.expect(t, suitewindow.shader_set_name(&s, "textures/label_dirty"), "make shader dirty for unsaved labels")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TOP_OPEN_RECT, now)
	testing.expect(t, s.modal == .Confirm_Unsaved, "unsaved modal opens")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.modal_ctx.labels_cut == 0 && s.ctx.labels_cut == 0,
		"unsaved modal clips labels: modal=%q main=%q", s.modal_ctx.label_cut, s.ctx.label_cut)
	_ = shader_app_click_rect(&s, fb, suitewindow.UNSAVED_CANCEL_RECT, now)
	testing.expect(t, s.modal == .None, "unsaved modal cancel closes")
}

@(test)
shader_app_env_gated_artifacts_when_requested :: proc(t: ^testing.T) {
	shader_app_write_artifacts_if_requested(t)
}
