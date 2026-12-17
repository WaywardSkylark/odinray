// SPDX-License-Identifier: GPL-2.0-or-later
// The Paint tab: brush colour, size and strength for painting on a model.
package main

import "core:math"
import "src:scene"
import "src:ui"
import "src:panellayout"

paint_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	// Brush settings; the colour field starts at the same row as the Look tab's.
	paint_color = ui.color_field(c, 100, X, panellayout.PAINT_COLOR_Y, W, "Colour", paint_color)
	palette := PALETTE
	for i in 0 ..< panellayout.PAINT_SWATCH_COUNT {
		sx := X + i * (panellayout.PAINT_SWATCH_W + panellayout.PAINT_SWATCH_GAP)
		swatch := palette[i]
		selected := math.abs(paint_color.x - swatch.x) < 0.001 &&
			math.abs(paint_color.y - swatch.y) < 0.001 &&
			math.abs(paint_color.z - swatch.z) < 0.001
		if ui.swatch_button(c, 108 + i, sx, panellayout.PAINT_PALETTE_Y,
			panellayout.PAINT_SWATCH_W, panellayout.PAINT_SWATCH_H, swatch, selected) {
			paint_color = swatch
		}
	}
	paint_size = ui.slider(c, 120, X, panellayout.PAINT_SIZE_Y, W, panellayout.PAINT_ROW_H,
		"Size", paint_size, 4, 128)
	paint_softness = ui.slider(c, 121, X, panellayout.PAINT_SOFT_Y, W, panellayout.PAINT_ROW_H,
		"Soft", paint_softness, 0, 1)
	paint_opacity = ui.slider(c, 122, X, panellayout.PAINT_OPACITY_Y, W, panellayout.PAINT_ROW_H,
		"Opacity", paint_opacity, 0.05, 1)
	paint_target := false
	if n != nil {
		if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(s, ref.mesh) != nil do paint_target = true
	}
	ui.label(c, X, panellayout.PAINT_HINT_Y, "Drag on the model to paint" if paint_target else "Click a model to paint it", true)
	return selected
}
