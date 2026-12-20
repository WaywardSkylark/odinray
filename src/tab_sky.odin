// SPDX-License-Identifier: GPL-2.0-or-later
// The Sky tab: aim the sun with a dome/compass handle, choose its colour, strength and
// exposure, keep the sky and render-quality controls. Files and level export live in the File menu and Level tab.
package main

import "core:math"
import "src:scene"
import "src:trace"
import "src:ui"
import "src:panellayout"

// Control ids. The colour field takes its own id and the next two (Hue, Vivid, Light),
// so Strength starts after them.
SKY_DOME_ID :: 82
SKY_COLOR_ID :: 83       // 83 Hue, 84 Vivid, 85 Light
SKY_STRENGTH_ID :: 86
SKY_FROM_HERE_ID :: 87
SKY_EXPOSURE_ID :: 88

@(private)
SKY_DEFAULT_SUN_DIR :: scene.Vec3{0.5, 0.8, 0.3}

@(private)
sky_sun_dir :: proc(s: ^scene.Scene) -> scene.Vec3 {
	if len(s.lights) > 0 {
		d := s.lights[0].dir
		l := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
		if l > 1e-6 do return d / l
	}
	d := SKY_DEFAULT_SUN_DIR
	l := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
	return d / l
}

@(private)
sky_sun_color :: proc(s: ^scene.Scene) -> scene.Vec3 {
	if len(s.lights) > 0 do return s.lights[0].color
	return {1, 1, 1}
}

// The toy-box sky dome: a sunken sky-gradient panel with a dome arc, horizon ticks and
// compass letters, and a sun disc at the current direction's dome position.
@(private)
draw_sky_dome :: proc(c: ^ui.Context, s: ^scene.Scene, r: ui.Rect, sun_dir: scene.Vec3, sun_color: scene.Vec3, active: bool) {
	clip := ui.intersect(ui.viewport(c), r)
	ui.draw_bevel(c, clip, r, ui.COLORS.field, false)
	inner := ui.Rect{r.x + 2, r.y + 2, r.w - 4, r.h - 4}
	if inner.w <= 0 || inner.h <= 0 do return

	// Zenith at the top (v=0) fading down to the horizon colour at the bottom (v=1).
	for row in 0 ..< inner.h {
		t := f32(row) / f32(max(inner.h - 1, 1))
		col := s.sky.top + (s.sky.horizon - s.sky.top) * t
		ui.fill_at(c, inner, inner.x, inner.y + row, inner.w, 1, ui.linear_rgb_u32(col))
	}

	// A shallow dome arc over the horizon.
	cx := inner.x + inner.w / 2
	base_y := inner.y + inner.h - 1
	rx := f32(inner.w) * 0.5 - 3
	ry := f32(inner.h) - 5
	if rx > 1 && ry > 1 {
		steps := max(inner.w * 2, 64)
		for i in 0 ..= steps {
			theta := math.PI * f32(i) / f32(steps)
			px := cx + int(math.round(math.cos(theta) * rx))
			py := base_y - int(math.round(math.sin(theta) * ry))
			ui.fill_at(c, inner, px, py, 1, 1, ui.COLORS.bevel_light)
		}
	}

	// Horizon line, compass ticks and letters.
	horizon_y := inner.y + inner.h - 1
	ui.fill_at(c, inner, inner.x, horizon_y, inner.w, 1, ui.COLORS.bevel_dark)
	for i in 0 ..= 8 {
		u := f32(i) / 8
		tx := inner.x + int(math.round(u * f32(max(inner.w - 1, 1))))
		tick_h := 4 if i % 2 == 0 else 2
		ui.fill_at(c, inner, tx, horizon_y - tick_h + 1, 1, tick_h, ui.COLORS.border)
	}
	letters := [4]string{"N", "E", "S", "W"}
	text_y := inner.y + inner.h - ui.GLYPH_H - 3
	for letter, i in letters {
		u := (f32(i) + 0.5) / 4
		lx := inner.x + int(math.round(u * f32(inner.w))) - ui.text_width(letter) / 2
		ui.text_at(c, inner, lx, text_y, letter, ui.COLORS.border)
	}

	// Sun disc at the direction's dome position.
	su, sv := scene.sun_dome_from_direction(sun_dir)
	sx := r.x + int(math.round(su * f32(max(r.w - 1, 1))))
	sy := r.y + int(math.round(sv * f32(max(r.h - 1, 1))))
	ui.disc(c, inner, sx, sy, 3, ui.linear_rgb_u32(sun_color), ui.COLORS.border)

	if active {
		ui.draw_border(c, clip, r, ui.COLORS.accent)
		ui.draw_border(c, clip, ui.Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}, ui.COLORS.accent)
	}
}

sky_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	k := s.sky

	sun_dir := sky_sun_dir(s)
	sun_color := sky_sun_color(s)
	sun_changed := false
	dragging := c.pointer.down && !c.pointer.pressed

	// The dome handle: press, drag (clamped to the rectangle) and release.
	dome_r := ui.Rect{X, panellayout.SKY_DOME_Y, W, panellayout.SKY_DOME_H}
	blocked := c.modal
	dome_hit := !blocked && ui.inside(dome_r, c.pointer.x, c.pointer.y)
	if dome_hit do c.over = true
	if !blocked && c.pointer.pressed && dome_hit {
		c.active = SKY_DOME_ID
		c.changed = true
	}
	if !blocked && c.active == SKY_DOME_ID && c.pointer.down {
		u := clamp(f32(c.pointer.x - dome_r.x) / f32(max(dome_r.w - 1, 1)), 0, 1)
		v := clamp(f32(c.pointer.y - dome_r.y) / f32(max(dome_r.h - 1, 1)), 0, 1)
		dir := scene.sun_direction_from_dome(u, v)
		if dir != sun_dir {
			sun_dir = dir
			sun_changed = true
			c.changed = true
		}
	}
	if !blocked && c.pointer.released && c.active == SKY_DOME_ID {
		c.active = 0
		c.changed = true
	}
	ui.tooltip(c, X, panellayout.SKY_DOME_Y, W, panellayout.SKY_DOME_H,
		"Drag the sun to set heading and height")

	// The original sky controls, compacted above the sun colour field.
	k.sun_disc = ui.toggle(c, 70, X, panellayout.SKY_SUN_DISC_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_SUN_DISC_LABEL, k.sun_disc)
	ui.tooltip(c, X, panellayout.SKY_SUN_DISC_Y, W, panellayout.SKY_ROW_H,
		"Show the sun as a disc in the sky")
	k.sun_glow = ui.slider(c, 71, X, panellayout.SKY_GLOW_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_GLOW_LABEL, k.sun_glow, 0, 1)
	ui.tooltip(c, X, panellayout.SKY_GLOW_Y, W, panellayout.SKY_ROW_H, "Glow around the sun")
	k.horizon_glow = ui.slider(c, 72, X, panellayout.SKY_HORIZ_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_HORIZ_LABEL, k.horizon_glow, 0, 1)
	ui.tooltip(c, X, panellayout.SKY_HORIZ_Y, W, panellayout.SKY_ROW_H,
		"Brighten the horizon on the sun's side")
	k.haze = ui.slider(c, 73, X, panellayout.SKY_HAZE_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_HAZE_LABEL, k.haze, 0, 0.1)
	ui.tooltip(c, X, panellayout.SKY_HAZE_Y, W, panellayout.SKY_ROW_H, "Fade far things into the sky")

	if ui.button(c, SKY_FROM_HERE_ID, X, panellayout.SKY_FROM_HERE_Y, W, panellayout.SKY_FROM_HERE_H,
		panellayout.SKY_FROM_HERE_LABEL) {
		dir := scene.sun_from_camera(s.camera)
		if dir != sun_dir {
			sun_dir = dir
			sun_changed = true
		}
	}
	ui.tooltip(c, X, panellayout.SKY_FROM_HERE_Y, W, panellayout.SKY_FROM_HERE_H,
		"Put the sun behind the camera, onto what you see")

	// The sun's full colour, then how bright it is.
	edited_color := ui.color_field(c, SKY_COLOR_ID, X, panellayout.SKY_COLOR_Y, W,
		panellayout.SKY_COLOR_LABEL, sun_color)
	if edited_color != sun_color {
		sun_color = edited_color
		sun_changed = true
	}
	ui.tooltip(c, X, panellayout.SKY_COLOR_Y, W, ui.COLOR_FIELD_H, "Colour of the sun")

	strength := max(sun_color[0], sun_color[1], sun_color[2])
	new_strength := ui.slider(c, SKY_STRENGTH_ID, X, panellayout.SKY_STRENGTH_Y, W,
		panellayout.SKY_STRENGTH_H, panellayout.SKY_STRENGTH_LABEL, strength, 0, 2)
	if new_strength != strength {
		if strength > 1e-5 {
			sun_color = sun_color * (new_strength / strength)
		} else {
			sun_color = {new_strength, new_strength, new_strength}
		}
		sun_changed = true
	}
	ui.tooltip(c, X, panellayout.SKY_STRENGTH_Y, W, panellayout.SKY_STRENGTH_H,
		"How bright the sun shines, from 0 to 2")

	// Exposure in stops: 0 leaves the picture as it was, +1 doubles the brightness.
	k.exposure = ui.slider(c, SKY_EXPOSURE_ID, X, panellayout.SKY_EXPOSURE_Y, W,
		panellayout.SKY_EXPOSURE_H, panellayout.SKY_EXPOSURE_LABEL, k.exposure,
		panellayout.SKY_EXPOSURE_MIN, panellayout.SKY_EXPOSURE_MAX)
	ui.tooltip(c, X, panellayout.SKY_EXPOSURE_Y, W, panellayout.SKY_EXPOSURE_H,
		"Exposure in stops: 0 normal, +1 twice as bright, -1 half")

	draw_sky_dome(c, s, dome_r, sun_dir, sun_color, c.active == SKY_DOME_ID && c.pointer.down)

	ui.label(c, X, panellayout.SKY_HINT_Y, panellayout.SKY_HINT_LINE1, true)

	dragging = dragging || ui.color_picking(c)   // one colour picker session, one undo step
	if sun_changed {
		scene.set_sun(s, history, sun_dir, sun_color, dragging = dragging)
	}
	scene.set_sky(s, history, k, dragging = dragging)   // one drag, one undo step
	return selected
}
