// SPDX-License-Identifier: GPL-2.0-or-later
// A filled progress bar; the caller owns the label text.
package ui

progress_bar :: proc(
	c: ^Context, x, y, w, h: int, value: f32, text: string = "",
	clip: ^Rect = nil,
) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	draw_bevel(c, r, r, COLORS.background, false)
	fill_at(c, r, r.x + 2, r.y + 2, int(f32(r.w - 4) * clamp(value, 0, 1)), r.h - 4, COLORS.accent)
	if text != "" {
		tw := text_width(text)
		text_at(c, r, r.x + max((r.w - tw) / 2, PAD), r.y + (r.h - GLYPH_H) / 2, text, COLORS.text)
	}
}
