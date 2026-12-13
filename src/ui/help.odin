// SPDX-License-Identifier: MIT
// A scrollable key/description help panel.
package ui

Help_Pair :: struct { key, description: string }

HELP_ROW_H :: 14
HELP_KEY_W :: 76

help_panel :: proc(
	c: ^Context, id, x, y, w, h: int, title: string, pairs: []Help_Pair,
	scroll: ^int, clip: ^Rect = nil,
) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	blocked := c.modal
	header := 18
	body := Rect{r.x + 1, r.y + header, r.w - 2, r.h - header - 1}
	if body.w <= 0 || body.h <= 0 do return
	hit := !blocked && inside(body, c.pointer.x, c.pointer.y)
	if hit {
		c.over = true
		if c.pointer.wheel != 0 {
			content := len(pairs) * HELP_ROW_H
			if content > body.h {
				scroll^ = clamp(scroll^ - c.pointer.wheel * HELP_ROW_H, 0, content - body.h)
				c.changed = true
			}
		}
	}
	scroll^ = clamp(scroll^, 0, max(len(pairs) * HELP_ROW_H - body.h, 0))
	fill_at(c, r, r.x, r.y, r.w, r.h, COLORS.background)
	draw_border(c, r, r, COLORS.border)
	fill_at(c, r, r.x + 1, r.y + 1, r.w - 2, header - 1, COLORS.pressed)
	text_at(c, r, r.x + PAD, r.y + 5, title, COLORS.text)
	clip_save := body
	for pair, i in pairs {
		ry := body.y + i * HELP_ROW_H - scroll^
		if ry + HELP_ROW_H <= body.y || ry >= body.y + body.h do continue
		text_at(c, clip_save, body.x + PAD, ry + 3, pair.key, COLORS.accent)
		text_at(c, clip_save, body.x + HELP_KEY_W, ry + 3, pair.description, COLORS.dim)
	}
	_ = id
}
