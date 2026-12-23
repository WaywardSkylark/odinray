// SPDX-License-Identifier: GPL-2.0-or-later
// The Surface tab: how a thing's outside looks, in three parts. Material is its colour, shine and
// pattern (tab_look.odin); Picture is a picture on it, from a file or drawn, its tiles, size and
// places (tab_textures.odin); Paint is the brush (tab_paint.odin).
package main

import "src:panellayout"
import "src:scene"
import "src:ui"

Surface_Part :: enum { Material, Picture, Paint }
surface_part: Surface_Part

ID_SURFACE_PART :: 331   // 331..333

SURFACE_PART_NAMES := [Surface_Part]string{.Material = "Material", .Picture = "Picture", .Paint = "Paint"}
SURFACE_PART_TIPS := [Surface_Part]string{
	.Material = "Its colour, shine, glass and pattern",
	.Picture  = "A picture on it, from a file or drawn; tiles; how big it shows and where",
	.Paint    = "Paint on a model with a brush",
}

// Open the drawer on Surface, showing `part`.
surface_show :: proc(part: Surface_Part) {
	show_tool(panellayout.TAB_SURFACE)
	surface_part = part
}

// Whether drags on the model paint it.
paint_mode_on :: proc() -> bool { return panel_tab == panellayout.TAB_SURFACE && surface_part == .Paint && !edit.on }

surface_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	// The parts along the top, each as wide as its name needs; the chosen one is orange.
	widths := [Surface_Part]int{.Material = 54, .Picture = 46, .Paint = W - ui.SHADOW - 54 - 46}
	x := X
	for part in Surface_Part {
		r := ui.Rect{x, panellayout.SURFACE_PART_Y, widths[part], panellayout.SURFACE_PART_H}
		if ui.block_button(c, ID_SURFACE_PART + int(part), r, SURFACE_PART_NAMES[part], ui.COLORS.accent if surface_part == part else ui.COLORS.button) {
			surface_part = part
		}
		ui.tooltip(c, r.x, r.y, r.w, r.h, SURFACE_PART_TIPS[part])
		x += widths[part]
	}
	switch surface_part {
	case .Material:
		if n != nil && int(n.material) < len(s.materials) do return look_tab(c, s, history, selected, n)
		ui.label(c, X, panellayout.SURFACE_Y + 2, "Click a thing in the", true)
		ui.label(c, X, panellayout.SURFACE_Y + 12, "picture or on the shelf", true)
	case .Picture:
		return textures_tab(c, s, history, selected, n)
	case .Paint:
		return paint_tab(c, s, history, selected, n)
	}
	return selected
}
