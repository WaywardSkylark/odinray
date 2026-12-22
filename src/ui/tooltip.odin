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
	// under an open box: the box, not this control, is under the pointer
	under_box := c.tip_avoid.w > 0 && !c.in_box && inside(c.tip_avoid, c.pointer.x, c.pointer.y)
	if c.modal || under_box || !inside(r, c.pointer.x, c.pointer.y) {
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
		c.overlay.tip_in_box = c.in_box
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
	in_box := c.in_box
	c.in_box = c.overlay.tip_in_box
	box := tooltip_box(c, c.overlay.tip_rect, c.overlay.tip_text, c.overlay.tip_beside)
	c.in_box = in_box
	if box.w == 0 do return
	draw_bevel(c, box, box, COLORS.hover, true)
	for line, i in tooltip_lines(c.overlay.tip_text, box.w - 2 * PAD) {
		text_at(c, box, box.x + PAD, box.y + PAD + i * GLYPH_H, line, COLORS.text)
	}
}

// Where a hint for control r goes: whole on screen and clear of r, so it never hides what the
// pointer is on, and clear of an open box (c.tip_avoid) when there is a place that is. Tried in
// order: beside (when asked), above, below, right, left, then under or over the box. With a box
// open and no place clear of it, there is no tip (a zero rect).
tooltip_box :: proc(c: ^Context, r: Rect, text: string, beside := -1) -> Rect {
	lines := tooltip_lines(text, max(c.w - 4 * PAD, GLYPH_W))
	tw := 0
	for l in lines do tw = max(tw, text_width(l))
	bw := min(max(tw + 2 * PAD, 40), c.w)
	bh := min(len(lines) * GLYPH_H + 2 * PAD, c.h)
	level := clamp(r.y + (r.h - bh) / 2, 0, max(c.h - bh, 0))
	bx := clamp(r.x, 0, max(c.w - bw, 0))
	tries: [7]Rect
	n := 0
	if beside >= 0 {
		tries[n] = {min(max(beside, r.x + r.w + PAD), max(c.w - bw, 0)), level, bw, bh}
		n += 1
	}
	for t in ([4]Rect{{bx, r.y - bh - PAD, bw, bh}, {bx, r.y + r.h + PAD, bw, bh}, {r.x + r.w + PAD, level, bw, bh}, {r.x - PAD - bw, level, bw, bh}}) {
		tries[n] = t
		n += 1
	}
	if a := c.tip_avoid; a.w > 0 {
		tries[n], tries[n + 1] = {bx, a.y + a.h + PAD, bw, bh}, {bx, a.y - bh - PAD, bw, bh}
		n += 2
	}
	overlaps :: proc(a, b: Rect) -> bool { return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h }
	on_screen :: proc(c: ^Context, b: Rect) -> bool { return b.x >= 0 && b.y >= 0 && b.x + b.w <= c.w && b.y + b.h <= c.h }
	for t in tries[:n] do if on_screen(c, t) && !overlaps(t, r) && !(c.tip_avoid.w > 0 && !c.in_box && overlaps(t, c.tip_avoid)) do return t
	if c.tip_avoid.w > 0 && !c.in_box do return {}
	for t in tries[:n] do if on_screen(c, t) && !overlaps(t, r) do return t
	return {bx, clamp(r.y - bh - PAD, 0, max(c.h - bh, 0)), bw, bh}
}
