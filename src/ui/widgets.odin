// SPDX-License-Identifier: GPL-2.0-or-later
// Dropdown and confirmation row for the immediate-mode kit.
package ui

import "src:sound"

dropdown :: proc(
	c: ^Context, id, x, y, w, h: int, names: []string, current: int,
	clip: ^Rect = nil,
) -> int {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return current
	current := current
	if c.pending_id == id && !c.modal_all {   // drawn all the same: the window may not draw again until the pointer moves
		current = c.pending_choice
		c.pending_id = 0
		c.pending_choice = 0
	}
	held := c.modal_all   // behind a box that holds everything: drawn with a dim label, taking nothing
	open := c.open_id == id && !held
	hit := (open || !pointer_held(c)) && !held && inside(r, c.pointer.x, c.pointer.y)   // not through another open list
	if hit do c.over = true
	if c.pointer.pressed && hit {
		if open do menu_close(c)
		else do menu_open(c, id)
		open = !open
		c.click_taken = true
	}
	draw_bevel(c, r, r, COLORS.hover if hit else COLORS.button, !(open && c.pointer.down))
	label := names[current] if current >= 0 && current < len(names) else ""
	text_at(c, r, r.x + PAD, r.y + (r.h - GLYPH_H) / 2, label, COLORS.dim if held else COLORS.text)
	// A raised arrow button at the right end: the list opens downwards.
	ab := Rect{r.x + r.w - 14, r.y + 2, 12, r.h - 4}
	draw_bevel(c, r, ab, COLORS.button, !(open && c.pointer.down))
	ax, ay := ab.x + 2, ab.y + (ab.h - 4) / 2
	for k in 0 ..< 4 do fill_at(c, r, ax + k, ay + k, 8 - 2 * k, 1, COLORS.text)
	if open {
		c.overlay = Overlay{active = true, seen = true, id = id, rect = r, clip = cr, current = current}
		c.overlay.count = min(len(names), MAX_DROPDOWN_ROWS)
		for i in 0 ..< c.overlay.count do c.overlay.names[i] = names[i]
	}
	return current
}

// The open list is at least as wide as its widest row, so a small button (File in the title bar)
// still shows whole names.
dropdown_list_width :: proc(names: []string, button_w: int) -> int {
	w := button_w
	for n in names do w = max(w, text_width(n) + 2 * PAD)
	return w
}

// Where an open dropdown's list goes: under its button; above it when there is no room below; and
// beside it, as low as fits, when it is too long for either (the 31 game items).
dropdown_list_rect :: proc(c: ^Context, o: Overlay) -> Rect {
	o := o
	w := dropdown_list_width(o.names[:o.count], o.rect.w)
	for i in 0 ..< o.count do if o.hints[i] != "" do w = max(w, text_width(o.names[i]) + text_width(o.hints[i]) + 4 * PAD)
	list := Rect{o.rect.x, o.rect.y + o.rect.h, w, o.count * ROW_H}
	if list.x + list.w > c.w do list.x = max(0, c.w - list.w)   // a wide list near the right edge stays on screen
	if list.y + list.h > c.h {
		if o.rect.y - list.h >= 0 {
			list.y = o.rect.y - list.h
		} else {
			list.y = max(0, c.h - list.h)
			if o.rect.x + o.rect.w + list.w <= c.w do list.x = o.rect.x + o.rect.w
			else do list.x = max(0, o.rect.x - list.w)
		}
	}
	return intersect(list, o.clip)
}

draw_dropdown_overlay :: proc(c: ^Context) {
	if c.modal_all do return
	o := c.overlay
	opened := c.opened
	c.overlay.seen, c.opened = false, false
	if !o.seen || o.id != c.open_id {   // its button or menu was not drawn (its tab or thing went): it shuts
		if o.active || c.open_id != 0 do menu_close(c)
		return
	}
	row_h := ROW_H
	list := dropdown_list_rect(c, o)
	if list.w <= 0 || list.h <= 0 {   // nothing to see, so nothing to hold the pointer
		if !opened do menu_close(c)   // just opened: its page may scroll it into view for the next frame
		return
	}
	draw_bevel(c, list, list, COLORS.field, false)
	for i in 0 ..< o.count {
		name := o.names[i]
		ry := list.y + i * row_h
		if ry + row_h <= list.y || ry >= list.y + list.h do continue
		row := Rect{list.x, ry, list.w, row_h}
		if o.off[i] {   // greyed as a disabled button is: the panel's face, dim text
			fill_at(c, list, row.x + 2, row.y + 1, row.w - 4, row_h - 2, COLORS.background)
			text_at(c, list, row.x + PAD, row.y + 2, name, COLORS.dim)
			if o.hints[i] != "" do text_at(c, list, row.x + row.w - PAD - text_width(o.hints[i]), row.y + 2, o.hints[i], COLORS.dim)
			continue
		}
		// The row pressed is kept in list_row, not as a widget id, which a button could share.
		if c.pointer.pressed && inside(row, c.pointer.x, c.pointer.y) do c.active, c.list_row = o.id, i + 1
		if i == o.current do fill_at(c, list, row.x + 2, row.y + 2, row.w - 4, row_h - 4, COLORS.accent)
		else if o.current < 0 && inside(row, c.pointer.x, c.pointer.y) do fill_at(c, list, row.x + 2, row.y + 1, row.w - 4, row_h - 2, COLORS.hover)   // a menu: the row under the pointer
		else if c.pointer.pressed && inside(row, c.pointer.x, c.pointer.y) do fill_at(c, list, row.x + 2, row.y + 2, row.w - 4, row_h - 4, COLORS.hover)
		text_at(c, list, row.x + PAD, row.y + 2, name, COLORS.text)
		if o.hints[i] != "" do text_at(c, list, row.x + row.w - PAD - text_width(o.hints[i]), row.y + 2, o.hints[i], COLORS.dim)
	}
	if c.pointer.released {
		for i in 0 ..< o.count {
			if c.active == o.id && c.list_row == i + 1 {
				row := Rect{list.x, list.y + i * row_h, list.w, row_h}
				c.active, c.list_row = 0, 0
				if inside(row, c.pointer.x, c.pointer.y) {
					c.pending_id = o.id
					c.pending_choice = i
					menu_close(c)
					sound.play(.Click)
					return
				}
			}
		}
	}
	if !c.pointer.pressed && !c.pointer.right_pressed do return
	c.click_taken = true
	if !opened && !inside(list, c.pointer.x, c.pointer.y) do menu_close(c)
}

// Who has the pointer. An open list, menu or picker has all of it: press, release, hover, wheel and
// right click, wherever the pointer is; a click outside only shuts it, and that click stays taken
// until the button is up. Every control, and the view, asks here.
menu_held :: proc(c: ^Context) -> bool {
	return c.modal || c.open_id != 0 || c.picker.id != 0 || c.click_taken
}

// The pointer is on an open box (Settings, Keys...) and the control asking is not one of its own.
under_box :: proc(c: ^Context) -> bool {
	return c.tip_avoid.w > 0 && !c.in_box && inside(c.tip_avoid, c.pointer.x, c.pointer.y)
}

// The control asking may not use the pointer. A drag already begun (active) goes on over a box.
pointer_held :: proc(c: ^Context) -> bool {
	return menu_held(c) || c.active == 0 && under_box(c)
}

// A menu that opens at x, y (the pointer) when menu_open is called for its id, and shows while
// the caller keeps calling this; its rows answer like a dropdown list's. Returns the row chosen, or
// -1. Rows marked off are grey and take no click; hints are each row's key.
menu :: proc(c: ^Context, id, x, y: int, names, hints: []string, off: []bool) -> int {
	if c.pending_id == id {
		choice := c.pending_choice
		c.pending_id, c.pending_choice = 0, 0
		return choice
	}
	if c.open_id != id || c.modal_all do return -1
	c.overlay = Overlay{active = true, seen = true, id = id, rect = {x, y, 0, 0}, clip = viewport(c), current = -1}
	c.overlay.count = min(len(names), MAX_DROPDOWN_ROWS)
	for i in 0 ..< c.overlay.count {
		c.overlay.names[i] = names[i]
		if i < len(hints) do c.overlay.hints[i] = hints[i]
		if i < len(off) do c.overlay.off[i] = off[i]
	}
	return -1
}

menu_open :: proc(c: ^Context, id: int) {
	c.open_id, c.opened, c.changed = id, true, true
}

menu_close :: proc(c: ^Context) {
	c.open_id, c.changed = 0, true
	c.overlay.active = false
}

overlays :: proc(c: ^Context, dock_tip := false) {
	draw_dropdown_overlay(c)
	draw_color_picker(c)
	draw_tooltip(c, dock_tip)
	if !c.pointer.down do c.click_taken = false
}

// Kept as the old name so existing callers build; it now includes all overlays.
dropdown_overlay :: proc(c: ^Context) {
	overlays(c)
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
