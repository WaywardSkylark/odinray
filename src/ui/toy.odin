// SPDX-License-Identifier: GPL-2.0-or-later
// The toy-box pieces of the kit: discs and triangles for little drawings, big
// picture buttons (their pictures are in icons.odin),
// stamp tiles, a speech bubble that wraps its words, and the double-size heading.
package ui


// A 2 px dark shadow below and to the right: what makes buttons look like chunky blocks.
SHADOW :: 2

drop_shadow :: proc(c: ^Context, clip: Rect, r: Rect) {
	fill_at(c, clip, r.x + SHADOW, r.y + r.h, r.w, SHADOW, COLORS.border)
	fill_at(c, clip, r.x + r.w, r.y + SHADOW, SHADOW, r.h, COLORS.border)
}

// A filled disc of radius r centred on cx, cy, with an optional one-pixel outline.
disc :: proc(c: ^Context, clip: Rect, cx, cy, r: int, fill: u32, outline: u32 = 0, has_outline := true) {
	if r <= 0 do return
	for dy in -r ..= r {
		for dx in -r ..= r {
			d := dx * dx + dy * dy
			if d > r * r + r do continue
			edge := d > (r - 1) * (r - 1) + (r - 1)
			fill_at(c, clip, cx + dx, cy + dy, 1, 1, outline if edge && has_outline else fill)
		}
	}
}

// A filled triangle; points are pixel centres.
triangle :: proc(c: ^Context, clip: Rect, a, b, p: [2]int, fill: u32) {
	x0 := min(a.x, b.x, p.x)
	x1 := max(a.x, b.x, p.x)
	y0 := min(a.y, b.y, p.y)
	y1 := max(a.y, b.y, p.y)
	edge :: proc(a, b: [2]int, x, y: int) -> int { return (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x) }
	area := edge(a, b, p.x, p.y)
	if area == 0 do return
	for y in y0 ..= y1 {
		for x in x0 ..= x1 {
			w0 := edge(b, p, x, y)
			w1 := edge(p, a, x, y)
			w2 := edge(a, b, x, y)
			if area > 0 && w0 >= 0 && w1 >= 0 && w2 >= 0 || area < 0 && w0 <= 0 && w1 <= 0 && w2 <= 0 {
				fill_at(c, clip, x, y, 1, 1, fill)
			}
		}
	}
}

// What a picture shows. Tools first, then the kinds of thing in a scene.
Icon :: enum {
	None,
	Add, Shape, Look, Paint, Textures, Nodes, Package, Rig, Sky, Level, Edit,
	Sphere, Box, Cylinder, Torus, Cone, Plane, Mesh, Terrain, Room, Player, Item, Model, Group, Light, Jump_Pad, Teleporter, Arrival, Lamp,
	Draft, Normal, Fine,
}

// A shaded ball: the Look picture, material stamps and the Sphere.
ball :: proc(c: ^Context, clip: Rect, cx, cy, r: int, color: u32) {
	disc(c, clip, cx, cy, r, color, COLORS.border)
	hr := max(r / 3, 1)
	disc(c, clip, cx - r / 3, cy - r / 3, hr, 0x00FFFFFF, 0, false)
}

shade :: proc(color: u32, by: f32) -> u32 {
	r := u32(clamp(f32((color >> 16) & 0xff) * by, 0, 255))
	g := u32(clamp(f32((color >> 8) & 0xff) * by, 0, 255))
	b := u32(clamp(f32(color & 0xff) * by, 0, 255))
	return r << 16 | g << 8 | b
}

// The press-and-release logic every clickable shares: returns hit, pressed (held down on it)
// and fired (released on it).
@(private)
click :: proc(c: ^Context, id: int, r: Rect, enabled := true) -> (hit, pressed, fired: bool) {
	blocked := pointer_held(c) || !enabled
	hit = !blocked && inside(r, c.pointer.x, c.pointer.y)
	if hit do c.over = true
	if !blocked && c.pointer.pressed && hit {
		c.active = id
		c.changed = true
	}
	if !blocked && c.pointer.released && c.active == id {
		c.active = 0
		if hit {
			fired = true
			c.changed = true
		}
	}
	pressed = !blocked && c.active == id && c.pointer.down
	return
}

// A big picture button with its name under the picture. A chosen one is orange and pushed in;
// the rest stand up on a drop shadow and sink when pressed.
picture_button :: proc(c: ^Context, id: int, r: Rect, icon: Icon, name: string, chosen := false, enabled := true, tint: u32 = 0) -> bool {
	clip := viewport(c)
	hit, pressed, fired := click(c, id, r, enabled)
	face := COLORS.button
	if !enabled do face = COLORS.background
	else if chosen do face = COLORS.accent
	else if pressed do face = COLORS.pressed
	else if hit do face = COLORS.hover
	down := chosen || pressed
	b := r
	if down {
		b.x += SHADOW / 2
		b.y += SHADOW / 2
	} else {
		drop_shadow(c, clip, b)
	}
	draw_bevel(c, clip, b, face, !down)
	label_h := GLYPH_H + 2 if name != "" else 0
	draw_icon(c, b, icon, b.x + b.w / 2, b.y + (b.h - label_h) / 2 + 1, tint if tint != 0 else current_look().tint)
	if name != "" do centred_label(c, b, b.y + b.h - GLYPH_H - 3, name, COLORS.text if enabled else COLORS.dim)
	return fired
}

// text centred across r at y: in the display font when it fits, otherwise the body font.
centred_label :: proc(c: ^Context, r: Rect, y: int, text: string, color: u32) {
	if dw := display_width(text); dw <= r.w - 4 {
		display_text_at(c, r, r.x + (r.w - dw) / 2, y + 1, text, color)
	} else {
		if text_width(text) > r.w do c.labels_cut, c.label_cut = c.labels_cut + 1, text
		text_at(c, r, r.x + (r.w - text_width(text)) / 2, y, text, color)
	}
}

// A chunky text button standing on a drop shadow, for the top bar and the drawer's big actions.
block_button :: proc(c: ^Context, id: int, r: Rect, text: string, face: u32 = COLORS.button, enabled := true) -> bool {
	clip := viewport(c)
	hit, pressed, fired := click(c, id, r, enabled)
	fill := face
	if !enabled do fill = COLORS.background
	else if pressed do fill = COLORS.pressed
	else if hit do fill = COLORS.hover
	b := r
	if pressed {
		b.x += SHADOW / 2
		b.y += SHADOW / 2
	} else {
		drop_shadow(c, clip, b)
	}
	draw_bevel(c, clip, b, fill, !pressed)
	centred_label(c, b, b.y + (b.h - DISPLAY_H) / 2, text, COLORS.text if enabled else COLORS.dim)   // room for descenders (y, g, p)
	return fired
}

// A material stamp: a shaded ball in the material's colour over its name.
ball_stamp :: proc(c: ^Context, id: int, r: Rect, color: u32, name: string) -> bool {
	clip := viewport(c)
	hit, pressed, fired := click(c, id, r)
	face := COLORS.pressed if pressed else (COLORS.hover if hit else COLORS.button)
	b := r
	if pressed {
		b.x += 1
		b.y += 1
	} else {
		drop_shadow(c, clip, b)
	}
	draw_bevel(c, clip, b, face, !pressed)
	ball(c, b, b.x + b.w / 2, b.y + (b.h - GLYPH_H - 2) / 2 + 1, 7, color)
	centred_label(c, b, b.y + b.h - GLYPH_H - 3, name, COLORS.text)
	return fired
}

// The tool's name at double size, and a line under it saying what the tool is for.
heading :: proc(c: ^Context, x, y, w: int, title, blurb: string) {
	clip := intersect(viewport(c), {x, y, w, 2 * GLYPH_H + 14})
	display_text_at(c, clip, x + 1, y + 1, title, COLORS.bevel_light, 2)
	display_text_at(c, clip, x, y, title, COLORS.text, 2)
	text_at(c, clip, x, y + 2 * GLYPH_H + 3, blurb, COLORS.dim)
}

// Words split into lines no wider than w pixels, at most len(out) lines; a word too long for a
// line is cut, and words past the last line are left out. Returns how many lines were used.
wrap_text :: proc(text: string, w: int, out: []string) -> int {
	per := max(w / GLYPH_W, 1)
	n := 0
	rest := text
	for len(rest) > 0 && n < len(out) {
		for len(rest) > 0 && rest[0] == ' ' do rest = rest[1:]
		if len(rest) == 0 do break
		if len(rest) <= per {
			out[n] = rest
			n += 1
			break
		}
		cut := -1
		for i in 0 ..= min(per, len(rest) - 1) do if rest[i] == ' ' do cut = i
		if cut <= 0 do cut = per
		out[n] = rest[:cut]
		n += 1
		rest = rest[cut:]
	}
	return n
}

// The helper: a small round lamp with a face, ours alone. It blinks now and then.
helper :: proc(c: ^Context, clip: Rect, cx, cy: int) {
	k := COLORS.border
	fill_at(c, clip, cx - 4, cy + 8, 9, 5, k)
	fill_at(c, clip, cx - 3, cy + 9, 7, 1, COLORS.dim)
	fill_at(c, clip, cx - 3, cy + 11, 7, 1, COLORS.dim)
	disc(c, clip, cx, cy, 9, COLORS.hover, k)
	disc(c, clip, cx - 3, cy - 3, 2, 0x00FFFFFF, 0, false)
	blink := c.time > 0 && int(c.time * 10) % 47 == 46
	if blink {
		fill_at(c, clip, cx - 4, cy - 1, 3, 1, k)
		fill_at(c, clip, cx + 2, cy - 1, 3, 1, k)
	} else {
		fill_at(c, clip, cx - 4, cy - 2, 2, 3, k)
		fill_at(c, clip, cx + 3, cy - 2, 2, 3, k)
	}
	fill_at(c, clip, cx - 3, cy + 3, 1, 1, k)
	fill_at(c, clip, cx - 2, cy + 4, 5, 1, k)
	fill_at(c, clip, cx + 3, cy + 3, 1, 1, k)
}

// A speech bubble from the helper, holding `text` wrapped to fit. The helper stands on the left.
speech_bubble :: proc(c: ^Context, r: Rect, text: string) {
	clip := viewport(c)
	helper(c, clip, r.x + 11, r.y + r.h / 2 - 2)
	b := Rect{r.x + 28, r.y, r.w - 28 - SHADOW, r.h - SHADOW}
	if b.w <= 8 do return
	drop_shadow(c, clip, b)
	fill_at(c, clip, b.x, b.y, b.w, b.h, COLORS.field)
	draw_border(c, clip, b, COLORS.border)
	ty := b.y + b.h / 2
	triangle(c, clip, {b.x - 6, ty + 2}, {b.x, ty - 3}, {b.x, ty + 6}, COLORS.border)
	triangle(c, clip, {b.x - 4, ty + 2}, {b.x + 1, ty - 2}, {b.x + 1, ty + 5}, COLORS.field)
	lines: [4]string
	room := max((b.h - 6) / (GLYPH_H + 2), 1)
	n := wrap_text(text, b.w - 2 * PAD, lines[:min(room, len(lines))])
	top := b.y + (b.h - n * (GLYPH_H + 2) + 2) / 2
	for i in 0 ..< n do text_at(c, b, b.x + PAD, top + i * (GLYPH_H + 2), lines[i], COLORS.text)
}

// The title bar's strip: purple fading to magenta across r, with a lemon seam under it.
title_strip :: proc(c: ^Context, r: Rect) {
	clip := intersect(viewport(c), r)
	if clip.w <= 0 || clip.h <= 0 do return
	if inside(r, c.pointer.x, c.pointer.y) do c.over = true
	for x in 0 ..< r.w {
		t := f32(x) / f32(max(r.w - 1, 1))
		mix :: proc(a, b: u32, shift: uint, t: f32) -> u32 {
			av := f32((a >> shift) & 0xff)
			bv := f32((b >> shift) & 0xff)
			return u32(av + (bv - av) * t) << shift
		}
		col := mix(COLORS.title_left, COLORS.title_right, 16, t) | mix(COLORS.title_left, COLORS.title_right, 8, t) | mix(COLORS.title_left, COLORS.title_right, 0, t)
		fill_at(c, clip, r.x + x, r.y, 1, r.h, col)
	}
	title_edge(c, clip, r)
}

// A chip on the Things shelf: the thing's picture and name. The chosen one is orange and pushed
// in. Clipped to `clip`, which is the shelf's list.
thing_chip :: proc(c: ^Context, id: int, r: Rect, clip: Rect, icon: Icon, tint: u32, name: string, chosen: bool) -> bool {
	vis := intersect(clip, r)
	if vis.w <= 0 || vis.h <= 0 do return false
	hit, pressed, fired := click(c, id, vis)
	face := COLORS.field
	if chosen do face = COLORS.accent
	else if pressed do face = COLORS.pressed
	else if hit do face = COLORS.hover
	b := r
	down := chosen || pressed
	full := intersect(clip, Rect{r.x, r.y, r.w + SHADOW, r.h + SHADOW})
	if down {
		b.x += 1
		b.y += 1
	} else {
		drop_shadow(c, full, b)
	}
	draw_bevel(c, full, b, face, !down)
	inner := intersect(full, Rect{b.x + 2, b.y + 2, b.w - 4, b.h - 4})
	// A name too long beside its icon takes the icon's room; still too long, it shows whole in a tooltip.
	text_x := b.x + 22
	if text_width(name) > b.x + b.w - 3 - text_x {
		text_x = b.x + 4
	} else {
		draw_icon(c, inner, icon, b.x + 11, b.y + b.h / 2, tint, small = true)
	}
	text_at(c, inner, text_x, b.y + (b.h - GLYPH_H) / 2 + 1, name, COLORS.text)
	if text_width(name) > b.x + b.w - 3 - text_x do tooltip(c, vis.x, vis.y, vis.w, vis.h, name)
	return fired
}


// A button showing a dark dot of `radius` pixels: a brush size. The chosen one is orange and
// pushed in.
dot_button :: proc(c: ^Context, id: int, r: Rect, radius: int, chosen: bool) -> bool {
	clip := viewport(c)
	hit, pressed, fired := click(c, id, r)
	face := COLORS.button
	if chosen do face = COLORS.accent
	else if pressed do face = COLORS.pressed
	else if hit do face = COLORS.hover
	b := r
	down := chosen || pressed
	if down {
		b.x += 1
		b.y += 1
	} else {
		drop_shadow(c, clip, b)
	}
	draw_bevel(c, clip, b, face, !down)
	disc(c, b, b.x + b.w / 2, b.y + b.h / 2, radius, COLORS.border, COLORS.border)
	return fired
}

// A big paint swatch: a block of the colour itself. The chosen one has a lemon frame and sits
// pushed in.
colour_block :: proc(c: ^Context, id: int, r: Rect, color: u32, chosen: bool) -> bool {
	clip := viewport(c)
	_, pressed, fired := click(c, id, r)
	b := r
	down := chosen || pressed
	if chosen {
		frame := Rect{r.x - 2, r.y - 2, r.w + 4 + SHADOW, r.h + 4 + SHADOW}
		fill_at(c, clip, frame.x, frame.y, frame.w, frame.h, COLORS.hover)
		draw_border(c, clip, frame, COLORS.border)
	}
	if down {
		b.x += 1
		b.y += 1
	} else {
		drop_shadow(c, clip, b)
	}
	draw_bevel(c, clip, b, color, !down)
	return fired
}

// A colour as the eye sees it (0x00RRGGBB) in the linear space materials and paint are kept in.
linear_from_hex :: proc(c: u32) -> [3]f32 {
	return {
		linear_from_srgb(f32((c >> 16) & 0xff) / 255),
		linear_from_srgb(f32((c >> 8) & 0xff) / 255),
		linear_from_srgb(f32(c & 0xff) / 255),
	}
}
