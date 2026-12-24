// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:testing"
import "src:texsuite"

@(test)
shader_roundtrip_preserves_synthetic_comments_unknowns_and_garbage :: proc(t: ^testing.T) {
	shader_expect_roundtrip(t, "", "empty file")
	shader_expect_roundtrip(t, "   \n\t\n", "whitespace only")
	shader_expect_roundtrip(t, "// only a line comment\n/* block\n comment */\n", "comments only")
	shader_expect_roundtrip(t, "/* unterminated block comment", "unterminated top-level comment")
	shader_expect_roundtrip(t, SHADER_EDIT_FIXTURE, "editing fixture")
	shader_expect_roundtrip(t, SHADER_ROUNDTRIP_TEXT, "synthetic multi-block text")
	shader_expect_roundtrip(t, SHADER_UNKNOWN_TEXT, "unknown and malformed directives")
	shader_expect_roundtrip(t, "textures/crlf\r\n{\r\n    cull back\r\n    {\r\n        map textures/crlf.tga\r\n    }\r\n}\r\n", "CRLF text")
	shader_expect_roundtrip(t, "}}}}", "stray closing braces")
	shader_expect_roundtrip(t, "{{{{", "stray opening braces")
	shader_expect_roundtrip(t, "s {\n    cull back\n} } }\n", "extra braces after a shader")
	shader_expect_roundtrip(t, "textures/nested {\n    cull back\n    {\n        map textures/a.tga\n        {\n            unknown nested brace stuff\n        }\n    }\n}\n", "nested braces inside a stage")
	shader_expect_roundtrip(t, "textures/unclosed {\n    cull back\n    {\n        map textures/a.tga\n", "unclosed block and stage")
	shader_expect_roundtrip(t, "textures/unclosed_comment {\n    cull back\n    /* unterminated", "unterminated block comment inside a block")
	shader_expect_roundtrip(t, "garbage } { \nstreet {\n    cull front\n    {\n        map $whiteimage\n", "garbage before an unclosed shader")
	shader_expect_roundtrip(t, "orphan directive value\n", "orphan top-level text")
}

@(test)
shader_parse_tolerates_unclosed_and_garbage_without_crashing :: proc(t: ^testing.T) {
	unclosed := texsuite.shader_file_parse("garbage } { \nstreet {\n    cull front\n    {\n        map $whiteimage\n")
	defer texsuite.shader_file_destroy(&unclosed)
	testing.expect(t, texsuite.shader_file_shader_count(&unclosed) == 1, "stray top-level braces are skipped")
	block := texsuite.shader_file_shader_at(&unclosed, 0)
	if testing.expect(t, block != nil, "unclosed shader is parsed") {
		testing.expect(t, block.name == "street", "shader name survives leading garbage")
		testing.expect(t, !block.has_close, "unclosed block records has_close=false")
		testing.expect(t, len(block.close_raw) == 0, "unclosed block has no close text")
		testing.expect(t, texsuite.shader_block_get_cull(block) == "front", "known directive before unclosed stage parses")
		testing.expect(t, texsuite.shader_block_stage_count(block) == 1, "unclosed stage is present")
		stage := texsuite.shader_block_stage_at(block, 0)
		if testing.expect(t, stage != nil, "unclosed stage exists") {
			testing.expect(t, !stage.has_close, "unclosed stage records has_close=false")
			testing.expect(t, texsuite.shader_stage_get_map_kind(stage) == .Whiteimage, "unclosed stage map parses")
		}
	}
	shader_expect_text(t, &unclosed, "garbage } { \nstreet {\n    cull front\n    {\n        map $whiteimage\n", "unclosed shader output")

	braces := texsuite.shader_file_parse("}}}}")
	defer texsuite.shader_file_destroy(&braces)
	testing.expect(t, texsuite.shader_file_shader_count(&braces) == 0, "stray closing braces make no shaders")
	shader_expect_text(t, &braces, "}}}}", "stray brace output")

	empty := texsuite.shader_file_parse("")
	defer texsuite.shader_file_destroy(&empty)
	testing.expect(t, len(empty.items) == 0, "empty text has no items")
	testing.expect(t, texsuite.shader_file_shader_count(&empty) == 0, "empty text has no shaders")

	synthetic := texsuite.shader_file_parse(SHADER_ROUNDTRIP_TEXT)
	defer texsuite.shader_file_destroy(&synthetic)
	testing.expect(t, texsuite.shader_file_shader_count(&synthetic) == 2, "synthetic text has two shaders")
	first := texsuite.shader_file_shader_at(&synthetic, 0)
	second := texsuite.shader_file_shader_at(&synthetic, 1)
	if testing.expect(t, first != nil && second != nil, "synthetic shader blocks exist") {
		testing.expect(t, first.name == "textures/room/wall", "first synthetic shader name")
		testing.expect(t, second.name == "graphics/sky", "second synthetic shader name")
		testing.expect(t, first.has_close && second.has_close, "synthetic blocks are closed")
		testing.expect(t, texsuite.shader_block_stage_count(first) == 2, "first synthetic shader has two stages")
		testing.expect(t, texsuite.shader_block_stage_count(second) == 2, "second synthetic shader has two stages")
		testing.expect(t, texsuite.shader_block_surfaceparm_count(first) == 2, "first synthetic shader has two surfaceparms")
		testing.expect(t, texsuite.shader_block_get_cull(first) == "back", "mixed-case spacing cull parses")
	}
}

@(test)
shader_file_read_write_missing_refusal_and_overwrite :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_io")
	defer suite_temp_cleanup(dir)

	path := fmt.aprintf("%s/roundtrip.shader", dir)
	defer delete(path)
	text := SHADER_ROUNDTRIP_TEXT
	testing.expect(t, suite_write_text(path, text), "write temp shader file")
	loaded, ok, message := texsuite.shader_file_read(path)
	defer texsuite.shader_file_destroy(&loaded)
	testing.expectf(t, ok && len(message) == 0, "shader_file_read failed: %s", message)
	testing.expect(t, texsuite.shader_file_shader_count(&loaded) == 2, "read loaded two shaders")
	shader_expect_text(t, &loaded, text, "shader_file_read roundtrip")

	missing_path := fmt.aprintf("%s/no_such_file.shader", dir)
	defer delete(missing_path)
	missing, missing_ok, missing_message := texsuite.shader_file_read(missing_path)
	defer texsuite.shader_file_destroy(&missing)
	testing.expect(t, !missing_ok, "missing read returns ok=false")
	testing.expect(t, len(missing_message) > 0, "missing read has a message")
	testing.expect(t, texsuite.shader_file_shader_count(&missing) == 0, "missing read returns empty file")

	new_path := fmt.aprintf("%s/new.shader", dir)
	defer delete(new_path)
	original_text := "textures/written {\n    surfaceparm solid\n}\n"
	writer := texsuite.shader_file_parse(original_text)
	defer texsuite.shader_file_destroy(&writer)
	write_ok, write_message := texsuite.shader_file_write(&writer, new_path, false)
	testing.expectf(t, write_ok && len(write_message) == 0, "shader_file_write failed: %s", write_message)
	reloaded, reload_ok, reload_message := texsuite.shader_file_read(new_path)
	defer texsuite.shader_file_destroy(&reloaded)
	testing.expectf(t, reload_ok && len(reload_message) == 0, "read back written file failed: %s", reload_message)
	shader_expect_text(t, &reloaded, original_text, "written file contents")

	different_text := "textures/different {\n    cull front\n}\n"
	different := texsuite.shader_file_parse(different_text)
	defer texsuite.shader_file_destroy(&different)
	refused, refused_message := texsuite.shader_file_write(&different, new_path, false)
	testing.expect(t, !refused, "write without overwrite refuses existing file")
	testing.expect(t, shader_contains(refused_message, "already exists"), "refusal message mentions already exists")
	after_refusal, read_err := os.read_entire_file(new_path, context.allocator)
	defer delete(after_refusal)
	testing.expect(t, read_err == nil, "read existing file after refusal")
	testing.expect(t, shader_bytes_are_text(after_refusal, original_text), "refusal leaves existing file unchanged")

	overwritten, overwrite_message := texsuite.shader_file_write(&different, new_path, true)
	testing.expectf(t, overwritten && len(overwrite_message) == 0, "overwrite write failed: %s", overwrite_message)
	after_overwrite, overwrite_err := os.read_entire_file(new_path, context.allocator)
	defer delete(after_overwrite)
	testing.expect(t, overwrite_err == nil, "read file after overwrite")
	testing.expect(t, shader_bytes_are_text(after_overwrite, different_text), "overwrite replaces file contents")

	nil_ok, nil_message := texsuite.shader_file_write(nil, new_path, true)
	testing.expect(t, !nil_ok, "writing a nil file fails")
	testing.expect(t, len(nil_message) > 0, "nil write has a message")
}

@(test)
shader_clone_equal_and_deep_independence :: proc(t: ^testing.T) {
	original := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&original)
	clone := texsuite.shader_file_clone(&original)
	defer texsuite.shader_file_destroy(&clone)
	testing.expect(t, texsuite.shader_file_equal(&original, &clone), "fresh clone equals original")
	testing.expect(t, texsuite.shader_file_equal(&original, &original), "file equals itself")

	same := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&same)
	testing.expect(t, texsuite.shader_file_equal(&original, &same), "same text parses equal")

	clone_block := texsuite.shader_file_shader_at(&clone, 0)
	if testing.expect(t, clone_block != nil, "clone first block exists") {
		texsuite.shader_block_set_name(clone_block, "textures/cloned")
		texsuite.shader_block_set_cull(clone_block, "front")
		texsuite.shader_block_add_surfaceparm(clone_block, "solid")
		stage := texsuite.shader_block_stage_at(clone_block, 0)
		if testing.expect(t, stage != nil, "clone first stage exists") {
			texsuite.shader_stage_set_blend(stage, texsuite.Shader_Blend{kind = .Filter})
			texsuite.shader_stage_set_tc_gen(stage, .Environment)
		}
	}
	testing.expect(t, !texsuite.shader_file_equal(&original, &clone), "edited clone is not equal to original")
	shader_expect_text(t, &original, SHADER_EDIT_FIXTURE, "editing clone leaves original bytes untouched")
	clone_text := texsuite.shader_file_to_string(&clone)
	defer delete(clone_text)
	testing.expect(t, clone_text != SHADER_EDIT_FIXTURE, "clone output reflects edits")

	deep_text := `textures/clone_deep {
    surfaceparm solid
    cull back
    qer_editorimage textures/ed.tga
    {
        animMap 2.5 textures/a.tga textures/b.tga
        blendFunc GL_SRC_ALPHA GL_ONE
        rgbGen wave sin 0.5 0.25 0.125 2
        alphaFunc GE128
        tcGen environment
        tcMod stretch triangle 1 0.1 0 0.5
    }
}
`
	deep_original := texsuite.shader_file_parse(deep_text)
	defer texsuite.shader_file_destroy(&deep_original)
	deep_clone := texsuite.shader_file_clone(&deep_original)
	defer texsuite.shader_file_destroy(&deep_clone)
	testing.expect(t, texsuite.shader_file_equal(&deep_original, &deep_clone), "deep clone equals original")
	deep_block := texsuite.shader_file_shader_at(&deep_clone, 0)
	if testing.expect(t, deep_block != nil, "deep clone block exists") {
		texsuite.shader_block_set_name(deep_block, "textures/clone_deep_edited")
		texsuite.shader_block_set_cull(deep_block, "none")
		texsuite.shader_block_set_editorimage(deep_block, "textures/ed2.tga")
		texsuite.shader_block_add_surfaceparm(deep_block, "metal")
		stage := texsuite.shader_block_stage_at(deep_block, 0)
		if testing.expect(t, stage != nil, "deep clone stage exists") {
			replacement := texsuite.Shader_Map{kind = .AnimMap, freq = 7.25}
			replacement.frames = make([dynamic]string)
			append(&replacement.frames, "textures/c.tga")
			append(&replacement.frames, "textures/d.tga")
			append(&replacement.frames, "textures/e.tga")
			texsuite.shader_stage_set_map(stage, replacement)
			delete(replacement.frames)
			texsuite.shader_stage_set_blend(stage, texsuite.Shader_Blend{kind = .GlPair, src = "GL_ONE", dst = "GL_ONE_MINUS_SRC_ALPHA"})
			texsuite.shader_stage_set_rgb_gen(stage, texsuite.Shader_RgbGen{kind = .Const, color = [3]f32{0.25, 0.5, 0.75}})
			texsuite.shader_stage_set_alpha_func(stage, texsuite.Shader_AlphaFunc{has = true, func = "GT0"})
			texsuite.shader_stage_set_tc_gen(stage, .Base)
			texsuite.shader_stage_set_tcmod(stage, 0, texsuite.Shader_TcMod{kind = .Scroll, s = 0.5, t = -0.25})
		}
	}
	testing.expect(t, !texsuite.shader_file_equal(&deep_original, &deep_clone), "deep clone edit differs")
	shader_expect_text(t, &deep_original, deep_text, "deep clone edit leaves original untouched")

	deep_written := texsuite.shader_file_to_string(&deep_clone)
	defer delete(deep_written)
	deep_reparsed := texsuite.shader_file_parse(deep_written)
	defer texsuite.shader_file_destroy(&deep_reparsed)
	shader_expect_text(t, &deep_reparsed, deep_written, "deep clone edits reparse stably")
	edited_block := texsuite.shader_file_shader_at(&deep_reparsed, 0)
	if testing.expect(t, edited_block != nil, "reparsed deep block exists") {
		testing.expect(t, edited_block.name == "textures/clone_deep_edited", "cloned name edit persists")
		testing.expect(t, texsuite.shader_block_get_cull(edited_block) == "none", "cloned cull edit persists")
		stage := texsuite.shader_block_stage_at(edited_block, 0)
		if testing.expect(t, stage != nil, "reparsed deep stage exists") {
			item := texsuite.shader_stage_find_item(stage, .Map)
			if testing.expect(t, item != nil, "reparsed deep map exists") {
				testing.expect(t, item.map_data.kind == .AnimMap, "cloned animMap kind persists")
				shader_expect_f32(t, item.map_data.freq, 7.25, 1e-4, "cloned animMap freq persists")
				shader_expect_frames(t, item.map_data.frames[:], []string{"textures/c.tga", "textures/d.tga", "textures/e.tga"}, "cloned animMap frames persist")
			}
			blend := texsuite.shader_stage_get_blend(stage)
			testing.expect(t, blend.kind == .GlPair && blend.src == "GL_ONE" && blend.dst == "GL_ONE_MINUS_SRC_ALPHA", "cloned GL blend persists")
			testing.expect(t, texsuite.shader_stage_get_tc_gen(stage) == .Base, "cloned tcGen persists")
		}
	}
}

@(test)
shader_edits_are_deterministic_and_parse_back_equal :: proc(t: ^testing.T) {
	file := texsuite.shader_file_parse(SHADER_EDIT_FIXTURE)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "determinism block exists") do return
	texsuite.shader_block_set_name(block, "textures/deterministic")
	texsuite.shader_block_set_cull(block, "front")
	texsuite.shader_block_set_editorimage(block, "textures/det_ed.tga")
	texsuite.shader_block_add_surfaceparm(block, "solid")
	texsuite.shader_block_remove_surfaceparm(block, 0)
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "determinism stage exists") do return
	texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .ClampMap, path = "textures/det_map.tga"})
	texsuite.shader_stage_set_blend(stage, texsuite.Shader_Blend{kind = .Blend})
	texsuite.shader_stage_set_rgb_gen(stage, texsuite.Shader_RgbGen{kind = .Wave, func = .Triangle, base = 0.5, amp = 0.25, phase = 0.125, freq = 2})
	texsuite.shader_stage_set_alpha_gen(stage, texsuite.Shader_AlphaGen{kind = .Const, alpha = 0.5})
	texsuite.shader_stage_set_alpha_func(stage, texsuite.Shader_AlphaFunc{has = true, func = "GT0"})
	texsuite.shader_stage_set_tc_gen(stage, .Environment)
	texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Rotate, angle = 90})
	texsuite.shader_stage_set_tcmod(stage, 0, texsuite.Shader_TcMod{kind = .Scroll, s = 0.125, t = -0.25})
	texsuite.shader_stage_remove_tcmod(stage, 1)

	first := texsuite.shader_file_to_string(&file)
	defer delete(first)
	second := texsuite.shader_file_to_string(&file)
	defer delete(second)
	testing.expect(t, first == second, "serializing the same edits twice is deterministic")

	reparsed := texsuite.shader_file_parse(first)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, first, "edited output reparses and writes identically")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed edited block exists") {
		testing.expect(t, reparsed_block.name == "textures/deterministic", "edited name reparses")
		testing.expect(t, texsuite.shader_block_get_cull(reparsed_block) == "front", "edited cull reparses")
		testing.expect(t, texsuite.shader_block_get_editorimage(reparsed_block) == "textures/det_ed.tga", "edited editorimage reparses")
		testing.expect(t, texsuite.shader_block_surfaceparm_count(reparsed_block) == 2, "surfaceparm add/remove count reparses")
		reparsed_stage := texsuite.shader_block_stage_at(reparsed_block, 0)
		if testing.expect(t, reparsed_stage != nil, "reparsed edited stage exists") {
			testing.expect(t, texsuite.shader_stage_get_map_kind(reparsed_stage) == .ClampMap, "edited map kind reparses")
			testing.expect(t, texsuite.shader_stage_get_blend(reparsed_stage).kind == .Blend, "edited blend reparses")
			rgb := texsuite.shader_stage_get_rgb_gen(reparsed_stage)
			testing.expect(t, rgb.kind == .Wave && rgb.func == .Triangle, "edited rgbGen kind/func reparse")
			alpha := texsuite.shader_stage_get_alpha_gen(reparsed_stage)
			testing.expect(t, alpha.kind == .Const, "edited alphaGen reparses")
			af := texsuite.shader_stage_get_alpha_func(reparsed_stage)
			testing.expect(t, af.has && af.func == "GT0", "edited alphaFunc reparses")
			testing.expect(t, texsuite.shader_stage_get_tc_gen(reparsed_stage) == .Environment, "edited tcGen reparses")
			testing.expect(t, texsuite.shader_stage_tcmod_count(reparsed_stage) == 2, "tcMod add/remove count reparses")
			mod := texsuite.shader_stage_tcmod_at(reparsed_stage, 0)
			testing.expect(t, mod.kind == .Scroll, "edited tcMod kind reparses")
			shader_expect_f32(t, mod.s, 0.125, 1e-4, "edited tcMod s reparses")
			shader_expect_f32(t, mod.t, -0.25, 1e-4, "edited tcMod t reparses")
			added_mod := texsuite.shader_stage_tcmod_at(reparsed_stage, 1)
			testing.expect(t, added_mod.kind == .Rotate, "added tcMod kind reparses")
			shader_expect_f32(t, added_mod.angle, 90, 1e-4, "added tcMod angle reparses")
		}
	}
}
