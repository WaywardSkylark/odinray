// SPDX-License-Identifier: MIT
// Hover hint, drawn in the end-of-frame overlay pass.  The caller supplies time.
package ui

TOOLTIP_DELAY :: f32(0.6)

tooltip :: proc(c: ^Context, x, y, w, h: int, hint: string, clip: ^Rect = nil) {
	r := intersect(clip_rect(c, clip), {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	if c.modal || !inside(r, c.pointer.x, c.pointer.y) {
		if c.tooltip_rect == r {
			c.tooltip_rect = {}
			c.tooltip_text = ""
			c.overlay.tip_active = false
		}
		return
	}
	c.tooltip_seen = true
	if c.tooltip_rect != r || c.tooltip_text != hint {
		c.tooltip_rect = r
		c.tooltip_text = hint
		c.tooltip_start = c.time
	}
	if c.time >= c.tooltip_start && c.time - c.tooltip_start >= TOOLTIP_DELAY {
		c.overlay.tip_active = true
		c.overlay.tip_rect = r
		c.overlay.tip_text = hint
	}
}

draw_tooltip :: proc(c: ^Context) {
	// The control under the pointer went away (a button that removed itself): so does its hint.
	if !c.tooltip_seen {
		c.overlay.tip_active = false
		c.tooltip_rect = {}
		c.tooltip_text = ""
	}
	c.tooltip_seen = false
	if !c.overlay.tip_active do return
	if c.modal || !inside(c.overlay.tip_rect, c.pointer.x, c.pointer.y) {
		c.overlay.tip_active = false
		return
	}
	tw := text_width(c.overlay.tip_text) + 2 * PAD
	bw := clamp(tw, 40, max(c.w, 40))
	bh := GLYPH_H + 2 * PAD
	bx := clamp(c.overlay.tip_rect.x, 0, max(c.w - bw, 0))
	by := c.overlay.tip_rect.y - bh - PAD
	if by < 0 do by = c.overlay.tip_rect.y + c.overlay.tip_rect.h + PAD
	by = clamp(by, 0, max(c.h - bh, 0))
	box := Rect{bx, by, bw, bh}
	fill_at(c, box, box.x, box.y, box.w, box.h, COLORS.pressed)
	draw_border(c, box, box, COLORS.border)
	text_at(c, box, box.x + PAD, box.y + PAD, c.overlay.tip_text, COLORS.text)
}
