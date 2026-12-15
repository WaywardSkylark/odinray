// SPDX-License-Identifier: MIT
// The Undo/Redo buttons in the panel title bar.  Kept together so the main panel and the
// layout test can agree they clear the title and each other.
package panellayout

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

// Add tab rows below the Model file field.
ADD_PLAYER_Y :: 282
ADD_BUTTON_H :: 18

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
