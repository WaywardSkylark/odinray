// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:image"
import "core:image/jpeg"
import "core:image/png"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import shapewindow "src:shapenodes/window"
import "src:shapenodes"

TEXTURE_FOLDER :: "tests_tmp_texture"

// Writes rows of RGB pixels as the file's ending says.
write_picture :: proc(t: ^testing.T, path: string, w, h: int, rgb: [][3]u8) {
	bytes := make([dynamic]u8, 0, len(rgb) * 3)
	for px in rgb do append(&bytes, px[0], px[1], px[2])
	img := image.Image{width = w, height = h, channels = 3, depth = 8, pixels = bytes}
	defer delete(img.pixels)
	out: [dynamic]u8
	defer delete(out)
	switch filepath.ext(path) {
	case ".png": testing.expect(t, png.save_to_buffer(&out, &img) == nil, "makes a png")
	case ".jpg": testing.expect(t, jpeg.save_to_buffer(&out, &img, quality = 100) == nil, "makes a jpg")
	case ".tga":
		// No footer, rows from the bottom: what most programs write.
		append(&out, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, u8(w), 0, u8(h), 0, 24, 0)
		for y := h - 1; y >= 0; y -= 1 do for px in rgb[y * w:][:w] do append(&out, px[2], px[1], px[0])
	}
	testing.expectf(t, os.write_entire_file(path, out[:]) == nil, "writes %s", path)
}

FOUR :: [4][3]u8{{250, 0, 0}, {0, 250, 0}, {0, 0, 250}, {250, 250, 0}}   // red green over blue yellow

@(test)
shapenodes_texture_reads_png_tga_and_jpg :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	os.make_directory(TEXTURE_FOLDER)
	defer os.remove_all(TEXTURE_FOLDER)
	four := FOUR
	for name in ([]string{"four.png", "four.tga", "even.jpg"}) {
		path, _ := filepath.join({TEXTURE_FOLDER, name}, context.temp_allocator)
		if name == "even.jpg" do four = {0 ..= 3 = {200, 100, 50}}   // a jpg blurs hard edges
		write_picture(t, path, 2, 2, four[:])
		tex, ok := shapenodes.texture_load(path)
		defer shapenodes.texture_destroy(&tex)
		testing.expectf(t, ok && tex.w == 2 && tex.h == 2, "reads %s", name)
		if ok do for px, i in tex.pixels do for c in 0 ..< 3 {
			got := int(px >> uint(16 - 8 * c) & 0xff)
			testing.expectf(t, abs(got - int(four[i][c])) <= 3, "%s pixel %d channel %d: %d, not %d", name, i, c, got, four[i][c])
		}
	}
	for text in ([]string{"", "not a picture", "\x89PNG\r\n\x1a\n"}) do for name in ([]string{"bad.png", "bad.tga", "bad.jpg"}) {
		path, _ := filepath.join({TEXTURE_FOLDER, name}, context.temp_allocator)
		_ = os.write_entire_file(path, text)
		_, ok := shapenodes.texture_load(path)
		testing.expectf(t, !ok, "%s with %q is no picture", name, text)
	}
}

@(test)
shapenodes_texture_path_in_the_graph_file :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	os.make_directory_all(TEXTURE_FOLDER + "/graphs/pics")
	os.make_directory(TEXTURE_FOLDER + "/graphs2")
	defer os.remove_all(TEXTURE_FOLDER)
	root, _ := filepath.abs(TEXTURE_FOLDER, context.temp_allocator)
	full :: proc(root, name: string) -> string { p, _ := filepath.join({root, name}, context.temp_allocator); return p }

	Case :: struct { texture, file, saved: string }
	for k in ([]Case{
		{full(root, "graphs/brick.png"), "graphs/a.json", "brick.png"},
		{full(root, "graphs/pics/brick wall.png"), "graphs/a.json", "pics/brick wall.png"},
		{full(root, "graphs/brick.png"), "graphs2/a.json", ""},   // beside or below only: else the full path
		{full(root, "brick.png"), "graphs/a.json", ""},
		{"D:\\textures\\brick.png", "graphs/a.json", ""},         // from another system
		{"", "graphs/a.json", ""},
	}) {
		g := shapenodes.graph_init()
		defer shapenodes.graph_destroy(&g)
		shapenodes.graph_set_texture(&g, k.texture)
		err: shapenodes.Error
		path := full(root, k.file)
		testing.expect(t, shapenodes.graph_save_file(&g, path, &err), shapenodes.err_text(&err))
		data, _ := os.read_entire_file(path, context.temp_allocator)
		escaped, _ := strings.replace_all(k.saved if k.saved != "" else k.texture, "\\", "\\\\", context.temp_allocator)
		if k.texture == "" do testing.expect_value(t, string(data), `{"version":1,"nodes":[],"edges":[]}`)   // as before
		else do expect_contains(t, string(data), strings.concatenate({`"texture":"`, escaped, `"`}, context.temp_allocator))
		back, ok := shapenodes.graph_load_file(path, &err)
		defer shapenodes.graph_destroy(&back)
		testing.expect(t, ok, shapenodes.err_text(&err))
		testing.expect_value(t, back.texture, k.texture)
	}
	err: shapenodes.Error
	_, ok := shapenodes.graph_from_json_text(`{"version":1,"nodes":[],"edges":[],"texture":3}`, &err)
	testing.expect(t, !ok && strings.contains(shapenodes.err_text(&err), "texture"), "a texture that is no text is refused")
}

// The front of a box one repeat wide and high, seen straight on: the picture the right way round. Two
// wide, it shows twice.
@(test)
shapenodes_texture_is_upright_and_repeats :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	pixels := [4]u32{0xff0000, 0x00ff00, 0x0000ff, 0xffff00}
	tex := shapenodes.Texture{pixels[:], 2, 2}
	W :: 200
	fb := make([]u32, W * W)
	defer delete(fb)
	for width in ([2]f64{1, 2}) {
		box := shape_compute_ok(t, "box", []TParam{pnum("width", width), pnum("height", 1), pnum("depth", 1)})
		defer shapenodes.shape_destroy(&box)
		shapewindow.render_shape_preview(fb, W, W, {0, 0, W, W}, box, 0, 0, context.allocator, tex)
		size := 176 / width   // the preview keeps 12 free around it
		columns := int(width) * 2
		for row in 0 ..< 2 do for col in 0 ..< columns {
			x := int(12 + (f64(col) + 0.5) * size / 2)
			y := int(100 - size / 2 + (f64(row) + 0.5) * size / 2)
			got, want := fb[y * W + x], pixels[row * 2 + col % 2]
			lit := got | got >> 1 | got >> 2 | got >> 3 | got >> 4 | got >> 5 | got >> 6 | got >> 7
			testing.expectf(t, lit & 0x010101 == want & 0x010101 && got != want, "width %v, row %d, column %d: %06x for %06x, darkened", width, row, col, got, want)
		}
	}
}

@(test)
shapenodes_app_texture_is_chosen_followed_and_undone :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	os.make_directory(TEXTURE_FOLDER)
	defer os.remove_all(TEXTURE_FOLDER)
	path :: TEXTURE_FOLDER + "/paint.png"
	red, blue := [1][3]u8{{250, 0, 0}}, [1][3]u8{{0, 0, 250}}
	write_picture(t, path, 1, 1, red[:])

	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	shapewindow.add_node(&s, "box")
	shapewindow.clear_selection(&s)
	app_settle_idle(t, &s, fb, 400, 600, 0)
	r, _ := shapewindow.node_preview_screen_rect(&s, "box-1")
	look :: proc(s: ^shapewindow.State, fb: []u32, now: f32) -> bool {
		return shape_frame(s, {mouse_x = 400, mouse_y = 600}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, now).redraw
	}
	middle :: proc(fb: []u32, x, y: int) -> [3]u32 { p := fb[y * shapewindow.WINDOW_W + x]; return {p >> 16, p >> 8 & 0xff, p & 0xff} }
	mx, my := r.x + r.w / 2, r.y + r.h / 2
	plain := middle(fb, mx, my)

	// Chosen through the button and the dialog: one undo step, a change, and the shape wears it.
	steps := len(s.history.entries)
	app_click_rect(t, &s, fb, shapewindow.TEXTURE_RECT, 1)
	kind, _, _ := shapewindow.dialog_request(&s)
	testing.expect_value(t, kind, shapewindow.Dialog_Kind.Open_Texture)
	shapewindow.dialog_result(&s, .Open_Texture, path, false, "")
	testing.expect_value(t, len(s.history.entries), steps + 1)
	testing.expect(t, s.dirty, "it counts as a change")
	look(&s, fb, 2); look(&s, fb, 2.1); look(&s, fb, 2.2)
	c := middle(fb, mx, my)
	testing.expectf(t, c.r > 60 && c.g == 0 && c.b == 0, "red, shaded: %v", c)
	testing.expect(t, !look(&s, fb, 2.3), "then nothing is drawn")

	// Painted over in another program: seen when it is looked at, once a second.
	write_picture(t, path, 1, 1, blue[:])
	s.texture_checked = {}   // a second later
	testing.expect(t, look(&s, fb, 3.2), "the new picture is drawn")
	c = middle(fb, mx, my)
	testing.expectf(t, c.r == 0 && c.b > 60, "blue, shaded: %v", c)
	look(&s, fb, 3.3)
	s.texture_checked = {}
	testing.expect(t, !look(&s, fb, 4.5), "the same file draws nothing")

	// Broken, then gone, then back: a message by its name, the plain colour, and the path stays.
	for state, i in ([3]string{"broken", "gone", "back"}) {
		now := 7 + f32(i) * 2
		switch state {
		case "broken": _ = os.write_entire_file(path, "x")
		case "gone":   _ = os.remove(path)
		case "back":   write_picture(t, path, 1, 1, red[:])
		}
		s.texture_checked = {}
		look(&s, fb, now); look(&s, fb, now + 0.1)
		c = middle(fb, mx, my)
		if state == "back" {
			testing.expect(t, !s.status_is_error && c.r > 60 && c.g == 0, "worn again")
		} else {
			testing.expect(t, s.status_is_error, state)
			expect_contains(t, shapewindow.status_string(&s), "paint.png", state)
			testing.expectf(t, c == plain, "%s: %v, plain is %v", state, c, plain)
		}
		testing.expect(t, strings.has_suffix(s.graph.texture, "paint.png"), "the path stays")
	}

	// None takes it off in one step; undo and redo go over it.
	steps = len(s.history.entries)
	app_click_rect(t, &s, fb, shapewindow.NO_TEXTURE_RECT, 20)
	testing.expect_value(t, s.graph.texture, "")
	testing.expect_value(t, len(s.history.entries), steps + 1)
	look(&s, fb, 21); look(&s, fb, 21.1)
	testing.expect_value(t, middle(fb, mx, my), plain)
	shapewindow.do_undo(&s)
	look(&s, fb, 22); look(&s, fb, 22.1)
	testing.expect(t, middle(fb, mx, my).g == 0, "undo puts it back")
	testing.expect_value(t, s.ctx.labels_cut, 0)
	shapewindow.dialog_result(&s, .Open_Texture, "", true, "")
	testing.expect(t, s.graph.texture != "", "a cancelled dialog changes nothing")
}
