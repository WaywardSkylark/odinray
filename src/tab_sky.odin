// SPDX-License-Identifier: GPL-2.0-or-later
// The Light tab, in three parts. Sun: aim it with a dome/compass handle, choose its colour and
// strength. Sky: the colours overhead and at the horizon, glow and haze. Lamps: every lamp in the
// scene in a list; picking one selects it and shows its colour, brightness, size and spot.
// How the picture is rendered lives in the Render tab.
package main

import "core:fmt"
import "core:math"
import "core:path/filepath"
import "src:games"
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

// Control ids. A colour field takes its own id and the next two (Hue, Vivid, Light),
// so Strength starts after them.
SKY_DOME_ID :: 82
SKY_COLOR_ID :: 83       // 83 Hue, 84 Vivid, 85 Light
SKY_STRENGTH_ID :: 86
SKY_FROM_HERE_ID :: 87
SKY_TOP_ID :: 720        // 720..722
SKY_HORIZON_ID :: 723    // 723..725
LIGHT_PART_ID :: 726     // 726..728, one per part
LAMP_LIST_ID :: 729
SKY_PICTURE_ID :: 730     // 730 Picture..., 731 None, 732..734 the kinds, 735 Turn, 736 Bright, 737 Size
LAMP_HUE_ID :: 48        // 48 Hue, 49 Vivid, 50 Bright, 51 Size, 52 Spot

Light_Part :: enum { Sun, Sky, Lamps }
light_part: Light_Part
lamp_scroll: int

@(private)
SKY_DEFAULT_SUN_DIR :: scene.Vec3{0.5, 0.8, 0.3}

@(private)
sky_sun_dir :: proc(s: ^scene.Scene) -> scene.Vec3 {
	if len(s.lights) > 0 {
		d := s.lights[0].dir
		l := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
		if l > 1e-6 do return d / l
	}
	d := SKY_DEFAULT_SUN_DIR
	l := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
	return d / l
}

@(private)
sky_sun_color :: proc(s: ^scene.Scene) -> scene.Vec3 {
	if len(s.lights) > 0 do return s.lights[0].color
	return {1, 1, 1}
}

// The toy-box sky dome: a sunken sky-gradient panel with a dome arc, horizon ticks and
// compass letters, and a sun disc at the current direction's dome position.
@(private)
draw_sky_dome :: proc(c: ^ui.Context, s: ^scene.Scene, r: ui.Rect, sun_dir: scene.Vec3, sun_color: scene.Vec3, active: bool) {
	clip := ui.intersect(ui.viewport(c), r)
	ui.draw_bevel(c, clip, r, ui.COLORS.field, false)
	inner := ui.Rect{r.x + 2, r.y + 2, r.w - 4, r.h - 4}
	if inner.w <= 0 || inner.h <= 0 do return

	// Zenith at the top (v=0) fading down to the horizon colour at the bottom (v=1).
	for row in 0 ..< inner.h {
		t := f32(row) / f32(max(inner.h - 1, 1))
		col := s.sky.top + (s.sky.horizon - s.sky.top) * t
		ui.fill_at(c, inner, inner.x, inner.y + row, inner.w, 1, ui.linear_rgb_u32(col))
	}

	// A shallow dome arc over the horizon.
	cx := inner.x + inner.w / 2
	base_y := inner.y + inner.h - 1
	rx := f32(inner.w) * 0.5 - 3
	ry := f32(inner.h) - 5
	if rx > 1 && ry > 1 {
		steps := max(inner.w * 2, 64)
		for i in 0 ..= steps {
			theta := math.PI * f32(i) / f32(steps)
			px := cx + int(math.round(math.cos(theta) * rx))
			py := base_y - int(math.round(math.sin(theta) * ry))
			ui.fill_at(c, inner, px, py, 1, 1, ui.COLORS.bevel_light)
		}
	}

	// Horizon line, compass ticks and letters.
	horizon_y := inner.y + inner.h - 1
	ui.fill_at(c, inner, inner.x, horizon_y, inner.w, 1, ui.COLORS.bevel_dark)
	for i in 0 ..= 8 {
		u := f32(i) / 8
		tx := inner.x + int(math.round(u * f32(max(inner.w - 1, 1))))
		tick_h := 4 if i % 2 == 0 else 2
		ui.fill_at(c, inner, tx, horizon_y - tick_h + 1, 1, tick_h, ui.COLORS.border)
	}
	letters := [4]string{"N", "E", "S", "W"}
	text_y := inner.y + inner.h - ui.GLYPH_H - 3
	for letter, i in letters {
		u := (f32(i) + 0.5) / 4
		lx := inner.x + int(math.round(u * f32(inner.w))) - ui.text_width(letter) / 2
		ui.text_at(c, inner, lx, text_y, letter, ui.COLORS.border)
	}

	// Sun disc at the direction's dome position.
	su, sv := scene.sun_dome_from_direction(sun_dir)
	sx := r.x + int(math.round(su * f32(max(r.w - 1, 1))))
	sy := r.y + int(math.round(sv * f32(max(r.h - 1, 1))))
	ui.disc(c, inner, sx, sy, 3, ui.linear_rgb_u32(sun_color), ui.COLORS.border)

	if active {
		ui.draw_border(c, clip, r, ui.COLORS.accent)
		ui.draw_border(c, clip, ui.Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}, ui.COLORS.accent)
	}
}

sky_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W

	// The three parts, as buttons in a row; the chosen one is orange.
	names := panellayout.LIGHT_PART_NAMES
	for part in Light_Part {
		i := int(part)
		x := X + i * W / len(names)
		r := ui.Rect{x, panellayout.LIGHT_PART_Y, X + (i + 1) * W / len(names) - x - (2 if i < len(names) - 1 else 0), panellayout.LIGHT_PART_H}
		if ui.block_button(c, LIGHT_PART_ID + i, r, names[i], ui.COLORS.accent if light_part == part else ui.COLORS.button) do light_part = part
	}
	switch light_part {
	case .Sun:   sun_part(c, s, history)
	case .Sky:   sky_part(c, s, history)
	case .Lamps: selected = lamps_part(c, s, history, selected)
	}
	return selected
}

sun_part :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	k := s.sky
	sun_dir := sky_sun_dir(s)
	sun_color := sky_sun_color(s)
	sun_changed := false
	dragging := c.pointer.down && !c.pointer.pressed

	// The dome handle: press, drag (clamped to the rectangle) and release.
	dome_r := ui.Rect{X, panellayout.SKY_DOME_Y, W, panellayout.SKY_DOME_H}
	blocked := ui.pointer_held(c)
	dome_hit := !blocked && ui.inside(dome_r, c.pointer.x, c.pointer.y)
	if dome_hit do c.over = true
	if !blocked && c.pointer.pressed && dome_hit {
		c.active = SKY_DOME_ID
		c.changed = true
	}
	if !blocked && c.active == SKY_DOME_ID && c.pointer.down {
		u := clamp(f32(c.pointer.x - dome_r.x) / f32(max(dome_r.w - 1, 1)), 0, 1)
		v := clamp(f32(c.pointer.y - dome_r.y) / f32(max(dome_r.h - 1, 1)), 0, 1)
		dir := scene.sun_direction_from_dome(u, v)
		if dir != sun_dir {
			sun_dir = dir
			sun_changed = true
			c.changed = true
		}
	}
	if !blocked && c.pointer.released && c.active == SKY_DOME_ID {
		c.active = 0
		c.changed = true
	}
	ui.tooltip(c, X, panellayout.SKY_DOME_Y, W, panellayout.SKY_DOME_H,
		"Drag the sun to set heading and height")

	k.sun_disc = ui.toggle(c, 70, X, panellayout.SKY_SUN_DISC_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_SUN_DISC_LABEL, k.sun_disc)
	ui.tooltip(c, X, panellayout.SKY_SUN_DISC_Y, W, panellayout.SKY_ROW_H,
		"Show the sun as a disc in the sky")
	k.sun_glow = ui.slider(c, 71, X, panellayout.SKY_GLOW_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_GLOW_LABEL, k.sun_glow, 0, 1)
	ui.tooltip(c, X, panellayout.SKY_GLOW_Y, W, panellayout.SKY_ROW_H, "Glow around the sun")

	if ui.button(c, SKY_FROM_HERE_ID, X, panellayout.SKY_FROM_HERE_Y, W, panellayout.SKY_FROM_HERE_H,
		panellayout.SKY_FROM_HERE_LABEL) {
		dir := scene.sun_from_camera(s.camera)
		if dir != sun_dir {
			sun_dir = dir
			sun_changed = true
		}
	}
	ui.tooltip(c, X, panellayout.SKY_FROM_HERE_Y, W, panellayout.SKY_FROM_HERE_H,
		"Put the sun behind the camera, onto what you see")

	// The sun's full colour, then how bright it is.
	edited_color := ui.color_field(c, SKY_COLOR_ID, X, panellayout.SKY_COLOR_Y, W,
		panellayout.SKY_COLOR_LABEL, sun_color)
	if edited_color != sun_color {
		sun_color = edited_color
		sun_changed = true
	}
	ui.tooltip(c, X, panellayout.SKY_COLOR_Y, W, ui.COLOR_FIELD_H, "Colour of the sun")

	strength := max(sun_color[0], sun_color[1], sun_color[2])
	new_strength := ui.slider(c, SKY_STRENGTH_ID, X, panellayout.SKY_STRENGTH_Y, W,
		panellayout.SKY_STRENGTH_H, panellayout.SKY_STRENGTH_LABEL, strength, 0, 2)
	if new_strength != strength {
		if strength > 1e-5 {
			sun_color = sun_color * (new_strength / strength)
		} else {
			sun_color = {new_strength, new_strength, new_strength}
		}
		sun_changed = true
	}
	ui.tooltip(c, X, panellayout.SKY_STRENGTH_Y, W, panellayout.SKY_STRENGTH_H,
		"How bright the sun shines, from 0 to 2")

	draw_sky_dome(c, s, dome_r, sun_dir, sun_color, c.active == SKY_DOME_ID && c.pointer.down)

	dragging = dragging || ui.color_picking(c)   // one colour picker session, one undo step
	if sun_changed {
		scene.set_sun(s, history, sun_dir, sun_color, dragging = dragging)
	}
	scene.set_sky(s, history, k, dragging = dragging)   // one drag, one undo step
}

sky_part :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	k := s.sky
	PICTURE_W :: 90
	if ui.button(c, SKY_PICTURE_ID, X, panellayout.SKY_PICTURE_Y, PICTURE_W, panellayout.SKY_PICTURE_H, "Picture...") do request_file_dialog(.Sky_Picture, "")
	ui.tooltip(c, X, panellayout.SKY_PICTURE_Y, PICTURE_W, panellayout.SKY_PICTURE_H,
		fmt.tprintf("The sky shows %s", games.ref_text(k.image) if games.is_ref(k.image) else filepath.base(k.image)) if k.image != "" else "Put a picture in the sky: a wide one, any one of a box's six sides, or one to tile")
	if ui.button(c, SKY_PICTURE_ID + 1, X + PICTURE_W + 2, panellayout.SKY_PICTURE_Y, W - PICTURE_W - 2, panellayout.SKY_PICTURE_H, "None", enabled = k.image != "") {
		k.image, k.image_kind, k.image_scale, k.image_turn, k.image_light = "", .Tiles, 0, 0, 0
	}
	ui.tooltip(c, X + PICTURE_W + 2, panellayout.SKY_PICTURE_Y, W - PICTURE_W - 2, panellayout.SKY_PICTURE_H, "Take the picture off: the sky shows its colours")
	if k.image != "" {
		sky_picture_rows(c, &k)
	} else {
		k.top = ui.color_field(c, SKY_TOP_ID, X, panellayout.SKY_TOP_Y, W, panellayout.SKY_TOP_LABEL, k.top)
		ui.tooltip(c, X, panellayout.SKY_TOP_Y, W, ui.COLOR_FIELD_H, "The sky's colour straight up")
	}
	k.horizon = ui.color_field(c, SKY_HORIZON_ID, X, panellayout.SKY_HORIZON_Y, W, panellayout.SKY_HORIZON_LABEL, k.horizon)
	ui.tooltip(c, X, panellayout.SKY_HORIZON_Y, W, ui.COLOR_FIELD_H, "The sky's colour low down, where it meets the ground")
	k.horizon_glow = ui.slider(c, 72, X, panellayout.SKY_HORIZ_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_HORIZ_LABEL, k.horizon_glow, 0, 1)
	ui.tooltip(c, X, panellayout.SKY_HORIZ_Y, W, panellayout.SKY_ROW_H,
		"Brighten the horizon on the sun's side")
	k.haze = ui.slider(c, 73, X, panellayout.SKY_HAZE_Y, W, panellayout.SKY_ROW_H,
		panellayout.SKY_HAZE_LABEL, k.haze, 0, 0.1)
	ui.tooltip(c, X, panellayout.SKY_HAZE_Y, W, panellayout.SKY_ROW_H, "Fade far things into the sky")
	dragging := (c.pointer.down && !c.pointer.pressed) || ui.color_picking(c)
	scene.set_sky(s, history, k, dragging = dragging)   // one drag, one undo step
}

// How the sky's picture is shown.
@(private = "file")
sky_picture_rows :: proc(c: ^ui.Context, k: ^scene.Sky) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	H :: panellayout.SKY_ROW_H
	TIPS := [scene.Sky_Kind]string{
		.Tiles = "One picture repeated over the sky, as Quake draws its own",
		.Wide  = "One picture all the way round, twice as wide as high (equirectangular)",
		.Box   = "Six pictures round you, named _rt _bk _lf _ft _up _dn, or px nx py ny pz nz: pick any one of them",
	}
	names := panellayout.SKY_KIND_NAMES
	for kind in scene.Sky_Kind {
		i := int(kind)
		x := X + i * W / len(names)
		r := ui.Rect{x, panellayout.SKY_KIND_Y, X + (i + 1) * W / len(names) - x - (2 if i < len(names) - 1 else 0), H}
		if ui.block_button(c, SKY_PICTURE_ID + 2 + i, r, names[i], ui.COLORS.accent if k.image_kind == kind else ui.COLORS.button) && k.image_kind != kind {
			k.image_kind = kind
			if missing := texture.sky_missing(k^); missing != "" do edit_message = fmt.bprintf(edit_message_buf[:], "not there: %s", missing)
		}
		ui.tooltip(c, r.x, r.y, r.w, r.h, TIPS[kind])
	}
	k.image_turn = ui.slider(c, SKY_PICTURE_ID + 5, X, panellayout.SKY_TURN_Y, W, H, "Turn", k.image_turn, -180, 180)
	ui.tooltip(c, X, panellayout.SKY_TURN_Y, W, H, "Turn the picture round you, in degrees")
	light := k.image_light if k.image_light > 0 else 1
	if now := ui.slider(c, SKY_PICTURE_ID + 6, X, panellayout.SKY_LIGHT_Y, W, H, "Bright", light, 0.05, 4); now != light do k.image_light = now
	ui.tooltip(c, X, panellayout.SKY_LIGHT_Y, W, H, "How bright the picture is, and the light it gives in a raytraced picture")
	if k.image_kind != .Tiles do return
	size := k.image_scale if k.image_scale > 0 else 1
	if now := ui.slider(c, SKY_PICTURE_ID + 7, X, panellayout.SKY_SIZE_Y, W, H, "Size", size, 0.05, 4); now != size do k.image_scale = now
	ui.tooltip(c, X, panellayout.SKY_SIZE_Y, W, H, "How big one copy of the picture is")
}

// Put a picture in the sky: a file, or a game's picture by its name. How it is shown follows from the
// picture. One undo step. The message (temp memory) says why not, or which side of a box is missing.
sky_set_picture :: proc(s: ^scene.Scene, history: ^scene.History, path: string) -> (ok: bool, message: string) {
	if _, read, why := texture.texture_load(path); !read do return false, why
	full, err := filepath.abs(path, context.temp_allocator)
	if err != nil || games.is_ref(path) do full = path
	k := s.sky
	k.image, k.image_kind = full, texture.sky_kind_of(full)
	scene.set_sky(s, history, k)
	if missing := texture.sky_missing(k); missing != "" do return true, fmt.tprintf("not there: %s; the sky's colours show in its place", missing)
	return true, ""
}

// The scene's lamps, in node order; the caller's temp allocator holds them.
scene_lamps :: proc(s: ^scene.Scene) -> []scene.Node_ID {
	ids := make([dynamic]scene.Node_ID, context.temp_allocator)
	for &n in s.nodes {
		if n.hidden do continue
		if _, is_lamp := n.kind.(scene.Lamp); is_lamp do append(&ids, n.id)
	}
	return ids[:]
}

lamps_part :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	selected := selected
	lamps := scene_lamps(s)
	if len(lamps) == 0 {
		ui.label(c, X, panellayout.LAMP_LIST_Y + 2, panellayout.LAMPS_NONE_LINE, true)
		return selected
	}
	rows := make([]string, len(lamps), context.temp_allocator)
	picked := -1
	for id, i in lamps {
		rows[i] = scene.find_node(s, id).name
		if rows[i] == "" do rows[i] = "Lamp"
		if id == selected do picked = i
	}
	if i := ui.list(c, LAMP_LIST_ID, X, panellayout.LAMP_LIST_Y, W, panellayout.LAMP_LIST_H, rows, picked, &lamp_scroll); i >= 0 {
		selected = lamps[i]
		picked = i
	}
	ui.tooltip(c, X, panellayout.LAMP_LIST_Y, W, panellayout.LAMP_LIST_H, "Click a lamp to pick it; Shape moves it")
	if picked < 0 {
		ui.label(c, X, panellayout.LAMP_HUE_Y + 2, "Pick a lamp in the list", true)
		return selected
	}
	lamp_settings(c, s, history, selected)
	return selected
}

// The picked lamp's colour (hue and how vivid, with a swatch), brightness, size and spot.
// Dragging a field is one undo step.
lamp_settings :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, id: scene.Node_ID) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	H :: panellayout.LAMP_ROW_H
	n := scene.find_node(s, id)
	if n == nil do return
	l, is_lamp := n.kind.(scene.Lamp)
	if !is_lamp do return
	v := scene.node_values(n)
	hsv := ui.hsv_from_linear(l.color / max(l.color.x, l.color.y, l.color.z, 1e-6))
	if hsv[1] < 1e-4 && c.hue_id == LAMP_HUE_ID do hsv[0] = c.hue_value   // white has no hue: keep the one being dragged
	SWATCH :: 20
	hue := ui.slider(c, LAMP_HUE_ID, X, panellayout.LAMP_HUE_Y, W - SWATCH - 2, H, "Hue", hsv[0], 0, 360)
	ui.swatch(c, X + W - SWATCH, panellayout.LAMP_HUE_Y + 2, SWATCH, 14, ui.linear_rgb_u32(l.color / max(l.color.x, l.color.y, l.color.z, 1e-6)))
	vivid := ui.slider(c, LAMP_HUE_ID + 1, X, panellayout.LAMP_VIVID_Y, W, H, "Vivid", hsv[1], 0, 1)
	if hue != hsv[0] || vivid != hsv[1] {
		c.hue_id, c.hue_value = LAMP_HUE_ID, hue
		l.color = ui.linear_from_hsv({hue, vivid, 1})
	}
	ui.tooltip(c, X, panellayout.LAMP_VIVID_Y, W, H, "0 is white light, 1 is the full colour")
	l.brightness = ui.slider(c, LAMP_HUE_ID + 2, X, panellayout.LAMP_BRIGHT_Y, W, H, "Bright", l.brightness, 0, 100)
	ui.tooltip(c, X, panellayout.LAMP_BRIGHT_Y, W, H, "How much light it gives")
	l.radius = ui.slider(c, LAMP_HUE_ID + 3, X, panellayout.LAMP_SIZE_Y, W, H, "Size", l.radius, 0.02, 2)
	ui.tooltip(c, X, panellayout.LAMP_SIZE_Y, W, H, "A bigger lamp gives softer shadows")
	spot := ui.slider(c, LAMP_HUE_ID + 4, X, panellayout.LAMP_SPOT_Y, W, H, "Spot", math.to_degrees(l.spot), 0, 90)
	if spot != math.to_degrees(l.spot) do l.spot = math.to_radians(spot)
	ui.tooltip(c, X, panellayout.LAMP_SPOT_Y, W, H, "0 shines all round; above 0, a cone this many degrees from its middle (Shape tilts it)")
	if l == n.kind.(scene.Lamp) do return
	v.kind = l
	scene.set_node(s, history, id, v, dragging = c.pointer.down && !c.pointer.pressed)
}
