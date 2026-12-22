// SPDX-License-Identifier: GPL-2.0-or-later
// The flat picture editor: Pencil, Line, Fill and Pick colour on a model's picture, zoom, pan,
// Repeat and fewer colours; each stroke one undo step, shown on the model at once.
package tests

import "core:fmt"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

@(private = "file")
WIN_W :: 1200
@(private = "file")
WIN_H :: 760

// A quad model whose picture (16 by 16, left half grey, right half blue) covers its one face.
@(private = "file")
flat_scene :: proc(s: ^scene.Scene, name: string) -> (node: scene.Node_ID, mesh: scene.Mesh_ID) {
	m: scene.Mesh
	append(&m.groups, fmt.aprintf("plain"))
	append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
	scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}})
	pix := make([]u8, 16 * 16 * 4)
	for y in 0 ..< 16 do for x in 0 ..< 16 {
		i := (y * 16 + x) * 4
		pix[i], pix[i + 1], pix[i + 2], pix[i + 3] = 128, 128, 128, 255
		if x >= 8 do pix[i], pix[i + 1], pix[i + 2] = 20, 40, 200
	}
	texture.texture_register_painted(name, 16, 16, pix)   // the cache keeps the pixels
	append(&m.group_images, fmt.aprintf("%s", name))
	mesh = scene.add_mesh(s, m)
	node = scene.add_node(s, "Sign", scene.Shape(scene.Mesh_Ref{mesh = mesh}), {}, 0)
	return
}

@(private = "file")
canvas :: proc() -> ui.Rect {
	box := app.flat_box(WIN_W, WIN_H)
	side := box.w - app.FLAT_TOOLS_W
	return {box.x + app.FLAT_TOOLS_W, box.y, side, side}
}

// The screen point over the middle of picture pixel x, y.
@(private = "file")
spot :: proc(x, y: f32) -> (int, int) {
	cv := canvas()
	return cv.x + int((x + 0.5 - app.flat.pan.x) * app.flat.zoom), cv.y + int((y + 0.5 - app.flat.pan.y) * app.flat.zoom)
}

@(private = "file")
frame :: proc(s: ^scene.Scene, h: ^scene.History, node: scene.Node_ID, fb: []u32, p: ui.Pointer) -> ui.Context {
	@(static) c: ui.Context   // kept from frame to frame, as the program's is: a button fires on release
	c.framebuffer, c.w, c.h, c.pointer, c.labels_cut = fb, WIN_W, WIN_H, p, 0
	app.flat_editor(&c, s, h, scene.find_node(s, node))
	return c
}

@(private = "file")
pixel :: proc(tex: ^texture.Texture, x, y: int) -> [3]u8 {
	i := (y * tex.width + x) * 4
	return {tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2]}
}

@(test)
flat_editor_tools :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	node, mesh := flat_scene(&s, "flat-tools.png")
	fb := make([]u32, WIN_W * WIN_H)
	defer delete(fb)
	defer app.flat = {}
	app.paint_color, app.paint_size, app.paint_softness, app.paint_opacity = {1, 0, 0}, 8, 0, 1
	defer app.paint_color, app.paint_size, app.paint_softness, app.paint_opacity = {0.85, 0.3, 0.25}, 32, 0.5, 1

	testing.expect(t, app.flat_open(&s, &h, scene.find_node(&s, node)), "the editor opens on the model's picture")
	frame(&s, &h, node, fb, {})
	tex := app.flat_picture(&s)
	testing.expect(t, tex != nil && tex.width == 16, "it shows the 16 by 16 picture")
	shown, _, _ := texture.load_mesh_group(scene.find_mesh(&s, mesh), 0)
	testing.expect(t, shown == tex, "the model draws the very picture the editor draws on")
	red := [3]u8{255, 0, 0}

	// Pencil: one click, one pixel (the brush is 8 screen pixels across, under 1 picture pixel).
	steps := h.at
	version := scene.find_mesh(&s, mesh).version
	x, y := spot(3, 4)
	frame(&s, &h, node, fb, {x = x, y = y, down = true, pressed = true})
	testing.expect(t, pixel(tex, 3, 4) == red, "the pencil colours the pixel under it")
	testing.expect(t, scene.find_mesh(&s, mesh).version != version, "and the model shows it at once")
	frame(&s, &h, node, fb, {x = x, y = y, released = true})
	testing.expect(t, h.at == steps + 1, "a stroke is one undo step")
	scene.undo(&s, &h)
	testing.expect(t, pixel(tex, 3, 4) == {128, 128, 128}, "undo takes it away")
	scene.redo(&s, &h)

	// Line: from one end to the other on release, one step.
	steps = h.at
	x, y = spot(0, 10)
	frame(&s, &h, node, fb, {x = x, y = y, down = true, pressed = true})
	app.flat.tool = .Line
	frame(&s, &h, node, fb, {x = x, y = y, released = true})   // the press above was the pencil's: a dot
	steps = h.at
	frame(&s, &h, node, fb, {x = x, y = y, down = true, pressed = true})
	x2, y2 := spot(12, 10)
	frame(&s, &h, node, fb, {x = x2, y = y2, down = true})
	testing.expect(t, pixel(tex, 6, 10) == {128, 128, 128}, "nothing is drawn while the line is pulled out")
	frame(&s, &h, node, fb, {x = x2, y = y2, released = true})
	all := true
	for px in 0 ..= 12 do if pixel(tex, px, 10) != red do all = false
	testing.expect(t, all, "the line covers every pixel from end to end")
	testing.expect(t, h.at == steps + 1, "a line is one undo step")

	// Fill: the grey area only, not the blue half, and not across the line.
	app.flat.tool = .Fill
	steps = h.at
	x, y = spot(2, 2)
	frame(&s, &h, node, fb, {x = x, y = y, down = true, pressed = true})
	frame(&s, &h, node, fb, {x = x, y = y, released = true})
	testing.expect(t, pixel(tex, 0, 0) == red && pixel(tex, 7, 9) == red, "fill covers the grey above the line")
	testing.expect(t, pixel(tex, 8, 0) == {20, 40, 200}, "and stops at the blue")
	testing.expect(t, pixel(tex, 2, 14) == {128, 128, 128}, "and at the line")
	testing.expect(t, h.at == steps + 1, "a fill is one undo step")

	// Pick colour: the blue becomes the paint colour, and the pencil comes back.
	app.flat.tool = .Pick
	x, y = spot(12, 2)
	frame(&s, &h, node, fb, {x = x, y = y, down = true, pressed = true})
	frame(&s, &h, node, fb, {x = x, y = y, released = true})
	want := [3]f32{texture.srgb_to_linear(20.0 / 255), texture.srgb_to_linear(40.0 / 255), texture.srgb_to_linear(200.0 / 255)}
	testing.expectf(t, abs(app.paint_color.x - want.x) < 1e-3 && abs(app.paint_color.z - want.z) < 1e-3, "picked %v", app.paint_color)
	testing.expect(t, app.flat.tool == .Pencil, "picking hands back the pencil")
}

@(test)
flat_editor_view :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	node, _ := flat_scene(&s, "flat-view.png")
	fb := make([]u32, WIN_W * WIN_H)
	defer delete(fb)
	defer app.flat = {}
	testing.expect(t, app.flat_open(&s, &h, scene.find_node(&s, node)), "opens")
	c := frame(&s, &h, node, fb, {})
	testing.expectf(t, c.labels_cut == 0, "every tool's name fits: %q is cut", c.label_cut)
	cv := canvas()
	testing.expect(t, fb[(cv.y + 2) * WIN_W + cv.x + 2] == 0x00808080, "the picture fills the view: grey at its top left")

	// The wheel zooms about the pointer: the pixel under it stays under it.
	px, py := cv.x + cv.w / 3, cv.y + cv.h / 3
	before := app.flat_at(cv, px, py)
	zoom := app.flat.zoom
	frame(&s, &h, node, fb, {x = px, y = py, wheel = 1})
	after := app.flat_at(cv, px, py)
	testing.expect(t, app.flat.zoom > zoom * 1.2, "the wheel zooms in")
	testing.expectf(t, abs(after.x - before.x) < 1e-3 && abs(after.y - before.y) < 1e-3, "about the pointer: %v then %v", before, after)

	// A middle-drag moves the picture with the pointer.
	pan := app.flat.pan
	frame(&s, &h, node, fb, {x = px, y = py, middle = true})
	frame(&s, &h, node, fb, {x = px + 20, y = py, middle = true})
	frame(&s, &h, node, fb, {x = px + 20, y = py})
	testing.expectf(t, abs(app.flat.pan.x - (pan.x - 20 / app.flat.zoom)) < 1e-3 && app.flat.pan.y == pan.y, "pan %v then %v", pan, app.flat.pan)

	// Repeat: the picture 3 by 3, the middle copy the same as the first.
	app.flat.repeat = true
	app.flat_fit(cv, app.flat_picture(&s))
	frame(&s, &h, node, fb, {})
	at :: proc(fb: []u32, x, y: f32) -> u32 {
		sx, sy := spot(x, y)
		return fb[sy * WIN_W + sx]
	}
	testing.expect(t, at(fb, 18, 2) == at(fb, 2, 2) && at(fb, 26, 18) == at(fb, 10, 2), "each copy shows the same pixels")
	testing.expect(t, at(fb, 18, 2) == 0x00808080 && at(fb, 26, 18) == 0x001428C8, "grey and blue where they belong")
}

@(test)
flat_editor_fewer_colours_and_labels :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)   // edit_message is program-wide; always taken after TEXTURE_TEST_LOCK
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	node, _ := flat_scene(&s, "flat-colours.png")
	fb := make([]u32, WIN_W * WIN_H)
	defer delete(fb)
	defer app.flat = {}
	app.flat_open(&s, &h, scene.find_node(&s, node))
	frame(&s, &h, node, fb, {})
	tex := app.flat_picture(&s)
	for i := 0; i < len(tex.pixels); i += 4 do tex.pixels[i], tex.pixels[i + 1] = u8(i * 7), u8(i / 4)   // 256 different colours
	steps := h.at
	box := app.flat_box(WIN_W, WIN_H)
	bx, by := box.x + 10, box.y + 3 + 7 * app.FLAT_ROW + 4 + 5   // "16 colours"
	frame(&s, &h, node, fb, {x = bx, y = by, down = true, pressed = true})
	frame(&s, &h, node, fb, {x = bx, y = by, released = true})
	testing.expectf(t, app.edit_message == "The picture has 16 colours now", "said %q", app.edit_message)
	seen := make(map[[3]u8]bool)
	defer delete(seen)
	for y in 0 ..< 16 do for x in 0 ..< 16 do seen[pixel(tex, x, y)] = true
	testing.expectf(t, len(seen) <= 16, "16 colours leaves at most 16, got %d", len(seen))
	testing.expect(t, h.at == steps + 1, "as one undo step")

	// The Textures card's two buttons fit, on a small window too.
	for size in ([2][2]int{{1024, 600}, {1536, 864}}) {
		big := make([]u32, size.x * size.y)
		defer delete(big)
		c := ui.Context{framebuffer = big, w = size.x, h = size.y}
		app.texture_kind = .Picture
		app.textures_tab(&c, &s, &h, node, scene.find_node(&s, node))
		app.flat_editor(&c, &s, &h, scene.find_node(&s, node))
		testing.expectf(t, c.labels_cut == 0, "%v: %q is cut", size, c.label_cut)
	}
	_ = panellayout.CONTENT_X
}

// Every label in the tool column fits its button in the display font, clear of both edges.
@(test)
flat_editor_labels_fit_their_buttons :: proc(t: ^testing.T) {
	room := app.FLAT_TOOLS_W - 8 - ui.SHADOW - 8   // 3 px clear of the bevel each side
	for label in ([?]string{"Pencil", "Line", "Fill", "Pick colour", "Repeat", "Outlines", "Fit", "16 colours", "256 colours", "Done"}) {
		testing.expectf(t, ui.display_width(label) <= room, "%s (%d px) fits %d px", label, ui.display_width(label), room)
	}
}
