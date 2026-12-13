// SPDX-License-Identifier: MIT
// A small immediate-mode kit over the bitmap framebuffer.  No project or SDL imports.
package ui

import "core:fmt"

Pointer :: struct {
	x, y:     int,
	down:     bool,
	pressed:  bool,
	released: bool,
	wheel:    int,
}

Context :: struct {
	framebuffer: []u32,
	w, h:        int,
	pointer:     Pointer,
	active:      int,
	changed:     bool,
	over:        bool,
	scroll:      int,   // the one list's scroll offset
}

Rect :: struct { x, y, w, h: int }

Colors :: struct {
	background, border, text, dim, hover, pressed, accent: u32,
}

COLORS :: Colors{
	background = 0x001C1F26,
	border     = 0x003A4150,
	text       = 0x00E6E9EF,
	dim        = 0x008B93A3,
	hover      = 0x002A303B,
	pressed    = 0x003A4456,
	accent     = 0x00FFE040,
}

ROW_H :: 11
PAD :: 4

inside :: proc(r: Rect, x, y: int) -> bool {
	return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h
}

viewport :: proc(c: ^Context) -> Rect {
	return {0, 0, c.w, c.h}
}

intersect :: proc(a, b: Rect) -> Rect {
	x0 := max(a.x, b.x)
	y0 := max(a.y, b.y)
	x1 := min(a.x + a.w, b.x + b.w)
	y1 := min(a.y + a.h, b.y + b.h)
	if x1 <= x0 || y1 <= y0 do return {}
	return {x0, y0, x1 - x0, y1 - y0}
}

clip_rect :: proc(c: ^Context, clip: ^Rect) -> Rect {
	r := viewport(c)
	if clip != nil do r = intersect(r, clip^)
	return r
}

fill_at :: proc(c: ^Context, clip: Rect, x, y, w, h: int, color: u32) {
	r := intersect(clip, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	fill_rect(c.framebuffer, c.w, c.h, r.x, r.y, r.w, r.h, color)
}

text_at :: proc(c: ^Context, clip: Rect, x, y: int, text: string, color: u32) {
	cx := x
	for r in text {
		cell: [GLYPH_W * GLYPH_H]u32
		ch := u8(r)
		if r > 255 do ch = '?'
		s := [1]u8{ch}
		draw_text(cell[:], GLYPH_W, GLYPH_H, 0, 0, string(s[:]), color)
		for py in 0 ..< GLYPH_H {
			for px in 0 ..< GLYPH_W {
				p := cell[py * GLYPH_W + px]
				if p == 0 do continue
				at := intersect(clip, {cx + px, y + py, 1, 1})
				if at.w > 0 do c.framebuffer[at.y * c.w + at.x] = p
			}
		}
		cx += GLYPH_W
	}
}

draw_border :: proc(c: ^Context, clip: Rect, r: Rect, color: u32) {
	fill_at(c, clip, r.x, r.y, r.w, 1, color)
	fill_at(c, clip, r.x, r.y + r.h - 1, r.w, 1, color)
	fill_at(c, clip, r.x, r.y, 1, r.h, color)
	fill_at(c, clip, r.x + r.w - 1, r.y, 1, r.h, color)
}

panel :: proc(c: ^Context, x, y, w, h: int, title: string, clip: ^Rect = nil) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	if inside(r, c.pointer.x, c.pointer.y) do c.over = true
	fill_at(c, cr, r.x, r.y, r.w, r.h, COLORS.background)
	draw_border(c, cr, r, COLORS.border)
	if title != "" do text_at(c, r, r.x + PAD, r.y + PAD, title, COLORS.text)
}

label :: proc(c: ^Context, x, y: int, text: string, dim := false, clip: ^Rect = nil) {
	cr := clip_rect(c, clip)
	color := COLORS.text
	if dim do color = COLORS.dim
	text_at(c, cr, x, y, text, color)
}

button :: proc(c: ^Context, id, x, y, w, h: int, text: string, clip: ^Rect = nil) -> bool {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return false
	hit := inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	fired := false
	if c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			fired = true
			c.changed = true
		}
	}
	fill := COLORS.background
	if c.active == id && c.pointer.down do fill = COLORS.pressed
	else if hit do fill = COLORS.hover
	fill_at(c, cr, r.x, r.y, r.w, r.h, fill)
	draw_border(c, cr, r, COLORS.border)
	tw := text_width(text)
	text_at(c, r, r.x + (r.w - tw) / 2, r.y + (r.h - GLYPH_H) / 2, text, COLORS.text)
	return fired
}

toggle :: proc(c: ^Context, id, x, y, w, h: int, text: string, on: bool, clip: ^Rect = nil) -> bool {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return on
	hit := inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	changed := false
	if c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			changed = true
			c.changed = true
		}
	}
	fill := COLORS.background
	if c.active == id && c.pointer.down do fill = COLORS.pressed
	else if hit do fill = COLORS.hover
	if on do fill = COLORS.accent
	fill_at(c, cr, r.x, r.y, r.w, r.h, fill)
	draw_border(c, cr, r, COLORS.border)
	text_at(c, r, r.x + PAD, r.y + (r.h - GLYPH_H) / 2, text, COLORS.background if on else COLORS.text)   // dark on the accent
	if changed do return !on
	return on
}

list :: proc(c: ^Context, id, x, y, w, h: int, rows: []string, selected: int, clip: ^Rect = nil) -> int {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return -1
	hit := inside(r, c.pointer.x, c.pointer.y)
	if hit {
		c.over = true
		if c.pointer.wheel != 0 {
			content := len(rows) * ROW_H
			if content > h {
				c.scroll = clamp(c.scroll - c.pointer.wheel * ROW_H, 0, content - h)
				c.changed = true
			}
		}
	}
	if c.pointer.pressed && hit do c.active = id
	clicked := -1
	if c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			clicked = (c.pointer.y - y + c.scroll) / ROW_H
			if clicked < 0 || clicked >= len(rows) do clicked = -1
			if clicked >= 0 do c.changed = true
		}
	}
	fill_at(c, r, r.x, r.y, r.w, r.h, COLORS.background)
	draw_border(c, r, r, COLORS.border)
	for text, i in rows {
		ry := r.y + i * ROW_H - c.scroll
		if ry + ROW_H <= r.y || ry >= r.y + r.h do continue
		if i == selected do fill_at(c, r, r.x + 1, ry, r.w - 2, ROW_H, COLORS.pressed)
		text_at(c, r, r.x + PAD, ry + 2, text, COLORS.text)
	}
	return clicked
}

number_field :: proc(
	c: ^Context, id, x, y, w, h: int, name: string,
	value, min_v, max_v, step: f32, clip: ^Rect = nil,
) -> f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return value
	if inside(r, c.pointer.x, c.pointer.y) do c.over = true
	label(c, r.x, r.y + (r.h - GLYPH_H) / 2, name, false, &r)
	minus := Rect{r.x + 38, r.y + 1, 20, r.h - 2}
	plus := Rect{r.x + r.w - 22, r.y + 1, 20, r.h - 2}
	v := value
	if button(c, id, minus.x, minus.y, minus.w, minus.h, "-", &r) {
		v = clamp(v - step, min_v, max_v)
		c.changed = true
	}
	if button(c, id + 1, plus.x, plus.y, plus.w, plus.h, "+", &r) {
		v = clamp(v + step, min_v, max_v)
		c.changed = true
	}
	text := fmt.tprintf("%.3g", v)
	text_at(c, r, r.x + 62, r.y + (r.h - GLYPH_H) / 2, text, COLORS.text)
	return v
}

demo :: proc(fb: []u32, w, h: int) {
	c := Context{framebuffer = fb, w = w, h = h}
	panel(&c, 8, 8, 196, h - 16, "Shapes")
	names := []string{"Sphere", "Box", "Cylinder", "Torus", "Plane", "Group"}
	_ = list(&c, 1, 14, 30, 184, 70, names, 2)
	label(&c, 14, 108, "Position", true)
	_ = number_field(&c, 10, 14, 120, 184, 22, "X", 0, -10, 10, 0.5)
	_ = number_field(&c, 20, 14, 146, 184, 22, "Y", 1, -10, 10, 0.5)
	_ = number_field(&c, 30, 14, 172, 184, 22, "Z", 0, -10, 10, 0.5)
	_ = button(&c, 40, 14, h - 62, 86, 22, "Add")
	_ = button(&c, 50, 108, h - 62, 86, 22, "Delete")
	_ = toggle(&c, 60, 14, h - 34, 120, 18, "Grid", true)
}
