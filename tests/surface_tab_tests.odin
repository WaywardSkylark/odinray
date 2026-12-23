// SPDX-License-Identifier: GPL-2.0-or-later
// The Surface tool: its parts Material, Picture and Paint, the ways between them, which part the
// flat editor, tile clicks and brush strokes belong to, and the tools fitting a small window.
package tests

import "core:fmt"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

// A one-face model with a painted 16 by 16 picture.
@(private = "file")
quad_model :: proc(s: ^scene.Scene) -> scene.Node_ID {
	m: scene.Mesh
	append(&m.groups, fmt.aprintf("plain"))
	append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
	scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}})
	texture.texture_register_painted("textures-tab.png", 16, 16, make([]u8, 16 * 16 * 4))
	append(&m.group_images, fmt.aprintf("textures-tab.png"))
	if len(s.materials) == 0 do scene.add_material(s, {color = {0.5, 0.5, 0.5}})
	return scene.add_node(s, "Sign", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(s, m)}), {}, 0)
}

@(private = "file")
click :: proc(c: ^ui.Context, x, y: int, draw: proc(c: ^ui.Context)) {
	c.pointer = {x = x, y = y, down = true, pressed = true}
	draw(c)
	c.pointer = {x = x, y = y, released = true}
	draw(c)
}

@(test)
surface_tab_holds_material_picture_and_paint :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide; always taken after TEXTURE_TEST_LOCK
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	@(static) s: scene.Scene
	@(static) h: scene.History
	@(static) node: scene.Node_ID
	s, h = {}, {}
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	node = quad_model(&s)
	tab, part, pk, tk := app.panel_tab, app.surface_part, app.paint_kind, app.texture_kind
	defer app.panel_tab, app.surface_part, app.paint_kind, app.texture_kind, app.flat, app.places_open = tab, part, pk, tk, {}, false
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	fix_y := panellayout.PAINT_CARD_Y + panellayout.PAINT_CARD_H - panellayout.PAINT_FIX_H - 4 + 5
	part_y := panellayout.SURFACE_PART_Y + 5
	surface :: proc(c: ^ui.Context) { app.surface_tab(c, &s, &h, node, scene.find_node(&s, node)) }
	app.panel_tab = panellayout.TAB_SURFACE

	// The parts along the top choose what shows under them; every label fits.
	xs := [app.Surface_Part]int{.Material = 20, .Picture = 70, .Paint = 120}
	for want in app.Surface_Part {
		x := panellayout.content_x(c.w) + xs[want]
		click(&c, x, part_y, surface)
		testing.expectf(t, app.surface_part == want, "the part button at x %d chooses %v, got %v", x, want, app.surface_part)
		c.labels_cut = 0
		surface(&c)
		testing.expectf(t, c.labels_cut == 0, "Surface > %v: %q is cut", want, c.label_cut)
	}
	testing.expect(t, app.paint_mode_on() && !app.tiles_mode(), "on Paint a drag paints, never tiles")

	// Paint's Picture card sends a painter to the Picture part for Edit flat and Places.
	app.paint_kind, app.texture_kind = .Picture, .Tiles
	click(&c, panellayout.content_x(c.w) + 40, fix_y, surface)
	testing.expect(t, app.surface_part == .Picture && app.texture_kind == .Picture, "Edit flat, Places... opens the Picture part")
	testing.expect(t, !app.tiles_mode() && !app.paint_mode_on(), "One picture neither tiles nor paints")

	// Edit flat opens there, and shows only while Surface > Picture is on.
	click(&c, panellayout.content_x(c.w) + panellayout.CONTENT_W - 30, fix_y, surface)
	testing.expect(t, app.flat.open && app.flat_shown(), "Edit flat... opens the editor in the Picture part")
	c.labels_cut = 0
	surface(&c)
	testing.expectf(t, c.labels_cut == 0, "Picture with Edit flat open: %q is cut", c.label_cut)
	app.surface_part = .Paint
	testing.expect(t, !app.flat_shown(), "on Paint the editor waits")
	app.surface_part = .Material
	testing.expect(t, !app.flat_shown(), "on Material too")
	app.surface_part = .Picture
	click(&c, panellayout.content_x(c.w) + panellayout.CONTENT_W - 30, fix_y, surface)
	testing.expect(t, !app.flat.open, "Edit flat... again closes it")

	// Tiles: the card's second button; then a click on the model tiles faces.
	click(&c, panellayout.content_x(c.w) + 100, panellayout.PAINT_CARD_Y + 8, surface)
	testing.expect(t, app.texture_kind == .Tiles && app.tiles_mode(), "Tiles makes clicks on the model tile faces")
	c.labels_cut = 0
	surface(&c)
	testing.expectf(t, c.labels_cut == 0, "Picture > Tiles: %q is cut", c.label_cut)
	app.panel_tab = panellayout.TAB_RIG
	testing.expect(t, !app.tiles_mode() && !app.paint_mode_on(), "another tool neither tiles nor paints")
	app.panel_tab = panellayout.TAB_SURFACE

	// Material: a thing with a picture has no pattern list, but a button to the Picture part.
	m := s.materials[0]
	m.pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern("textures-tab.png")}
	scene.set_material(&s, &h, 0, m, false)
	app.surface_part = .Material
	link_y := panellayout.SURFACE_Y + ui.COLOR_FIELD_H + 4 + 80 + 5
	click(&c, panellayout.content_x(c.w) + 40, link_y, surface)
	testing.expect(t, app.surface_part == .Picture && app.texture_kind == .Picture, "Pattern: a picture... opens the Picture part")
	testing.expect(t, s.materials[0].pattern.kind == .Picture, "and leaves the picture on")
}

@(test)
tools_fit_the_smallest_window :: proc(t: ^testing.T) {
	for tray_open in ([2]bool{true, false}) {
		bottom := panellayout.tray_top(panellayout.MIN_H, tray_open)
		for i in 0 ..< len(panellayout.PANEL_TAB_NAMES) {
			r := panellayout.tool_rect(i)
			testing.expectf(t, r.y + r.h + ui.SHADOW <= bottom, "tray open %v: tool %s (bottom %d) is above the tray (%d)", tray_open, panellayout.PANEL_TAB_NAMES[i], r.y + r.h + ui.SHADOW, bottom)
		}
	}
}
