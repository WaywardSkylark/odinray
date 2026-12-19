// SPDX-License-Identifier: GPL-2.0-or-later
// Add > Lathe: draw half an outline in a flat side view, see it spun round in the picture, and
// make it an editable model. The drawer shows the lathe in place of the Add buttons while it is on.
package main

import "core:math"
import "src:maths"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:sound"
import "src:ui"

ID_LATHE :: 700   // 700..709: the lathe drawer
LATHE_PAD_Y :: panellayout.CONTENT_Y + 22
LATHE_PAD_H :: 150
LATHE_SCALE :: 60   // pad pixels per unit
LATHE_PAD_IN :: 4   // the axis and the ground line sit this far inside the pad's edge
LATHE_ROWS_Y :: LATHE_PAD_Y + LATHE_PAD_H + 4
LATHE_GRAB :: 6     // how near a press must be to a point, in pixels, to pick it
LATHE_WIRE :: 0x00FF8A00

LATHE_SIDES := [6]int{6, 8, 12, 16, 24, 32}
LATHE_SIDE_NAMES := [6]string{"6 sides", "8 sides", "12 sides", "16 sides", "24 sides", "32 sides"}

Lathe_Starter :: struct { name, hint: string, outline: [][2]f32 }
LATHE_STARTERS := [3]Lathe_Starter{
	{"Vase", "A vase with a narrow neck", {{0, 0}, {0.5, 0}, {0.72, 0.3}, {0.78, 0.8}, {0.55, 1.3}, {0.32, 1.6}, {0.42, 1.9}}},
	{"Goblet", "A goblet: foot, stem and a hollow cup", {
		{0, 0}, {0.6, 0}, {0.6, 0.08}, {0.14, 0.2}, {0.09, 0.9}, {0.22, 1.05}, {0.62, 1.4},
		{0.72, 1.95}, {0.64, 1.95}, {0.52, 1.46}, {0, 1.15}}},
	{"Pawn", "A chess pawn", {
		{0, 0}, {0.62, 0}, {0.62, 0.12}, {0.46, 0.2}, {0.4, 0.3}, {0.22, 0.72}, {0.18, 1.0},
		{0.38, 1.08}, {0.2, 1.16}, {0.3, 1.3}, {0.33, 1.45}, {0.28, 1.62}, {0.15, 1.73}, {0, 1.76}}},
}

Lathe :: struct {
	on:       bool,
	points:   [dynamic][2]f32,   // (distance from the axis, height), in the order drawn
	picked:   int,               // the point last pressed, -1 for none
	dragging: bool,
	sides:    int,               // index into LATHE_SIDES
	at:       maths.Vec3,        // where the model lands: the camera target, on the ground
	version:  int,               // bumped on every change, so the picture redraws the preview
}
lathe := Lathe{picked = -1, sides = 3}

lathe_open :: proc(s: ^scene.Scene) {
	clear(&lathe.points)
	for p in LATHE_STARTERS[0].outline do append(&lathe.points, p)
	lathe.on, lathe.picked, lathe.dragging = true, -1, false
	lathe.at = {s.camera.target.x, 0, s.camera.target.z}
	lathe.version += 1
}

lathe_close :: proc() {
	lathe.on, lathe.picked, lathe.dragging = false, -1, false
	lathe.version += 1
}

// The pad pixel of an outline point, and the point under a pad pixel (on the axis when near it).
lathe_to_pad :: proc(pad: ui.Rect, p: [2]f32) -> (x, y: int) {
	return pad.x + LATHE_PAD_IN + int(math.round(p.x * LATHE_SCALE)), pad.y + pad.h - LATHE_PAD_IN - int(math.round(p.y * LATHE_SCALE))
}
lathe_from_pad :: proc(pad: ui.Rect, x, y: int) -> [2]f32 {
	px := clamp(x, pad.x + LATHE_PAD_IN, pad.x + pad.w - 2)
	py := clamp(y, pad.y + 2, pad.y + pad.h - LATHE_PAD_IN)
	p := [2]f32{f32(px - pad.x - LATHE_PAD_IN) / LATHE_SCALE, f32(pad.y + pad.h - LATHE_PAD_IN - py) / LATHE_SCALE}
	if p.x < 3 * scene.LATHE_ON_AXIS do p.x = 0
	return p
}

// The model the outline makes, standing on the ground (its lowest point at height 0).
lathe_mesh :: proc() -> (m: scene.Mesh, lift: f32, ok: bool) {
	m, ok = scene.mesh_lathe(lathe.points[:], LATHE_SIDES[clamp(lathe.sides, 0, len(LATHE_SIDES) - 1)])
	if !ok do return
	low := f32(math.F32_MAX)
	for p in lathe.points do low = min(low, p.y)
	return m, -low, true
}

// Make the model as one undo step and leave the lathe. 0 when the outline makes nothing.
lathe_done :: proc(s: ^scene.Scene, history: ^scene.History) -> scene.Node_ID {
	m, lift, ok := lathe_mesh()
	if !ok do return 0
	id := scene.add_mesh(s, m)
	material := scene.add_material(s, {color = {0.78, 0.74, 0.68}, roughness = 0.6})
	node := scene.add_node_step(s, history, "Lathe", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id})), lathe.at + {0, lift, 0}, material)
	lathe_close()
	return node
}

// The spun shape as a wire in the picture, where Done will put it.
lathe_overlay :: proc(view: ^raster.Target, s: ^scene.Scene) {
	m, lift, ok := lathe_mesh()
	if !ok do return
	defer scene.mesh_destroy(&m)
	ghost := scene.Node{xform = {position = lathe.at + {0, lift, 0}, rotation = 1, scale = {1, 1, 1}}}
	raster.draw_wire_of(view, s, &m, &ghost, LATHE_WIRE)
}

@(private = "file")
pad_line :: proc(c: ^ui.Context, clip: ui.Rect, x0, y0, x1, y1: int, colour: u32) {
	steps := max(abs(x1 - x0), abs(y1 - y0), 1)
	for i in 0 ..= steps {
		ui.fill_at(c, clip, x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps, 1, 1, colour)
	}
}

// The lathe drawer. Returns the new selection: the model on Done, else `selected`.
lathe_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	third := (W - 4) / 3
	for st, i in LATHE_STARTERS {
		bx := X + i * (third + 2)
		bw := third if i < 2 else W - 2 * (third + 2)
		if ui.button(c, ID_LATHE + i, bx, CY, bw, 18, st.name) {
			clear(&lathe.points)
			for p in st.outline do append(&lathe.points, p)
			lathe.picked = -1
			lathe.version += 1
		}
		ui.tooltip(c, bx, CY, bw, 18, st.hint)
	}

	pad := ui.Rect{X, LATHE_PAD_Y, W, LATHE_PAD_H}
	ui.fill_at(c, pad, pad.x, pad.y, pad.w, pad.h, ui.COLORS.field)
	ui.draw_border(c, pad, pad, ui.COLORS.border)
	for g := 0; g * LATHE_SCALE / 2 < pad.w; g += 1 {   // a grid line every half unit
		x, y := lathe_to_pad(pad, {f32(g) * 0.5, f32(g) * 0.5})
		if g > 0 do ui.fill_at(c, pad, x, pad.y + 1, 1, pad.h - 2, ui.COLORS.background)
		if g > 0 && y > pad.y do ui.fill_at(c, pad, pad.x + 1, y, pad.w - 2, 1, ui.COLORS.background)
	}
	ax, gy := lathe_to_pad(pad, {0, 0})
	for y := pad.y + 2; y < pad.y + pad.h - 2; y += 4 do ui.fill_at(c, pad, ax - 1, y, 2, 2, ui.COLORS.title)   // the axis
	ui.fill_at(c, pad, pad.x + 1, gy, pad.w - 2, 1, ui.COLORS.dim)   // the ground
	ui.tooltip(c, pad.x, pad.y, pad.w, pad.h, "Click to add a point, drag a point to move it; the dotted line is the axis it spins round")

	// A press picks the point under it, or adds one at the end; holding drags the picked point.
	if c.pointer.pressed && !c.modal && ui.inside(pad, c.pointer.x, c.pointer.y) {
		near, best := -1, LATHE_GRAB * LATHE_GRAB + 1
		for p, i in lathe.points {
			x, y := lathe_to_pad(pad, p)
			d := (x - c.pointer.x) * (x - c.pointer.x) + (y - c.pointer.y) * (y - c.pointer.y)
			if d < best do near, best = i, d
		}
		if near < 0 {
			append(&lathe.points, lathe_from_pad(pad, c.pointer.x, c.pointer.y))
			near = len(lathe.points) - 1
		}
		lathe.picked, lathe.dragging = near, true
		lathe.version += 1
	} else if lathe.dragging {
		if !c.pointer.down || lathe.picked < 0 || lathe.picked >= len(lathe.points) {
			lathe.dragging = false
		} else if p := lathe_from_pad(pad, c.pointer.x, c.pointer.y); p != lathe.points[lathe.picked] {
			lathe.points[lathe.picked] = p
			lathe.version += 1
		}
	}
	for i in 1 ..< len(lathe.points) {
		x0, y0 := lathe_to_pad(pad, lathe.points[i - 1])
		x1, y1 := lathe_to_pad(pad, lathe.points[i])
		pad_line(c, pad, x0, y0, x1, y1, ui.COLORS.text)
	}
	for p, i in lathe.points {
		x, y := lathe_to_pad(pad, p)
		if i == lathe.picked do ui.fill_at(c, pad, x - 3, y - 3, 7, 7, ui.COLORS.accent)
		else do ui.fill_at(c, pad, x - 2, y - 2, 5, 5, ui.COLORS.text)
	}

	half := (W - 2) / 2
	remove := ui.button(c, ID_LATHE + 3, X, LATHE_ROWS_Y, half, 18, "Remove", enabled = len(lathe.points) > 0)
	ui.tooltip(c, X, LATHE_ROWS_Y, half, 18, "Take the picked point out (Backspace), or the last one")
	if (remove || (c.text_input.backspace && c.focus_id == 0)) && len(lathe.points) > 0 {
		at := lathe.picked if lathe.picked >= 0 && lathe.picked < len(lathe.points) else len(lathe.points) - 1
		ordered_remove(&lathe.points, at)
		lathe.picked, lathe.dragging = -1, false
		lathe.version += 1
	}
	_, _, can := lathe_mesh_ok()
	done_y := LATHE_ROWS_Y + 22
	if ui.button(c, ID_LATHE + 5, X, done_y, half, 18, "Done", enabled = can) || (can && c.text_input.submit && c.focus_id == 0) {
		if id := lathe_done(s, history); id != 0 {
			selected = id
			sound.play(.Add)
		}
	}
	ui.tooltip(c, X, done_y, half, 18, "Make the model, where the orange wire shows it" if can else "Draw at least two points, not all on the axis")
	if ui.button(c, ID_LATHE + 6, X + half + 2, done_y, W - half - 2, 18, "Cancel") || (c.text_input.cancel && c.focus_id == 0) {
		lathe_close()
	}
	ui.tooltip(c, X + half + 2, done_y, W - half - 2, 18, "Leave without making anything (Esc)")
	// Last, so its list opens over what is below it.
	if lathe.on {
		if now := ui.dropdown(c, ID_LATHE + 4, X + half + 2, LATHE_ROWS_Y, W - half - 2, 18, LATHE_SIDE_NAMES[:], lathe.sides); now != lathe.sides {
			lathe.sides = now
			lathe.version += 1
		}
		ui.tooltip(c, X + half + 2, LATHE_ROWS_Y, W - half - 2, 18, "How many sides it is spun into: more is rounder, fewer is cheaper")
	}
	return selected
}

// Whether the outline makes a model now, without keeping it.
@(private = "file")
lathe_mesh_ok :: proc() -> (m: scene.Mesh, lift: f32, ok: bool) {
	m, lift, ok = lathe_mesh()
	if ok do scene.mesh_destroy(&m)
	return {}, lift, ok
}
