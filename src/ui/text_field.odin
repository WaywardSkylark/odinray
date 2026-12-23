// SPDX-License-Identifier: GPL-2.0-or-later
// A single-line text field.  The caller owns the buffer and fills Context.text_input.
package ui

text_field :: proc(
	c: ^Context, id, x, y, w, h: int, buffer: []u8, length: ^int,
	clip: ^Rect = nil,
) -> bool {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return false
	blocked := menu_held(c)
	hit := !pointer_held(c) && inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over, c.over_text = true, true
	if !blocked && c.pointer.pressed {
		if hit {
			if c.focus_id != id {
				c.focus_id = id
				c.text_fresh = true   // like a number field: typing replaces the whole name
				c.text_start_len = min(length^, len(c.text_start))
				for i in 0 ..< c.text_start_len do c.text_start[i] = buffer[i]
			}
		} else if c.focus_id == id {
			c.focus_id = 0
		}
	}
	committed := false
	if !blocked && c.focus_id == id {
		if c.text_input.cancel {
			for i in 0 ..< c.text_start_len do buffer[i] = c.text_start[i]
			length^ = c.text_start_len
			c.focus_id = 0
		} else if c.text_input.submit {
			c.focus_id = 0
			committed = true
		} else {
			if c.text_input.backspace && length^ > 0 {
				length^ = 0 if c.text_fresh else length^ - 1
				c.text_fresh = false
			}
			for b in c.text_input.bytes {
				if b < 32 || b >= 127 do continue
				if c.text_fresh do length^ = 0
				c.text_fresh = false
				if length^ < len(buffer) {
					buffer[length^] = b
					length^ += 1
					c.changed = true
				}
			}
		}
	}
	// Raised at rest like a number field; sunken, white and framed in orange while typing.
	editing := c.focus_id == id
	draw_bevel(c, r, r, COLORS.editing if editing else COLORS.field, !editing)
	if editing {
		draw_border(c, r, r, COLORS.accent)
		draw_border(c, r, Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}, COLORS.accent)
	}
	text := string(buffer[:min(length^, len(buffer))])
	text_at(c, r, r.x + PAD, r.y + (r.h - GLYPH_H) / 2, text, COLORS.text)
	if c.focus_id == id {
		cx := r.x + PAD + min(length^, len(buffer)) * GLYPH_W
		fill_at(c, r, cx, r.y + 3, 1, r.h - 6, COLORS.accent)
	}
	return committed
}
