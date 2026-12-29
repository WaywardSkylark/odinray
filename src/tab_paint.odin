// SPDX-License-Identifier: GPL-2.0-or-later
// Surface's Paint part: what the brush will paint on, its colour, size and strength. The colour
// swatches are in the tray (frame.odin).
package main

import "core:fmt"
import "core:math"
import "src:paint"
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

// The tray's paint colours (ui.PRESET_SRGB, as the eye sees them) are stored linear, as paint is.
paint_swatch :: proc(i: int) -> [3]f32 { return ui.linear_from_hex(ui.PRESET_SRGB[i]) }

paint_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	clip := ui.viewport(c)

	// The "Painting on" card says what a drag will paint, and fixes a plain shape in one click.
	card := ui.Rect{X, panellayout.PAINT_CARD_Y, W, panellayout.PAINT_CARD_H}
	ui.draw_bevel(c, clip, card, ui.COLORS.field, false)
	target := paint_target_of(s, n)
	// What a drag paints: a picture, the corner colours, or whole tiles. The chosen one is orange.
	kinds := [Paint_Kind]string{.Picture = "Picture", .Colours = "Colours", .Finish = "Finish"}
	kind_tips := [Paint_Kind]string{
		.Picture = "Paint a picture on the model with a soft brush",
		.Colours = "Paint the model's colours at its corners: they blend across each face, like Prelight's light",
		.Finish = "Paint how rough, metal, glowing and shaded the model is, with the same brush",
	}
	kind_w := [Paint_Kind]int{.Picture = 46, .Colours = 46, .Finish = card.w - 6 - ui.SHADOW - 92}
	kx := card.x + 3
	for kind in Paint_Kind {
		r := ui.Rect{kx, card.y + 2, kind_w[kind], 13}
		if ui.block_button(c, 276 + int(kind), r, kinds[kind], ui.COLORS.accent if paint_kind == kind else ui.COLORS.button) do paint_kind = kind
		ui.tooltip(c, r.x, r.y, r.w, r.h, kind_tips[kind])
		kx += kind_w[kind]
	}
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
			if paint_kind == .Picture {
				// Places and Edit flat are in the Picture part; this takes a painter there.
				if ui.block_button(c, 323, fix, "Edit flat, Places...") do textures_show(.Picture)
				ui.tooltip(c, fix.x, fix.y, fix.w, fix.h, "Edit flat and Places are in Surface's Picture part")
			} else if paint_kind == .Colours {
				prelight_row(c, s, history, n, fix)
			} else {
				if ui.button(c, ID_FINISH + 9, fix.x, fix.y, fix.w, fix.h, "Remove finish", nil, has_finish(s, n)) {
					ref, _ := mesh_ref_of(n)
					scene.finish_remove_step(s, history, ref.mesh)
				}
				ui.tooltip(c, fix.x, fix.y, fix.w, fix.h, "Remove painted finish: its look decides everywhere again (one undo step)")
			}
		case .Convertible:
			make_paintable_button(c, s, history, n, fix)
		case .Unpaintable:
			ui.text_at(c, card, fix.x + 1, fix.y + 5, "This can't take paint", ui.COLORS.dim)
		case .None:
		}
	}

	if paint_kind == .Colours {
		colours_panel(c)
		return selected
	}
	brush_rows(c)
	return selected
}

// Colour, Brush size, Soft and Opacity, under the card: the brush that paints the model, and
// that Edit flat draws with.
brush_rows :: proc(c: ^ui.Context) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	if paint_kind == .Finish && surface_part == .Paint do finish_rows(c, X, panellayout.PAINT_COLOR_Y, W)
	else do paint_color = ui.color_field(c, 100, X, panellayout.PAINT_COLOR_Y, W, "Colour", paint_color)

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
}

// What a stroke of the Finish brush changes, all at once, and to what. The values are as the finish
// holds them, but Shade shows how dark it is.
finish_colour := true
finish_on := bit_set[scene.Finish]{.Rough, .Metal}
finish_values := [scene.Finish]f32{.Shade = 0.3, .Rough = 0.35, .Metal = 1, .Glow = 1}

@(private = "file") ID_FINISH :: 341   // to 350

// A tick and a value for each, in the room of the colour field.
@(private = "file")
finish_rows :: proc(c: ^ui.Context, x, y, w: int) {
	H :: ui.COLOR_FIELD_H / 5
	ROOM :: "         "   // the slider's name column, as wide as the tick over it
	tick_w := ui.text_width(ROOM)
	finish_colour = ui.toggle(c, ID_FINISH, x, y, tick_w, H - 1, "Colour", finish_colour)
	shown := ui.Rect{x + tick_w + 4, y + 1, w - tick_w - 6, H - 3}
	ui.draw_bevel(c, ui.viewport(c), shown, ui.linear_rgb_u32(paint_color), false)
	ui.tooltip(c, x, y, w, H, "Change the colour too: pick it below the picture, or in Paint's Picture part")
	names := [scene.Finish]string{.Shade = "Shade", .Rough = "Rough", .Metal = "Metal", .Glow = "Glow"}
	tips := [scene.Finish]string{
		.Shade = "How dark, as in a corner little light gets into: 0 is open, 1 is deep",
		.Rough = "0 is polished and shiny, 1 is dull",
		.Metal = "0 is paint, 1 is bare metal",
		.Glow  = "1 shines by itself. It lights nothing near it",
	}
	for part, i in ([4]scene.Finish{.Rough, .Metal, .Glow, .Shade}) {
		top := y + (i + 1) * H
		value := finish_values[part]
		if part == .Shade do value = 1 - value
		value = ui.slider(c, ID_FINISH + 5 + i, x, top, w, H, ROOM, value, 0, 1)
		finish_values[part] = 1 - value if part == .Shade else value
		if ui.toggle(c, ID_FINISH + 1 + i, x, top, tick_w, H - 1, names[part], part in finish_on) do finish_on += {part}
		else do finish_on -= {part}
		ui.tooltip(c, x, top, w, H, tips[part])
	}
}

has_finish :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	if n == nil do return false
	ref, is_mesh := mesh_ref_of(n)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	return m != nil && scene.mesh_has_finish(m^)
}

// Get a model's group ready for a stroke of the chosen kind: its colours, its finish or both. With
// Finish everything from here to paint_release is one undo step.
paint_press :: proc(s: ^scene.Scene, h: ^scene.History, n: ^scene.Node, mesh: scene.Mesh_ID, group: int) -> (a: Paint_Active, message: string) {
	finish := paint_kind == .Finish
	colour := !finish || finish_colour
	if finish && !colour && finish_on == {} do return {}, "tick what the brush changes first"
	a = {mesh = mesh, group = group, from = h.at, finish = finish}
	ok: bool
	if colour {
		if a.tex, ok, message = paint.paint_prepare(s, h, mesh, group); !ok || a.tex == nil do return a, message if message != "" else "painting is not available yet"
	}
	if finish && finish_on != {} {
		look := scene.Material{roughness = 0.5}
		if id := int(scene.face_material(n, scene.find_mesh(s, mesh), group)); id < len(s.materials) do look = s.materials[id]
		if a.mask, ok, message = paint.mask_prepare(s, h, mesh, group, scene.finish_of(look)); !ok do return a, message
	}
	if a.tex != nil && !paint.paint_stroke_begin(s, h, mesh, group) do return a, "could not start painting stroke"
	if a.mask != nil && !paint.paint_stroke_begin(s, h, mesh, group, mask = true) {
		if a.tex != nil do paint.paint_stroke_end(s, h, mesh, group)
		return a, "could not start painting stroke"
	}
	a.on = true
	return a, ""
}

// The brush's size on the picture when it can't be measured on the model.
paint_fallback :: proc(a: Paint_Active) -> f32 {
	tex := a.tex if a.tex != nil else a.mask
	return paint_size / 2 / f32(max(min(tex.width, tex.height), 1))   // Size is the brush width in screen pixels
}

paint_dab :: proc(a: Paint_Active, uv: [2]f32, radius: f32) {
	if a.tex != nil do paint.paint_stamp(a.tex, uv, radius, paint_color, 1 - paint_softness, paint_opacity)
	if a.mask != nil do paint.mask_stamp(a.mask, uv, radius, finish_values, finish_on, 1 - paint_softness, paint_opacity)
}

paint_release :: proc(s: ^scene.Scene, h: ^scene.History, a: Paint_Active) {
	if a.tex != nil do paint.paint_stroke_end(s, h, a.mesh, a.group)
	if a.mask != nil do paint.paint_stroke_end(s, h, a.mesh, a.group, mask = true)
	if a.finish do scene.one_action(h, a.from)
}

// Prelight and Clear, on the card's bottom row: the scene's light baked into the model's corner
// colours, which the view then draws instead of live light.
@(private = "file")
prelight_row :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, row: ui.Rect) {
	ref, _ := mesh_ref_of(n)
	m := scene.find_mesh(s, ref.mesh)
	if m == nil do return
	// Faces picked in edit mode just before: Prelight bakes only those, once.
	picks := len(prelight_picks_for(s, ref.mesh))
	clear_w := 38 if picks > 0 else (row.w - 2) / 2
	bake_w := row.w - 2 - clear_w
	if ui.button(c, 245, row.x, row.y, bake_w, row.h, "Prelight picked" if picks > 0 else "Prelight") {
		if prelight_run(s, history, n, ref.mesh) {
			edit_message = fmt.bprintf(edit_message_buf[:], "%s has the light baked in", n.name)
		}
	}
	ui.tooltip(c, row.x, row.y, bake_w, row.h,
		fmt.tprintf("Bake the light into the %d faces you picked in edit mode (one undo step)", picks) if picks > 0 else
		"Bake the sun and lamps into this model, as old consoles did; it then keeps that light (one undo step). Options: Colours")
	clear_x := row.x + bake_w + 2
	half := clear_w
	if ui.button(c, 246, clear_x, row.y, half, row.h, "Clear", nil, scene.mesh_has_colors(m^)) {
		before := scene.mesh_edit_begin(s, ref.mesh)
		scene.mesh_clear_colors(m)
		scene.mesh_edit_commit(s, history, ref.mesh, before)
	}
	ui.tooltip(c, clear_x, row.y, half, row.h, "Take the baked light away: the model is lit live again")
}
