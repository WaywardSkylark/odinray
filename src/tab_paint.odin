// SPDX-License-Identifier: GPL-2.0-or-later
// The Paint tab: what the brush will paint on, its colour, size and strength. The colour
// swatches are in the tray (frame.odin).
package main

import "core:fmt"
import "core:math"
import "src:scene"
import "src:trace"
import "src:ui"
import "src:panellayout"

// What a paint brush can do with a node.
Paint_Target :: enum {
	None,        // nothing selected
	Paintable,   // a model: drag on it to paint
	Convertible, // a plain shape: Make it paintable turns it into a model of the same form
	Unpaintable, // terrain, a boolean, a game item...: it cannot take paint
}

paint_target_of :: proc(s: ^scene.Scene, n: ^scene.Node) -> Paint_Target {
	if n == nil || n.hidden do return .None
	if ref, is_mesh := mesh_ref_of(n); is_mesh {
		return .Paintable if scene.find_mesh(s, ref.mesh) != nil else .Unpaintable
	}
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return .Unpaintable
	#partial switch _ in shape {
	case scene.Sphere, scene.Box, scene.Cylinder, scene.Torus, scene.Cone:
		return .Convertible
	}
	return .Unpaintable
}

// The tray's paint colours, as the eye sees them (they are stored linear, as paint is).
PAINT_SWATCH_SRGB := [panellayout.PAINT_SWATCH_COUNT]u32{
	0x00E83A3A, 0x00FF8A00, 0x00FFD84F, 0x004FC860, 0x004FC8C0,
	0x004F7AF0, 0x009A4FF0, 0x00FF4F9A, 0x00FFFFFF, 0x00182028,
}

paint_swatch :: proc(i: int) -> [3]f32 { return ui.linear_from_hex(PAINT_SWATCH_SRGB[i]) }

paint_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	clip := ui.viewport(c)

	// The "Painting on" card says what a drag will paint, and fixes a plain shape in one click.
	card := ui.Rect{X, panellayout.PAINT_CARD_Y, W, panellayout.PAINT_CARD_H}
	ui.draw_bevel(c, clip, card, ui.COLORS.field, false)
	target := paint_target_of(s, n)
	// Brush paints freely; Tiles puts whole tiles of a small sheet on faces.
	mode_w := (card.w - 6 - ui.SHADOW) / 2
	if ui.toggle(c, 276, card.x + 3, card.y + 2, mode_w, 13, "Brush", !paint_tiles) do paint_tiles = false
	ui.tooltip(c, card.x + 3, card.y + 2, mode_w, 13, "Paint with a soft brush, by dragging on the model")
	if ui.toggle(c, 277, card.x + 3 + mode_w, card.y + 2, mode_w, 13, "Tiles", paint_tiles) do paint_tiles = true
	ui.tooltip(c, card.x + 3 + mode_w, card.y + 2, mode_w, 13, "Put tiles from one small picture on faces, by clicking them")
	row_y := card.y + 16
	if target == .None {
		ui.text_at(c, card, card.x + 5, row_y + 4, "nothing yet: click a", ui.COLORS.text)
		ui.text_at(c, card, card.x + 5, row_y + 14, "thing in the picture", ui.COLORS.text)
	} else {
		ui.draw_icon(c, card, node_icon(n), card.x + 13, row_y + 6, node_tint(s, n), small = true)
		name_clip := ui.Rect{card.x + 25, row_y, card.w - 30, ui.GLYPH_H + 4}
		ui.text_at(c, name_clip, name_clip.x, row_y + 3, n.name, ui.COLORS.text)
		fix := ui.Rect{card.x + 4, card.y + card.h - panellayout.PAINT_FIX_H - 4, card.w - 8 - ui.SHADOW, panellayout.PAINT_FIX_H}
		switch target {
		case .Paintable:
			prelight_row(c, s, history, n, fix)
		case .Convertible:
			if ui.block_button(c, 124, fix, "Make it paintable", ui.COLORS.hover) {
				if make_editable(s, history, n.id) {
					edit_message = fmt.bprintf(edit_message_buf[:], "%s is a model now: drag on it to paint", n.name)
				}
			}
			ui.tooltip(c, fix.x, fix.y, fix.w, fix.h, "Turn this shape into a model of the same form, which takes paint (one undo step)")
		case .Unpaintable:
			ui.text_at(c, card, fix.x + 1, fix.y + 5, "This can't take paint", ui.COLORS.dim)
		case .None:
		}
	}

	if paint_tiles {
		tiles_panel(c, s, history, n if target == .Paintable else nil)
		return selected
	}
	paint_color = ui.color_field(c, 100, X, panellayout.PAINT_COLOR_Y, W, "Colour", paint_color)

	// Brush size: four dots, the chosen one pushed in.
	ui.label(c, X, panellayout.PAINT_BRUSH_LABEL_Y, "Brush size", true)
	sizes := panellayout.PAINT_BRUSH_SIZES
	gap := panellayout.PAINT_BRUSH_GAP
	bw := (W - (len(sizes) - 1) * gap - ui.SHADOW) / len(sizes)
	for size, i in sizes {
		r := ui.Rect{X + i * (bw + gap), panellayout.PAINT_BRUSH_Y, bw, panellayout.PAINT_BRUSH_H}
		if ui.dot_button(c, 125 + i, r, 1 + i * 2, math.abs(paint_size - size) < 0.5) do paint_size = size
		ui.tooltip(c, r.x, r.y, r.w, r.h, fmt.tprintf("A brush %d pixels across", int(size)))
	}
	paint_softness = ui.slider(c, 121, X, panellayout.PAINT_SOFT_Y, W, panellayout.PAINT_ROW_H,
		"Soft", paint_softness, 0, 1)
	ui.tooltip(c, X, panellayout.PAINT_SOFT_Y, W, panellayout.PAINT_ROW_H, "0 has a hard edge, 1 fades out")
	paint_opacity = ui.slider(c, 122, X, panellayout.PAINT_OPACITY_Y, W, panellayout.PAINT_ROW_H,
		"Opacity", paint_opacity, 0.05, 1)
	ui.tooltip(c, X, panellayout.PAINT_OPACITY_Y, W, panellayout.PAINT_ROW_H, "How much each stroke covers what is under it")

	return selected
}

// Prelight and Clear, on the card's bottom row: the scene's light baked into the model's corner
// colours, which the view then draws instead of live light.
@(private = "file")
prelight_row :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, row: ui.Rect) {
	ref, _ := mesh_ref_of(n)
	m := scene.find_mesh(s, ref.mesh)
	if m == nil do return
	half := (row.w - 2) / 2
	if ui.button(c, 245, row.x, row.y, half, row.h, "Prelight") {
		before := scene.mesh_edit_begin(s, ref.mesh)
		// shortcut: bakes on the UI thread (the window waits); move to a job if big models stall it.
		if trace.prelight_node(s, n.id) {
			scene.mesh_edit_commit(s, history, ref.mesh, before)
			edit_message = fmt.bprintf(edit_message_buf[:], "%s has the light baked in", n.name)
		} else {
			scene.mesh_destroy(&before)
		}
	}
	ui.tooltip(c, row.x, row.y, half, row.h, "Bake the sun and lamps into this model, as old consoles did; it then keeps that light (one undo step)")
	clear_x := row.x + half + 2
	if ui.button(c, 246, clear_x, row.y, half, row.h, "Clear", nil, scene.mesh_has_colors(m^)) {
		before := scene.mesh_edit_begin(s, ref.mesh)
		scene.mesh_clear_colors(m)
		scene.mesh_edit_commit(s, history, ref.mesh, before)
	}
	ui.tooltip(c, clear_x, row.y, half, row.h, "Take the baked light away: the model is lit live again")
}
