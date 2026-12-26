// SPDX-License-Identifier: GPL-2.0-or-later
// Where everything on screen goes. The window is a toy box: a title bar along the top, a column
// of big tool buttons on the left, the chosen tool's drawer beside it, the Things shelf on the
// right, and a tray of stamps with the helper's speech bubble along the bottom. The picture
// fills what is left. Kept in one place so the panels and their layout tests agree.
package panellayout

import "src:ui"

// The title bar: the scene's name, File, Undo and Redo on the left; Game!, Render!, Keys and
// Help on the right.
TOP_H :: 20
TOP_BUTTON_Y :: 3
TOP_BUTTON_H :: 15
TOP_FILE_X :: 112
TOP_FILE_W :: 44
TOP_UNDO_X :: TOP_FILE_X + TOP_FILE_W + 6
TOP_UNDO_W :: 38
TOP_REDO_X :: TOP_UNDO_X + TOP_UNDO_W + 4
TOP_REDO_W :: 38
// Triangle counts and the budget control sit between Redo and Game!, right of Redo and just
// left of Game!: at MIN_W (640) Game! starts at 482, leaving room for both and the counts.
TOP_STATS_GAP :: 4
TOP_STATS_X :: TOP_REDO_X + TOP_REDO_W + TOP_STATS_GAP
TOP_BUDGET_LABEL_W :: 36   // "Budget" at one 6 px glyph cell each
TOP_BUDGET_FIELD_W :: 46
TOP_RENDER_W :: 60
TOP_KEYS_W :: 36
TOP_GAME_W :: 48
TOP_HELP_W :: 20       // the ? that tells the helper to explain the tool
TOP_RIGHT_GAP :: 4

// Where the right-hand title bar buttons start in a window w wide: Keys at the edge, Render!
// left of it, Game! left of that.
top_keys_x :: proc(w: int) -> int { return w - TOP_RIGHT_GAP - 2 - TOP_KEYS_W }
top_render_x :: proc(w: int) -> int { return top_keys_x(w) - TOP_RIGHT_GAP - TOP_RENDER_W }
top_game_x :: proc(w: int) -> int { return top_render_x(w) - TOP_RIGHT_GAP - TOP_GAME_W }

// The budget label and field stay just left of Game!; the counts take what is left after Redo.
top_budget_field_x :: proc(w: int) -> int { return top_game_x(w) - TOP_STATS_GAP - TOP_BUDGET_FIELD_W }
top_budget_label_x :: proc(w: int) -> int { return top_budget_field_x(w) - TOP_STATS_GAP - TOP_BUDGET_LABEL_W }
top_stats_w :: proc(w: int) -> int { return max(top_budget_label_x(w) - TOP_STATS_GAP - TOP_STATS_X, 0) }

// Horizontal tools above the whole workspace. Content begins just below them.
TOOLS_BOTTOM :: 56
TOOL_BUTTON_H :: 32
TOOL_Y :: TOP_H + 1

// The drawer: the chosen tool's controls, under a double-size heading.
PANEL_W :: 150   // the drawer's width; its rows are PANEL_W - 8 wide
// Constants describe the minimum window. Wider windows anchor every row to the right.
DRAWER_X :: MIN_W - PANEL_W
content_x :: proc(w: int) -> int { return w - PANEL_W + 4 }
HEADING_Y :: TOP_H + 6
CONTENT_Y :: 58  // the first row of the tool's own controls
CONTENT_X :: DRAWER_X + 4
CONTENT_W :: PANEL_W - 8

// The Things shelf on the left edge, which folds down to a strip.
SHELF_W :: 118
SHELF_FOLDED_W :: 14
SHELF_SEARCH_Y :: TOOLS_BOTTOM + 20   // the search box above the list
SHELF_SEARCH_H :: 14
SHELF_ROW_Y :: SHELF_SEARCH_Y + SHELF_SEARCH_H + 4
SHELF_ROW_H :: 19
SHELF_ROW_STEP :: 22

// The tray along the bottom: stamps on the left, the helper on the right.
TRAY_H :: 44
STAMP_W :: 46
STAMP_H :: 34
STAMP_STEP :: 50
STAMP_Y_IN :: 4         // stamp top, from the tray's top
HELPER_MIN_W :: 150     // the helper and its bubble never get narrower than this

// The smallest window the layout is made for.
MIN_W :: 640
MIN_H :: 360

LOOK_Y :: CONTENT_Y + 196
LOOK_H :: 12
SHAPE_LAST_ROW_END :: CONTENT_Y + 196
PANEL_BOTTOM :: CONTENT_Y + 209

// The "To:" line naming where an export writes (Level, Rig's player, the edit panel's Save OBJ):
// under PANEL_BOTTOM like the round shapes' row, and still above the tray in a 360 px window.
EXPORT_FOLDER_Y :: PANEL_BOTTOM + 2
EXPORT_FOLDER_H :: 14

// Round shapes (Sphere, Cylinder, Cone, Torus): the Triangles target takes a row below Look at it,
// and Sides the right end of the Reference row under it ("Triangles", a six-digit count and Sides
// do not fit one row). They do not fit inside the old PANEL_BOTTOM (267) without shrinking the
// standard transform rows, so they sit below Look at it and still above the tray in a 360 px window.
SHAPE_QUALITY_Y :: LOOK_Y + LOOK_H + 2   // the Triangles row
SHAPE_QUALITY_H :: 14
SHAPE_QUALITY_W :: 58
SHAPE_QUALITY_GAP :: 2
SHAPE_TARGET_W :: CONTENT_W
SHAPE_TARGET_LABEL_W :: 54
SHAPE_TARGET_LABEL_X :: CONTENT_X
SHAPE_TARGET_FIELD_GAP :: 2
SHAPE_TARGET_FIELD_X :: SHAPE_TARGET_LABEL_X + SHAPE_TARGET_LABEL_W + SHAPE_TARGET_FIELD_GAP
SHAPE_TARGET_FIELD_W :: SHAPE_TARGET_W - SHAPE_TARGET_LABEL_W - SHAPE_TARGET_FIELD_GAP
SHAPE_QUALITY_LABEL :: "Sides"
SHAPE_TARGET_LABEL :: "Triangles"
SHAPE_QUALITY_TIP :: "Sides of round shapes: more sides look smoother and use more triangles"
SHAPE_TARGET_TIP :: "Picks the segment counts closest at or under this many triangles; never under the minimum"

// The Shape tab's Reference guide toggle sits on its own row below Triangles, clear of Look
// at it above and still above the tray in a 360 px window (ends at 302, tray_y(360) = 316);
// a round shape's Sides takes its right end.
SHAPE_REFERENCE_Y :: SHAPE_QUALITY_Y + SHAPE_QUALITY_H + 2
SHAPE_REFERENCE_H :: 18
SHAPE_REFERENCE_W :: CONTENT_W - SHAPE_QUALITY_W - SHAPE_QUALITY_GAP
SHAPE_SIDES_X :: CONTENT_X + SHAPE_REFERENCE_W + SHAPE_QUALITY_GAP
SHAPE_SIDES_Y :: SHAPE_REFERENCE_Y + (SHAPE_REFERENCE_H - SHAPE_QUALITY_H) / 2
SHAPE_REFERENCE_LAST_ROW_END :: SHAPE_REFERENCE_Y + SHAPE_REFERENCE_H
SHAPE_REFERENCE_LABEL :: "Reference"

// The Shape tab's bottom row splits between the Attach at dropdown and Look at it when the
// selected node's parent is a tagged mesh.
ATTACH_W :: 78
SHAPE_ROW_GAP :: 2
LOOK_W :: 62

// Sculpt controls replace the Shape tab's transform rows while a terrain is being sculpted.
// The name field stays at 138; brushes take two rows, then the sliders, hint and leave toggle.
SCULPT_BRUSH_Y :: CONTENT_Y + 18
SCULPT_BRUSH_ROW2_Y :: CONTENT_Y + 38
SCULPT_BRUSH_H :: 18
SCULPT_BRUSH_GAP :: 2
SCULPT_SIZE_Y :: CONTENT_Y + 62
SCULPT_STRENGTH_Y :: CONTENT_Y + 82
SCULPT_SOFT_Y :: CONTENT_Y + 102
SCULPT_SLIDER_H :: 18
SCULPT_HINT_Y :: CONTENT_Y + 130
SCULPT_TOGGLE_Y :: CONTENT_Y + 150
SCULPT_TOGGLE_H :: 18
SCULPT_ENTER_Y :: CONTENT_Y + 158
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
// row with its label and Flat/Hills buttons and the hint line under it, then Delete/Sculpt and Look at it.
TERRAIN_NAME_Y :: CONTENT_Y
TERRAIN_NAME_H :: 18
TERRAIN_X_Y :: CONTENT_Y + 20
TERRAIN_Y_Y :: CONTENT_Y + 35
TERRAIN_Z_Y :: CONTENT_Y + 50
TERRAIN_WIDTH_Y :: CONTENT_Y + 65
TERRAIN_DEPTH_Y :: CONTENT_Y + 80
TERRAIN_HEIGHT_Y :: CONTENT_Y + 95
TERRAIN_DETAIL_Y :: CONTENT_Y + 110
TERRAIN_SEED_Y :: CONTENT_Y + 125
TERRAIN_ROUGHNESS_Y :: CONTENT_Y + 140
TERRAIN_START_Y :: CONTENT_Y + 155
TERRAIN_HINT_Y :: CONTENT_Y + 171   // under Start over, which it explains
TERRAIN_DELETE_Y :: CONTENT_Y + 181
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

// Add tab rows: the shapes are stamps in the tray, so the drawer starts with Import..., and
// Import whole player appears below it when the last chosen model is a player part.
ADD_LABEL_Y :: CONTENT_Y + 2
ADD_IMPORT_Y :: CONTENT_Y + 12
ADD_ROW_STEP :: 22
ADD_PLAYER_Y :: ADD_IMPORT_Y + ADD_ROW_STEP   // Import whole player, else Player start
ADD_BUTTON_H :: 18
ADD_LAST_Y :: ADD_PLAYER_Y + 4 * ADD_ROW_STEP  // Library, when Import whole player shows (Lamp, Lathe, Build, Library)

// Shape tab rows for a selected game item: position X/Y/Z, then Kind beside its dropdown, then
// Delete. Items have no Scale, Turn or Tilt.
ITEM_X_Y :: CONTENT_Y + 20
ITEM_Y_Y :: CONTENT_Y + 39
ITEM_Z_Y :: CONTENT_Y + 58
ITEM_KIND_Y :: CONTENT_Y + 77
ITEM_DELETE_Y :: CONTENT_Y + 96
ITEM_ROW_H :: 18
ITEM_KIND_LABEL_W :: 32
ITEM_KIND_LABEL :: "Kind"

// The tools, in the order of the tool column.
TAB_ADD :: 0
TAB_SHAPE :: 1
TAB_SURFACE :: 2   // Material, Picture and Paint, as its parts (tab_surface.odin)
TAB_RIG :: 3
TAB_SKY :: 4       // the Light tool: sun, sky and lamps
TAB_RENDER :: 5
TAB_LEVEL :: 6
PANEL_TAB_NAMES := [7]string{"Add", "Shape", "Surface", "Rig", "Light", "Render", "Level"}
// The names on the tool buttons, which are narrower than the drawer's heading.
PANEL_TAB_LABELS := [7]string{"Add", "Shape", "Surface", "Rig", "Light", "Render", "Level"}
PANEL_TAB_ICONS := [7]ui.Icon{.Add, .Shape, .Look, .Rig, .Sky, .Draft, .Level}
// One line under each tool's heading saying what it is for.
PANEL_TAB_BLURBS := [7]string{
	"Pick a stamp below",
	"Move, size and turn it",
	"Colour, pictures, paint",
	"Bones to pose a model",
	"Sun, sky and lamps",
	"Quality, size and look",
	"Make a game level",
}
PANEL_TAB_CONTENT_Y :: CONTENT_Y

// The three workshops with a window of their own, at the end of the same row.
TOOL_NODES :: len(PANEL_TAB_NAMES)
TOOL_TEXTURES :: TOOL_NODES + 1
TOOL_PAKDIN :: TOOL_TEXTURES + 1
TOOL_COUNT :: TOOL_PAKDIN + 1
WORKSHOP_NAMES := [3]string{"Nodes", "Textures", "Pakdin"}
WORKSHOP_ICONS := [3]ui.Icon{.Nodes, .Textures, .Package}
WORKSHOP_GAP :: 6   // sets them apart from the drawer's tools

// Level tab rows. Everything fits between the content row and PANEL_BOTTOM. Under the game, a
// Things | Export switch; each part has its own rows.
LEVEL_GAME_Y :: CONTENT_Y
LEVEL_GAME_LABEL_Y :: LEVEL_GAME_Y + 5   // "Game" sits beside its list
LEVEL_GAME_LABEL_W :: 28
LEVEL_PART_Y :: CONTENT_Y + 20
LEVEL_PART_H :: 16
LEVEL_ROW_H :: 18
// Things: the markers, then the game's items (a group list, the item list and Add), then Surface.
LEVEL_START_Y :: CONTENT_Y + 40
LEVEL_ROOM_Y :: CONTENT_Y + 60
LEVEL_LINKS_Y :: CONTENT_Y + 80          // Jump pad | Teleporter
LEVEL_ITEMS_LABEL_Y :: CONTENT_Y + 104
LEVEL_GROUP_Y :: CONTENT_Y + 116
LEVEL_ITEM_Y :: CONTENT_Y + 136         // the whole width: a game's own names are up to 19 letters
LEVEL_ITEM_ADD_Y :: CONTENT_Y + 156
// Export:
LEVEL_SWITCH_H :: 14                      // the three switches under the game
LEVEL_LOOK_Y :: CONTENT_Y + 38           // Game look: glass as the chosen game shows it
LEVEL_LIGHT_Y :: CONTENT_Y + 53          // Game light: an imported level in its own baked light
LEVEL_PATTERN_Y :: CONTENT_Y + 68        // Pattern per shape: where exported patterns start
LEVEL_FOLDER_Y :: CONTENT_Y + 83
LEVEL_FOLDER_BTN_W :: 62
LEVEL_FOLDER_PATH_Y :: LEVEL_FOLDER_Y + 5   // beside the Folder... button
LEVEL_BAKE_Y :: CONTENT_Y + 104            // Light with odinray (Quake III Arena and OpenArena)
LEVEL_BAKE_H :: 16
LEVEL_EXPORT_Y :: CONTENT_Y + 124
LEVEL_EXPORT_H :: 18
LEVEL_STATUS_Y :: CONTENT_Y + 146
LEVEL_DETAIL_Y :: CONTENT_Y + 156
// Things: the game surface for the selected plain shape, under the items.
LEVEL_SURFACE_Y :: CONTENT_Y + 180
LEVEL_SURFACE_H :: 18
LEVEL_SURFACE_LABEL_Y :: LEVEL_SURFACE_Y + 5
LEVEL_SURFACE_LABEL_W :: 46
LEVEL_SURFACE_LABEL :: "Surface"
LEVEL_PLAY_Y :: CONTENT_Y + 168
LEVEL_PLAY_H :: 18
LEVEL_ENGINE_BTN_W :: 62
LEVEL_ENGINE_PATH_Y :: CONTENT_Y + 188
LEVEL_PLAY_MESSAGE_Y :: CONTENT_Y + 200
LEVEL_FOOT_Y :: LEVEL_PLAY_MESSAGE_Y

// Paint tab rows: the "Painting on" card first, then the colour field, the brush-size buttons
// and the Soft and Opacity sliders, all above PANEL_BOTTOM. The colour swatches are in the tray.
// Surface: Material, Picture and Paint along the top; the chosen part's controls under them.
SURFACE_PART_Y :: CONTENT_Y
SURFACE_PART_H :: 14
SURFACE_Y :: SURFACE_PART_Y + SURFACE_PART_H + 4
PAINT_CARD_Y :: SURFACE_Y
PAINT_CARD_H :: 48
PAINT_FIX_H :: 16          // the card's Make it paintable button, along its bottom
PAINT_COLOR_Y :: PAINT_CARD_Y + PAINT_CARD_H + 4
PAINT_BRUSH_LABEL_Y :: PAINT_COLOR_Y + ui.COLOR_FIELD_H + 2
PAINT_BRUSH_Y :: PAINT_BRUSH_LABEL_Y + ui.GLYPH_H + 2
PAINT_BRUSH_H :: 22
PAINT_BRUSH_GAP :: 2
PAINT_BRUSH_SIZES :: [4]f32{8, 16, 32, 64}   // brush widths in screen pixels
PAINT_SOFT_Y :: PAINT_BRUSH_Y + PAINT_BRUSH_H + 4
PAINT_OPACITY_Y :: PAINT_SOFT_Y + PAINT_ROW_H + 2
PAINT_ROW_H :: 18

// The tray's paint swatches: narrower than stamps, so ten fit beside the helper.
PAINT_SWATCH_COUNT :: 10
PAINT_SWATCH_W :: 28
PAINT_SWATCH_STEP :: 32

// Light tab: a row of three parts (Sun, Sky, Lamps), then the chosen part's rows. Every part
// fits between CONTENT_Y (58) and tray_y(360) = 316.
LIGHT_PART_Y :: CONTENT_Y
LIGHT_PART_H :: 16
LIGHT_PART_NAMES :: [3]string{"Sun", "Sky", "Lamps"}
LIGHT_BODY_Y :: LIGHT_PART_Y + LIGHT_PART_H + 3
SKY_ROW_H :: 16

// Sun: the dome/compass handle, Sun disc, Glow, Sun from here, the sun's colour and Strength.
SKY_DOME_Y :: LIGHT_BODY_Y
SKY_DOME_H :: 46
SKY_SUN_DISC_Y :: SKY_DOME_Y + SKY_DOME_H + 1
SKY_GLOW_Y :: SKY_SUN_DISC_Y + SKY_ROW_H + 1
SKY_FROM_HERE_Y :: SKY_GLOW_Y + SKY_ROW_H + 1
SKY_FROM_HERE_H :: 18
SKY_COLOR_Y :: SKY_FROM_HERE_Y + SKY_FROM_HERE_H + 2
SKY_STRENGTH_Y :: SKY_COLOR_Y + ui.COLOR_FIELD_H + 1
SKY_STRENGTH_H :: 16
SUN_LAST_ROW_END :: SKY_STRENGTH_Y + SKY_STRENGTH_H

// Sky: its picture, the colour overhead and at the horizon, the horizon's glow and the haze. With a
// picture, how it is shown takes the place of the colour overhead.
SKY_PICTURE_Y :: LIGHT_BODY_Y
SKY_PICTURE_H :: 18
SKY_TOP_Y :: SKY_PICTURE_Y + SKY_PICTURE_H + 2
SKY_KIND_Y :: SKY_TOP_Y
SKY_TURN_Y :: SKY_KIND_Y + SKY_ROW_H + 2
SKY_LIGHT_Y :: SKY_TURN_Y + SKY_ROW_H + 1
SKY_SIZE_Y :: SKY_LIGHT_Y + SKY_ROW_H + 1
SKY_KIND_NAMES :: [3]string{"Tiled", "Wide", "6 sides"}
SKY_HORIZON_Y :: SKY_TOP_Y + ui.COLOR_FIELD_H + 2
SKY_HORIZ_Y :: SKY_HORIZON_Y + ui.COLOR_FIELD_H + 2
SKY_HAZE_Y :: SKY_HORIZ_Y + SKY_ROW_H + 1
SKY_LAST_ROW_END :: SKY_HAZE_Y + SKY_ROW_H

// Lamps: the scene's lamps in a list, then the picked lamp's colour, brightness, size and spot.
LAMP_LIST_Y :: LIGHT_BODY_Y
LAMP_LIST_ROWS :: 6
LAMP_LIST_H :: LAMP_LIST_ROWS * ui.ROW_H + 4
LAMP_ROW_H :: 18
LAMP_ROW_STEP :: 19
LAMP_HUE_Y :: LAMP_LIST_Y + LAMP_LIST_H + 3
LAMP_VIVID_Y :: LAMP_HUE_Y + LAMP_ROW_STEP
LAMP_BRIGHT_Y :: LAMP_VIVID_Y + LAMP_ROW_STEP
LAMP_SIZE_Y :: LAMP_BRIGHT_Y + LAMP_ROW_STEP
LAMP_SPOT_Y :: LAMP_SIZE_Y + LAMP_ROW_STEP
LAMPS_LAST_ROW_END :: LAMP_SPOT_Y + LAMP_ROW_H

SKY_SUN_DISC_LABEL :: "Sun disc"
SKY_GLOW_LABEL :: "Glow"
SKY_HORIZ_LABEL :: "Horiz"
SKY_HAZE_LABEL :: "Haze"
SKY_COLOR_LABEL :: "Sun"
SKY_TOP_LABEL :: "Overhead"
SKY_HORIZON_LABEL :: "Horizon"
SKY_STRENGTH_LABEL :: "Strength"
SKY_FROM_HERE_LABEL :: "Sun from here"
LAMPS_NONE_LINE :: "No lamps: Add > Lamp"

// Render tab rows: Draft/Normal/Fine, picture size, exposure, the cartoon look and its bands,
// the outline, and Save picture.
RENDER_ROW_H :: 16
RENDER_ROW_STEP :: 19
RENDER_QUALITY_Y :: CONTENT_Y
RENDER_SIZE_Y :: RENDER_QUALITY_Y + RENDER_ROW_STEP + 2
RENDER_EXPOSURE_Y :: RENDER_SIZE_Y + RENDER_ROW_STEP
RENDER_CEL_Y :: RENDER_EXPOSURE_Y + RENDER_ROW_STEP + 4
RENDER_BANDS_Y :: RENDER_CEL_Y + RENDER_ROW_STEP
RENDER_OUTLINE_Y :: RENDER_BANDS_Y + RENDER_ROW_STEP
RENDER_SAVE_Y :: RENDER_OUTLINE_Y + RENDER_ROW_STEP + 4
RENDER_SAVE_H :: 18
RENDER_FOLDER_Y :: RENDER_SAVE_Y + RENDER_SAVE_H + 2
RENDER_HINT_Y :: RENDER_FOLDER_Y + RENDER_ROW_H + 4
RENDER_LAST_ROW_END :: RENDER_HINT_Y + ui.GLYPH_H
RENDER_LIST_LABEL_W :: 36   // "Size" and "Bands" before their lists
RENDER_SIZE_LABEL :: "Size"
RENDER_BANDS_LABEL :: "Bands"
RENDER_EXPOSURE_LABEL :: "Exposure"
RENDER_EXPOSURE_MIN :: -3   // stops: 0 is normal, +1 twice as bright, -1 half
RENDER_EXPOSURE_MAX :: 5
CEL_LABEL :: "Cartoon look"
OUTLINE_LABEL :: "Outline"
RENDER_SAVE_LABEL :: "Save picture"
RENDER_HINT_LINE :: "Render! (R) traces it"

// Rig tab rows: a scrollable bone list, rename field, toggle row, weight-brush or pose
// controls, and two hint/status lines, all between the tab content start (138) and
// PANEL_BOTTOM. The weight-brush rows and the pose-button rows share the same space.
RIG_LIST_Y :: CONTENT_Y
RIG_LIST_H :: 56
RIG_RENAME_Y :: CONTENT_Y + 58
RIG_RENAME_H :: 18
RIG_TOGGLE_Y :: CONTENT_Y + 78
RIG_TOGGLE_H :: 16
RIG_BTN_H :: 16
RIG_BTN_GAP :: 2

// Weight-brush controls: mode tabs, then Size, Strength and Soft sliders.
RIG_MODE_Y :: CONTENT_Y + 96
RIG_MODE_H :: 22
RIG_SIZE_Y :: CONTENT_Y + 120
RIG_STRENGTH_Y :: CONTENT_Y + 140
RIG_SOFT_Y :: CONTENT_Y + 160
RIG_SLIDER_H :: 18

// Pose controls, shown when Weights is off: Add bone beside Delete, the two resets together,
// then Key beside Delete key, Auto weights, and the Frame slider beside Play.
RIG_ADD_Y :: CONTENT_Y + 96
RIG_RESET_Y :: CONTENT_Y + 114
RIG_KEY_Y :: CONTENT_Y + 132
RIG_AUTO_Y :: CONTENT_Y + 150
RIG_FRAME_Y :: CONTENT_Y + 168
RIG_PLAY_W :: 42   // a toggle: its tick box and "Play"
RIG_HINT_Y :: CONTENT_Y + 188
RIG_STATUS_Y :: CONTENT_Y + 198

// Player controls, shown when Player is on: the Frame slider beside Play, the Move button, a line
// naming the waist, head and hand bones, the height and the front, then Export player.
RIG_PLAYER_FRAME_Y :: CONTENT_Y + 96
RIG_MOVE_Y :: CONTENT_Y + 116
RIG_PARTS_Y :: CONTENT_Y + 135
RIG_HEIGHT_Y :: CONTENT_Y + 145
RIG_FRONT_Y :: CONTENT_Y + 164
RIG_EXPORT_Y :: CONTENT_Y + 181



// All ten hit boxes and their shadows fit even at the minimum width.
tool_rect :: proc(index: int, w := MIN_W) -> ui.Rect {
	if index < 0 || index >= TOOL_COUNT do return {}
	gap := ui.current_look().gap
	row := w - WORKSHOP_GAP
	tools := row * 67 / 100   // the workshops' names are longer
	edge :: proc(i, row, tools: int) -> int {
		return i * tools / TOOL_NODES if i <= TOOL_NODES else tools + (i - TOOL_NODES) * (row - tools) / (TOOL_COUNT - TOOL_NODES)
	}
	shift := WORKSHOP_GAP if index >= TOOL_NODES else 0
	x := edge(index, row, tools) + gap
	return {x + shift, TOOL_Y, edge(index + 1, row, tools) - x - gap, TOOL_BUTTON_H}
}

// The tray's top edge in a window h pixels high.
tray_y :: proc(h: int) -> int { return h - TRAY_H }

// The shelf's width as drawn, open or folded.
shelf_w :: proc(open: bool) -> int { return SHELF_W if open else SHELF_FOLDED_W }

// The part of the window the picture shows through: right of the drawer (or of the tool column
// when the drawer is folded), left of the shelf, between the title bar and the tray (or its strip).
view_rect :: proc(w, h: int, shelf_open: bool, drawer_open := true, tray_open := true) -> ui.Rect {
	x := shelf_w(shelf_open)
	return {x, TOOLS_BOTTOM, max(w - (PANEL_W if drawer_open else 0) - x, 0), max(tray_top(h, tray_open) - TOOLS_BOTTOM, 0)}
}

TRAY_FOLDED_H :: 12   // the folded tray: a strip with the button that brings it back

// The tray's top, open or folded.
tray_top :: proc(h: int, open: bool) -> int { return tray_y(h) if open else h - TRAY_FOLDED_H }

// Three stamps per row in the property panel. Smaller windows use one row of
// colour chips for materials, leaving Own copy and the pattern scale unobstructed.
stamp_rect :: proc(w, h, index, rows: int) -> ui.Rect {
	return {content_x(w) + index%3 * 48, tray_y(h) - (rows-index/3)*37, STAMP_W, STAMP_H}
}

material_rect :: proc(w,h,index: int) -> ui.Rect {
	if tray_y(h) >= 410 do return stamp_rect(w,h,index,3)
	return {content_x(w)+index*16, tray_y(h)-18, 14, 15}
}

swatch_rect :: proc(w,h,index: int) -> ui.Rect {
	return {content_x(w)+index*14, tray_y(h)-30, 12, 26}
}
