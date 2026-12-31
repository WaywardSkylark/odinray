// SPDX-License-Identifier: GPL-2.0-or-later
// The settings page, over the picture (File > Settings...): the list in settings_list.odin with a
// search box, in groups. Only how it looks is here.
package main

import "core:fmt"
import "core:strings"
import "src:ui"

ID_SETTINGS :: 860       // 860..862: search, group and Close
ID_SETTINGS_FILE :: 863  // 863 for the level folder, 864 for Boxer
ID_SETTINGS_ROW :: 870   // 870..: two for each row
ID_SETTINGS_TAKE :: 970  // 970..: for each place where a path was found
SETTINGS_MARGIN :: 4
SETTINGS_W :: 430        // at most: wider rows are hard to follow across
SETTINGS_HEAD_H :: 44    // the title, and the search under it
SETTINGS_GROUP_H :: 18
SETTINGS_ROW_H :: 34     // the name and its control over the help
SETTINGS_PATH_H :: 11    // more for a row with a path
SETTINGS_CONTROL_W :: 112
SETTINGS_DEFAULT_W :: 50

Settings_Page :: struct {
	open:       bool,
	search:     [40]u8,
	search_len: int,
	group:      int,   // 0 is all of them, else a Setting_Group and one
	scroll:     int,
}
settings_page: Settings_Page

settings_open :: proc() {
	settings_page = {open = true}
	settings_look_up()
}

// Open it at one group.
settings_open_at :: proc(group: Setting_Group) {
	settings_open()
	settings_page.group = int(group) + 1
}

settings_page_rect :: proc(w, h: int) -> ui.Rect {
	v := view_area(w, h)
	return {v.x + SETTINGS_MARGIN, v.y + SETTINGS_MARGIN, min(SETTINGS_W, v.w - 2 * SETTINGS_MARGIN), v.h - 2 * SETTINGS_MARGIN}
}

Settings_Row :: struct { setting, place: int }

// The rows to show: those of the chosen group with every searched word in the name, help or group.
settings_rows :: proc() -> []Settings_Row {
	out := make([dynamic]Settings_Row, context.temp_allocator)
	words := strings.fields(strings.to_lower(string(settings_page.search[:settings_page.search_len]), context.temp_allocator), context.temp_allocator)
	for s, i in SETTINGS {
		if settings_page.group > 0 && int(s.group) != settings_page.group - 1 do continue
		next: for at in 0 ..< max(s.places, 1) {
			text := strings.to_lower(fmt.tprintf("%s %s %s %s", s.name, setting_name(s, at), s.help, SETTING_GROUP_NAMES[s.group]), context.temp_allocator)
			for word in words do if !strings.contains(text, word) do continue next
			append(&out, Settings_Row{i, at})
		}
	}
	return out[:]
}

draw_settings_page :: proc(c: ^ui.Context) {
	r := settings_page_rect(c.w, c.h)
	view := ui.viewport(c)
	if ui.inside(r, c.pointer.x, c.pointer.y) do c.over = true
	ui.draw_bevel(c, view, r, ui.COLORS.background, true)   // the drawers' colour, so the dark text reads
	ui.text_at(c, view, r.x + 6, r.y + 6, "SETTINGS", ui.COLORS.text)
	if ui.button(c, ID_SETTINGS + 2, r.x + r.w - 46, r.y + 3, 42, 16, "Close") do settings_page.open = false
	ui.tooltip(c, r.x + r.w - 46, r.y + 3, 42, 16, "Close the settings (Esc)")

	x, w := r.x + 6, r.w - 12
	search_w := w / 2 - 2
	y := r.y + 22
	if ui.text_field(c, ID_SETTINGS, x, y, search_w, 18, settings_page.search[:], &settings_page.search_len) do settings_page.scroll = 0
	if settings_page.search_len == 0 && c.focus_id != ID_SETTINGS do ui.label(c, x + 5, y + 5, "Search", true)

	settings_list(c, {x, r.y + SETTINGS_HEAD_H, w, r.h - SETTINGS_HEAD_H - 6})

	// Last, so its list opens over the rows.
	names: [len(Setting_Group) + 1]string
	names[0] = "All settings"
	for name, g in SETTING_GROUP_NAMES do names[int(g) + 1] = name
	if now := ui.dropdown(c, ID_SETTINGS + 1, x + search_w + 4, y, w - search_w - 4, 18, names[:], settings_page.group); now != settings_page.group {
		settings_page.group, settings_page.scroll = now, 0
	}
}

@(private = "file")
settings_list :: proc(c: ^ui.Context, list: ui.Rect) {
	clip := list
	rows := settings_rows()
	if len(rows) == 0 {
		ui.label(c, list.x, list.y + 6, "No setting has that in it.", true)
		return
	}
	row_h :: proc(row: Settings_Row) -> int { return SETTINGS_ROW_H + (SETTINGS_PATH_H if SETTINGS[row.setting].path != nil else 0) }
	content := 0
	for row, i in rows {
		if i == 0 || SETTINGS[row.setting].group != SETTINGS[rows[i - 1].setting].group do content += SETTINGS_GROUP_H
		content += row_h(row)
	}
	if last := len(SETTINGS[rows[len(rows) - 1].setting].choices); last > 0 do content += last * ui.ROW_H   // room for its list
	inside := !ui.pointer_held(c) && ui.inside(list, c.pointer.x, c.pointer.y)
	if inside do settings_page.scroll -= c.pointer.wheel * SETTINGS_ROW_H
	settings_page.scroll = clamp(settings_page.scroll, 0, max(content - list.h, 0))
	if content > list.h {   // where in the list this is
		bar := max(list.h * list.h / content, 8)
		ui.fill_at(c, list, list.x + list.w - 3, list.y, 3, list.h, ui.COLORS.field)
		ui.fill_at(c, list, list.x + list.w - 3, list.y + (list.h - bar) * settings_page.scroll / (content - list.h), 3, bar, ui.COLORS.dim)
	}
	w := list.w - 6
	y := list.y - settings_page.scroll
	for row, i in rows {
		s := SETTINGS[row.setting]
		if i == 0 || s.group != SETTINGS[rows[i - 1].setting].group {
			ui.label(c, list.x, y + 4, SETTING_GROUP_NAMES[s.group], false, &clip)
			ui.fill_at(c, list, list.x, y + 14, w, 1, ui.COLORS.text)
			y += SETTINGS_GROUP_H
		}
		if y + row_h(row) > list.y && y < list.y + list.h do settings_row(c, &clip, s, row.place, ID_SETTINGS_ROW + 2 * i, list.x, y, w)
		y += row_h(row)
	}
}

@(private = "file")
settings_row :: proc(c: ^ui.Context, clip: ^ui.Rect, s: Setting, at, id, x, y, w: int) {
	ui.label(c, x + 4, y + 6, setting_name(s, at), false, clip)
	help_y := y + 21
	found := s.offer(at) if s.offer != nil && s.path(at) == "" else ""
	if s.path != nil {
		path := s.path(at)
		text_w := w - 4
		empty := fmt.tprintf("(%s)", s.empty)
		if path == "" && found != "" do path, empty = found, fmt.tprintf("found: %s", middle_cut(found, text_w - ui.text_width("found: ")))
		ui.label(c, x + 4, help_y, middle_cut(path, text_w) if found == "" && path != "" else empty, found != "" || path == "", clip)
		if path != "" do settings_tip(c, clip^, x + 4, help_y, text_w, ui.GLYPH_H, path)
		help_y += SETTINGS_PATH_H
	}
	ui.label(c, x + 4, help_y, s.help, true, clip)

	default_x := x + w - SETTINGS_DEFAULT_W
	control_x := default_x - 4 - SETTINGS_CONTROL_W
	if s.set != nil || s.clear != nil {
		if ui.button(c, id + 1, default_x, y + 1, SETTINGS_DEFAULT_W, 18, "Default", clip, setting_changed(s, at)) do setting_reset(s, at)
		settings_tip(c, clip^, default_x, y + 1, SETTINGS_DEFAULT_W, 18, fmt.tprintf("Back to default: %s", setting_standard_text(s)))
	}
	switch {
	case s.choices != nil:
		now := s.get()
		if to := ui.dropdown(c, id, control_x, y + 1, SETTINGS_CONTROL_W, 18, s.choices, now, clip); to != now do s.set(to)
		// A list that would end under the page's edge: bring the row up until it shows whole.
		if c.open_id == id do settings_page.scroll += max(y + 19 + len(s.choices) * ui.ROW_H - (clip.y + clip.h), 0)
	case s.get != nil:
		on := s.get() != 0
		if to := ui.toggle(c, id, control_x, y + 1, SETTINGS_CONTROL_W, 18, "On" if on else "Off", on, clip); to != on do s.set(int(to))
	case s.choose != nil:
		control_x, control_w := control_x, SETTINGS_CONTROL_W
		if found != "" {
			TAKE_W :: 46
			if ui.button(c, ID_SETTINGS_TAKE + at, control_x, y + 1, TAKE_W, 18, "Use it", clip) do s.take(at)
			settings_tip(c, clip^, control_x, y + 1, TAKE_W, 18, fmt.tprintf("Use %s", found))
			control_x, control_w = control_x + TAKE_W + 2, control_w - TAKE_W - 2
		}
		if s.game_file != nil && s.game_file(at, false) {
			if ui.button(c, id, control_x, y + 1, control_w/2-1, 18, "Folder" if control_w >= 100 else "Dir", clip) do s.choose(at)
			if ui.button(c, ID_SETTINGS_FILE + int(s.places > 0), control_x+control_w/2, y + 1, control_w/2, 18, "File", clip) do s.game_file(at, true)
		} else if ui.button(c, id, control_x, y + 1, control_w, 18, "Choose...", clip) do s.choose(at)
	}
}

// A hint only for the part of a control that shows.
@(private = "file")
settings_tip :: proc(c: ^ui.Context, clip: ui.Rect, x, y, w, h: int, text: string) {
	top, bottom := max(y, clip.y), min(y + h, clip.y + clip.h)
	if bottom > top do ui.tooltip(c, x, top, w, bottom - top, text)
}
