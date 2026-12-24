// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:math"
import "core:os"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"
import "src:ui"

shader_app_rect_center :: proc(r: ui.Rect) -> (x, y: int) {
	return r.x + r.w / 2, r.y + r.h / 2
}

shader_app_frame :: proc(s: ^suitewindow.State, fb: []u32, input: suitewindow.Input, now: f32) -> bool {
	return suitewindow.frame(s, input, fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, now)
}

shader_app_neutral :: proc(s: ^suitewindow.State, fb: []u32, now: f32) -> bool {
	return shader_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10}, now)
}

shader_app_click_at :: proc(s: ^suitewindow.State, fb: []u32, x, y: int, now: f32) -> bool {
	mx := f32(x) + 0.5
	my := f32(y) + 0.5
	first := shader_app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, pressed = true, held = true}, now)
	second := shader_app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, released = true}, now)
	return first || second
}

shader_app_click_rect :: proc(s: ^suitewindow.State, fb: []u32, r: ui.Rect, now: f32) -> bool {
	x, y := shader_app_rect_center(r)
	return shader_app_click_at(s, fb, x, y, now)
}

shader_app_text_input :: proc(text: string) -> suitewindow.Input {
	input := suitewindow.Input{mouse_x = -10, mouse_y = -10}
	n := min(len(text), len(input.text))
	for i in 0 ..< n do input.text[i] = text[i]
	input.text_len = n
	return input
}

shader_app_type_text_frames :: proc(s: ^suitewindow.State, fb: []u32, text: string, now: f32) {
	idx := 0
	for idx < len(text) {
		n := min(len(text) - idx, len(suitewindow.Input{}.text))
		inp := suitewindow.Input{mouse_x = -10, mouse_y = -10}
		for i in 0 ..< n do inp.text[i] = text[idx + i]
		inp.text_len = n
		_ = shader_app_frame(s, fb, inp, now)
		idx += n
	}
}

shader_app_type_field_pending :: proc(s: ^suitewindow.State, fb: []u32, field: ui.Rect, text: string, now: f32) {
	_ = shader_app_click_rect(s, fb, field, now)
	if len(text) == 0 {
		_ = shader_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, backspace = true}, now)
	} else {
		shader_app_type_text_frames(s, fb, text, now)
	}
}

shader_app_type_field :: proc(s: ^suitewindow.State, fb: []u32, field: ui.Rect, text: string, now: f32) {
	shader_app_type_field_pending(s, fb, field, text, now)
	_ = shader_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, enter = true}, now)
}

shader_app_clear_field_frames :: proc(s: ^suitewindow.State, fb: []u32, field: ui.Rect, now: f32) {
	_ = shader_app_click_rect(s, fb, field, now)
	_ = shader_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, backspace = true}, now)
}

shader_app_field_text :: proc(s: ^suitewindow.State, id: int) -> string {
	switch id {
	case suitewindow.ID_SHADER_NAME:
		return string(s.shader_name_buf[:s.shader_name_len])
	case suitewindow.ID_SHADER_EDITORIMAGE:
		return string(s.shader_editorimage_buf[:s.shader_editorimage_len])
	case suitewindow.ID_SHADER_MAP_PATH:
		return string(s.shader_map_path_buf[:s.shader_map_path_len])
	case suitewindow.ID_SHADER_MAP_FRAMES:
		return string(s.shader_frames_buf[:s.shader_frames_len])
	case suitewindow.ID_SHADER_BLEND_SRC:
		return string(s.shader_blend_src_buf[:s.shader_blend_src_len])
	case suitewindow.ID_SHADER_BLEND_DST:
		return string(s.shader_blend_dst_buf[:s.shader_blend_dst_len])
	}
	return ""
}

shader_app_click_dropdown :: proc(s: ^suitewindow.State, fb: []u32, button: ui.Rect, row: int, now: f32) {
	_ = shader_app_click_rect(s, fb, button, now)
	row_x := button.x + button.w / 2
	row_y := button.y + button.h + row * ui.ROW_H + ui.ROW_H / 2
	_ = shader_app_click_at(s, fb, row_x, row_y, now)
	_ = shader_app_neutral(s, fb, now)
}

shader_app_click_list_row :: proc(s: ^suitewindow.State, fb: []u32, list: ui.Rect, row, row_h: int, now: f32) -> bool {
	x := list.x + list.w / 2
	y := list.y + 2 + row * row_h + row_h / 2
	return shader_app_click_at(s, fb, x, y, now)
}

shader_app_pixels_equal :: proc(a, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		if a[i] != b[i] do return false
	}
	return true
}

shader_app_copy_pixels :: proc(pixels: []u8) -> []u8 {
	out := make([]u8, len(pixels))
	copy(out, pixels)
	return out
}

shader_app_expect_file_matches_state :: proc(t: ^testing.T, s: ^suitewindow.State, path, what: string) {
	loaded, ok, message := texsuite.shader_file_read(path)
	defer texsuite.shader_file_destroy(&loaded)
	if !testing.expectf(t, ok && len(message) == 0, "%s: could not read saved file: %s", what, message) do return
	want := texsuite.shader_file_to_string(&s.shader_file)
	defer delete(want)
	shader_expect_text(t, &loaded, want, what)
}

shader_app_expect_preview_matches_cached :: proc(t: ^testing.T, s: ^suitewindow.State, what: string) {
	panel := s.shader_preview_panel
	if !testing.expectf(t, panel > 0 && s.shader_preview_pixels != nil && len(s.shader_preview_pixels) >= panel * 2 * panel * 4, "%s: preview pixels missing", what) do return
	w := s.doc.width
	h := s.doc.height
	if !testing.expectf(t, w > 0 && h > 0 && len(s.cached) >= w * h * 4, "%s: document cache missing", what) do return
	coords := [4][2]int{{0, 0}, {panel / 2, panel / 2}, {panel - 1, panel - 1}, {panel / 4, (panel * 3) / 4}}
	for c in coords {
		x := c[0]
		y := c[1]
		u := (f32(x) + 0.5) / f32(panel)
		v := (f32(y) + 0.5) / f32(panel)
		ix := int(math.floor(u * f32(w)))
		iy := int(math.floor(v * f32(h)))
		if ix < 0 do ix = 0
		if ix >= w do ix = w - 1
		if iy < 0 do iy = 0
		if iy >= h do iy = h - 1
		pp := shader_preview_pixel(s.shader_preview_pixels, panel * 2, x, y)
		ci := (iy * w + ix) * 4
		testing.expectf(t, pp[0] == s.cached[ci] && pp[1] == s.cached[ci + 1] && pp[2] == s.cached[ci + 2],
			"%s: preview flat (%d,%d) got {%d,%d,%d}, cached {%d,%d,%d}",
			what, x, y, pp[0], pp[1], pp[2], s.cached[ci], s.cached[ci + 1], s.cached[ci + 2])
	}
}

shader_app_write_artifacts_if_requested :: proc(t: ^testing.T) {
	shots := os.get_env("TEXSUITE_SHADER_SHOTS", context.allocator)
	defer delete(shots)
	if len(shots) == 0 do return
	_ = os.make_directory_all(shots)
	if !testing.expectf(t, os.is_dir(shots), "could not create TEXSUITE_SHADER_SHOTS directory %s", shots) do return
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	now: f32 = 0
	_ = shader_app_click_rect(&s, fb, suitewindow.TOP_SHADER_MODE_RECT, now)
	_ = suitewindow.shader_set_map_ui_kind(&s, 5)
	_ = suitewindow.shader_add_tcmod(&s, .Scroll)
	_ = suitewindow.shader_apply_tcmod_param(&s, 0, 0.2, .Discrete)
	_ = suitewindow.shader_apply_tcmod_param(&s, 1, 0.1, .Discrete)
	_ = suitewindow.shader_add_tcmod(&s, .Rotate)
	_ = suitewindow.shader_apply_tcmod_param(&s, 2, 30, .Discrete)
	_ = shader_app_neutral(&s, fb, now)
	now += 0.3
	_ = shader_app_neutral(&s, fb, now)
	now += 0.3
	_ = shader_app_neutral(&s, fb, now)
	panel := s.shader_preview_panel
	pw := panel * 2
	ph := panel
	if !testing.expect(t, s.shader_preview_pixels != nil && len(s.shader_preview_pixels) == pw * ph * 4, "shader preview pixels are not ready for artifact") do return
	img := image.Image{width = pw, height = ph, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, len(s.shader_preview_pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], s.shader_preview_pixels)
	buf := make([dynamic]u8)
	defer delete(buf)
	if !testing.expectf(t, png.save_to_buffer(&buf, &img) == nil, "could not encode shader preview PNG") do return
	out_path := fmt.aprintf("%s/shader-preview.png", shots)
	defer delete(out_path)
	testing.expectf(t, os.write_entire_file(out_path, buf[:]) == nil, "could not write shader preview artifact")
}
