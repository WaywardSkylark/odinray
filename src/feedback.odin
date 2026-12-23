// SPDX-License-Identifier: GPL-2.0-or-later
// The bottom line belongs to the helper. Keep complete messages after a short notice.
package main

import "core:fmt"
import "src:panellayout"
import "src:ui"

Feedback_Text :: struct {
	buf: [1088]u8,
	n: int,
}
Feedback :: struct {
	log: [8]Feedback_Text,
	count, index, page: int,
	tip: Feedback_Text,
	open: bool,
	game_tab: int,
}

feedback: Feedback
GAME_FAILED :: "Game! failed. Open Log."
ID_LOG :: 950

remember_message :: proc(f: ^Feedback, message: string) {
	if message == "" do return
	for i := len(f.log) - 1; i > 0; i -= 1 do f.log[i] = f.log[i-1]
	f.log[0].n = copy(f.log[0].buf[:], message)
	f.count = min(f.count+1, len(f.log))
	f.index, f.page = 0, 0
}

game_failure :: proc(message: string) -> string {
	remember_message(&feedback, fmt.tprintf("Game! failed. %s", message))
	feedback.game_tab = panel_tab
	return GAME_FAILED
}

// Use whole glyphs, keeping the end that distinguishes numbered copies.
shelf_label :: proc(name: string, width: int) -> string {
	cells := max(width / ui.GLYPH_W, 0)
	if ui.text_width(name) <= width do return name
	dots := "..."
	if cells <= 3 do return dots[:cells]
	head := (cells-3+1)/2
	tail := ui.text_width(name)/ui.GLYPH_W - (cells-3-head)
	a, b, n := 0, len(name), 0
	for _, i in name {
		if n == head do a = i
		if n == tail { b = i; break }
		n += 1
	}
	return fmt.tprintf("%s...%s", name[:a], name[b:])
}

// A log entry may be a single long path. Page by glyph count, including the last
// character, without depending on spaces or the clipped speech bubble.
message_page :: proc(message: string, cells, page: int) -> string {
	start := 0
	n := 0
	for _, i in message {
		if n == page*cells do start = i
		if n == (page+1)*cells do return message[start:i]
		n += 1
	}
	return message[start:]
}

draw_log :: proc(c: ^ui.Context, f: ^Feedback, y: int) {
	clip := ui.viewport(c)
	ui.fill_at(c, clip, 2, y+1, c.w-24, 40, ui.COLORS.field)
	first := -1 if f.tip.n > 0 else 0
	f.index = clamp(f.index, first, max(f.count-1, 0))
	msg := &f.tip if f.index < 0 else &f.log[f.index]
	text := string(msg.buf[:msg.n])
	cells := (c.w-38)/ui.GLYPH_W
	last := max(0,(ui.text_width(text)/ui.GLYPH_W-1)/cells)
	f.page = clamp(f.page, 0, last)
	ui.text_at(c, clip, 7, y+6, message_page(text, cells, f.page), ui.COLORS.text)
	label := fmt.tprintf("Message %d/%d", f.index+1, f.count) if f.index >= 0 else "Last tip"
	ui.text_at(c, clip, 7, y+25, fmt.tprintf("%s    Page %d/%d",label,f.page+1,last+1),ui.COLORS.text)
	if ui.block_button(c, ID_LOG+1, {211,y+20,58,17}, "Older", enabled = f.index+1 < f.count) {
		f.index += 1
		f.page = 0
	}
	if ui.block_button(c, ID_LOG+2, {275,y+20,58,17}, "Newer", enabled = f.index > first) {
		f.index -= 1
		f.page = 0
	}
	if ui.block_button(c, ID_LOG+3, {345,y+20,52,17}, "< Page", enabled = f.page > 0) do f.page -= 1
	if ui.block_button(c, ID_LOG+4, {403,y+20,52,17}, "Page >", enabled = f.page < last) do f.page += 1
	if ui.block_button(c, ID_LOG+5, {c.w-95,y+20,65,17}, "Done") do f.open = false
}

helper_rect :: proc(w,h: int, open: bool) -> ui.Rect {
	if !open do return {3,h-11,w-24,10}
	if panellayout.helper_below(h) do return {4,h-34,w-68,32}
	// Keep the full stamp row at minimum height.
	x := panellayout.stamp_x(9)+3
	return {x,h-42,w-x-24,40}
}

draw_feedback :: proc(c: ^ui.Context, text: string) {
	r := helper_rect(c.w,c.h,tray_open)
	if !tray_open {
		ui.fill_at(c,r,r.x,r.y,r.w,r.h,ui.COLORS.field)
		ui.text_at(c,r,r.x+2,r.y+1,shelf_label(text,r.w-4),ui.COLORS.text)
		return
	}
	// Small windows keep the smiley and log button in the same column.
	compact := !panellayout.helper_below(c.h)
	tx := r.x+30
	ui.fill_at(c,r,r.x,r.y,r.w,21 if compact else r.h,ui.COLORS.bevel_dark)
	ui.helper(c,r,r.x+12,r.y+(10 if compact else 15))
	ui.fill_at(c,r,tx,r.y,r.w-30,r.h,ui.COLORS.field)
	width := r.w-36
	rows := r.h/10
	lines := ui.tooltip_lines(text,width)
	for line,i in lines {
		if i >= rows do break
		shown := line
		if i == rows-1 && len(lines)>rows do shown = fmt.tprintf("%s...",message_page(line,width/ui.GLYPH_W-3,0))
		ui.text_at(c,r,tx+3,r.y+1+i*10,shown,ui.COLORS.text)
	}
}

// Let the kit track the hover delay. Redirect only the final paint pass.
panel_overlays :: proc(c: ^ui.Context) {
	ui.overlays(c, dock_tip = true)
	if c.overlay.tip_active && !feedback.open && !c.pointer.down {
		feedback.tip.n = copy(feedback.tip.buf[:], c.overlay.tip_text)
		draw_feedback(c, c.overlay.tip_text)
	}
}
