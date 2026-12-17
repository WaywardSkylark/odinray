// SPDX-License-Identifier: GPL-2.0-or-later
// The Paint tab: what the brush will paint on, its colour, size and strength. The colour
// swatches are in the tray (frame.odin).
package main

import "core:fmt"
import "core:math"
import "src:scene"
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
	ui.text_at(c, card, card.x + 5, card.y + 5, "Painting on:", ui.COLORS.dim)
	target := paint_target_of(s, n)
	row_y := card.y + 15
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
			ui.text_at(c, card, fix.x + 1, fix.y + 5, "Drag on it to paint", ui.COLORS.dim)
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
