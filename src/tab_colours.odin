// SPDX-License-Identifier: GPL-2.0-or-later
// Paint > Colours: a brush for a model's corner colours (the ones Prelight fills), and how
// Prelight bakes: with or without shadows, in colour or grey, and only the faces picked last in
// edit mode when there are some.
package main

import "core:math"
import "core:math/linalg"
import "src:panellayout"
import "src:scene"
import "src:trace"
import "src:ui"

// One stroke of the colour brush: the model as it was, for its single undo step.
Colour_Stroke :: struct {
	on:      bool,
	mesh:    scene.Mesh_ID,
	before:  scene.Mesh,
	touched: bool,
}
colour_stroke: Colour_Stroke

prelight_shadows := true
prelight_grey := false

// Faces picked in edit mode when it was left, for "Prelight picked". Forgotten once used, or when
// the model's faces change in number (the indices would point elsewhere).
prelight_picks: [dynamic]int
prelight_picks_mesh: scene.Mesh_ID
prelight_picks_faces: int

// Remember edit mode's picked faces as it closes.
prelight_picks_keep :: proc(mesh: scene.Mesh_ID, face_count: int, faces: []int) {
	clear(&prelight_picks)
	append(&prelight_picks, ..faces)
	prelight_picks_mesh, prelight_picks_faces = mesh, face_count
}

// The remembered faces, if they still belong to this model as it is.
prelight_picks_for :: proc(s: ^scene.Scene, mesh: scene.Mesh_ID) -> []int {
	m := scene.find_mesh(s, mesh)
	if m == nil || mesh != prelight_picks_mesh || len(m.faces) != prelight_picks_faces do return nil
	return prelight_picks[:]
}

// Bake Prelight into a model, as the options say: one undo step. Picked faces are used up.
prelight_run :: proc(s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, mesh: scene.Mesh_ID) -> bool {
	picks := prelight_picks_for(s, mesh)
	options := trace.Prelight_Options{no_shadows = !prelight_shadows, grey = prelight_grey, faces = picks}
	before := scene.mesh_edit_begin(s, mesh)
	// shortcut: bakes on the UI thread (the window waits); move to a job if big models stall it.
	if !trace.prelight_node(s, n.id, options = options) {
		scene.mesh_destroy(&before)
		return false
	}
	scene.mesh_edit_commit(s, history, mesh, before)
	if len(picks) > 0 do clear(&prelight_picks)
	return true
}

// A dab of the colour brush at a world point on the model, a ball of `radius` world units.
// The first dab of a stroke keeps the model as it was, for the stroke's undo step.
colour_dab :: proc(s: ^scene.Scene, n: ^scene.Node, mesh: scene.Mesh_ID, point: scene.Vec3, radius: f32) -> bool {
	m := scene.find_mesh(s, mesh)
	if m == nil do return false
	if !colour_stroke.on || colour_stroke.mesh != mesh {
		colour_stroke_end(s, nil)
		colour_stroke = {on = true, mesh = mesh, before = scene.mesh_edit_begin(s, mesh)}
	}
	eye := scene.camera_eye(s.camera)
	if !scene.mesh_paint_corners(m, scene.node_world_xform(s, n), point, radius, eye, paint_color, paint_opacity, paint_softness) do return false
	colour_stroke.touched = true
	scene.touch(s)
	return true
}

// The stroke ends: one undo step if it changed anything (history nil: just drop it).
colour_stroke_end :: proc(s: ^scene.Scene, history: ^scene.History) {
	if !colour_stroke.on do return
	if colour_stroke.touched && history != nil && scene.find_mesh(s, colour_stroke.mesh) != nil {
		scene.mesh_edit_commit(s, history, colour_stroke.mesh, colour_stroke.before)
	} else {
		scene.mesh_destroy(&colour_stroke.before)
	}
	colour_stroke = {}
}

// The world size of the brush at a point: its width on screen, at that distance.
colour_radius :: proc(s: ^scene.Scene, point: scene.Vec3, view_w, view_h: int) -> f32 {
	_, _, _, _, tan_half := scene.camera_basis(s.camera, f32(view_w) / f32(max(view_h, 1)))
	d := linalg.length(point - scene.camera_eye(s.camera))
	return paint_size / 2 * 2 * tan_half * d / f32(max(view_h, 1))
}

// The Colours view of Surface > Paint, below the card: the brush, then how Prelight bakes.
colours_panel :: proc(c: ^ui.Context) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	paint_color = ui.color_field(c, 100, X, panellayout.PAINT_COLOR_Y, W, "Colour", paint_color)
	ui.label(c, X, panellayout.PAINT_BRUSH_LABEL_Y, "Brush size", true)
	sizes := panellayout.PAINT_BRUSH_SIZES
	gap := panellayout.PAINT_BRUSH_GAP
	bw := (W - (len(sizes) - 1) * gap - ui.SHADOW) / len(sizes)
	for size, i in sizes {
		r := ui.Rect{X + i * (bw + gap), panellayout.PAINT_BRUSH_Y, bw, panellayout.PAINT_BRUSH_H}
		if ui.dot_button(c, 279 + i, r, 1 + i * 2, math.abs(paint_size - size) < 0.5) do paint_size = size
	}
	paint_opacity = ui.slider(c, 283, X, panellayout.PAINT_SOFT_Y, W, panellayout.PAINT_ROW_H, "Strength", paint_opacity, 0.05, 1)
	ui.tooltip(c, X, panellayout.PAINT_SOFT_Y, W, panellayout.PAINT_ROW_H, "How much each stroke covers the colour under it")
	// How Prelight (on the card) bakes.
	half := (W - ui.SHADOW - 2) / 2
	y := panellayout.PAINT_OPACITY_Y
	prelight_shadows = ui.toggle(c, 284, X, y, half, panellayout.PAINT_ROW_H, "Shadows", prelight_shadows)
	ui.tooltip(c, X, y, half, panellayout.PAINT_ROW_H, "Prelight: things block the sun and lamps. Off: every side facing a light gets it")
	prelight_grey = ui.toggle(c, 285, X + half + 2, y, half, panellayout.PAINT_ROW_H, "Grey", prelight_grey)
	ui.tooltip(c, X + half + 2, y, half, panellayout.PAINT_ROW_H, "Prelight: only how bright the light is, without its colour")
}
