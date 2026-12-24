// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:texsuite"

shader_review_count_items :: proc(stage: ^texsuite.Shader_Stage, kind: texsuite.Shader_Stage_Item_Kind) -> int {
	count := 0
	for i in 0 ..< texsuite.shader_stage_item_count(stage) {
		item := texsuite.shader_stage_item_at(stage, i)
		if item != nil && item.kind == kind do count += 1
	}
	return count
}

@(test)
shader_review_rgb_const_brackets_parse_and_write :: proc(t: ^testing.T) {
	text := `textures/const_forms {
    {
        rgbGen const 1 0.5 0.5
    }
    {
        rgbGen const ( 1 0.5 0.5 )
    }
    {
        rgbGen const (0.25 0.5 0.75)
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "const bracket block exists") do return
	testing.expect(t, texsuite.shader_block_stage_count(block) == 3, "const bracket fixture has three stages")
	expected := [3][3]f32{{1, 0.5, 0.5}, {1, 0.5, 0.5}, {0.25, 0.5, 0.75}}
	for i in 0 ..< 3 {
		stage := texsuite.shader_block_stage_at(block, i)
		if !testing.expectf(t, stage != nil, "const stage %d exists", i) do continue
		rgb := texsuite.shader_stage_get_rgb_gen(stage)
		testing.expectf(t, rgb.kind == .Const, "const stage %d kind is Const, got %v", i, rgb.kind)
		shader_expect_f32(t, rgb.color[0], expected[i][0], 1e-4, "const bracket r")
		shader_expect_f32(t, rgb.color[1], expected[i][1], 1e-4, "const bracket g")
		shader_expect_f32(t, rgb.color[2], expected[i][2], 1e-4, "const bracket b")
		texsuite.shader_stage_set_rgb_gen(stage, rgb)
	}
	written := texsuite.shader_file_to_string(&file)
	defer delete(written)
	want := `textures/const_forms {
    {
        rgbGen const ( 1 0.5 0.5 )
    }
    {
        rgbGen const ( 1 0.5 0.5 )
    }
    {
        rgbGen const ( 0.25 0.5 0.75 )
    }
}
`
	testing.expectf(t, written == want, "edited unbracketed and bracketed const write bracketed form:\n%s", written)
	reparsed := texsuite.shader_file_parse(written)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, want, "bracketed const output reparses byte identically")
}

@(test)
shader_review_unknown_keyword_values_parse_write_and_replace :: proc(t: ^testing.T) {
	text := `textures/unknown_values {
    {
        rgbGen identityLighting
    }
    {
        rgbGen oneMinusVertex
    }
    {
        rgbGen oneMinusEntity
    }
    {
        rgbGen someUnknown
    }
    {
        alphaGen lightingSpecular
    }
    {
        tcGen vector ( 1 0 0 ) ( 1 0 0 )
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, text, "unknowable keyword values keep raw bytes when unedited")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "unknown values block exists") do return
	testing.expect(t, texsuite.shader_block_stage_count(block) == 6, "unknown values fixture has six stages")
	stage0 := texsuite.shader_block_stage_at(block, 0)
	stage1 := texsuite.shader_block_stage_at(block, 1)
	stage2 := texsuite.shader_block_stage_at(block, 2)
	stage3 := texsuite.shader_block_stage_at(block, 3)
	stage4 := texsuite.shader_block_stage_at(block, 4)
	stage5 := texsuite.shader_block_stage_at(block, 5)
	if !testing.expect(t, stage0 != nil && stage1 != nil && stage2 != nil && stage3 != nil && stage4 != nil && stage5 != nil, "unknown values stages exist") do return
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage0).kind == .IdentityLighting, "identityLighting parses")
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage1).kind == .OneMinusVertex, "rgbGen oneMinusVertex parses")
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage2).kind == .OneMinusEntity, "rgbGen oneMinusEntity parses")
	rgb_unknown := texsuite.shader_stage_get_rgb_gen(stage3)
	testing.expect(t, rgb_unknown.kind == .Unknown && rgb_unknown.unknown == "someUnknown",
		"unknown rgbGen value parses as Unknown with text")
	alpha_unknown := texsuite.shader_stage_get_alpha_gen(stage4)
	testing.expect(t, alpha_unknown.kind == .Unknown && alpha_unknown.unknown == "lightingSpecular",
		"unknown alphaGen value parses as Unknown with text")
	testing.expect(t, texsuite.shader_stage_get_tc_gen(stage5) == .Unknown, "unknown tcGen parses as Unknown")
	testing.expectf(t, texsuite.shader_stage_get_tc_gen_unknown(stage5) == "vector ( 1 0 0 ) ( 1 0 0 )",
		"unknown tcGen text got %s", texsuite.shader_stage_get_tc_gen_unknown(stage5))

	// Replacing an unknown rgbGen line replaces it in place instead of duplicating it.
	texsuite.shader_stage_set_rgb_gen(stage3, texsuite.Shader_RgbGen{kind = .IdentityLighting})
	testing.expect(t, shader_review_count_items(stage3, .RgbGen) == 1, "set_rgb_gen replaces unknown rgbGen line")
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage3).kind == .IdentityLighting, "replacement rgbGen value")
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(stage3).unknown == "", "known replacement clears unknown text")
	// Replacing unknown alphaGen line.
	texsuite.shader_stage_set_alpha_gen(stage4, texsuite.Shader_AlphaGen{kind = .Portal})
	testing.expect(t, shader_review_count_items(stage4, .AlphaGen) == 1, "set_alpha_gen replaces unknown alphaGen line")
	testing.expect(t, texsuite.shader_stage_get_alpha_gen(stage4).kind == .Portal, "replacement alphaGen value")
	// Replacing unknown tcGen line.
	texsuite.shader_stage_set_tc_gen(stage5, .Base)
	testing.expect(t, shader_review_count_items(stage5, .TcGen) == 1, "set_tc_gen replaces unknown tcGen line")
	testing.expect(t, texsuite.shader_stage_get_tc_gen(stage5) == .Base, "replacement tcGen value")
	testing.expect(t, len(texsuite.shader_stage_get_tc_gen_unknown(stage5)) == 0, "known replacement clears tcGen unknown text")

	written := texsuite.shader_file_to_string(&file)
	defer delete(written)
	testing.expect(t, shader_contains(written, "rgbGen identityLighting"), "new known rgbGen writes canonical text")
	testing.expect(t, shader_contains(written, "alphaGen portal"), "replaced alphaGen writes canonical text")
	testing.expect(t, shader_contains(written, "tcGen base"), "replaced tcGen writes canonical text")
	testing.expect(t, !shader_contains(written, "someUnknown"), "old unknown rgbGen text removed")
	testing.expect(t, !shader_contains(written, "lightingSpecular"), "old unknown alphaGen text removed")
	testing.expect(t, !shader_contains(written, "vector ( 1 0 0 ) ( 1 0 0 )"), "old unknown tcGen text removed")
	reparsed := texsuite.shader_file_parse(written)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, written, "replaced unknown directives reparse stably")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed unknown values block exists") {
		rstage3 := texsuite.shader_block_stage_at(reparsed_block, 3)
		rstage4 := texsuite.shader_block_stage_at(reparsed_block, 4)
		rstage5 := texsuite.shader_block_stage_at(reparsed_block, 5)
		if testing.expect(t, rstage3 != nil && rstage4 != nil && rstage5 != nil, "reparsed replacement stages exist") {
			testing.expect(t, texsuite.shader_stage_get_rgb_gen(rstage3).kind == .IdentityLighting, "reparsed rgbGen replacement")
			testing.expect(t, texsuite.shader_stage_get_alpha_gen(rstage4).kind == .Portal, "reparsed alphaGen replacement")
			testing.expect(t, texsuite.shader_stage_get_tc_gen(rstage5) == .Base, "reparsed tcGen replacement")
		}
	}
}

@(test)
shader_review_valid_word_and_core_setter_validation :: proc(t: ^testing.T) {
	invalid_words := [10]string{"", "a b", "a\tb", "a{b", "a}b", "a\"b", "a//b", "a/*b", "a\nb", "a b c"}
	for word in invalid_words {
		testing.expectf(t, !texsuite.shader_is_valid_word(word), "invalid word accepted: %s", word)
	}
	valid_words := [5]string{"textures/my/a-b.tga", "surfaceparm_x", "$open", "$whiteimage", "textures/my/a_b.png"}
	for word in valid_words {
		testing.expectf(t, texsuite.shader_is_valid_word(word), "valid word rejected: %s", word)
	}

	text := `textures/good {
    surfaceparm solid
    cull back
    qer_editorimage textures/ed.tga
    {
        map textures/good.tga
        blendFunc GL_SRC_ALPHA GL_ONE
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "validation block exists") do return
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "validation stage exists") do return
	snapshot := texsuite.shader_file_to_string(&file)
	defer delete(snapshot)

	for bad in invalid_words {
		texsuite.shader_block_set_name(block, bad)
		testing.expectf(t, block.name == "textures/good", "invalid name %s changed value", bad)
		texsuite.shader_block_set_cull(block, bad)
		testing.expectf(t, texsuite.shader_block_get_cull(block) == "back", "invalid cull %s changed value", bad)
		if len(bad) > 0 do texsuite.shader_block_set_editorimage(block, bad)   // empty removes it
		testing.expectf(t, texsuite.shader_block_get_editorimage(block) == "textures/ed.tga", "invalid editorimage %s changed value", bad)
		testing.expectf(t, !texsuite.shader_block_add_surfaceparm(block, bad), "invalid surfaceparm %s accepted", bad)
		testing.expectf(t, texsuite.shader_block_surfaceparm_count(block) == 1, "invalid surfaceparm %s changed count", bad)
		texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .Map, path = bad})
		texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .ClampMap, path = bad})
		map_item := texsuite.shader_stage_find_item(stage, .Map)
		if testing.expectf(t, map_item != nil, "map item survives invalid path %s", bad) {
			testing.expectf(t, map_item.map_data.kind == .Map && map_item.map_data.path == "textures/good.tga",
				"invalid map path %s changed map", bad)
		}
		texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .AnimMap})
		bad_frames := texsuite.Shader_Map{kind = .AnimMap}
		bad_frames.frames = make([dynamic]string)
		append(&bad_frames.frames, "textures/frame.tga")
		append(&bad_frames.frames, bad)
		texsuite.shader_stage_set_map(stage, bad_frames)
		delete(bad_frames.frames)
		map_item = texsuite.shader_stage_find_item(stage, .Map)
		if testing.expectf(t, map_item != nil, "map item survives invalid animMap %s", bad) {
			testing.expectf(t, map_item.map_data.kind == .Map && map_item.map_data.path == "textures/good.tga",
				"invalid animMap %s changed map", bad)
		}
		texsuite.shader_stage_set_blend(stage, texsuite.Shader_Blend{kind = .GlPair, src = bad, dst = "GL_ONE"})
		texsuite.shader_stage_set_blend(stage, texsuite.Shader_Blend{kind = .GlPair, src = "GL_SRC_ALPHA", dst = bad})
		blend := texsuite.shader_stage_get_blend(stage)
		testing.expectf(t, blend.kind == .GlPair && blend.src == "GL_SRC_ALPHA" && blend.dst == "GL_ONE",
			"invalid blend %s changed blend", bad)
	}
	shader_expect_text(t, &file, snapshot, "invalid core setters leave file text unchanged")

	// Valid mutations still work after all refused invalid ones.
	texsuite.shader_block_set_name(block, "textures/renamed")
	testing.expect(t, block.name == "textures/renamed", "valid name accepted")
	texsuite.shader_block_set_cull(block, "front")
	testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "valid cull accepted")
	texsuite.shader_block_set_editorimage(block, "textures/ed2.tga")
	testing.expect(t, texsuite.shader_block_get_editorimage(block) == "textures/ed2.tga", "valid editorimage accepted")
	texsuite.shader_stage_set_blend(stage, texsuite.Shader_Blend{kind = .GlPair, src = "GL_ONE", dst = "GL_ZERO"})
	blend := texsuite.shader_stage_get_blend(stage)
	testing.expect(t, blend.src == "GL_ONE" && blend.dst == "GL_ZERO", "valid GL blend accepted")
	valid_frames := texsuite.Shader_Map{kind = .AnimMap, freq = 2}
	valid_frames.frames = make([dynamic]string)
	append(&valid_frames.frames, "textures/valid.tga")
	texsuite.shader_stage_set_map(stage, valid_frames)
	delete(valid_frames.frames)
	map_item := texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, map_item != nil, "valid animMap item exists") {
		testing.expect(t, map_item.map_data.kind == .AnimMap && len(map_item.map_data.frames) == 1 &&
			map_item.map_data.frames[0] == "textures/valid.tga", "valid animMap accepted")
	}
	written := texsuite.shader_file_to_string(&file)
	defer delete(written)
	shader_expect_roundtrip(t, written, "validated valid edits roundtrip")
}
