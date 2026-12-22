// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(test)
paint_tab_rows_fit_above_the_panel_bottom :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.PAINT_CARD_Y == panellayout.SURFACE_Y && panellayout.SURFACE_Y >= panellayout.SURFACE_PART_Y + panellayout.SURFACE_PART_H + ui.SHADOW,
		"the Paint part starts under Surface's part buttons")
	testing.expect(t, panellayout.PAINT_FIX_H + 4 + 15 + ui.GLYPH_H + 4 <= panellayout.PAINT_CARD_H,
		"the card holds its title, the thing's name and the Make it paintable button")
	testing.expectf(t, panellayout.PAINT_CARD_Y + panellayout.PAINT_CARD_H <= panellayout.PAINT_COLOR_Y,
		"the card clears the colour field")
	testing.expectf(t, panellayout.PAINT_COLOR_Y + ui.COLOR_FIELD_H <= panellayout.PAINT_BRUSH_LABEL_Y,
		"the colour field clears the Brush size label")
	testing.expectf(t, panellayout.PAINT_BRUSH_LABEL_Y + ui.GLYPH_H <= panellayout.PAINT_BRUSH_Y,
		"the label clears the brush buttons")
	testing.expectf(t, panellayout.PAINT_BRUSH_Y + panellayout.PAINT_BRUSH_H + ui.SHADOW <= panellayout.PAINT_SOFT_Y,
		"the brush buttons clear Soft")
	testing.expectf(t, panellayout.PAINT_SOFT_Y + panellayout.PAINT_ROW_H <= panellayout.PAINT_OPACITY_Y,
		"Soft clears Opacity")
	testing.expectf(t, panellayout.PAINT_OPACITY_Y + panellayout.PAINT_ROW_H + ui.SHADOW + 2 <= panellayout.tray_top(panellayout.MIN_H, true),
		"Opacity stays above the tray in the smallest window, got %d", panellayout.PAINT_OPACITY_Y + panellayout.PAINT_ROW_H)
	testing.expect(t, ui.text_width("Make it paintable") <= panellayout.CONTENT_W - 12, "Make it paintable fits its button")
}

@(test)
paint_swatches_fit_the_tray_beside_the_helper :: proc(t: ^testing.T) {
	testing.expect(t, panellayout.PAINT_SWATCH_COUNT == 10, "the tray has ten paint colours")
	row_end := 6 + panellayout.PAINT_SWATCH_COUNT * panellayout.PAINT_SWATCH_STEP
	testing.expectf(t, row_end + panellayout.HELPER_MIN_W <= panellayout.MIN_W,
		"ten swatches (%d px) leave the helper its room", row_end)
	testing.expect(t, panellayout.PAINT_SWATCH_W + ui.SHADOW + 2 <= panellayout.PAINT_SWATCH_STEP, "swatches clear each other")
}

@(test)
paint_card_makes_a_plain_shape_paintable :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.3, 0.2}, roughness = 0.5})
	ball := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 1, 0}, mat)
	ground := scene.add_node(&s, "Ground", scene.Node_Kind(scene.Shape(scene.Plane{})), {0, 0, 0}, mat)
	start := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0, 0}, mat)
	testing.expect(t, app.paint_target_of(&s, nil) == .None, "nothing selected: nothing to paint")
	testing.expect(t, app.paint_target_of(&s, scene.find_node(&s, ball)) == .Convertible, "a sphere can be made paintable")
	testing.expect(t, app.paint_target_of(&s, scene.find_node(&s, ground)) == .Unpaintable, "the ground plane cannot")
	testing.expect(t, app.paint_target_of(&s, scene.find_node(&s, start)) == .Unpaintable, "a player start cannot")

	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	fx := panellayout.CONTENT_X + panellayout.CONTENT_W / 2
	fy := panellayout.PAINT_CARD_Y + panellayout.PAINT_CARD_H - 4 - panellayout.PAINT_FIX_H / 2
	c.pointer = ui.Pointer{x = fx, y = fy, down = true, pressed = true}
	_ = app.paint_tab(&c, &s, &h, ball, scene.find_node(&s, ball))
	c.pointer = ui.Pointer{x = fx, y = fy, released = true}
	_ = app.paint_tab(&c, &s, &h, ball, scene.find_node(&s, ball))
	testing.expect(t, app.paint_target_of(&s, scene.find_node(&s, ball)) == .Paintable, "Make it paintable turns the sphere into a model")
	testing.expectf(t, h.at == 1, "it is one undo step, at %d", h.at)
	scene.undo(&s, &h)
	testing.expect(t, app.paint_target_of(&s, scene.find_node(&s, ball)) == .Convertible, "undo puts the sphere back")

	// A brush-size button sets the brush width.
	old := app.paint_size
	defer app.paint_size = old
	bw := (panellayout.CONTENT_W - 3 * panellayout.PAINT_BRUSH_GAP - ui.SHADOW) / 4
	bx := panellayout.CONTENT_X + 3 * (bw + panellayout.PAINT_BRUSH_GAP) + bw / 2
	by := panellayout.PAINT_BRUSH_Y + panellayout.PAINT_BRUSH_H / 2
	c.pointer = ui.Pointer{x = bx, y = by, down = true, pressed = true}
	_ = app.paint_tab(&c, &s, &h, ball, scene.find_node(&s, ball))
	c.pointer = ui.Pointer{x = bx, y = by, released = true}
	_ = app.paint_tab(&c, &s, &h, ball, scene.find_node(&s, ball))
	testing.expectf(t, app.paint_size == 64, "the biggest dot makes a 64 px brush, got %v", app.paint_size)
}
