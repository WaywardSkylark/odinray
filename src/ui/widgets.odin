// SPDX-License-Identifier: MIT
// Dropdown and confirmation row for the immediate-mode kit.
package ui

dropdown :: proc(
	c: ^Context, id, x, y, w, h: int, names: []string, current: int,
	clip: ^Rect = nil,
) -> int {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return current
	open := c.open_id == id
	hit := inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if c.pointer.pressed && hit {
		if open {
			c.open_id = 0
		} else {
			c.open_id = id
			c.changed = true
		}
	}
	fill_at(c, r, r.x, r.y, r.w, r.h, COLORS.background)
	draw_border(c, r, r, COLORS.border)
	label := names[current] if current >= 0 && current < len(names) else ""
	text_at(c, r, r.x + PAD, r.y + (r.h - GLYPH_H) / 2, label, COLORS.text)
	text_at(c, r, r.x + r.w - PAD - GLYPH_W, r.y + (r.h - GLYPH_H) / 2, "v", COLORS.dim)
	if !open do return current
	row_h := ROW_H
	list := Rect{r.x, r.y + r.h, r.w, len(names) * row_h}
	if list.y + list.h > c.h && r.y - list.h >= 0 {
		list.y = r.y - list.h
	}
	list = intersect(list, cr)
	if list.w <= 0 || list.h <= 0 do return current
	fill_at(c, list, list.x, list.y, list.w, list.h, COLORS.background)
	draw_border(c, list, list, COLORS.border)
	for name, i in names {
		ry := list.y + i * row_h
		if ry + row_h <= list.y || ry >= list.y + list.h do continue
		row := Rect{list.x, ry, list.w, row_h}
		if c.pointer.pressed && inside(row, c.pointer.x, c.pointer.y) do c.active = id + 1 + i
		if i == current do fill_at(c, list, row.x + 1, row.y, row.w - 2, row_h, COLORS.pressed)
		text_at(c, list, row.x + PAD, row.y + 2, name, COLORS.text)
	}
	if c.pointer.released {
		for i in 0 ..< len(names) {
			if c.active == id + 1 + i {
				row := Rect{list.x, list.y + i * row_h, list.w, row_h}
				c.active = 0
				if inside(row, c.pointer.x, c.pointer.y) {
					c.open_id = 0
					c.changed = true
					return i
				}
			}
		}
	}
	if c.open_id == id && c.pointer.pressed && !inside(list, c.pointer.x, c.pointer.y) && !inside(r, c.pointer.x, c.pointer.y) {
		c.open_id = 0
	}
	return current
}

confirm :: proc(
	c: ^Context, id, x, y, w, h: int, yes_text, no_text: string,
	clip: ^Rect = nil,
) -> bool {
	half := w / 2
	if button(c, id, x, y, half, h, yes_text, clip) do return true
	_ = button(c, id + 1, x + half, y, w - half, h, no_text, clip)
	return false
}
