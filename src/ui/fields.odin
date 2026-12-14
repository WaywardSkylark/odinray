// SPDX-License-Identifier: MIT
// Sliders, colour fields and tabs for the immediate-mode kit.
package ui

import "core:fmt"
import "core:math"

SLIDER_NAME_W :: 30
SLIDER_VALUE_W :: 38
COLOR_FIELD_H :: 76
COLOR_ROW_Y :: 20
COLOR_ROW_H :: 18
TAB_H :: 22

// UI values are linear light.  The framebuffer is sRGB, so this is the same curve as maths.pack_rgb.
linear_to_srgb8 :: proc(v: f32) -> u32 {
	c := clamp(v, 0, 1)
	s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1.0 / 2.4) - 0.055
	return u32(s * 255 + 0.5)
}

linear_rgb_u32 :: proc(rgb: [3]f32) -> u32 {
	return linear_to_srgb8(rgb[0]) << 16 | linear_to_srgb8(rgb[1]) << 8 | linear_to_srgb8(rgb[2])
}

slider :: proc(
	c: ^Context, id, x, y, w, h: int, name: string,
	value, min_v, max_v: f32, clip: ^Rect = nil,
) -> f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return value
	blocked := c.modal
	if !blocked && inside(r, c.pointer.x, c.pointer.y) do c.over = true
	tx := r.x + SLIDER_NAME_W + PAD
	tw := max(r.w - SLIDER_NAME_W - SLIDER_VALUE_W - 2 * PAD, 8)
	tr := Rect{tx, r.y + r.h / 2 - 4, tw, 8}
	hit := !blocked && inside(tr, c.pointer.x, c.pointer.y)
	if !blocked && c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	v := value
	if !blocked && c.active == id && c.pointer.down {
		v = clamp(min_v + (f32(c.pointer.x - tx) / f32(tw)) * (max_v - min_v), min_v, max_v)
		c.changed = true
	}
	if !blocked && c.pointer.released && c.active == id do c.active = 0
	draw_bevel(c, r, tr, COLORS.field, false)
	frac := (v - min_v) / max_v_min(min_v, max_v)
	frac = clamp(frac, 0, 1)
	fill_color := COLORS.accent
	if c.active == id && c.pointer.down do fill_color = COLORS.pressed
	fill_at(c, r, tr.x + 2, tr.y + 2, int(f32(tr.w - 4) * frac), tr.h - 4, fill_color)
	text_at(c, r, r.x, r.y + (r.h - GLYPH_H) / 2, name, COLORS.dim)
	num := fmt.tprintf("%.3g", v)
	text_at(c, r, r.x + r.w - SLIDER_VALUE_W, r.y + (r.h - GLYPH_H) / 2, num, COLORS.text)
	return v
}

max_v_min :: proc(min_v, max_v: f32) -> f32 {
	d := max_v - min_v
	return d if math.abs(d) > 1e-9 else 1
}

swatch :: proc(c: ^Context, x, y, w, h: int, rgb: u32, clip: ^Rect = nil) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	fill_at(c, r, r.x, r.y, r.w, r.h, rgb)
	draw_border(c, r, r, COLORS.border)
}

color_field :: proc(
	c: ^Context, id, x, y, w: int, name: string, color: [3]f32,
	clip: ^Rect = nil,
) -> [3]f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, COLOR_FIELD_H})
	if r.w <= 0 || r.h <= 0 do return color
	label(c, r.x, r.y, name, false, &r)
	swatch(c, r.x + r.w - 40, r.y, 40, 14, linear_rgb_u32(color), &r)
	out := color
	out[0] = slider(c, id, r.x, r.y + COLOR_ROW_Y, r.w, COLOR_ROW_H, "R", out[0], 0, 1, &r)
	out[1] = slider(c, id + 1, r.x, r.y + COLOR_ROW_Y + COLOR_ROW_H, r.w, COLOR_ROW_H, "G", out[1], 0, 1, &r)
	out[2] = slider(c, id + 2, r.x, r.y + COLOR_ROW_Y + 2 * COLOR_ROW_H, r.w, COLOR_ROW_H, "B", out[2], 0, 1, &r)
	return out
}

tabs :: proc(c: ^Context, id, x, y, w: int, names: []string, current: int) -> int {
	if len(names) == 0 do return current
	tw := w / len(names)
	result := current
	for name, i in names {
		r := Rect{x + i * tw, y, tw, TAB_H}
		hit := !c.modal && inside(r, c.pointer.x, c.pointer.y)
		if hit do c.over = true
		if !c.modal && c.pointer.pressed && hit {
			c.active = id + i
			c.changed = true
		}
		if !c.modal && c.pointer.released && c.active == id + i {
			c.active = 0
			if hit {
				result = i
				c.changed = true
			}
		}
		fill := COLORS.button
		pressed := c.active == id + i && c.pointer.down
		if pressed do fill = COLORS.pressed
		else if i == result do fill = COLORS.accent
		else if hit do fill = COLORS.hover
		draw_bevel(c, r, r, fill, !pressed && i != result)
		tw_text := text_width(name)
		text_at(c, r, r.x + (r.w - tw_text) / 2, r.y + (r.h - GLYPH_H) / 2, name, COLORS.text)
	}
	return result
}
