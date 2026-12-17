// SPDX-License-Identifier: GPL-2.0-or-later
// The Undo/Redo buttons in the panel title bar.  Kept together so the main panel and the
// layout test can agree they clear the title and each other.
package panellayout

import "src:ui"

PANEL_W :: 150
TITLE_TEXT_W :: 30
UNDO_X :: 78
REDO_X :: 114
BUTTON_W :: 34
BUTTON_Y :: 2
BUTTON_H :: 14

LOOK_Y :: 334
LOOK_H :: 12
SHAPE_LAST_ROW_END :: 334
PANEL_BOTTOM :: 347

// The Shape tab's bottom row splits between the Attach at dropdown and Look at it when the
// selected node's parent is a tagged mesh.
ATTACH_W :: 78
SHAPE_ROW_GAP :: 2
LOOK_W :: 62

// Sculpt controls replace the Shape tab's transform rows while a terrain is being sculpted.
// The name field stays at 138; brushes take two rows, then the sliders, hint and leave toggle.
SCULPT_BRUSH_Y :: 156
SCULPT_BRUSH_ROW2_Y :: 176
SCULPT_BRUSH_H :: 18
SCULPT_BRUSH_GAP :: 2
SCULPT_SIZE_Y :: 200
SCULPT_STRENGTH_Y :: 220
SCULPT_SOFT_Y :: 240
SCULPT_SLIDER_H :: 18
SCULPT_HINT_Y :: 268
SCULPT_TOGGLE_Y :: 288
SCULPT_TOGGLE_H :: 18
SCULPT_ENTER_Y :: 296
SCULPT_ENTER_H :: 18

SCULPT_LABEL :: "Sculpt"
SCULPT_BRUSH_LABELS :: [4]string{"Raise", "Lower", "Smooth", "Flatten"}
SCULPT_SIZE_LABEL :: "Size"
SCULPT_STRENGTH_LABEL :: "Strength"
SCULPT_SOFT_LABEL :: "Soft"
SCULPT_HINT :: "Drag terrain to sculpt"

// Terrain settings on the Shape tab while a heightfield is selected outside sculpt mode.
// Position X/Y/Z and Width/Depth/Height/Detail/Seed/Roughness are 14 px drag_number rows
// on a 15 px step; Detail shares its row with a label and dropdown. Start over shares a
// row with its label and Flat/Hills buttons, then Delete/Sculpt, a hint line and Look at it.
TERRAIN_NAME_Y :: 138
TERRAIN_NAME_H :: 18
TERRAIN_X_Y :: 158
TERRAIN_Y_Y :: 173
TERRAIN_Z_Y :: 188
TERRAIN_WIDTH_Y :: 203
TERRAIN_DEPTH_Y :: 218
TERRAIN_HEIGHT_Y :: 233
TERRAIN_DETAIL_Y :: 248
TERRAIN_SEED_Y :: 263
TERRAIN_ROUGHNESS_Y :: 278
TERRAIN_START_Y :: 293
TERRAIN_DELETE_Y :: 308
TERRAIN_HINT_Y :: 324
TERRAIN_LOOK_Y :: LOOK_Y
TERRAIN_LOOK_H :: LOOK_H
TERRAIN_ROW_H :: 14
TERRAIN_STEP :: 15
TERRAIN_HALF_GAP :: 2
TERRAIN_DETAIL_LABEL_W :: 40
TERRAIN_START_LABEL_W :: 64

TERRAIN_X_LABEL :: "X"
TERRAIN_Y_LABEL :: "Y"
TERRAIN_Z_LABEL :: "Z"
TERRAIN_WIDTH_LABEL :: "Width"
TERRAIN_DEPTH_LABEL :: "Depth"
TERRAIN_HEIGHT_LABEL :: "Height"
TERRAIN_DETAIL_LABEL :: "Detail"
TERRAIN_SEED_LABEL :: "Seed"
TERRAIN_ROUGHNESS_LABEL :: "Roughness"
TERRAIN_START_LABEL :: "Start over"
TERRAIN_FLAT_LABEL :: "Flat"
TERRAIN_HILLS_LABEL :: "Hills"
TERRAIN_DELETE_LABEL :: "Delete"
TERRAIN_HINT :: "Seed/Roughness: Hills"

TERRAIN_DETAIL_CHOICES :: [4]int{33, 65, 129, 257}
TERRAIN_DETAIL_NAMES :: [4]string{"33x33", "65x65", "129x129", "257x257"}
TERRAIN_SEED_MAX :: 1_000_000

// Add tab rows. The Import... button sits where the typed Model file field used to be, and
// Import whole player appears below it when the last chosen model is a player part.
ADD_LABEL_Y :: 222
ADD_IMPORT_Y :: 232
ADD_ROW_STEP :: 22
ADD_PLAYER_Y :: ADD_IMPORT_Y + ADD_ROW_STEP   // Import whole player, else Player start
ADD_GAME_ITEM_Y :: ADD_PLAYER_Y + ADD_ROW_STEP   // Game item, when Import whole player does not show
ADD_BUTTON_H :: 18
ADD_LAST_Y :: ADD_PLAYER_Y + 3 * ADD_ROW_STEP  // Level room, when Import whole player and Game item show

// Shape tab rows for a selected game item: position X/Y/Z, then Kind beside its dropdown, then
// Delete. Items have no Scale, Turn or Tilt.
ITEM_X_Y :: 158
ITEM_Y_Y :: 177
ITEM_Z_Y :: 196
ITEM_KIND_Y :: 215
ITEM_DELETE_Y :: 234
ITEM_ROW_H :: 18
ITEM_KIND_LABEL_W :: 32
ITEM_KIND_LABEL :: "Kind"

// Panel tabs: Add first, then Shape, Look, Paint, Rig, Sky and Level in two rows that end just
// above the tab content at 138 px. Row 0 has four tabs, row 1 has three.
TAB_ADD :: 0
TAB_SHAPE :: 1
TAB_LOOK :: 2
TAB_PAINT :: 3
TAB_RIG :: 4
TAB_SKY :: 5
TAB_LEVEL :: 6
PANEL_TAB_NAMES := [7]string{"Add", "Shape", "Look", "Paint", "Rig", "Sky", "Level"}
PANEL_TAB_Y :: 108
PANEL_TAB_ROW_H :: 14
PANEL_TAB_ROW_GAP :: 1
PANEL_TAB_ROW0_COUNT :: 4
PANEL_TAB_ROW1_COUNT :: 3
PANEL_TAB_CONTENT_Y :: 138

// The compact File menu row lives at the top of the panel, below the title bar. The scene list
// starts below it.
FILE_MENU_Y :: 18
FILE_MENU_H :: 16
SCENE_LIST_Y :: 36
SCENE_LIST_H :: 68

// Level tab rows. Everything fits between the 138 px content row and PANEL_BOTTOM.
LEVEL_GAME_LABEL_Y :: 138
LEVEL_GAME_Y :: 150
LEVEL_FOLDER_LABEL_Y :: 172
LEVEL_FOLDER_Y :: 184
LEVEL_FOLDER_BTN_W :: 62
LEVEL_FOLDER_PATH_Y :: 204
LEVEL_BAKE_Y :: 220            // Light with odinray (Quake III Arena and OpenArena)
LEVEL_BAKE_H :: 16
LEVEL_EXPORT_Y :: 240
LEVEL_EXPORT_H :: 18
LEVEL_STATUS_Y :: 264
LEVEL_DETAIL_Y :: 276
LEVEL_PLAY_Y :: 294
LEVEL_PLAY_H :: 18
LEVEL_ENGINE_BTN_W :: 62
LEVEL_ENGINE_PATH_Y :: 316
LEVEL_PLAY_MESSAGE_Y :: 330
LEVEL_FOOT_Y :: LEVEL_PLAY_MESSAGE_Y

// Paint tab rows. The colour field is reused at 138; the palette sits below it and
// the brush rows run down to the hint line, all above PANEL_BOTTOM.
PAINT_COLOR_Y :: 138
PAINT_PALETTE_Y :: 218
PAINT_SWATCH_COUNT :: 5
PAINT_SWATCH_W :: 26
PAINT_SWATCH_H :: 16
PAINT_SWATCH_GAP :: 2
PAINT_SIZE_Y :: 240
PAINT_SOFT_Y :: 260
PAINT_OPACITY_Y :: 280
PAINT_HINT_Y :: 304
PAINT_ROW_H :: 18

// Rig tab rows: a scrollable bone list, rename field, toggle row, weight-brush or pose
// controls, and two hint/status lines, all between the tab content start (138) and
// PANEL_BOTTOM. The weight-brush rows and the pose-button rows share the same space.
RIG_LIST_Y :: 138
RIG_LIST_H :: 56
RIG_RENAME_Y :: 196
RIG_RENAME_H :: 18
RIG_TOGGLE_Y :: 216
RIG_TOGGLE_H :: 16
RIG_BTN_H :: 16
RIG_BTN_GAP :: 2

// Weight-brush controls: mode tabs, then Size, Strength and Soft sliders.
RIG_MODE_Y :: 234
RIG_MODE_H :: 22
RIG_SIZE_Y :: 258
RIG_STRENGTH_Y :: 278
RIG_SOFT_Y :: 298
RIG_SLIDER_H :: 18

// Pose controls, shown when Weights is off.
RIG_ADD_Y :: 234
RIG_DELETE_Y :: 252
RIG_AUTO_Y :: 270
RIG_RESET_POSE_Y :: 288
RIG_KEEP_Y :: 306
RIG_HINT_Y :: 326
RIG_STATUS_Y :: 336


// The rectangle of tab `index` for the seven-tab two-row panel bar, within x..x+w.
panel_tab_rect :: proc(index, x, y, w: int) -> ui.Rect {
	if index < 0 || index >= len(PANEL_TAB_NAMES) do return {}
	row := 0
	col := index
	if index >= PANEL_TAB_ROW0_COUNT {
		row = 1
		col = index - PANEL_TAB_ROW0_COUNT
	}
	count := PANEL_TAB_ROW0_COUNT if row == 0 else PANEL_TAB_ROW1_COUNT
	bw := w / count
	bx := x + col * bw
	if col == count - 1 do bw = x + w - bx
	return ui.Rect{bx, y + row * (PANEL_TAB_ROW_H + PANEL_TAB_ROW_GAP), bw, PANEL_TAB_ROW_H}
}

// Draw and click the seven panel tabs in two rows (four then three) using the same look and
// hit rules as ui.tabs_fit_2rows. Returns the current or newly clicked index.
panel_tabs :: proc(c: ^ui.Context, id, x, y, w: int, names: []string, current: int) -> int {
	if len(names) == 0 do return current
	result := current
	clip := ui.viewport(c)
	for name, i in names {
		r := panel_tab_rect(i, x, y, w)
		if r.w <= 0 || r.h <= 0 do continue
		hit := !c.modal && ui.inside(r, c.pointer.x, c.pointer.y)
		if hit do c.over = true
		if !c.modal && c.pointer.pressed && hit {
			c.active = id + i
			c.changed = true
		}
		if !c.modal && c.pointer.released && c.active == id + i {
			c.active = 0
			if hit {
				result = i
				c.changed = true
			}
		}
		fill := ui.COLORS.button
		pressed := c.active == id + i && c.pointer.down
		if pressed do fill = ui.COLORS.pressed
		else if i == result do fill = ui.COLORS.accent
		else if hit do fill = ui.COLORS.hover
		ui.draw_bevel(c, clip, r, fill, !pressed && i != result)
		tw := ui.text_width(name)
		ui.text_at(c, clip, r.x + (r.w - tw) / 2, r.y + (r.h - ui.GLYPH_H) / 2, name, ui.COLORS.text)
	}
	return result
}
