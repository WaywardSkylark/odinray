// SPDX-License-Identifier: GPL-2.0-or-later
// The look of the kit: the pixel pictures, the display font, the palettes and their setting,
// raised and sunken controls, and the splash.
package tests

import "core:sync"
import "core:testing"
import "src:panellayout"
import "src:sound"
import "src:ui"
import app "src:."

@(private = "file")
picture_is_sound :: proc(t: ^testing.T, ic: ^ui.Pixel_Icon, max_side: int) {
	w, h := ui.icon_size(ic)
	testing.expectf(t, w > 0 && w <= max_side && h > 0 && h <= max_side, "%s: %dx%d, at most %d", ic.name, w, h, max_side)
	for row, y in ic.rows {
		testing.expectf(t, len(row) == w, "%s: row %d is %d wide, not %d", ic.name, y, len(row), w)
		for x in 0 ..< len(row) {
			if row[x] == '.' do continue
			_, ok := ui.icon_palette(row[x])
			testing.expectf(t, ok, "%s: %q at %d,%d is not in the palette", ic.name, row[x], x, y)
		}
	}
	testing.expectf(t, ic.tint_keys == "" || len(ic.tint_keys) == 3, "%s: tint keys are light, mid and dark", ic.name)
}

@(test)
pictures_are_sound :: proc(t: ^testing.T) {
	for &ic in ui.ICONS do picture_is_sound(t, &ic, 12)
	for &ic, icon in ui.BIG_ICONS {
		if len(ic.rows) == 0 do continue
		picture_is_sound(t, &ic, 18)
		testing.expectf(t, ui.icon_for(ui.SMALL_ICON_NAMES[icon]) != nil, "%v has a small picture too", icon)
	}
}

@(test)
every_tool_stamp_and_thing_has_a_picture :: proc(t: ^testing.T) {
	for icon in panellayout.PANEL_TAB_ICONS do testing.expectf(t, len(ui.BIG_ICONS[icon].rows) > 0, "the %v tool has a big picture", icon)
	for icon in panellayout.WORKSHOP_ICONS do testing.expectf(t, len(ui.BIG_ICONS[icon].rows) > 0, "the %v window has a big picture", icon)
	for st in app.ADD_STAMPS do testing.expectf(t, len(ui.BIG_ICONS[st.icon].rows) > 0, "the %s stamp has a big picture", st.label)
	for icon in ([?]ui.Icon{.Draft, .Normal, .Fine}) do testing.expectf(t, len(ui.BIG_ICONS[icon].rows) > 0, "%v has a big picture", icon)
	for icon in ui.Icon {
		if icon == .None do continue
		testing.expectf(t, ui.icon_for(ui.SMALL_ICON_NAMES[icon]) != nil, "%v has a small picture for the shelf", icon)
	}
	testing.expect(t, ui.icon_for("odinray") != nil, "the app has its picture")
}

@(private = "file")
pixel :: proc(fb: []u32, w, x, y: int) -> u32 { return fb[y * w + x] }

@(test)
a_thing_colours_its_picture :: proc(t: ^testing.T) {
	W, H :: 24, 24
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H, pointer = {x = -1, y = -1}}
	ui.draw_icon(&c, ui.viewport(&c), .Box, 12, 12, 0x00123456)
	found := false
	for p in fb do if p == 0x00123456 do found = true
	testing.expect(t, found, "a tinted box shows the thing's colour")
	for &p in fb do p = 0
	ui.draw_icon(&c, ui.viewport(&c), .Box, 12, 12)
	found = false
	for p in fb do if p == 0x00FF8A00 do found = true
	testing.expect(t, found, "an untinted box keeps its orange")
}

@(test)
display_font_is_sound :: proc(t: ^testing.T) {
	for code in 33 ..< 127 {
		ch := rune(code)
		g := ui.display_glyph(ch)
		w := int(g.width)
		testing.expectf(t, w >= 2 && w <= 7, "%q is %d wide", ch, w)
		used := false
		for row, y in g.rows {
			testing.expectf(t, int(row) >> uint(w) == 0, "%q row %d has pixels right of its width", ch, y)
			if row != 0 do used = true
		}
		testing.expectf(t, used, "%q is blank", ch)
	}
	for l in "gjpqy" {
		g := ui.display_glyph(l)
		testing.expectf(t, g.rows[7] != 0 || g.rows[8] != 0, "%q has a descender", l)
	}
	for l in "ABmnox" {
		g := ui.display_glyph(l)
		testing.expectf(t, g.rows[7] == 0 && g.rows[8] == 0, "%q stays on the line", l)
	}
	testing.expect_value(t, ui.display_width("Add"), int(ui.display_glyph('A').width) + 1 + 2 * int(ui.display_glyph('d').width) + 1)
	testing.expect_value(t, ui.display_glyph('\x01'), ui.display_glyph('?'))
}

// A name too wide for the display font falls back to the body font; either way it must fit.
@(test)
tool_and_stamp_names_fit :: proc(t: ^testing.T) {
	for name, i in panellayout.PANEL_TAB_LABELS {
		fits := ui.display_width(name) <= panellayout.tool_rect(i).w - 4 || ui.text_width(name) <= panellayout.tool_rect(i).w - 2
		testing.expectf(t, fits, "the %s tool's name fits its button", name)
	}
	for name, i in panellayout.WORKSHOP_NAMES {
		r := panellayout.tool_rect(panellayout.TOOL_NODES + i)
		testing.expectf(t, ui.display_width(name) <= r.w - 4, "the %s button's name fits", name)
		testing.expectf(t, r.x + r.w + ui.SHADOW <= panellayout.MIN_W, "the %s button fits the smallest window", name)
	}
	for st in app.ADD_STAMPS {
		testing.expectf(t, ui.display_width(st.label) <= panellayout.STAMP_W - 4, "the %s stamp's name fits its tile", st.label)
	}
}

@(test)
palettes_are_named_and_kept_in_the_settings_file :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old := ui.current_palette()
	defer ui.set_palette(old)
	for l, i in ui.LOOKS {
		ui.set_palette(i)
		testing.expect_value(t, ui.current_palette(), i)
		testing.expect_value(t, ui.current_look().key, l.key)
		testing.expect(t, ui.COLORS == ui.look_colors(l), "the colours follow the active look")
	}
	testing.expect_value(t, ui.palette_index("sky"), 0)
	testing.expect_value(t, ui.palette_index("Mint"), 0)
	testing.expect_value(t, ui.palette_index("grape"), -1)
	ui.set_palette(1)
	testing.expect_value(t, ui.current_palette(), 1)
	testing.expect(t, ui.COLORS.background != ui.LOOKS[0].wall, "Plotter changes the panel colour")
	ui.set_palette(0)
	testing.expect_value(t, ui.current_palette(), 0)

	path := test_temp_path(t, "palette-settings.txt")
	testing.expect(t, app.save_palette_setting(path, "mint"), "the palette is saved")
	loaded := sound.load_settings(path)
	testing.expect_value(t, sound.settings_palette(&loaded), "mint")
	testing.expect(t, loaded.enabled, "saving the palette keeps sounds on")
	// Turning the sounds off keeps the palette.
	old_enabled := sound.is_enabled()
	defer sound.set_enabled(old_enabled)
	sound.set_enabled(true)
	_, _ = app.toggle_sounds_setting(path)
	loaded = sound.load_settings(path)
	testing.expect(t, !loaded.enabled, "sounds turned off")
	testing.expect_value(t, sound.settings_palette(&loaded), "mint")
}

// Raised means it can be changed: light on the top-left edge. Typing: white, framed in orange.
@(test)
number_fields_are_raised_at_rest_and_framed_while_typing :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	W, H :: 200, 40
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H, pointer = {x = -1, y = -1}}
	_ = ui.drag_number(&c, 10, 0, 0, 180, 16, "Scale", 1, 0, 10, 0.01)
	testing.expect_value(t, pixel(fb, W, 1, 1), ui.COLORS.bevel_light)
	testing.expect_value(t, pixel(fb, W, 178, 14), ui.COLORS.bevel_dark)
	c.focus_id = 20
	c.number_focus = true
	_ = ui.drag_number(&c, 20, 0, 20, 180, 16, "Scale", 1, 0, 10, 0.01)
	testing.expect_value(t, pixel(fb, W, 0, 20), ui.COLORS.accent)   // framed in orange, two pixels thick
	testing.expect_value(t, pixel(fb, W, 1, 21), ui.COLORS.accent)
	testing.expect_value(t, pixel(fb, W, 178, 34), ui.COLORS.accent)
	testing.expect_value(t, pixel(fb, W, 100, 28), ui.COLORS.editing)   // and white inside
}

@(test)
toggles_on_are_pushed_in_and_ticked :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	W, H :: 120, 40
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H, pointer = {x = -1, y = -1}}
	_ = ui.toggle(&c, 1, 0, 0, 100, 16, "Off", false)
	_ = ui.toggle(&c, 2, 0, 20, 100, 16, "On", true)
	testing.expect_value(t, pixel(fb, W, 1, 1), ui.COLORS.bevel_light)
	testing.expect_value(t, pixel(fb, W, 1, 21), ui.COLORS.bevel_dark)
	ticked := false
	for y in 20 ..< 36 do for x in 3 ..< 15 do if pixel(fb, W, x, y) == ui.COLORS.text do ticked = true
	testing.expect(t, ticked, "the on toggle shows a tick, not only its colour")
}

@(test)
splash_draws_its_window :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the sounds and colours are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	W, H :: 640, 360
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H, pointer = {x = -1, y = -1}}
	ui.draw_splash(&c, 0.5, "Starting")
	wx, wy := (W - 300) / 2, (H - 176) / 2
	testing.expect_value(t, pixel(fb, W, wx + 300 + 2, wy + 176 + 2), ui.COLORS.border)   // the window's shadow
	logo := false
	for y in wy + 30 ..< wy + 102 do for x in wx + 16 ..< wx + 88 do if pixel(fb, W, x, y) != ui.COLORS.background do logo = true
	testing.expect(t, logo, "the logo is drawn in the window")
}
