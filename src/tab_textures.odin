// SPDX-License-Identifier: GPL-2.0-or-later
// Surface's Picture part: the pictures on things. One picture puts a picture on a thing's material (from a
// file, or drawn) and sets its Size; on a model it opens Places and Edit flat. Tiles puts tiles
// from a small sheet on a model's faces (tab_tiles.odin).
package main

import "core:fmt"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:levels"
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

Texture_Kind :: enum { Picture, Tiles }
texture_kind: Texture_Kind

// Open the drawer on Surface's Picture part, showing `kind`.
textures_show :: proc(kind: Texture_Kind) {
	surface_show(.Picture)
	texture_kind = kind
}

// Whether a click on the model puts tiles on its faces.
tiles_mode :: proc() -> bool { return panel_tab == panellayout.TAB_SURFACE && surface_part == .Picture && texture_kind == .Tiles && !edit.on }

textures_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	clip := ui.viewport(c)

	// The card: One picture or Tiles along its top, then the thing, then what it needs.
	card := ui.Rect{X, panellayout.PAINT_CARD_Y, W, panellayout.PAINT_CARD_H}
	ui.draw_bevel(c, clip, card, ui.COLORS.field, false)
	target := paint_target_of(s, n)
	kinds := [Texture_Kind]string{.Picture = "One picture", .Tiles = "Tiles"}
	kind_tips := [Texture_Kind]string{
		.Picture = "A picture on it: from a file or drawn, how big it shows, and where faces sit on it",
		.Tiles   = "Put tiles from one small picture on faces, by clicking them",
	}
	kind_w := [Texture_Kind]int{.Picture = 70, .Tiles = card.w - 6 - ui.SHADOW - 70}
	kx := card.x + 3
	for kind in Texture_Kind {
		r := ui.Rect{kx, card.y + 2, kind_w[kind], 13}
		if ui.block_button(c, 324 + int(kind), r, kinds[kind], ui.COLORS.accent if texture_kind == kind else ui.COLORS.button) do texture_kind = kind
		ui.tooltip(c, r.x, r.y, r.w, r.h, kind_tips[kind])
		kx += kind_w[kind]
	}
	row_y := card.y + 16
	fix := ui.Rect{card.x + 4, card.y + card.h - panellayout.PAINT_FIX_H - 4, card.w - 8 - ui.SHADOW, panellayout.PAINT_FIX_H}
	if target == .None {
		ui.text_at(c, card, card.x + 5, row_y + 4, "nothing yet: click a", ui.COLORS.text)
		ui.text_at(c, card, card.x + 5, row_y + 14, "thing in the picture", ui.COLORS.text)
	} else {
		ui.draw_icon(c, card, node_icon(n), card.x + 13, row_y + 6, node_tint(s, n), small = true)
		name_clip := ui.Rect{card.x + 25, row_y, card.w - 30, ui.GLYPH_H + 4}
		ui.text_at(c, name_clip, name_clip.x, row_y + 3, n.name, ui.COLORS.text)
		switch target {
		case .Paintable:
			if texture_kind == .Picture {
				// Where the faces sit on the picture: the editor opens in place of the brush.
				places := ui.Rect{fix.x, fix.y, (fix.w - 2) / 2, fix.h}
				if ui.block_button(c, 297, places, "Places..." if !places_open else "Done", ui.COLORS.accent if places_open else ui.COLORS.button) {
					places_open = !places_open
					if places_open {
						flat.open = false
						if ref, is_mesh := mesh_ref_of(n); is_mesh do places_prepare(s, history, ref.mesh)
					}
				}
				ui.tooltip(c, places.x, places.y, places.w, places.h, "Move, turn, scale or flip where the faces sit on the picture")
				// The picture laid flat over the view, to draw on pixel by pixel.
				flat_r := ui.Rect{places.x + places.w + 2, fix.y, fix.w - places.w - 2, fix.h}
				if ui.block_button(c, 310, flat_r, "Edit flat...", ui.COLORS.accent if flat.open else ui.COLORS.button) {
					if flat.open do flat_close(s, history)
					else do flat_open(s, history, n)
				}
				ui.tooltip(c, flat_r.x, flat_r.y, flat_r.w, flat_r.h, "Show the picture flat and big, to draw on it with Pencil, Line and Fill")
			} else {
				ui.text_at(c, card, fix.x + 1, fix.y + 5, "Click faces to tile", ui.COLORS.dim)
			}
		case .Convertible:
			make_paintable_button(c, s, history, n, fix)   // Places, Edit flat and Tiles need a model
		case .Unpaintable:
			ui.text_at(c, card, fix.x + 1, fix.y + 5, "This can't take tiles" if texture_kind == .Tiles else "Its picture: below", ui.COLORS.dim)
		case .None:
		}
	}

	if texture_kind == .Tiles {
		tiles_panel(c, s, history, n if target == .Paintable else nil)
		return selected
	}
	if places_open && target == .Paintable {
		places_panel(c, s, history, n)
		return selected
	}
	if flat.open {
		brush_rows(c)   // Edit flat draws with the brush
		return selected
	}
	if n != nil && !n.hidden && int(n.material) < len(s.materials) do material_picture_rows(c, s, history, n)
	edit := ui.Rect{X, panellayout.PANEL_BOTTOM - 40, W - ui.SHADOW, 18}
	if ui.button(c, SUITE_BUTTON_ID, edit.x, edit.y, edit.w, edit.h, "Texture suite...") {
		place: Suite_Place
		if takes_look(n) do place = suite_place_of(s, n)
		if _, has := suite_picture_at(s, place); place.on && has do suite_edit_shown(s, history, place)
		else do suite_show()
	}
	ui.tooltip(c, edit.x, edit.y, edit.w, edit.h, "Make textures from layers in a window of its own; it opens with this thing's picture, if it has one")
	all := ui.Rect{X, panellayout.PANEL_BOTTOM - 20, W - ui.SHADOW, 18}
	if ui.button(c, 783, all.x, all.y, all.w, all.h, "All pictures...") {
		if pictures_box.open do pictures_close()
		else do pictures_box.open = true
	}
	ui.tooltip(c, all.x, all.y, all.w, all.h, "Every picture in the scene: what each takes in memory, and any that can't be found")
	return selected
}

// Make it paintable, for a plain shape: a model of the same form, which takes paint and tiles.
make_paintable_button :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, fix: ui.Rect) {
	if ui.block_button(c, 124, fix, "Make it paintable", ui.COLORS.hover) {
		if make_editable(s, history, n.id) {
			edit_message = fmt.bprintf(edit_message_buf[:], "%s is a model now: drag on it to paint", n.name)
		}
	}
	ui.tooltip(c, fix.x, fix.y, fix.w, fix.h, "Turn this shape into a model of the same form, which takes paint (one undo step)")
}

// What each game's own textures are like and what it takes, for the Level drawer's game.
Game_Textures :: struct { name, about: string, tiles: levels.Tile_Rule }
GAME_TEXTURES := [len(GAME_NAMES)]Game_Textures{
	GAME_Q1     = {"Quake", "Quake draws in 256 fixed colours; a texture's sides are multiples of 16", quake.Q1_TILES},
	GAME_Q2     = {"Quake II", "Quake II draws in 256 fixed colours, with sides up to 256; multiples of 16", quake2.Q2_TILES},
	GAME_Q3     = {"Quake III", "Quake III has full colour; sides are powers of two (64, 128, 256...), as big as the card takes", quake3.Q3_TILES},
	GAME_OA     = {"OpenArena", "OpenArena has full colour; sides are powers of two (64, 128, 256...), as big as the card takes", quake3.Q3_TILES},
	GAME_UT99   = {"UT99", "UT99's own are 256 colours each, powers of two, mostly 64 to 256 a side", unreal.UT99_TILES},
	GAME_UT2004 = {"UT2004", "UT2004's own are powers of two, mostly 256 to 1024 a side", unreal.UT2004_TILES},
}

// The picture's size, and what the level's game will show of it.
picture_size_lines :: proc(c: ^ui.Context, game: int, p: scene.Pattern, x, y, w: int) {
	pw, ph := scene.picture_size(p.picture)
	if pw <= 0 || ph <= 0 || game < 0 || game >= len(GAME_TEXTURES) do return
	g := GAME_TEXTURES[game]
	size := levels.picture_tile_size(pw, ph, g.tiles, levels.tile_scale(p))
	ui.label(c, x, y, fmt.tprintf("%d x %d pixels", pw, ph))
	shrinks := pw > size.x || ph > size.y
	ui.label(c, x, y + 10, fmt.tprintf("%s: %d x %d", g.name, size.x, size.y), !shrinks)
	ui.tooltip(c, x, y, w, 18, fmt.tprintf("%s. The export writes this picture %s%d x %d", g.about, "scaled down to " if shrinks else "at ", size.x, size.y))
}

// The picture on the thing's material, in place of a pattern: from a file, or drawn here; and
// how big it shows.
@(private = "file")
material_picture_rows :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	Y :: panellayout.PAINT_COLOR_Y
	m := s.materials[n.material]
	ui.label(c, X, Y + 2, "Picture on its look", true)
	y := Y + 14
	pic_w, draw_w := 62, 44   // room for each label; None takes the rest
	draw_new := false
	if ui.button(c, 320, X, y, pic_w, 18, "Picture...") do request_file_dialog(.Material_Picture, "")
	ui.tooltip(c, X, y, pic_w, 18, "Put a picture from a file on it; Size sets how big it shows")
	if ui.button(c, 321, X + pic_w + 2, y, draw_w, 18, "Draw...") {
		// A picture drawn here already is opened again; anything else gets a new one.
		if m.pattern.kind != .Picture || !texture.texture_is_painted(scene.picture_name(m.pattern.picture)) {
			m.pattern = {kind = .Picture, scale = m.pattern.scale if m.pattern.scale > 0 else 1, picture = look_new_picture(m.color)}
		}
		draw_new = true
	}
	ui.tooltip(c, X + pic_w + 2, y, draw_w, 18, "Draw its picture: a new one, 64 by 64 pixels, or the one drawn here before")
	none_x := X + pic_w + draw_w + 4
	if ui.button(c, 322, none_x, y, X + W - ui.SHADOW - none_x, 18, "None", nil, m.pattern.kind == .Picture) do m.pattern.kind = .None
	ui.tooltip(c, none_x, y, X + W - ui.SHADOW - none_x, 18, "Take the picture off")
	if m.pattern.kind == .Picture {
		// Size: one copy of the picture every two units at 1; it repeats across each face.
		m.pattern.scale = ui.slider(c, 326, X, y + 22, W, 18, "Size", m.pattern.scale, 0.05, 4)
		ui.tooltip(c, X, y + 22, W, 18, "How big the picture shows; it repeats across bigger faces")
		picture_size_lines(c, s.level.game, m.pattern, X, y + 44, W)
	}
	scene.set_material(s, history, n.material, m, dragging = (c.pointer.down && !c.pointer.pressed) && !draw_new)   // one drag, one undo step
	if draw_new do flat_open_material(s, int(n.material))
}
