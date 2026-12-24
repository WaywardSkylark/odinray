// SPDX-License-Identifier: GPL-2.0-or-later
// The Build drawer, opened from Add or from Shape: copies in a row, a circle or a grid, a smoothed
// shape, a pipe along drawn points, springs and stairs. Its numbers stay with the model and can be
// changed until the model is edited by hand (scene/recipe.odin). Every change is one undo step.
package main

import "core:fmt"
import "core:math"
import "core:strings"
import "src:maths"
import "src:panellayout"
import "src:scene"
import "src:sound"
import "src:ui"

ID_BUILD :: 800   // 800..819: the Build drawer
BUILD_ON_Y :: panellayout.CONTENT_Y + 21
BUILD_KIND_Y :: BUILD_ON_Y + 10
BUILD_ROWS_Y :: BUILD_KIND_Y + 21   // the kind's own numbers, or a pipe's pad
BUILD_ROW :: 19
BUILD_PAD_H :: 90
BUILD_PIPE_ROWS_Y :: BUILD_ROWS_Y + BUILD_PAD_H + 2
BUILD_END_Y :: BUILD_ROWS_Y + 184   // Keep as is, and Done
BUILD_PAD_SCALE :: 14   // pad pixels per unit
BUILD_KINDS := [4]scene.Recipe_Kind{.Row, .Circle, .Grid, .Smooth}
BUILD_KIND_W := [4]int{27, 39, 29, 47}   // each name, its button's edges and a clear pixel at each side
BUILD_KIND_TIPS := [4]string{"Copies in a line", "Copies round a circle", "Copies in rows, front to back and side to side", "Round its corners off"}
BUILD_NEW := [3]string{"Pipe", "Spring", "Stairs"}
BUILD_NEW_TIPS := [3]string{"A pipe or ribbon along points you draw", "A coiled wire", "A spiral stair: one step, copied round and up"}

Build :: struct {
	on:      bool,
	tab:     int,    // the tool it was opened from: another one leaves it
	folding: bool,   // the button is held since the last change: the next one joins its undo step
	picked:  int,    // the pipe point last pressed, -1 for none
	moving:  bool,   // and it follows the pointer
}
build := Build{picked = -1}

build_open :: proc() { build = {on = true, tab = panel_tab, picked = -1} }
build_close :: proc() { build = {picked = -1} }

build_say :: proc(message: string) {
	if message == "" || message == edit_message do return   // said once, not on every frame of a drag
	edit_message = fmt.bprintf(edit_message_buf[:], "%s", message)
	sound.play(.Error)
}

// The pad looks straight down on the model: left to right is X, front (down) to back is Z.
build_to_pad :: proc(pad: ui.Rect, p: maths.Vec3) -> (x, y: int) {
	return pad.x + pad.w / 2 + int(math.round(p.x * BUILD_PAD_SCALE)), pad.y + pad.h / 2 + int(math.round(p.z * BUILD_PAD_SCALE))
}
build_from_pad :: proc(pad: ui.Rect, x, y: int, height: f32) -> maths.Vec3 {
	px, py := clamp(x, pad.x + 2, pad.x + pad.w - 3), clamp(y, pad.y + 2, pad.y + pad.h - 3)
	return {f32(px - pad.x - pad.w / 2) / BUILD_PAD_SCALE, height, f32(py - pad.y - pad.h / 2) / BUILD_PAD_SCALE}
}

// A new pipe, spring or stair where the camera looks, standing on the ground, as one undo step.
build_new :: proc(s: ^scene.Scene, history: ^scene.History, which: int) -> scene.Node_ID {
	r: scene.Recipe
	lift: f32
	switch which {
	case 0:
		r.kind = .Pipe
		r.values = scene.recipe_start_values(.Pipe, {})
		append(&r.points, maths.Vec3{-3, 0.2, 1}, maths.Vec3{-1, 0.2, -1}, maths.Vec3{1, 0.2, 1}, maths.Vec3{3, 0.2, -1})
	case 1:
		r.kind = .Spring
		r.values = scene.recipe_start_values(.Spring, {})
		lift = r.values[scene.SPCIRCLE_WIDTH] / 2
	case:
		r.kind = .Circle
		r.values = {12, 1, 0.2, 270, 0}
		step := scene.mesh_box({1.2, 0.2, 0.7})
		defer scene.mesh_destroy(&step)
		append(&r.points, ..step.positions[:])
		append(&r.corners, ..step.corners[:])
		append(&r.faces, ..step.faces[:])
		lift = 0.1
	}
	m: scene.Mesh
	append(&m.groups, strings.to_lower(BUILD_NEW[which]))
	if message := scene.recipe_apply(&m, r); message != "" {
		scene.mesh_destroy(&m)
		build_say(message)
		return 0
	}
	id := scene.add_mesh(s, m)
	at := maths.Vec3{s.camera.target.x, lift, s.camera.target.z}
	build.picked, build.moving, build.folding = -1, false, false
	return scene.add_node_with_look(s, history, BUILD_NEW[which], scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id})), at, {color = {0.78, 0.74, 0.68}, roughness = 0.6})
}

// Row, Circle, Grid or Smooth on the selected thing, as one undo step (a plain shape becomes a
// model first).
build_start :: proc(s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, kind: scene.Recipe_Kind) -> bool {
	from := history.at
	if !make_editable(s, history, selected) do return false
	made := history.at
	ref, _ := mesh_ref_of(scene.find_node(s, selected))
	if message := scene.recipe_start(s, history, ref.mesh, kind); message != "" {
		if made > from do scene.undo(s, history)
		build_say(message)
		return false
	}
	if made > from do scene.one_action(history, from)
	build.picked, build.moving, build.folding = -1, false, false
	return true
}

@(private = "file")
build_change :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, id: scene.Mesh_ID, values: [scene.RECIPE_VALUES]f32, points: []maths.Vec3 = nil) {
	version := scene.find_mesh(s, id).version
	message := scene.recipe_change(s, history, id, values, points, dragging = build.folding && c.pointer.down)
	if scene.find_mesh(s, id).version != version do build.folding = c.pointer.down
	build_say(message)
}

// One number of the recipe, as a field to drag or type in.
@(private = "file")
build_number :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, id: scene.Mesh_ID, field, x, y, w: int) {
	r := scene.find_mesh(s, id).recipe
	f := scene.RECIPE_FIELDS[r.kind][field]
	now := ui.drag_number(c, ID_BUILD + 8 + field, x, y, w, 18, f.name, r.values[field], f.low, f.high, f.step)
	ui.tooltip(c, x, y, w, 18, f.tip)
	if now == r.values[field] do return
	values := r.values
	values[field] = now
	build_change(c, s, history, id, values)
}

// A pipe's pad and rows: draw its points, seen from above.
@(private = "file")
build_pipe :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, id: scene.Mesh_ID) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	pad := ui.Rect{X, BUILD_ROWS_Y, W, BUILD_PAD_H}
	ui.fill_at(c, pad, pad.x, pad.y, pad.w, pad.h, ui.COLORS.field)
	ui.draw_border(c, pad, pad, ui.COLORS.border)
	for g in -5 ..= 5 {
		x, y := build_to_pad(pad, {f32(g), 0, f32(g)})
		colour := ui.COLORS.dim if g == 0 else ui.COLORS.background
		ui.fill_at(c, pad, x, pad.y + 1, 1, pad.h - 2, colour)
		if y > pad.y && y < pad.y + pad.h - 1 do ui.fill_at(c, pad, pad.x + 1, y, pad.w - 2, 1, colour)
	}
	ui.tooltip(c, pad.x, pad.y, pad.w, pad.h, "Seen from above: click to add a point at the end, drag a point to move it")

	r := &scene.find_mesh(s, id).recipe
	points := make([dynamic]maths.Vec3, context.temp_allocator)
	append(&points, ..r.points[:])
	changed := false
	if build.picked >= len(points) do build.picked, build.moving = -1, false   // an undo took it away
	if c.pointer.pressed && !ui.pointer_held(c) && ui.inside(pad, c.pointer.x, c.pointer.y) {
		near, best := -1, LATHE_GRAB * LATHE_GRAB + 1
		for p, i in points {
			x, y := build_to_pad(pad, p)
			d := (x - c.pointer.x) * (x - c.pointer.x) + (y - c.pointer.y) * (y - c.pointer.y)
			if d < best do near, best = i, d
		}
		if near < 0 {
			append(&points, build_from_pad(pad, c.pointer.x, c.pointer.y, points[len(points) - 1].y if len(points) > 0 else 0))
			near = len(points) - 1
			changed = true
		}
		build.picked, build.moving = near, true
	} else if build.moving {
		if !c.pointer.down || c.modal {
			build.moving = false
		} else if x, y := build_to_pad(pad, points[build.picked]); x != c.pointer.x || y != c.pointer.y {
			p := build_from_pad(pad, c.pointer.x, c.pointer.y, points[build.picked].y)
			changed = p != points[build.picked]
			points[build.picked] = p
		}
	}
	for p, i in points {
		x, y := build_to_pad(pad, p)
		if i > 0 {
			x0, y0 := build_to_pad(pad, points[i - 1])
			pad_line(c, pad, x0, y0, x, y, ui.COLORS.text)
		}
		if i == build.picked do ui.fill_at(c, pad, x - 3, y - 3, 7, 7, ui.COLORS.accent)
		else do ui.fill_at(c, pad, x - 2, y - 2, 5, 5, ui.COLORS.text)
	}

	half := W / 2
	y := BUILD_PIPE_ROWS_Y
	at := build.picked if build.picked >= 0 else len(points) - 1   // the picked point, or the last
	if now := ui.drag_number(c, ID_BUILD + 13, X, y, W - 50, 18, "Height", points[at].y, -1000, 1000, 0.02); now != points[at].y {
		points[at].y = now
		changed = true
	}
	ui.tooltip(c, X, y, W - 50, 18, "How high the picked point is, or the last one")
	if ui.button(c, ID_BUILD + 14, X + W - 48, y, 48, 18, "Remove", enabled = len(points) > 2) {
		ordered_remove(&points, at)
		build.picked, build.folding, changed = -1, false, true
	}
	ui.tooltip(c, X + W - 48, y, 48, 18, "Take the picked point out, or the last one")
	if changed do build_change(c, s, history, id, r.values, points[:])

	flat := scene.find_mesh(s, id).recipe.values[scene.PIPE_FLAT] != 0
	build_number(c, s, history, id, scene.PIPE_WIDTH, X, y + BUILD_ROW, W)
	build_number(c, s, history, id, scene.PIPE_THICK if flat else scene.PIPE_SIDES, X, y + 2 * BUILD_ROW, W)
	for field, i in ([2]int{scene.PIPE_FLAT, scene.PIPE_ROUND}) {
		f := scene.RECIPE_FIELDS[.Pipe][field]
		values := scene.find_mesh(s, id).recipe.values
		on := values[field] != 0
		if now := ui.toggle(c, ID_BUILD + 8 + field, X + i * half, y + 3 * BUILD_ROW, half - 1, 18, f.name, on); now != on {
			values[field] = 1 if now else 0
			build.folding = false
			build_change(c, s, history, id, values)
		}
		ui.tooltip(c, X + i * half, y + 3 * BUILD_ROW, half - 1, 18, f.tip)
	}
}

// The Build drawer. Returns the selection: the new thing when one was made.
build_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	if c.pointer.pressed || !c.pointer.down do build.folding = false
	third := (W - 4) / 3
	for name, i in BUILD_NEW {
		bx := X + i * (third + 2)
		if ui.button(c, ID_BUILD + i, bx, panellayout.CONTENT_Y, third, 18, name) {
			if made := build_new(s, history, i); made != 0 {
				selected = made
				sound.play(.Add)
			}
		}
		ui.tooltip(c, bx, panellayout.CONTENT_Y, third, 18, BUILD_NEW_TIPS[i])
	}

	n := scene.find_node(s, selected)
	can := can_edit_shape(n) && !n.hidden
	line := ui.Rect{X, BUILD_ON_Y, W, ui.GLYPH_H}
	ui.label(c, X, BUILD_ON_Y, fmt.tprintf("Build on %s", n.name) if can else "Click a shape or model" if n == nil || n.hidden else "This can't be built on", true, &line)
	live: scene.Recipe_Kind
	mesh: scene.Mesh_ID
	if can do if ref, is_mesh := mesh_ref_of(n); is_mesh {
		mesh = ref.mesh
		if m := scene.find_mesh(s, mesh); m != nil && scene.recipe_live(m) do live = m.recipe.kind
	}
	bx := X
	for kind, i in BUILD_KINDS {
		name, _ := fmt.enum_value_to_string(kind)
		r := ui.Rect{bx, BUILD_KIND_Y, BUILD_KIND_W[i], 18}
		if ui.block_button(c, ID_BUILD + 3 + i, r, name, ui.COLORS.accent if live == kind else ui.COLORS.button, can) && live != kind {
			if build_start(s, history, selected, kind) {
				ref, _ := mesh_ref_of(scene.find_node(s, selected))
				mesh, live = ref.mesh, kind
			}
		}
		ui.tooltip(c, bx, BUILD_KIND_Y, BUILD_KIND_W[i], 18, BUILD_KIND_TIPS[i])
		bx += BUILD_KIND_W[i]
	}

	m := scene.find_mesh(s, mesh)
	if live == .Pipe {
		build_pipe(c, s, history, mesh)
	} else if live == .Nodes {
		if ui.button(c, ID_BUILD + 7, X, BUILD_ROWS_Y, W, 18, "Edit nodes...") do nodes_edit_shown(s, selected)
		ui.tooltip(c, X, BUILD_ROWS_Y, W, 18, "Open the graph it was made with")
	} else if live != .None {
		for f, i in scene.RECIPE_FIELDS[live] do if f.name != "" do build_number(c, s, history, mesh, i, X, BUILD_ROWS_Y + i * BUILD_ROW, W)
	} else if m != nil && m.recipe.kind != .None {
		for text, i in ([4]string{"Edited by hand, so its", "numbers are fixed now.", "Undo brings them back,", "or build on it as it is."}) {
			ui.label(c, X, BUILD_ROWS_Y + 4 + i * 11, text, true)
		}
	}

	half := W / 2
	if ui.button(c, ID_BUILD + 15, X, BUILD_END_Y, half - 1, 18, "Keep as is", enabled = live != .None) {
		scene.recipe_keep(s, history, mesh)
	}
	ui.tooltip(c, X, BUILD_END_Y, half - 1, 18, "Fix its numbers, to build on the whole of it: a circle of rows, a row of springs")
	if ui.button(c, ID_BUILD + 16, X + half, BUILD_END_Y, W - half, 18, "Done") || (c.text_input.cancel && c.focus_id == 0) do build_close()
	ui.tooltip(c, X + half, BUILD_END_Y, W - half, 18, "Leave Build (Esc); open it again to change the numbers")
	return selected
}
