// SPDX-License-Identifier: GPL-2.0-or-later
// Sliders, colour fields and tabs for the immediate-mode kit.
package ui

import "core:math"
import "src:sound"

SLIDER_NAME_W :: 30
SLIDER_VALUE_W :: 38
SLIDER_BOX_W :: SLIDER_VALUE_W + 2   // the number's box reaches 2 px into the gap before it, so six characters clear its bevel
SLIDER_VALUE_CHARS :: 6   // what the slider's number field shows whole
COLOR_FIELD_H :: 76
COLOR_ROW_Y :: 20
COLOR_ROW_H :: 18
TAB_H :: 22

// Tabs keep their drag token in a separate (negative) namespace so a tab id range such as
// 120..122 can never take the active token of a button or field with the same number.
@(private)
tab_active_token :: proc(id, index: int) -> int {
	return -(id + index + 1)
}

// Two-row tab bar: three tabs per row, with room for six names (Shape to Rig).
TABS2_Y :: 108
TABS2_ROW_H :: 14
TABS2_ROW_GAP :: 1
TABS2_COLS :: 3
TABS2_CONTENT_Y :: 138

// UI values are linear light.  The framebuffer is sRGB, so this is the same curve as maths.pack_rgb.
linear_to_srgb8 :: proc(v: f32) -> u32 {
	c := clamp(v, 0, 1)
	s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1.0 / 2.4) - 0.055
	return u32(s * 255 + 0.5)
}

linear_rgb_u32 :: proc(rgb: [3]f32) -> u32 {
	return linear_to_srgb8(rgb[0]) << 16 | linear_to_srgb8(rgb[1]) << 8 | linear_to_srgb8(rgb[2])
}

// A slider's label gets at least the classic column, and more room when its text is wider.
slider_name_width :: proc(name: string) -> int {
	return max(SLIDER_NAME_W, text_width(name))
}

slider :: proc(
	c: ^Context, id, x, y, w, h: int, name: string,
	value, min_v, max_v: f32, clip: ^Rect = nil,
) -> f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return value
	blocked := menu_held(c)
	if !pointer_held(c) && inside(r, c.pointer.x, c.pointer.y) do c.over = true
	name_w := slider_name_width(name)
	tx := r.x + name_w + PAD
	tw := max(r.w - name_w - SLIDER_VALUE_W - 2 * PAD, 8)
	tr := Rect{tx, r.y + r.h / 2 - 4, tw, 8}
	hit := !pointer_held(c) && inside(tr, c.pointer.x, c.pointer.y)
	// The number at the right end is a field: click it to type a value.
	vr := Rect{r.x + r.w - SLIDER_BOX_W, r.y + 1, SLIDER_BOX_W, r.h - 2}
	v := value
	if !blocked do v = number_typing(c, id, vr, value, min_v, max_v)
	if !blocked && c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	if !blocked && c.active == id && c.pointer.down {
		v = clamp(min_v + (f32(c.pointer.x - tx) / f32(tw)) * (max_v - min_v), min_v, max_v)
		c.changed = true
	}
	if !blocked && c.pointer.released && c.active == id do c.active = 0
	draw_bevel(c, r, tr, COLORS.field, false)
	frac := (v - min_v) / max_v_min(min_v, max_v)
	frac = clamp(frac, 0, 1)
	fill_color := COLORS.accent
	if c.active == id && c.pointer.down do fill_color = COLORS.pressed
	fill_at(c, r, tr.x + 2, tr.y + 2, int(f32(tr.w - 4) * frac), tr.h - 4, fill_color)
	// A raised knob at the value: the part you drag stands up from the sunken track.
	kw := 7
	kx := tr.x + 2 + int(f32(tr.w - 4 - kw) * frac)
	draw_bevel(c, r, Rect{kx, tr.y - 2, kw, tr.h + 4}, COLORS.button, !(c.active == id && c.pointer.down))
	text_at(c, r, r.x, r.y + (r.h - GLYPH_H) / 2, name, COLORS.dim)
	// Raised like the Shape page's numbers; sunken, white and framed in orange while typing.
	editing := c.focus_id == id
	fr := intersect(r, vr)
	draw_bevel(c, fr, vr, COLORS.editing if editing else COLORS.field, !editing)
	if editing do draw_border(c, fr, vr, COLORS.accent)
	draw_number_text(c, intersect(fr, Rect{vr.x + 1, vr.y + 1, vr.w - 2, vr.h - 2}), id, vr.x + 2, v, SLIDER_VALUE_CHARS)
	return v
}

max_v_min :: proc(min_v, max_v: f32) -> f32 {
	d := max_v - min_v
	return d if math.abs(d) > 1e-9 else 1
}

swatch :: proc(c: ^Context, x, y, w, h: int, rgb: u32, clip: ^Rect = nil) {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, h})
	if r.w <= 0 || r.h <= 0 do return
	fill_at(c, r, r.x, r.y, r.w, r.h, rgb)
	draw_border(c, r, r, COLORS.border)
}

color_field :: proc(
	c: ^Context, id, x, y, w: int, name: string, color: [3]f32,
	clip: ^Rect = nil,
) -> [3]f32 {
	cr := clip_rect(c, clip)
	r := intersect(cr, {x, y, w, COLOR_FIELD_H})
	if r.w <= 0 || r.h <= 0 do return color
	label(c, r.x, r.y, name, false, &r)
	// The swatch is a button: it opens the colour picker under it.
	sw := Rect{r.x + r.w - 40, r.y, 40, 14}
	color := color
	if c.picker.id == id {
		color = color_picker_input(c, color)
	} else if c.picker.fold_id == id {
		c.picker.fold_id = 0
	}
	over_sw := !pointer_held(c) && inside(intersect(r, sw), c.pointer.x, c.pointer.y)
	if over_sw {
		c.over = true
		if c.pointer.pressed {
			hsv := hsv_from_linear(color)
			if (hsv[1] < 1e-4 || hsv[2] < 1e-4) && c.hue_id == id do hsv[0] = c.hue_value
			c.picker = {id = id, anchor = sw, start = color, last = color, hsv = hsv, seen = true}
			c.changed = true
		}
	}
	swatch(c, sw.x, sw.y, sw.w, sw.h, linear_rgb_u32(color), &r)
	if over_sw || c.picker.id == id {
		draw_border(c, r, sw, COLORS.accent)
		draw_border(c, r, Rect{sw.x + 1, sw.y + 1, sw.w - 2, sw.h - 2}, COLORS.accent)
	}
	tooltip(c, sw.x, sw.y, sw.w, sw.h, "Pick a colour", &r)
	// Hue, how vivid and how bright, on the sRGB values people see; the colour stays linear.
	hsv := hsv_from_linear(color)
	if (hsv[1] < 1e-4 || hsv[2] < 1e-4) && c.hue_id == id do hsv[0] = c.hue_value
	out := hsv
	out[0] = slider(c, id, r.x, r.y + COLOR_ROW_Y, r.w, COLOR_ROW_H, "Hue", hsv[0], 0, 360, &r)
	out[1] = slider(c, id + 1, r.x, r.y + COLOR_ROW_Y + COLOR_ROW_H, r.w, COLOR_ROW_H, "Vivid", hsv[1], 0, 1, &r)
	out[2] = slider(c, id + 2, r.x, r.y + COLOR_ROW_Y + 2 * COLOR_ROW_H, r.w, COLOR_ROW_H, "Light", hsv[2], 0, 1, &r)
	if out == hsv do return color   // untouched: no round trip, so the colour never drifts
	c.hue_id, c.hue_value = id, out[0]
	return linear_from_hsv(out)
}

PICKER_SQUARE :: 100
PICKER_STRIP_W :: 12
PICKER_PRESET_H :: 14
PICKER_W :: PAD + PICKER_SQUARE + PAD + PICKER_STRIP_W + PAD
PICKER_H :: PAD + PICKER_SQUARE + PAD + PICKER_PRESET_H + PAD

// Ready colours along the picker's foot, as the eye sees them: the Paint tray's.
PRESET_SRGB := [10]u32{
	0x00E83A3A, 0x00FF8A00, 0x00FFD84F, 0x004FC860, 0x004FC8C0,
	0x004F7AF0, 0x009A4FF0, 0x00FF4F9A, 0x00FFFFFF, 0x00182028,
}

Color_Picker :: struct {
	id:      int,      // the colour field whose picker is open; 0 when shut
	anchor:  Rect,     // its swatch
	start:   [3]f32,   // the colour on opening: Escape puts it back
	last:    [3]f32,   // the colour last given back; anything else came from outside (an undo)
	hsv:     [3]f32,   // hue in degrees, vivid and light, as the eye sees them
	drag:    int,      // 1 dragging in the square, 2 on the hue strip
	changes: int,      // colours given back since opening
	fold_id: int,      // the field whose change this frame folds into the picker's undo step
	seen:    bool,     // its colour field was drawn this frame
}

color_picker_open :: proc(c: ^Context) -> bool { return c.picker.id != 0 }

// The open picker is under the pointer: a press or drag there is the picker's, not the 3D view's.
color_picker_covers :: proc(c: ^Context, x, y: int) -> bool {
	return c.picker.id != 0 && inside(color_picker_rect(c, c.picker.anchor), x, y)
}

// After the first change an open picker makes, the rest fold into the same undo step: callers that
// make undo steps pass this along with their own drag test.
color_picking :: proc(c: ^Context) -> bool { return c.picker.fold_id != 0 }

// Beside the swatch, out past the panel's edge, so the Hue, Vivid and Light rows stay in view as
// they follow it; moved in to stay on screen.
color_picker_rect :: proc(c: ^Context, anchor: Rect) -> Rect {
	b := Rect{anchor.x + anchor.w + 4, anchor.y, PICKER_W, PICKER_H}
	b.x = clamp(b.x, 0, max(c.w - b.w, 0))
	b.y = clamp(b.y, 0, max(c.h - b.h, 0))
	return b
}

@(private)
picker_parts :: proc(b: Rect) -> (square, strip: Rect, presets: [10]Rect) {
	square = {b.x + PAD, b.y + PAD, PICKER_SQUARE, PICKER_SQUARE}
	strip = {square.x + square.w + PAD, square.y, PICKER_STRIP_W, PICKER_SQUARE}
	pw := (b.w - 2 * PAD + 1) / len(presets)
	for &p, i in presets do p = {b.x + PAD + i * pw, square.y + square.h + PAD, pw - 1, PICKER_PRESET_H}
	return
}

// The open picker's keys and pointer, inside its colour field's call so a change reaches the
// caller (and its undo step) in the same frame. A press outside keeps the colour and shuts it,
// Enter too; Escape puts back the colour it opened with.
@(private)
color_picker_input :: proc(c: ^Context, color: [3]f32) -> [3]f32 {
	p := &c.picker
	p.seen = true
	p.fold_id = 0
	if c.modal_all do return color
	if color != p.last {   // changed from outside: follow it, and start a new undo step
		p.hsv, p.last, p.changes = hsv_from_linear(color), color, 0
	}
	out := color
	hsv := p.hsv
	b := color_picker_rect(c, p.anchor)
	square, strip, presets := picker_parts(b)
	px, py := c.pointer.x, c.pointer.y
	if inside(b, px, py) do c.over = true
	shut := false
	if c.text_input.cancel {
		out, shut = p.start, true
	} else if c.text_input.submit {
		shut = true
	} else if c.pointer.pressed {
		switch {
		case inside(square, px, py): p.drag = 1
		case inside(strip, px, py):  p.drag = 2
		case inside(b, px, py):
			for pr, i in presets do if inside(pr, px, py) {
				out = linear_from_hex(PRESET_SRGB[i])
				hsv = hsv_from_linear(out)
				hsv[0] = hsv[0] if hsv[1] > 1e-4 else p.hsv[0]   // white and black keep the hue
			}
		case: shut = true   // outside, or the swatch again
		}
		c.click_taken = true
	} else if c.pointer.right_pressed && !inside(b, px, py) {
		shut, c.click_taken = true, true
	}
	if !shut && c.pointer.down {
		if p.drag == 1 {
			hsv[1] = clamp(f32(px - square.x) / f32(square.w - 1), 0, 1)
			hsv[2] = 1 - clamp(f32(py - square.y) / f32(square.h - 1), 0, 1)
		} else if p.drag == 2 {
			hsv[0] = clamp(f32(py - strip.y) / f32(strip.h - 1), 0, 1) * 359.9
		}
		if hsv != p.hsv do out = linear_from_hsv(hsv)
	}
	if c.pointer.released || shut do p.drag = 0
	p.hsv = hsv
	if out != color {
		if p.changes > 0 do p.fold_id = p.id
		p.changes += 1
		p.last = out
		c.hue_id, c.hue_value = p.id, hsv[0]
		c.changed = true
	}
	if shut {
		fold := p.fold_id
		c.picker = {fold_id = fold}
		c.changed = true
	}
	return out
}

// Drawn in the overlay pass, over everything. A picker whose field was not drawn this frame (its
// tab or thing went) shuts, keeping the colour.
draw_color_picker :: proc(c: ^Context) {
	p := &c.picker
	if p.id == 0 do return
	if !p.seen || c.modal_all {
		if !p.seen do c.picker = {}
		return
	}
	p.seen = false
	b := color_picker_rect(c, p.anchor)
	square, strip, presets := picker_parts(b)
	draw_bevel(c, b, b, COLORS.background, true)
	draw_border(c, b, b, COLORS.border)
	for j in 0 ..< square.h {
		v := 1 - f32(j) / f32(square.h - 1)
		for i in 0 ..< square.w {
			rgb := srgb_from_hsv({p.hsv[0], f32(i) / f32(square.w - 1), v})
			fill_at(c, b, square.x + i, square.y + j, 1, 1, srgb8(rgb))
		}
	}
	for j in 0 ..< strip.h {
		fill_at(c, b, strip.x, strip.y + j, strip.w, 1, srgb8(srgb_from_hsv({f32(j) / f32(strip.h - 1) * 359.9, 1, 1})))
	}
	// A ring at the colour, and a bar across the strip at its hue, dark and light so both show.
	mx := square.x + int(p.hsv[1] * f32(square.w - 1) + 0.5)
	my := square.y + int((1 - p.hsv[2]) * f32(square.h - 1) + 0.5)
	draw_border(c, square, Rect{mx - 3, my - 3, 7, 7}, COLORS.border)
	draw_border(c, square, Rect{mx - 2, my - 2, 5, 5}, 0x00FFFFFF)
	hy := strip.y + int(p.hsv[0] / 359.9 * f32(strip.h - 1) + 0.5)
	fill_at(c, b, strip.x - 1, hy - 1, strip.w + 2, 3, COLORS.border)
	fill_at(c, b, strip.x, hy, strip.w, 1, 0x00FFFFFF)
	for pr, i in presets {
		fill_at(c, b, pr.x, pr.y, pr.w, pr.h, PRESET_SRGB[i])
		draw_border(c, b, pr, COLORS.border)
	}
}

@(private)
srgb8 :: proc(rgb: [3]f32) -> u32 {
	return u32(clamp(rgb[0], 0, 1) * 255 + 0.5) << 16 | u32(clamp(rgb[1], 0, 1) * 255 + 0.5) << 8 | u32(clamp(rgb[2], 0, 1) * 255 + 0.5)
}

// Hue in degrees, saturation and value 0..1, of a linear colour as seen in sRGB.
hsv_from_linear :: proc(color: [3]f32) -> [3]f32 {
	s := [3]f32{srgb_from_linear(color[0]), srgb_from_linear(color[1]), srgb_from_linear(color[2])}
	hi := max(s[0], s[1], s[2])
	lo := min(s[0], s[1], s[2])
	d := hi - lo
	h := f32(0)
	if d > 1e-6 {
		switch hi {
		case s[0]: h = 60 * math.mod((s[1] - s[2]) / d, 6)
		case s[1]: h = 60 * ((s[2] - s[0]) / d + 2)
		case:      h = 60 * ((s[0] - s[1]) / d + 4)
		}
		if h < 0 do h += 360
	}
	return {h, d / hi if hi > 1e-6 else 0, hi}
}

linear_from_hsv :: proc(hsv: [3]f32) -> [3]f32 {
	s := srgb_from_hsv(hsv)
	return {linear_from_srgb(s[0]), linear_from_srgb(s[1]), linear_from_srgb(s[2])}
}

// The sRGB colour, 0..1, of a hue in degrees and saturation and value 0..1.
srgb_from_hsv :: proc(hsv: [3]f32) -> [3]f32 {
	h := math.mod(hsv[0], 360) / 60
	cc := hsv[2] * hsv[1]
	xx := cc * (1 - abs(math.mod(h, 2) - 1))
	m := hsv[2] - cc
	rgb: [3]f32
	switch int(h) {
	case 0: rgb = {cc, xx, 0}
	case 1: rgb = {xx, cc, 0}
	case 2: rgb = {0, cc, xx}
	case 3: rgb = {0, xx, cc}
	case 4: rgb = {xx, 0, cc}
	case:   rgb = {cc, 0, xx}
	}
	return {rgb[0] + m, rgb[1] + m, rgb[2] + m}
}

@(private)
srgb_from_linear :: proc(v: f32) -> f32 {
	c := clamp(v, 0, 1)
	return c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1.0 / 2.4) - 0.055
}

@(private)
linear_from_srgb :: proc(v: f32) -> f32 {
	c := clamp(v, 0, 1)
	return c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
}

tabs :: proc(c: ^Context, id, x, y, w: int, names: []string, current: int) -> int {
	if len(names) == 0 do return current
	tw := w / len(names)
	result := current
	for name, i in names {
		r := Rect{x + i * tw, y, tw, TAB_H}
		hit := !pointer_held(c) && inside(r, c.pointer.x, c.pointer.y)
		if hit do c.over = true
		token := tab_active_token(id, i)
		if !pointer_held(c) && c.pointer.pressed && hit {
			c.active = token
			c.changed = true
		}
		if !pointer_held(c) && c.pointer.released && c.active == token {
			c.active = 0
			if hit {
				result = i
				c.changed = true
			}
		}
		fill := COLORS.button
		pressed := c.active == token && c.pointer.down
		if pressed do fill = COLORS.pressed
		else if i == result do fill = COLORS.accent
		else if hit do fill = COLORS.hover
		draw_bevel(c, r, r, fill, !pressed && i != result)
		button_label(c, r, name, true, pressed || i == result)
	}
	if result != current do sound.play(.Tab)
	return result
}


// Variable-width tabs: each label gets text_width + 4 px so five tabs fit the
// 142 px panel; the last tab fills whatever width is left. Same click and look as tabs.
tabs_fit :: proc(c: ^Context, id, x, y, w: int, names: []string, current: int) -> int {
	if len(names) == 0 do return current
	result := current
	rx := x
	left := x + w
	for name, i in names {
		bw := max(left - rx, 0)
		if i != len(names) - 1 {
			bw = min(text_width(name) + 4, bw)
		}
		r := Rect{rx, y, bw, TAB_H}
		hit := !pointer_held(c) && inside(r, c.pointer.x, c.pointer.y)
		if hit do c.over = true
		token := tab_active_token(id, i)
		if !pointer_held(c) && c.pointer.pressed && hit {
			c.active = token
			c.changed = true
		}
		if !pointer_held(c) && c.pointer.released && c.active == token {
			c.active = 0
			if hit {
				result = i
				c.changed = true
			}
		}
		fill := COLORS.button
		pressed := c.active == token && c.pointer.down
		if pressed do fill = COLORS.pressed
		else if i == result do fill = COLORS.accent
		else if hit do fill = COLORS.hover
		draw_bevel(c, r, r, fill, !pressed && i != result)
		button_label(c, r, name, true, pressed || i == result)
		rx += bw
	}
	if result != current do sound.play(.Tab)
	return result
}


// Six tabs in two rows of three, above the content row. Same click, look and
// width fitting as tabs_fit; each row splits the width evenly between its tabs.
tabs_fit_2rows :: proc(c: ^Context, id, x, y, w: int, names: []string, current: int) -> int {
	if len(names) == 0 do return current
	result := current
	for name, i in names {
		row := i / TABS2_COLS
		col := i % TABS2_COLS
		row_start := row * TABS2_COLS
		row_count := min(TABS2_COLS, len(names) - row_start)
		bw := w / row_count
		bx := x + col * bw
		if col == row_count - 1 do bw = x + w - bx
		r := Rect{bx, y + row * (TABS2_ROW_H + TABS2_ROW_GAP), bw, TABS2_ROW_H}
		hit := !pointer_held(c) && inside(r, c.pointer.x, c.pointer.y)
		if hit do c.over = true
		if !pointer_held(c) && c.pointer.pressed && hit {
			c.active = tab_active_token(id, i)
			c.changed = true
		}
		if !pointer_held(c) && c.pointer.released && c.active == tab_active_token(id, i) {
			c.active = 0
			if hit {
				result = i
				c.changed = true
			}
		}
		fill := COLORS.button
		pressed := c.active == tab_active_token(id, i) && c.pointer.down
		if pressed do fill = COLORS.pressed
		else if i == result do fill = COLORS.accent
		else if hit do fill = COLORS.hover
		draw_bevel(c, r, r, fill, !pressed && i != result)
		button_label(c, r, name, true, pressed || i == result)
	}
	if result != current do sound.play(.Tab)
	return result
}

// A clickable colour swatch with hover, pressed and selected borders. It is
// blocked while a modal is open and never opens one itself.
swatch_button :: proc(
	c: ^Context, id, x, y, w, h: int, color: [3]f32, selected := false,
) -> bool {
	r := Rect{x, y, w, h}
	if r.w <= 0 || r.h <= 0 do return false
	blocked := pointer_held(c)
	hit := !blocked && inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if !blocked && c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	fired := false
	if !blocked && c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			fired = true
			c.changed = true
			sound.play(.Click)
		}
	}
	pressed := c.active == id && c.pointer.down
	clip := viewport(c)
	fill_at(c, clip, r.x, r.y, r.w, r.h, linear_rgb_u32(color))
	border := COLORS.border
	if pressed do border = COLORS.pressed
	else if selected do border = COLORS.accent
	else if hit do border = COLORS.hover
	draw_border(c, clip, r, border)
	return fired
}
