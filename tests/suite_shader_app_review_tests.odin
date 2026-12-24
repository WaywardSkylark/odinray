// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"
import "src:ui"

SHADER_APP_REVIEW_FIXTURE :: `textures/valid {
    qer_editorimage textures/old_ed.tga
    cull back
    {
        map textures/old.tga
        blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
    }
    {
        animMap 2 textures/f1.tga textures/f2.tga
    }
}
`

shader_app_review_invalid_field :: proc(
	t: ^testing.T,
	s: ^suitewindow.State,
	fb: []u32,
	field_rect: ui.Rect,
	id: int,
	text, want_buffer, status_needle: string,
	now: f32,
	what: string,
) {
	before := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(before)
	was_dirty := s.shader_dirty
	was_undo := len(s.shader_undo)
	was_redo := len(s.shader_redo)
	if len(text) == 0 {
		shader_app_clear_field_frames(s, fb, field_rect, now)
		_ = shader_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, enter = true}, now)
	} else {
		shader_app_type_field(s, fb, field_rect, text, now)
	}
	got := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(got)
	testing.expectf(t, got == before, "%s: invalid edit changed shader text", what)
	testing.expectf(t, s.shader_dirty == was_dirty, "%s: invalid edit changed dirty", what)
	testing.expectf(t, len(s.shader_undo) == was_undo && len(s.shader_redo) == was_redo, "%s: invalid edit changed history", what)
	testing.expectf(t, shader_contains(suitewindow.status_string(s), status_needle),
		"%s: status %q missing %q", what, suitewindow.status_string(s), status_needle)
	got_buf := shader_app_field_text(s, id)
	testing.expectf(t, got_buf == want_buffer, "%s: field buffer got %q want %q", what, got_buf, want_buffer)
}


shader_app_cull_label :: proc(s: ^suitewindow.State) -> string {
	names: [6]string
	cur := 0
	n := suitewindow.shader_build_cull_menu(suitewindow.shader_current_block(s), names[:], &cur)
	if cur < 0 || cur >= n do return ""
	return names[cur]
}

shader_app_rgb_gen_label :: proc(s: ^suitewindow.State) -> string {
	names: [16]string
	cur := 0
	n := suitewindow.shader_build_rgb_gen_menu(suitewindow.shader_current_stage(s), names[:], &cur)
	if cur < 0 || cur >= n do return ""
	return names[cur]
}

shader_app_alpha_gen_label :: proc(s: ^suitewindow.State) -> string {
	names: [16]string
	cur := 0
	n := suitewindow.shader_build_alpha_gen_menu(suitewindow.shader_current_stage(s), names[:], &cur)
	if cur < 0 || cur >= n do return ""
	return names[cur]
}

shader_app_tc_gen_label :: proc(s: ^suitewindow.State) -> string {
	names: [8]string
	cur := 0
	n := suitewindow.shader_build_tc_gen_menu(suitewindow.shader_current_stage(s), names[:], &cur)
	if cur < 0 || cur >= n do return ""
	return names[cur]
}

@(test)
shader_app_review_validation_text_fields_and_frames :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_app_review_fields")
	defer suite_temp_cleanup(dir)
	fixture_path := fmt.aprintf("%s/review.shader", dir)
	defer delete(fixture_path)
	if !testing.expect(t, suite_write_text(fixture_path, SHADER_APP_REVIEW_FIXTURE), "write review fixture") do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.shader_open_path(&s, fixture_path), "open review fixture")
	_ = shader_app_neutral(&s, fb, now)
	baseline := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(baseline)
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "review block exists") do return

	invalid_name := [5]string{"bad name", "a{b", "a}b", "a//b", ""}
	for bad in invalid_name {
		shader_app_review_invalid_field(t, &s, fb, suitewindow.SHADER_NAME_RECT, suitewindow.ID_SHADER_NAME, bad,
			"textures/valid", "Name must be one word", now, "invalid name")
	}
	invalid_editor := [3]string{"textures/a b.tga", "a}b", "a//b"}
	for bad in invalid_editor {
		shader_app_review_invalid_field(t, &s, fb, suitewindow.SHADER_EDITORIMAGE_RECT, suitewindow.ID_SHADER_EDITORIMAGE, bad,
			"textures/old_ed.tga", "Picture paths must be", now, "invalid editorimage")
	}
	for bad in ([4]string{"textures/a b.tga", "a{b", "a//b", ""}) {
		shader_app_review_invalid_field(t, &s, fb, suitewindow.SHADER_MAP_PATH_RECT, suitewindow.ID_SHADER_MAP_PATH, bad,
			"textures/old.tga", "Picture paths must be", now, "invalid map path")
	}
	for bad in ([4]string{"GL_ONE TWO", "a{b", "a//b", ""}) {
		shader_app_review_invalid_field(t, &s, fb, suitewindow.SHADER_BLEND_SRC_RECT, suitewindow.ID_SHADER_BLEND_SRC, bad,
			"GL_SRC_ALPHA", "Blend names must be", now, "invalid blend src")
		shader_app_review_invalid_field(t, &s, fb, suitewindow.SHADER_BLEND_DST_RECT, suitewindow.ID_SHADER_BLEND_DST, bad,
			"GL_ONE_MINUS_SRC_ALPHA", "Blend names must be", now, "invalid blend dst")
	}
	testing.expect(t, suitewindow.shader_select_stage(&s, 1), "select animMap stage")
	_ = shader_app_neutral(&s, fb, now)
	old_frames_text := "textures/f1.tga, textures/f2.tga"
	testing.expectf(t, shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES) == old_frames_text,
		"frames field buffer initialized to joined frames: %s", shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES))
	for bad in ([5]string{"", "bad frame.tga", "textures/a.tga, bad frame.tga", "textures/a.tga,", "a//b"}) {
		shader_app_review_invalid_field(t, &s, fb, suitewindow.SHADER_MAP_FRAMES_RECT, suitewindow.ID_SHADER_MAP_FRAMES, bad,
			old_frames_text, "Frames must be one or more", now, "invalid frames")
	}
	shader_expect_text(t, &s.shader_file, baseline, "invalid field edits leave document untouched")
	testing.expect(t, !s.shader_dirty && len(s.shader_undo) == 0 && len(s.shader_redo) == 0,
		"invalid field edits leave clean history")

	// Invalid value committed by focus leave is also refused and restored.
	shader_app_type_field_pending(&s, fb, suitewindow.SHADER_NAME_RECT, "bad leave name", now)
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PREVIEW_IMAGE_RECT, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "block after invalid blur name exists") {
		testing.expect(t, block.name == "textures/valid", "invalid name blur keeps old value")
	}
	testing.expect(t, shader_contains(suitewindow.status_string(&s), "Name must be one word"), "invalid name blur status")
	testing.expectf(t, shader_app_field_text(&s, suitewindow.ID_SHADER_NAME) == "textures/valid",
		"invalid name blur restores buffer: %s", shader_app_field_text(&s, suitewindow.ID_SHADER_NAME))
	testing.expect(t, !s.shader_dirty && len(s.shader_undo) == 0, "invalid name blur clean and no undo")

	// Valid edits commit on Enter and on focus leave, each as one undo step.
	shader_app_type_field(&s, fb, suitewindow.SHADER_NAME_RECT, "textures/enter_valid", now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "enter-valid block exists") {
		testing.expect(t, block.name == "textures/enter_valid", "valid name commits on Enter")
	}
	testing.expect(t, s.shader_dirty && len(s.shader_undo) == 1, "valid Enter commit is one undo step")
	testing.expect(t, suitewindow.shader_undo(&s), "undo Enter commit")
	testing.expect(t, !s.shader_dirty, "undo Enter commit returns clean")

	shader_app_type_field_pending(&s, fb, suitewindow.SHADER_EDITORIMAGE_RECT, "textures/leave_valid.tga", now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "leave-valid block exists") {
		testing.expect(t, texsuite.shader_block_get_editorimage(block) == "textures/old_ed.tga",
			"editorimage not committed before focus leave")
	}
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PREVIEW_IMAGE_RECT, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "leave-valid block exists after blur") {
		testing.expect(t, texsuite.shader_block_get_editorimage(block) == "textures/leave_valid.tga",
			"valid editorimage commits on focus leave")
	}
	testing.expect(t, s.shader_dirty && len(s.shader_undo) == 1, "focus leave commit is one undo step")
	testing.expect(t, suitewindow.shader_undo(&s), "undo focus leave commit")
	testing.expect(t, !s.shader_dirty, "undo focus leave returns clean")

	// Map path valid Enter commit.
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "block after editorimage undo exists") do return
	testing.expect(t, suitewindow.shader_select_stage(&s, 0), "select map stage")
	_ = shader_app_neutral(&s, fb, now)
	shader_app_type_field(&s, fb, suitewindow.SHADER_MAP_PATH_RECT, "textures/enter_path.tga", now)
	stage0 := texsuite.shader_block_stage_at(block, 0)
	if testing.expect(t, stage0 != nil, "map path stage exists") {
		item := texsuite.shader_stage_find_item(stage0, .Map)
		if testing.expect(t, item != nil, "map path item exists") {
			testing.expect(t, item.map_data.path == "textures/enter_path.tga", "map path commits on Enter")
		}
	}
	testing.expect(t, s.shader_dirty && len(s.shader_undo) == 1, "map path Enter commit one undo step")
	testing.expect(t, suitewindow.shader_undo(&s), "undo map path commit")
	testing.expect(t, !s.shader_dirty, "undo map path returns clean")

	// Frames keep typed text and commas while focused across 32-byte input chunks.
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "block after map path undo exists") do return
	testing.expect(t, suitewindow.shader_select_stage(&s, 1), "select frames stage again")
	_ = shader_app_neutral(&s, fb, now)
	stage1 := texsuite.shader_block_stage_at(block, 1)
	if !testing.expect(t, stage1 != nil, "frames stage exists") do return
	full_frames := "textures/g1.tga, textures/g2.tga, textures/g3.tga"
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_MAP_FRAMES_RECT, now)
	offset := 0
	for offset < len(full_frames) {
		n := min(len(full_frames) - offset, 32)
		inp := suitewindow.Input{mouse_x = -10, mouse_y = -10}
		for i in 0 ..< n do inp.text[i] = full_frames[offset + i]
		inp.text_len = n
		_ = shader_app_frame(&s, fb, inp, now)
		offset += n
		got_buf := shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES)
		testing.expectf(t, got_buf == full_frames[:offset],
			"typed frames buffer lost text/comma at %d: got %q", offset, got_buf)
	}
	item := texsuite.shader_stage_find_item(stage1, .Map)
	if testing.expect(t, item != nil, "frames map item exists before commit") {
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/f1.tga", "textures/f2.tga"},
			"frames not committed while typing")
	}
	_ = shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, enter = true}, now)
	item = texsuite.shader_stage_find_item(stage1, .Map)
	if testing.expect(t, item != nil, "frames map item exists after commit") {
		shader_expect_frames(t, item.map_data.frames[:],
			[]string{"textures/g1.tga", "textures/g2.tga", "textures/g3.tga"}, "typed frames commit on Enter")
	}
	testing.expect(t, s.shader_dirty && len(s.shader_undo) == 1, "frames commit one undo step")
	shader_out := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(shader_out)
	testing.expect(t, shader_contains(shader_out, "animMap 2 textures/g1.tga textures/g2.tga textures/g3.tga"),
		"committed frames serialized")
	testing.expect(t, suitewindow.shader_undo(&s), "undo frames commit")
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	stage1 = texsuite.shader_block_stage_at(block, 1)
	item = texsuite.shader_stage_find_item(stage1, .Map)
	if testing.expect(t, item != nil, "frames item restored after undo") {
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/f1.tga", "textures/f2.tga"},
			"undo restores previous frames")
	}
	testing.expectf(t, shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES) == old_frames_text,
		"frames buffer restored after undo: %s", shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES))
	testing.expect(t, !s.shader_dirty, "undo frames returns clean")

	// Frames valid commit on focus leave; invalid fail on leave too.
	shader_app_type_field_pending(&s, fb, suitewindow.SHADER_MAP_FRAMES_RECT, "textures/h1.tga, textures/h2.tga", now)
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PREVIEW_IMAGE_RECT, now)
	item = texsuite.shader_stage_find_item(stage1, .Map)
	if testing.expect(t, item != nil, "frames item after blur commit") {
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/h1.tga", "textures/h2.tga"},
			"frames commit on focus leave")
	}
	testing.expect(t, s.shader_dirty && len(s.shader_undo) == 1, "frames blur commit one undo step")
	testing.expect(t, suitewindow.shader_undo(&s), "undo frames blur commit")
	testing.expect(t, !s.shader_dirty, "undo frames blur returns clean")

	shader_app_type_field_pending(&s, fb, suitewindow.SHADER_MAP_FRAMES_RECT, "textures/h1.tga, bad frame", now)
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PREVIEW_IMAGE_RECT, now)
	testing.expect(t, shader_contains(suitewindow.status_string(&s), "Frames must be one or more"), "invalid frames on blur sets status")
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	stage1 = texsuite.shader_block_stage_at(block, 1)
	item = texsuite.shader_stage_find_item(stage1, .Map)
	if testing.expect(t, item != nil, "frames item after invalid blur") {
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/f1.tga", "textures/f2.tga"},
			"invalid frames blur keeps old frames")
	}
	testing.expectf(t, shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES) == old_frames_text,
		"invalid frames blur restores buffer: %s", shader_app_field_text(&s, suitewindow.ID_SHADER_MAP_FRAMES))
	testing.expect(t, !s.shader_dirty && len(s.shader_undo) == 0, "invalid frames blur clean and no undo")

	// Surfaceparm add invalid refused via UI and helper.
	shader_app_type_field(&s, fb, suitewindow.SHADER_PARM_INPUT_RECT, "bad parm", now)
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PARM_ADD_RECT, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if testing.expect(t, block != nil, "surfaceparm invalid block exists") {
		testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 0, "invalid surfaceparm UI not added")
	}
	testing.expect(t, shader_contains(suitewindow.status_string(&s), "Surfaceparm must be one word"), "invalid surfaceparm status")
	testing.expect(t, !s.shader_dirty && len(s.shader_undo) == 0, "invalid surfaceparm dirty/undo unchanged")
	testing.expect(t, !suitewindow.shader_add_surfaceparm(&s, "also bad"), "invalid surfaceparm helper refused")
	testing.expect(t, shader_contains(suitewindow.status_string(&s), "Surfaceparm must be one word"), "invalid helper status")
}

@(test)
shader_app_review_unknown_menus_and_cull_default :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	_ = shader_app_neutral(&s, fb, now)
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "starter block exists") do return
	testing.expect(t, shader_app_cull_label(&s) == "front (default)", "default cull menu label")
	cull_names: [6]string
	cull_cur := 0
	cull_count := suitewindow.shader_build_cull_menu(block, cull_names[:], &cull_cur)
	testing.expect(t, cull_count == 5 && cull_cur == 0 && cull_names[0] == "front (default)", "default cull menu values")
	testing.expect(t, suitewindow.shader_set_cull(&s, "customcull"), "set unknown cull value accepted")
	testing.expect(t, shader_app_cull_label(&s) == "customcull", "unknown cull shows real value")
	cull_count = suitewindow.shader_build_cull_menu(block, cull_names[:], &cull_cur)
	testing.expect(t, cull_count == 6 && cull_cur == 5 && cull_names[5] == "customcull", "unknown cull appended to menu")
	testing.expect(t, suitewindow.shader_set_cull(&s, "back"), "set known cull back")
	testing.expect(t, shader_app_cull_label(&s) == "back", "known cull menu label")

	dir := suite_temp_dir("shader_app_review_menus")
	defer suite_temp_cleanup(dir)
	path := fmt.aprintf("%s/unknown_menu.shader", dir)
	defer delete(path)
	unknown_text := `textures/unknown_menu {
    {
        rgbGen someUnknown
        alphaGen lightingSpecular
        tcGen vector ( 1 0 0 ) ( 1 0 0 )
    }
}
`
	if !testing.expect(t, suite_write_text(path, unknown_text), "write unknown menu fixture") do return
	testing.expect(t, suitewindow.shader_open_path(&s, path), "open unknown menu fixture")
	_ = shader_app_neutral(&s, fb, now)
	block = texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "unknown menu block exists") do return
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "unknown menu stage exists") do return
	testing.expect(t, shader_app_rgb_gen_label(&s) == "someUnknown", "unknown rgbGen menu label")
	testing.expect(t, shader_app_alpha_gen_label(&s) == "lightingSpecular", "unknown alphaGen menu label")
	testing.expect(t, shader_app_tc_gen_label(&s) == "vector ( 1 0 0 ) ( 1 0 0 )", "unknown tcGen menu label")
	rgb_names: [12]string
	rgb_cur := 0
	rgb_count := suitewindow.shader_build_rgb_gen_menu(stage, rgb_names[:], &rgb_cur)
	testing.expect(t, rgb_count == 12 && rgb_cur == 11 && rgb_names[11] == "someUnknown", "rgbGen menu includes unknown row")
	alpha_names: [8]string
	alpha_cur := 0
	alpha_count := suitewindow.shader_build_alpha_gen_menu(stage, alpha_names[:], &alpha_cur)
	testing.expect(t, alpha_count == 8 && alpha_cur == 7 && alpha_names[7] == "lightingSpecular", "alphaGen menu includes unknown row")
	tc_names: [3]string
	tc_cur := 0
	tc_count := suitewindow.shader_build_tc_gen_menu(stage, tc_names[:], &tc_cur)
	testing.expect(t, tc_count == 3 && tc_cur == 2 && tc_names[2] == "vector ( 1 0 0 ) ( 1 0 0 )", "tcGen menu includes unknown row")

	testing.expect(t, suitewindow.shader_set_rgb_gen_kind(&s, .IdentityLighting), "replace unknown rgbGen with identityLighting")
	testing.expect(t, shader_review_count_items(stage, .RgbGen) == 1, "identityLighting replaces unknown rgbGen line")
	testing.expect(t, shader_app_rgb_gen_label(&s) == "identityLighting", "identityLighting menu label")
	testing.expect(t, suitewindow.shader_set_rgb_gen_kind(&s, .OneMinusVertex), "set rgbGen oneMinusVertex")
	testing.expect(t, shader_review_count_items(stage, .RgbGen) == 1, "rgbGen oneMinusVertex no duplicate line")
	testing.expect(t, shader_app_rgb_gen_label(&s) == "oneMinusVertex", "oneMinusVertex menu label")
	testing.expect(t, suitewindow.shader_set_rgb_gen_kind(&s, .OneMinusEntity), "set rgbGen oneMinusEntity")
	testing.expect(t, shader_review_count_items(stage, .RgbGen) == 1, "rgbGen oneMinusEntity no duplicate line")
	testing.expect(t, shader_app_rgb_gen_label(&s) == "oneMinusEntity", "oneMinusEntity menu label")
	testing.expect(t, suitewindow.shader_set_alpha_gen_kind(&s, .Portal), "replace unknown alphaGen with portal")
	testing.expect(t, shader_review_count_items(stage, .AlphaGen) == 1, "alphaGen replacement no duplicate line")
	testing.expect(t, shader_app_alpha_gen_label(&s) == "portal", "known alphaGen menu label")
	testing.expect(t, suitewindow.shader_set_tc_gen(&s, .Base), "replace unknown tcGen with base")
	testing.expect(t, shader_review_count_items(stage, .TcGen) == 1, "tcGen replacement no duplicate line")
	testing.expect(t, shader_app_tc_gen_label(&s) == "Base", "known tcGen menu label")
	out := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(out)
	testing.expect(t, shader_contains(out, "rgbGen oneMinusEntity") && shader_contains(out, "alphaGen portal") &&
		shader_contains(out, "tcGen base"), "serialized known replacements")
	testing.expect(t, !shader_contains(out, "someUnknown") && !shader_contains(out, "lightingSpecular") &&
		!shader_contains(out, "vector ( 1 0 0 )"), "serialized text removed unknown values")
	reparsed := texsuite.shader_file_parse(out)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, out, "replaced menu values reparse stably")
}

@(test)
shader_app_review_needs_redraw_states :: proc(t: ^testing.T) {
	testing.expect(t, !suitewindow.needs_redraw(nil), "nil state needs no redraw")
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	testing.expect(t, !suitewindow.needs_redraw(&s), "Texture mode does not need animation redraw")
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.needs_redraw(&s), "playing Shader mode needs redraw")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PAUSE_RECT, now)
	testing.expect(t, s.shader_preview_paused, "paused via button")
	testing.expect(t, !suitewindow.needs_redraw(&s), "paused Shader mode needs no animated redraw")
	_ = shader_app_click_rect(&s, fb, suitewindow.SHADER_PAUSE_RECT, now)
	testing.expect(t, !s.shader_preview_paused && suitewindow.needs_redraw(&s), "resumed Shader mode needs redraw")
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_ATLAS_MODE_RECT, now)
	testing.expect(t, s.mode == .Atlas && !suitewindow.needs_redraw(&s), "Atlas mode needs no animated redraw")
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_TEXTURE_MODE_RECT, now)
	testing.expect(t, s.mode == .Texture && !suitewindow.needs_redraw(&s), "Texture mode after Shader needs no animated redraw")
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	testing.expect(t, suitewindow.needs_redraw(&s), "returning to Shader playing needs redraw")
	testing.expect(t, suitewindow.shader_remove_shader(&s, 0), "remove only shader block")
	testing.expect(t, !suitewindow.needs_redraw(&s), "Shader mode without block needs no redraw")
	testing.expect(t, suitewindow.shader_undo(&s), "undo remove shader")
	testing.expect(t, suitewindow.needs_redraw(&s), "restored block needs redraw again")
}

@(test)
shader_app_review_numeric_ranges_and_new_shader_stage :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if !testing.expect(t, block != nil, "starter block exists") do return
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "starter stage exists") do return
	testing.expect(t, texsuite.shader_stage_get_map_kind(stage) == .Whiteimage, "starter stage plain $whiteimage")
	testing.expect(t, texsuite.shader_stage_find_item(stage, .Blend) == nil, "starter stage has no blendFunc")
	initial_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(initial_text)
	testing.expect(t, !shader_contains(initial_text, "blendFunc"), "starter shader serializes no blendFunc")

	plain_idx := suitewindow.shader_add_shader(&s, "textures/plain_stage")
	testing.expect(t, plain_idx == 1, "new shader added")
	plain_block := texsuite.shader_file_shader_at(&s.shader_file, 1)
	if testing.expect(t, plain_block != nil, "new shader block exists") {
		plain_stage := texsuite.shader_block_stage_at(plain_block, 0)
		if testing.expect(t, plain_stage != nil, "new shader first stage exists") {
			testing.expect(t, texsuite.shader_stage_get_map_kind(plain_stage) == .Whiteimage, "new shader stage map $whiteimage")
			testing.expect(t, texsuite.shader_stage_find_item(plain_stage, .Blend) == nil, "new shader stage has no blendFunc")
		}
	}
	// Switch back to starter block/stage for map fallback and numeric field checks.
	testing.expect(t, suitewindow.shader_select_shader(&s, 0), "select starter shader")
	testing.expect(t, suitewindow.shader_select_stage(&s, 0), "select starter stage")

	testing.expect(t, suitewindow.shader_set_map_path(&s, "textures/plain.tga"), "set map path before animMap switch")
	testing.expect(t, suitewindow.shader_set_map_ui_kind(&s, 4), "switch map kind to AnimMap")
	item := texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "animMap item exists") {
		testing.expect(t, item.map_data.kind == .AnimMap, "animMap kind")
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/plain.tga"}, "animMap defaults valid frame")
		shader_expect_f32(t, item.map_data.freq, 0, 1e-4, "animMap default freq")
	}
	anim_text := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(anim_text)
	testing.expect(t, shader_contains(anim_text, "animMap 0 textures/plain.tga"), "animMap default frame serialized")
	reparsed_anim := texsuite.shader_file_parse(anim_text)
	defer texsuite.shader_file_destroy(&reparsed_anim)
	rblock := texsuite.shader_file_shader_at(&reparsed_anim, 0)
	if testing.expect(t, rblock != nil, "reparsed animMap block exists") {
		rstage := texsuite.shader_block_stage_at(rblock, 0)
		if testing.expect(t, rstage != nil, "reparsed animMap stage exists") {
			ritem := texsuite.shader_stage_find_item(rstage, .Map)
			if testing.expect(t, ritem != nil, "reparsed animMap item exists") {
				testing.expect(t, ritem.map_data.kind == .AnimMap && len(ritem.map_data.frames) == 1,
					"default AnimMap parses back valid")
			}
		}
	}

	testing.expect(t, suitewindow.shader_set_map_freq(&s, -2.5), "negative map freq accepted")
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "negative freq animMap item exists") {
		shader_expect_f32(t, item.map_data.freq, -2.5, 1e-4, "negative map freq stored")
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/plain.tga"}, "negative freq preserves frame")
	}

	testing.expect(t, suitewindow.shader_set_rgb_gen_kind(&s, .Wave), "rgbGen wave kind for ranges")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 1, -0.5, .Discrete), "negative rgbGen amp")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 2, 1.5, .Discrete), "rgbGen phase above 1")
	testing.expect(t, suitewindow.shader_apply_rgb_wave_param(&s, 3, -2, .Discrete), "negative rgbGen freq")
	rgb := texsuite.shader_stage_get_rgb_gen(stage)
	shader_expect_f32(t, rgb.amp, -0.5, 1e-4, "rgbGen negative amp stored")
	shader_expect_f32(t, rgb.phase, 1.5, 1e-4, "rgbGen phase above 1 stored")
	shader_expect_f32(t, rgb.freq, -2, 1e-4, "rgbGen negative freq stored")

	testing.expect(t, suitewindow.shader_set_alpha_gen_kind(&s, .Wave), "alphaGen wave kind for ranges")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 1, -0.25, .Discrete), "negative alphaGen amp")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 2, 1.75, .Discrete), "alphaGen phase above 1")
	testing.expect(t, suitewindow.shader_apply_alpha_wave_param(&s, 3, -3, .Discrete), "negative alphaGen freq")
	alpha := texsuite.shader_stage_get_alpha_gen(stage)
	shader_expect_f32(t, alpha.amp, -0.25, 1e-4, "alphaGen negative amp stored")
	shader_expect_f32(t, alpha.phase, 1.75, 1e-4, "alphaGen phase above 1 stored")
	shader_expect_f32(t, alpha.freq, -3, 1e-4, "alphaGen negative freq stored")

	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Scroll) == 0, "add scroll tcMod")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 0, -1.5, .Discrete), "negative scroll s")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 1, -2.5, .Discrete), "negative scroll t")
	scroll_mod := texsuite.shader_stage_tcmod_at(stage, 0)
	shader_expect_f32(t, scroll_mod.s, -1.5, 1e-4, "negative scroll s stored")
	shader_expect_f32(t, scroll_mod.t, -2.5, 1e-4, "negative scroll t stored")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Scale) == 1, "add scale tcMod")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 0, -2, .Discrete), "negative scale s")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 1, -3, .Discrete), "negative scale t")
	scale_mod := texsuite.shader_stage_tcmod_at(stage, 1)
	shader_expect_f32(t, scale_mod.s, -2, 1e-4, "negative scale s stored")
	shader_expect_f32(t, scale_mod.t, -3, 1e-4, "negative scale t stored")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Rotate) == 2, "add rotate tcMod")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 2, -90, .Discrete), "negative rotate angle")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 2).angle, -90, 1e-4, "negative rotate angle stored")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Stretch) == 3, "add stretch tcMod")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 3, -1, .Discrete), "negative stretch base")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 4, -0.5, .Discrete), "negative stretch amp")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 5, 2.5, .Discrete), "stretch phase above 1")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 6, -4, .Discrete), "negative stretch freq")
	stretch_mod := texsuite.shader_stage_tcmod_at(stage, 3)
	shader_expect_f32(t, stretch_mod.base, -1, 1e-4, "negative stretch base stored")
	shader_expect_f32(t, stretch_mod.amp, -0.5, 1e-4, "negative stretch amp stored")
	shader_expect_f32(t, stretch_mod.phase, 2.5, 1e-4, "stretch phase above 1 stored")
	shader_expect_f32(t, stretch_mod.freq, -4, 1e-4, "negative stretch freq stored")
	testing.expect(t, suitewindow.shader_add_tcmod(&s, .Turb) == 4, "add turb tcMod")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 3, -0.5, .Discrete), "negative turb base")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 4, -0.25, .Discrete), "negative turb amp")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 5, 2, .Discrete), "turb phase above 1")
	testing.expect(t, suitewindow.shader_apply_tcmod_param(&s, 6, -1.5, .Discrete), "negative turb freq")
	turb_mod := texsuite.shader_stage_tcmod_at(stage, 4)
	shader_expect_f32(t, turb_mod.base, -0.5, 1e-4, "negative turb base stored")
	shader_expect_f32(t, turb_mod.amp, -0.25, 1e-4, "negative turb amp stored")
	shader_expect_f32(t, turb_mod.phase, 2, 1e-4, "turb phase above 1 stored")
	shader_expect_f32(t, turb_mod.freq, -1.5, 1e-4, "negative turb freq stored")

	out := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(out)
	testing.expect(t, shader_contains(out, "rgbGen wave sin 0.5 -0.5 1.5 -2"), "negative rgbGen wave serialized")
	testing.expect(t, shader_contains(out, "alphaGen wave sin 0.5 -0.25 1.75 -3"), "negative alphaGen wave serialized")
	testing.expect(t, shader_contains(out, "tcMod scroll -1.5 -2.5"), "negative scroll serialized")
	testing.expect(t, shader_contains(out, "tcMod scale -2 -3"), "negative scale serialized")
	testing.expect(t, shader_contains(out, "tcMod rotate -90"), "negative rotate serialized")
	testing.expect(t, shader_contains(out, "tcMod stretch sin -1 -0.5 2.5 -4"), "negative stretch serialized")
	testing.expect(t, shader_contains(out, "tcMod turb -0.5 -0.25 2 -1.5"), "negative turb serialized")
	testing.expect(t, shader_contains(out, "animMap -2.5 textures/plain.tga"), "negative map freq serialized")
}

@(test)
shader_app_review_const_and_wave_do_not_start_black :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	stage := suitewindow.shader_current_stage(&s)
	if !testing.expect(t, stage != nil, "a new shader has a stage") do return
	_ = suitewindow.shader_set_rgb_gen_kind(&s, .Const)
	testing.expect_value(t, texsuite.shader_stage_get_rgb_gen(stage).color, [3]f32{1, 1, 1})
	_ = suitewindow.shader_set_rgb_gen_kind(&s, .Wave)
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage).base > 0, "an rgbGen wave starts visible")
	_ = suitewindow.shader_set_alpha_gen_kind(&s, .Const)
	testing.expect_value(t, texsuite.shader_stage_get_alpha_gen(stage).alpha, f32(1))
}

@(test)
shader_app_review_quit_while_typing_asks :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	s.mode = .Shader
	_ = shader_app_neutral(&s, fb, 0)
	shader_app_type_field_pending(&s, fb, suitewindow.SHADER_NAME_RECT, "textures/typed", 0.1)
	quit := shader_app_frame(&s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, quit = true}, 0.2)
	testing.expect(t, !quit, "quitting while a name is being typed must ask first")
	testing.expect(t, s.modal == .Confirm_Unsaved, "the unsaved question is open")
}
