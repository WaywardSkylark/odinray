// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:testing"
import "src:texsuite"

shader_review_expect_quad_near :: proc(
	t: ^testing.T,
	p: ^texsuite.Shader_Preview,
	block: ^texsuite.Shader_Block,
	time: f32,
	colors: [4][3]u8,
	tol: int,
	what: string,
) {
	pixels := shader_preview_render_panel(t, p, block, time, 64, what)
	if pixels == nil do return
	defer delete(pixels)
	width := 128
	shader_preview_expect_pixel_near(t, pixels, width, 0, 0, colors[0], tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, 63, 0, colors[1], tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, 0, 63, colors[2], tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, 63, 63, colors[3], tol, what)
}

@(test)
shader_review_preview_rgb_and_alpha_generators_multiply_texture :: proc(t: ^testing.T) {
	open := [16]u8{
		255, 0, 0, 128,
		0, 255, 0, 255,
		0, 0, 255, 255,
		255, 255, 0, 255,
	}
	text := `textures/rgb_const_mul {
    {
        map $open
        rgbGen const ( 0.5 0.5 0.5 )
    }
}
textures/rgb_wave_mul {
    {
        map $open
        rgbGen wave sin 0 0.5 0 1
    }
}
textures/alpha_none_blend {
    {
        map $open
        rgbGen identity
        blendFunc blend
    }
}
textures/alpha_const_blend {
    {
        map $open
        rgbGen identity
        alphaGen const 0.5
        blendFunc blend
    }
}
textures/alpha_wave_blend {
    {
        map $open
        rgbGen identity
        alphaGen wave sin 0 0.5 0 1
        blendFunc blend
    }
}
textures/alpha_vertex_blend {
    {
        map $open
        rgbGen identity
        alphaGen vertex
        blendFunc blend
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	block0 := texsuite.shader_file_shader_at(&file, 0)
	block1 := texsuite.shader_file_shader_at(&file, 1)
	block2 := texsuite.shader_file_shader_at(&file, 2)
	block3 := texsuite.shader_file_shader_at(&file, 3)
	block4 := texsuite.shader_file_shader_at(&file, 4)
	block5 := texsuite.shader_file_shader_at(&file, 5)
	if !testing.expect(t, block0 != nil && block1 != nil && block2 != nil && block3 != nil && block4 != nil && block5 != nil, "generator multiply blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, open[:], 2, 2, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 6 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "generator block %d prepare failed: %s", i, message)
		testing.expectf(t, texsuite.shader_preview_missing_count(&preview) == 0, "generator block %d has no missing", i)
	}

	half_quad := [4][3]u8{{128, 0, 0}, {0, 128, 0}, {0, 0, 128}, {128, 128, 0}}
	shader_review_expect_quad_near(t, &preview, block0, 0, half_quad, 1, "rgbGen const multiplies texture RGB")
	shader_review_expect_quad_near(t, &preview, block1, 0, [4][3]u8{{0, 0, 0}, {0, 0, 0}, {0, 0, 0}, {0, 0, 0}}, 0, "rgbGen wave zero brightness")
	shader_review_expect_quad_near(t, &preview, block1, 0.25, half_quad, 1, "rgbGen wave 0.5 multiplies picture to half brightness")

	// Alpha generator multiplies texture alpha, while vertex keeps sampled alpha.
	shader_preview_expect_flat_near_at(t, &preview, block2, 0, 64, 0, 0, [3]u8{140, 14, 18}, 2, "no alphaGen keeps sampled alpha")
	shader_preview_expect_flat_near_at(t, &preview, block3, 0, 64, 0, 0, [3]u8{82, 21, 27}, 2, "alphaGen const multiplies sampled alpha")
	shader_preview_expect_flat_near_at(t, &preview, block4, 0, 64, 0, 0, [3]u8{24, 28, 36}, 1, "alphaGen wave zero alpha shows background")
	shader_preview_expect_flat_near_at(t, &preview, block4, 0.25, 64, 0, 0, [3]u8{82, 21, 27}, 2, "alphaGen wave 0.5 multiplies sampled alpha")
	shader_preview_expect_flat_near_at(t, &preview, block5, 0, 64, 0, 0, [3]u8{140, 14, 18}, 2, "alphaGen vertex keeps sampled alpha")
}

@(test)
shader_review_preview_lighting_diffuse_not_doubled :: proc(t: ^testing.T) {
	open := shader_preview_open_pattern_pixels(4, 4)
	defer delete(open)
	text := `textures/light_identity {
    {
        map $open
        rgbGen identity
    }
}
textures/light_diffuse {
    {
        map $open
        rgbGen lightingDiffuse
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	identity_block := texsuite.shader_file_shader_at(&file, 0)
	diffuse_block := texsuite.shader_file_shader_at(&file, 1)
	if !testing.expect(t, identity_block != nil && diffuse_block != nil, "lightingDiffuse blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, open[:], 4, 4, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 2 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "lighting block %d prepare failed: %s", i, message)
	}
	a := shader_preview_render_panel(t, &preview, identity_block, 0, 64, "lighting identity ball")
	if a == nil do return
	defer delete(a)
	b := shader_preview_render_panel(t, &preview, diffuse_block, 0, 64, "lighting diffuse ball")
	if b == nil do return
	defer delete(b)
	testing.expectf(t, shader_preview_right_diff_count(a, b, 64) == 0,
		"lightingDiffuse ball must be lit once exactly like identity")
	center := shader_preview_pixel(b, 128, 96, 32)
	testing.expect(t, !shader_preview_is_background(center), "lightingDiffuse ball center is visible")
}

@(test)
shader_review_preview_wave_shapes :: proc(t: ^testing.T) {
	text := `textures/wave_sin {
    {
        map $whiteimage
        rgbGen wave sin 0.5 0.5 0 1
    }
}
textures/wave_sawtooth {
    {
        map $whiteimage
        rgbGen wave sawtooth 0.5 0.5 0 1
    }
}
textures/wave_inverse {
    {
        map $whiteimage
        rgbGen wave inversesawtooth 0.5 0.5 0 1
    }
}
textures/wave_triangle {
    {
        map $whiteimage
        rgbGen wave triangle 0.5 0.5 0 1
    }
}
textures/wave_square {
    {
        map $whiteimage
        rgbGen wave square 0.5 0.5 0 1
    }
}
textures/wave_noise {
    {
        map $whiteimage
        rgbGen wave noise 0.5 0.5 0 1
    }
}
textures/wave_phase {
    {
        map $whiteimage
        rgbGen wave sin 0.5 0.5 0.25 1
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 7 {
		block := texsuite.shader_file_shader_at(&file, i)
		if !testing.expectf(t, block != nil, "wave block %d exists", i) do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "wave block %d prepare failed: %s", i, message)
	}
	sin_block := texsuite.shader_file_shader_at(&file, 0)
	saw_block := texsuite.shader_file_shader_at(&file, 1)
	inv_block := texsuite.shader_file_shader_at(&file, 2)
	tri_block := texsuite.shader_file_shader_at(&file, 3)
	sq_block := texsuite.shader_file_shader_at(&file, 4)
	noise_block := texsuite.shader_file_shader_at(&file, 5)
	phase_block := texsuite.shader_file_shader_at(&file, 6)
	if !testing.expect(t, sin_block != nil && saw_block != nil && inv_block != nil && tri_block != nil && sq_block != nil && noise_block != nil && phase_block != nil, "all wave blocks exist") do return

	// sin: 0 at phase 0, +1 at 0.25, 0 at 0.5, -1 at 0.75.
	shader_preview_expect_flat_near_at(t, &preview, sin_block, 0, 64, 32, 32, [3]u8{128, 128, 128}, 1, "sin t0")
	shader_preview_expect_flat_near_at(t, &preview, sin_block, 0.25, 64, 32, 32, [3]u8{255, 255, 255}, 1, "sin t0.25")
	shader_preview_expect_flat_near_at(t, &preview, sin_block, 0.5, 64, 32, 32, [3]u8{128, 128, 128}, 1, "sin t0.5")
	shader_preview_expect_flat_near_at(t, &preview, sin_block, 0.75, 64, 32, 32, [3]u8{0, 0, 0}, 1, "sin t0.75")
	// sawtooth rises 0 -> 1 across 0..1.
	shader_preview_expect_flat_near_at(t, &preview, saw_block, 0, 64, 32, 32, [3]u8{128, 128, 128}, 1, "sawtooth t0")
	shader_preview_expect_flat_near_at(t, &preview, saw_block, 0.25, 64, 32, 32, [3]u8{159, 159, 159}, 1, "sawtooth t0.25")
	shader_preview_expect_flat_near_at(t, &preview, saw_block, 0.5, 64, 32, 32, [3]u8{191, 191, 191}, 1, "sawtooth t0.5")
	shader_preview_expect_flat_near_at(t, &preview, saw_block, 0.75, 64, 32, 32, [3]u8{223, 223, 223}, 1, "sawtooth t0.75")
	// inverse sawtooth falls 1 -> 0.
	shader_preview_expect_flat_near_at(t, &preview, inv_block, 0, 64, 32, 32, [3]u8{255, 255, 255}, 1, "inverse sawtooth t0")
	shader_preview_expect_flat_near_at(t, &preview, inv_block, 0.25, 64, 32, 32, [3]u8{223, 223, 223}, 1, "inverse sawtooth t0.25")
	shader_preview_expect_flat_near_at(t, &preview, inv_block, 0.5, 64, 32, 32, [3]u8{191, 191, 191}, 1, "inverse sawtooth t0.5")
	shader_preview_expect_flat_near_at(t, &preview, inv_block, 0.75, 64, 32, 32, [3]u8{159, 159, 159}, 1, "inverse sawtooth t0.75")
	// triangle starts at 0, peaks +1 at 0.25, returns 0 at 0.5, -1 at 0.75.
	shader_preview_expect_flat_near_at(t, &preview, tri_block, 0, 64, 32, 32, [3]u8{128, 128, 128}, 1, "triangle t0")
	shader_preview_expect_flat_near_at(t, &preview, tri_block, 0.25, 64, 32, 32, [3]u8{255, 255, 255}, 1, "triangle t0.25")
	shader_preview_expect_flat_near_at(t, &preview, tri_block, 0.5, 64, 32, 32, [3]u8{128, 128, 128}, 1, "triangle t0.5")
	shader_preview_expect_flat_near_at(t, &preview, tri_block, 0.75, 64, 32, 32, [3]u8{0, 0, 0}, 1, "triangle t0.75")
	// square alternates -1/+1.
	shader_preview_expect_flat_near_at(t, &preview, sq_block, 0, 64, 32, 32, [3]u8{255, 255, 255}, 1, "square t0")
	shader_preview_expect_flat_near_at(t, &preview, sq_block, 0.25, 64, 32, 32, [3]u8{255, 255, 255}, 1, "square t0.25")
	shader_preview_expect_flat_near_at(t, &preview, sq_block, 0.5, 64, 32, 32, [3]u8{0, 0, 0}, 1, "square t0.5")
	shader_preview_expect_flat_near_at(t, &preview, sq_block, 0.75, 64, 32, 32, [3]u8{0, 0, 0}, 1, "square t0.75")
	// phase shifts sin by a quarter cycle: at t=0 it equals sin at t=0.25.
	shader_preview_expect_flat_near_at(t, &preview, phase_block, 0, 64, 32, 32, [3]u8{255, 255, 255}, 1, "phase sin t0")

	// noise is deterministic, grayscale, and black at its first negative extreme.
	shader_preview_expect_flat_solid_at(t, &preview, noise_block, 0, 64, [3]u8{0, 0, 0}, "noise t0 black")
	noise_a := shader_preview_render_panel(t, &preview, noise_block, 0.25, 64, "noise t0.25")
	if noise_a != nil {
		defer delete(noise_a)
		pa := shader_preview_pixel(noise_a, 128, 32, 32)
		testing.expect(t, pa[0] == pa[1] && pa[1] == pa[2], "noise is grayscale")
		testing.expect(t, pa[0] != 0, "noise changes from first bin")
		noise_b := shader_preview_render_panel(t, &preview, noise_block, 0.5, 64, "noise t0.5")
		if noise_b != nil {
			defer delete(noise_b)
			pb := shader_preview_pixel(noise_b, 128, 32, 32)
			testing.expect(t, pb[0] == pb[1] && pb[1] == pb[2], "noise at t0.5 is grayscale")
			testing.expect(t, pa[0] != pb[0] || pa[1] != pb[1] || pa[2] != pb[2], "noise differs across time bins")
		}
	}
}

@(test)
shader_review_preview_stretch_around_center_and_wave :: proc(t: ^testing.T) {
	stripe := shader_preview_open_stripe_pixels()
	text := `textures/stretch_center {
    {
        map $open
        tcMod stretch sin 2 0 0 1
    }
}
textures/stretch_wave {
    {
        map $open
        tcMod stretch triangle 0 1 0 1
    }
}
`
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	center_block := texsuite.shader_file_shader_at(&file, 0)
	wave_block := texsuite.shader_file_shader_at(&file, 1)
	if !testing.expect(t, center_block != nil && wave_block != nil, "stretch blocks exist") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, stripe[:], 4, 1, "")
	defer texsuite.shader_preview_destroy(&preview)
	for i in 0 ..< 2 {
		block := texsuite.shader_file_shader_at(&file, i)
		if block == nil do continue
		ok, message := texsuite.shader_preview_prepare(&preview, block)
		testing.expectf(t, ok && len(message) == 0, "stretch block %d prepare failed: %s", i, message)
	}
	red := [3]u8{255, 0, 0}
	green := [3]u8{0, 255, 0}
	blue := [3]u8{0, 0, 255}
	yellow := [3]u8{255, 255, 0}
	width := 128

	// scale=2 => inv=0.5, new_u=(u-0.5)*0.5+0.5; texture shifts toward the centre.
	center_pixels := shader_preview_render_panel(t, &preview, center_block, 0, 64, "stretch center")
	if center_pixels != nil {
		defer delete(center_pixels)
		shader_preview_expect_pixel(t, center_pixels, width, 0, 0, green, "stretch center x0 maps to green column")
		shader_preview_expect_pixel(t, center_pixels, width, 31, 0, green, "stretch center x31 maps to green column")
		shader_preview_expect_pixel(t, center_pixels, width, 32, 0, blue, "stretch center x32 maps to blue column")
		shader_preview_expect_pixel(t, center_pixels, width, 63, 0, blue, "stretch center x63 maps to blue column")
	}
	// triangle wave: t=0.25 wave=+1 -> scale=1 identity; t=0.75 wave=-1 mirrors UVs.
	t_quarter := shader_preview_render_panel(t, &preview, wave_block, 0.25, 64, "stretch wave quarter")
	if t_quarter != nil {
		defer delete(t_quarter)
		shader_preview_expect_pixel(t, t_quarter, width, 0, 0, red, "stretch wave +1 x0 red")
		shader_preview_expect_pixel(t, t_quarter, width, 63, 0, yellow, "stretch wave +1 x63 yellow")
	}
	t_three := shader_preview_render_panel(t, &preview, wave_block, 0.75, 64, "stretch wave three quarters")
	if t_three != nil {
		defer delete(t_three)
		shader_preview_expect_pixel(t, t_three, width, 0, 0, yellow, "stretch wave -1 x0 yellow")
		shader_preview_expect_pixel(t, t_three, width, 63, 0, red, "stretch wave -1 x63 red")
	}
}

@(test)
shader_review_preview_rotate_clockwise :: proc(t: ^testing.T) {
	quad := shader_preview_open_quad_pixels()
	file := texsuite.shader_file_parse("textures/rotate_cw {\n    {\n        map $open\n        tcMod rotate 90\n    }\n}\n")
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expect(t, block != nil, "rotate block exists") do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, quad[:], 2, 2, "")
	defer texsuite.shader_preview_destroy(&preview)
	ok, message := texsuite.shader_preview_prepare(&preview, block)
	testing.expectf(t, ok && len(message) == 0, "rotate prepare failed: %s", message)
	rotated := shader_preview_render_panel(t, &preview, block, 1, 64, "rotate 90 clockwise")
	if rotated == nil do return
	defer delete(rotated)
	width := 128
	red := [3]u8{255, 0, 0}
	green := [3]u8{0, 255, 0}
	blue := [3]u8{0, 0, 255}
	yellow := [3]u8{255, 255, 0}
	shader_preview_expect_pixel(t, rotated, width, 0, 0, blue, "rotate 90 top-left becomes bottom-left blue")
	shader_preview_expect_pixel(t, rotated, width, 63, 0, red, "rotate 90 top-left red content moves to top-right")
	shader_preview_expect_pixel(t, rotated, width, 0, 63, yellow, "rotate 90 bottom-right moves to bottom-left")
	shader_preview_expect_pixel(t, rotated, width, 63, 63, green, "rotate 90 top-right moves to bottom-right")
}

@(test)
shader_review_picture_paths_parent_precedence_extensions_and_jpeg :: proc(t: ^testing.T) {
	base := suite_temp_dir("shader_review_paths")
	defer suite_temp_cleanup(base)
	scripts := fmt.aprintf("%s/scripts", base)
	defer delete(scripts)
	tex_dir := fmt.aprintf("%s/textures/my", base)
	defer delete(tex_dir)
	beside_dir := fmt.aprintf("%s/textures/my", scripts)
	defer delete(beside_dir)
	_ = os.make_directory_all(tex_dir)
	_ = os.make_directory_all(beside_dir)

	tile_tga := fmt.aprintf("%s/tile.tga", tex_dir)
	defer delete(tile_tga)
	beside_parent := fmt.aprintf("%s/beside.tga", tex_dir)
	defer delete(beside_parent)
	beside_script := fmt.aprintf("%s/beside.png", beside_dir)
	defer delete(beside_script)
	replaced_jpg := fmt.aprintf("%s/replaced.jpg", tex_dir)
	defer delete(replaced_jpg)
	only_png := fmt.aprintf("%s/only_png.png", tex_dir)
	defer delete(only_png)
	only_jpg := fmt.aprintf("%s/only_jpg.jpg", tex_dir)
	defer delete(only_jpg)
	broken_jpg := fmt.aprintf("%s/broken.jpg", tex_dir)
	defer delete(broken_jpg)

	if !testing.expect(t, shader_preview_write_solid_tga(tile_tga, 50, 120, 200, 8, 8), "write parent tga") do return
	if !testing.expect(t, shader_preview_write_solid_tga(beside_parent, 10, 20, 30, 8, 8), "write parent beside tga") do return
	if !testing.expect(t, shader_preview_write_solid_png(beside_script, 220, 40, 160, 8, 8), "write beside png") do return
	if !testing.expect(t, shader_preview_write_solid_jpeg(replaced_jpg, 200, 120, 60, 16, 16), "write replaced jpg") do return
	if !testing.expect(t, shader_preview_write_solid_png(only_png, 40, 180, 90, 8, 8), "write only png") do return
	if !testing.expect(t, shader_preview_write_solid_jpeg(only_jpg, 120, 160, 200, 16, 16), "write only jpg") do return
	if !testing.expect(t, suite_write_text(broken_jpg, "not a jpeg"), "write broken jpg") do return

	shader_path := fmt.aprintf("%s/x.shader", scripts)
	defer delete(shader_path)
	shader_text := `textures/parent_tile {
    {
        map textures/my/tile
    }
}
textures/beside_tile {
    {
        map textures/my/beside
    }
}
textures/replaced_jpg {
    {
        map textures/my/replaced.tga
    }
}
textures/only_png {
    {
        map textures/my/only_png.tga
    }
}
textures/only_jpg {
    {
        map textures/my/only_jpg
    }
}
textures/missing_tile {
    {
        map textures/my/missing_tile.tga
    }
}
textures/broken_jpg {
    {
        map textures/my/broken.jpg
    }
}
`
	if !testing.expect(t, suite_write_text(shader_path, shader_text), "write layout shader") do return
	file, read_ok, read_message := texsuite.shader_file_read(shader_path)
	defer texsuite.shader_file_destroy(&file)
	if !testing.expectf(t, read_ok && len(read_message) == 0, "read layout shader failed: %s", read_message) do return
	preview: texsuite.Shader_Preview
	texsuite.shader_preview_init(&preview, nil, 0, 0, scripts)
	defer texsuite.shader_preview_destroy(&preview)

	parent_block := texsuite.shader_file_shader_at(&file, 0)
	beside_block := texsuite.shader_file_shader_at(&file, 1)
	replaced_block := texsuite.shader_file_shader_at(&file, 2)
	only_png_block := texsuite.shader_file_shader_at(&file, 3)
	only_jpg_block := texsuite.shader_file_shader_at(&file, 4)
	missing_block := texsuite.shader_file_shader_at(&file, 5)
	broken_block := texsuite.shader_file_shader_at(&file, 6)
	if !testing.expect(t, parent_block != nil && beside_block != nil && replaced_block != nil && only_png_block != nil && only_jpg_block != nil && missing_block != nil && broken_block != nil, "layout blocks exist") do return

	ok, message := texsuite.shader_preview_prepare(&preview, parent_block)
	testing.expectf(t, ok && len(message) == 0, "parent prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "parent texture found above shader dir")
	shader_preview_expect_flat_solid_at(t, &preview, parent_block, 0, 64, [3]u8{50, 120, 200}, "parent texture pixels")

	ok, message = texsuite.shader_preview_prepare(&preview, beside_block)
	testing.expectf(t, ok && len(message) == 0, "beside prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "beside texture found")
	shader_preview_expect_flat_solid_at(t, &preview, beside_block, 0, 64, [3]u8{220, 40, 160}, "beside shader file beats parent")

	ok, message = texsuite.shader_preview_prepare(&preview, replaced_block)
	testing.expectf(t, ok && len(message) == 0, "extension replacement prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, ".tga token resolves .jpg replacement")
	shader_preview_expect_flat_near_solid_at(t, &preview, replaced_block, 0, 64, [3]u8{200, 120, 60}, 25, "jpg extension replacement pixels")

	ok, message = texsuite.shader_preview_prepare(&preview, only_png_block)
	testing.expectf(t, ok && len(message) == 0, "png replacement prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, ".tga token resolves .png replacement")
	shader_preview_expect_flat_solid_at(t, &preview, only_png_block, 0, 64, [3]u8{40, 180, 90}, "png extension replacement pixels")

	ok, message = texsuite.shader_preview_prepare(&preview, only_jpg_block)
	testing.expectf(t, ok && len(message) == 0, "extensionless jpg prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 0, "extensionless token tries .jpg")
	shader_preview_expect_flat_near_solid_at(t, &preview, only_jpg_block, 0, 64, [3]u8{120, 160, 200}, 25, "jpg support samples in preview")

	ok, message = texsuite.shader_preview_prepare(&preview, missing_block)
	testing.expectf(t, ok && len(message) == 0, "missing prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 1, "missing texture recorded")
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 0) == "textures/my/missing_tile.tga",
		"missing token keeps original name")
	missing_pixels := shader_preview_render_panel(t, &preview, missing_block, 0, 64, "missing token checker")
	if missing_pixels != nil {
		defer delete(missing_pixels)
		shader_preview_expect_checker_flat(t, missing_pixels, 64, "missing texture renders checker")
	}

	ok, message = texsuite.shader_preview_prepare(&preview, broken_block)
	testing.expectf(t, ok && len(message) == 0, "broken jpg prepare failed: %s", message)
	testing.expect(t, texsuite.shader_preview_missing_count(&preview) == 1, "broken jpg recorded missing")
	testing.expect(t, texsuite.shader_preview_missing_at(&preview, 0) == "textures/my/broken.jpg",
		"broken jpg missing token exact")
	broken_pixels := shader_preview_render_panel(t, &preview, broken_block, 0, 64, "broken jpg checker")
	if broken_pixels != nil {
		defer delete(broken_pixels)
		shader_preview_expect_checker_flat(t, broken_pixels, 64, "broken jpg renders checker")
	}
}
