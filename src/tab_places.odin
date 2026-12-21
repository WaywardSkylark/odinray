// SPDX-License-Identifier: GPL-2.0-or-later
// Textures > Picture > Places: where faces sit on the model's picture. A view of the picture with
// the faces' outlines on it (the faces picked in edit mode, or every face but tiled ones), and
// Turn, Flip, Bigger and Smaller for them; a drag on the view moves them, in whole grid steps.
// Each action is one undo step.
package main

import "core:fmt"
import "src:paint"
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

places_open := false
places_grid := 8   // texels a move snaps to; 0 is free
PLACES_GRIDS :: [4]int{0, 1, 4, 8}

// A drag on the view: the texture position it began at, and how far the places have moved.
@(private = "file")
Places_Drag :: struct {
	on:    bool,
	mesh:  scene.Mesh_ID,
	from:  [2]f32,
	moved: [2]f32,
	step:  bool,   // the drag has made its undo step; later moves fold into it
}
@(private = "file")
places_drag: Places_Drag

// The faces the editor works on: those picked in edit mode, or every face but the tiled ones.
places_faces :: proc(s: ^scene.Scene, mesh: scene.Mesh_ID) -> []int {
	if picks := prelight_picks_for(s, mesh); len(picks) > 0 do return picks
	m := scene.find_mesh(s, mesh)
	if m == nil do return nil
	tiles := scene.mesh_tiles_group(m^)
	out := make([dynamic]int, 0, len(m.faces), context.temp_allocator)
	for f, i in m.faces do if int(f.group) != tiles do append(&out, i)
	return out[:]
}

// One editor action as one undo step.
places_act :: proc(s: ^scene.Scene, history: ^scene.History, mesh: scene.Mesh_ID, act: proc(m: ^scene.Mesh, faces: []int) -> bool) -> bool {
	m := scene.find_mesh(s, mesh)
	faces := places_faces(s, mesh)
	if m == nil || len(faces) == 0 do return false
	before := scene.mesh_edit_begin(s, mesh)
	if !act(m, faces) {
		scene.mesh_destroy(&before)
		return false
	}
	scene.mesh_edit_commit(s, history, mesh, before)
	return true
}

// Get the faces' pictures ready to paint as they are, so a later stroke lands where the outlines
// say (a picture is made, once, if a group has none).
places_prepare :: proc(s: ^scene.Scene, history: ^scene.History, mesh: scene.Mesh_ID) {
	m := scene.find_mesh(s, mesh)
	if m == nil do return
	seen: [dynamic]int
	seen.allocator = context.temp_allocator
	for fi in places_faces(s, mesh) {
		g := int(m.faces[fi].group)
		already := false
		for x in seen do if x == g do already = true
		if already do continue
		append(&seen, g)
		_, _, _ = paint.paint_prepare(s, history, mesh, g)
		m = scene.find_mesh(s, mesh)
		if m == nil do return
	}
}

// The editor, in place of the Picture drawer below the card.
places_panel :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node) {
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	Y :: panellayout.PAINT_COLOR_Y
	VIEW :: 86
	mesh: scene.Mesh_ID
	if n != nil {
		if ref, is_mesh := mesh_ref_of(n); is_mesh do mesh = ref.mesh
	}
	m := scene.find_mesh(s, mesh)
	if m == nil {
		ui.label(c, X, Y + 4, "Pick a model first", true)
		return
	}
	faces := places_faces(s, mesh)
	view := ui.Rect{X, Y, VIEW, VIEW}

	// The picture of the first face, and every face's outline on it.
	tex: ^texture.Texture
	if len(faces) > 0 {
		if t, ok, _ := texture.load_mesh_group(m, int(m.faces[faces[0]].group)); ok do tex = t
	}
	if tex != nil {
		draw_sheet_pixels(c, view, tex.pixels, tex.width, tex.height, 0, 0, tex.width, tex.height)
	} else {
		ui.fill_rect(c.framebuffer, c.w, c.h, view.x, view.y, view.w, view.h, 0x00808080)
	}
	outline(c, {view.x - 1, view.y - 1, view.w + 2, view.h + 2}, ui.COLORS.border)
	for fi in faces {
		f := m.faces[fi]
		for k in 0 ..< int(f.count) {
			a := m.corners[int(f.first) + k].uv
			b := m.corners[int(f.first) + (k + 1) % int(f.count)].uv
			view_line(c, view, a, b)
		}
	}
	ui.tooltip(c, view.x, view.y, view.w, view.h, fmt.tprintf("Where %d faces sit on the picture: drag to move them", len(faces)))

	// Drag on the view: the places follow, in whole grid steps; the drag is one undo step.
	at := [2]f32{f32(c.pointer.x - view.x) / f32(view.w), f32(c.pointer.y - view.y) / f32(view.h)}
	if !c.modal && ui.inside(view, c.pointer.x, c.pointer.y) {
		c.over = true
		if c.pointer.pressed && len(faces) > 0 do places_drag = {on = true, mesh = mesh, from = at}
	}
	if places_drag.on && c.pointer.down && places_drag.mesh == mesh {
		w, h := 1, 1
		if tex != nil do w, h = tex.width, tex.height
		want := scene.places_snap(at - places_drag.from, places_grid, w, h)
		if by := want - places_drag.moved; by != {} {
			before := scene.mesh_edit_begin(s, mesh)
			scene.places_move(m, faces, by)
			scene.mesh_edit_commit(s, history, mesh, before, dragging = places_drag.step)
			places_drag.step = true
			places_drag.moved = want
			c.changed = true
		}
	}
	if places_drag.on && !c.pointer.down do places_drag = {}

	// The actions, beside the view.
	bx := X + VIEW + 4
	bw := W - VIEW - 4 - ui.SHADOW
	Action :: struct { label, tip: string, act: proc(m: ^scene.Mesh, faces: []int) -> bool }
	actions := [5]Action{
		{"Turn", "Turn the places a quarter, clockwise", proc(m: ^scene.Mesh, f: []int) -> bool { return scene.places_turn(m, f) }},
		{"Flip H", "Flip the places left for right", proc(m: ^scene.Mesh, f: []int) -> bool { return scene.places_flip(m, f, true) }},
		{"Flip V", "Flip the places top for bottom", proc(m: ^scene.Mesh, f: []int) -> bool { return scene.places_flip(m, f, false) }},
		{"Bigger", "Make the places twice as big: the picture shows smaller on the faces", proc(m: ^scene.Mesh, f: []int) -> bool { return scene.places_scale(m, f, 2) }},
		{"Smaller", "Make the places half as big: the picture shows bigger on the faces", proc(m: ^scene.Mesh, f: []int) -> bool { return scene.places_scale(m, f, 0.5) }},
	}
	for a, i in actions {
		y := Y + i * 15
		if ui.button(c, 290 + i, bx, y, bw, 13, a.label, nil, len(faces) > 0) do places_act(s, history, mesh, a.act)
		ui.tooltip(c, bx, y, bw, 13, a.tip)
	}
	grids := PLACES_GRIDS
	gy := Y + 5 * 15
	grid_label := "Grid off" if places_grid == 0 else fmt.tprintf("Grid %d", places_grid)
	if ui.button(c, 295, bx, gy, bw, 13, grid_label) {
		for g, i in grids do if g == places_grid {
			places_grid = grids[(i + 1) % len(grids)]
			break
		}
	}
	ui.tooltip(c, bx, gy, bw, 13, "A drag moves the places in steps of this many pixels of the picture; press for the next")

	y := Y + VIEW + 4
	ui.label(c, X, y + 2, "the faces picked in edit mode" if len(prelight_picks_for(s, mesh)) > 0 else "all faces (pick some with Tab)", true)
	y += 14
	if ui.button(c, 296, X, y, W - ui.SHADOW, 18, "Done: back to the brush") do places_open = false
}

// A line between two texture positions, drawn on the view (white over a dark edge).
@(private = "file")
view_line :: proc(c: ^ui.Context, view: ui.Rect, a, b: [2]f32) {
	pa := [2]f32{f32(view.x) + a.x * f32(view.w), f32(view.y) + a.y * f32(view.h)}
	pb := [2]f32{f32(view.x) + b.x * f32(view.w), f32(view.y) + b.y * f32(view.h)}
	steps := int(max(abs(pb.x - pa.x), abs(pb.y - pa.y))) + 1
	for i in 0 ..= steps {
		p := pa + (pb - pa) * f32(i) / f32(steps)
		x, y := int(p.x), int(p.y)
		if x < view.x || y < view.y || x >= view.x + view.w || y >= view.y + view.h do continue
		ui.fill_rect(c.framebuffer, c.w, c.h, x, y, 1, 1, 0x00FFFFFF)
		if y + 1 < view.y + view.h do ui.fill_rect(c.framebuffer, c.w, c.h, x, y + 1, 1, 1, 0x00202020)
	}
}
