// SPDX-License-Identifier: GPL-2.0-or-later
// A scrollable key/description help panel.
package ui

Help_Pair :: struct { key, description: string }

HELP_ROW_H :: 14

help_panel :: proc(
	c: ^Context, id, x, y, w, h: int, title: string, pairs: []Help_Pair,
	scroll: ^int, clip: ^Rect = nil,
) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	blocked := pointer_held(c)
	header := 18
	body := Rect{r.x + 1, r.y + header, r.w - 2, r.h - header - 1}
	if body.w <= 0 || body.h <= 0 do return
	// The key column fits the longest key; a description too long for the rest wraps onto more rows.
	key_w := 0
	for pair in pairs do key_w = max(key_w, text_width(pair.key))
	key_w += 3 * PAD
	rows := 0
	for pair in pairs do rows += len(tooltip_lines(pair.description, body.w - key_w - PAD))
	content := rows * HELP_ROW_H
	hit := !blocked && inside(body, c.pointer.x, c.pointer.y)
	if hit {
		c.over = true
		if c.pointer.wheel != 0 && content > body.h {
			scroll^ = clamp(scroll^ - c.pointer.wheel * HELP_ROW_H, 0, content - body.h)
			c.changed = true
		}
	}
	scroll^ = clamp(scroll^, 0, max(content - body.h, 0))
	draw_bevel(c, r, r, COLORS.background, true)
	draw_title_bar(c, r, r, title, r.y + 5)
	row := 0
	for pair in pairs {
		for line, k in tooltip_lines(pair.description, body.w - key_w - PAD) {
			ry := body.y + row * HELP_ROW_H - scroll^
			row += 1
			if ry + HELP_ROW_H <= body.y || ry >= body.y + body.h do continue
			if k == 0 do text_at(c, body, body.x + PAD, ry + 3, pair.key, COLORS.key)
			text_at(c, body, body.x + key_w, ry + 3, line, COLORS.dim)
		}
	}
	_ = id
}
