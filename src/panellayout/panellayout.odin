// SPDX-License-Identifier: GPL-2.0-or-later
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
