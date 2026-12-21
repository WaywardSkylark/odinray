// SPDX-License-Identifier: GPL-2.0-or-later
// The Textures tool: its card's Picture and Tiles, the way there from Paint, which tool the flat
// editor and tile clicks belong to, and the eight tools fitting a small window.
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
textures_tab_holds_the_picture_tools :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	@(static) s: scene.Scene
	@(static) h: scene.History
	@(static) node: scene.Node_ID
	s, h = {}, {}
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	node = quad_model(&s)
	tab, pk, tk := app.panel_tab, app.paint_kind, app.texture_kind
	defer app.panel_tab, app.paint_kind, app.texture_kind, app.flat, app.places_open = tab, pk, tk, {}, false
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	fix_y := panellayout.PAINT_CARD_Y + panellayout.PAINT_CARD_H - panellayout.PAINT_FIX_H - 4 + 5
	paint :: proc(c: ^ui.Context) { app.paint_tab(c, &s, &h, node, scene.find_node(&s, node)) }
	textures :: proc(c: ^ui.Context) { app.textures_tab(c, &s, &h, node, scene.find_node(&s, node)) }

	// Paint's Picture card sends a painter to Textures for Edit flat and Places.
	app.panel_tab, app.paint_kind, app.texture_kind = panellayout.TAB_PAINT, .Picture, .Tiles
	click(&c, panellayout.CONTENT_X + 40, fix_y, paint)
	testing.expect(t, app.panel_tab == panellayout.TAB_TEXTURES && app.texture_kind == .Picture, "Edit flat, Places... opens Textures on Picture")
	testing.expect(t, !app.tiles_mode(), "Picture does not tile faces")

	// Edit flat opens there, and shows only while Textures > Picture is the tool.
	click(&c, panellayout.CONTENT_X + panellayout.CONTENT_W - 30, fix_y, textures)
	testing.expect(t, app.flat.open && app.flat_shown(), "Edit flat... opens the editor in Textures")
	c.labels_cut = 0
	textures(&c)
	testing.expectf(t, c.labels_cut == 0, "Textures with Edit flat open: %q is cut", c.label_cut)
	app.panel_tab = panellayout.TAB_PAINT
	testing.expect(t, !app.flat_shown(), "on Paint the editor waits")
	app.panel_tab = panellayout.TAB_TEXTURES
	click(&c, panellayout.CONTENT_X + panellayout.CONTENT_W - 30, fix_y, textures)
	testing.expect(t, !app.flat.open, "Edit flat... again closes it")

	// Tiles: the card's second button; then a click on the model tiles faces.
	click(&c, panellayout.CONTENT_X + 80, panellayout.PAINT_CARD_Y + 8, textures)
	testing.expect(t, app.texture_kind == .Tiles && app.tiles_mode(), "Tiles makes clicks on the model tile faces")
	c.labels_cut = 0
	textures(&c)
	testing.expectf(t, c.labels_cut == 0, "Textures > Tiles: %q is cut", c.label_cut)
	app.panel_tab = panellayout.TAB_PAINT
	testing.expect(t, !app.tiles_mode(), "on Paint a click paints, never tiles")
}

@(test)
eight_tools_fit_the_smallest_window :: proc(t: ^testing.T) {
	for tray_open in ([2]bool{true, false}) {
		bottom := panellayout.tray_top(panellayout.MIN_H, tray_open)
		for i in 0 ..< len(panellayout.PANEL_TAB_NAMES) {
			r := panellayout.tool_rect(i)
			testing.expectf(t, r.y + r.h + ui.SHADOW <= bottom, "tray open %v: tool %s (bottom %d) is above the tray (%d)", tray_open, panellayout.PANEL_TAB_NAMES[i], r.y + r.h + ui.SHADOW, bottom)
		}
	}
	testing.expect(t, panellayout.PANEL_TAB_ICONS[panellayout.TAB_TEXTURES] == .Textures && len(ui.BIG_ICONS[.Textures].rows) == 18, "Textures has its own 18 px picture")
}
