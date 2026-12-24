// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"

SHADER_APP_EDIT_FIXTURE :: `// header comment
textures/entry // name comment
{
    // block comment
    surfaceparm nolightmap
    q3map_custom blockvalue
    cull back
    qer_editorimage textures/ed_first.tga
    {
        map textures/start.tga
        // stage comment
        q3map_stage_custom stagevalue
        blendFunc add
        rgbGen identity
        alphaGen vertex
        alphaFunc GE128
        tcGen base
        tcMod scale 2 2
    }
    {
        map $whiteimage
    }
}
`

@(test)
shader_app_mode_basics_and_state_preservation :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 1

	s.doc.seed += 7
	suitewindow.doc_changed(&s)
	doc_snapshot := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&doc_snapshot)
	testing.expect(t, s.mode == .Texture && s.dirty, "starts in a dirty texture document")
	_ = shader_app_neutral(&s, fb, now)

	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expectf(t, s.mode == .Shader, "Shader mode toggle gave %v", s.mode)
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "shader frame clips a label: %q", s.ctx.label_cut)
	testing.expect(t, texsuite.shader_file_shader_count(&s.shader_file) == 1, "starter shader count")
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "starter shader block exists") {
		testing.expect(t, block.name == "textures/new_shader", "starter shader name")
		testing.expect(t, texsuite.shader_block_stage_count(block) == 1, "starter shader has one stage")
		stage := texsuite.shader_block_stage_at(block, 0)
		if testing.expect(t, stage != nil, "starter shader stage exists") {
			testing.expect(t, texsuite.shader_stage_get_map_kind(stage) == .Whiteimage, "starter stage map is $whiteimage")
			testing.expect(t, texsuite.shader_stage_find_item(stage, .Blend) == nil, "starter stage has no blend item")
			testing.expect(t, texsuite.shader_stage_get_blend(stage).kind == .None, "starter stage blend is None")
		}
	}
	testing.expect(t, !s.shader_dirty, "starter shader is clean")
	testing.expect(t, s.shader_preview_draws == 1, "preview draws once on entry")
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, s.shader_preview_draws == 1, "preview is cached when time is unchanged")
	testing.expect(t, s.shader_preview_pixels != nil && len(s.shader_preview_pixels) == 384 * 192 * 4,
		"preview pixels have the panel size")
	shader_preview_expect_all_opaque(t, s.shader_preview_pixels, "shader mode preview")

	testing.expect(t, suitewindow.shader_set_name(&s, "textures/remembered"), "name edit succeeds")
	testing.expect(t, s.shader_dirty, "edit marks shader dirty")
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, s.shader_preview_draws == 2, "edit triggers one preview redraw")
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, s.shader_preview_draws == 2, "edited preview is cached until time changes")
	edited_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(edited_text)

	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_TEXTURE_MODE_RECT, now)
	testing.expectf(t, s.mode == .Texture && s.modal == .None, "Texture mode switch gave mode=%v modal=%v", s.mode, s.modal)
	testing.expect(t, s.dirty && suite_document_equal(&s.doc, &doc_snapshot), "texture document preserved")
	testing.expect(t, s.shader_dirty && len(edited_text) > 0, "shader dirty state preserved while away")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "texture frame after shader clips a label: %q", s.ctx.label_cut)

	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT, now)
	testing.expectf(t, s.mode == .Atlas && s.modal == .None, "Atlas mode switch gave mode=%v modal=%v", s.mode, s.modal)
	testing.expect(t, len(s.atlas.pictures) == 0 && !s.atlas_dirty, "atlas state preserved")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "atlas frame after shader clips a label: %q", s.ctx.label_cut)

	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, s.mode == .Shader && s.shader_dirty && s.selected_shader == 0, "shader state preserved on return")
	returned_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(returned_text)
	testing.expect(t, returned_text == edited_text, "shader text preserved across mode switches")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "returned shader frame clips a label: %q", s.ctx.label_cut)
}

@(test)
shader_app_preview_redraw_pause_and_resume :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0

	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, suitewindow.shader_set_map_ui_kind(&s, 5), "map changes to $open")
	_ = shader_app_neutral(&s, fb, now)
	if !testing.expect(t, s.shader_preview_pixels != nil && len(s.shader_preview_pixels) == 384 * 192 * 4, "open preview pixels exist") do return
	base_pixels := shader_app_copy_pixels(s.shader_preview_pixels)
	defer delete(base_pixels)
	base_draws := s.shader_preview_draws
	base_time := s.shader_preview_time

	now += 0.1
	_ = shader_app_neutral(&s, fb, now)
	now += 0.1
	_ = shader_app_neutral(&s, fb, now)
	now += 0.1
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.shader_preview_draws >= base_draws + 3, "advancing frames draw preview: %d -> %d", base_draws, s.shader_preview_draws)
	testing.expectf(t, s.shader_preview_time > base_time + 0.2, "preview time advances: %v -> %v", base_time, s.shader_preview_time)
	diffs := shader_preview_right_diff_count(base_pixels, s.shader_preview_pixels, s.shader_preview_panel)
	testing.expectf(t, diffs > 0, "turning ball changes with time, diffs=%d", diffs)
	testing.expect(t, shader_preview_flat_equal(base_pixels, s.shader_preview_pixels, s.shader_preview_panel),
		"flat square stays unchanged for a static shader")

	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PAUSE_RECT, now)
	testing.expect(t, s.shader_preview_paused, "pause button toggles paused")
	paused_draws := s.shader_preview_draws
	paused_time := s.shader_preview_time
	paused_pixels := shader_app_copy_pixels(s.shader_preview_pixels)
	defer delete(paused_pixels)
	for i in 0 ..< 4 {
		now += 0.15
		_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = f32(300 + i * 20), mouse_y = f32(120 + i * 10)}, now)
	}
	testing.expect(t, s.shader_preview_paused, "still paused after frames")
	testing.expect(t, s.shader_preview_draws == paused_draws, "paused frames do not redraw preview")
	testing.expect(t, s.shader_preview_time == paused_time, "paused frames do not advance time")
	testing.expect(t, shader_app_pixels_equal(paused_pixels, s.shader_preview_pixels), "paused pixels stay identical")

	testing.expect(t, suitewindow.shader_set_name(&s, "textures/paused_edit"), "edit while paused succeeds")
	draws_before_edit_frame := s.shader_preview_draws
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, s.shader_preview_draws == draws_before_edit_frame + 1, "edit while paused redraws once")
	testing.expect(t, s.shader_preview_paused && s.shader_preview_time == paused_time, "edit does not advance paused time")
	after_edit_draws := s.shader_preview_draws
	now += 0.2
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, s.shader_preview_draws == after_edit_draws, "paused preview caches again after edit")
	testing.expect(t, s.shader_preview_time == paused_time, "paused time unchanged after edit frames")

	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PAUSE_RECT, now)
	testing.expect(t, !s.shader_preview_paused, "Play button resumes preview")
	resume_draws := s.shader_preview_draws
	resume_time := s.shader_preview_time
	now += 0.2
	_ = shader_app_neutral(&s, fb, now)
	now += 0.2
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.shader_preview_draws > resume_draws, "resumed frames redraw preview: %d -> %d", resume_draws, s.shader_preview_draws)
	testing.expectf(t, s.shader_preview_time > resume_time + 0.3, "resumed time advances: %v -> %v", resume_time, s.shader_preview_time)
}

@(test)
shader_app_edit_fields_helpers_ui_and_undo_redo :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_app_edit_fields")
	defer suite_temp_cleanup(dir)
	fixture_path := fmt.aprintf("%s/entry.shader", dir)
	defer delete(fixture_path)
	if !testing.expect(t, suite_write_text(fixture_path, SHADER_APP_EDIT_FIXTURE), "write shader fixture") do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0

	testing.expect(t, suitewindow.shader_open_path(&s, fixture_path), "open shader fixture")
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "opened shader clips a label: %q", s.ctx.label_cut)
	baseline := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(baseline)

	// Name via UI text field.
	shader_app_type_field(&s, fb, suitewindow.SHADER_NAME_RECT, "textures/renamed", now)
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "edited shader block exists") {
		testing.expect(t, block.name == "textures/renamed", "UI name edit updates block name")
	}
	testing.expect(t, s.shader_dirty, "UI name edit marks dirty")
	edited := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(edited)
	testing.expect(t, shader_contains(edited, "textures/renamed // name comment"), "name edit preserves header comment")
	testing.expect(t, len(s.shader_undo) == 1, "text edit records one undo step")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TOP_UNDO_RECT, now)
	testing.expect(t, !s.shader_dirty, "Undo returns to clean baseline")
	text_after_undo := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(text_after_undo)
	testing.expect(t, text_after_undo == baseline, "Undo restores exact baseline text")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TOP_REDO_RECT, now)
	testing.expect(t, s.shader_dirty, "Redo reapplies edit")
	text_after_redo := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(text_after_redo)
	testing.expect(t, text_after_redo == edited, "Redo restores edited text")
	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, undo = true}, now)
	testing.expect(t, !s.shader_dirty, "Ctrl+Z shortcut undoes shader edit")
	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, redo = true}, now)
	testing.expect(t, s.shader_dirty, "Ctrl+Y shortcut redoes shader edit")
	testing.expect(t, suitewindow.shader_undo(&s), "helper undo")
	testing.expect(t, !s.shader_dirty, "helper undo restores clean baseline")

	// Cull via UI dropdown and helper.
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_CULL_RECT, 2, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "cull block exists") {
		testing.expect(t, texsuite.shader_block_get_cull(block) == "disable", "cull dropdown updates value")
	}
	testing.expect(t, s.shader_dirty, "cull dropdown marks dirty")
	testing.expect(t, suitewindow.shader_undo(&s), "undo cull edit")
	testing.expect(t, !s.shader_dirty, "undo cull returns clean")
	testing.expect(t, suitewindow.shader_set_cull(&s, "front"), "helper cull edit")
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "helper cull block exists") {
		testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "helper cull value")
	}
	testing.expect(t, suitewindow.shader_undo(&s), "undo helper cull")

	// Editor image via UI text field.
	shader_app_type_field(&s, fb, suitewindow.SHADER_EDITORIMAGE_RECT, "textures/ed_ui.tga", now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "editorimage block exists") {
		testing.expect(t, texsuite.shader_block_get_editorimage(block) == "textures/ed_ui.tga", "UI editorimage edit")
	}
	testing.expect(t, s.shader_dirty, "editorimage edit marks dirty")
	editor_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(editor_text)
	testing.expect(t, shader_contains(editor_text, "q3map_custom blockvalue"), "editorimage edit preserves unknown block directive")
	testing.expect(t, suitewindow.shader_undo(&s), "undo editorimage edit")
	testing.expect(t, !s.shader_dirty, "undo editorimage clean")

	// Surfaceparm via UI text field, Add, and Remove buttons.
	shader_app_type_field(&s, fb, suitewindow.SHADER_PARM_INPUT_RECT, "solid", now)
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PARM_ADD_RECT, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "surfaceparm block exists") {
		testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 2, "UI surfaceparm add count")
		testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 1) == "solid", "UI surfaceparm add value")
	}
	testing.expect(t, s.selected_surfaceparm == 1, "added surfaceparm selected")
	testing.expect(t, s.shader_parm_input_len == 0, "surfaceparm input cleared after add")
	testing.expect(t, s.shader_dirty, "surfaceparm add dirty")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PARM_REMOVE_RECT, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "surfaceparm remove block exists") {
		testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 1, "UI surfaceparm remove count")
		testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 0) == "nolightmap", "UI surfaceparm remove keeps first")
	}
	testing.expect(t, suitewindow.shader_undo(&s), "undo surfaceparm remove")
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "surfaceparm undo block exists") {
		testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 2, "undo remove restores surfaceparm")
	}
	testing.expect(t, suitewindow.shader_undo(&s), "undo surfaceparm add")
	testing.expect(t, !s.shader_dirty, "undo surfaceparm add clean")

	// Coalesced typing in one field is one undo step.
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_NAME_RECT, now)
	_ = shader_app_frame(&s, fb, shader_app_text_input("textures/co"), now)
	_ = shader_app_frame(&s, fb, shader_app_text_input("alesced"), now)
	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, enter = true}, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "coalesced block exists") {
		testing.expect(t, block.name == "textures/coalesced", "coalesced typing result")
	}
	testing.expect(t, len(s.shader_undo) == 1, "typing frames in one field coalesce to one undo step")
	testing.expect(t, suitewindow.shader_undo(&s), "undo coalesced typing")
	testing.expect(t, !s.shader_dirty, "undo coalesced typing restores baseline")
}

@(test)
shader_app_shader_and_stage_structure_ui_and_helpers :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_app_structure")
	defer suite_temp_cleanup(dir)
	fixture_path := fmt.aprintf("%s/structure.shader", dir)
	defer delete(fixture_path)
	fixture := `textures/alpha {
    {
        map textures/one.tga
    }
    {
        map textures/two.tga
    }
}
textures/beta {
    {
        map $whiteimage
    }
}
`
	if !testing.expect(t, suite_write_text(fixture_path, fixture), "write structure fixture") do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_open_path(&s, fixture_path), "open structure fixture")
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, texsuite.shader_file_shader_count(&s.shader_file) == 2, "structure fixture has two shaders")
	testing.expect(t, s.selected_shader == 0 && s.selected_stage == 0, "fixture selection starts at 0,0")

	_ = shader_app_click_list_row(&s, fb, suitewindow.SHADER_LIST_RECT, 1, suitewindow.SHADER_LIST_ROW_H, now)
	testing.expect(t, s.selected_shader == 1, "shader list click selects second shader")
	testing.expect(t, suitewindow.shader_select_shader(&s, 0), "helper shader select")
	testing.expect(t, s.selected_shader == 0, "helper selects first shader")

	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_ADD_RECT, now)
	testing.expect(t, texsuite.shader_file_shader_count(&s.shader_file) == 3, "UI add shader count")
	testing.expect(t, s.selected_shader == 2, "UI add selects new shader")
	added := texsuite.shader_file_shader_at(&s.shader_file, 2)
	if testing.expect(t, added != nil, "UI added shader exists") {
		testing.expect(t, added.name == "textures/new_shader", "UI added shader default name")
		testing.expect(t, texsuite.shader_block_stage_count(added) == 1, "UI added shader has one stage")
	}
	testing.expect(t, s.shader_dirty, "UI add shader marks dirty")
	testing.expect(t, suitewindow.shader_undo(&s), "undo UI add shader")
	testing.expect(t, texsuite.shader_file_shader_count(&s.shader_file) == 2, "undo restores shader count")
	testing.expect(t, !s.shader_dirty, "undo add shader returns clean")

	custom1 := suitewindow.shader_add_shader(&s, "textures/custom")
	testing.expect(t, custom1 == 2, "helper add custom shader index")
	custom2 := suitewindow.shader_add_shader(&s, "textures/custom")
	testing.expect(t, custom2 == 3, "helper duplicate custom shader index")
	dup := texsuite.shader_file_shader_at(&s.shader_file, custom2)
	if testing.expect(t, dup != nil, "duplicate custom shader exists") {
		testing.expect(t, dup.name == "textures/custom_2", "duplicate custom shader gets unique name")
	}
	testing.expect(t, s.selected_shader == custom2, "helper add selects shader")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_REMOVE_RECT, now)
	testing.expect(t, texsuite.shader_file_shader_count(&s.shader_file) == 3, "UI remove selected shader")
	testing.expect(t, s.selected_shader == 2, "selection adjusts after UI remove")
	testing.expect(t, suitewindow.shader_remove_shader(&s, 0), "helper remove first shader")
	testing.expect(t, texsuite.shader_file_shader_count(&s.shader_file) == 2, "helper remove shader count")
	remaining := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, remaining != nil, "remaining shader exists") {
		testing.expect(t, remaining.name == "textures/beta", "helper remove removes expected shader")
	}

	// Reset to baseline for stage structure tests.
	testing.expect(t, suitewindow.shader_open_path(&s, fixture_path), "reopen structure fixture")
	_ = shader_app_neutral(&s, fb, now)
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil && texsuite.shader_block_stage_count(block) == 2, "stage fixture block has two stages") do return
	_ = shader_app_click_list_row(&s, fb, suitewindow.SHADER_STAGES_LIST_RECT, 1, suitewindow.SHADER_STAGE_ROW_H, now)
	testing.expect(t, s.selected_stage == 1, "stage list click selects stage 1")
	_ = shader_app_click_list_row(&s, fb, suitewindow.SHADER_STAGES_LIST_RECT, 0, suitewindow.SHADER_STAGE_ROW_H, now)
	testing.expect(t, s.selected_stage == 0, "stage list click selects stage 0")

	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_STAGE_ADD_RECT, now)
	testing.expect(t, texsuite.shader_block_stage_count(block) == 3, "UI add stage count")
	testing.expect(t, s.selected_stage == 2, "UI add stage selects new stage")
	testing.expect(t, suitewindow.shader_set_map_path(&s, "textures/three.tga"), "set new stage map path")
	testing.expect(t, s.shader_dirty, "stage add dirty")

	_ = shader_app_click_list_row(&s, fb, suitewindow.SHADER_STAGES_LIST_RECT, 1, suitewindow.SHADER_STAGE_ROW_H, now)
	testing.expect(t, s.selected_stage == 1, "select middle stage before move")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_STAGE_UP_RECT, now)
	testing.expect(t, s.selected_stage == 0, "UI move stage up updates selection")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 0), "textures/two.tga", "UI move up stage0")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/one.tga", "UI move up stage1")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 2), "textures/three.tga", "UI move up stage2")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_STAGE_DOWN_RECT, now)
	testing.expect(t, s.selected_stage == 1, "UI move stage down updates selection")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 0), "textures/one.tga", "UI move down stage0")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/two.tga", "UI move down stage1")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 2), "textures/three.tga", "UI move down stage2")

	testing.expect(t, suitewindow.shader_select_stage(&s, 2), "select stage 2 before helper move")
	testing.expect(t, suitewindow.shader_move_stage(&s, 2, -1), "helper move stage index/delta")
	testing.expect(t, s.selected_stage == 1, "helper move follows moved selected stage")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/three.tga", "helper moved stage slot1")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 2), "textures/two.tga", "helper moved stage slot2")
	testing.expect(t, suitewindow.shader_move_stage(&s, 1), "helper move selected down")
	testing.expect(t, s.selected_stage == 2, "helper move selected down updates selection")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/two.tga", "helper moved down slot1")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 2), "textures/three.tga", "helper moved down slot2")
	testing.expect(t, suitewindow.shader_select_stage(&s, 0), "select first stage for bounds")
	testing.expect(t, !suitewindow.shader_move_stage(&s, -1), "move selected first stage up is refused")
	testing.expect(t, !suitewindow.shader_move_stage(&s, 2, 1), "move last stage down is refused")

	_ = shader_app_click_list_row(&s, fb, suitewindow.SHADER_STAGES_LIST_RECT, 1, suitewindow.SHADER_STAGE_ROW_H, now)
	testing.expect(t, s.selected_stage == 1, "select stage 1 before remove")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_STAGE_REMOVE_RECT, now)
	testing.expect(t, texsuite.shader_block_stage_count(block) == 2, "UI remove stage count")
	testing.expect(t, s.selected_stage == 1, "UI remove stage keeps valid selection")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 0), "textures/one.tga", "stage after remove slot0")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/three.tga", "stage after remove slot1")
	testing.expect(t, suitewindow.shader_undo(&s), "undo stage remove")
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "block after undo exists") {
		testing.expect(t, texsuite.shader_block_stage_count(block) == 3, "undo restores stage count")
		testing.expect(t, texsuite.shader_block_stage_count(block) == 3, "undo restored three stages")
	}
	extra := suitewindow.shader_add_stage(&s)
	testing.expect(t, extra == 3, "helper add stage index")
	testing.expect(t, suitewindow.shader_remove_stage(&s, extra), "helper remove stage")
	testing.expect(t, s.shader_dirty, "stage edits keep dirty")
}

@(test)
shader_app_stage_fields_map_blend_generators_and_tcmods :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_app_stage_fields")
	defer suite_temp_cleanup(dir)
	fixture_path := fmt.aprintf("%s/stage.shader", dir)
	defer delete(fixture_path)
	if !testing.expect(t, suite_write_text(fixture_path, SHADER_APP_EDIT_FIXTURE), "write stage field fixture") do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_open_path(&s, fixture_path), "open stage field fixture")
	_ = shader_app_neutral(&s, fb, now)

	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "stage field block exists") do return
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "stage field stage exists") do return

	// Map kinds, path, frames and frequency.
	testing.expect(t, suitewindow.shader_set_map_ui_kind(&s, 1), "map kind UI helper clampmap")
	item := texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "clampmap item exists") {
		testing.expect(t, item.map_data.kind == .ClampMap && item.map_data.path == "textures/start.tga", "clampmap preserves path")
	}
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_MAP_KIND_RECT, 2, now)
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "lightmap item exists") {
		testing.expect(t, item.map_data.kind == .Lightmap, "$lightmap dropdown selection")
	}
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_MAP_KIND_RECT, 3, now)
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "whiteimage item exists") {
		testing.expect(t, item.map_data.kind == .Whiteimage, "$whiteimage dropdown selection")
	}
	testing.expect(t, suitewindow.shader_set_map_ui_kind(&s, 4), "helper animMap kind")
	testing.expect(t, suitewindow.shader_set_map_frames_text(&s, "textures/f1.tga, textures/f2.tga"), "helper frames text")
	testing.expect(t, suitewindow.shader_set_map_freq(&s, 2.5), "helper map freq")
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "animMap item exists") {
		testing.expect(t, item.map_data.kind == .AnimMap, "animMap kind")
		shader_expect_f32(t, item.map_data.freq, 2.5, 1e-4, "animMap freq")
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/f1.tga", "textures/f2.tga"}, "animMap frames")
	}
	shader_app_type_field(&s, fb, suitewindow.SHADER_MAP_FRAMES_RECT, "textures/g1.tga, textures/g2.tga, textures/g3.tga", now)
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "UI frames item exists") {
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/g1.tga", "textures/g2.tga", "textures/g3.tga"}, "UI map frames")
		shader_expect_f32(t, item.map_data.freq, 2.5, 1e-4, "UI frames preserves freq")
	}
	testing.expect(t, suitewindow.shader_set_map_ui_kind(&s, 0), "helper map kind from animMap")
	shader_app_type_field(&s, fb, suitewindow.SHADER_MAP_PATH_RECT, "textures/ui_path.tga", now)
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "UI path item exists") {
		testing.expect(t, item.map_data.kind == .Map && item.map_data.path == "textures/ui_path.tga", "UI map path edit")
	}

	// Blend modes and GL pair.
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_BLEND_RECT, 2, now)
	testing.expect(t, texsuite.shader_stage_get_blend(stage).kind == .Filter, "blend dropdown filter")
	testing.expect(t, suitewindow.shader_set_blend_kind(&s, .Blend), "helper blend kind blend")
	testing.expect(t, texsuite.shader_stage_get_blend(stage).kind == .Blend, "helper blend kind value")
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_BLEND_RECT, 4, now)
	blend := texsuite.shader_stage_get_blend(stage)
	testing.expect(t, blend.kind == .GlPair && blend.src == "GL_SRC_ALPHA" && blend.dst == "GL_ONE_MINUS_SRC_ALPHA",
		"GL pair dropdown uses default pair")
	shader_app_type_field(&s, fb, suitewindow.SHADER_BLEND_SRC_RECT, "GL_ONE", now)
	blend = texsuite.shader_stage_get_blend(stage)
	testing.expect(t, blend.kind == .GlPair && blend.src == "GL_ONE" && blend.dst == "GL_ONE_MINUS_SRC_ALPHA",
		"UI blend src edit")
	shader_app_type_field(&s, fb, suitewindow.SHADER_BLEND_DST_RECT, "GL_ZERO", now)
	blend = texsuite.shader_stage_get_blend(stage)
	testing.expect(t, blend.kind == .GlPair && blend.src == "GL_ONE" && blend.dst == "GL_ZERO", "UI blend dst edit")
	testing.expect(t, suitewindow.shader_set_blend_gl(&s, "GL_SRC_ALPHA", "GL_ONE"), "helper blend GL pair")
	blend = texsuite.shader_stage_get_blend(stage)
	testing.expect(t, blend.kind == .GlPair && blend.src == "GL_SRC_ALPHA" && blend.dst == "GL_ONE", "helper GL pair values")
	testing.expect(t, suitewindow.shader_set_blend_kind(&s, .Add), "helper blend add")
	testing.expect(t, texsuite.shader_stage_get_blend(stage).kind == .Add, "helper blend add value")

	// rgbGen.
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_RGBGEN_RECT, 3, now)
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage).kind == .Const, "rgbGen dropdown const")
	testing.expect(t, suitewindow.shader_set_rgb_const(&s, 0.25, 0.5, 0.75), "helper rgbGen const")
	rgb := texsuite.shader_stage_get_rgb_gen(stage)
	testing.expect(t, rgb.kind == .Const, "rgbGen const kind")
	shader_expect_f32(t, rgb.color[0], 0.25, 1e-4, "rgbGen const r")
	shader_expect_f32(t, rgb.color[1], 0.5, 1e-4, "rgbGen const g")
	shader_expect_f32(t, rgb.color[2], 0.75, 1e-4, "rgbGen const b")
	testing.expect(t, suitewindow.shader_set_rgb_gen_kind(&s, .Wave), "helper rgbGen wave kind")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_func(&s, .Triangle, suitewindow.Shader_Change_Mode.Discrete), "helper rgbGen wave func")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 0, 0.4, suitewindow.Shader_Change_Mode.Discrete), "helper rgbGen wave base")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 1, 0.25, suitewindow.Shader_Change_Mode.Discrete), "helper rgbGen wave amp")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 2, 0.125, suitewindow.Shader_Change_Mode.Discrete), "helper rgbGen wave phase")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 3, 2, suitewindow.Shader_Change_Mode.Discrete), "helper rgbGen wave freq")
	rgb = texsuite.shader_stage_get_rgb_gen(stage)
	testing.expect(t, rgb.kind == .Wave && rgb.func == .Triangle, "rgbGen wave kind/func")
	shader_expect_f32(t, rgb.base, 0.4, 1e-4, "rgbGen wave base")
	shader_expect_f32(t, rgb.amp, 0.25, 1e-4, "rgbGen wave amp")
	shader_expect_f32(t, rgb.phase, 0.125, 1e-4, "rgbGen wave phase")
	shader_expect_f32(t, rgb.freq, 2, 1e-4, "rgbGen wave freq")
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_RGBGEN_RECT, 0, now)
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage).kind == .Identity, "rgbGen dropdown identity")

	// alphaGen and alphaFunc.
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_ALPHAGEN_RECT, 4, now)
	testing.expect(t, texsuite.shader_stage_get_alpha_gen(stage).kind == .Portal, "alphaGen dropdown portal")
	testing.expect(t, suitewindow.shader_set_alpha_gen_kind(&s, .Const), "helper alphaGen const kind")
	testing.expect(t, suitewindow.shader_set_alpha_const(&s, 0.75), "helper alphaGen const")
	alpha := texsuite.shader_stage_get_alpha_gen(stage)
	testing.expect(t, alpha.kind == .Const, "alphaGen const kind")
	shader_expect_f32(t, alpha.alpha, 0.75, 1e-4, "alphaGen const value")
	testing.expect(t, suitewindow.shader_set_alpha_gen_kind(&s, .Wave), "helper alphaGen wave kind")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_func(&s, .Sawtooth, suitewindow.Shader_Change_Mode.Discrete), "helper alphaGen wave func")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 0, 0.125, suitewindow.Shader_Change_Mode.Discrete), "helper alphaGen wave base")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 1, 0.4, suitewindow.Shader_Change_Mode.Discrete), "helper alphaGen wave amp")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 2, 0.25, suitewindow.Shader_Change_Mode.Discrete), "helper alphaGen wave phase")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 3, 1.5, suitewindow.Shader_Change_Mode.Discrete), "helper alphaGen wave freq")
	alpha = texsuite.shader_stage_get_alpha_gen(stage)
	testing.expect(t, alpha.kind == .Wave && alpha.func == .Sawtooth, "alphaGen wave kind/func")
	shader_expect_f32(t, alpha.base, 0.125, 1e-4, "alphaGen wave base")
	shader_expect_f32(t, alpha.amp, 0.4, 1e-4, "alphaGen wave amp")
	shader_expect_f32(t, alpha.phase, 0.25, 1e-4, "alphaGen wave phase")
	shader_expect_f32(t, alpha.freq, 1.5, 1e-4, "alphaGen wave freq")

	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_ALPHAFUNC_RECT, 2, now)
	af := texsuite.shader_stage_get_alpha_func(stage)
	testing.expect(t, af.has && af.func == "LT128", "alphaFunc dropdown LT128")
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_ALPHAFUNC_RECT, 0, now)
	af = texsuite.shader_stage_get_alpha_func(stage)
	testing.expect(t, !af.has, "alphaFunc dropdown None clears")
	testing.expect(t, suitewindow.shader_set_alpha_func(&s, "GE128"), "helper alphaFunc GE128")
	af = texsuite.shader_stage_get_alpha_func(stage)
	testing.expect(t, af.has && af.func == "GE128", "helper alphaFunc value")

	// tcGen.
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_TCGEN_RECT, 1, now)
	testing.expect(t, texsuite.shader_stage_get_tc_gen(stage) == .Environment, "tcGen dropdown environment")
	testing.expect(t, suitewindow.shader_set_tc_gen(&s, .Base), "helper tcGen base")
	testing.expect(t, texsuite.shader_stage_get_tc_gen(stage) == .Base, "helper tcGen base value")

	// tcMods: all five kinds via helpers, plus UI add/remove/selection.
	testing.expect(t, suitewindow.shader_select_tcmod(&s, 0), "select initial scale tcMod")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 0, 3, .Discrete), "helper tcMod scale s")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 1, 4, .Discrete), "helper tcMod scale t")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Scroll) == 1, "helper add scroll index")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 0, 0.25, .Discrete), "helper tcMod scroll s")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 1, -0.5, .Discrete), "helper tcMod scroll t")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Rotate) == 2, "helper add rotate index")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 2, 90, .Discrete), "helper tcMod rotate")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Stretch) == 3, "helper add stretch index")
	testing.expect(t, suitewindow.shader_apply_tcmod_func(&s, .Triangle, .Discrete), "helper tcMod stretch func")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 3, 1.5, .Discrete), "helper tcMod stretch base")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 4, 0.2, .Discrete), "helper tcMod stretch amp")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 5, 0.1, .Discrete), "helper tcMod stretch phase")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 6, 0.75, .Discrete), "helper tcMod stretch freq")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Turb) == 4, "helper add turb index")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 3, 0.25, .Discrete), "helper tcMod turb base")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 4, 0.5, .Discrete), "helper tcMod turb amp")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 5, 0.125, .Discrete), "helper tcMod turb phase")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 6, 1.5, .Discrete), "helper tcMod turb freq")
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 5, "all five tcMod kinds present")
	scale_mod := texsuite.shader_stage_tcmod_at(stage, 0)
	testing.expect(t, scale_mod.kind == .Scale, "scale tcMod kind")
	shader_expect_f32(t, scale_mod.s, 3, 1e-4, "scale tcMod s")
	shader_expect_f32(t, scale_mod.t, 4, 1e-4, "scale tcMod t")
	scroll_mod := texsuite.shader_stage_tcmod_at(stage, 1)
	testing.expect(t, scroll_mod.kind == .Scroll, "scroll tcMod kind")
	shader_expect_f32(t, scroll_mod.s, 0.25, 1e-4, "scroll tcMod s")
	shader_expect_f32(t, scroll_mod.t, -0.5, 1e-4, "scroll tcMod t")
	rotate_mod := texsuite.shader_stage_tcmod_at(stage, 2)
	testing.expect(t, rotate_mod.kind == .Rotate, "rotate tcMod kind")
	shader_expect_f32(t, rotate_mod.angle, 90, 1e-4, "rotate tcMod angle")
	stretch_mod := texsuite.shader_stage_tcmod_at(stage, 3)
	testing.expect(t, stretch_mod.kind == .Stretch && stretch_mod.func == .Triangle, "stretch tcMod kind/func")
	shader_expect_f32(t, stretch_mod.base, 1.5, 1e-4, "stretch tcMod base")
	shader_expect_f32(t, stretch_mod.amp, 0.2, 1e-4, "stretch tcMod amp")
	stretch_phase := stretch_mod.phase
	shader_expect_f32(t, stretch_phase, 0.1, 1e-4, "stretch tcMod phase")
	shader_expect_f32(t, stretch_mod.freq, 0.75, 1e-4, "stretch tcMod freq")
	turb_mod := texsuite.shader_stage_tcmod_at(stage, 4)
	testing.expect(t, turb_mod.kind == .Turb && turb_mod.func == .Sin, "turb tcMod kind/func")
	shader_expect_f32(t, turb_mod.base, 0.25, 1e-4, "turb tcMod base")
	shader_expect_f32(t, turb_mod.amp, 0.5, 1e-4, "turb tcMod amp")
	shader_expect_f32(t, turb_mod.phase, 0.125, 1e-4, "turb tcMod phase")
	shader_expect_f32(t, turb_mod.freq, 1.5, 1e-4, "turb tcMod freq")

	_ = shader_app_click_list_row(&s, fb, suitewindow.SHADER_TCMOD_LIST_RECT, 1, suitewindow.SHADER_TCMOD_ROW_H, now)
	testing.expect(t, s.selected_tcmod == 1, "tcMod list click selects row")
	shader_app_click_dropdown(&s, fb, suitewindow.SHADER_TCMOD_TYPE_RECT, 1, now)
	testing.expect(t, s.shader_tcmod_type_choice == 1, "tcMod type dropdown selects scale")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TCMOD_ADD_RECT, now)
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 6, "UI tcMod add count")
	if testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 6, "UI tcMod count stable") {
		ui_added := texsuite.shader_stage_tcmod_at(stage, 5)
		testing.expect(t, ui_added.kind == .Scale, "UI added tcMod uses selected type")
		shader_expect_f32(t, ui_added.s, 1, 1e-4, "UI added tcMod default s")
		shader_expect_f32(t, ui_added.t, 1, 1e-4, "UI added tcMod default t")
	}
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_TCMOD_REMOVE_RECT, now)
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 5, "UI tcMod remove count")
	testing.expect(t, suitewindow.shader_remove_tcmod(&s, 1), "helper remove scroll tcMod")
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 4, "helper remove tcMod count")

	// Serialized text survives raw comments/unknowns and parses back identically.
	out := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(out)
	testing.expect(t, shader_contains(out, "// header comment"), "header comment survives")
	testing.expect(t, shader_contains(out, "// block comment"), "block comment survives")
	testing.expect(t, shader_contains(out, "q3map_custom blockvalue"), "unknown block directive survives")
	testing.expect(t, shader_contains(out, "// stage comment"), "stage comment survives")
	testing.expect(t, shader_contains(out, "q3map_stage_custom stagevalue"), "unknown stage directive survives")
	testing.expect(t, shader_contains(out, "clampmap textures/start.tga") || shader_contains(out, "map textures/ui_path.tga"),
		"map line is serialized")
	testing.expect(t, shader_contains(out, "blendFunc add"), "blend line serialized")
	testing.expect(t, shader_contains(out, "rgbGen identity"), "rgbGen line serialized")
	testing.expect(t, shader_contains(out, "alphaGen wave sawtooth 0.125 0.4 0.25 1.5"), "alphaGen wave serialized")
	testing.expect(t, shader_contains(out, "alphaFunc GE128"), "alphaFunc serialized")
	testing.expect(t, shader_contains(out, "tcGen base"), "tcGen serialized")
	testing.expect(t, shader_contains(out, "tcMod scale 3 4"), "scale tcMod serialized")
	testing.expect(t, shader_contains(out, "tcMod rotate 90"), "rotate tcMod serialized")
	testing.expect(t, shader_contains(out, "tcMod stretch triangle 1.5 0.2 0.1 0.75"), "stretch tcMod serialized")
	testing.expect(t, shader_contains(out, "tcMod turb 0.25 0.5 0.125 1.5"), "turb tcMod serialized")
	reparsed := texsuite.shader_file_parse(out)
	defer texsuite.shader_file_destroy(&reparsed)
	reparsed_out := texsuite.shader_file_to_string(&reparsed)
	defer delete(reparsed_out)
	testing.expect(t, reparsed_out == out, "edited stage text reparses and reserializes identically")
	_ = shader_app_neutral(&s, fb, now)
	testing.expectf(t, s.ctx.labels_cut == 0, "fully populated shader frame clips a label: %q", s.ctx.label_cut)
}

@(test)
shader_app_preview_open_texture_file_and_missing :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	_ = shader_app_neutral(&s, fb, now)

	testing.expect(t, suitewindow.shader_set_map_ui_kind(&s, 5), "set map to open texture")
	_ = shader_app_neutral(&s, fb, now)
	testing.expect(t, s.shader_open_synced, "open texture synced to texture document")
	testing.expect(t, texsuite.shader_preview_missing_count(&s.shader_preview) == 0, "open texture is not missing")
	testing.expect(t, s.shader_preview_pixels != nil, "open preview rendered")
	shader_app_expect_preview_matches_cached(t, &s, "open texture preview matches cached document")
	before_open_pixels := shader_app_copy_pixels(s.shader_preview_pixels)
	defer delete(before_open_pixels)

	s.doc.seed += 777
	suitewindow.doc_changed(&s)
	testing.expect(t, !s.shader_open_synced, "doc change invalidates open texture sync")
	testing.expect(t, suitewindow.shader_sync_open_texture(&s), "shader_sync_open_texture refreshes open texture")
	testing.expect(t, s.shader_open_synced, "sync sets open synced flag")
	testing.expect(t, !suitewindow.shader_sync_open_texture(&s), "second sync is a no-op")
	_ = shader_app_neutral(&s, fb, now)
	shader_app_expect_preview_matches_cached(t, &s, "synced open texture matches new document")
	open_diffs := shader_preview_flat_diff_count(before_open_pixels, s.shader_preview_pixels, s.shader_preview_panel)
	testing.expectf(t, open_diffs > 0, "open texture pixels update after document change, diffs=%d", open_diffs)

	// Change Texture mode document and return to Shader to sync through the frame.
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_TEXTURE_MODE_RECT, now)
	s.doc.seed += 999
	suitewindow.doc_changed(&s)
	testing.expect(t, !s.shader_open_synced, "texture edit invalidates open sync")
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, s.mode == .Shader && s.shader_open_synced, "returning to Shader syncs open texture")
	_ = shader_app_neutral(&s, fb, now)
	shader_app_expect_preview_matches_cached(t, &s, "returning to Shader updates preview pixels")

	// File maps relative to the saved shader directory (PNG and TGA).
	dir := suite_temp_dir("shader_app_preview_files")
	defer suite_temp_cleanup(dir)
	png_path := fmt.aprintf("%s/tile_png.png", dir)
	defer delete(png_path)
	tga_path := fmt.aprintf("%s/tile_tga.tga", dir)
	defer delete(tga_path)
	if !testing.expect(t, shader_preview_write_solid_png(png_path, 30, 180, 220, 4, 4), "write tile png") do return
	if !testing.expect(t, shader_preview_write_solid_tga(tga_path, 220, 90, 40, 4, 4), "write tile tga") do return
	shader_path := fmt.aprintf("%s/maps.shader", dir)
	defer delete(shader_path)
	maps_text := `textures/file_tga {
    {
        map tile_tga.tga
    }
}
textures/file_png {
    {
        map tile_png
    }
}
`
	if !testing.expect(t, suite_write_text(shader_path, maps_text), "write maps shader") do return
	file_s := suitewindow.state_init()
	defer suitewindow.state_destroy(&file_s)
	file_fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(file_fb)
	_ = shader_app_click_rect(&file_s, file_fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_open_path(&file_s, shader_path), "open maps shader")
	testing.expect(t, file_s.shader_preview.shader_dir == dir, "shader preview dir matches shader directory")
	_ = shader_app_neutral(&file_s, file_fb, now)
	testing.expect(t, texsuite.shader_preview_missing_count(&file_s.shader_preview) == 0, "tga map loaded")
	testing.expect(t, len(suitewindow.shader_missing_string(&file_s)) == 0, "no missing string for tga")
	shader_preview_expect_flat_solid(t, file_s.shader_preview_pixels, file_s.shader_preview_panel, [3]u8{220, 90, 40}, "relative tga map flat colour")
	testing.expect(t, suitewindow.shader_select_shader(&file_s, 1), "select png map shader")
	_ = shader_app_neutral(&file_s, file_fb, now)
	testing.expect(t, texsuite.shader_preview_missing_count(&file_s.shader_preview) == 0, "extensionless png map loaded")
	shader_preview_expect_flat_solid(t, file_s.shader_preview_pixels, file_s.shader_preview_panel, [3]u8{30, 180, 220}, "relative extensionless png map flat colour")

	// Missing map and broken PNG render checker and report names.
	missing_dir := fmt.aprintf("%s/missing_case", dir)
	defer delete(missing_dir)
	_ = os.make_directory_all(missing_dir)
	broken_path := fmt.aprintf("%s/broken.png", missing_dir)
	defer delete(broken_path)
	testing.expect(t, suite_write_text(broken_path, "not a png"), "write broken png")
	missing_shader_path := fmt.aprintf("%s/missing.shader", missing_dir)
	defer delete(missing_shader_path)
	missing_text := `textures/missing_map {
    {
        map missing_tex.tga
    }
}
textures/broken_map {
    {
        map broken.png
    }
}
`
	if !testing.expect(t, suite_write_text(missing_shader_path, missing_text), "write missing shader") do return
	missing_s := suitewindow.state_init()
	defer suitewindow.state_destroy(&missing_s)
	missing_fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(missing_fb)
	_ = shader_app_click_rect(&missing_s, missing_fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_open_path(&missing_s, missing_shader_path), "open missing shader")
	testing.expect(t, texsuite.shader_preview_missing_count(&missing_s.shader_preview) == 1, "one missing token recorded")
	testing.expectf(t, suitewindow.shader_missing_string(&missing_s) == "Missing: missing_tex.tga",
		"missing string got %s", suitewindow.shader_missing_string(&missing_s))
	testing.expect(t, shader_contains(suitewindow.status_string(&missing_s), "missing_tex.tga"), "status names missing token")
	draws_before := missing_s.shader_preview_draws
	_ = shader_app_neutral(&missing_s, missing_fb, now)
	testing.expect(t, missing_s.shader_preview_draws == draws_before + 1, "missing map preview draws")
	shader_preview_expect_checker_flat(t, missing_s.shader_preview_pixels, missing_s.shader_preview_panel, "missing map checker")
	shader_preview_expect_all_opaque(t, missing_s.shader_preview_pixels, "missing map preview opaque")

	testing.expect(t, suitewindow.shader_select_shader(&missing_s, 1), "select broken map shader")
	testing.expect(t, texsuite.shader_preview_missing_count(&missing_s.shader_preview) == 1, "broken png recorded missing")
	testing.expectf(t, suitewindow.shader_missing_string(&missing_s) == "Missing: broken.png",
		"broken missing string got %s", suitewindow.shader_missing_string(&missing_s))
	testing.expect(t, shader_contains(suitewindow.status_string(&missing_s), "broken.png"), "status names broken png")
	_ = shader_app_neutral(&missing_s, missing_fb, now)
	shader_preview_expect_checker_flat(t, missing_s.shader_preview_pixels, missing_s.shader_preview_panel, "broken png checker")
	draws_before_refresh := missing_s.shader_preview_draws
	suitewindow.refresh_shader_preview(&missing_s)
	testing.expect(t, missing_s.shader_preview_dirty, "refresh marks preview dirty")
	_ = shader_app_neutral(&missing_s, missing_fb, now)
	testing.expect(t, missing_s.shader_preview_draws == draws_before_refresh + 1, "refresh draws preview once")
	shader_preview_expect_checker_flat(t, missing_s.shader_preview_pixels, missing_s.shader_preview_panel, "refreshed broken checker")
}

@(test)
shader_app_undo_redo_and_history_limit :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	for i in 1 ..< 42 {
		name := fmt.aprintf("textures/n%d", i)
		testing.expectf(t, suitewindow.shader_set_name(&s, name), "edit %d succeeds", i)
		delete(name)
	}
	testing.expectf(t, len(s.shader_undo) == suitewindow.SHADER_UNDO_LIMIT,
		"undo stack capped at %d, got %d", suitewindow.SHADER_UNDO_LIMIT, len(s.shader_undo))
	for i in 0 ..< suitewindow.SHADER_UNDO_LIMIT {
		testing.expectf(t, suitewindow.shader_undo(&s), "undo %d succeeds", i)
	}
	testing.expect(t, !suitewindow.shader_undo(&s), "undo fails once history limit is exhausted")
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "history limit block exists") {
		testing.expectf(t, block.name == "textures/n9", "history cap leaves edit 9 state, got %s", block.name)
	}
	testing.expect(t, suitewindow.shader_redo(&s), "redo after history cap succeeds")
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "redo block exists") {
		testing.expect(t, block.name == "textures/n10", "redo restores next state")
	}
	testing.expect(t, s.shader_dirty, "restored later edit is dirty")
}
