// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:testing"
import "src:texsuite"

@(test)
shader_preview_layout_whiteimage_flat_and_ball :: proc(t: ^testing.T) {
	file := texsuite.shader_file_parse("textures/preview_basic {\n    {\n        map $whiteimage\n    }\n}\n")
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "basic preview block exists") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&preview)
	ok, message := texsuite.shader_preview_prepare(&preview, block)
	testing.expectf(t, ok && len(message) == 0, "prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "whiteimage has no missing files")

	panel := 64
	pixels := shader_preview_render_panel(t, &preview, block, 0, panel, "layout whiteimage")
	if pixels == nil do return
	defer delete(pixels)
	testing.expect(t, len(pixels) == 128 * 64 * 4, "render size is 128*64*4 bytes")
	shader_preview_expect_all_opaque(t, pixels, "layout whiteimage opaque")

	width := panel * 2
	white := [3]u8{255, 255, 255}
	flat_bad := 0
	for y in 0 ..< panel {
		for x in 0 ..< panel {
			px := shader_preview_pixel(pixels, width, x, y)
			if px[0] != 255 || px[1] != 255 || px[2] != 255 || px[3] != 255 do flat_bad += 1
		}
	}
	testing.expectf(t, flat_bad == 0, "left flat panel has %d non-white pixels", flat_bad)
	shader_preview_expect_pixel(t, pixels, width, 0, 0, white, "flat top-left white")
	shader_preview_expect_pixel(t, pixels, width, panel - 1, 0, white, "flat top-right white")
	shader_preview_expect_pixel(t, pixels, width, 0, panel - 1, white, "flat bottom-left white")
	shader_preview_expect_pixel(t, pixels, width, panel - 1, panel - 1, white, "flat bottom-right white")
	shader_preview_expect_pixel(t, pixels, width, panel / 2, panel / 2, white, "flat center white")

	center := shader_preview_pixel(pixels, width, panel + panel / 2, panel / 2)
	testing.expect(t, !shader_preview_is_background(center), "ball center is not background")
	shader_preview_expect_pixel(t, pixels, width, panel, 0, SHADER_PREVIEW_BG, "ball panel top-left corner background")
	shader_preview_expect_pixel(t, pixels, width, width - 1, 0, SHADER_PREVIEW_BG, "ball panel top-right corner background")
	shader_preview_expect_pixel(t, pixels, width, panel, panel - 1, SHADER_PREVIEW_BG, "ball panel bottom-left corner background")
	shader_preview_expect_pixel(t, pixels, width, width - 1, panel - 1, SHADER_PREVIEW_BG, "ball panel bottom-right corner background")

	// Roughly circular silhouette: points well inside and just outside on both axes.
	inside_right := shader_preview_pixel(pixels, width, panel + panel / 2 + 20, panel / 2)
	inside_below := shader_preview_pixel(pixels, width, panel + panel / 2, panel / 2 + 20)
	outside_right := shader_preview_pixel(pixels, width, panel + panel / 2 + 30, panel / 2)
	outside_below := shader_preview_pixel(pixels, width, panel + panel / 2, panel / 2 + 30)
	inside_left := shader_preview_pixel(pixels, width, panel + 6, panel / 2)
	outside_left := shader_preview_pixel(pixels, width, panel + 2, panel / 2)
	testing.expect(t, !shader_preview_is_background(inside_right), "point inside right side of ball is sphere")
	testing.expect(t, !shader_preview_is_background(inside_below), "point inside bottom of ball is sphere")
	testing.expect(t, !shader_preview_is_background(inside_left), "point inside left side of ball is sphere")
	testing.expect(t, shader_preview_is_background(outside_right), "point outside right of ball is background")
	testing.expect(t, shader_preview_is_background(outside_below), "point outside bottom of ball is background")
	testing.expect(t, shader_preview_is_background(outside_left), "point outside left of ball is background")
}

@(test)
shader_preview_builtin_lightmap_and_open_texture :: proc(t: ^testing.T) {
	light_file := texsuite.shader_file_parse("textures/light {\n    {\n        map $lightmap\n    }\n}\n")
	defer texsuite.shader_file_destroy(&light_file)
	open_file := texsuite.shader_file_parse("textures/open {\n    {\n        map $open\n    }\n}\n")
	defer texsuite.shader_file_destroy(&open_file)
	light_block := texsuite.shader_file_shader_at(&light_file, 0)
	open_block := texsuite.shader_file_shader_at(&open_file, 0)
	if !testing.expect(t, light_block != nil && open_block != nil, "builtin blocks exist") do return

	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&preview)

	ok, message := texsuite.shader_preview_prepare(&preview, light_block)
	testing.expectf(t, ok && len(message) == 0, "lightmap prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "lightmap has no missing files")
	shader_preview_expect_flat_solid_at(t, &preview, light_block, 0, 64, [3]u8{230, 230, 230}, "lightmap flat grey")

	quad := shader_preview_open_quad_pixels()
	texsuite.shader_preview_set_open(&preview, quad[:], 2, 2)
	ok, message = texsuite.shader_preview_prepare(&preview, open_block)
	testing.expectf(t, ok && len(message) == 0, "open prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "open texture has no missing entry")
	pixels := shader_preview_render_panel(t, &preview, open_block, 0, 64, "open quadrants")
	if pixels != nil {
		defer delete(pixels)
		width := 128
		red := [3]u8{255, 0, 0}
		green := [3]u8{0, 255, 0}
		blue := [3]u8{0, 0, 255}
		yellow := [3]u8{255, 255, 0}
		shader_preview_expect_pixel(t, pixels, width, 0, 0, red, "open top-left red")
		shader_preview_expect_pixel(t, pixels, width, 31, 31, red, "open top-left inside red")
		shader_preview_expect_pixel(t, pixels, width, 32, 0, green, "open top-right green")
		shader_preview_expect_pixel(t, pixels, width, 63, 31, green, "open top-right edge green")
		shader_preview_expect_pixel(t, pixels, width, 0, 32, blue, "open bottom-left blue")
		shader_preview_expect_pixel(t, pixels, width, 31, 63, blue, "open bottom-left edge blue")
		shader_preview_expect_pixel(t, pixels, width, 32, 32, yellow, "open bottom-right yellow")
		shader_preview_expect_pixel(t, pixels, width, 63, 63, yellow, "open bottom-right edge yellow")
	}

	solid := [4]u8{0, 255, 255, 255}
	texsuite.shader_preview_set_open(&preview, solid[:], 1, 1)
	shader_preview_expect_flat_solid_at(t, &preview, open_block, 0, 64, [3]u8{0, 255, 255}, "set_open updates texture live")

	texsuite.shader_preview_set_open(&preview, nil, 0, 0)
	ok, message = texsuite.shader_preview_prepare(&preview, open_block)
	testing.expectf(t, ok && len(message) == 0, "prepare with no open failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 1, "missing $open recorded")
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 0) == "$open", "missing token is $open")
	testing.expect(t, len(texsuite.shader_preview_missing_at(&preview, -1)) == 0, "negative missing index empty")
	testing.expect(t, len(texsuite.shader_preview_missing_at(&preview, 1)) == 0, "past-end missing index empty")
	checker_pixels := shader_preview_render_panel(t, &preview, open_block, 0, 64, "missing open checker")
	if checker_pixels != nil {
		defer delete(checker_pixels)
		shader_preview_expect_checker_flat(t, checker_pixels, 64, "missing open checker")
	}

	texsuite.shader_preview_set_open(&preview, solid[:], 1, 1)
	ok, message = texsuite.shader_preview_prepare(&preview, open_block)
	testing.expectf(t, ok && len(message) == 0, "prepare after restoring open failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "restoring open clears missing entry")
	shader_preview_expect_flat_solid_at(t, &preview, open_block, 0, 64, [3]u8{0, 255, 255}, "restored open renders again")
}

@(test)
shader_preview_png_tga_file_paths_and_shader_dir :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_preview_files")
	defer suite_temp_cleanup(dir)
	png_path := fmt.aprintf("%s/solid_png.png", dir)
	defer delete(png_path)
	tga_path := fmt.aprintf("%s/solid_tga.tga", dir)
	defer delete(tga_path)
	if !testing.expect(t, shader_preview_write_solid_png(png_path, 12, 200, 64, 4, 4), "write solid png") do return
	if !testing.expect(t, shader_preview_write_solid_tga(tga_path, 210, 40, 90, 4, 4), "write solid tga") do return

	text := `textures/png_explicit {
    {
        map solid_png.png
    }
}
textures/png_no_ext {
    {
        map solid_png
    }
}
textures/tga_explicit {
    {
        map solid_tga.tga
    }
}
textures/tga_no_ext {
    {
        map solid_tga
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	testing.expect(t, texsuite.shader_file_shader_count(&file) == 4, "file fixture has four blocks")
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, dir)
	defer texsuite.shader_preview_destroy(&preview)

	png_color := [3]u8{12, 200, 64}
	tga_color := [3]u8{210, 40, 90}
	expected := [4][3]u8{png_color, png_color, tga_color, tga_color}
	labels := [4]string{"explicit png", "extensionless png", "explicit tga", "extensionless tga"}
	for i in 0 ..< 4 {
		block := texsuite.shader_file_shader_at(&file, i)
		if !testing.expectf(t, block != nil, "%s block exists", labels[i]) do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "%s prepare failed: %s", labels[i], message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "%s has no missing entry", labels[i])
		shader_preview_expect_flat_solid_at(t, &preview, block, 0, 64, expected[i], labels[i])
	}

	other: texsuite.Shader_Preview
	texsuite.shader_preview_init(&other, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&other)
	no_ext_block := texsuite.shader_file_shader_at(&file, 1)
	if testing.expect(t, no_ext_block != nil, "extensionless block exists") {
		ok, message := texsuite.shader_preview_prepare(&other, no_ext_block)
		testing.expectf(t, ok && len(message) == 0, "missing dir prepare failed: %s", message)
		testing.expect(t, texsuite.shader_preview_missing_count(&other) == 1, "empty shader_dir makes token missing")
		testing.expect(t, texsuite.shader_preview_missing_at(&other, 0) == "solid_png", "missing token keeps written name")
		checker := shader_preview_render_panel(t, &other, no_ext_block, 0, 64, "wrong dir checker")
		if checker != nil {
			defer delete(checker)
			shader_preview_expect_checker_flat(t, checker, 64, "wrong shader_dir gives checker")
		}

		texsuite.shader_preview_set_shader_dir(&other, dir)
		ok, message = texsuite.shader_preview_prepare(&other, no_ext_block)
		testing.expectf(t, ok && len(message) == 0, "fixed dir prepare failed: %s", message)
		testing.expect(t, texsuite.shader_preview_missing_count(&other) == 0, "shader_dir change clears missing")
		shader_preview_expect_flat_solid_at(t, &other, no_ext_block, 0, 64, png_color, "shader_dir change loads file")
		texsuite.shader_preview_set_shader_dir(&other, dir)
		testing.expect(t, texsuite.shader_preview_missing_count(&other) == 0, "same shader_dir keeps cache")
	}
}

@(test)
shader_preview_clampmap_wraps_vs_clamps_open_texture :: proc(t: ^testing.T) {
	quad := shader_preview_open_quad_pixels()
	text := `textures/repeat_open {
    {
        map $open
        tcMod scroll 0.5 0
    }
}
textures/clamp_open {
    {
        clampmap $open
        tcMod scroll 0.5 0
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	repeat_block := texsuite.shader_file_shader_at(&file, 0)
	clamp_block := texsuite.shader_file_shader_at(&file, 1)
	if !testing.expect(t, repeat_block != nil && clamp_block != nil, "wrap/clamp blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, quad[:], 2, 2, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 2 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "preview prepare %d failed: %s", i, message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "open present for block %d", i)
	}

	red := [3]u8{255, 0, 0}
	green := [3]u8{0, 255, 0}
	blue := [3]u8{0, 0, 255}
	yellow := [3]u8{255, 255, 0}
	width := 128

	repeat_t0 := shader_preview_render_panel(t, &preview, repeat_block, 0, 64, "repeat t0")
	if repeat_t0 != nil {
		defer delete(repeat_t0)
		shader_preview_expect_pixel(t, repeat_t0, width, 0, 0, red, "repeat t0 top-left red")
		shader_preview_expect_pixel(t, repeat_t0, width, 63, 0, green, "repeat t0 top-right green")
		shader_preview_expect_pixel(t, repeat_t0, width, 0, 63, blue, "repeat t0 bottom-left blue")
		shader_preview_expect_pixel(t, repeat_t0, width, 63, 63, yellow, "repeat t0 bottom-right yellow")
	}
	repeat_t1 := shader_preview_render_panel(t, &preview, repeat_block, 1, 64, "repeat t1")
	if repeat_t1 != nil {
		defer delete(repeat_t1)
		shader_preview_expect_pixel(t, repeat_t1, width, 0, 0, green, "repeat scroll wraps left to right column")
		shader_preview_expect_pixel(t, repeat_t1, width, 63, 0, red, "repeat scroll wraps right to left column")
		shader_preview_expect_pixel(t, repeat_t1, width, 0, 63, yellow, "repeat scroll wraps bottom-left")
		shader_preview_expect_pixel(t, repeat_t1, width, 63, 63, blue, "repeat scroll wraps bottom-right")
	}
	clamp_t1 := shader_preview_render_panel(t, &preview, clamp_block, 1, 64, "clamp t1")
	if clamp_t1 != nil {
		defer delete(clamp_t1)
		shader_preview_expect_pixel(t, clamp_t1, width, 0, 0, green, "clamp scroll left edge clamps to right column")
		shader_preview_expect_pixel(t, clamp_t1, width, 63, 0, green, "clamp scroll right edge clamps to right column")
		shader_preview_expect_pixel(t, clamp_t1, width, 0, 63, yellow, "clamp scroll bottom-left clamps")
		shader_preview_expect_pixel(t, clamp_t1, width, 63, 63, yellow, "clamp scroll bottom-right clamps")
	}
}

@(test)
shader_preview_missing_broken_and_weird_tokens :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_preview_missing")
	defer suite_temp_cleanup(dir)
	broken_png := fmt.aprintf("%s/broken.png", dir)
	defer delete(broken_png)
	broken_tga := fmt.aprintf("%s/broken.tga", dir)
	defer delete(broken_tga)
	testing.expect(t, suite_write_text(broken_png, "not a png"), "write broken png")
	testing.expect(t, suite_write_text(broken_tga, "not a tga"), "write broken tga")

	text := `textures/missing_tokens {
    {
        map missing_b.tga
    }
    {
        map missing_a.tga
    }
    {
        map missing_b.tga
    }
    {
        map $open
    }
    {
        map broken.png
    }
    {
        clampmap broken.tga
    }
    {
        map weird/../missing_query?.tga
    }
    {
        map no_such_file
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "missing tokens block exists") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, dir)
	defer texsuite.shader_preview_destroy(&preview)

	ok, message := texsuite.shader_preview_prepare(&preview, block)
	testing.expectf(t, ok && len(message) == 0, "missing prepare failed: %s", message)
	want_missing := [7]string{
		"missing_b.tga",
		"missing_a.tga",
		"$open",
		"broken.png",
		"broken.tga",
		"weird/../missing_query?.tga",
		"no_such_file",
	}
	if testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == len(want_missing),
		"missing count %d want %d", texsuite.shader_preview_missing_count(&preview), len(want_missing)) {
		for i in 0 ..< len(want_missing) {
			testing.expectf(t, texsuite.shader_preview_missing_at(&preview, i) == want_missing[i],
				"missing %d got %s want %s", i, texsuite.shader_preview_missing_at(&preview, i), want_missing[i])
		}
	}
	testing.expect(t, len(texsuite.shader_preview_missing_at(&preview, -1)) == 0, "missing negative index empty")
	testing.expect(t, len(texsuite.shader_preview_missing_at(&preview, len(want_missing))) == 0, "missing past-end index empty")

	ok, message = texsuite.shader_preview_prepare(&preview, block)
	testing.expectf(t, ok && len(message) == 0, "second missing prepare failed: %s", message)
	testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == len(want_missing),
		"repeated prepare still has %d unique missing tokens", len(want_missing))
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 0) == "missing_b.tga", "repeated missing order preserved")
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 2) == "$open", "repeated missing still unique")

	pixels := shader_preview_render_panel(t, &preview, block, 0, 64, "missing tokens checker")
	if pixels != nil {
		defer delete(pixels)
		shader_preview_expect_checker_flat(t, pixels, 64, "missing/broken tokens render checker")
		shader_preview_expect_all_opaque(t, pixels, "missing tokens opaque")
		width := 128
		shader_preview_expect_pixel(t, pixels, width, 64, 0, SHADER_PREVIEW_BG, "missing ball top-left background")
		shader_preview_expect_pixel(t, pixels, width, 127, 63, SHADER_PREVIEW_BG, "missing ball bottom-right background")
	}
}

@(test)
shader_preview_animmaps_frames_missing_frames_and_animates :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_preview_anim")
	defer suite_temp_cleanup(dir)
	anim_a := fmt.aprintf("%s/anim_a.png", dir)
	defer delete(anim_a)
	anim_b := fmt.aprintf("%s/anim_b.png", dir)
	defer delete(anim_b)
	if !testing.expect(t, shader_preview_write_solid_png(anim_a, 250, 10, 20, 4, 4), "write anim frame a") do return
	if !testing.expect(t, shader_preview_write_solid_png(anim_b, 10, 240, 30, 4, 4), "write anim frame b") do return

	text := `textures/anim_ok {
    {
        animMap 2 anim_a.png anim_b.png
    }
}
textures/anim_missing_second {
    {
        animMap 2 anim_a.png missing_frame.png
    }
}
textures/anim_missing_first {
    {
        animMap 2 missing_first.png anim_a.png
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	ok_block := texsuite.shader_file_shader_at(&file, 0)
	missing_second := texsuite.shader_file_shader_at(&file, 1)
	missing_first := texsuite.shader_file_shader_at(&file, 2)
	if !testing.expect(t, ok_block != nil && missing_second != nil && missing_first != nil, "anim blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, dir)
	defer texsuite.shader_preview_destroy(&preview)

	color_a := [3]u8{250, 10, 20}
	color_b := [3]u8{10, 240, 30}
	prepare_ok, prepare_msg := texsuite.shader_preview_prepare(&preview, ok_block)
	testing.expectf(t, prepare_ok && len(prepare_msg) == 0, "anim prepare failed: %s", prepare_msg)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "anim frames loaded")
	testing.expect(t, texsuite.shader_preview_animates(ok_block), "multi-frame animMap animates")
	shader_preview_expect_flat_solid_at(t, &preview, ok_block, 0, 64, color_a, "anim t0 frame a")
	shader_preview_expect_flat_solid_at(t, &preview, ok_block, 0.3, 64, color_a, "anim t0.3 still frame a")
	shader_preview_expect_flat_solid_at(t, &preview, ok_block, 0.6, 64, color_b, "anim t0.6 frame b")
	shader_preview_expect_flat_solid_at(t, &preview, ok_block, 1.1, 64, color_a, "anim t1.1 wraps to frame a")
	shader_preview_expect_flat_solid_at(t, &preview, ok_block, 1.6, 64, color_b, "anim t1.6 frame b again")

	prepare_ok, prepare_msg = texsuite.shader_preview_prepare(&preview, missing_second)
	testing.expectf(t, prepare_ok && len(prepare_msg) == 0, "missing second frame prepare failed: %s", prepare_msg)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 1, "missing second frame counted once")
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 0) == "missing_frame.png", "missing frame token exact")
	testing.expect(t, texsuite.shader_preview_animates(missing_second), "animMap with missing second frame still animates")
	shader_preview_expect_flat_solid_at(t, &preview, missing_second, 0, 64, color_a, "missing second frame t0 valid frame")
	checker := shader_preview_render_panel(t, &preview, missing_second, 0.6, 64, "missing second frame checker")
	if checker != nil {
		defer delete(checker)
		shader_preview_expect_checker_flat(t, checker, 64, "missing second frame at t0.6 checker")
	}
	shader_preview_expect_flat_solid_at(t, &preview, missing_second, 1.1, 64, color_a, "missing second frame wraps to valid frame")

	prepare_ok, prepare_msg = texsuite.shader_preview_prepare(&preview, missing_first)
	testing.expectf(t, prepare_ok && len(prepare_msg) == 0, "missing first frame prepare failed: %s", prepare_msg)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 1, "missing first frame counted once")
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 0) == "missing_first.png", "missing first frame token exact")
	checker0 := shader_preview_render_panel(t, &preview, missing_first, 0, 64, "missing first frame checker t0")
	if checker0 != nil {
		defer delete(checker0)
		shader_preview_expect_checker_flat(t, checker0, 64, "missing first frame t0 checker")
	}
	shader_preview_expect_flat_solid_at(t, &preview, missing_first, 0.6, 64, color_a, "missing first frame t0.6 valid second frame")
}

@(test)
shader_preview_turning_ball_changes_while_flat_stays_static :: proc(t: ^testing.T) {
	open := shader_preview_open_pattern_pixels(4, 4)
	defer delete(open)
	file := texsuite.shader_file_parse("textures/turning_ball {\n    {\n        map $open\n    }\n}\n")
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "turning ball block exists") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, open[:], 4, 4, "")
	defer texsuite.shader_preview_destroy(&preview)
	ok, message := texsuite.shader_preview_prepare(&preview, block)
	testing.expectf(t, ok && len(message) == 0, "turning ball prepare failed: %s", message)
	testing.expect(t, !texsuite.shader_preview_animates(block), "static shader does not report animating")

	t0 := shader_preview_render_panel(t, &preview, block, 0, 64, "turning ball t0")
	if t0 == nil do return
	defer delete(t0)
	t_half := shader_preview_render_panel(t, &preview, block, 0.5, 64, "turning ball t0.5")
	if t_half == nil do return
	defer delete(t_half)

	testing.expect(t, shader_preview_flat_equal(t0, t_half, 64), "static flat panel unchanged over time")
	diffs := shader_preview_right_diff_count(t0, t_half, 64)
	testing.expectf(t, diffs > 0, "ball right half should change when turning, diffs=%d", diffs)
	width := 128
	shader_preview_expect_pixel(t, t0, width, 64, 0, SHADER_PREVIEW_BG, "t0 ball top-left background")
	shader_preview_expect_pixel(t, t0, width, 127, 0, SHADER_PREVIEW_BG, "t0 ball top-right background")
	shader_preview_expect_pixel(t, t0, width, 64, 63, SHADER_PREVIEW_BG, "t0 ball bottom-left background")
	shader_preview_expect_pixel(t, t0, width, 127, 63, SHADER_PREVIEW_BG, "t0 ball bottom-right background")
	shader_preview_expect_pixel(t, t_half, width, 64, 0, SHADER_PREVIEW_BG, "t0.5 ball top-left background")
	shader_preview_expect_pixel(t, t_half, width, 127, 0, SHADER_PREVIEW_BG, "t0.5 ball top-right background")
	shader_preview_expect_pixel(t, t_half, width, 64, 63, SHADER_PREVIEW_BG, "t0.5 ball bottom-left background")
	shader_preview_expect_pixel(t, t_half, width, 127, 63, SHADER_PREVIEW_BG, "t0.5 ball bottom-right background")
	center0 := shader_preview_pixel(t0, width, 96, 32)
	center_half := shader_preview_pixel(t_half, width, 96, 32)
	testing.expect(t, !shader_preview_is_background(center0), "t0 ball center is sphere")
	testing.expect(t, !shader_preview_is_background(center_half), "t0.5 ball center is sphere")
}

@(test)
shader_preview_memory_repeated_init_set_prepare_and_nil_api :: proc(t: ^testing.T) {
	dir := suite_temp_dir("shader_preview_memory")
	defer suite_temp_cleanup(dir)
	tex_path := fmt.aprintf("%s/mem_tex.png", dir)
	defer delete(tex_path)
	if !testing.expect(t, shader_preview_write_solid_png(tex_path, 50, 100, 150, 4, 4), "write memory test png") do return
	text := `textures/mem_ok {
    {
        map mem_tex.png
    }
}
textures/mem_missing {
    {
        map absent_mem.tga
    }
    {
        map $open
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	ok_block := texsuite.shader_file_shader_at(&file, 0)
	missing_block := texsuite.shader_file_shader_at(&file, 1)
	if !testing.expect(t, ok_block != nil && missing_block != nil, "memory blocks exist") do return

	quad := shader_preview_open_quad_pixels()
	for round in 0 ..< 6 {
		preview: texsuite.Shader_Preview
		texsuite.shader_preview_init(&preview, quad[:], 2, 2, dir)
		ok, message := texsuite.shader_preview_prepare(&preview, ok_block)
		testing.expectf(t, ok && len(message) == 0, "round %d ok prepare failed: %s", round, message)
		pixels := texsuite.shader_preview_render(&preview, ok_block, 0, 32)
		if pixels != nil do delete(pixels)
		texsuite.shader_preview_set_shader_dir(&preview, "")
		ok, message = texsuite.shader_preview_prepare(&preview, missing_block)
		testing.expectf(t, ok && len(message) == 0, "round %d missing prepare failed: %s", round, message)
		missing_pixels := texsuite.shader_preview_render(&preview, missing_block, 0.25, 16)
		if missing_pixels != nil do delete(missing_pixels)
		texsuite.shader_preview_set_shader_dir(&preview, dir)
		texsuite.shader_preview_set_open(&preview, quad[:], 2, 2)
		texsuite.shader_preview_prepare(&preview, ok_block)
		again := texsuite.shader_preview_render(&preview, ok_block, 1, 16)
		if again != nil do delete(again)
		texsuite.shader_preview_set_open(&preview, nil, 0, 0)
		texsuite.shader_preview_prepare(&preview, ok_block)
		texsuite.shader_preview_destroy(&preview)
	}

	empty_preview: texsuite.Shader_Preview
	texsuite.shader_preview_destroy(&empty_preview)
	texsuite.shader_preview_destroy(nil)
	testing.expect(t, texsuite.shader_preview_animates(nil) == false, "nil block animates false")
	testing.expect(t, texsuite.shader_preview_missing_count(nil) == 0, "nil preview missing count")
	testing.expect(t, len(texsuite.shader_preview_missing_at(nil, 0)) == 0, "nil preview missing at")
	ok, message := texsuite.shader_preview_prepare(nil, ok_block)
	testing.expectf(t, ok && len(message) == 0, "nil preview prepare failed: %s", message)
	texsuite.shader_preview_set_open(nil, quad[:], 2, 2)
	texsuite.shader_preview_set_shader_dir(nil, dir)
	nil_preview_render := texsuite.shader_preview_render(nil, ok_block, 0, 32)
	testing.expect(t, len(nil_preview_render) == 0, "nil preview render returns nil")
	nil_block_render := texsuite.shader_preview_render(&empty_preview, nil, 0, 32)
	testing.expect(t, len(nil_block_render) == 0, "nil block render returns nil")
}
