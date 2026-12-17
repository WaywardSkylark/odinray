// SPDX-License-Identifier: GPL-2.0-or-later
// The startup splash and the app icon, drawn with the kit's own palette, fonts and icons.
package ui

// The release, shown on the splash and by --version.
VERSION :: "1.0.0"

import "core:math"

// The app icon at any size: a purple-to-magenta tile, a yellow ray from the top left, a teal
// ball on an orange floor. Colours come in flat bands of the palette, not smooth gradients.
draw_logo_icon :: proc(c: ^Context, x, y, size: int) {
	clip := viewport(c)
	s := f32(size)
	for py in 0 ..< size do for px in 0 ..< size {
		u, v := (f32(px) + 0.5) / s, (f32(py) + 0.5) / s
		// Rounded tile.
		rr := f32(0.17)
		dx := max(abs(u - 0.5) - (0.5 - rr), 0)
		dy := max(abs(v - 0.5) - (0.5 - rr), 0)
		d := math.sqrt(dx * dx + dy * dy)
		if d > rr do continue
		col: u32
		edge := d > rr - 1.5 / s || u < 1.5 / s || v < 1.5 / s || u > 1 - 1.5 / s || v > 1 - 1.5 / s
		t := (u + v) * 0.5
		switch {
		case t < 0.38: col = 0x005A2A9A
		case t < 0.55: col = 0x007A2490
		case t < 0.72: col = 0x00A02288
		case:          col = 0x00D02080
		}
		// Floor: yellow on top, orange below.
		if v > 0.76 && v < 0.9 && u > 0.1 - (v - 0.76) * 0.45 && u < 0.86 + (v - 0.76) * 0.45 {
			col = 0x00FFD84F if v < 0.82 else 0x00FF8A00
		}
		// Shadow under the ball.
		if (u - 0.57) * (u - 0.57) / 0.05 + (v - 0.78) * (v - 0.78) / 0.0022 < 1 do col = 0x00B05A10
		// The ray, from the top-left corner to the ball.
		ray := (u - 0.11) * 0.63 - (v - 0.12) * 0.77
		if abs(ray) < 0.025 && u > 0.06 && u < 0.45 do col = 0x00FFD84F
		// The ball, lit from the top left.
		bx, by := u - 0.55, v - 0.52
		if r := math.sqrt(bx * bx + by * by); r < 0.24 {
			lit := (bx * -0.6 + by * -0.7) / 0.24   // towards the light, top left
			switch {
			case lit > 0.62: col = 0x00EFFFFF
			case lit > 0.25: col = 0x004FC8C0
			case lit > -0.3: col = 0x002A8A90
			case:            col = 0x00103038
			}
			if r > 0.24 - 1.2 / s do col = 0x00103038
		}
		if edge do col = 0x00103038
		fill_at(c, clip, x + px, y + py, 1, 1, col)
	}
}

// The odinray wordmark: chunky letters, yellow over orange, with a dark outline and a drop shadow.
draw_wordmark :: proc(c: ^Context, x, y, scale: int) {
	clip := viewport(c)
	text :: "odinray"
	for oy in -1 ..= 1 do for ox in -1 ..= 1 do display_text_at(c, clip, x + ox * scale / 2 + scale, y + oy * scale / 2 + scale, text, COLORS.border, scale)
	for oy in -1 ..= 1 do for ox in -1 ..= 1 do display_text_at(c, clip, x + ox * scale / 2, y + oy * scale / 2, text, COLORS.border, scale)
	top := Rect{0, 0, c.w, y + 4 * scale}
	display_text_at(c, intersect(clip, top), x, y, text, COLORS.button, scale)
	bottom := Rect{0, y + 4 * scale, c.w, c.h}
	display_text_at(c, intersect(clip, bottom), x, y, text, COLORS.accent, scale)
}

// The startup splash: the desktop with a few pixel stars, one window with the logo, the
// wordmark, a line of what odinray does and a loading bar.
draw_splash :: proc(c: ^Context, progress: f32, message: string) {
	fill_at(c, viewport(c), 0, 0, c.w, c.h, COLORS.background)
	// Pixel stars, placed by a fixed hash so they never move.
	star_colors := [3]u32{COLORS.bevel_light, COLORS.hover, COLORS.pressed}
	for i in 0 ..< 60 {
		h := u32(i) * 2654435761
		sx, sy := int(h % u32(c.w)), int((h >> 12) % u32(c.h))
		col := star_colors[i % 3]
		fill_at(c, viewport(c), sx, sy, 1, 1, col)
		if i % 4 == 0 {
			fill_at(c, viewport(c), sx - 1, sy, 3, 1, col)
			fill_at(c, viewport(c), sx, sy - 1, 1, 3, col)
		}
	}
	ww, wh := 300, 176
	wx, wy := (c.w - ww) / 2, (c.h - wh) / 2
	fill_at(c, viewport(c), wx + 4, wy + 4, ww, wh, COLORS.border)   // the window's shadow
	panel(c, wx, wy, ww, wh, "Welcome to odinray")
	draw_logo_icon(c, wx + 16, wy + 30, 72)
	draw_wordmark(c, wx + 104, wy + 38, 4)
	label(c, wx + 106, wy + 82, "model  paint  pose")
	label(c, wx + 106, wy + 92, "raytrace  build levels")
	progress_bar(c, wx + 16, wy + 120, ww - 32, 14, progress, message)
	label(c, wx + 16, wy + 144, "Version " + VERSION + ", GPL-2.0-or-later", true)
	label(c, wx + 16, wy + 154, "Click or press a key to start", true)
}
