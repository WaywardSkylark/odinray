// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:image"
import "core:image/jpeg"
import "core:image/png"
import "core:image/tga"
import "core:os"
import "core:testing"
import "src:texsuite"

SHADER_PREVIEW_BG :: [3]u8{24, 28, 36}
SHADER_PREVIEW_MAGENTA :: [3]u8{255, 0, 255}
SHADER_PREVIEW_CHECKER_DARK :: [3]u8{20, 20, 20}

shader_preview_pixel :: proc(pixels: []u8, width, x, y: int) -> [4]u8 {
	if width <= 0 || x < 0 || y < 0 do return [4]u8{}
	idx := (y * width + x) * 4
	if idx < 0 || idx + 3 >= len(pixels) do return [4]u8{}
	return [4]u8{pixels[idx], pixels[idx + 1], pixels[idx + 2], pixels[idx + 3]}
}

shader_preview_is_background :: proc(px: [4]u8) -> bool {
	return px[0] == SHADER_PREVIEW_BG[0] && px[1] == SHADER_PREVIEW_BG[1] && px[2] == SHADER_PREVIEW_BG[2]
}

shader_preview_expect_pixel :: proc(t: ^testing.T, pixels: []u8, width, x, y: int, want: [3]u8, what: string) {
	got := shader_preview_pixel(pixels, width, x, y)
	testing.expectf(t, got[0] == want[0] && got[1] == want[1] && got[2] == want[2] && got[3] == 255,
		"%s: pixel (%d,%d) got {%d,%d,%d,%d} want {%d,%d,%d,255}",
		what, x, y, got[0], got[1], got[2], got[3], want[0], want[1], want[2])
}

shader_preview_expect_pixel_near :: proc(t: ^testing.T, pixels: []u8, width, x, y: int, want: [3]u8, tol: int, what: string) {
	got := shader_preview_pixel(pixels, width, x, y)
	ok := got[3] == 255
	for c in 0 ..< 3 {
		diff := int(got[c]) - int(want[c])
		if diff < 0 do diff = -diff
		if diff > tol do ok = false
	}
	testing.expectf(t, ok, "%s: pixel (%d,%d) got {%d,%d,%d,%d} want {%d,%d,%d} tol %d",
		what, x, y, got[0], got[1], got[2], got[3], want[0], want[1], want[2], tol)
}

shader_preview_expect_all_opaque :: proc(t: ^testing.T, pixels: []u8, what: string) {
	bad := 0
	for i in 0 ..< len(pixels) / 4 {
		if pixels[i * 4 + 3] != 255 do bad += 1
	}
	testing.expectf(t, bad == 0, "%s: %d non-opaque pixels", what, bad)
}

shader_preview_render_panel :: proc(t: ^testing.T, p: ^texsuite.Shader_Preview, block: ^texsuite.Shader_Block, time: f32, panel: int, what: string) -> []u8 {
	pixels := texsuite.shader_preview_render(p, block, time, panel)
	want_len := panel * 2 * panel * 4
	if !testing.expectf(t, len(pixels) == want_len, "%s: render returned %d bytes, want %d", what, len(pixels), want_len) {
		if pixels != nil do delete(pixels)
		return nil
	}
	return pixels
}

shader_preview_expect_flat_solid :: proc(t: ^testing.T, pixels: []u8, panel: int, want: [3]u8, what: string) {
	width := panel * 2
	shader_preview_expect_pixel(t, pixels, width, 0, 0, want, what)
	shader_preview_expect_pixel(t, pixels, width, panel - 1, 0, want, what)
	shader_preview_expect_pixel(t, pixels, width, 0, panel - 1, want, what)
	shader_preview_expect_pixel(t, pixels, width, panel - 1, panel - 1, want, what)
	shader_preview_expect_pixel(t, pixels, width, panel / 2, panel / 2, want, what)
}

shader_preview_expect_flat_near_solid :: proc(t: ^testing.T, pixels: []u8, panel: int, want: [3]u8, tol: int, what: string) {
	width := panel * 2
	shader_preview_expect_pixel_near(t, pixels, width, 0, 0, want, tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, panel - 1, 0, want, tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, 0, panel - 1, want, tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, panel - 1, panel - 1, want, tol, what)
	shader_preview_expect_pixel_near(t, pixels, width, panel / 2, panel / 2, want, tol, what)
}

shader_preview_expect_flat_near_solid_at :: proc(t: ^testing.T, p: ^texsuite.Shader_Preview, block: ^texsuite.Shader_Block, time: f32, panel: int, want: [3]u8, tol: int, what: string) {
	pixels := shader_preview_render_panel(t, p, block, time, panel, what)
	if pixels == nil do return
	defer delete(pixels)
	shader_preview_expect_flat_near_solid(t, pixels, panel, want, tol, what)
}

shader_preview_expect_flat_solid_at :: proc(t: ^testing.T, p: ^texsuite.Shader_Preview, block: ^texsuite.Shader_Block, time: f32, panel: int, want: [3]u8, what: string) {
	pixels := shader_preview_render_panel(t, p, block, time, panel, what)
	if pixels == nil do return
	defer delete(pixels)
	shader_preview_expect_flat_solid(t, pixels, panel, want, what)
}

shader_preview_expect_flat_near :: proc(t: ^testing.T, pixels: []u8, panel, x, y: int, want: [3]u8, tol: int, what: string) {
	shader_preview_expect_pixel_near(t, pixels, panel * 2, x, y, want, tol, what)
}

shader_preview_expect_flat_near_at :: proc(t: ^testing.T, p: ^texsuite.Shader_Preview, block: ^texsuite.Shader_Block, time: f32, panel, x, y: int, want: [3]u8, tol: int, what: string) {
	pixels := shader_preview_render_panel(t, p, block, time, panel, what)
	if pixels == nil do return
	defer delete(pixels)
	shader_preview_expect_flat_near(t, pixels, panel, x, y, want, tol, what)
}

shader_preview_expect_checker_flat :: proc(t: ^testing.T, pixels: []u8, panel: int, what: string) {
	width := panel * 2
	mismatches := 0
	magenta_seen := false
	dark_seen := false
	for y in 0 ..< panel {
		for x in 0 ..< panel {
			px := shader_preview_pixel(pixels, width, x, y)
			cell_x := (x * 8) / panel
			cell_y := (y * 8) / panel
			if (cell_x + cell_y) % 2 == 0 {
				if px[0] == SHADER_PREVIEW_MAGENTA[0] && px[1] == SHADER_PREVIEW_MAGENTA[1] &&
					px[2] == SHADER_PREVIEW_MAGENTA[2] && px[3] == 255 {
					magenta_seen = true
				} else {
					mismatches += 1
				}
			} else {
				if px[0] == SHADER_PREVIEW_CHECKER_DARK[0] && px[1] == SHADER_PREVIEW_CHECKER_DARK[1] &&
					px[2] == SHADER_PREVIEW_CHECKER_DARK[2] && px[3] == 255 {
					dark_seen = true
				} else {
					mismatches += 1
				}
			}
		}
	}
	testing.expectf(t, mismatches == 0 && magenta_seen && dark_seen,
		"%s: checker mismatches=%d magenta=%v dark=%v", what, mismatches, magenta_seen, dark_seen)
}

shader_preview_flat_equal :: proc(a, b: []u8, panel: int) -> bool {
	width := panel * 2
	for y in 0 ..< panel {
		for x in 0 ..< panel {
			pa := shader_preview_pixel(a, width, x, y)
			pb := shader_preview_pixel(b, width, x, y)
			if pa != pb do return false
		}
	}
	return true
}

shader_preview_right_diff_count :: proc(a, b: []u8, panel: int) -> int {
	width := panel * 2
	diffs := 0
	for y in 0 ..< panel {
		for x in panel ..< width {
			pa := shader_preview_pixel(a, width, x, y)
			pb := shader_preview_pixel(b, width, x, y)
			if pa != pb do diffs += 1
		}
	}
	return diffs
}

shader_preview_flat_diff_count :: proc(a, b: []u8, panel: int) -> int {
	width := panel * 2
	diffs := 0
	for y in 0 ..< panel {
		for x in 0 ..< panel {
			pa := shader_preview_pixel(a, width, x, y)
			pb := shader_preview_pixel(b, width, x, y)
			if pa != pb do diffs += 1
		}
	}
	return diffs
}

shader_preview_expect_flat_changes :: proc(t: ^testing.T, p: ^texsuite.Shader_Preview, block: ^texsuite.Shader_Block, panel: int, t_a, t_b: f32, what: string) {
	a := shader_preview_render_panel(t, p, block, t_a, panel, what)
	if a == nil do return
	defer delete(a)
	b := shader_preview_render_panel(t, p, block, t_b, panel, what)
	if b == nil do return
	defer delete(b)
	diffs := shader_preview_flat_diff_count(a, b, panel)
	testing.expectf(t, diffs > 0, "%s: flat panel should change between t=%v and t=%v, diffs=%d", what, t_a, t_b, diffs)
}

shader_preview_expect_flat_static :: proc(t: ^testing.T, p: ^texsuite.Shader_Preview, block: ^texsuite.Shader_Block, panel: int, t_a, t_b: f32, what: string) {
	a := shader_preview_render_panel(t, p, block, t_a, panel, what)
	if a == nil do return
	defer delete(a)
	b := shader_preview_render_panel(t, p, block, t_b, panel, what)
	if b == nil do return
	defer delete(b)
	testing.expectf(t, shader_preview_flat_equal(a, b, panel), "%s: flat panel changed between t=%v and t=%v", what, t_a, t_b)
}

shader_preview_animates_for_directive :: proc(t: ^testing.T, directive: string, want: bool, what: string) {
	text := fmt.aprintf("t {{\n    {{\n        map $whiteimage\n        %s\n    }}\n}}\n", directive)
	defer delete(text)
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	block := texsuite.shader_file_shader_at(&file, 0)
	if !testing.expectf(t, block != nil, "%s: block exists", what) do return
	got := texsuite.shader_preview_animates(block)
	testing.expectf(t, got == want, "%s: animates got %v want %v", what, got, want)
}

shader_preview_write_png :: proc(path: string, pixels: []u8, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, len(pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], pixels)
	buf := make([dynamic]u8)
	defer delete(buf)
	if png.save_to_buffer(&buf, &img) != nil do return false
	return os.write_entire_file(path, buf[:]) == nil
}

shader_preview_write_tga :: proc(path: string, pixels: []u8, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, len(pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], pixels)
	buf := make([dynamic]u8)
	defer delete(buf)
	if tga.save_to_buffer(&buf, &img) != nil do return false
	return os.write_entire_file(path, buf[:]) == nil
}

shader_preview_write_jpeg :: proc(path: string, pixels: []u8, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, len(pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], pixels)
	buf := make([dynamic]u8)
	defer delete(buf)
	if jpeg.save_to_buffer(&buf, &img) != nil do return false
	return os.write_entire_file(path, buf[:]) == nil
}

shader_preview_write_solid_jpeg :: proc(path: string, r, g, b: u8, w, h: int) -> bool {
	pixels := shader_preview_solid_pixels(r, g, b, w, h)
	defer delete(pixels)
	return shader_preview_write_jpeg(path, pixels, w, h)
}

shader_preview_solid_pixels :: proc(r, g, b: u8, w, h: int) -> []u8 {
	pixels := make([]u8, w * h * 4)
	for i in 0 ..< w * h {
		pixels[i * 4] = r
		pixels[i * 4 + 1] = g
		pixels[i * 4 + 2] = b
		pixels[i * 4 + 3] = 255
	}
	return pixels
}

shader_preview_write_solid_png :: proc(path: string, r, g, b: u8, w, h: int) -> bool {
	pixels := shader_preview_solid_pixels(r, g, b, w, h)
	defer delete(pixels)
	return shader_preview_write_png(path, pixels, w, h)
}

shader_preview_write_solid_tga :: proc(path: string, r, g, b: u8, w, h: int) -> bool {
	pixels := shader_preview_solid_pixels(r, g, b, w, h)
	defer delete(pixels)
	return shader_preview_write_tga(path, pixels, w, h)
}

// 2x2 RGBA quadrants: red, green / blue, yellow.
shader_preview_open_quad_pixels :: proc() -> [16]u8 {
	return [16]u8{
		255, 0, 0, 255,
		0, 255, 0, 255,
		0, 0, 255, 255,
		255, 255, 0, 255,
	}
}

// 4x1 RGBA columns: red, green, blue, yellow.
shader_preview_open_stripe_pixels :: proc() -> [16]u8 {
	return [16]u8{
		255, 0, 0, 255,
		0, 255, 0, 255,
		0, 0, 255, 255,
		255, 255, 0, 255,
	}
}

shader_preview_open_pattern_pixels :: proc(w, h: int) -> []u8 {
	pixels := make([]u8, w * h * 4)
	for y in 0 ..< h {
		for x in 0 ..< w {
			i := (y * w + x) * 4
			pixels[i] = u8((x * 67 + y * 29 + 13) % 256)
			pixels[i + 1] = u8((x * 17 + y * 83 + 47) % 256)
			pixels[i + 2] = u8((x * 97 + y * 11 + 101) % 256)
			pixels[i + 3] = 255
		}
	}
	return pixels
}
