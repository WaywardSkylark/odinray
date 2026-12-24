// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:testing"
import "src:texsuite"

@(test)
shader_preview_stage_blends_and_order_math :: proc(t: ^testing.T) {
	text := `textures/blend_add {
    {
        map $whiteimage
        rgbGen const 0.2 0.4 0.6
    }
    {
        map $whiteimage
        rgbGen const 0.6 0.2 0.2
        blendFunc add
    }
}
textures/blend_filter {
    {
        map $whiteimage
        rgbGen const 0.8 0.4 0.6
    }
    {
        map $whiteimage
        rgbGen const 0.5 0.5 0.5
        blendFunc filter
    }
}
textures/blend_blend {
    {
        map $whiteimage
        rgbGen const 0.2 0.4 0.6
    }
    {
        map $whiteimage
        rgbGen const 0.6 0.4 0.2
        alphaGen const 0.5
        blendFunc blend
    }
}
textures/blend_gl_one_one {
    {
        map $whiteimage
        rgbGen const 0.2 0.4 0.6
    }
    {
        map $whiteimage
        rgbGen const 0.6 0.2 0.2
        blendFunc GL_ONE GL_ONE
    }
}
textures/order_two {
    {
        map $whiteimage
        rgbGen const 1 0 0
    }
    {
        map $whiteimage
        rgbGen const 0 1 0
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	testing.expect(t, texsuite.shader_file_shader_count(&file) == 5, "blend fixture has five blocks")
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 5 {
		block := texsuite.shader_file_shader_at(&file, i)
		if !testing.expectf(t, block != nil, "blend block %d exists", i) do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "blend block %d prepare failed: %s", i, message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "blend block %d has no missing", i)
	}

	add_block := texsuite.shader_file_shader_at(&file, 0)
	if testing.expect(t, add_block != nil, "add block exists") {
		shader_preview_expect_flat_near_solid_at(t, &preview, add_block, 0, 64, [3]u8{204, 153, 204}, 1, "blendFunc add ONE,ONE math")
	}
	filter_block := texsuite.shader_file_shader_at(&file, 1)
	if testing.expect(t, filter_block != nil, "filter block exists") {
		shader_preview_expect_flat_near_solid_at(t, &preview, filter_block, 0, 64, [3]u8{102, 51, 77}, 1, "blendFunc filter DST_COLOR,ZERO math")
	}
	blend_block := texsuite.shader_file_shader_at(&file, 2)
	if testing.expect(t, blend_block != nil, "blend block exists") {
		shader_preview_expect_flat_near_solid_at(t, &preview, blend_block, 0, 64, [3]u8{102, 102, 102}, 1, "blendFunc blend SRC_ALPHA,ONE_MINUS_SRC_ALPHA math")
	}
	gl_block := texsuite.shader_file_shader_at(&file, 3)
	if testing.expect(t, gl_block != nil, "GL pair block exists") {
		shader_preview_expect_flat_near_solid_at(t, &preview, gl_block, 0, 64, [3]u8{204, 153, 204}, 1, "blendFunc GL_ONE GL_ONE math")
	}

	order_block := texsuite.shader_file_shader_at(&file, 4)
	if testing.expect(t, order_block != nil, "order block exists") {
		shader_preview_expect_flat_solid_at(t, &preview, order_block, 0, 64, [3]u8{0, 255, 0}, "stage order green replaces red")
		testing.expect(t, texsuite.shader_block_move_stage(order_block, 0, 1), "swap stage order")
		shader_preview_expect_flat_solid_at(t, &preview, order_block, 0, 64, [3]u8{255, 0, 0}, "swapped stage order red replaces green")
	}
}

@(test)
shader_preview_alpha_func_discard_and_show :: proc(t: ^testing.T) {
	text := `textures/af_ge_pass {
    {
        map $whiteimage
        rgbGen const 1 0 0
        alphaGen const 1
        alphaFunc ge128
    }
}
textures/af_ge_discard {
    {
        map $whiteimage
        rgbGen const 1 0 0
        alphaGen const 0.25
        alphaFunc GE128
    }
}
textures/af_lt_pass {
    {
        map $whiteimage
        rgbGen const 1 0 0
        alphaGen const 0.25
        alphaFunc LT128
    }
}
textures/af_lt_discard {
    {
        map $whiteimage
        rgbGen const 1 0 0
        alphaGen const 0.75
        alphaFunc LT128
    }
}
textures/af_gt0_pass {
    {
        map $whiteimage
        rgbGen const 1 0 0
        alphaGen const 0.25
        alphaFunc GT0
    }
}
textures/af_gt0_discard {
    {
        map $whiteimage
        rgbGen const 1 0 0
        alphaGen const 0
        alphaFunc GT0
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	testing.expect(t, texsuite.shader_file_shader_count(&file) == 6, "alphaFunc fixture has six blocks")
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&preview)
	expected := [6][3]u8{
		{255, 0, 0},
		{24, 28, 36},
		{255, 0, 0},
		{24, 28, 36},
		{255, 0, 0},
		{24, 28, 36},
	}
	labels := [6]string{
		"GE128 shows alpha 1",
		"GE128 discards alpha 0.25",
		"LT128 shows alpha 0.25",
		"LT128 discards alpha 0.75",
		"GT0 shows alpha 0.25",
		"GT0 discards alpha 0",
	}
	for i in 0 ..< 6 {
		block := texsuite.shader_file_shader_at(&file, i)
		if !testing.expectf(t, block != nil, "%s block exists", labels[i]) do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "%s prepare failed: %s", labels[i], message)
		shader_preview_expect_flat_solid_at(t, &preview, block, 0, 64, expected[i], labels[i])
	}
}

@(test)
shader_preview_rgbgen_identity_const_and_wave :: proc(t: ^testing.T) {
	quad := shader_preview_open_quad_pixels()
	text := `textures/rgb_identity {
    {
        map $open
        rgbGen identity
    }
}
textures/rgb_const {
    {
        map $whiteimage
        rgbGen const ( 0.25 0.5 0.75 )
    }
}
textures/rgb_wave {
    {
        map $whiteimage
        rgbGen wave sin 0 1 0 1
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	identity_block := texsuite.shader_file_shader_at(&file, 0)
	const_block := texsuite.shader_file_shader_at(&file, 1)
	wave_block := texsuite.shader_file_shader_at(&file, 2)
	if !testing.expect(t, identity_block != nil && const_block != nil && wave_block != nil, "rgbGen blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, quad[:], 2, 2, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 3 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "rgbGen block %d prepare failed: %s", i, message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "rgbGen block %d has no missing", i)
	}
	testing.expect(t, !texsuite.shader_preview_animates(identity_block), "rgbGen identity is static")
	testing.expect(t, !texsuite.shader_preview_animates(const_block), "rgbGen const is static")
	testing.expect(t, texsuite.shader_preview_animates(wave_block), "rgbGen wave animates")

	identity_pixels := shader_preview_render_panel(t, &preview, identity_block, 0, 64, "rgbGen identity")
	if identity_pixels != nil {
		defer delete(identity_pixels)
		width := 128
		shader_preview_expect_pixel(t, identity_pixels, width, 0, 0, [3]u8{255, 0, 0}, "identity top-left red")
		shader_preview_expect_pixel(t, identity_pixels, width, 63, 0, [3]u8{0, 255, 0}, "identity top-right green")
		shader_preview_expect_pixel(t, identity_pixels, width, 0, 63, [3]u8{0, 0, 255}, "identity bottom-left blue")
		shader_preview_expect_pixel(t, identity_pixels, width, 63, 63, [3]u8{255, 255, 0}, "identity bottom-right yellow")
	}
	shader_preview_expect_flat_near_solid_at(t, &preview, const_block, 0, 64, [3]u8{64, 128, 191}, 1, "rgbGen const colour")

	shader_preview_expect_flat_solid_at(t, &preview, wave_block, 0, 64, [3]u8{0, 0, 0}, "rgbGen wave t0 black")
	shader_preview_expect_flat_solid_at(t, &preview, wave_block, 0.25, 64, [3]u8{255, 255, 255}, "rgbGen wave t0.25 white")
	shader_preview_expect_flat_near_at(t, &preview, wave_block, 0.125, 64, 32, 32, [3]u8{180, 180, 180}, 2, "rgbGen wave t0.125 grey")
}

@(test)
shader_preview_tcgen_environment_differs_from_base :: proc(t: ^testing.T) {
	open := shader_preview_open_pattern_pixels(4, 4)
	defer delete(open)
	text := `textures/tcgen_base {
    {
        map $open
        tcGen base
    }
}
textures/tcgen_env {
    {
        map $open
        tcGen environment
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	base_block := texsuite.shader_file_shader_at(&file, 0)
	env_block := texsuite.shader_file_shader_at(&file, 1)
	if !testing.expect(t, base_block != nil && env_block != nil, "tcGen blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, open[:], 4, 4, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 2 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "tcGen block %d prepare failed: %s", i, message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "tcGen block %d has no missing", i)
	}

	base_pixels := shader_preview_render_panel(t, &preview, base_block, 0, 64, "tcGen base flat")
	if base_pixels != nil {
		defer delete(base_pixels)
		width := 128
		shader_preview_expect_pixel(t, base_pixels, width, 0, 0, [3]u8{13, 47, 101}, "tcGen base flat top-left samples open texture")
		shader_preview_expect_pixel(t, base_pixels, width, 63, 63, [3]u8{45, 91, 169}, "tcGen base flat bottom-right samples open texture")
	}
	shader_preview_expect_flat_solid_at(t, &preview, env_block, 0, 64, [3]u8{205, 247, 61}, "tcGen environment flat samples fixed env uv")

	base_ball := shader_preview_render_panel(t, &preview, base_block, 0, 64, "tcGen base ball")
	if base_ball == nil do return
	defer delete(base_ball)
	env_ball := shader_preview_render_panel(t, &preview, env_block, 0, 64, "tcGen env ball")
	if env_ball == nil do return
	defer delete(env_ball)
	diffs := shader_preview_right_diff_count(base_ball, env_ball, 64)
	testing.expectf(t, diffs > 0, "tcGen environment ball differs from base, diffs=%d", diffs)
	width := 128
	shader_preview_expect_pixel(t, base_ball, width, 64, 0, SHADER_PREVIEW_BG, "tcGen base ball corner background")
	shader_preview_expect_pixel(t, env_ball, width, 64, 0, SHADER_PREVIEW_BG, "tcGen env ball corner background")
}

@(test)
shader_preview_tcmod_scroll_offsets_known_pattern :: proc(t: ^testing.T) {
	stripe := shader_preview_open_stripe_pixels()
	file := texsuite.shader_file_parse("textures/scroll_stripes {\n    {\n        map $open\n        tcMod scroll 0.25 0\n    }\n}\n")
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "scroll stripe block exists") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, stripe[:], 4, 1, "")
	defer texsuite.shader_preview_destroy(&preview)
	ok, message := texsuite.shader_preview_prepare(&preview, block)
	testing.expectf(t, ok && len(message) == 0, "scroll stripe prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_animates(block), "scroll stripe animates")
	red := [3]u8{255, 0, 0}
	green := [3]u8{0, 255, 0}
	blue := [3]u8{0, 0, 255}
	yellow := [3]u8{255, 255, 0}
	width := 128

	t0 := shader_preview_render_panel(t, &preview, block, 0, 64, "scroll stripes t0")
	if t0 != nil {
		defer delete(t0)
		shader_preview_expect_pixel(t, t0, width, 0, 0, red, "stripe t0 x0 red")
		shader_preview_expect_pixel(t, t0, width, 15, 0, red, "stripe t0 x15 red")
		shader_preview_expect_pixel(t, t0, width, 16, 0, green, "stripe t0 x16 green")
		shader_preview_expect_pixel(t, t0, width, 31, 0, green, "stripe t0 x31 green")
		shader_preview_expect_pixel(t, t0, width, 32, 0, blue, "stripe t0 x32 blue")
		shader_preview_expect_pixel(t, t0, width, 47, 0, blue, "stripe t0 x47 blue")
		shader_preview_expect_pixel(t, t0, width, 48, 0, yellow, "stripe t0 x48 yellow")
		shader_preview_expect_pixel(t, t0, width, 63, 0, yellow, "stripe t0 x63 yellow")
	}
	t1 := shader_preview_render_panel(t, &preview, block, 1, 64, "scroll stripes t1")
	if t1 != nil {
		defer delete(t1)
		shader_preview_expect_pixel(t, t1, width, 0, 0, green, "stripe t1 x0 shifted to green")
		shader_preview_expect_pixel(t, t1, width, 15, 0, green, "stripe t1 x15 shifted to green")
		shader_preview_expect_pixel(t, t1, width, 16, 0, blue, "stripe t1 x16 shifted to blue")
		shader_preview_expect_pixel(t, t1, width, 31, 0, blue, "stripe t1 x31 shifted to blue")
		shader_preview_expect_pixel(t, t1, width, 32, 0, yellow, "stripe t1 x32 shifted to yellow")
		shader_preview_expect_pixel(t, t1, width, 47, 0, yellow, "stripe t1 x47 shifted to yellow")
		shader_preview_expect_pixel(t, t1, width, 48, 0, red, "stripe t1 x48 wrapped to red")
		shader_preview_expect_pixel(t, t1, width, 63, 0, red, "stripe t1 x63 wrapped to red")
	}
}

@(test)
shader_preview_tcmods_animate_and_scale_is_static :: proc(t: ^testing.T) {
	pattern := shader_preview_open_pattern_pixels(4, 4)
	defer delete(pattern)
	text := `textures/mod_scroll {
    {
        map $open
        tcMod scroll 0.25 0
    }
}
textures/mod_rotate {
    {
        map $open
        tcMod rotate 90
    }
}
textures/mod_stretch {
    {
        map $open
        tcMod stretch sin 1 0.5 0 1
    }
}
textures/mod_turb {
    {
        map $open
        tcMod turb 1 0.25 0 1
    }
}
textures/mod_scale {
    {
        map $open
        tcMod scale 2 2
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, pattern[:], 4, 4, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 5 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "tcMod block %d prepare failed: %s", i, message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "tcMod block %d has no missing", i)
	}

	scroll_block := texsuite.shader_file_shader_at(&file, 0)
	rotate_block := texsuite.shader_file_shader_at(&file, 1)
	stretch_block := texsuite.shader_file_shader_at(&file, 2)
	turb_block := texsuite.shader_file_shader_at(&file, 3)
	scale_block := texsuite.shader_file_shader_at(&file, 4)
	if !testing.expect(t, scroll_block != nil && rotate_block != nil && stretch_block != nil && turb_block != nil && scale_block != nil, "tcMod blocks exist") do return
	testing.expect(t, texsuite.shader_preview_animates(scroll_block), "scroll animates")
	testing.expect(t, texsuite.shader_preview_animates(rotate_block), "rotate animates")
	testing.expect(t, texsuite.shader_preview_animates(stretch_block), "stretch animates")
	testing.expect(t, texsuite.shader_preview_animates(turb_block), "turb animates")
	testing.expect(t, !texsuite.shader_preview_animates(scale_block), "scale does not animate")
	shader_preview_expect_flat_changes(t, &preview, scroll_block, 64, 0, 1, "scroll changes flat panel")
	shader_preview_expect_flat_changes(t, &preview, rotate_block, 64, 0, 1, "rotate changes flat panel")
	shader_preview_expect_flat_changes(t, &preview, stretch_block, 64, 0, 0.25, "stretch changes flat panel")
	shader_preview_expect_flat_changes(t, &preview, turb_block, 64, 0, 0.25, "turb changes flat panel")
	shader_preview_expect_flat_static(t, &preview, scale_block, 64, 0, 1, "scale flat panel is static")
}

@(test)
shader_preview_animates_flags_for_directives :: proc(t: ^testing.T) {
	shader_preview_animates_for_directive(t, "tcMod scale 2 2", false, "static scale")
	shader_preview_animates_for_directive(t, "animMap 2 a.tga b.tga", true, "multi-frame animMap")
	shader_preview_animates_for_directive(t, "animMap 0 a.tga", false, "single-frame zero-freq animMap")
	shader_preview_animates_for_directive(t, "animMap 2 a.tga", false, "single-frame nonzero-freq animMap")
	shader_preview_animates_for_directive(t, "tcMod scroll 0 0", false, "zero scroll")
	shader_preview_animates_for_directive(t, "tcMod scroll 0.25 0", true, "scroll on s")
	shader_preview_animates_for_directive(t, "tcMod scroll 0 0.5", true, "scroll on t")
	shader_preview_animates_for_directive(t, "tcMod rotate 0", false, "zero rotate")
	shader_preview_animates_for_directive(t, "tcMod rotate 45", true, "rotate nonzero")
	shader_preview_animates_for_directive(t, "tcMod stretch sin 1 0 0 1", false, "stretch zero amp")
	shader_preview_animates_for_directive(t, "tcMod stretch sin 1 0.5 0 0", false, "stretch zero freq")
	shader_preview_animates_for_directive(t, "tcMod stretch sin 1 0.5 0 1", true, "stretch amp and freq")
	shader_preview_animates_for_directive(t, "tcMod turb 1 0 0 1", false, "turb zero amp")
	shader_preview_animates_for_directive(t, "tcMod turb 1 0.25 0 0", false, "turb zero freq")
	shader_preview_animates_for_directive(t, "tcMod turb 1 0.25 0 1", true, "turb amp and freq")
	shader_preview_animates_for_directive(t, "rgbGen wave sin 0 0 0 1", false, "rgbGen wave zero amp")
	shader_preview_animates_for_directive(t, "rgbGen wave sin 0 1 0 0", false, "rgbGen wave zero freq")
	shader_preview_animates_for_directive(t, "rgbGen wave sin 0 1 0 1", true, "rgbGen wave amp and freq")
	shader_preview_animates_for_directive(t, "alphaGen wave sin 0 0 0 1", false, "alphaGen wave zero amp")
	shader_preview_animates_for_directive(t, "alphaGen wave sin 0 1 0 0", false, "alphaGen wave zero freq")
	shader_preview_animates_for_directive(t, "alphaGen wave sin 0 1 0 1", true, "alphaGen wave amp and freq")
}

@(test)
shader_preview_malformed_params_and_nonfinite_time_are_safe :: proc(t: ^testing.T) {
	malformed := texsuite.shader_file_parse(`textures/malformed_preview {
    {
        map $whiteimage
        tcMod scroll nope nope
        rgbGen wave bogus 0 1 0 1
        q3map_unknown_stage foo
    }
}
`)
	defer texsuite.shader_file_destroy(&malformed)
	malformed_block := texsuite.shader_file_shader_at(&malformed, 0)
	if !testing.expect(t, malformed_block != nil, "malformed preview block exists") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&preview)
	ok, message := texsuite.shader_preview_prepare(&preview, malformed_block)
	testing.expectf(t, ok && len(message) == 0, "malformed prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "malformed lines ignored as raw")
	testing.expect(t, !texsuite.shader_preview_animates(malformed_block), "malformed raw lines do not animate")
	white := [3]u8{255, 255, 255}
	shader_preview_expect_flat_solid_at(t, &preview, malformed_block, 0, 64, white, "malformed valid at t0")
	shader_preview_expect_flat_solid_at(t, &preview, malformed_block, math.nan_f32(), 64, white, "malformed safe with NaN time")
	shader_preview_expect_flat_solid_at(t, &preview, malformed_block, math.inf_f32(1), 64, white, "malformed safe with +Inf time")
	shader_preview_expect_flat_solid_at(t, &preview, malformed_block, math.inf_f32(-1), 64, white, "malformed safe with -Inf time")

	quad := shader_preview_open_quad_pixels()
	scroll_file := texsuite.shader_file_parse("textures/scroll_nonfinite {\n    {\n        map $open\n        tcMod scroll 0.5 0\n    }\n}\n")
	defer texsuite.shader_file_destroy(&scroll_file)
	scroll_block := texsuite.shader_file_shader_at(&scroll_file, 0)
	if testing.expect(t, scroll_block != nil, "nonfinite scroll block exists") {
		scroll_preview: texsuite.Shader_Preview
		texsuite.shader_preview_init(&scroll_preview, quad[:], 2, 2, "")
		defer texsuite.shader_preview_destroy(&scroll_preview)
		_, _ = texsuite.shader_preview_prepare(&scroll_preview, scroll_block)
		t0 := shader_preview_render_panel(t, &scroll_preview, scroll_block, 0, 64, "nonfinite time t0")
		if t0 != nil {
			defer delete(t0)
			tnan := shader_preview_render_panel(t, &scroll_preview, scroll_block, math.nan_f32(), 64, "nonfinite time NaN")
			if tnan != nil {
				defer delete(tnan)
				testing.expect(t, shader_preview_flat_equal(t0, tnan, 64), "NaN time matches t0")
			}
			tinf := shader_preview_render_panel(t, &scroll_preview, scroll_block, math.inf_f32(1), 64, "nonfinite time Inf")
			if tinf != nil {
				defer delete(tinf)
				testing.expect(t, shader_preview_flat_equal(t0, tinf, 64), "+Inf time matches t0")
			}
			tneg := shader_preview_render_panel(t, &scroll_preview, scroll_block, math.inf_f32(-1), 64, "nonfinite time -Inf")
			if tneg != nil {
				defer delete(tneg)
				testing.expect(t, shader_preview_flat_equal(t0, tneg, 64), "-Inf time matches t0")
			}
		}
	}

	weird_file := texsuite.shader_file_parse("textures/weird_params {\n    {\n        map $open\n    }\n}\n")
	defer texsuite.shader_file_destroy(&weird_file)
	weird_block := texsuite.shader_file_shader_at(&weird_file, 0)
	if testing.expect(t, weird_block != nil, "weird params block exists") {
		stage := texsuite.shader_block_stage_at(weird_block, 0)
		if testing.expect(t, stage != nil, "weird params stage exists") {
			weird_preview: texsuite.Shader_Preview
			texsuite.shader_preview_init(&weird_preview, quad[:], 2, 2, "")
			defer texsuite.shader_preview_destroy(&weird_preview)
			_, _ = texsuite.shader_preview_prepare(&weird_preview, weird_block)
			texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Scroll, s = math.nan_f32(), t = math.inf_f32(1)})
			texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Rotate, angle = math.nan_f32()})
			texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Scale, s = math.inf_f32(-1), t = math.nan_f32()})
			texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Stretch, func = .Sin, base = math.nan_f32(), amp = math.inf_f32(1), phase = 0, freq = 1})
			texsuite.shader_stage_add_tcmod(stage, texsuite.Shader_TcMod{kind = .Turb, base = math.inf_f32(-1), amp = math.nan_f32(), phase = 0, freq = 1})
			texsuite.shader_stage_set_rgb_gen(stage, texsuite.Shader_RgbGen{kind = .Const, color = [3]f32{math.nan_f32(), math.inf_f32(1), -1}})
			texsuite.shader_stage_set_alpha_gen(stage, texsuite.Shader_AlphaGen{kind = .Const, alpha = math.nan_f32()})
			shader_preview_expect_flat_solid_at(t, &weird_preview, weird_block, 1, 64, [3]u8{0, 0, 0}, "NaN/Inf params render safely as black")
			shader_preview_expect_flat_solid_at(t, &weird_preview, weird_block, math.nan_f32(), 64, [3]u8{0, 0, 0}, "NaN/Inf params with NaN time safe")
		}
	}
}
