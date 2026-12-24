// SPDX-License-Identifier: GPL-2.0-or-later
// Large textures: partial redraws, undo that keeps only what changed, zoom below 1x, and alpha.
package tests

import "core:fmt"
import "core:hash/xxhash"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import "src:texsuite"
import suitewindow "src:texsuite/window"

// The kept picture, brought up to date, against one drawn whole.
@(private = "file")
same_as_whole :: proc(r: ^texsuite.Renderer, doc: ^texsuite.Document) -> bool {
	texsuite.render_update(r, doc, doc.width, doc.height)
	whole := texsuite.render(doc)
	defer delete(whole)
	return slice.equal(r.out, whole)
}

@(private = "file")
noise_paint :: proc(layer: ^texsuite.Layer) {
	for &b in layer.pixels do b = u8(rand.uint32())
}

@(test)
suite_partial_redraw_is_the_whole_picture_for_every_kind_and_blend :: proc(t: ^testing.T) {
	SIZES := [2][2]int{{64, 40}, {37, 50}}   // the second does not divide into whole tiles
	for kind in texsuite.Layer_Kind do for blend in texsuite.Blend_Mode {
		size := SIZES[(int(kind) + int(blend)) % 2]
		w, h := size.x, size.y
		doc := texsuite.doc_init(w, h, 11)
		defer texsuite.doc_destroy(&doc)
		r: texsuite.Renderer
		defer texsuite.renderer_destroy(&r)
		texsuite.doc_add_layer(&doc, .Noise)
		texsuite.doc_add_layer(&doc, .Paint)
		texsuite.doc_add_layer(&doc, kind)
		texsuite.doc_add_layer(&doc, .Edge_Wear)   // looks at its neighbours, above the one under test
		doc.layers[2].blend = blend
		doc.see_through = kind == .Paint
		paint := &doc.layers[1]
		testing.expectf(t, same_as_whole(&r, &doc), "%v %v %v: first", size, kind, blend)
		// In the middle, on both seams, and a line across a seam.
		texsuite.brush_stamp(paint, w, h, 20, 20, 5, {250, 10, 10})
		testing.expectf(t, same_as_whole(&r, &doc), "%v %v %v: a dab", size, kind, blend)
		texsuite.brush_stamp(paint, w, h, 0, 0, 6, {10, 250, 10})
		testing.expectf(t, same_as_whole(&r, &doc), "%v %v %v: on the seams", size, kind, blend)
		texsuite.brush_line(paint, w, h, w - 4, 5, 6, h - 3, 3, {10, 10, 250})
		testing.expectf(t, same_as_whole(&r, &doc), "%v %v %v: a line", size, kind, blend)
		texsuite.brush_line(paint, w, h, 18, 18, 24, 22, 4, {}, erase = true)
		testing.expectf(t, same_as_whole(&r, &doc), "%v %v %v: erased", size, kind, blend)
		texsuite.flood_fill(paint, w, h, 30, 2, {90, 90, 20})
		testing.expectf(t, same_as_whole(&r, &doc), "%v %v %v: filled", size, kind, blend)
	}
}

@(test)
suite_partial_redraw_survives_any_row_of_edits :: proc(t: ^testing.T) {
	rand.reset(20)
	for round in 0 ..< 12 {
		doc := suite_build_rich_doc(round % 3 == 0, u64(round))
		defer texsuite.doc_destroy(&doc)
		texsuite.doc_add_layer(&doc, .Corrosion)
		texsuite.doc_add_layer(&doc, .Details)
		history := texsuite.history_init()
		defer texsuite.history_destroy(&history)
		r: texsuite.Renderer
		defer texsuite.renderer_destroy(&r)
		for edit in 0 ..< 25 {
			what := rand.int_max(9)
			n := len(doc.layers)
			at := rand.int_max(n) if n > 0 else 0
			if what < 8 do texsuite.history_push(&history, &doc)
			switch what {
			case 0, 1, 2:
				p := texsuite.doc_ensure_paint(&doc)
				if p >= 0 do texsuite.brush_line(&doc.layers[p], doc.width, doc.height, rand.int_max(64), rand.int_max(64), rand.int_max(64), rand.int_max(64), 1 + rand.int_max(9), {u8(edit * 9), 40, 200}, what == 2)
			case 3: texsuite.doc_add_layer(&doc, rand.choice_enum(texsuite.Layer_Kind))
			case 4: if n > 1 do texsuite.doc_remove_layer(&doc, at)
			case 5: if n > 1 do texsuite.doc_move_layer(&doc, at, 1 if at == 0 else -1)
			case 6: if n > 0 do doc.layers[at].on = !doc.layers[at].on
			case 7: if n > 0 do doc.layers[at].strength, doc.layers[at].scale = rand.float32(), 1 + rand.float32() * 9
			case 8: _ = texsuite.history_undo(&history, &doc) if rand.int_max(3) > 0 else texsuite.history_redo(&history, &doc)
			}
			// Now and then it is given no time at all, and the next edit comes before it is done.
			if rand.int_max(3) == 0 {
				for _ in 0 ..< 4 do texsuite.render_update(&r, &doc, doc.width, doc.height, time.Nanosecond)
				continue
			}
			if !testing.expectf(t, same_as_whole(&r, &doc), "round %d, edit %d (%d)", round, edit, what) do return
		}
		testing.expect(t, same_as_whole(&r, &doc))
	}
}

@(private = "file")
build_every_kind :: proc(rust: bool) -> texsuite.Document {
	doc := texsuite.doc_init(64, 64, 9)
	n := 0
	for kind in texsuite.Layer_Kind {
		if kind == .Corrosion && !rust do continue
		i := texsuite.doc_add_layer(&doc, kind)
		l := &doc.layers[i]
		l.blend = texsuite.Blend_Mode(n % len(texsuite.Blend_Mode))
		l.strength = 0.8
		if kind == .Paint do for y in 0 ..< 64 do for x in 0 ..< 64 {
			p := l.pixels[(y * 64 + x) * 4:]
			p[0], p[1], p[2], p[3] = u8(x * 4), u8(y * 4), 90, u8((x ~ y) * 4)
		}
		n += 1
	}
	for kind in texsuite.Details_Kind {
		i := texsuite.doc_add_layer(&doc, .Details)
		doc.layers[i].detail_kind = kind
	}
	return doc
}

// Files are only as good as the pictures they give back: the same bytes on every system, and in
// later versions. The sums without rust were made with the first renderer, which drew only whole pictures.
@(test)
suite_every_kind_draws_the_stored_picture :: proc(t: ^testing.T) {
	want := [2][3]u64{{0x8a06154782136c1a, 0x8d524d175127bf75, 0xf7071d1ad9371367}, {0xf04dbea3ce323109, 0xe39ba364dc4e40de, 0x2011cb5374b2262c}}
	for rust in ([]bool{false, true}) {
		doc := build_every_kind(rust)
		defer texsuite.doc_destroy(&doc)
		for size, i in ([3]int{64, 48, 200}) {
			pixels, _ := texsuite.render_at(&doc, size, size)
			defer delete(pixels)
			got := u64(xxhash.XXH3_64(pixels))
			testing.expectf(t, got == want[int(rust)][i], "rust %v, at %d the picture is %#x", rust, size, got)
		}
	}
}

@(test)
suite_undo_keeps_only_what_changed :: proc(t: ^testing.T) {
	SIZE :: 1024
	doc := texsuite.doc_init(SIZE, SIZE, 3)
	defer texsuite.doc_destroy(&doc)
	for _ in 0 ..< 3 do texsuite.doc_add_layer(&doc, .Paint)
	history := texsuite.history_init()
	defer texsuite.history_destroy(&history)
	states: [6]texsuite.Document
	defer for &s in states do texsuite.doc_destroy(&s)
	edit :: proc(doc: ^texsuite.Document, i: int) {
		switch i {
		case 0: texsuite.brush_line(&doc.layers[0], SIZE, SIZE, 1000, 10, 40, 60, 16, {200, 1, 2})
		case 1: texsuite.brush_stamp(&doc.layers[2], SIZE, SIZE, 500, 500, 16, {}, true)
		case 2: texsuite.doc_move_layer(doc, 0, 2)
		case 3: texsuite.brush_stamp(&doc.layers[2], SIZE, SIZE, 20, 20, 9, {5, 6, 7})
		case 4: texsuite.doc_remove_layer(doc, 2)
		}
	}
	states[0] = texsuite.doc_clone(&doc)
	for i in 0 ..< 5 {
		texsuite.history_push(&history, &doc)
		edit(&doc, i)
		states[i + 1] = texsuite.doc_clone(&doc)
		if i == 4 do testing.expectf(t, texsuite.history_bytes(&history) < 256 << 10, "four small changes hold %d bytes", texsuite.history_bytes(&history))
	}
	for _ in 0 ..< 2 {
		for i := 4; i >= 0; i -= 1 {
			testing.expect(t, texsuite.history_undo(&history, &doc))
			testing.expectf(t, suitewindow.doc_equal(&doc, &states[i]), "undo to %d", i)
		}
		testing.expect(t, !texsuite.history_undo(&history, &doc))
		for i in 1 ..= 5 {
			testing.expect(t, texsuite.history_redo(&history, &doc))
			testing.expectf(t, suitewindow.doc_equal(&doc, &states[i]), "redo to %d", i)
		}
		testing.expect(t, !texsuite.history_redo(&history, &doc))
	}
}

@(test)
suite_undo_drops_the_oldest_when_it_holds_too_much :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(128, 128, 3)
	defer texsuite.doc_destroy(&doc)
	texsuite.doc_add_layer(&doc, .Paint)
	history := texsuite.history_init(bytes = 300 << 10)   // four whole layers of 64 KB, and some
	defer texsuite.history_destroy(&history)
	for i in 1 ..= 12 {
		texsuite.history_push(&history, &doc)
		slice.fill(doc.layers[0].pixels, u8(i))
		testing.expect(t, texsuite.history_bytes(&history) <= 300 << 10)
	}
	testing.expect_value(t, texsuite.history_undo_count(&history), 5)
	for i := 11; i >= 7; i -= 1 {
		testing.expect(t, texsuite.history_undo(&history, &doc))
		testing.expect_value(t, doc.layers[0].pixels[77], u8(i))
	}
	testing.expect(t, !texsuite.history_undo(&history, &doc))

	small := texsuite.history_init(bytes = 1)
	defer texsuite.history_destroy(&small)
	for i in 20 ..< 23 {
		texsuite.history_push(&small, &doc)
		slice.fill(doc.layers[0].pixels, u8(i))
	}
	testing.expect(t, texsuite.history_undo(&small, &doc) && doc.layers[0].pixels[0] == 21, "the last step always stays")
	testing.expect(t, !texsuite.history_can_undo(&small))
}

@(test)
suite_paints_the_pixel_under_the_pointer_below_1x :: proc(t: ^testing.T) {
	b := new(suitewindow.State)
	defer free(b)
	b^ = suitewindow.state_init()
	defer suitewindow.state_destroy(b)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	step :: proc(s: ^suitewindow.State, fb: []u32, input: suitewindow.Input) {
		suitewindow.frame(s, input, fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, 0)
	}
	for c in ([][3]int{{1024, 1024, -4}, {512, 512, -2}, {700, 300, -2}, {1023, 20, -4}, {256, 256, 1}, {64, 64, 6}}) {
		suitewindow.create_new_document(b, c[0], c[1])
		testing.expectf(t, b.zoom == c[2], "%v: Fit chose %d", c, b.zoom)
		for len(b.doc.layers) > 1 do texsuite.doc_remove_layer(&b.doc, 1)
		texsuite.doc_add_layer(&b.doc, .Paint)
		b.selected_layer, b.brush_size, b.tool = 1, 1, .Brush
		b.current_colour = {255, 0, 0}
		ox, oy := suitewindow.canvas_origin(b)
		side := max(b.zoom, 1)
		for at in ([][2]int{{0, 0}, {7, 3}, {suitewindow.zoomed(c[0], b.zoom) / side - 1, suitewindow.zoomed(c[1], b.zoom) / side - 1}}) {
			mx, my := f32(ox + at.x * side) + 0.5, f32(oy + at.y * side) + 0.5
			step(b, fb, {mouse_x = mx, mouse_y = my, pressed = true, held = true})
			step(b, fb, {mouse_x = mx, mouse_y = my, released = true})
			texels := max(-b.zoom, 1)   // of the texture, to one of the screen
			found := 0
			for y in 0 ..< c[1] do for x in 0 ..< c[0] {
				if b.doc.layers[1].pixels[(y * c[0] + x) * 4 + 3] == 0 do continue
				found += 1
				inside := x / texels == at.x && y / texels == at.y
				testing.expectf(t, inside, "%v: %v landed on %d, %d", c, at, x, y)
			}
			testing.expectf(t, found == 1, "%v: %v painted %d pixels", c, at, found)
			suitewindow.ensure_cache(b)
			step(b, fb, {mouse_x = -9, mouse_y = -9})
			shown := fb[(oy + at.y * side) * suitewindow.WINDOW_W + ox + at.x * side]
			testing.expectf(t, shown >> 16 & 255 > shown & 255, "%v: %v shows red where it was painted: %x", c, at, shown)
			suitewindow.do_undo(b, &b.ctx)
		}
	}
	z := 16
	seen := make([dynamic]int, context.temp_allocator)
	for _ in 0 ..< 18 {
		append(&seen, z)
		z = suitewindow.zoom_step(z, false)
	}
	testing.expect_value(t, z, -4)
	#reverse for want in seen {
		testing.expect_value(t, z, want)
		z = suitewindow.zoom_step(z, true)
	}
	testing.expect_value(t, z, 16)
}

@(test)
suite_an_opened_picture_keeps_its_alpha :: proc(t: ^testing.T) {
	dir := suite_temp_dir("alpha")
	defer suite_temp_cleanup(dir)
	b := new(suitewindow.State)
	defer free(b)
	b^ = suitewindow.state_init()
	defer suitewindow.state_destroy(b)
	// Every alpha with many colours, colours under alpha 0 too.
	pixels := make([]u8, 256 * 256 * 4)
	defer delete(pixels)
	for i in 0 ..< 256 * 256 do pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2], pixels[i * 4 + 3] = u8(i), u8(i * 31), 200 - u8(i >> 9), u8(i >> 8)
	ok, message := suitewindow.open_picture(b, 256, 256, pixels, "glass")
	testing.expect(t, ok, message)
	testing.expect(t, slice.equal(suitewindow.finished_picture(b).pixels, pixels), "the same bytes come out")
	b.add_kind = .Paint
	suitewindow.add_layer_action(b)
	testing.expect(t, slice.equal(suitewindow.finished_picture(b).pixels, pixels), "also through an empty layer")

	path := fmt.tprintf("%s/glass.texlab", dir)
	saved, why := texsuite.save_doc(&b.doc, path)
	testing.expect(t, saved, why)
	loaded, lok, lmsg := texsuite.load_doc(path)
	defer texsuite.doc_destroy(&loaded)
	testing.expect(t, lok && loaded.see_through, lmsg)
	again := texsuite.render(&loaded)
	defer delete(again)
	testing.expect(t, slice.equal(again, pixels), "and out of its file")

	// One dab changes that place alone, and is solid.
	texsuite.brush_stamp(&b.doc.layers[1], 256, 256, 100, 2, 1, {1, 2, 3})
	suitewindow.doc_changed(b)
	out := suitewindow.finished_picture(b).pixels
	at := (2 * 256 + 100) * 4
	testing.expect(t, slice.equal(out[at:][:4], []u8{1, 2, 3, 255}) && slice.equal(out[:at], pixels[:at]) && slice.equal(out[at + 4:], pixels[at + 4:]))

	// A texture made here starts black, as before, and its file has no word of it.
	doc := texsuite.doc_init(8, 8, 1)
	defer texsuite.doc_destroy(&doc)
	black := texsuite.render(&doc)
	defer delete(black)
	testing.expect(t, slice.equal(black[:4], []u8{0, 0, 0, 255}))
	plain := fmt.tprintf("%s/plain.texlab", dir)
	texsuite.save_doc(&doc, plain)
	text, _ := os.read_entire_file(plain, context.temp_allocator)
	testing.expect(t, len(text) > 0 && !strings.contains(string(text), "see_through"))
}

@(test)
suite_a_large_picture_is_redrawn_over_several_frames :: proc(t: ^testing.T) {
	b := new(suitewindow.State)
	defer free(b)
	b^ = suitewindow.state_init()
	defer suitewindow.state_destroy(b)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	step :: proc(s: ^suitewindow.State, fb: []u32) {
		suitewindow.frame(s, {mouse_x = -9, mouse_y = -9}, fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, 0)
	}
	suitewindow.create_new_document(b, 512, 512)
	suitewindow.ensure_cache(b)
	version := suitewindow.picture_version(b)
	suitewindow.set_seed(b, 4)
	b.picture_request = .Add_To_Library
	frames := 0
	for ; suitewindow.needs_redraw(b) && frames < 5000; frames += 1 {
		step(b, fb)
		if frames == 0 {
			testing.expect(t, !b.cache_valid && suitewindow.picture_version(b) == version, "one frame does not finish it")
			request, _ := suitewindow.take_picture_request(b)
			testing.expect(t, request == .None, "the request waits for the picture")
			suitewindow.set_seed(b, 5)   // a newer value takes over
		}
	}
	testing.expect(t, frames > 1 && b.cache_valid)
	testing.expect_value(t, suitewindow.picture_version(b), version + 1)
	request, picture := suitewindow.take_picture_request(b)
	testing.expect_value(t, request, suitewindow.Picture_Request.Add_To_Library)
	whole := texsuite.render(&b.doc)
	defer delete(whole)
	testing.expect(t, slice.equal(picture.pixels, whole))
}
