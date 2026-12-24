// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:texsuite"

@(test)
shader_blocks_names_and_shader_list_edit_and_preserve :: proc(t: ^testing.T) {
	file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&file)
	testing.expect(t, texsuite.shader_file_shader_count(&file) == 2, "fixture has two shaders")
	testing.expect(t, texsuite.shader_file_shader_at(&file, -1) == nil, "negative shader index is nil")
	testing.expect(t, texsuite.shader_file_shader_at(&file, 2) == nil, "past-end shader index is nil")
	first := texsuite.shader_file_shader_at(&file, 0)
	second := texsuite.shader_file_shader_at(&file, 1)
	if !testing.expect(t, first != nil && second != nil, "fixture shader blocks exist") do return
	testing.expect(t, first.name == "textures/first" && second.name == "textures/second", "fixture shader names")
	testing.expect(t, !first.name_dirty && !second.name_dirty, "parsed names are not dirty")

	texsuite.shader_block_set_name(first, "textures/renamed")
	testing.expect(t, first.name == "textures/renamed" && first.name_dirty, "set_name updates the block name")
	edited := texsuite.shader_file_to_string(&file)
	defer delete(edited)
	shader_expect_edit(t, SHADER_EDIT_FIXTURE, edited, "textures/first", "textures/renamed", "rename first preserves header trivia")
	testing.expect(t, shader_contains(edited, "textures/renamed // header trivia\n{"), "comment and whitespace between name and brace survive")
	texsuite.shader_block_set_name(first, "textures/renamed")
	unchanged := texsuite.shader_file_to_string(&file)
	defer delete(unchanged)
	testing.expect(t, unchanged == edited, "setting the same name is idempotent")

	second_file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&second_file)
	second_block := texsuite.shader_file_shader_at(&second_file, 1)
	if testing.expect(t, second_block != nil, "second fixture block exists") {
		texsuite.shader_block_set_name(second_block, "textures/renamed_second")
		second_edited := texsuite.shader_file_to_string(&second_file)
		defer delete(second_edited)
		shader_expect_edit(t, SHADER_EDIT_FIXTURE, second_edited, "textures/second", "textures/renamed_second", "rename second preserves header comment and newline")
		testing.expect(t, shader_contains(second_edited, "textures/renamed_second /* header comment */\n{"), "second header comment and newline survive rename")
	}

	base_text := "textures/base {\n    cull back\n}\n"
	list_file := texsuite.shader_file_parse(base_text)
	defer texsuite.shader_file_destroy(&list_file)
	default_index := texsuite.shader_file_add_shader(&list_file)
	testing.expect(t, default_index == 1, "first added shader index")
	testing.expect(t, texsuite.shader_file_shader_count(&list_file) == 2, "add_shader increases shader count")
	added := texsuite.shader_file_shader_at(&list_file, 1)
	if testing.expect(t, added != nil, "added shader exists") {
		testing.expect(t, added.name == "textures/new_shader", "default added shader name")
	}
	expected := "textures/base {\n    cull back\n}\ntextures/new_shader {\n}\n"
	shader_expect_text(t, &list_file, expected, "add default shader")

	second_index := texsuite.shader_file_add_shader(&list_file)
	testing.expect(t, second_index == 2, "second added shader index")
	second_added := texsuite.shader_file_shader_at(&list_file, 2)
	if testing.expect(t, second_added != nil, "second added shader exists") {
		testing.expect(t, second_added.name == "textures/new_shader_2", "duplicate added shader gets a unique suffix")
	}
	expected = "textures/base {\n    cull back\n}\ntextures/new_shader {\n}\ntextures/new_shader_2 {\n}\n"
	shader_expect_text(t, &list_file, expected, "add two default shaders")

	collision_index := texsuite.shader_file_add_shader(&list_file, "textures/base")
	testing.expect(t, collision_index == 3, "colliding custom shader index")
	collision := texsuite.shader_file_shader_at(&list_file, 3)
	if testing.expect(t, collision != nil, "colliding custom shader exists") {
		testing.expect(t, collision.name == "textures/base_2", "colliding custom shader gets a unique suffix")
	}
	expected = "textures/base {\n    cull back\n}\ntextures/new_shader {\n}\ntextures/new_shader_2 {\n}\ntextures/base_2 {\n}\n"
	shader_expect_text(t, &list_file, expected, "add colliding custom shader")

	testing.expect(t, !texsuite.shader_file_remove_shader(&list_file, -1), "negative remove shader refused")
	testing.expect(t, !texsuite.shader_file_remove_shader(&list_file, 99), "past-end remove shader refused")
	testing.expect(t, texsuite.shader_file_remove_shader(&list_file, 1), "remove middle shader succeeds")
	testing.expect(t, texsuite.shader_file_shader_count(&list_file) == 3, "remove shader decreases count")
	remaining := texsuite.shader_file_shader_at(&list_file, 1)
	if testing.expect(t, remaining != nil, "remaining shader exists after remove") {
		testing.expect(t, remaining.name == "textures/new_shader_2", "remaining order after remove")
	}
	expected = "textures/base {\n    cull back\n}\ntextures/new_shader_2 {\n}\ntextures/base_2 {\n}\n"
	shader_expect_text(t, &list_file, expected, "remove shader preserves surrounding raw")

	unterminated := texsuite.shader_file_parse("textures/base {\n    cull back\n}")
	defer texsuite.shader_file_destroy(&unterminated)
	unterminated_index := texsuite.shader_file_add_shader(&unterminated)
	testing.expect(t, unterminated_index == 1, "add shader after non-newline file")
	shader_expect_text(t, &unterminated, "textures/base {\n    cull back\n}\ntextures/new_shader {\n}\n", "add shader inserts separating newline")

	empty_file: texsuite.Shader_File
	defer texsuite.shader_file_destroy(&empty_file)
	empty_index := texsuite.shader_file_add_shader(&empty_file)
	testing.expect(t, empty_index == 0, "add shader to empty file")
	shader_expect_text(t, &empty_file, "textures/new_shader {\n}\n", "add shader to empty file output")

	empty_name_file: texsuite.Shader_File
	defer texsuite.shader_file_destroy(&empty_name_file)
	_ = texsuite.shader_file_add_shader(&empty_name_file, "")
	empty_named := texsuite.shader_file_shader_at(&empty_name_file, 0)
	if testing.expect(t, empty_named != nil, "empty-name shader exists") {
		testing.expect(t, empty_named.name == "textures/new_shader", "empty name uses default shader name")
	}
}

@(test)
shader_surfaceparms_add_remove_and_preserve :: proc(t: ^testing.T) {
	file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "surfaceparm block exists") do return
	testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 2, "first block has two surfaceparms")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 0) == "nolightmap", "first surfaceparm")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 1) == "trans", "second surfaceparm")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(block, -1) == "", "negative surfaceparm index")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 2) == "", "past-end surfaceparm index")

	testing.expect(t, !texsuite.shader_block_add_surfaceparm(block, ""), "empty surfaceparm rejected")
	testing.expect(t, !texsuite.shader_block_add_surfaceparm(block, "has space"), "spacey surfaceparm rejected")
	testing.expect(t, !texsuite.shader_block_add_surfaceparm(block, "a{b"), "surfaceparm with open brace rejected")
	testing.expect(t, !texsuite.shader_block_add_surfaceparm(block, "a}b"), "surfaceparm with close brace rejected")
	testing.expect(t, !texsuite.shader_block_add_surfaceparm(block, "a//b"), "surfaceparm with line comment marker rejected")
	testing.expect(t, !texsuite.shader_block_add_surfaceparm(block, "a/*b"), "surfaceparm with block comment marker rejected")
	testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 2, "rejected adds leave count unchanged")
	shader_expect_text(t, &file, SHADER_EDIT_FIXTURE, "rejected surfaceparm adds leave text unchanged")

	testing.expect(t, texsuite.shader_block_add_surfaceparm(block, "solid"), "valid surfaceparm added")
	testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 3, "add surfaceparm increases count")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 2) == "solid", "added surfaceparm is last")
	edited := texsuite.shader_file_to_string(&file)
	defer delete(edited)
	shader_expect_edit(t, SHADER_EDIT_FIXTURE, edited,
		"    }\n}\ntextures/second",
		"    }\n    surfaceparm solid\n}\ntextures/second",
		"add surfaceparm preserves all other raw bytes")
	reparsed := texsuite.shader_file_parse(edited)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, edited, "added surfaceparm output reparses")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed surfaceparm block exists") {
		testing.expect(t, texsuite.shader_block_surfaceparm_count(reparsed_block) == 3, "reparsed surfaceparm count")
		testing.expect(t, texsuite.shader_block_surfaceparm_at(reparsed_block, 2) == "solid", "reparsed added surfaceparm")
	}

	remove_file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&remove_file)
	remove_block := texsuite.shader_file_shader_at(&remove_file, 0)
	if !testing.expect(t, remove_block != nil, "remove surfaceparm block exists") do return
	testing.expect(t, texsuite.shader_block_remove_surfaceparm(remove_block, 0), "remove first surfaceparm succeeds")
	testing.expect(t, texsuite.shader_block_surfaceparm_count(remove_block) == 1, "remove surfaceparm decreases count")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(remove_block, 0) == "trans", "remaining surfaceparm shifts down")
	testing.expect(t, !texsuite.shader_block_remove_surfaceparm(remove_block, 1), "past-end surfaceparm remove refused")
	testing.expect(t, !texsuite.shader_block_remove_surfaceparm(remove_block, -1), "negative surfaceparm remove refused")
	removed := texsuite.shader_file_to_string(&remove_file)
	defer delete(removed)
	shader_expect_edit(t, SHADER_EDIT_FIXTURE, removed, "surfaceparm nolightmap", "", "remove surfaceparm leaves comments and unknown directives raw")
	testing.expect(t, texsuite.shader_block_remove_surfaceparm(remove_block, 0), "remove last surfaceparm succeeds")
	testing.expect(t, texsuite.shader_block_surfaceparm_count(remove_block) == 0, "removing last surfaceparm leaves none")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(remove_block, 0) == "", "removed last surfaceparm is empty")

	custom_text := "tex {\n    surfaceparm  some_custom_parm // keep\n}\n"
	custom_file := texsuite.shader_file_parse(custom_text)
	defer texsuite.shader_file_destroy(&custom_file)
	shader_expect_text(t, &custom_file, custom_text, "unknown surfaceparm text roundtrips")
	custom_block := texsuite.shader_file_shader_at(&custom_file, 0)
	if testing.expect(t, custom_block != nil, "custom surfaceparm block exists") {
		testing.expect(t, texsuite.shader_block_surfaceparm_count(custom_block) == 1, "unknown surfaceparm name is still parsed")
		testing.expect(t, texsuite.shader_block_surfaceparm_at(custom_block, 0) == "some_custom_parm", "unknown surfaceparm value preserved")
	}
}

@(test)
shader_cull_and_editorimage_set_remove_and_preserve :: proc(t: ^testing.T) {
	file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "cull/editorimage block exists") do return
	testing.expect(t, texsuite.shader_block_get_cull(block) == "back", "parsed cull value")
	testing.expect(t, texsuite.shader_block_get_editorimage(block) == "textures/first_ed", "parsed editorimage value")

	texsuite.shader_block_set_cull(block, "front")
	testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "set_cull updates value")
	with_cull := texsuite.shader_file_to_string(&file)
	defer delete(with_cull)
	shader_expect_edit(t, SHADER_EDIT_FIXTURE, with_cull, "cull  back", "cull front", "cull edit only changes expected statement")
	testing.expect(t, shader_contains(with_cull, "cull front // keep cull comment"), "inline cull comment survives edit")
	reparsed := texsuite.shader_file_parse(with_cull)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, with_cull, "cull edit output reparses")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed cull block exists") {
		testing.expect(t, texsuite.shader_block_get_cull(reparsed_block) == "front", "edited cull reparses")
	}

	texsuite.shader_block_set_cull(block, "")
	testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "empty cull is refused and keeps old value")
	shader_expect_text(t, &file, with_cull, "refused empty cull leaves text unchanged")
	texsuite.shader_block_set_cull(block, "bad cull")
	testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "invalid cull is refused and keeps old value")
	shader_expect_text(t, &file, with_cull, "refused invalid cull leaves text unchanged")

	editor_file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&editor_file)
	editor_block := texsuite.shader_file_shader_at(&editor_file, 0)
	if !testing.expect(t, editor_block != nil, "editorimage block exists") do return
	texsuite.shader_block_set_editorimage(editor_block, "textures/new_ed.tga")
	testing.expect(t, texsuite.shader_block_get_editorimage(editor_block) == "textures/new_ed.tga", "set_editorimage updates value")
	with_editor := texsuite.shader_file_to_string(&editor_file)
	defer delete(with_editor)
	shader_expect_edit(t, SHADER_EDIT_FIXTURE, with_editor,
		"qer_editorimage textures/first_ed",
		"qer_editorimage textures/new_ed.tga",
		"editorimage edit only changes expected statement")
	testing.expect(t, shader_contains(with_editor, "qer_editorimage textures/new_ed.tga /* keep editor comment */"), "inline editorimage comment survives edit")
	editor_reparsed := texsuite.shader_file_parse(with_editor)
	defer texsuite.shader_file_destroy(&editor_reparsed)
	shader_expect_text(t, &editor_reparsed, with_editor, "editorimage edit output reparses")
	reparsed_editor_block := texsuite.shader_file_shader_at(&editor_reparsed, 0)
	if testing.expect(t, reparsed_editor_block != nil, "reparsed editorimage block exists") {
		testing.expect(t, texsuite.shader_block_get_editorimage(reparsed_editor_block) == "textures/new_ed.tga", "edited editorimage reparses")
	}

	texsuite.shader_block_set_editorimage(editor_block, "textures/bad image.tga")
	testing.expect(t, texsuite.shader_block_get_editorimage(editor_block) == "textures/new_ed.tga", "invalid editorimage is refused and keeps old value")
	shader_expect_text(t, &editor_file, with_editor, "refused invalid editorimage leaves text unchanged")
	texsuite.shader_block_set_editorimage(editor_block, "")
	testing.expect(t, texsuite.shader_block_get_editorimage(editor_block) == "", "empty editorimage removes the line")

	add_file := texsuite.shader_file_parse("tex {\n    surfaceparm solid\n}\n")
	defer texsuite.shader_file_destroy(&add_file)
	add_block := texsuite.shader_file_shader_at(&add_file, 0)
	if testing.expect(t, add_block != nil, "add-directive block exists") {
		texsuite.shader_block_set_cull(add_block, "disable")
		shader_expect_text(t, &add_file, "tex {\n    surfaceparm solid\n    cull disable\n}\n", "set_cull inserts missing cull")
		texsuite.shader_block_set_editorimage(add_block, "textures/ed.tga")
		shader_expect_text(t, &add_file, "tex {\n    surfaceparm solid\n    cull disable\n    qer_editorimage textures/ed.tga\n}\n", "set_editorimage inserts missing editorimage")
	}
}

@(test)
shader_unknown_and_malformed_directives_survive_known_edits :: proc(t: ^testing.T) {
	file := texsuite.shader_file_parse(SHADER_UNKNOWN_TEXT)
	defer texsuite.shader_file_destroy(&file)
	testing.expect(t, texsuite.shader_file_shader_count(&file) == 1, "unknown fixture has one shader")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "unknown fixture block exists") do return
	testing.expect(t, texsuite.shader_block_surfaceparm_count(block) == 0, "malformed surfaceparm lines stay raw")
	testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "only final valid cull parses")
	testing.expect(t, texsuite.shader_block_get_editorimage(block) == "", "malformed editorimage lines stay raw")
	testing.expect(t, texsuite.shader_block_stage_count(block) == 1, "unknown fixture has one stage")
	testing.expect(t, texsuite.shader_block_stage_at(block, 1) == nil, "past-end fixture stage is nil")
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "unknown fixture stage exists") do return
	item_count := texsuite.shader_stage_item_count(stage)
	testing.expect(t, item_count > 0, "unknown fixture stage has items")
	testing.expect(t, texsuite.shader_stage_item_at(stage, -1) == nil, "negative stage item index is nil")
	testing.expect(t, texsuite.shader_stage_item_at(stage, item_count) == nil, "past-end stage item index is nil")
	last_item := texsuite.shader_stage_item_at(stage, item_count - 1)
	if testing.expect(t, last_item != nil, "last stage item exists") {
		testing.expect(t, last_item.kind == .Raw, "trailing whitespace stays raw after map")
	}
	map_item := texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, map_item != nil, "valid map item exists") {
		testing.expect(t, map_item.raw_text == "map textures/after_unknown.tga" && !map_item.dirty, "valid map keeps raw text")
		testing.expect(t, map_item.map_data.kind == .Map && map_item.map_data.path == "textures/after_unknown.tga", "valid map values parse")
	}
	rgb_count, alpha_count, tcgen_count := 0, 0, 0
	for i in 0 ..< item_count {
		it := texsuite.shader_stage_item_at(stage, i)
		if it == nil do continue
		switch it.kind {
		case .RgbGen:
			rgb_count += 1
			testing.expect(t, it.rgb_gen.kind == .Unknown, "unknown rgbGen value parses as Unknown")
		case .AlphaGen:
			alpha_count += 1
			testing.expect(t, it.alpha_gen.kind == .Unknown, "unknown alphaGen value parses as Unknown")
		case .TcGen:
			tcgen_count += 1
			testing.expect(t, it.tc_gen == .Unknown, "unknown tcGen value parses as Unknown")
		case .Raw, .Map, .Blend, .AlphaFunc, .TcMod:
		}
	}
	testing.expect(t, rgb_count == 5, "all five unknown rgbGen lines parse as items")
	testing.expect(t, alpha_count == 4, "all four unknown alphaGen lines parse as items")
	testing.expect(t, tcgen_count == 2, "both unknown tcGen lines parse as items")
	first_rgb := texsuite.shader_stage_find_item(stage, .RgbGen)
	if testing.expect(t, first_rgb != nil, "first unknown rgbGen item exists") {
		testing.expect(t, first_rgb.raw_text == "rgbGen bogus" && first_rgb.rgb_gen.unknown == "bogus", "unknown rgbGen keeps raw text and value")
	}
	first_alpha := texsuite.shader_stage_find_item(stage, .AlphaGen)
	if testing.expect(t, first_alpha != nil, "first unknown alphaGen item exists") {
		testing.expect(t, first_alpha.raw_text == "alphaGen bogus" && first_alpha.alpha_gen.unknown == "bogus", "unknown alphaGen keeps raw text and value")
	}
	first_tcgen := texsuite.shader_stage_find_item(stage, .TcGen)
	if testing.expect(t, first_tcgen != nil, "first unknown tcGen item exists") {
		testing.expect(t, first_tcgen.raw_text == "tcGen" && texsuite.shader_stage_get_tc_gen_unknown(stage) == "", "bare tcGen parses as Unknown with empty value")
	}
	testing.expect(t, texsuite.shader_stage_find_item(stage, .Blend) == nil, "malformed blend lines stay raw")
	testing.expect(t, texsuite.shader_stage_find_item(stage, .AlphaFunc) == nil, "malformed alphaFunc lines stay raw")
	testing.expect(t, texsuite.shader_stage_find_item(stage, .TcMod) == nil, "malformed tcMod lines stay raw")
	testing.expect(t, texsuite.shader_stage_get_blend(stage).kind == .None, "no blend parsed from malformed lines")
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 0, "no tcMod parsed from malformed lines")
	af := texsuite.shader_stage_get_alpha_func(stage)
	testing.expect(t, !af.has && len(af.func) == 0, "no alphaFunc parsed from malformed lines")
	shader_expect_text(t, &file, SHADER_UNKNOWN_TEXT, "malformed directives roundtrip")

	texsuite.shader_block_set_cull(block, "back")
	cull_edited := texsuite.shader_file_to_string(&file)
	defer delete(cull_edited)
	shader_expect_edit(t, SHADER_UNKNOWN_TEXT, cull_edited, "cull front", "cull back", "cull edit preserves unknown directives raw")
	testing.expect(t, shader_contains(cull_edited, "q3map_lightmapSampleOffset 1"), "q3map directive survives cull edit")
	testing.expect(t, shader_contains(cull_edited, "deformVertexes wave 100 sin 0 1 0 0"), "deformVertexes directive survives cull edit")

	texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .Map, path = "textures/replaced.tga"})
	map_edited := texsuite.shader_file_to_string(&file)
	defer delete(map_edited)
	shader_expect_edit(t, cull_edited, map_edited,
		"map textures/after_unknown.tga",
		"map textures/replaced.tga",
		"map edit preserves all unknown and malformed stage lines")
	testing.expect(t, shader_contains(map_edited, "// keep trailing comment"), "stage comment survives map edit")
	testing.expect(t, shader_contains(map_edited, "tcMod wobble 1 2"), "unknown tcMod form survives map edit")
}

@(test)
shader_case_insensitive_parsing_and_canonical_writes :: proc(t: ^testing.T) {
	case_text := `Textures/CaseTest {
    SURFACEPARM NoClip
    CULL BaCk
    QER_EDITORIMAGE Textures/CaseEd.Tga
    {
        MAP Textures/CaseMap.Tga
        BlendFunc gl_src_alpha GL_ONE
        RGBGEN ExAcTvErTeX
        ALPHAGEN OnEmInUsVeRtEx
        TCGEN EnViRoNmEnT
        TCMOD ScRoLl 1 2
    }
    {
        ClAmPmAp Textures/CaseClamp.Tga
        BLENDFUNC BLeND
        RGBGEN WAVE InVeRsEsAwToOtH 0 1 0 1
        ALPHAGEN WAVE NoIsE 0 1 0 1
        TCMOD STRETCH SqUaRe 1 2 3 4
    }
    {
        AnImMaP 3 Textures/F1.Tga Textures/F2.Tga
        BLENDFUNC ADD
        RGBGEN VERTEX
        ALPHAGEN PORTAL
        TCGEN BASE
        TCMOD TURB 1 2 3 4
    }
}
`
	file := texsuite.shader_file_parse(case_text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, case_text, "mixed-case fixture roundtrips")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "mixed-case block exists") do return
	testing.expect(t, block.name == "Textures/CaseTest", "mixed-case shader name preserved")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(block, 0) == "NoClip", "surfaceparm value case preserved")
	testing.expect(t, texsuite.shader_block_get_cull(block) == "BaCk", "cull value case preserved")
	testing.expect(t, texsuite.shader_block_get_editorimage(block) == "Textures/CaseEd.Tga", "editorimage value case preserved")
	testing.expect(t, texsuite.shader_block_stage_count(block) == 3, "mixed-case fixture stage count")

	stage0 := texsuite.shader_block_stage_at(block, 0)
	if testing.expect(t, stage0 != nil, "mixed-case stage0 exists") {
		map_item := texsuite.shader_stage_find_item(stage0, .Map)
		if testing.expect(t, map_item != nil, "mixed-case map0 exists") {
			testing.expect(t, map_item.map_data.kind == .Map && map_item.map_data.path == "Textures/CaseMap.Tga", "mixed-case map parses")
		}
		blend := texsuite.shader_stage_get_blend(stage0)
		testing.expect(t, blend.kind == .GlPair && blend.src == "gl_src_alpha" && blend.dst == "GL_ONE", "lowercase GL token accepted and preserved")
		testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage0).kind == .ExactVertex, "mixed-case rgbGen parses")
		testing.expect(t, texsuite.shader_stage_get_alpha_gen(stage0).kind == .OneMinusVertex, "mixed-case alphaGen parses")
		testing.expect(t, texsuite.shader_stage_get_tc_gen(stage0) == .Environment, "mixed-case tcGen parses")
		mod := texsuite.shader_stage_tcmod_at(stage0, 0)
		testing.expect(t, mod.kind == .Scroll, "mixed-case tcMod parses")
		shader_expect_f32(t, mod.s, 1, 1e-4, "mixed-case tcMod scroll s")
		shader_expect_f32(t, mod.t, 2, 1e-4, "mixed-case tcMod scroll t")
	}
	stage1 := texsuite.shader_block_stage_at(block, 1)
	if testing.expect(t, stage1 != nil, "mixed-case stage1 exists") {
		map_item := texsuite.shader_stage_find_item(stage1, .Map)
		if testing.expect(t, map_item != nil, "mixed-case clampmap exists") {
			testing.expect(t, map_item.map_data.kind == .ClampMap && map_item.map_data.path == "Textures/CaseClamp.Tga", "mixed-case clampmap parses")
		}
		testing.expect(t, texsuite.shader_stage_get_blend(stage1).kind == .Blend, "mixed-case blendFunc blend parses")
		rgb := texsuite.shader_stage_get_rgb_gen(stage1)
		testing.expect(t, rgb.kind == .Wave && rgb.func == .InverseSawtooth, "mixed-case inverse sawtooth wave parses")
		alpha := texsuite.shader_stage_get_alpha_gen(stage1)
		testing.expect(t, alpha.kind == .Wave && alpha.func == .Noise, "mixed-case noise wave parses")
		mod := texsuite.shader_stage_tcmod_at(stage1, 0)
		testing.expect(t, mod.kind == .Stretch && mod.func == .Square, "mixed-case stretch square parses")
		shader_expect_f32(t, mod.base, 1, 1e-4, "mixed-case stretch base")
		shader_expect_f32(t, mod.amp, 2, 1e-4, "mixed-case stretch amp")
		shader_expect_f32(t, mod.phase, 3, 1e-4, "mixed-case stretch phase")
		shader_expect_f32(t, mod.freq, 4, 1e-4, "mixed-case stretch freq")
	}
	stage2 := texsuite.shader_block_stage_at(block, 2)
	if testing.expect(t, stage2 != nil, "mixed-case stage2 exists") {
		map_item := texsuite.shader_stage_find_item(stage2, .Map)
		if testing.expect(t, map_item != nil, "mixed-case animMap exists") {
			testing.expect(t, map_item.map_data.kind == .AnimMap, "mixed-case animMap kind")
			shader_expect_f32(t, map_item.map_data.freq, 3, 1e-4, "mixed-case animMap freq")
			shader_expect_frames(t, map_item.map_data.frames[:], []string{"Textures/F1.Tga", "Textures/F2.Tga"}, "mixed-case animMap frames")
		}
		testing.expect(t, texsuite.shader_stage_get_blend(stage2).kind == .Add, "mixed-case blendFunc add parses")
		testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage2).kind == .Vertex, "mixed-case rgbGen vertex parses")
		testing.expect(t, texsuite.shader_stage_get_alpha_gen(stage2).kind == .Portal, "mixed-case alphaGen portal parses")
		testing.expect(t, texsuite.shader_stage_get_tc_gen(stage2) == .Base, "mixed-case tcGen base parses")
		mod := texsuite.shader_stage_tcmod_at(stage2, 0)
		testing.expect(t, mod.kind == .Turb && mod.func == .Sin, "mixed-case turb parses")
		shader_expect_f32(t, mod.base, 1, 1e-4, "mixed-case turb base")
		shader_expect_f32(t, mod.amp, 2, 1e-4, "mixed-case turb amp")
		shader_expect_f32(t, mod.phase, 3, 1e-4, "mixed-case turb phase")
		shader_expect_f32(t, mod.freq, 4, 1e-4, "mixed-case turb freq")
	}

	texsuite.shader_stage_set_rgb_gen(stage0, texsuite.shader_stage_get_rgb_gen(stage0))
	edited1 := texsuite.shader_file_to_string(&file)
	defer delete(edited1)
	shader_expect_edit(t, case_text, edited1, "RGBGEN ExAcTvErTeX", "rgbGen exactVertex", "canonical rgbGen write lowercases directive")

	texsuite.shader_stage_set_rgb_gen(stage1, texsuite.shader_stage_get_rgb_gen(stage1))
	edited2 := texsuite.shader_file_to_string(&file)
	defer delete(edited2)
	shader_expect_edit(t, edited1, edited2,
		"RGBGEN WAVE InVeRsEsAwToOtH 0 1 0 1",
		"rgbGen wave inversesawtooth 0 1 0 1",
		"canonical wave write lowercases function")

	texsuite.shader_stage_set_alpha_gen(stage1, texsuite.shader_stage_get_alpha_gen(stage1))
	edited3 := texsuite.shader_file_to_string(&file)
	defer delete(edited3)
	shader_expect_edit(t, edited2, edited3,
		"ALPHAGEN WAVE NoIsE 0 1 0 1",
		"alphaGen wave noise 0 1 0 1",
		"canonical alphaGen wave write lowercases function")

	reparsed := texsuite.shader_file_parse(edited3)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, edited3, "canonical mixed-case edits reparse stably")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed mixed-case block exists") {
		reparsed_stage1 := texsuite.shader_block_stage_at(reparsed_block, 1)
		if testing.expect(t, reparsed_stage1 != nil, "reparsed mixed-case stage1 exists") {
			rgb := texsuite.shader_stage_get_rgb_gen(reparsed_stage1)
			testing.expect(t, rgb.kind == .Wave && rgb.func == .InverseSawtooth, "canonical inverse sawtooth reparses")
			alpha := texsuite.shader_stage_get_alpha_gen(reparsed_stage1)
			testing.expect(t, alpha.kind == .Wave && alpha.func == .Noise, "canonical noise wave reparses")
		}
	}
}

@(test)
shader_untouched_rgb_const_keeps_its_text :: proc(t: ^testing.T) {
	text := "tex {\n    {\n        map a.tga\n        rgbGen const ( 1.0 .5 0.50 )\n    }\n    {\n        map b.tga\n        rgbGen const 1.0 .5 0.50\n    }\n}\n"
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, text, "untouched rgbGen const lines are saved as they were")
}
