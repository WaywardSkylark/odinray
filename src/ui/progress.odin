// SPDX-License-Identifier: MIT
// A filled progress bar; the caller owns the label text.
package ui

progress_bar :: proc(
	c: ^Context, x, y, w, h: int, value: f32, text: string = "",
	clip: ^Rect = nil,
) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	fill_at(c, r, r.x, r.y, r.w, r.h, COLORS.background)
	fill_at(c, r, r.x + 1, r.y + 1, int(f32(r.w - 2) * clamp(value, 0, 1)), r.h - 2, COLORS.accent)
	draw_border(c, r, r, COLORS.border)
	if text != "" {
		tw := text_width(text)
		text_at(c, r, r.x + max((r.w - tw) / 2, PAD), r.y + (r.h - GLYPH_H) / 2, text, COLORS.text)
	}
}
