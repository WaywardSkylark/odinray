// SPDX-License-Identifier: GPL-2.0-or-later
// Vertical layout of the edit-mode panel. Keeping these in one place lets the panel and its
// layout test agree that the hint line never touches the first tool row.
package editlayout

import "src:panellayout"

// Rows sit at the same offsets below the drawer's content row as they did below the old panel tabs.
DY :: panellayout.CONTENT_Y - 138

HINT_Y :: DY + 188
PICK_HINT_Y :: DY + 164
PICK_FIELDS_Y :: DY + 176
PICK_FIELDS_H :: 18
FIELD_W :: 46
FIELD_GAP :: 2
ROW_Y :: [7]int{DY + 204, DY + 224, DY + 244, DY + 264, DY + 288, DY + 308, DY + 328}
ROW_H :: 18
PANEL_BOTTOM :: panellayout.PANEL_BOTTOM

LOOK_W :: 60   // "Focus" (F): "Look at it" left X-ray too narrow for its tick and name
XRAY_W :: 48
DONE_W :: 30
BUTTON_GAP :: 2
