// SPDX-License-Identifier: GPL-2.0-or-later
// A small immediate-mode kit over the bitmap framebuffer.  The kit itself has no SDL imports;
// controls forward their sounds to src:sound, which stays silent when no device is open.
package ui

import "core:math"

import "core:fmt"
import "core:strconv"
import "core:strings"
import "src:sound"

Pointer :: struct {
	x, y:     int,
	down:     bool,
	pressed:  bool,
	released: bool,
	wheel:    int,
	ctrl:     bool,   // a Ctrl key is held: a shelf click adds to the selection; a number drag snaps
	middle:   bool,   // the middle button is down (a flat picture pans with it)
	right_pressed: bool,   // the right button went down this frame (a shelf chip's menu)
}

MAX_DROPDOWN_ROWS :: 32

Text_Input :: struct {
	bytes:     []u8,
	backspace: bool,
	submit:    bool,
	cancel:    bool,
}

Overlay :: struct {
	active:  bool,
	seen:    bool,   // its button or menu was drawn this frame
	id:      int,
	rect:    Rect,
	clip:    Rect,
	names:   [MAX_DROPDOWN_ROWS]string,
	count:   int,
	current: int,
	hints:   [MAX_DROPDOWN_ROWS]string,   // a menu row's key, shown dim at its right end
	off:     [MAX_DROPDOWN_ROWS]bool,     // a menu row that does not apply: grey, takes no click
	tip_active: bool,
	tip_rect:   Rect,
	tip_text:   string,
	tip_beside: int,   // the x the tip starts at, beside its control; -1: above or below it
	tip_in_box: bool,  // its control is one of the open box's own
}

Context :: struct {
	labels_cut:  int,      // button and toggle labels drawn too narrow to read whole (tests check it stays 0)
	label_cut:   string,   // the last of them
	framebuffer: []u32,
	w, h:        int,
	pointer:     Pointer,
	active:      int,
	changed:     bool,
	over:        bool,
	over_text:   bool,   // the pointer is on a field that takes typing; the caller clears it each frame
	drag_x:      int,
	drag_value:  f32,
	open_id:     int,    // the open list or menu: the pointer is its own (see pointer_held)
	opened:      bool,   // it opened this frame: the click that opened it is not one outside it
	click_taken: bool,   // a list, menu or picker took this press; it stays taken until the button is up
	modal:       bool,
	modal_all:   bool,   // an external dialog blocks even dropdowns and their overlays
	overlay:     Overlay,
	pending_id:  int,
	pending_choice: int,
	focus_id:    int,
	number_buf:  [40]u8,
	number_len:  int,
	number_fresh: bool,
	text_fresh:   bool,   // a text field just took focus: the first key typed replaces its text
	list_row:     int,    // the open dropdown list row pressed, plus 1; kept apart from widget ids
	number_pressed: int,
	number_focus: bool,
	text_start:  [64]u8,
	text_start_len: int,
	text_input:  Text_Input,
	time:        f32,
	tooltip_rect: Rect,
	tooltip_text: string,   // in tooltip_buf: a hint made with the frame's temp memory outlives that frame here
	tooltip_buf:  [256]u8,
	tip_avoid:    Rect,   // an open box (Settings, Keys...): no tip shows for what lies under it, none is laid over it
	in_box:       bool,   // the caller is drawing that box's own controls, whose tips do show
	tooltip_start: f32,
	tooltip_seen: bool,   // a tooltip call covered the pointer this frame
	hue_id:      int,    // the colour field last changed, and its hue: a grey has no hue of its own,
	hue_value:   f32,    // so the slider keeps where it was left
	picker:      Color_Picker,   // the colour field's open picker
}

Rect :: struct { x, y, w, h: int }

Colors :: struct {
	background, border, text, dim, hover, pressed, accent: u32,
	bevel_light, bevel_dark, title, title_left, title_right, title_text, button, field, key: u32,
	editing: u32,   // a field while you type in it
}

// The panel palette in use: Sky unless the settings file or --palette chooses Mint.
COLORS := PALETTE_SKY

PALETTE_SKY :: Colors{
	// A bright late-90s edutainment palette of our own: pale blue desktop, chunky
	// cornflower controls, orange selection and lemon hover.
	background = 0x004FC8C0,
	border     = 0x00103038,
	text       = 0x00101820,
	dim        = 0x00203840,
	hover      = 0x00E8FF4F,
	pressed    = 0x00FF4F9A,
	accent     = 0x00FF8A00,
	bevel_light = 0x00EFFFFF,
	bevel_dark  = 0x00285058,
	title       = 0x005A2A9A,
	title_left  = 0x005A2A9A,
	title_right = 0x00D02080,
	title_text  = 0x00FFFFFF,
	button      = 0x00FFD84F,
	field       = 0x00FFF6D8,
	key         = 0x00103040,
	editing     = 0x00FFFFFF,
}

// Mint: green panels, peach buttons.
PALETTE_MINT :: Colors{
	background = 0x004CC890, border = 0x000A2018, text = 0x000A2018, dim = 0x000A2A1C,
	hover = 0x00FFF07A, pressed = 0x00FF7FBF, accent = 0x00FF9A3A,
	bevel_light = 0x00E0FFF0, bevel_dark = 0x00186A48,
	title = 0x000A4A3A, title_left = 0x000A4A3A, title_right = 0x00B0381A, title_text = 0x00FFFFFF,
	button = 0x00FFD0A0, field = 0x00F0FFF6, key = 0x000A2A1C, editing = 0x00FFFFFF,
}

PALETTES := [2]Colors{PALETTE_SKY, PALETTE_MINT}
PALETTE_NAMES := [2]string{"Sky", "Mint"}
PALETTE_KEYS := [2]string{"sky", "mint"}   // as written in the settings file and given to --palette

// The palette named by key ("sky" or "mint", any case), or -1.
palette_index :: proc(key: string) -> int {
	for k, i in PALETTE_KEYS do if strings.equal_fold(k, key) do return i
	return -1
}

set_palette :: proc(index: int) {
	if index >= 0 && index < len(PALETTES) do COLORS = PALETTES[index]
}

// Which palette is in use, or 0 when COLORS has been changed by hand.
current_palette :: proc() -> int {
	for p, i in PALETTES do if p == COLORS do return i
	return 0
}

ROW_H :: 11
PAD :: 4

inside :: proc(r: Rect, x, y: int) -> bool {
	return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h
}

viewport :: proc(c: ^Context) -> Rect {
	return {0, 0, c.w, c.h}
}

intersect :: proc(a, b: Rect) -> Rect {
	x0 := max(a.x, b.x)
	y0 := max(a.y, b.y)
	x1 := min(a.x + a.w, b.x + b.w)
	y1 := min(a.y + a.h, b.y + b.h)
	if x1 <= x0 || y1 <= y0 do return {}
	return {x0, y0, x1 - x0, y1 - y0}
}

clip_rect :: proc(c: ^Context, clip: ^Rect) -> Rect {
	r := viewport(c)
	if clip != nil do r = intersect(r, clip^)
	return r
}

fill_at :: proc(c: ^Context, clip: Rect, x, y, w, h: int, color: u32) {
	r := intersect(clip, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	fill_rect(c.framebuffer, c.w, c.h, r.x, r.y, r.w, r.h, color)
}

text_at :: proc(c: ^Context, clip: Rect, x, y: int, text: string, color: u32) {
	draw_text_clipped(c.framebuffer, c.w, c.h, x, y, text, color, clip)
}

draw_border :: proc(c: ^Context, clip: Rect, r: Rect, color: u32) {
	fill_at(c, clip, r.x, r.y, r.w, 1, color)
	fill_at(c, clip, r.x, r.y + r.h - 1, r.w, 1, color)
	fill_at(c, clip, r.x, r.y, 1, r.h, color)
	fill_at(c, clip, r.x + r.w - 1, r.y, 1, r.h, color)
}

// A chunky two-pixel bevel. Raised controls get light top/left and dark bottom/right;
// pressed controls and sunken fields get the reverse.
draw_bevel :: proc(c: ^Context, clip: Rect, r: Rect, face: u32, raised: bool) {
	if r.w <= 0 || r.h <= 0 do return
	if r.w < 4 || r.h < 4 {
		fill_at(c, clip, r.x, r.y, r.w, r.h, face)
		draw_border(c, clip, r, COLORS.border)
		return
	}
	fill_at(c, clip, r.x, r.y, r.w, r.h, face)
	light := COLORS.bevel_light
	dark := COLORS.bevel_dark
	if !raised {
		light, dark = dark, light
	}
	fill_at(c, clip, r.x, r.y, r.w, 2, light)
	fill_at(c, clip, r.x, r.y, 2, r.h, light)
	fill_at(c, clip, r.x, r.y + r.h - 2, r.w, 2, dark)
	fill_at(c, clip, r.x + r.w - 2, r.y, 2, r.h, dark)
	draw_border(c, clip, r, COLORS.border)
}

// A two-colour title bar: saturated purple to magenta, with a one-pixel lime seam.
draw_title_bar :: proc(c: ^Context, clip: Rect, r: Rect, title: string, text_y: int) {
	if r.w <= 4 || r.h <= 4 do return
	x0, y0 := r.x + 2, r.y + 2
	w, h := r.w - 4, GLYPH_H + 2 * PAD
	for x in 0 ..< w {
		t := f32(x) / f32(max(w - 1, 1))
		lr := f32((COLORS.title_left >> 16) & 0xff); lg := f32((COLORS.title_left >> 8) & 0xff); lb := f32(COLORS.title_left & 0xff)
		rr := f32((COLORS.title_right >> 16) & 0xff); rg := f32((COLORS.title_right >> 8) & 0xff); rb := f32(COLORS.title_right & 0xff)
		col := u32(lr + (rr - lr) * t) << 16 | u32(lg + (rg - lg) * t) << 8 | u32(lb + (rb - lb) * t)
		fill_at(c, clip, x0 + x, y0, 1, h, col)
	}
	fill_at(c, clip, x0, y0 + h - 1, w, 1, COLORS.hover)
	if title == "" do return
	tx := x0 + 2
	if ic := icon_for("odinray"); ic != nil {
		_, ih := icon_size(ic)
		draw_pixel_icon(c, clip, tx, y0 + (h - 1 - ih) / 2, ic)
		tx += 13
	}
	ty := y0 + (h - 1 - 7) / 2
	display_text_at(c, clip, tx + 1, ty + 1, title, COLORS.border)   // shadow: the light is top left
	display_text_at(c, clip, tx, ty, title, COLORS.title_text)
}

panel :: proc(c: ^Context, x, y, w, h: int, title: string, clip: ^Rect = nil) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	if inside(r, c.pointer.x, c.pointer.y) do c.over = true
	draw_bevel(c, cr, r, COLORS.background, true)
	if title != "" {
		// A window frame: a dark line inside the raised bevel, so the panel reads as one window.
		draw_border(c, cr, Rect{r.x + 2, r.y + 2, r.w - 4, r.h - 4}, COLORS.bevel_dark)
		draw_title_bar(c, r, r, title, r.y + PAD)
	}
}

// A path cut to w pixels by keeping its end, so the file's own name shows: "...levels/room.bsp".
// Temp-allocated when cut.
path_end :: proc(path: string, w: int) -> string {
	if text_width(path) <= w do return path
	keep := max(w / GLYPH_W - 3, 0)
	start := max(len(path) - keep, 0)
	for start < len(path) && path[start] & 0xC0 == 0x80 do start += 1   // not inside a UTF-8 letter
	return fmt.tprintf("...%s", path[start:])
}

label :: proc(c: ^Context, x, y: int, text: string, dim := false, clip: ^Rect = nil) {
	cr := clip_rect(c, clip)
	color := COLORS.text
	if dim do color = COLORS.dim
	text_at(c, cr, x, y, text, color)
}

button :: proc(c: ^Context, id, x, y, w, h: int, text: string, clip: ^Rect = nil, enabled: bool = true) -> bool {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return false
	blocked := pointer_held(c) || !enabled
	hit := !blocked && inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if !blocked do if c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	fired := false
	if !blocked do if c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			fired = true
			c.changed = true
			sound.play(.Click)
		}
	}
	fill := COLORS.button
	pressed := c.active == id && c.pointer.down
	if !enabled {
		fill = COLORS.background
		pressed = false
	} else if pressed {
		fill = COLORS.pressed
	} else if hit {
		fill = COLORS.hover
	}
	draw_bevel(c, cr, r, fill, !pressed)
	button_label(c, r, text, enabled, pressed)
	return fired
}

// A button's face: its icon (when it has one) then its label in the display font, centred; the
// body font when the display font does not fit. Pressed, the face moves one pixel down and right,
// as if pushed in.
button_label :: proc(c: ^Context, r: Rect, text: string, enabled, pressed: bool) {
	ic := icon_for(text)
	iw, ih := icon_size(ic)
	gap := 3 if ic != nil else 0
	inner := r.w - 6
	tw := display_width(text)
	display := iw + gap + tw <= inner && r.h >= 11
	if !display do tw = text_width(text)
	if tw > r.w - 2 do c.labels_cut, c.label_cut = c.labels_cut + 1, text   // past the bevel: letters lost
	if iw + gap + tw > inner || r.h < ih + 4 {
		ic = nil
		iw, gap = 0, 0
	}
	push := 1 if pressed else 0
	x := r.x + (r.w - (iw + gap + tw)) / 2 + push
	color := COLORS.text if enabled else COLORS.dim
	if ic != nil do draw_pixel_icon(c, r, x, r.y + (r.h - ih) / 2 + push, ic, !enabled)
	if display {
		display_text_at(c, r, x + iw + gap, r.y + (r.h - 7) / 2 + push, text, color)
	} else {
		text_at(c, r, x + iw + gap, r.y + (r.h - GLYPH_H) / 2 + push, text, color)
	}
}

toggle :: proc(c: ^Context, id, x, y, w, h: int, text: string, on: bool, clip: ^Rect = nil) -> bool {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return on
	blocked := pointer_held(c)
	hit := !blocked && inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if !blocked do if c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	changed := false
	if !blocked do if c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			changed = true
			c.changed = true
		}
	}
	fill := COLORS.button
	pressed := c.active == id && c.pointer.down
	if pressed do fill = COLORS.pressed
	else if hit do fill = COLORS.hover
	if on do fill = COLORS.accent
	// On is pushed in and ticked, so it reads without its colour.
	down := pressed || on
	draw_bevel(c, cr, r, fill, !down)
	push := 1 if down else 0
	box := Rect{r.x + 3 + push, r.y + (r.h - 9) / 2 + push, 9, 9}
	draw_bevel(c, r, box, COLORS.field, false)
	if on {
		tick := [?][2]int{{2, 4}, {3, 5}, {4, 6}, {5, 5}, {6, 4}, {7, 3}, {8, 2}}
		for p in tick do fill_at(c, r, box.x + p[0] - 1, box.y + p[1] - 1, 2, 2, COLORS.text)
	}
	if box.x + box.w + 3 + text_width(text) > r.x + r.w do c.labels_cut, c.label_cut = c.labels_cut + 1, text
	text_at(c, r, box.x + box.w + 3, r.y + (r.h - GLYPH_H) / 2 + push, text, COLORS.text)
	if changed {
		sound.play(.Toggle_On if !on else .Toggle_Off)
		return !on
	}
	return on
}

list :: proc(c: ^Context, id, x, y, w, h: int, rows: []string, selected: int, scroll: ^int, clip: ^Rect = nil) -> int {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return -1
	blocked := pointer_held(c)
	hit := !blocked && inside(r, c.pointer.x, c.pointer.y)
	if hit {
		c.over = true
		if c.pointer.wheel != 0 {
			content := len(rows) * ROW_H
			if content > h {
				scroll^ = clamp(scroll^ - c.pointer.wheel * ROW_H, 0, content - h)
				c.changed = true
			}
		}
	}
	if !blocked do if c.pointer.pressed && hit do c.active = id
	clicked := -1
	if !blocked do if c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			clicked = (c.pointer.y - y + scroll^) / ROW_H
			if clicked < 0 || clicked >= len(rows) do clicked = -1
			if clicked >= 0 do c.changed = true
		}
	}
	draw_bevel(c, r, r, COLORS.field, false)
	for text, i in rows {
		ry := r.y + i * ROW_H - scroll^
		if ry + ROW_H <= r.y || ry >= r.y + r.h do continue
		row := Rect{r.x + 2, ry + 2, r.w - 4, ROW_H - 4}
		if i == selected do fill_at(c, r, row.x, row.y, row.w, row.h, COLORS.accent)
		else if hit && inside(row, c.pointer.x, c.pointer.y) do fill_at(c, r, row.x, row.y, row.w, row.h, COLORS.hover)
		text_at(c, r, r.x + PAD, ry + 2, text, COLORS.text)
	}
	return clicked
}

number_field :: proc(
	c: ^Context, id, x, y, w, h: int, name: string,
	value, min_v, max_v, step: f32, clip: ^Rect = nil,
) -> f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return value
	blocked := pointer_held(c)
	if !blocked && inside(r, c.pointer.x, c.pointer.y) do c.over = true
	label(c, r.x, r.y + (r.h - GLYPH_H) / 2, name, false, &r)
	minus := Rect{r.x + 38, r.y + 1, 20, r.h - 2}
	plus := Rect{r.x + r.w - 22, r.y + 1, 20, r.h - 2}
	v := value
	if button(c, id, minus.x, minus.y, minus.w, minus.h, "-", &r) {
		v = clamp(v - step, min_v, max_v)
		c.changed = true
	}
	if button(c, id + 1, plus.x, plus.y, plus.w, plus.h, "+", &r) {
		v = clamp(v + step, min_v, max_v)
		c.changed = true
	}
	text := fmt.tprintf("%.3g", v)
	text_at(c, r, r.x + 62, r.y + (r.h - GLYPH_H) / 2, text, COLORS.text)
	return v
}

// Drop any active numeric text edit without committing it (the caller may have removed the field).
clear_number_focus :: proc(c: ^Context) {
	if !c.number_focus do return
	c.focus_id = 0
	c.number_len = 0
	c.number_fresh = false
	c.number_focus = false
	c.changed = true
}

drag_number :: proc(
	c: ^Context, id, x, y, w, h: int, name: string,
	value, min_v, max_v, per_pixel: f32, clip: ^Rect = nil, snap: f32 = 0,
) -> f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return value
	blocked := menu_held(c)
	hit := !pointer_held(c) && inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	value_x :: 62
	label_y :: 4
	offset := value_x if r.w >= 90 else max(14, len(name) * GLYPH_W + 8)   // a narrow field keeps its label clear of the value
	label_rect := Rect{r.x, r.y, offset - 4, r.h}
	value_rect := Rect{r.x + offset - 4, r.y, r.w - offset + 4, r.h}
	out := value
	if !blocked do out = number_typing(c, id, value_rect, value, min_v, max_v)
	if hit && c.pointer.pressed && !inside(value_rect, c.pointer.x, c.pointer.y) && inside(label_rect, c.pointer.x, c.pointer.y) {
		c.active = id
		c.drag_x = c.pointer.x
		c.drag_value = out
		c.changed = true
	}
	if !blocked && c.active == id && c.pointer.down {
		v := c.drag_value + f32(c.pointer.x - c.drag_x) * per_pixel
		if snap > 0 && c.pointer.ctrl do v = math.round(v / snap) * snap   // Ctrl held: tidy steps (15 degrees for a turn)
		out = clamp(v, min_v, max_v)
	}
	if !blocked && c.pointer.released && c.active == id {
		// a click on the label without a drag types, as a click on the number does
		if c.pointer.x == c.drag_x && c.focus_id != id {
			number_start(c, id, out)
			c.number_fresh = true
		}
		c.active = 0
	}

	// Raised at rest: the value can be changed. While typing it sinks in, turns white and gets an
	// orange frame two pixels thick, so the editing state shows without relying on colour alone.
	editing := c.focus_id == id
	draw_bevel(c, r, r, COLORS.editing if editing else COLORS.field, !editing)
	if editing {
		draw_border(c, r, r, COLORS.accent)
		draw_border(c, r, Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}, COLORS.accent)
	} else if c.active == id && c.pointer.down {
		draw_border(c, r, r, COLORS.accent)
	}
	text_at(c, r, r.x + label_y, r.y + (r.h - GLYPH_H) / 2, name, COLORS.dim)
	draw_number_text(c, r, id, r.x + offset, out)
	return out
}

demo :: proc(fb: []u32, w, h: int) {
	c := Context{framebuffer = fb, w = w, h = h}
	panel(&c, 8, 8, 196, h - 16, "Shapes")
	names := []string{"Sphere", "Box", "Cylinder", "Torus", "Plane", "Group"}
	scroll := 0
	_ = list(&c, 1, 14, 30, 184, 66, names, 2, &scroll)
	label(&c, 14, 100, "Position", true)
	_ = number_field(&c, 10, 14, 112, 184, 20, "X", 0, -10, 10, 0.5)
	_ = number_field(&c, 20, 14, 134, 184, 20, "Y", 1, -10, 10, 0.5)
	_ = number_field(&c, 30, 14, 156, 184, 20, "Z", 0, -10, 10, 0.5)
	_ = color_field(&c, 70, 14, 180, 184, "Colour", {0.7, 0.3, 0.2})
	tab_names := []string{"Shape", "Colour", "Light"}
	_ = tabs(&c, 80, 14, 260, 184, tab_names, 1)
	_ = button(&c, 40, 14, 290, 86, 22, "Add")
	tooltip(&c, 14, 290, 86, 22, "Add a new shape")
	_ = button(&c, 50, 108, 290, 86, 22, "Delete")
	_ = toggle(&c, 60, 14, 318, 120, 18, "Grid", true)
	panel(&c, 220, 8, 180, 140, "Options")
	choices := []string{"Sphere", "Box", "Cylinder", "Torus"}
	_ = dropdown(&c, 90, 232, 30, 156, 22, choices, 0)
	_ = confirm(&c, 100, 232, 62, 156, 22, "Apply", "Cancel")
	label(&c, 232, 94, "Dropdown and confirm", true)
	name_buf: [64]u8
	name_len := 0
	label(&c, 232, 112, "Name", true)
	_ = text_field(&c, 110, 232, 126, 156, 18, name_buf[:], &name_len)
	panel(&c, 220, 156, 180, 60, "Progress")
	progress_bar(&c, 232, 180, 156, 14, 0.68, "Uploading 68%")
	help := []Help_Pair{
		{"R", "raytrace the scene"},
		{"F12", "save a PNG"},
		{"Ctrl+Q", "quit"},
		{"Drag", "orbit the camera"},
		{"Wheel", "zoom"},
	}
	help_scroll := 0
	help_panel(&c, 120, 220, 224, 400, 128, "Keyboard and mouse", help, &help_scroll)
	overlays(&c)
}

// Click-to-type for a number shown in value_rect: releasing a click there starts typing, Enter or
// a press elsewhere commits it clamped to min_v..max_v, Escape cancels. The value changes only on
// a commit. The caller skips this while a modal is open.
@(private)
number_typing :: proc(c: ^Context, id: int, value_rect: Rect, value, min_v, max_v: f32) -> f32 {
	out := value
	in_value := !under_box(c) && inside(value_rect, c.pointer.x, c.pointer.y)
	if in_value do c.over_text = true
	// A press outside an active number commits it, even if it is on another field.
	if c.focus_id == id && (c.pointer.pressed || c.pointer.released) && !in_value do out = number_commit(c, out, min_v, max_v)
	if c.pointer.pressed {
		if in_value {
			c.number_pressed = id
			c.changed = true
		} else if c.number_pressed == id {
			c.number_pressed = 0
		}
	}
	if c.pointer.released && c.number_pressed == id {
		if in_value {
			if c.focus_id != id do number_start(c, id, out)
			c.number_fresh = true   // the first key typed replaces the whole number
		}
		c.number_pressed = 0
	}
	if c.focus_id != id do return out
	if c.text_input.cancel {
		clear_number_focus(c)
	} else if c.text_input.submit {
		out = number_commit(c, out, min_v, max_v)
	} else {
		if c.text_input.backspace {
			if c.number_fresh {
				c.number_len = 0
				c.number_fresh = false
				c.changed = true
			} else if c.number_len > 0 {
				c.number_len -= 1
				c.changed = true
			}
		}
		for b in c.text_input.bytes {
			if b < 32 || b >= 127 do continue
			if c.number_fresh {
				c.number_len = 0
				c.number_fresh = false
			}
			if c.number_len < len(c.number_buf) {
				c.number_buf[c.number_len] = b
				c.number_len += 1
				c.changed = true
			}
		}
	}
	return out
}

// Typing starts in number field id, from its value.
@(private)
number_start :: proc(c: ^Context, id: int, value: f32) {
	c.focus_id = id
	text := fmt.bprintf(c.number_buf[:], "%.3g", value)
	c.number_len = len(text)
	c.number_focus = true
	c.text_start_len = 0
	c.changed = true
}

// The typed text, or nothing typed yet (fresh), leaves the value as it was.
@(private)
number_commit :: proc(c: ^Context, value, min_v, max_v: f32) -> f32 {
	out := value
	if !c.number_fresh {
		if n, ok := strconv.parse_f32(string(c.number_buf[:c.number_len])); ok do out = clamp(n, min_v, max_v)
	}
	clear_number_focus(c)
	return out
}

// The number at x: the text being typed with its caret, or the value.
@(private)
draw_number_text :: proc(c: ^Context, r: Rect, id, x: int, value: f32, max_chars := 0) {
	y := r.y + (r.h - GLYPH_H) / 2
	if c.focus_id == id {
		text_at(c, r, x, y, string(c.number_buf[:c.number_len]), COLORS.text)
		fill_at(c, r, x + min(c.number_len, len(c.number_buf)) * GLYPH_W, r.y + 3, 1, r.h - 6, COLORS.accent)
	} else {
		text_at(c, r, x, y, number_text(value, max_chars), COLORS.text)
	}
}

// The value as %.3g; with max_chars, shortened to fit: whole numbers from 1000 up, else fewer
// digits (12345 shows as 12345, not 1.23e+04).
number_text :: proc(value: f32, max_chars := 0) -> string {
	text := fmt.tprintf("%.3g", value)
	if max_chars <= 0 do return text
	if abs(value) >= 1000 {   // a whole number beats 1e+05 whenever it fits
		whole := fmt.tprintf("%.0f", value)
		if len(whole) <= max_chars do return whole
	}
	if len(text) <= max_chars do return text
	for digits := 2; digits >= 1 && len(text) > max_chars; digits -= 1 do text = fmt.tprintf("%.*g", digits, value)
	return text
}
