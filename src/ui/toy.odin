// SPDX-License-Identifier: GPL-2.0-or-later
// The toy-box pieces of the kit: discs, triangles and thick lines for little pictures, the
// pictures themselves (all drawn for odinray, in the kit's own colours), big picture buttons,
// stamp tiles, a speech bubble that wraps its words, and the double-size heading.
package ui

import "core:math"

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

// An ellipse with radii rx, ry: discs squashed for rings and tube ends.
oval :: proc(c: ^Context, clip: Rect, cx, cy, rx, ry: int, fill: u32, outline: u32) {
	if rx <= 0 || ry <= 0 do return
	for dy in -ry ..= ry {
		for dx in -rx ..= rx {
			fx := f32(dx) / (f32(rx) + 0.5)
			fy := f32(dy) / (f32(ry) + 0.5)
			d := fx * fx + fy * fy
			if d > 1 do continue
			ix := f32(dx) / max(f32(rx) - 0.5, 0.5)
			iy := f32(dy) / max(f32(ry) - 0.5, 0.5)
			fill_at(c, clip, cx + dx, cy + dy, 1, 1, outline if ix * ix + iy * iy > 1 else fill)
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

// A line `thick` pixels wide.
line :: proc(c: ^Context, clip: Rect, a, b: [2]int, color: u32, thick := 1) {
	dx := abs(b.x - a.x)
	dy := -abs(b.y - a.y)
	sx := 1 if a.x < b.x else -1
	sy := 1 if a.y < b.y else -1
	err := dx + dy
	x, y := a.x, a.y
	o := (thick - 1) / 2
	for {
		fill_at(c, clip, x - o, y - o, thick, thick, color)
		if x == b.x && y == b.y do break
		e2 := 2 * err
		if e2 >= dy { err += dy; x += sx }
		if e2 <= dx { err += dx; y += sy }
	}
}

// What a picture shows. Tools first, then the kinds of thing in a scene.
Icon :: enum {
	None,
	Add, Shape, Look, Paint, Rig, Sky, Level, Edit,
	Sphere, Box, Cylinder, Torus, Cone, Plane, Mesh, Terrain, Room, Player, Item, Model, Group, Light,
	Draft, Normal, Fine,
}

// A shaded ball: the Look picture, material stamps and the Sphere.
ball :: proc(c: ^Context, clip: Rect, cx, cy, r: int, color: u32) {
	disc(c, clip, cx, cy, r, color, COLORS.border)
	hr := max(r / 3, 1)
	disc(c, clip, cx - r / 3, cy - r / 3, hr, 0x00FFFFFF, 0, false)
}

// Draw picture `icon` centred on cx, cy, about 18 px across. `tint` colours a shape picture
// with the thing's own colour; 0 picks a colour from the kit.
draw_icon :: proc(c: ^Context, clip: Rect, icon: Icon, cx, cy: int, tint: u32 = 0) {
	k := COLORS.border
	switch icon {
	case .None:
	case .Add:   // a lemon sparkle with a pink plus in it
		triangle(c, clip, {cx, cy - 9}, {cx - 3, cy}, {cx + 3, cy}, k)
		triangle(c, clip, {cx, cy + 9}, {cx - 3, cy}, {cx + 3, cy}, k)
		triangle(c, clip, {cx - 9, cy}, {cx, cy - 3}, {cx, cy + 3}, k)
		triangle(c, clip, {cx + 9, cy}, {cx, cy - 3}, {cx, cy + 3}, k)
		triangle(c, clip, {cx, cy - 7}, {cx - 2, cy}, {cx + 2, cy}, COLORS.hover)
		triangle(c, clip, {cx, cy + 7}, {cx - 2, cy}, {cx + 2, cy}, COLORS.hover)
		triangle(c, clip, {cx - 7, cy}, {cx, cy - 2}, {cx, cy + 2}, COLORS.hover)
		triangle(c, clip, {cx + 7, cy}, {cx, cy - 2}, {cx, cy + 2}, COLORS.hover)
		fill_at(c, clip, cx - 1, cy - 3, 3, 7, COLORS.pressed)
		fill_at(c, clip, cx - 3, cy - 1, 7, 3, COLORS.pressed)
	case .Shape:  // a block with four arrows: move it about
		fill_at(c, clip, cx - 4, cy - 4, 9, 9, k)
		fill_at(c, clip, cx - 3, cy - 3, 7, 7, COLORS.field)
		for d in ([4][2]int{{0, -1}, {0, 1}, {-1, 0}, {1, 0}}) {
			tip := [2]int{cx + d.x * 10, cy + d.y * 10}
			back := [2]int{cx + d.x * 6, cy + d.y * 6}
			side := [2]int{d.y * 4, d.x * 4}
			triangle(c, clip, tip, back + side, back - side, k)
			triangle(c, clip, tip - d, back + side / 2, back - side / 2, COLORS.accent)
		}
	case .Look:
		ball(c, clip, cx, cy, 8, tint if tint != 0 else COLORS.title_right)
	case .Paint:  // a fat brush with a wet pink tip
		line(c, clip, {cx + 7, cy - 8}, {cx, cy - 1}, k, 4)
		line(c, clip, {cx + 7, cy - 8}, {cx, cy - 1}, 0x00B07040, 2)
		triangle(c, clip, {cx - 1, cy - 3}, {cx + 3, cy + 1}, {cx - 8, cy + 8}, k)
		triangle(c, clip, {cx - 1, cy - 1}, {cx + 1, cy + 1}, {cx - 6, cy + 6}, COLORS.pressed)
	case .Rig:    // a bone
		fill_at(c, clip, cx - 6, cy - 2, 13, 5, k)
		fill_at(c, clip, cx - 6, cy - 1, 13, 3, COLORS.field)
		for ex in ([2]int{-7, 7}) {
			disc(c, clip, cx + ex, cy - 3, 3, COLORS.field, k)
			disc(c, clip, cx + ex, cy + 3, 3, COLORS.field, k)
		}
		fill_at(c, clip, cx - 5, cy - 1, 11, 3, COLORS.field)
	case .Sky:    // a sun
		for i in 0 ..< 8 {
			a := f32(i) * math.PI / 4
			p0 := [2]int{cx + int(math.round(7 * math.cos(a))), cy + int(math.round(7 * math.sin(a)))}
			p1 := [2]int{cx + int(math.round(10 * math.cos(a))), cy + int(math.round(10 * math.sin(a)))}
			line(c, clip, p0, p1, COLORS.accent, 2)
		}
		disc(c, clip, cx, cy, 6, COLORS.hover, k)
	case .Level:  // a flag on a pole
		fill_at(c, clip, cx - 6, cy - 9, 2, 18, k)
		fill_at(c, clip, cx - 9, cy + 8, 9, 2, k)
		triangle(c, clip, {cx - 4, cy - 9}, {cx + 9, cy - 5}, {cx - 4, cy - 1}, k)
		triangle(c, clip, {cx - 3, cy - 7}, {cx + 6, cy - 5}, {cx - 3, cy - 3}, COLORS.pressed)
	case .Edit:   // a box with its corner points showing
		fill_at(c, clip, cx - 6, cy - 6, 13, 13, k)
		fill_at(c, clip, cx - 5, cy - 5, 11, 11, COLORS.field)
		for p in ([4][2]int{{-6, -6}, {6, -6}, {-6, 6}, {6, 6}}) {
			fill_at(c, clip, cx + p.x - 2, cy + p.y - 2, 5, 5, k)
			fill_at(c, clip, cx + p.x - 1, cy + p.y - 1, 3, 3, COLORS.accent)
		}
	case .Sphere:
		ball(c, clip, cx, cy, 7, tint if tint != 0 else 0x00F09080)
	case .Box:
		col := tint if tint != 0 else 0x008AB0E8
		top := shade(col, 1.25)
		side := shade(col, 0.8)
		triangle(c, clip, {cx - 7, cy - 3}, {cx, cy - 7}, {cx + 7, cy - 3}, top)
		triangle(c, clip, {cx - 7, cy - 3}, {cx + 7, cy - 3}, {cx, cy + 1}, top)
		fill_at(c, clip, cx - 7, cy - 3, 7, 11, col)
		fill_at(c, clip, cx, cy - 3, 8, 11, side)
		triangle(c, clip, {cx - 7, cy - 3}, {cx, cy + 1}, {cx - 7, cy - 1}, col)
		triangle(c, clip, {cx + 7, cy - 3}, {cx, cy + 1}, {cx + 7, cy - 1}, side)
		line(c, clip, {cx - 7, cy - 3}, {cx, cy - 7}, k)
		line(c, clip, {cx, cy - 7}, {cx + 7, cy - 3}, k)
		line(c, clip, {cx - 7, cy - 3}, {cx, cy + 1}, k)
		line(c, clip, {cx, cy + 1}, {cx + 7, cy - 3}, k)
		line(c, clip, {cx, cy + 1}, {cx, cy + 8}, k)
		line(c, clip, {cx - 7, cy - 3}, {cx - 7, cy + 4}, k)
		line(c, clip, {cx + 7, cy - 3}, {cx + 7, cy + 4}, k)
		line(c, clip, {cx - 7, cy + 4}, {cx, cy + 8}, k)
		line(c, clip, {cx, cy + 8}, {cx + 7, cy + 4}, k)
	case .Cylinder:
		col := tint if tint != 0 else 0x00F0D878
		oval(c, clip, cx, cy + 5, 6, 3, col, k)
		fill_at(c, clip, cx - 6, cy - 5, 13, 10, col)
		fill_at(c, clip, cx + 2, cy - 5, 5, 10, shade(col, 0.85))
		fill_at(c, clip, cx - 6, cy - 5, 1, 10, k)
		fill_at(c, clip, cx + 6, cy - 5, 1, 10, k)
		oval(c, clip, cx, cy - 5, 6, 3, shade(col, 1.25), k)
	case .Torus:
		col := tint if tint != 0 else 0x0090E0A8
		oval(c, clip, cx, cy, 9, 6, col, k)
		oval(c, clip, cx, cy - 1, 3, 2, COLORS.background, k)
	case .Cone:
		col := tint if tint != 0 else 0x00C898E0
		oval(c, clip, cx, cy + 5, 7, 3, shade(col, 0.85), k)
		triangle(c, clip, {cx, cy - 9}, {cx - 7, cy + 5}, {cx + 7, cy + 5}, k)
		triangle(c, clip, {cx, cy - 7}, {cx - 5, cy + 5}, {cx + 5, cy + 5}, col)
		triangle(c, clip, {cx, cy - 7}, {cx + 1, cy + 5}, {cx + 5, cy + 5}, shade(col, 0.85))
	case .Plane:  // a flat floor seen from above at a slant
		col := tint if tint != 0 else 0x00C8C8B0
		triangle(c, clip, {cx - 9, cy + 5}, {cx - 3, cy - 4}, {cx + 9, cy - 4}, k)
		triangle(c, clip, {cx - 9, cy + 5}, {cx + 9, cy - 4}, {cx + 3, cy + 5}, k)
		triangle(c, clip, {cx - 7, cy + 4}, {cx - 2, cy - 3}, {cx + 7, cy - 3}, col)
		triangle(c, clip, {cx - 7, cy + 4}, {cx + 7, cy - 3}, {cx + 2, cy + 4}, col)
	case .Mesh:   // a box of faces: the editable kind
		col := tint if tint != 0 else 0x00C0C0C8
		fill_at(c, clip, cx - 7, cy - 7, 15, 15, k)
		fill_at(c, clip, cx - 6, cy - 6, 13, 13, col)
		fill_at(c, clip, cx, cy - 6, 1, 13, k)
		fill_at(c, clip, cx - 6, cy, 13, 1, k)
		for p in ([4][2]int{{-7, -7}, {7, -7}, {-7, 7}, {7, 7}}) do fill_at(c, clip, cx + p.x - 1, cy + p.y - 1, 3, 3, COLORS.accent)
	case .Terrain:
		col := tint if tint != 0 else 0x0088B070
		triangle(c, clip, {cx - 9, cy + 7}, {cx - 3, cy - 5}, {cx + 3, cy + 7}, k)
		triangle(c, clip, {cx - 3, cy + 7}, {cx + 4, cy - 8}, {cx + 10, cy + 7}, k)
		triangle(c, clip, {cx - 7, cy + 6}, {cx - 3, cy - 3}, {cx + 1, cy + 6}, col)
		triangle(c, clip, {cx - 1, cy + 6}, {cx + 4, cy - 6}, {cx + 8, cy + 6}, shade(col, 1.15))
		triangle(c, clip, {cx + 2, cy - 2}, {cx + 4, cy - 6}, {cx + 6, cy - 2}, 0x00FFFFFF)
	case .Room:
		col := tint if tint != 0 else 0x00C8C0B0
		triangle(c, clip, {cx - 9, cy - 2}, {cx, cy - 9}, {cx + 9, cy - 2}, k)
		triangle(c, clip, {cx - 6, cy - 3}, {cx, cy - 7}, {cx + 6, cy - 3}, COLORS.pressed)
		fill_at(c, clip, cx - 7, cy - 2, 15, 10, k)
		fill_at(c, clip, cx - 6, cy - 1, 13, 8, col)
		fill_at(c, clip, cx - 2, cy + 2, 4, 6, COLORS.dim)
	case .Player:  // a little figure
		col := tint if tint != 0 else COLORS.accent
		disc(c, clip, cx, cy - 6, 3, COLORS.field, k)
		fill_at(c, clip, cx - 4, cy - 2, 9, 7, k)
		fill_at(c, clip, cx - 3, cy - 1, 7, 5, col)
		fill_at(c, clip, cx - 3, cy + 5, 3, 4, k)
		fill_at(c, clip, cx + 1, cy + 5, 3, 4, k)
	case .Item:   // a pickup crate with a cross
		fill_at(c, clip, cx - 7, cy - 7, 15, 15, k)
		fill_at(c, clip, cx - 6, cy - 6, 13, 13, COLORS.field)
		fill_at(c, clip, cx - 1, cy - 4, 3, 9, tint if tint != 0 else 0x00E03030)
		fill_at(c, clip, cx - 4, cy - 1, 9, 3, tint if tint != 0 else 0x00E03030)
	case .Model:  // an imported model: a little statue on a plinth
		col := tint if tint != 0 else 0x00B8A0D8
		fill_at(c, clip, cx - 7, cy + 5, 15, 4, k)
		fill_at(c, clip, cx - 6, cy + 6, 13, 2, COLORS.field)
		disc(c, clip, cx, cy - 4, 5, col, k)
		fill_at(c, clip, cx - 2, cy + 1, 5, 4, k)
		fill_at(c, clip, cx - 1, cy + 1, 3, 4, col)
	case .Group:  // two shapes stuck together: a boolean
		ball(c, clip, cx - 3, cy - 2, 6, tint if tint != 0 else 0x00F09080)
		fill_at(c, clip, cx - 1, cy - 1, 9, 9, k)
		fill_at(c, clip, cx, cy, 7, 7, 0x008AB0E8)
	case .Light:
		disc(c, clip, cx, cy - 2, 6, COLORS.hover, k)
		fill_at(c, clip, cx - 3, cy + 4, 7, 4, k)
		fill_at(c, clip, cx - 2, cy + 4, 5, 2, COLORS.dim)
	case .Draft:  // big chunky pixels: quick
		for i in 0 ..< 4 do fill_at(c, clip, cx - 8 + (i % 2) * 8, cy - 8 + (i / 2) * 8, 8, 8, COLORS.accent if (i % 3) == 0 else COLORS.field)
		draw_border(c, clip, {cx - 8, cy - 8, 16, 16}, k)
	case .Normal:
		for i in 0 ..< 16 do fill_at(c, clip, cx - 8 + (i % 4) * 4, cy - 8 + (i / 4) * 4, 4, 4, COLORS.accent if (i % 3) == 0 else COLORS.field)
		draw_border(c, clip, {cx - 8, cy - 8, 16, 16}, k)
	case .Fine:
		for i in 0 ..< 64 do fill_at(c, clip, cx - 8 + (i % 8) * 2, cy - 8 + (i / 8) * 2, 2, 2, COLORS.accent if (i % 3) == 0 else COLORS.field)
		draw_border(c, clip, {cx - 8, cy - 8, 16, 16}, k)
	}
}

// Brighter or darker by `by`, clamped.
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
	blocked := c.modal || !enabled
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
	draw_icon(c, b, icon, b.x + b.w / 2, b.y + (b.h - label_h) / 2 + 1, tint)
	if name != "" {
		tw := text_width(name)
		text_at(c, b, b.x + (b.w - tw) / 2, b.y + b.h - GLYPH_H - 3, name, COLORS.text if enabled else COLORS.dim)
	}
	return fired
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
	tw := text_width(text)
	text_at(c, b, b.x + (b.w - tw) / 2, b.y + (b.h - GLYPH_H) / 2 + 1, text, COLORS.text if enabled else COLORS.dim)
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
	tw := text_width(name)
	text_at(c, b, b.x + (b.w - tw) / 2, b.y + b.h - GLYPH_H - 3, name, COLORS.text)
	return fired
}

// The tool's name at double size, and a line under it saying what the tool is for.
heading :: proc(c: ^Context, x, y, w: int, title, blurb: string) {
	clip := intersect(viewport(c), {x, y, w, 2 * GLYPH_H + 14})
	draw_text_clipped(c.framebuffer, c.w, c.h, x + 1, y + 1, title, COLORS.bevel_light, clip, 2)
	draw_text_clipped(c.framebuffer, c.w, c.h, x, y, title, COLORS.text, clip, 2)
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
		fill_at(c, clip, r.x + x, r.y, 1, r.h - 1, col)
	}
	fill_at(c, clip, r.x, r.y + r.h - 1, r.w, 1, COLORS.hover)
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
	draw_icon(c, inner, icon, b.x + 11, b.y + b.h / 2, tint)
	text_at(c, inner, b.x + 22, b.y + (b.h - GLYPH_H) / 2 + 1, name, COLORS.text)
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
