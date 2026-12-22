// SPDX-License-Identifier: GPL-2.0-or-later
// Hover hint, drawn in the end-of-frame overlay pass.  The caller supplies time.
package ui

import "core:strings"

TOOLTIP_DELAY :: f32(0.6)

// beside: the x where the tip starts, level with its control (the tool column puts its tips past
// the drawer, so they cover the picture and not the drawer's controls); -1 puts it above or below.
tooltip :: proc(c: ^Context, x, y, w, h: int, hint: string, clip: ^Rect = nil, beside := -1) {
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
		c.tooltip_text = string(c.tooltip_buf[:copy(c.tooltip_buf[:], hint)])
		c.tooltip_start = c.time
	}
	if c.time >= c.tooltip_start && c.time - c.tooltip_start >= TOOLTIP_DELAY {
		c.overlay.tip_active = true
		c.overlay.tip_rect = r
		c.overlay.tip_text = c.tooltip_text
		c.overlay.tip_beside = beside
	}
}

// The hint cut into lines no wider than width pixels, at spaces (temp allocator).
tooltip_lines :: proc(text: string, width: int) -> []string {
	most := max(width / GLYPH_W, 1)
	lines := make([dynamic]string, 0, 4, context.temp_allocator)
	rest := text
	for text_width(rest) > most * GLYPH_W {
		cut, n := len(rest), 0
		for i in 0 ..< len(rest) {
			if rest[i] & 0xC0 == 0x80 do continue   // inside a character
			if n > most do break
			if rest[i] == ' ' do cut = i
			n += 1
		}
		if cut == len(rest) {   // one word longer than the line: cut it
			cut, n = 0, 0
			for i in 0 ..< len(rest) {
				if rest[i] & 0xC0 == 0x80 do continue
				if n == most { cut = i; break }
				n += 1
			}
		}
		append(&lines, strings.trim_right_space(rest[:cut]))
		rest = strings.trim_left_space(rest[cut:])
	}
	append(&lines, rest)
	return lines[:]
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
	box := tooltip_box(c, c.overlay.tip_rect, c.overlay.tip_text, c.overlay.tip_beside)
	draw_bevel(c, box, box, COLORS.hover, true)
	for line, i in tooltip_lines(c.overlay.tip_text, box.w - 2 * PAD) {
		text_at(c, box, box.x + PAD, box.y + PAD + i * GLYPH_H, line, COLORS.text)
	}
}

// Where a hint for control r goes: whole on screen and clear of r, so it never hides what the
// pointer is on.
tooltip_box :: proc(c: ^Context, r: Rect, text: string, beside := -1) -> Rect {
	lines := tooltip_lines(text, max(c.w - 4 * PAD, GLYPH_W))
	tw := 0
	for l in lines do tw = max(tw, text_width(l))
	bw := min(max(tw + 2 * PAD, 40), c.w)
	bh := min(len(lines) * GLYPH_H + 2 * PAD, c.h)
	if beside >= 0 {
		bx := min(max(beside, r.x + r.w + PAD), max(c.w - bw, 0))
		by := clamp(r.y + (r.h - bh) / 2, 0, max(c.h - bh, 0))
		if bx >= r.x + r.w do return {bx, by, bw, bh}
	}
	bx := clamp(r.x, 0, max(c.w - bw, 0))
	by := r.y - bh - PAD
	if by < 0 do by = r.y + r.h + PAD
	if by + bh > c.h {   // no room above nor below: beside it, on whichever side has room
		by = clamp(r.y, 0, max(c.h - bh, 0))
		bx = r.x + r.w + PAD if r.x + r.w + PAD + bw <= c.w else max(r.x - PAD - bw, 0)
	}
	return {bx, by, bw, bh}
}
