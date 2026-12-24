// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:texsuite"

@(test)
shader_stages_add_remove_move_and_preserve_raw :: proc(t: ^testing.T) {
	add_file := texsuite.shader_file_parse("textures/s {\n    cull back\n}\n")
	defer texsuite.shader_file_destroy(&add_file)
	add_block := texsuite.shader_file_shader_at(&add_file, 0)
	if !testing.expect(t, add_block != nil, "stage add block exists") do return
	stage_index := texsuite.shader_block_add_stage(add_block)
	testing.expect(t, stage_index == 0, "first added stage index")
	testing.expect(t, texsuite.shader_block_stage_count(add_block) == 1, "add stage increases stage count")
	added_stage := texsuite.shader_block_stage_at(add_block, 0)
	if testing.expect(t, added_stage != nil, "added stage exists") {
		map_item := texsuite.shader_stage_find_item(added_stage, .Map)
		if testing.expect(t, map_item != nil, "added stage has map item") {
			testing.expect(t, map_item.map_data.kind == .Whiteimage, "default stage map is $whiteimage")
			testing.expect(t, len(map_item.map_data.path) == 0, "default stage map path is empty")
			testing.expect(t, len(map_item.map_data.frames) == 0, "default stage map has no frames")
		}
		testing.expect(t, texsuite.shader_stage_find_item(added_stage, .Blend) == nil, "default stage has no blend item")
		blend := texsuite.shader_stage_get_blend(added_stage)
		testing.expect(t, blend.kind == .None, "default stage blend is None")
	}
	expected := "textures/s {\n    cull back\n    {\n        map $whiteimage\n    }\n}\n"
	shader_expect_text(t, &add_file, expected, "add default stage output")
	reparsed := texsuite.shader_file_parse(expected)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, expected, "default stage output reparses")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed added stage block exists") {
		reparsed_stage := texsuite.shader_block_stage_at(reparsed_block, 0)
		if testing.expect(t, reparsed_stage != nil, "reparsed added stage exists") {
			testing.expect(t, texsuite.shader_stage_get_map_kind(reparsed_stage) == .Whiteimage, "reparsed default stage map kind")
			testing.expect(t, texsuite.shader_stage_get_blend(reparsed_stage).kind == .None, "reparsed default stage has no blend")
		}
	}

	stages_text := `textures/stages {
    {
        map textures/one.tga
        // one comment
    }
    // between
    {
        map textures/two.tga
    }
    {
        map textures/three.tga
    }
}
`
	swapped_text := `textures/stages {
    {
        map textures/two.tga
    }
    // between
    {
        map textures/one.tga
        // one comment
    }
    {
        map textures/three.tga
    }
}
`
	file := texsuite.shader_file_parse(stages_text)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "stage move block exists") do return
	testing.expect(t, texsuite.shader_block_stage_count(block) == 3, "move fixture has three stages")
	testing.expect(t, texsuite.shader_block_stage_at(block, -1) == nil, "negative stage index is nil")
	testing.expect(t, texsuite.shader_block_stage_at(block, 3) == nil, "past-end stage index is nil")
	testing.expect(t, !texsuite.shader_block_move_stage(block, -1, 1), "negative move index refused")
	testing.expect(t, !texsuite.shader_block_move_stage(block, 3, 0), "past-end move index refused")
	testing.expect(t, !texsuite.shader_block_move_stage(block, 0, -1), "move before first refused")
	testing.expect(t, !texsuite.shader_block_move_stage(block, 0, 3), "move past last refused")
	testing.expect(t, !texsuite.shader_block_move_stage(block, 2, 1), "move last down past end refused")
	testing.expect(t, !texsuite.shader_block_move_stage(block, 1, -2), "move second up past front refused")
	testing.expect(t, texsuite.shader_block_move_stage(block, 0, 0), "zero move succeeds")
	shader_expect_text(t, &file, stages_text, "zero move leaves text unchanged")

	testing.expect(t, texsuite.shader_block_move_stage(block, 0, 1), "move first stage down")
	shader_expect_text(t, &file, swapped_text, "move stage swaps stage bodies and keeps comments in place")
	stage0 := texsuite.shader_block_stage_at(block, 0)
	stage1 := texsuite.shader_block_stage_at(block, 1)
	stage2 := texsuite.shader_block_stage_at(block, 2)
	shader_expect_stage_map_path(t, stage0, "textures/two.tga", "stage0 after move down")
	shader_expect_stage_map_path(t, stage1, "textures/one.tga", "stage1 after move down")
	shader_expect_stage_map_path(t, stage2, "textures/three.tga", "stage2 after move down")

	testing.expect(t, texsuite.shader_block_move_stage(block, 0, 1), "move stage back")
	shader_expect_text(t, &file, stages_text, "moving stage back restores original bytes")

	testing.expect(t, texsuite.shader_block_move_stage(block, 0, 2), "move first stage to end")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 0), "textures/two.tga", "move up by two stage0")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/three.tga", "move up by two stage1")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 2), "textures/one.tga", "move up by two stage2")
	testing.expect(t, texsuite.shader_block_move_stage(block, 2, -2), "move last stage to front")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 0), "textures/one.tga", "move back by two stage0")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/two.tga", "move back by two stage1")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 2), "textures/three.tga", "move back by two stage2")
	shader_expect_text(t, &file, stages_text, "moves back restore original bytes")

	testing.expect(t, texsuite.shader_block_remove_stage(block, 1), "remove middle stage succeeds")
	testing.expect(t, texsuite.shader_block_stage_count(block) == 2, "remove stage decreases count")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 0), "textures/one.tga", "stage after remove index0")
	shader_expect_stage_map_path(t, texsuite.shader_block_stage_at(block, 1), "textures/three.tga", "stage after remove index1")
	testing.expect(t, !texsuite.shader_block_remove_stage(block, -1), "negative stage remove refused")
	testing.expect(t, !texsuite.shader_block_remove_stage(block, 2), "past-end stage remove refused")
	removed := texsuite.shader_file_to_string(&file)
	defer delete(removed)
	shader_expect_edit(t, stages_text, removed,
		"{\n        map textures/two.tga\n    }",
		"",
		"remove stage preserves surrounding comments and raw text")
	testing.expect(t, shader_contains(removed, "// between"), "between-stage comment survives stage removal")
	testing.expect(t, shader_contains(removed, "// one comment"), "stage comment of remaining stage survives")
}

@(test)
shader_stage_map_forms_parse_and_set_map :: proc(t: ^testing.T) {
	maps_text := `textures/maps {
    {
        map textures/plain.tga
    }
    {
        clampmap textures/clamped.tga
    }
    {
        map $lightmap
    }
    {
        map $whiteimage
    }
    {
        $lightmap
    }
    {
        $whiteimage
    }
    {
        animMap 4 textures/a.tga textures/b.tga textures/c.tga
    }
}
`
	file := texsuite.shader_file_parse(maps_text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, maps_text, "map forms fixture roundtrips")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "map forms block exists") do return
	testing.expect(t, texsuite.shader_block_stage_count(block) == 7, "map forms fixture has seven stages")

	stage0 := texsuite.shader_block_stage_at(block, 0)
	shader_expect_stage_map_path(t, stage0, "textures/plain.tga", "plain map")
	testing.expect(t, texsuite.shader_stage_get_map_kind(stage0) == .Map, "plain map kind")

	stage1 := texsuite.shader_block_stage_at(block, 1)
	if testing.expect(t, stage1 != nil, "clampmap stage exists") {
		item := texsuite.shader_stage_find_item(stage1, .Map)
		if testing.expect(t, item != nil, "clampmap item exists") {
			testing.expect(t, item.map_data.kind == .ClampMap && item.map_data.path == "textures/clamped.tga", "clampmap values")
		}
		testing.expect(t, texsuite.shader_stage_get_map_kind(stage1) == .ClampMap, "clampmap kind")
	}

	stage2 := texsuite.shader_block_stage_at(block, 2)
	if testing.expect(t, stage2 != nil, "map lightmap stage exists") {
		item := texsuite.shader_stage_find_item(stage2, .Map)
		if testing.expect(t, item != nil, "map lightmap item exists") {
			testing.expect(t, item.map_data.kind == .Lightmap && len(item.map_data.path) == 0, "map $lightmap values")
		}
		testing.expect(t, texsuite.shader_stage_get_map_kind(stage2) == .Lightmap, "map $lightmap kind")
	}

	stage3 := texsuite.shader_block_stage_at(block, 3)
	if testing.expect(t, stage3 != nil, "map whiteimage stage exists") {
		item := texsuite.shader_stage_find_item(stage3, .Map)
		if testing.expect(t, item != nil, "map whiteimage item exists") {
			testing.expect(t, item.map_data.kind == .Whiteimage && len(item.map_data.path) == 0, "map $whiteimage values")
		}
		testing.expect(t, texsuite.shader_stage_get_map_kind(stage3) == .Whiteimage, "map $whiteimage kind")
	}

	stage4 := texsuite.shader_block_stage_at(block, 4)
	if testing.expect(t, stage4 != nil, "bare lightmap stage exists") {
		item := texsuite.shader_stage_find_item(stage4, .Map)
		if testing.expect(t, item != nil, "bare lightmap item exists") {
			testing.expect(t, item.map_data.kind == .Lightmap && len(item.map_data.path) == 0, "bare $lightmap values")
		}
		testing.expect(t, texsuite.shader_stage_get_map_kind(stage4) == .Lightmap, "bare $lightmap kind")
	}

	stage5 := texsuite.shader_block_stage_at(block, 5)
	if testing.expect(t, stage5 != nil, "bare whiteimage stage exists") {
		item := texsuite.shader_stage_find_item(stage5, .Map)
		if testing.expect(t, item != nil, "bare whiteimage item exists") {
			testing.expect(t, item.map_data.kind == .Whiteimage && len(item.map_data.path) == 0, "bare $whiteimage values")
		}
		testing.expect(t, texsuite.shader_stage_get_map_kind(stage5) == .Whiteimage, "bare $whiteimage kind")
	}

	stage6 := texsuite.shader_block_stage_at(block, 6)
	if testing.expect(t, stage6 != nil, "animMap stage exists") {
		item := texsuite.shader_stage_find_item(stage6, .Map)
		if testing.expect(t, item != nil, "animMap item exists") {
			testing.expect(t, item.map_data.kind == .AnimMap, "animMap kind")
			shader_expect_f32(t, item.map_data.freq, 4, 1e-4, "animMap freq")
			testing.expect(t, len(item.map_data.path) == 0, "animMap path is empty")
			shader_expect_frames(t, item.map_data.frames[:], []string{"textures/a.tga", "textures/b.tga", "textures/c.tga"}, "animMap frames")
		}
		testing.expect(t, texsuite.shader_stage_get_map_kind(stage6) == .AnimMap, "animMap map kind")
	}

	bad_maps_text := `textures/bad_maps {
    {
        map
        clampmap
        animMap 4
        animMap nope textures/a.tga
        map a b
        $lightmap extra
    }
}
`
	bad_file := texsuite.shader_file_parse(bad_maps_text)
	defer texsuite.shader_file_destroy(&bad_file)
	shader_expect_text(t, &bad_file, bad_maps_text, "malformed map lines roundtrip")
	bad_block := texsuite.shader_file_shader_at(&bad_file, 0)
	if testing.expect(t, bad_block != nil, "bad maps block exists") {
		bad_stage := texsuite.shader_block_stage_at(bad_block, 0)
		if testing.expect(t, bad_stage != nil, "bad maps stage exists") {
			testing.expect(t, texsuite.shader_stage_find_item(bad_stage, .Map) == nil, "malformed map forms stay raw")
			testing.expect(t, texsuite.shader_stage_get_map_kind(bad_stage) == .None, "malformed maps leave kind None")
			testing.expect(t, texsuite.shader_stage_item_count(bad_stage) == 1, "malformed map body is one raw item")
			raw := texsuite.shader_stage_item_at(bad_stage, 0)
			if testing.expect(t, raw != nil, "malformed map raw item exists") {
				testing.expect(t, raw.kind == .Raw, "malformed map item kind is Raw")
			}
		}
	}

	map_text := "tex {\n    {\n        map textures/old.tga\n        blendFunc blend\n    }\n}\n"
	map_file := texsuite.shader_file_parse(map_text)
	defer texsuite.shader_file_destroy(&map_file)
	map_block := texsuite.shader_file_shader_at(&map_file, 0)
	if !testing.expect(t, map_block != nil, "set_map block exists") do return
	stage := texsuite.shader_block_stage_at(map_block, 0)
	if !testing.expect(t, stage != nil, "set_map stage exists") do return
	item := texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "set_map initial map item exists") {
		testing.expect(t, item.map_data.kind == .Map && item.map_data.path == "textures/old.tga", "set_map initial values")
	}

	texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .ClampMap, path = "textures/new_clamp.tga"})
	edited1 := texsuite.shader_file_to_string(&map_file)
	defer delete(edited1)
	shader_expect_edit(t, map_text, edited1, "map textures/old.tga", "clampmap textures/new_clamp.tga", "set_map changes map form")
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "clamped map item exists") {
		testing.expect(t, item.map_data.kind == .ClampMap && item.map_data.path == "textures/new_clamp.tga", "set_map clampmap values")
	}
	testing.expect(t, texsuite.shader_stage_get_map_kind(stage) == .ClampMap, "set_map clampmap kind")

	animated := texsuite.Shader_Map{kind = .AnimMap, freq = 2.5}
	animated.frames = make([dynamic]string)
	append(&animated.frames, "textures/f1.tga")
	append(&animated.frames, "textures/f2.tga")
	texsuite.shader_stage_set_map(stage, animated)
	delete(animated.frames)
	edited2 := texsuite.shader_file_to_string(&map_file)
	defer delete(edited2)
	shader_expect_edit(t, edited1, edited2,
		"clampmap textures/new_clamp.tga",
		"animMap 2.5 textures/f1.tga textures/f2.tga",
		"set_map replaces with animMap")
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "animMap item exists after set_map") {
		testing.expect(t, item.map_data.kind == .AnimMap, "set_map animMap kind")
		shader_expect_f32(t, item.map_data.freq, 2.5, 1e-4, "set_map animMap freq")
		testing.expect(t, len(item.map_data.path) == 0, "set_map animMap path empty")
		shader_expect_frames(t, item.map_data.frames[:], []string{"textures/f1.tga", "textures/f2.tga"}, "set_map animMap frames")
	}
	reparsed_map := texsuite.shader_file_parse(edited2)
	defer texsuite.shader_file_destroy(&reparsed_map)
	shader_expect_text(t, &reparsed_map, edited2, "animMap set_map output reparses")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed_map, 0)
	if testing.expect(t, reparsed_block != nil, "reparsed animMap block exists") {
		reparsed_stage := texsuite.shader_block_stage_at(reparsed_block, 0)
		if testing.expect(t, reparsed_stage != nil, "reparsed animMap stage exists") {
			reparsed_item := texsuite.shader_stage_find_item(reparsed_stage, .Map)
			if testing.expect(t, reparsed_item != nil, "reparsed animMap item exists") {
				testing.expect(t, reparsed_item.map_data.kind == .AnimMap, "reparsed animMap kind")
				shader_expect_f32(t, reparsed_item.map_data.freq, 2.5, 1e-4, "reparsed animMap freq")
				shader_expect_frames(t, reparsed_item.map_data.frames[:], []string{"textures/f1.tga", "textures/f2.tga"}, "reparsed animMap frames")
			}
		}
	}

	texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .Lightmap})
	edited3 := texsuite.shader_file_to_string(&map_file)
	defer delete(edited3)
	shader_expect_edit(t, edited2, edited3,
		"animMap 2.5 textures/f1.tga textures/f2.tga",
		"map $lightmap",
		"set_map replaces with lightmap")
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "lightmap item exists after set_map") {
		testing.expect(t, item.map_data.kind == .Lightmap && len(item.map_data.path) == 0, "set_map lightmap values")
	}
	testing.expect(t, texsuite.shader_stage_get_map_kind(stage) == .Lightmap, "set_map lightmap kind")

	texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .Whiteimage})
	edited4 := texsuite.shader_file_to_string(&map_file)
	defer delete(edited4)
	shader_expect_edit(t, edited3, edited4, "map $lightmap", "map $whiteimage", "set_map replaces with whiteimage")
	item = texsuite.shader_stage_find_item(stage, .Map)
	if testing.expect(t, item != nil, "whiteimage item exists after set_map") {
		testing.expect(t, item.map_data.kind == .Whiteimage && len(item.map_data.path) == 0, "set_map whiteimage values")
	}

	texsuite.shader_stage_set_map(stage, texsuite.Shader_Map{kind = .None})
	edited5 := texsuite.shader_file_to_string(&map_file)
	defer delete(edited5)
	shader_expect_edit(t, edited4, edited5, "map $whiteimage", "", "set_map None removes map statement")
	testing.expect(t, texsuite.shader_stage_find_item(stage, .Map) == nil, "set_map None leaves no map item")
	testing.expect(t, texsuite.shader_stage_get_map_kind(stage) == .None, "set_map None leaves kind None")
	shader_expect_text(t, &map_file, "tex {\n    {\n        \n        blendFunc blend\n    }\n}\n", "map removal leaves surrounding raw")

	insert_file := texsuite.shader_file_parse("tex {\n    {\n        blendFunc filter\n    }\n}\n")
	defer texsuite.shader_file_destroy(&insert_file)
	insert_block := texsuite.shader_file_shader_at(&insert_file, 0)
	if testing.expect(t, insert_block != nil, "map insert block exists") {
		insert_stage := texsuite.shader_block_stage_at(insert_block, 0)
		if testing.expect(t, insert_stage != nil, "map insert stage exists") {
			testing.expect(t, texsuite.shader_stage_get_map_kind(insert_stage) == .None, "map insert starts with no map")
			texsuite.shader_stage_set_map(insert_stage, texsuite.Shader_Map{kind = .Map, path = "textures/added.tga"})
			shader_expect_text(t, &insert_file,
				"tex {\n    {\n        blendFunc filter\n        map textures/added.tga\n    }\n}\n",
				"set_map inserts missing map before trailing raw")
		}
	}
}

@(test)
shader_stage_blends_parse_and_set :: proc(t: ^testing.T) {
	blends_text := `textures/blends {
    {
        blendFunc add
    }
    {
        blendFunc filter
    }
    {
        blendFunc blend
    }
    {
        blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
    }
    {
        blendFunc GL_DST_COLOR GL_ZERO
    }
}
`
	file := texsuite.shader_file_parse(blends_text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, blends_text, "blend forms fixture roundtrips")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "blend forms block exists") do return
	testing.expect(t, texsuite.shader_block_stage_count(block) == 5, "blend forms fixture has five stages")
	stage0 := texsuite.shader_block_stage_at(block, 0)
	if testing.expect(t, stage0 != nil, "blend add stage exists") {
		blend := texsuite.shader_stage_get_blend(stage0)
		testing.expect(t, blend.kind == .Add && len(blend.src) == 0 && len(blend.dst) == 0, "blendFunc add values")
	}
	stage1 := texsuite.shader_block_stage_at(block, 1)
	if testing.expect(t, stage1 != nil, "blend filter stage exists") {
		testing.expect(t, texsuite.shader_stage_get_blend(stage1).kind == .Filter, "blendFunc filter values")
	}
	stage2 := texsuite.shader_block_stage_at(block, 2)
	if testing.expect(t, stage2 != nil, "blend blend stage exists") {
		testing.expect(t, texsuite.shader_stage_get_blend(stage2).kind == .Blend, "blendFunc blend values")
	}
	stage3 := texsuite.shader_block_stage_at(block, 3)
	if testing.expect(t, stage3 != nil, "blend GL pair stage exists") {
		blend := texsuite.shader_stage_get_blend(stage3)
		testing.expect(t, blend.kind == .GlPair && blend.src == "GL_SRC_ALPHA" && blend.dst == "GL_ONE_MINUS_SRC_ALPHA", "GL pair blend values")
	}
	stage4 := texsuite.shader_block_stage_at(block, 4)
	if testing.expect(t, stage4 != nil, "second blend GL pair stage exists") {
		blend := texsuite.shader_stage_get_blend(stage4)
		testing.expect(t, blend.kind == .GlPair && blend.src == "GL_DST_COLOR" && blend.dst == "GL_ZERO", "second GL pair blend values")
	}

	blend_text := "tex {\n    {\n        blendFunc add // keep\n    }\n}\n"
	blend_file := texsuite.shader_file_parse(blend_text)
	defer texsuite.shader_file_destroy(&blend_file)
	blend_block := texsuite.shader_file_shader_at(&blend_file, 0)
	if !testing.expect(t, blend_block != nil, "blend set block exists") do return
	blend_stage := texsuite.shader_block_stage_at(blend_block, 0)
	if !testing.expect(t, blend_stage != nil, "blend set stage exists") do return
	testing.expect(t, texsuite.shader_stage_get_blend(blend_stage).kind == .Add, "blend set starts as add")

	texsuite.shader_stage_set_blend(blend_stage, texsuite.Shader_Blend{kind = .Filter})
	edited1 := texsuite.shader_file_to_string(&blend_file)
	defer delete(edited1)
	shader_expect_edit(t, blend_text, edited1, "blendFunc add", "blendFunc filter", "set_blend filter preserves comment")
	testing.expect(t, texsuite.shader_stage_get_blend(blend_stage).kind == .Filter, "set_blend updates to filter")

	texsuite.shader_stage_set_blend(blend_stage, texsuite.Shader_Blend{kind = .GlPair, src = "GL_ONE", dst = "GL_ZERO"})
	edited2 := texsuite.shader_file_to_string(&blend_file)
	defer delete(edited2)
	shader_expect_edit(t, edited1, edited2, "blendFunc filter", "blendFunc GL_ONE GL_ZERO", "set_blend GL pair writes both tokens")
	gl_blend := texsuite.shader_stage_get_blend(blend_stage)
	testing.expect(t, gl_blend.kind == .GlPair && gl_blend.src == "GL_ONE" && gl_blend.dst == "GL_ZERO", "set_blend GL pair values")
	reparsed := texsuite.shader_file_parse(edited2)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, edited2, "GL blend output reparses")

	texsuite.shader_stage_set_blend(blend_stage, texsuite.Shader_Blend{kind = .None})
	edited3 := texsuite.shader_file_to_string(&blend_file)
	defer delete(edited3)
	shader_expect_edit(t, edited2, edited3, "blendFunc GL_ONE GL_ZERO", "", "set_blend None removes blend line")
	testing.expect(t, texsuite.shader_stage_get_blend(blend_stage).kind == .None, "set_blend None clears blend")
	testing.expect(t, texsuite.shader_stage_find_item(blend_stage, .Blend) == nil, "set_blend None removes item")
	testing.expect(t, shader_contains(edited3, "// keep"), "blend comment survives removal")

	insert_file := texsuite.shader_file_parse("tex {\n    {\n        map textures/a\n    }\n}\n")
	defer texsuite.shader_file_destroy(&insert_file)
	insert_block := texsuite.shader_file_shader_at(&insert_file, 0)
	if testing.expect(t, insert_block != nil, "blend insert block exists") {
		insert_stage := texsuite.shader_block_stage_at(insert_block, 0)
		if testing.expect(t, insert_stage != nil, "blend insert stage exists") {
			testing.expect(t, texsuite.shader_stage_get_blend(insert_stage).kind == .None, "stage without blend reports kind None")
			texsuite.shader_stage_set_blend(insert_stage, texsuite.Shader_Blend{kind = .Add})
			shader_expect_text(t, &insert_file,
				"tex {\n    {\n        map textures/a\n        blendFunc add\n    }\n}\n",
				"set_blend inserts missing blend")
		}
	}
}

@(test)
shader_stage_rgbgen_parse_and_set :: proc(t: ^testing.T) {
	rgb_text := `textures/rgb {
    {
        rgbGen identity
    }
    {
        rgbGen vertex
    }
    {
        rgbGen exactVertex
    }
    {
        rgbGen const ( 0.25 0.5 0.75 )
    }
    {
        rgbGen wave sin 0.5 0.25 0.125 2.0
    }
    {
        rgbGen wave triangle -0.5 0.25 0 4
    }
    {
        rgbGen wave square 0 1 0 1
    }
    {
        rgbGen wave sawtooth 0 1 0 1
    }
    {
        rgbGen wave inversesawtooth 0 1 0 1
    }
    {
        rgbGen wave noise 0 1 0 1
    }
    {
        rgbGen lightingDiffuse
    }
    {
        rgbGen entity
    }
}
`
	file := texsuite.shader_file_parse(rgb_text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, rgb_text, "rgbGen forms fixture roundtrips")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "rgbGen forms block exists") do return
	testing.expect(t, texsuite.shader_block_stage_count(block) == 12, "rgbGen fixture has twelve stages")
	expected_kinds := [12]texsuite.Shader_RgbGen_Kind{
		.Identity, .Vertex, .ExactVertex, .Const, .Wave, .Wave,
		.Wave, .Wave, .Wave, .Wave, .LightingDiffuse, .Entity,
	}
	for i in 0 ..< 12 {
		stage := texsuite.shader_block_stage_at(block, i)
		if !testing.expectf(t, stage != nil, "rgbGen stage %d exists", i) do continue
		rgb := texsuite.shader_stage_get_rgb_gen(stage)
		testing.expectf(t, rgb.kind == expected_kinds[i], "rgbGen stage %d kind %v want %v", i, rgb.kind, expected_kinds[i])
	}
	const_stage := texsuite.shader_block_stage_at(block, 3)
	if testing.expect(t, const_stage != nil, "rgbGen const stage exists") {
		rgb := texsuite.shader_stage_get_rgb_gen(const_stage)
		shader_expect_f32(t, rgb.color[0], 0.25, 1e-4, "rgbGen const r")
		shader_expect_f32(t, rgb.color[1], 0.5, 1e-4, "rgbGen const g")
		shader_expect_f32(t, rgb.color[2], 0.75, 1e-4, "rgbGen const b")
	}
	wave_stage := texsuite.shader_block_stage_at(block, 4)
	if testing.expect(t, wave_stage != nil, "rgbGen sin wave stage exists") {
		rgb := texsuite.shader_stage_get_rgb_gen(wave_stage)
		testing.expect(t, rgb.func == .Sin, "rgbGen sin function")
		shader_expect_f32(t, rgb.base, 0.5, 1e-4, "rgbGen sin base")
		shader_expect_f32(t, rgb.amp, 0.25, 1e-4, "rgbGen sin amp")
		shader_expect_f32(t, rgb.phase, 0.125, 1e-4, "rgbGen sin phase")
		shader_expect_f32(t, rgb.freq, 2, 1e-4, "rgbGen sin freq")
	}
	wave_funcs := [4]texsuite.Shader_Wave_Func{.Triangle, .Square, .Sawtooth, .InverseSawtooth}
	for i in 0 ..< 4 {
		ws := texsuite.shader_block_stage_at(block, 5 + i)
		if !testing.expectf(t, ws != nil, "rgbGen wave func stage %d exists", i) do continue
		rgb := texsuite.shader_stage_get_rgb_gen(ws)
		testing.expectf(t, rgb.func == wave_funcs[i], "rgbGen wave func stage %d got %v want %v", i, rgb.func, wave_funcs[i])
	}
	noise_stage := texsuite.shader_block_stage_at(block, 9)
	if testing.expect(t, noise_stage != nil, "rgbGen noise stage exists") {
		testing.expect(t, texsuite.shader_stage_get_rgb_gen(noise_stage).func == .Noise, "rgbGen noise function")
	}

	set_text := "tex {\n    {\n        rgbGen vertex // keep\n    }\n}\n"
	set_file := texsuite.shader_file_parse(set_text)
	defer texsuite.shader_file_destroy(&set_file)
	set_block := texsuite.shader_file_shader_at(&set_file, 0)
	if !testing.expect(t, set_block != nil, "rgbGen set block exists") do return
	set_stage := texsuite.shader_block_stage_at(set_block, 0)
	if !testing.expect(t, set_stage != nil, "rgbGen set stage exists") do return
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(set_stage).kind == .Vertex, "rgbGen set starts as vertex")

	texsuite.shader_stage_set_rgb_gen(set_stage, texsuite.Shader_RgbGen{kind = .Const, color = [3]f32{0.1, 0.2, 0.3}})
	edited1 := texsuite.shader_file_to_string(&set_file)
	defer delete(edited1)
	shader_expect_edit(t, set_text, edited1, "rgbGen vertex", "rgbGen const ( 0.1 0.2 0.3 )", "set_rgb_gen const preserves comment")
	rgb := texsuite.shader_stage_get_rgb_gen(set_stage)
	testing.expect(t, rgb.kind == .Const, "set_rgb_gen const kind")
	shader_expect_f32(t, rgb.color[0], 0.1, 1e-4, "set_rgb_gen const r")
	shader_expect_f32(t, rgb.color[1], 0.2, 1e-4, "set_rgb_gen const g")
	shader_expect_f32(t, rgb.color[2], 0.3, 1e-4, "set_rgb_gen const b")

	texsuite.shader_stage_set_rgb_gen(set_stage, texsuite.Shader_RgbGen{kind = .Wave, func = .Triangle, base = -0.5, amp = 0.25, phase = 0.125, freq = 2})
	edited2 := texsuite.shader_file_to_string(&set_file)
	defer delete(edited2)
	shader_expect_edit(t, edited1, edited2, "rgbGen const ( 0.1 0.2 0.3 )", "rgbGen wave triangle -0.5 0.25 0.125 2", "set_rgb_gen wave preserves comment")
	rgb = texsuite.shader_stage_get_rgb_gen(set_stage)
	testing.expect(t, rgb.kind == .Wave && rgb.func == .Triangle, "set_rgb_gen wave kind and func")
	shader_expect_f32(t, rgb.base, -0.5, 1e-4, "set_rgb_gen wave base")
	shader_expect_f32(t, rgb.amp, 0.25, 1e-4, "set_rgb_gen wave amp")
	shader_expect_f32(t, rgb.phase, 0.125, 1e-4, "set_rgb_gen wave phase")
	shader_expect_f32(t, rgb.freq, 2, 1e-4, "set_rgb_gen wave freq")
	reparsed := texsuite.shader_file_parse(edited2)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, edited2, "set_rgb_gen wave output reparses")

	texsuite.shader_stage_set_rgb_gen(set_stage, texsuite.Shader_RgbGen{kind = .None})
	edited3 := texsuite.shader_file_to_string(&set_file)
	defer delete(edited3)
	shader_expect_edit(t, edited2, edited3, "rgbGen wave triangle -0.5 0.25 0.125 2", "", "set_rgb_gen None removes line")
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(set_stage).kind == .None, "set_rgb_gen None clears kind")
	testing.expect(t, shader_contains(edited3, "// keep"), "rgbGen comment survives removal")

	insert_file := texsuite.shader_file_parse("tex {\n    {\n        map textures/a\n    }\n}\n")
	defer texsuite.shader_file_destroy(&insert_file)
	insert_block := texsuite.shader_file_shader_at(&insert_file, 0)
	if testing.expect(t, insert_block != nil, "rgbGen insert block exists") {
		insert_stage := texsuite.shader_block_stage_at(insert_block, 0)
		if testing.expect(t, insert_stage != nil, "rgbGen insert stage exists") {
			texsuite.shader_stage_set_rgb_gen(insert_stage, texsuite.Shader_RgbGen{kind = .Identity})
			shader_expect_text(t, &insert_file,
				"tex {\n    {\n        map textures/a\n        rgbGen identity\n    }\n}\n",
				"set_rgb_gen inserts missing directive")
		}
	}
}

@(test)
shader_stage_alphagen_alphafunc_tcgen_parse_and_set :: proc(t: ^testing.T) {
	alpha_text := `textures/alpha {
    {
        alphaGen identity
    }
    {
        alphaGen vertex
    }
    {
        alphaGen const 0.5
    }
    {
        alphaGen wave sin 0.25 0.5 0.125 1.5
    }
    {
        alphaGen portal
    }
    {
        alphaGen oneMinusVertex
    }
}
`
	alpha_file := texsuite.shader_file_parse(alpha_text)
	defer texsuite.shader_file_destroy(&alpha_file)
	shader_expect_text(t, &alpha_file, alpha_text, "alphaGen forms fixture roundtrips")
	alpha_block := texsuite.shader_file_shader_at(&alpha_file, 0)
	if testing.expect(t, alpha_block != nil, "alphaGen forms block exists") {
		testing.expect(t, texsuite.shader_block_stage_count(alpha_block) == 6, "alphaGen fixture has six stages")
		expected_kinds := [6]texsuite.Shader_AlphaGen_Kind{.Identity, .Vertex, .Const, .Wave, .Portal, .OneMinusVertex}
		for i in 0 ..< 6 {
			stage := texsuite.shader_block_stage_at(alpha_block, i)
			if !testing.expectf(t, stage != nil, "alphaGen stage %d exists", i) do continue
			alpha := texsuite.shader_stage_get_alpha_gen(stage)
			testing.expectf(t, alpha.kind == expected_kinds[i], "alphaGen stage %d kind %v want %v", i, alpha.kind, expected_kinds[i])
		}
		alpha_const := texsuite.shader_block_stage_at(alpha_block, 2)
		if testing.expect(t, alpha_const != nil, "alphaGen const stage exists") {
			shader_expect_f32(t, texsuite.shader_stage_get_alpha_gen(alpha_const).alpha, 0.5, 1e-4, "alphaGen const value")
		}
		alpha_wave := texsuite.shader_block_stage_at(alpha_block, 3)
		if testing.expect(t, alpha_wave != nil, "alphaGen wave stage exists") {
			alpha := texsuite.shader_stage_get_alpha_gen(alpha_wave)
			testing.expect(t, alpha.func == .Sin, "alphaGen sin function")
			shader_expect_f32(t, alpha.base, 0.25, 1e-4, "alphaGen sin base")
			shader_expect_f32(t, alpha.amp, 0.5, 1e-4, "alphaGen sin amp")
			shader_expect_f32(t, alpha.phase, 0.125, 1e-4, "alphaGen sin phase")
			shader_expect_f32(t, alpha.freq, 1.5, 1e-4, "alphaGen sin freq")
		}
	}

	alpha_set_text := "tex {\n    {\n        alphaGen vertex // keep\n    }\n}\n"
	alpha_set_file := texsuite.shader_file_parse(alpha_set_text)
	defer texsuite.shader_file_destroy(&alpha_set_file)
	alpha_set_block := texsuite.shader_file_shader_at(&alpha_set_file, 0)
	if testing.expect(t, alpha_set_block != nil, "alphaGen set block exists") {
		alpha_stage := texsuite.shader_block_stage_at(alpha_set_block, 0)
		if testing.expect(t, alpha_stage != nil, "alphaGen set stage exists") {
			texsuite.shader_stage_set_alpha_gen(alpha_stage, texsuite.Shader_AlphaGen{kind = .Const, alpha = 0.8})
			edited1 := texsuite.shader_file_to_string(&alpha_set_file)
			defer delete(edited1)
			shader_expect_edit(t, alpha_set_text, edited1, "alphaGen vertex", "alphaGen const 0.8", "set_alpha_gen const preserves comment")
			shader_expect_f32(t, texsuite.shader_stage_get_alpha_gen(alpha_stage).alpha, 0.8, 1e-4, "set_alpha_gen const value")

			texsuite.shader_stage_set_alpha_gen(alpha_stage, texsuite.Shader_AlphaGen{kind = .Wave, func = .Sawtooth, base = 0.125, amp = 0.5, phase = 0.25, freq = 1.5})
			edited2 := texsuite.shader_file_to_string(&alpha_set_file)
			defer delete(edited2)
			shader_expect_edit(t, edited1, edited2, "alphaGen const 0.8", "alphaGen wave sawtooth 0.125 0.5 0.25 1.5", "set_alpha_gen wave preserves comment")
			alpha := texsuite.shader_stage_get_alpha_gen(alpha_stage)
			testing.expect(t, alpha.kind == .Wave && alpha.func == .Sawtooth, "set_alpha_gen wave kind and func")
			shader_expect_f32(t, alpha.base, 0.125, 1e-4, "set_alpha_gen wave base")
			shader_expect_f32(t, alpha.amp, 0.5, 1e-4, "set_alpha_gen wave amp")
			shader_expect_f32(t, alpha.phase, 0.25, 1e-4, "set_alpha_gen wave phase")
			shader_expect_f32(t, alpha.freq, 1.5, 1e-4, "set_alpha_gen wave freq")
			reparsed := texsuite.shader_file_parse(edited2)
			defer texsuite.shader_file_destroy(&reparsed)
			shader_expect_text(t, &reparsed, edited2, "set_alpha_gen wave output reparses")

			texsuite.shader_stage_set_alpha_gen(alpha_stage, texsuite.Shader_AlphaGen{kind = .None})
			edited3 := texsuite.shader_file_to_string(&alpha_set_file)
			defer delete(edited3)
			shader_expect_edit(t, edited2, edited3, "alphaGen wave sawtooth 0.125 0.5 0.25 1.5", "", "set_alpha_gen None removes line")
			testing.expect(t, texsuite.shader_stage_get_alpha_gen(alpha_stage).kind == .None, "set_alpha_gen None clears kind")
			testing.expect(t, shader_contains(edited3, "// keep"), "alphaGen comment survives removal")
		}
	}

	alpha_insert_file := texsuite.shader_file_parse("tex {\n    {\n        map textures/a\n    }\n}\n")
	defer texsuite.shader_file_destroy(&alpha_insert_file)
	alpha_insert_block := texsuite.shader_file_shader_at(&alpha_insert_file, 0)
	if testing.expect(t, alpha_insert_block != nil, "alphaGen insert block exists") {
		alpha_insert_stage := texsuite.shader_block_stage_at(alpha_insert_block, 0)
		if testing.expect(t, alpha_insert_stage != nil, "alphaGen insert stage exists") {
			texsuite.shader_stage_set_alpha_gen(alpha_insert_stage, texsuite.Shader_AlphaGen{kind = .Identity})
			shader_expect_text(t, &alpha_insert_file,
				"tex {\n    {\n        map textures/a\n        alphaGen identity\n    }\n}\n",
				"set_alpha_gen inserts missing directive")
		}
	}

	alpha_func_text := `textures/alphafunc {
    {
        alphaFunc GE128
    }
    {
        alphaFunc GT0
    }
    {
        alphaFunc LT128
    }
    {
        map textures/no_alpha_func
    }
}
`
	af_file := texsuite.shader_file_parse(alpha_func_text)
	defer texsuite.shader_file_destroy(&af_file)
	shader_expect_text(t, &af_file, alpha_func_text, "alphaFunc fixture roundtrips")
	af_block := texsuite.shader_file_shader_at(&af_file, 0)
	if testing.expect(t, af_block != nil, "alphaFunc fixture block exists") {
		testing.expect(t, texsuite.shader_block_stage_count(af_block) == 4, "alphaFunc fixture has four stages")
		predicates := [3]string{"GE128", "GT0", "LT128"}
		for i in 0 ..< 3 {
			stage := texsuite.shader_block_stage_at(af_block, i)
			if !testing.expectf(t, stage != nil, "alphaFunc stage %d exists", i) do continue
			af := texsuite.shader_stage_get_alpha_func(stage)
			testing.expectf(t, af.has && af.func == predicates[i], "alphaFunc stage %d got %s want %s", i, af.func, predicates[i])
		}
		missing_stage := texsuite.shader_block_stage_at(af_block, 3)
		if testing.expect(t, missing_stage != nil, "alphaFunc missing stage exists") {
			af := texsuite.shader_stage_get_alpha_func(missing_stage)
			testing.expect(t, !af.has && len(af.func) == 0, "missing alphaFunc reports has=false")
		}
	}

	af_set_text := "tex {\n    {\n        alphaFunc GE128 // keep\n    }\n}\n"
	af_set_file := texsuite.shader_file_parse(af_set_text)
	defer texsuite.shader_file_destroy(&af_set_file)
	af_set_block := texsuite.shader_file_shader_at(&af_set_file, 0)
	if testing.expect(t, af_set_block != nil, "alphaFunc set block exists") {
		af_stage := texsuite.shader_block_stage_at(af_set_block, 0)
		if testing.expect(t, af_stage != nil, "alphaFunc set stage exists") {
			testing.expect(t, texsuite.shader_stage_get_alpha_func(af_stage).has, "alphaFunc set starts present")
			texsuite.shader_stage_set_alpha_func(af_stage, texsuite.Shader_AlphaFunc{has = true, func = "GT0"})
			edited1 := texsuite.shader_file_to_string(&af_set_file)
			defer delete(edited1)
			shader_expect_edit(t, af_set_text, edited1, "alphaFunc GE128", "alphaFunc GT0", "set_alpha_func changes preset preserving comment")
			af := texsuite.shader_stage_get_alpha_func(af_stage)
			testing.expect(t, af.has && af.func == "GT0", "set_alpha_func updates preset")

			texsuite.shader_stage_set_alpha_func(af_stage, texsuite.Shader_AlphaFunc{has = false})
			edited2 := texsuite.shader_file_to_string(&af_set_file)
			defer delete(edited2)
			shader_expect_edit(t, edited1, edited2, "alphaFunc GT0", "", "set_alpha_func has=false removes line")
			testing.expect(t, !texsuite.shader_stage_get_alpha_func(af_stage).has, "set_alpha_func has=false clears state")
			testing.expect(t, texsuite.shader_stage_find_item(af_stage, .AlphaFunc) == nil, "set_alpha_func has=false removes item")
			testing.expect(t, shader_contains(edited2, "// keep"), "alphaFunc comment survives removal")
		}
	}

	af_insert_file := texsuite.shader_file_parse("tex {\n    {\n        map textures/a\n    }\n}\n")
	defer texsuite.shader_file_destroy(&af_insert_file)
	af_insert_block := texsuite.shader_file_shader_at(&af_insert_file, 0)
	if testing.expect(t, af_insert_block != nil, "alphaFunc insert block exists") {
		af_insert_stage := texsuite.shader_block_stage_at(af_insert_block, 0)
		if testing.expect(t, af_insert_stage != nil, "alphaFunc insert stage exists") {
			texsuite.shader_stage_set_alpha_func(af_insert_stage, texsuite.Shader_AlphaFunc{has = true, func = "GE128"})
			shader_expect_text(t, &af_insert_file,
				"tex {\n    {\n        map textures/a\n        alphaFunc GE128\n    }\n}\n",
				"set_alpha_func inserts missing directive")
		}
	}

	tcgen_text := `textures/tcgen {
    {
        tcGen base
    }
    {
        tcGen environment
    }
    {
        map textures/none
    }
}
`
	tcgen_file := texsuite.shader_file_parse(tcgen_text)
	defer texsuite.shader_file_destroy(&tcgen_file)
	shader_expect_text(t, &tcgen_file, tcgen_text, "tcGen fixture roundtrips")
	tcgen_block := texsuite.shader_file_shader_at(&tcgen_file, 0)
	if testing.expect(t, tcgen_block != nil, "tcGen fixture block exists") {
		testing.expect(t, texsuite.shader_block_stage_count(tcgen_block) == 3, "tcGen fixture has three stages")
		stage0 := texsuite.shader_block_stage_at(tcgen_block, 0)
		if testing.expect(t, stage0 != nil, "tcGen base stage exists") {
			testing.expect(t, texsuite.shader_stage_get_tc_gen(stage0) == .Base, "tcGen base parses")
		}
		stage1 := texsuite.shader_block_stage_at(tcgen_block, 1)
		if testing.expect(t, stage1 != nil, "tcGen environment stage exists") {
			testing.expect(t, texsuite.shader_stage_get_tc_gen(stage1) == .Environment, "tcGen environment parses")
		}
		stage2 := texsuite.shader_block_stage_at(tcgen_block, 2)
		if testing.expect(t, stage2 != nil, "tcGen missing stage exists") {
			testing.expect(t, texsuite.shader_stage_get_tc_gen(stage2) == .None, "missing tcGen reports None")
		}
	}

	tcgen_set_text := "tex {\n    {\n        tcGen base // keep\n    }\n}\n"
	tcgen_set_file := texsuite.shader_file_parse(tcgen_set_text)
	defer texsuite.shader_file_destroy(&tcgen_set_file)
	tcgen_set_block := texsuite.shader_file_shader_at(&tcgen_set_file, 0)
	if testing.expect(t, tcgen_set_block != nil, "tcGen set block exists") {
		tcgen_stage := texsuite.shader_block_stage_at(tcgen_set_block, 0)
		if testing.expect(t, tcgen_stage != nil, "tcGen set stage exists") {
			testing.expect(t, texsuite.shader_stage_get_tc_gen(tcgen_stage) == .Base, "tcGen set starts base")
			texsuite.shader_stage_set_tc_gen(tcgen_stage, .Environment)
			edited1 := texsuite.shader_file_to_string(&tcgen_set_file)
			defer delete(edited1)
			shader_expect_edit(t, tcgen_set_text, edited1, "tcGen base", "tcGen environment", "set_tc_gen environment preserves comment")
			testing.expect(t, texsuite.shader_stage_get_tc_gen(tcgen_stage) == .Environment, "set_tc_gen updates to environment")

			texsuite.shader_stage_set_tc_gen(tcgen_stage, .None)
			edited2 := texsuite.shader_file_to_string(&tcgen_set_file)
			defer delete(edited2)
			shader_expect_edit(t, edited1, edited2, "tcGen environment", "", "set_tc_gen None removes line")
			testing.expect(t, texsuite.shader_stage_get_tc_gen(tcgen_stage) == .None, "set_tc_gen None clears kind")
			testing.expect(t, texsuite.shader_stage_find_item(tcgen_stage, .TcGen) == nil, "set_tc_gen None removes item")
			testing.expect(t, shader_contains(edited2, "// keep"), "tcGen comment survives removal")
		}
	}

	tcgen_insert_file := texsuite.shader_file_parse("tex {\n    {\n        map textures/a\n    }\n}\n")
	defer texsuite.shader_file_destroy(&tcgen_insert_file)
	tcgen_insert_block := texsuite.shader_file_shader_at(&tcgen_insert_file, 0)
	if testing.expect(t, tcgen_insert_block != nil, "tcGen insert block exists") {
		tcgen_insert_stage := texsuite.shader_block_stage_at(tcgen_insert_block, 0)
		if testing.expect(t, tcgen_insert_stage != nil, "tcGen insert stage exists") {
			texsuite.shader_stage_set_tc_gen(tcgen_insert_stage, .Base)
			shader_expect_text(t, &tcgen_insert_file,
				"tex {\n    {\n        map textures/a\n        tcGen base\n    }\n}\n",
				"set_tc_gen inserts missing directive")
		}
	}
}

@(test)
shader_stage_tcmods_parse_add_set_remove :: proc(t: ^testing.T) {
	text := `textures/tcmods {
    {
        tcMod scroll 0.25 -0.5
        tcMod scale 2 3
        tcMod rotate 45
        tcMod stretch triangle 1 0.1 0 0.5
        tcMod turb 0.125 0.25 0.375 0.5
        tcMod scroll -1 2.5
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, text, "tcMod fixture roundtrips")
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "tcMod block exists") do return
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "tcMod stage exists") do return
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 6, "tcMod fixture has six modifiers")

	mod0 := texsuite.shader_stage_tcmod_at(stage, 0)
	testing.expect(t, mod0.kind == .Scroll, "tcMod 0 scroll kind")
	shader_expect_f32(t, mod0.s, 0.25, 1e-4, "tcMod 0 scroll s")
	shader_expect_f32(t, mod0.t, -0.5, 1e-4, "tcMod 0 scroll t")
	mod1 := texsuite.shader_stage_tcmod_at(stage, 1)
	testing.expect(t, mod1.kind == .Scale, "tcMod 1 scale kind")
	shader_expect_f32(t, mod1.s, 2, 1e-4, "tcMod 1 scale s")
	shader_expect_f32(t, mod1.t, 3, 1e-4, "tcMod 1 scale t")
	mod2 := texsuite.shader_stage_tcmod_at(stage, 2)
	testing.expect(t, mod2.kind == .Rotate, "tcMod 2 rotate kind")
	shader_expect_f32(t, mod2.angle, 45, 1e-4, "tcMod 2 rotate angle")
	mod3 := texsuite.shader_stage_tcmod_at(stage, 3)
	testing.expect(t, mod3.kind == .Stretch && mod3.func == .Triangle, "tcMod 3 stretch kind/func")
	shader_expect_f32(t, mod3.base, 1, 1e-4, "tcMod 3 stretch base")
	shader_expect_f32(t, mod3.amp, 0.1, 1e-4, "tcMod 3 stretch amp")
	shader_expect_f32(t, mod3.phase, 0, 1e-4, "tcMod 3 stretch phase")
	shader_expect_f32(t, mod3.freq, 0.5, 1e-4, "tcMod 3 stretch freq")
	mod4 := texsuite.shader_stage_tcmod_at(stage, 4)
	testing.expect(t, mod4.kind == .Turb && mod4.func == .Sin, "tcMod 4 turb kind/func")
	shader_expect_f32(t, mod4.base, 0.125, 1e-4, "tcMod 4 turb base")
	shader_expect_f32(t, mod4.amp, 0.25, 1e-4, "tcMod 4 turb amp")
	shader_expect_f32(t, mod4.phase, 0.375, 1e-4, "tcMod 4 turb phase")
	shader_expect_f32(t, mod4.freq, 0.5, 1e-4, "tcMod 4 turb freq")
	mod5 := texsuite.shader_stage_tcmod_at(stage, 5)
	testing.expect(t, mod5.kind == .Scroll, "tcMod 5 scroll kind")
	shader_expect_f32(t, mod5.s, -1, 1e-4, "tcMod 5 scroll s")
	shader_expect_f32(t, mod5.t, 2.5, 1e-4, "tcMod 5 scroll t")

	texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Rotate, angle = 90})
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 7, "add_tcmod increases count")
	added := texsuite.shader_stage_tcmod_at(stage, 6)
	testing.expect(t, added.kind == .Rotate, "added tcMod kind")
	shader_expect_f32(t, added.angle, 90, 1e-4, "added tcMod angle")
	edited1 := texsuite.shader_file_to_string(&file)
	defer delete(edited1)
	shader_expect_edit(t, text, edited1,
		"tcMod scroll -1 2.5\n    }",
		"tcMod scroll -1 2.5\n        tcMod rotate 90\n    }",
		"add_tcmod appends before trailing raw")

	texsuite.shader_stage_set_tcmod(stage, 2, texsuite.Shader_TcMod{kind = .Scale, s = 4, t = 5})
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 7, "set_tcmod keeps count")
	set_mod := texsuite.shader_stage_tcmod_at(stage, 2)
	testing.expect(t, set_mod.kind == .Scale, "set_tcmod kind")
	shader_expect_f32(t, set_mod.s, 4, 1e-4, "set_tcmod s")
	shader_expect_f32(t, set_mod.t, 5, 1e-4, "set_tcmod t")
	edited2 := texsuite.shader_file_to_string(&file)
	defer delete(edited2)
	shader_expect_edit(t, edited1, edited2, "tcMod rotate 45", "tcMod scale 4 5", "set_tcmod replaces only expected line")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 0).s, 0.25, 1e-4, "set_tcmod leaves other entries")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 5).t, 2.5, 1e-4, "set_tcmod leaves later entries")

	testing.expect(t, texsuite.shader_stage_remove_tcmod(stage, 0), "remove first tcMod succeeds")
	testing.expect(t, texsuite.shader_stage_tcmod_count(stage) == 6, "remove_tcmod decreases count")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 0).kind == .Scale, "tcMod after remove shifts to scale")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 0).s, 2, 1e-4, "tcMod after remove scale s")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 0).t, 3, 1e-4, "tcMod after remove scale t")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 1).kind == .Scale, "second tcMod after remove is scale")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 1).s, 4, 1e-4, "second tcMod after remove scale s")
	shader_expect_f32(t, texsuite.shader_stage_tcmod_at(stage, 1).t, 5, 1e-4, "second tcMod after remove scale t")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 2).kind == .Stretch, "third tcMod after remove is stretch")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 3).kind == .Turb, "fourth tcMod after remove is turb")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 4).kind == .Scroll, "fifth tcMod after remove is scroll")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 5).kind == .Rotate, "sixth tcMod after remove is added rotate")
	edited3 := texsuite.shader_file_to_string(&file)
	defer delete(edited3)
	shader_expect_edit(t, edited2, edited3, "tcMod scroll 0.25 -0.5", "", "remove_tcmod deletes only expected statement")

	testing.expect(t, !texsuite.shader_stage_remove_tcmod(stage, -1), "negative tcMod remove refused")
	testing.expect(t, !texsuite.shader_stage_remove_tcmod(stage, 6), "past-end tcMod remove refused")
	testing.expect(t, !texsuite.shader_stage_remove_tcmod(nil, 0), "nil tcMod remove refused")
	testing.expect(t, texsuite.shader_stage_tcmod_at(stage, 99) == texsuite.Shader_TcMod{}, "past-end tcMod at returns zero value")
	testing.expect(t, texsuite.shader_stage_tcmod_at(nil, 0) == texsuite.Shader_TcMod{}, "nil tcMod at returns zero value")

	before := texsuite.shader_file_to_string(&file)
	defer delete(before)
	texsuite.shader_stage_set_tcmod(stage, 99, texsuite.Shader_TcMod{kind = .Rotate, angle = 1})
	after := texsuite.shader_file_to_string(&file)
	defer delete(after)
	testing.expect(t, before == after, "out of range set_tcmod is ignored")
}

@(test)
shader_numeric_formatting_roundtrips_within_tolerance :: proc(t: ^testing.T) {
	text := "tex {\n    {\n        map textures/base.tga\n        blendFunc blend\n    }\n}\n"
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "numeric block exists") do return
	stage := texsuite.shader_block_stage_at(block, 0)
	if !testing.expect(t, stage != nil, "numeric stage exists") do return

	texsuite.shader_stage_set_rgb_gen(stage, texsuite.Shader_RgbGen{
		kind = .Wave,
		func = .Square,
		base = -0.1234567,
		amp = 2.34567,
		phase = 0.000123456,
		freq = 12.3456,
	})
	texsuite.shader_stage_set_alpha_gen(stage, texsuite.Shader_AlphaGen{
		kind = .Wave,
		func = .Sawtooth,
		base = 0.75,
		amp = -0.25,
		phase = 0.5,
		freq = 1.25,
	})
	texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Scroll, s = -0.3333333, t = 1.234567})
	texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Rotate, angle = 123.456})
	texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Stretch, func = .Triangle, base = 0.125, amp = 0.0625, phase = 0.03125, freq = 0.015625})

	written := texsuite.shader_file_to_string(&file)
	defer delete(written)
	reparsed := texsuite.shader_file_parse(written)
	defer texsuite.shader_file_destroy(&reparsed)
	shader_expect_text(t, &reparsed, written, "numeric formatting output reparses stably")
	reparsed_block := texsuite.shader_file_shader_at(&reparsed, 0)
	if !testing.expect(t, reparsed_block != nil, "numeric reparsed block exists") do return
	reparsed_stage := texsuite.shader_block_stage_at(reparsed_block, 0)
	if !testing.expect(t, reparsed_stage != nil, "numeric reparsed stage exists") do return

	rgb := texsuite.shader_stage_get_rgb_gen(reparsed_stage)
	testing.expect(t, rgb.kind == .Wave && rgb.func == .Square, "numeric rgbGen kind/func repair")
	shader_expect_f32(t, rgb.base, -0.1234567, 1e-4, "numeric rgbGen base")
	shader_expect_f32(t, rgb.amp, 2.34567, 1e-4, "numeric rgbGen amp")
	shader_expect_f32(t, rgb.phase, 0.000123456, 1e-4, "numeric rgbGen phase")
	shader_expect_f32(t, rgb.freq, 12.3456, 1e-4, "numeric rgbGen freq")

	alpha := texsuite.shader_stage_get_alpha_gen(reparsed_stage)
	testing.expect(t, alpha.kind == .Wave && alpha.func == .Sawtooth, "numeric alphaGen kind/func repair")
	shader_expect_f32(t, alpha.base, 0.75, 1e-4, "numeric alphaGen base")
	shader_expect_f32(t, alpha.amp, -0.25, 1e-4, "numeric alphaGen amp")
	shader_expect_f32(t, alpha.phase, 0.5, 1e-4, "numeric alphaGen phase")
	shader_expect_f32(t, alpha.freq, 1.25, 1e-4, "numeric alphaGen freq")

	testing.expect(t, texsuite.shader_stage_tcmod_count(reparsed_stage) == 3, "numeric tcMod count")
	scroll := texsuite.shader_stage_tcmod_at(reparsed_stage, 0)
	testing.expect(t, scroll.kind == .Scroll, "numeric scroll kind")
	shader_expect_f32(t, scroll.s, -0.3333333, 1e-4, "numeric scroll s")
	shader_expect_f32(t, scroll.t, 1.234567, 1e-4, "numeric scroll t")
	rotate := texsuite.shader_stage_tcmod_at(reparsed_stage, 1)
	testing.expect(t, rotate.kind == .Rotate, "numeric rotate kind")
	shader_expect_f32(t, rotate.angle, 123.456, 1e-4, "numeric rotate angle")
	stretch := texsuite.shader_stage_tcmod_at(reparsed_stage, 2)
	testing.expect(t, stretch.kind == .Stretch && stretch.func == .Triangle, "numeric stretch kind/func")
	shader_expect_f32(t, stretch.base, 0.125, 1e-4, "numeric stretch base")
	shader_expect_f32(t, stretch.amp, 0.0625, 1e-4, "numeric stretch amp")
	shader_expect_f32(t, stretch.phase, 0.03125, 1e-4, "numeric stretch phase")
	shader_expect_f32(t, stretch.freq, 0.015625, 1e-4, "numeric stretch freq")
}

@(test)
shader_api_nil_inputs_are_safe :: proc(t: ^testing.T) {
	testing.expect(t, texsuite.shader_file_shader_count(nil) == 0, "nil shader count")
	testing.expect(t, texsuite.shader_file_shader_at(nil, 0) == nil, "nil shader at")
	testing.expect(t, texsuite.shader_file_add_shader(nil) == -1, "nil add shader")
	testing.expect(t, !texsuite.shader_file_remove_shader(nil, 0), "nil remove shader")
	nil_clone := texsuite.shader_file_clone(nil)
	defer texsuite.shader_file_destroy(&nil_clone)
	testing.expect(t, len(nil_clone.items) == 0, "nil clone is empty")
	nil_text := texsuite.shader_file_to_string(nil)
	defer delete(nil_text)
	testing.expect(t, len(nil_text) == 0, "nil file writes empty text")
	testing.expect(t, texsuite.shader_file_equal(nil, nil), "nil files compare equal")
	texsuite.shader_file_destroy(nil)

	testing.expect(t, texsuite.shader_block_surfaceparm_count(nil) == 0, "nil surfaceparm count")
	testing.expect(t, texsuite.shader_block_surfaceparm_at(nil, 0) == "", "nil surfaceparm at")
	testing.expect(t, !texsuite.shader_block_add_surfaceparm(nil, "solid"), "nil add surfaceparm")
	testing.expect(t, !texsuite.shader_block_remove_surfaceparm(nil, 0), "nil remove surfaceparm")
	testing.expect(t, texsuite.shader_block_get_cull(nil) == "", "nil get cull")
	texsuite.shader_block_set_cull(nil, "back")
	testing.expect(t, texsuite.shader_block_get_editorimage(nil) == "", "nil get editorimage")
	texsuite.shader_block_set_editorimage(nil, "textures/ed")
	texsuite.shader_block_set_name(nil, "textures/nil")
	testing.expect(t, texsuite.shader_block_stage_count(nil) == 0, "nil stage count")
	testing.expect(t, texsuite.shader_block_stage_at(nil, 0) == nil, "nil stage at")
	testing.expect(t, texsuite.shader_block_add_stage(nil) == -1, "nil add stage")
	testing.expect(t, !texsuite.shader_block_remove_stage(nil, 0), "nil remove stage")
	testing.expect(t, !texsuite.shader_block_move_stage(nil, 0, 1), "nil move stage")

	testing.expect(t, texsuite.shader_stage_item_count(nil) == 0, "nil stage item count")
	testing.expect(t, texsuite.shader_stage_item_at(nil, 0) == nil, "nil stage item at")
	testing.expect(t, texsuite.shader_stage_find_item(nil, .Map) == nil, "nil stage find item")
	testing.expect(t, texsuite.shader_stage_get_blend(nil).kind == .None, "nil stage blend kind")
	testing.expect(t, texsuite.shader_stage_get_rgb_gen(nil).kind == .None, "nil stage rgbGen kind")
	testing.expect(t, texsuite.shader_stage_get_alpha_gen(nil).kind == .None, "nil stage alphaGen kind")
	nil_af := texsuite.shader_stage_get_alpha_func(nil)
	testing.expect(t, !nil_af.has && len(nil_af.func) == 0, "nil stage alphaFunc default")
	testing.expect(t, texsuite.shader_stage_get_tc_gen(nil) == .None, "nil stage tcGen kind")
	testing.expect(t, texsuite.shader_stage_get_map_kind(nil) == .None, "nil stage map kind")
	texsuite.shader_stage_set_map(nil, texsuite.Shader_Map{kind = .Map, path = "textures/nil"})
	texsuite.shader_stage_set_blend(nil, texsuite.Shader_Blend{kind = .Add})
	texsuite.shader_stage_set_rgb_gen(nil, texsuite.Shader_RgbGen{kind = .Identity})
	texsuite.shader_stage_set_alpha_gen(nil, texsuite.Shader_AlphaGen{kind = .Identity})
	texsuite.shader_stage_set_alpha_func(nil, texsuite.Shader_AlphaFunc{has = true, func = "GE128"})
	texsuite.shader_stage_set_tc_gen(nil, .Base)
	testing.expect(t, texsuite.shader_stage_tcmod_count(nil) == 0, "nil tcMod count")
	testing.expect(t, texsuite.shader_stage_tcmod_at(nil, 0) == texsuite.Shader_TcMod{}, "nil tcMod at")
	texsuite.shader_stage_add_tcmod(nil, texsuite.Shader_TcMod{kind = .Rotate, angle = 1})
	testing.expect(t, !texsuite.shader_stage_remove_tcmod(nil, 0), "nil remove tcMod")
	texsuite.shader_stage_set_tcmod(nil, 0, texsuite.Shader_TcMod{kind = .Rotate, angle = 1})
}
