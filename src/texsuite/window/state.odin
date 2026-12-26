// SPDX-License-Identifier: GPL-2.0-or-later
// State, layout constants, and shared helpers for the pure application package.
package suitewindow

import "core:slice"
import "core:time"
import "src:texsuite"
import "src:ui"

TITLE :: "Texture suite"

WINDOW_W :: 960
WINDOW_H :: 600

TOP_H :: 30
STATUS_X :: 6
STATUS_Y :: 574
STATUS_W :: 948
STATUS_H :: 24

LEFT_X :: 6
LEFT_Y :: 34
LEFT_W :: 234
LEFT_H :: 536
CENTER_X :: 246
CENTER_Y :: 34
CENTER_W :: 444
CENTER_H :: 536
RIGHT_X :: 696
RIGHT_Y :: 34
RIGHT_W :: 258
RIGHT_H :: 536

CANVAS_X :: 252
CANVAS_Y :: 116
CANVAS_W :: 432
CANVAS_H :: 444

LEFT_INNER_X :: 12
LEFT_INNER_W :: 222
LAYERS_Y :: 58
LAYERS_LIST_H :: 110
LAYER_ROW_H :: 18
ADD_ROW_Y :: 172
LAYER_BUTTONS_ROW_Y :: 196
LAYER_ON_ROW_Y :: 222
BLEND_ROW_Y :: 248
STRENGTH_ROW_Y :: 272
LAYER_CONTROLS_Y :: 294

RIGHT_PREVIEW_Y :: 58
RIGHT_PREVIEW_H :: 228
PREVIEW_TILE :: 48
PREVIEW_SIZE :: 144
PALETTE_PANEL_Y :: 268
PALETTE_GRID_Y :: 292
PALETTE_GRID_H :: 106
PALETTE_COLS :: 8
PALETTE_TILE_W :: 28
PALETTE_TILE_H :: 24
PALETTE_STEP_X :: 30
PALETTE_STEP_Y :: 26
PALETTE_CURRENT_Y :: 402
PALETTE_BUTTONS_Y :: 482
PALETTE_BUTTONS2_Y :: 506
PALETTE_REDUCE_Y :: 530
PALETTE_HINT_Y :: 558

MODAL_X :: 250
MODAL_Y :: 150
MODAL_W :: 460
MODAL_H :: 230
CONFIRM_X :: 260
CONFIRM_Y :: 220
CONFIRM_W :: 440
CONFIRM_H :: 150

EXPORT_BASE_X :: 354
EXPORT_BASE_Y :: 230
EXPORT_BASE_W :: 342
EXPORT_FOLDER_X :: 354
EXPORT_FOLDER_Y :: 260
EXPORT_FOLDER_W :: 230
EXPORT_CHOOSE_X :: 590
EXPORT_CHOOSE_W :: 106
EXPORT_ROW_H :: 22

UNSAVED_MODAL_X :: 250
UNSAVED_MODAL_Y :: 200
UNSAVED_MODAL_W :: 460
UNSAVED_MODAL_H :: 180

NEW_MODAL_X :: 250
NEW_MODAL_Y :: 150
NEW_MODAL_W :: 460
NEW_MODAL_H :: 200
NEW_WIDTH_LABEL_Y :: 180
NEW_WIDTH_ROW_Y :: 194
NEW_HEIGHT_LABEL_Y :: 228
NEW_HEIGHT_ROW_Y :: 242

PAINT_MARK :: "< brush"
PAINT_NOTE_RECT := ui.Rect{512, 88, 172, 22}   // on the zoom row, by the tools

// Exported clickable rects for the window controls (used by tests and layout).
// The row starts after the title and leaves room before the mode tabs.
TOP_NEW_RECT := ui.Rect{88, 4, 48, 22}
TOP_OPEN_RECT := ui.Rect{139, 4, 48, 22}
TOP_SAVE_RECT := ui.Rect{190, 4, 48, 22}
TOP_SAVE_AS_RECT := ui.Rect{241, 4, 70, 22}
TOP_EXPORT_RECT := ui.Rect{314, 4, 66, 22}
TOP_UNDO_RECT := ui.Rect{396, 4, 48, 22}
TOP_REDO_RECT := ui.Rect{447, 4, 48, 22}
TOP_SEED_RECT := ui.Rect{514, 4, 140, 22}

// The buttons under the 3 x 3 preview: what to do with the finished picture.
USE_ON_SELECTED_RECT := ui.Rect{702, 208, 128, 22}
ADD_TO_LIBRARY_RECT := ui.Rect{834, 208, 114, 22}
INTO_PACKAGE_RECT := ui.Rect{702, 234, 246, 22}

UNSAVED_SAVE_RECT := ui.Rect{270, 306, 132, 26}
UNSAVED_DONT_SAVE_RECT := ui.Rect{414, 306, 132, 26}
UNSAVED_CANCEL_RECT := ui.Rect{558, 306, 132, 26}

NEW_SIZES := [7]int{16, 32, 64, 128, 256, 512, 1024}
NEW_SIZE_LABELS := [7]string{"16", "32", "64", "128", "256", "512", "1024"}
NEW_WIDTH_RECTS := size_rects(194)
NEW_HEIGHT_RECTS := size_rects(242)

@(private)
size_rects :: proc "contextless" (y: int) -> (r: [7]ui.Rect) {
	for i in 0 ..< len(r) do r[i] = {264 + i * 62, y, 60, 22}
	return
}

NEW_MODAL_CREATE_RECT := ui.Rect{448, 292, 120, 24}
NEW_MODAL_CANCEL_RECT := ui.Rect{576, 292, 120, 24}

// Mode switch rects (all three modes, right end of the top bar).
TOP_TEXTURE_MODE_RECT := ui.Rect{748, 4, 72, 22}
TOP_ATLAS_MODE_RECT := ui.Rect{824, 4, 64, 22}
TOP_SHADER_MODE_RECT := ui.Rect{892, 4, 56, 22}

// Atlas-mode top bar rects.
ATLAS_TOP_OPEN_RECT := ui.Rect{94, 4, 84, 22}
ATLAS_TOP_SAVE_RECT := ui.Rect{184, 4, 84, 22}
ATLAS_TOP_SAVE_AS_RECT := ui.Rect{274, 4, 78, 22}
ATLAS_TOP_EXPORT_RECT := ui.Rect{358, 4, 104, 22}
ATLAS_TOP_UNDO_RECT := ui.Rect{468, 4, 54, 22}
ATLAS_TOP_REDO_RECT := ui.Rect{528, 4, 54, 22}

// Shader-mode top bar rects.
SHADER_TOP_OPEN_RECT := ui.Rect{94, 4, 90, 22}
SHADER_TOP_SAVE_RECT := ui.Rect{188, 4, 90, 22}
SHADER_TOP_SAVE_AS_RECT := ui.Rect{282, 4, 78, 22}
SHADER_TOP_UNDO_RECT := ui.Rect{364, 4, 54, 22}
SHADER_TOP_REDO_RECT := ui.Rect{422, 4, 54, 22}

// Shader-mode left panel rects.
SHADER_LIST_RECT := ui.Rect{12, 58, 222, 92}
SHADER_ADD_RECT := ui.Rect{12, 154, 108, 20}
SHADER_REMOVE_RECT := ui.Rect{126, 154, 108, 20}
SHADER_NAME_RECT := ui.Rect{12, 190, 222, 20}
SHADER_CULL_RECT := ui.Rect{12, 226, 222, 20}
SHADER_EDITORIMAGE_RECT := ui.Rect{12, 262, 222, 20}
SHADER_PARM_LIST_RECT := ui.Rect{12, 298, 222, 84}
SHADER_PARM_INPUT_RECT := ui.Rect{12, 386, 140, 20}
SHADER_PARM_ADD_RECT := ui.Rect{156, 386, 78, 20}
SHADER_PARM_REMOVE_RECT := ui.Rect{12, 410, 222, 20}
SHADER_LIST_ROW_H :: 16
SHADER_STAGE_ROW_H :: 18
SHADER_TCMOD_ROW_H :: 16

// Shader-mode center preview and stages panel rects.
SHADER_PREVIEW_RECT := ui.Rect{CENTER_X, CENTER_Y, CENTER_W, 300}
SHADER_PREVIEW_IMAGE_RECT := ui.Rect{276, 58, 384, 192}
SHADER_PAUSE_RECT := ui.Rect{276, 264, 80, 22}
SHADER_STAGES_PANEL_RECT := ui.Rect{CENTER_X, 340, CENTER_W, 230}
SHADER_STAGES_LIST_RECT := ui.Rect{252, 364, 432, 168}
SHADER_STAGE_ADD_RECT := ui.Rect{252, 536, 112, 22}
SHADER_STAGE_REMOVE_RECT := ui.Rect{370, 536, 136, 22}
SHADER_STAGE_UP_RECT := ui.Rect{512, 536, 82, 22}
SHADER_STAGE_DOWN_RECT := ui.Rect{600, 536, 84, 22}

// Shader-mode right panel rects: map, blend, generators, and tcMods.
SHADER_MAP_KIND_RECT := ui.Rect{762, 58, 184, 20}
SHADER_MAP_PATH_RECT := ui.Rect{762, 80, 184, 20}
SHADER_MAP_FRAMES_RECT := ui.Rect{762, 80, 116, 20}
SHADER_MAP_FREQ_RECT := ui.Rect{882, 80, 64, 20}
SHADER_BLEND_RECT := ui.Rect{762, 102, 184, 20}
SHADER_BLEND_SRC_RECT := ui.Rect{762, 124, 184, 20}
SHADER_BLEND_DST_RECT := ui.Rect{762, 146, 184, 20}
SHADER_RGBGEN_RECT := ui.Rect{762, 168, 184, 20}
SHADER_RGB_RECT := ui.Rect{762, 190, 58, 20}
SHADER_RGB_G_RECT := ui.Rect{824, 190, 58, 20}
SHADER_RGB_B_RECT := ui.Rect{886, 190, 60, 20}
SHADER_RGB_WAVE_FUNC_RECT := ui.Rect{762, 212, 184, 20}
SHADER_RGB_WAVE_BASE_RECT := ui.Rect{762, 234, 90, 20}
SHADER_RGB_WAVE_AMP_RECT := ui.Rect{856, 234, 90, 20}
SHADER_RGB_WAVE_PHASE_RECT := ui.Rect{762, 256, 90, 20}
SHADER_RGB_WAVE_FREQ_RECT := ui.Rect{856, 256, 90, 20}
SHADER_ALPHAGEN_RECT := ui.Rect{762, 278, 184, 20}
SHADER_ALPHA_RECT := ui.Rect{762, 300, 184, 20}
SHADER_ALPHA_WAVE_FUNC_RECT := ui.Rect{762, 322, 184, 20}
SHADER_ALPHA_WAVE_BASE_RECT := ui.Rect{762, 344, 90, 20}
SHADER_ALPHA_WAVE_AMP_RECT := ui.Rect{856, 344, 90, 20}
SHADER_ALPHA_WAVE_PHASE_RECT := ui.Rect{762, 366, 90, 20}
SHADER_ALPHA_WAVE_FREQ_RECT := ui.Rect{856, 366, 90, 20}
SHADER_ALPHAFUNC_RECT := ui.Rect{762, 388, 184, 20}
SHADER_TCGEN_RECT := ui.Rect{762, 410, 184, 20}
SHADER_TCMOD_LIST_RECT := ui.Rect{762, 432, 184, 40}
SHADER_TCMOD_TYPE_RECT := ui.Rect{762, 476, 82, 20}
SHADER_TCMOD_ADD_RECT := ui.Rect{848, 476, 46, 20}
SHADER_TCMOD_REMOVE_RECT := ui.Rect{898, 476, 48, 20}
SHADER_TCMOD_S_RECT := ui.Rect{762, 498, 90, 20}
SHADER_TCMOD_T_RECT := ui.Rect{856, 498, 90, 20}
SHADER_TCMOD_ANGLE_RECT := ui.Rect{762, 498, 184, 20}
SHADER_TCMOD_STRETCH_FUNC_RECT := ui.Rect{762, 498, 184, 20}
SHADER_TCMOD_BASE_RECT := ui.Rect{762, 520, 90, 20}
SHADER_TCMOD_AMP_RECT := ui.Rect{856, 520, 90, 20}
SHADER_TCMOD_PHASE_RECT := ui.Rect{762, 542, 90, 20}
SHADER_TCMOD_FREQ_RECT := ui.Rect{856, 542, 90, 20}

// Shader-mode names and limits.
SHADER_CULL_NAMES := [5]string{"front", "back", "disable", "twosided", "none"}
SHADER_MAP_KIND_NAMES := [6]string{"Map", "Clampmap", "$lightmap", "$whiteimage", "AnimMap", "Open texture"}
SHADER_BLEND_NAMES := [5]string{"Normal (None)", "add", "filter", "blend", "GL pair"}
SHADER_RGBGEN_NAMES := [11]string{"Identity", "vertex", "exactVertex", "const", "wave", "lightingDiffuse", "entity", "identityLighting", "oneMinusVertex", "oneMinusEntity", "none"}
SHADER_RGBGEN_KINDS := [11]texsuite.Shader_RgbGen_Kind{.Identity, .Vertex, .ExactVertex, .Const, .Wave, .LightingDiffuse, .Entity, .IdentityLighting, .OneMinusVertex, .OneMinusEntity, .None}
SHADER_ALPHAGEN_NAMES := [7]string{"Identity", "vertex", "const", "wave", "portal", "oneMinusVertex", "none"}
SHADER_ALPHAGEN_KINDS := [7]texsuite.Shader_AlphaGen_Kind{.Identity, .Vertex, .Const, .Wave, .Portal, .OneMinusVertex, .None}
SHADER_ALPHAFUNC_NAMES := [4]string{"None", "GT0", "LT128", "GE128"}
SHADER_TCGEN_NAMES := [2]string{"Base", "Environment"}
SHADER_TCMOD_NAMES := [5]string{"scroll", "scale", "rotate", "stretch", "turb"}
SHADER_WAVE_FUNC_NAMES := [6]string{"sin", "triangle", "square", "sawtooth", "inversesawtooth", "noise"}
SHADER_UNDO_LIMIT :: 32
SHADER_PARM_INPUT_CAP :: 128
SHADER_MISSING_CAP :: 512
SHADER_NAME_CAP :: 256
SHADER_FRAMES_CAP :: 2048
SHADER_BLEND_CAP :: 64
SHADER_VALUE_MIN :: -1000.0
SHADER_VALUE_MAX :: 1000.0
SHADER_ANIM_FREQ_MIN :: -1000.0
SHADER_ANIM_FREQ_MAX :: 1000.0
DEFAULT_SHADER_HINT :: "Edit a shader and preview it live."

// Atlas-mode left panel rects.
ATLAS_PICTURES_LIST_RECT := ui.Rect{12, 58, 222, 130}
ATLAS_ROW_H :: 18
ATLAS_LEFT_ADD_RECT := ui.Rect{12, 194, 140, 20}
ATLAS_LEFT_REMOVE_RECT := ui.Rect{156, 194, 78, 20}
ATLAS_SIZE_DROPDOWN_RECT := ui.Rect{12, 236, 222, 20}
ATLAS_PADDING_RECT := ui.Rect{12, 266, 222, 20}

// Atlas-mode canvas area (same region as the texture canvas, inset by a 10 px margin when fitted).
ATLAS_CANVAS_RECT := ui.Rect{CANVAS_X, CANVAS_Y, CANVAS_W, CANVAS_H}
ATLAS_FIT_MARGIN :: 10

// Atlas export and confirmation modal rects.
ATLAS_EXPORT_MODAL_BASE_RECT := ui.Rect{EXPORT_BASE_X, EXPORT_BASE_Y, EXPORT_BASE_W, EXPORT_ROW_H}
ATLAS_EXPORT_MODAL_FOLDER_RECT := ui.Rect{EXPORT_FOLDER_X, EXPORT_FOLDER_Y, EXPORT_FOLDER_W, EXPORT_ROW_H}
ATLAS_EXPORT_MODAL_CHOOSE_RECT := ui.Rect{EXPORT_CHOOSE_X, EXPORT_FOLDER_Y, EXPORT_CHOOSE_W, EXPORT_ROW_H}
ATLAS_EXPORT_MODAL_EXPORT_RECT := ui.Rect{448, 326, 120, 24}
ATLAS_EXPORT_MODAL_CANCEL_RECT := ui.Rect{576, 326, 120, 24}
CONFIRM_REPLACE_RECT := ui.Rect{334, 310, 140, 26}
CONFIRM_CANCEL_RECT := ui.Rect{486, 310, 140, 26}

ATLAS_SIZE_NAMES := [9]string{"Auto", "16", "32", "64", "128", "256", "512", "1024", "2048"}
ATLAS_SIZE_VALUES := [9]int{0, 16, 32, 64, 128, 256, 512, 1024, 2048}
DEFAULT_ATLAS_HINT :: "Add pictures, then export the atlas."
ATLAS_EXPORT_FILE_COUNT :: 3

PATH_CAP :: 1024
STATUS_CAP :: 1152
EXPORT_FOLDER_CAP :: 1024
EXPORT_BASE_CAP :: 64
NAME_CAP :: 128

DEFAULT_HINT :: "Left drag paints, middle or right drag pans, wheel zooms."

// Mode and tool state.
Mode :: enum { Texture, Atlas, Shader }

Tool :: enum { Brush, Eraser, Fill, Pick }

Modal_Kind :: enum {
	None,
	Export,
	Confirm_Replace_Document,
	Confirm_Replace_Palette,
	Confirm_Replace_Export,
	Confirm_Unsaved,
	New_Texture,
	Confirm_Replace_Atlas,
	Confirm_Replace_Atlas_Export,
	Export_Atlas,
	Confirm_Replace_Shader,
}

Pending_Action :: enum {
	None,
	Quit,
	Open,
	New,
	Open_Atlas,
	Open_Shader,
	Open_Picture,
}

Dialog_Kind :: enum {
	None,
	Open_Document,
	Save_Document,
	Load_Palette,
	Save_Palette,
	Export_Folder,
	Add_Pictures,
	Open_Atlas,
	Save_Atlas,
	Atlas_Export_Folder,
	Open_Shader,
	Save_Shader,
}

Input :: struct {
	mouse_x, mouse_y:        f32,
	pressed, released, held: bool,
	drag_x, drag_y:          f32,
	wheel:                   f32,
	other_pressed:           int,
	other_released:          int,
	other_held:              int,
	undo, redo:              bool,
	open, save, save_as:     bool,
	quit, leave:             bool,
	shift, ctrl:             bool,
	text:                    [32]u8,
	text_len:                int,
	backspace, enter, escape: bool,
}

State :: struct {
	// Document and history.
	doc:                 texsuite.Document,
	history:             texsuite.History,
	saved_doc:           texsuite.Document,
	dirty:               bool,
	// File paths (fixed buffers, no heap ownership).
	current_path_buf:    [PATH_CAP]u8,
	current_path_len:    int,
	palette_path_buf:   [PATH_CAP]u8,
	palette_path_len:    int,
	pending_doc_buf:     [PATH_CAP]u8,
	pending_doc_len:     int,
	pending_palette_buf: [PATH_CAP]u8,
	pending_palette_len: int,
	status_buf:          [STATUS_CAP]u8,
	status_len:          int,
	// Selection and tool state.
	selected_layer:      int,
	selected_palette:    int,
	current_colour:      [3]u8,
	tool:                Tool,
	brush_size:          int,
	add_kind:            texsuite.Layer_Kind,
	// View and scrolling.
	zoom:                int,
	pan_x, pan_y:        int,
	layer_scroll:        int,
	palette_scroll:      int,
	// Cached rendered composite and preview tile.
	renderer:            texsuite.Renderer,
	cached:              []u8,   // the renderer's picture
	preview:             []u8,
	cache_valid:         bool,
	// UI contexts.
	ctx:                 ui.Context,
	modal_ctx:           ui.Context,
	drag_undo_active:    bool,
	// Paint stroke and canvas panning.
	stroke_active:       bool,
	stroke_layer:        int,
	stroke_last_x:       int,
	stroke_last_y:       int,
	stroke_erase:        bool,
	pan_drag:            bool,
	pan_last_x:          f32,
	pan_last_y:          f32,
	// Mode and modal state.
	mode:                    Mode,
	modal:                   Modal_Kind,
	pending_action:          Pending_Action,
	unsaved_mode:            Mode,
	quit_requested:          bool,
	texture_kept:            bool, // the host keeps the open texture: it is not asked about
	quit_skip_texture:       bool,
	quit_skip_atlas:         bool,
	quit_skip_shader:        bool,
	new_width_choice:        int,
	new_height_choice:       int,
	// What the host asked for and picks up: see host.odin.
	picture_request:         Picture_Request,
	host_selected:           bool,
	host_changed:            bool,
	picture_version:         u64,
	texture_number:          u64,
	replaced:                texsuite.Document, // the texture open before this one, until the host takes it
	picture_name_buf:        [NAME_CAP]u8,   // the name of a picture the host opened, until it is saved
	picture_name_len:        int,
	pending_picture:         texsuite.Document, // a picture waiting for the answer about unsaved changes
	pending_picture_buf:     [NAME_CAP]u8,
	pending_picture_name_len: int,
	// Atlas document, history, paths, and cached pack.
	atlas:                   texsuite.Atlas,
	saved_atlas:             texsuite.Atlas,
	atlas_history:           texsuite.Atlas_History,
	atlas_dirty:             bool,
	atlas_force_dirty:       bool,
	atlas_path_buf:          [PATH_CAP]u8,
	atlas_path_len:          int,
	pending_atlas_buf:       [PATH_CAP]u8,
	pending_atlas_len:       int,
	selected_picture:        int,
	atlas_scroll:            int,
	atlas_drag_undo_active:  bool,
	atlas_pack:              texsuite.Atlas_Pack,
	atlas_pixels:            []u8,
	atlas_pack_valid:        bool,
	atlas_pack_ok:           bool,
	atlas_fit_message_buf:   [STATUS_CAP]u8,
	atlas_fit_message_len:   int,
	atlas_export_base_buf:   [EXPORT_BASE_CAP]u8,
	atlas_export_base_len:   int,
	atlas_export_folder_buf: [EXPORT_FOLDER_CAP]u8,
	atlas_export_folder_len: int,
	// Shader document, history, paths, selection, and live preview.
	shader_file:             texsuite.Shader_File,
	shader_saved:            texsuite.Shader_File,
	shader_dirty:            bool,
	shader_undo:             [dynamic]texsuite.Shader_File,
	shader_redo:             [dynamic]texsuite.Shader_File,
	shader_path_buf:         [PATH_CAP]u8,
	shader_path_len:         int,
	pending_shader_buf:      [PATH_CAP]u8,
	pending_shader_len:      int,
	selected_shader:         int,
	selected_stage:          int,
	selected_surfaceparm:    int,
	selected_tcmod:          int,
	shader_parm_input_buf:   [SHADER_PARM_INPUT_CAP]u8,
	shader_parm_input_len:   int,
	shader_preview:          texsuite.Shader_Preview,
	shader_name_buf:        [SHADER_NAME_CAP]u8,
	shader_name_len:        int,
	shader_editorimage_buf: [PATH_CAP]u8,
	shader_editorimage_len: int,
	shader_map_path_buf:    [PATH_CAP]u8,
	shader_map_path_len:    int,
	shader_frames_buf:      [SHADER_FRAMES_CAP]u8,
	shader_frames_len:      int,
	shader_blend_src_buf:   [SHADER_BLEND_CAP]u8,
	shader_blend_src_len:   int,
	shader_blend_dst_buf:   [SHADER_BLEND_CAP]u8,
	shader_blend_dst_len:   int,
	shader_edit_field:      int,
	shader_preview_pixels:   []u8,
	shader_preview_panel:    int,
	shader_preview_pixels_panel: int,
	shader_preview_paused:   bool,
	shader_preview_time:     f32,
	shader_preview_last_now: f32,
	shader_preview_dirty:    bool,
	shader_preview_draws:    int,
	shader_open_synced:      bool,
	shader_missing_buf:      [SHADER_MISSING_CAP]u8,
	shader_missing_len:      int,
	shader_drag_undo_active: bool,
	shader_text_undo_active: bool,
	shader_text_edit_id:     int,
	shader_list_scroll:      int,
	shader_parm_scroll:      int,
	shader_stage_scroll:     int,
	shader_tcmod_scroll:     int,
	shader_tcmod_type_choice: int,
	// Export settings and pending export sizes.
	export_base_buf:     [EXPORT_BASE_CAP]u8,
	export_base_len:     int,
	export_folder_buf:   [EXPORT_FOLDER_CAP]u8,
	export_folder_len:   int,
	export_sizes_on:     [6]bool,
	pending_export_sizes: [6]int,
	pending_export_count: int,
	// Native dialog request bookkeeping.
	dialog_serial:       u64,
	dialog_pending:      bool,
	dialog_kind:         Dialog_Kind,
	dialog_default_buf:  [128]u8,
	dialog_default_len:  int,
	native_pending:      bool,
	native_kind:         Dialog_Kind,
}

// Widget ids in the main context. Each id range is kept apart from the ui kit's internal ids.
ID_OPEN :: 101
ID_SAVE :: 102
ID_SAVE_AS :: 103
ID_EXPORT :: 104
ID_UNDO :: 105
ID_REDO :: 106
ID_NEW :: 107
ID_USE_ON_SELECTED :: 108
ID_ADD_TO_LIBRARY :: 109
ID_INTO_PACKAGE :: 113
ID_MODE_TEXTURE :: 110
ID_MODE_ATLAS :: 111
ID_MODE_SHADER :: 112
ID_SEED :: 120
ID_KIND :: 130
ID_ADD_LAYER :: 131
ID_REMOVE_LAYER :: 132
ID_MOVE_UP :: 133
ID_MOVE_DOWN :: 134
ID_LAYER_ON :: 140
ID_BLEND :: 141
ID_STRENGTH :: 142
ID_TOOL_BRUSH :: 150
ID_TOOL_ERASER :: 151
ID_TOOL_FILL :: 152
ID_TOOL_PICK :: 153
ID_BRUSH_SIZE :: 154
ID_ZOOM_OUT :: 155
ID_ZOOM_IN :: 156
ID_ZOOM_FIT :: 157
ID_ATLAS_OPEN :: 161
ID_ATLAS_SAVE :: 162
ID_ATLAS_SAVE_AS :: 163
ID_ATLAS_EXPORT :: 164
ID_ATLAS_UNDO :: 165
ID_ATLAS_REDO :: 166
ID_ATLAS_LEFT_ADD :: 170
ID_ATLAS_REMOVE :: 171
ID_ATLAS_SIZE :: 172
ID_ATLAS_PADDING :: 173
ID_COLOR_A :: 200
ID_COLOR_B :: 210
ID_SCALE :: 230
ID_DETAIL :: 231
ID_CELLS_X :: 232
ID_CELLS_Y :: 233
ID_MORTAR :: 234
ID_VARIATION :: 235
ID_CORROSION_AMOUNT :: 240
ID_CORROSION_SIZE :: 241
ID_CORROSION_ROUGHNESS :: 242
ID_CORROSION_STREAKS :: 243
ID_DETAILS_KIND :: 244
ID_DETAILS_SIZE :: 245
ID_DETAILS_SPACING :: 246
ID_DETAILS_COUNT :: 247
ID_DETAILS_DEPTH :: 248
ID_CURRENT_COLOUR :: 300
ID_PAL_LOAD :: 310
ID_PAL_SAVE :: 311
ID_PAL_ADD :: 312
ID_PAL_REMOVE :: 313
ID_USE_PALETTE :: 314
ID_SHADER_OPEN :: 350
ID_SHADER_SAVE :: 351
ID_SHADER_SAVE_AS :: 352
ID_SHADER_UNDO :: 353
ID_SHADER_REDO :: 354
ID_SHADER_ADD :: 360
ID_SHADER_REMOVE :: 361
ID_SHADER_NAME :: 362
ID_SHADER_CULL :: 363
ID_SHADER_EDITORIMAGE :: 364
ID_SHADER_PARM_INPUT :: 365
ID_SHADER_PARM_ADD :: 366
ID_SHADER_PARM_REMOVE :: 367
ID_SHADER_PAUSE :: 370
ID_SHADER_STAGE_ADD :: 371
ID_SHADER_STAGE_REMOVE :: 372
ID_SHADER_STAGE_UP :: 373
ID_SHADER_STAGE_DOWN :: 374
ID_SHADER_MAP_KIND :: 380
ID_SHADER_MAP_PATH :: 381
ID_SHADER_MAP_FRAMES :: 382
ID_SHADER_MAP_FREQ :: 383
ID_SHADER_BLEND :: 384
ID_SHADER_BLEND_SRC :: 385
ID_SHADER_BLEND_DST :: 386
ID_SHADER_RGBGEN :: 387
ID_SHADER_RGB_R :: 388
ID_SHADER_RGB_G :: 389
ID_SHADER_RGB_B :: 390
ID_SHADER_RGB_WAVE_FUNC :: 391
ID_SHADER_RGB_WAVE_BASE :: 392
ID_SHADER_RGB_WAVE_AMP :: 393
ID_SHADER_RGB_WAVE_PHASE :: 394
ID_SHADER_RGB_WAVE_FREQ :: 395
ID_SHADER_ALPHAGEN :: 396
ID_SHADER_ALPHA :: 397
ID_SHADER_ALPHA_WAVE_FUNC :: 398
ID_SHADER_ALPHA_WAVE_BASE :: 399
ID_SHADER_ALPHA_WAVE_AMP :: 400
ID_SHADER_ALPHA_WAVE_PHASE :: 401
ID_SHADER_ALPHA_WAVE_FREQ :: 402
ID_SHADER_ALPHAFUNC :: 403
ID_SHADER_TCGEN :: 404
ID_SHADER_TCMOD_LIST :: 405
ID_SHADER_TCMOD_TYPE :: 406
ID_SHADER_TCMOD_ADD :: 407
ID_SHADER_TCMOD_REMOVE :: 408
ID_SHADER_TCMOD_S :: 409
ID_SHADER_TCMOD_T :: 410
ID_SHADER_TCMOD_ANGLE :: 411
ID_SHADER_TCMOD_STRETCH_FUNC :: 412
ID_SHADER_TCMOD_BASE :: 413
ID_SHADER_TCMOD_AMP :: 414
ID_SHADER_TCMOD_PHASE :: 415
ID_SHADER_TCMOD_FREQ :: 416
ID_LAYER_TOGGLE_BASE :: 1000

// Widget ids in the modal context.
ID_EXP_SIZE_BASE :: 600
ID_EXP_BASE :: 620
ID_EXP_FOLDER :: 621
ID_EXP_CHOOSE_FOLDER :: 622
ID_EXP_EXPORT :: 623
ID_EXP_CANCEL :: 624
ID_CONFIRM_REPLACE :: 640
ID_CONFIRM_CANCEL :: 641
ID_UNSAVED_SAVE :: 650
ID_UNSAVED_DONT_SAVE :: 651
ID_UNSAVED_CANCEL :: 652
ID_NEW_WIDTH_BASE :: 660
ID_NEW_HEIGHT_BASE :: 670
ID_NEW_CREATE :: 680
ID_NEW_CANCEL :: 681

DEFAULT_PALETTE := [16][3]u8{
	{24, 20, 37},
	{62, 57, 80},
	{112, 104, 128},
	{184, 176, 192},
	{244, 240, 228},
	{255, 255, 255},
	{214, 64, 64},
	{240, 138, 54},
	{244, 208, 80},
	{96, 180, 92},
	{52, 130, 96},
	{64, 150, 190},
	{62, 96, 180},
	{120, 84, 180},
	{196, 96, 160},
	{132, 86, 58},
}

EXPORT_SIZE_VALUES := [6]int{32, 64, 128, 256, 512, 1024}
EXPORT_SIZE_LABELS := [6]string{"32", "64", "128", "256", "512", "1024"}

KIND_NAMES := [9]string{
	"Flat colour",
	"Noise",
	"Bricks",
	"Tiles",
	"Grime",
	"Edge wear",
	"Corrosion",
	"Details",
	"Painted pixels",
}

DETAIL_KIND_NAMES := [4]string{
	"Rivets/bolts",
	"Scratches",
	"Cracks",
	"Panel lines",
}

BLEND_NAMES := [5]string{"Normal", "Multiply", "Screen", "Overlay", "Add"}

// ---------------------------------------------------------------------------
// Small byte and string helpers.

copy_text :: proc(dst: []u8, text: string) -> int {
	n := min(len(text), len(dst))
	for i in 0 ..< n do dst[i] = text[i]
	return n
}

buf_string :: proc(buf: []u8, n: int) -> string {
	if n <= 0 do return ""
	nn := min(n, len(buf))
	return string(buf[:nn])
}

base_name :: proc(path: string) -> string {
	i := len(path)
	for i > 0 {
		b := path[i - 1]
		if b == '/' || b == '\\' do break
		i -= 1
	}
	return path[i:]
}

set_status :: proc(s: ^State, text: string) {
	s.status_len = copy_text(s.status_buf[:], text)
}

message_or :: proc(text, fallback: string) -> string {
	if text != "" do return text
	return fallback
}

status_string :: proc(s: ^State) -> string {
	return buf_string(s.status_buf[:], s.status_len)
}

current_path_string :: proc(s: ^State) -> string {
	return buf_string(s.current_path_buf[:], s.current_path_len)
}

palette_path_string :: proc(s: ^State) -> string {
	return buf_string(s.palette_path_buf[:], s.palette_path_len)
}

export_base_string :: proc(s: ^State) -> string {
	return buf_string(s.export_base_buf[:], s.export_base_len)
}

export_folder_string :: proc(s: ^State) -> string {
	return buf_string(s.export_folder_buf[:], s.export_folder_len)
}

atlas_path_string :: proc(s: ^State) -> string {
	return buf_string(s.atlas_path_buf[:], s.atlas_path_len)
}

atlas_export_base_string :: proc(s: ^State) -> string {
	return buf_string(s.atlas_export_base_buf[:], s.atlas_export_base_len)
}

atlas_export_folder_string :: proc(s: ^State) -> string {
	return buf_string(s.atlas_export_folder_buf[:], s.atlas_export_folder_len)
}

atlas_fit_message_string :: proc(s: ^State) -> string {
	return buf_string(s.atlas_fit_message_buf[:], s.atlas_fit_message_len)
}

set_atlas_fit_message :: proc(s: ^State, text: string) {
	s.atlas_fit_message_len = copy_text(s.atlas_fit_message_buf[:], text)
}

shader_path_string :: proc(s: ^State) -> string {
	return buf_string(s.shader_path_buf[:], s.shader_path_len)
}

shader_missing_string :: proc(s: ^State) -> string {
	return buf_string(s.shader_missing_buf[:], s.shader_missing_len)
}

layer_display_name :: proc(kind: texsuite.Layer_Kind) -> string {
	switch kind {
	case .Flat:      return "Flat colour"
	case .Noise:     return "Noise"
	case .Bricks:    return "Bricks"
	case .Tiles:     return "Tiles"
	case .Grime:     return "Grime"
	case .Edge_Wear: return "Edge wear"
	case .Corrosion: return "Corrosion"
	case .Details:   return "Details"
	case .Paint:     return "Painted pixels"
	}
	return "Layer"
}

palette_index_of :: proc(s: ^State, colour: [3]u8) -> int {
	for entry, i in s.doc.palette {
		if entry == colour do return i
	}
	return -1
}

// ---------------------------------------------------------------------------
// Colour conversion: core colours are byte-ratio values; the ui colour fields work in
// linear light and show sRGB, so these helpers keep the picker and the picture matching.

core_colour_to_linear :: proc(c: texsuite.Colour) -> [3]f32 {
	return {ui.linear_from_srgb(c[0]), ui.linear_from_srgb(c[1]), ui.linear_from_srgb(c[2])}
}

linear_to_core_colour :: proc(c: [3]f32) -> texsuite.Colour {
	return {ui.srgb_from_linear(c[0]), ui.srgb_from_linear(c[1]), ui.srgb_from_linear(c[2])}
}

bytes_colour_to_linear :: proc(c: [3]u8) -> [3]f32 {
	return {
		ui.linear_from_srgb(f32(c[0]) / 255.0),
		ui.linear_from_srgb(f32(c[1]) / 255.0),
		ui.linear_from_srgb(f32(c[2]) / 255.0),
	}
}

linear_to_bytes_colour :: proc(c: [3]f32) -> [3]u8 {
	return {u8(ui.linear_to_srgb8(c[0])), u8(ui.linear_to_srgb8(c[1])), u8(ui.linear_to_srgb8(c[2]))}
}

rgb_u32 :: proc(c: [3]u8) -> u32 {
	return u32(c[0]) << 16 | u32(c[1]) << 8 | u32(c[2])
}

// ---------------------------------------------------------------------------
// Document and view helpers.

doc_equal :: proc(a, b: ^texsuite.Document) -> bool {
	if a.width != b.width || a.height != b.height || a.seed != b.seed || a.use_palette != b.use_palette || a.see_through != b.see_through do return false
	if len(a.palette) != len(b.palette) do return false
	for i in 0 ..< len(a.palette) do if a.palette[i] != b.palette[i] do return false
	if len(a.layers) != len(b.layers) do return false
	for i in 0 ..< len(a.layers) {
		la, lb := a.layers[i], b.layers[i]
		if la.kind != lb.kind || la.on != lb.on || la.strength != lb.strength || la.blend != lb.blend do return false
		if la.color_a != lb.color_a || la.color_b != lb.color_b do return false
		if la.scale != lb.scale || la.detail != lb.detail do return false
		if la.cells_x != lb.cells_x || la.cells_y != lb.cells_y do return false
		if la.mortar != lb.mortar || la.variation != lb.variation do return false
		if la.corrosion_amount != lb.corrosion_amount || la.corrosion_size != lb.corrosion_size do return false
		if la.corrosion_roughness != lb.corrosion_roughness || la.corrosion_streaks != lb.corrosion_streaks do return false
		if la.detail_kind != lb.detail_kind || la.detail_size != lb.detail_size do return false
		if la.detail_spacing != lb.detail_spacing || la.detail_count != lb.detail_count do return false
		if la.detail_depth != lb.detail_depth do return false
		if la.seed_offset != lb.seed_offset do return false
		if !slice.equal(la.pixels, lb.pixels) do return false
	}
	return true
}

// The zoom is a whole number of screen pixels to one of the texture, or below 1x, as a negative
// number, of texture pixels to one of the screen: -2 is 1/2, -4 is 1/4.
MAX_ZOOM :: 16

zoom_step :: proc(zoom: int, larger: bool) -> int {
	if larger do return zoom / 2 if zoom < -2 else 1 if zoom < 0 else min(zoom + 1, MAX_ZOOM)
	return -4 if zoom < 0 else -2 if zoom == 1 else zoom - 1
}

fit_zoom :: proc(doc_w, doc_h: int) -> int {
	if doc_w <= 0 || doc_h <= 0 do return 1
	if z := min(CANVAS_W / doc_w, CANVAS_H / doc_h); z >= 1 do return min(z, MAX_ZOOM)
	return -2 if doc_w <= CANVAS_W * 2 && doc_h <= CANVAS_H * 2 else -4
}

// How long a side of the texture is on the screen.
zoomed :: proc(size, zoom: int) -> int {
	return size * zoom if zoom > 0 else (size - zoom - 1) / -zoom
}

// The texture pixel shown at a place on the screen, counted from the texture's edge. Below 1x it is
// the middle one of those shown there. Places beside the texture go on counting: painting wraps.
canvas_pixel :: proc(at, size, zoom: int) -> int {
	if zoom > 0 do return floor_div(at, zoom)
	px := at * -zoom - zoom / 2
	return min(px, size - 1) if at >= 0 && at < zoomed(size, zoom) else px
}

fit_view :: proc(s: ^State) {
	s.zoom = fit_zoom(s.doc.width, s.doc.height)
	s.pan_x = 0
	s.pan_y = 0
}

canvas_origin :: proc(s: ^State) -> (ox, oy: int) {
	ox = CANVAS_X + (CANVAS_W - zoomed(s.doc.width, s.zoom)) / 2 + s.pan_x
	oy = CANVAS_Y + (CANVAS_H - zoomed(s.doc.height, s.zoom)) / 2 + s.pan_y
	return
}

floor_div :: proc(a, b: int) -> int {
	if b <= 0 do return 0
	q := a / b
	if a < 0 && a % b != 0 do q -= 1
	return q
}

invalidate_cache :: proc(s: ^State) {
	s.cache_valid = false
	s.shader_open_synced = false
	s.shader_preview_dirty = true
}

doc_changed :: proc(s: ^State) {
	s.cache_valid = false
	s.shader_open_synced = false
	s.shader_preview_dirty = true
	s.dirty = true
}

// A larger picture is redrawn a part each frame, so that the window keeps answering: what does not
// fit goes on in the next frame, with the settings as they are then.
DRAW_WHOLE_PIXELS :: 256 * 256
DRAW_BUDGET :: 15 * time.Millisecond

draws_whole :: proc(s: ^State) -> bool {
	return s.doc.width * s.doc.height <= DRAW_WHOLE_PIXELS
}

// Finishes the picture, however long it takes.
ensure_cache :: proc(s: ^State) {
	update_cache(s, 0)
}

// Goes on with the picture for one frame; says whether it is finished.
draw_cache :: proc(s: ^State) -> bool {
	update_cache(s, 0 if draws_whole(s) else DRAW_BUDGET)
	return s.cache_valid
}

@(private)
update_cache :: proc(s: ^State, budget: time.Duration) {
	if s.cache_valid || s.doc.width < 1 || s.doc.height < 1 do return
	s.cache_valid = texsuite.render_update(&s.renderer, &s.doc, s.doc.width, s.doc.height, budget)
	s.cached = s.renderer.out
	if s.cache_valid && s.renderer.changed {
		s.renderer.changed = false
		s.picture_version += 1
	}
	delete(s.preview)
	s.preview = nil
	if tile, ok := texsuite.resample_nearest(s.cached, s.doc.width, s.doc.height, PREVIEW_TILE, PREVIEW_TILE); ok {
		s.preview = tile
	}
}

invalidate_atlas_pack :: proc(s: ^State) {
	if s.atlas_pack_valid {
		texsuite.atlas_pack_destroy(&s.atlas_pack)
	}
	s.atlas_pack = {}
	if s.atlas_pixels != nil {
		delete(s.atlas_pixels)
		s.atlas_pixels = nil
	}
	s.atlas_pack_valid = false
	s.atlas_pack_ok = false
	s.atlas_fit_message_len = 0
}

ensure_atlas_cache :: proc(s: ^State) {
	if s.atlas_pack_valid do return
	if len(s.atlas.pictures) == 0 {
		s.atlas_pack = {}
		s.atlas_pack_ok = false
		set_atlas_fit_message(s, "Add pictures to make an atlas.")
		s.atlas_pack_valid = true
		return
	}
	pack, ok, msg := texsuite.atlas_pack(&s.atlas)
	s.atlas_pack = pack
	s.atlas_pack_ok = ok
	if ok {
		s.atlas_pixels = texsuite.atlas_render_with_pack(&s.atlas, &s.atlas_pack)
		if s.atlas_pixels == nil {
			s.atlas_pack_ok = false
			set_atlas_fit_message(s, "Could not render the atlas.")
		}
	} else {
		set_atlas_fit_message(s, message_or(msg, "Could not pack the atlas."))
	}
	s.atlas_pack_valid = true
}

update_atlas_dirty :: proc(s: ^State) {
	s.atlas_dirty = s.atlas_force_dirty || !texsuite.atlas_equal(&s.atlas, &s.saved_atlas)
}

atlas_doc_changed :: proc(s: ^State) {
	invalidate_atlas_pack(s)
	update_atlas_dirty(s)
}

// ---------------------------------------------------------------------------
// UI interaction state helpers.

reset_ctx_interaction :: proc(c: ^ui.Context) {
	ui.clear_number_focus(c)
	c.focus_id = 0
	c.text_fresh = false
	c.picker = {}
	c.open_id = 0
	c.overlay = {}
	c.active = 0
	c.pending_id = 0
	c.pending_choice = 0
	c.list_row = 0
	c.number_pressed = 0
	c.number_focus = false
	c.number_len = 0
	c.number_fresh = false
	c.text_start_len = 0
	c.click_taken = false
	c.opened = false
	c.over_text = false
	c.tooltip_rect = {}
	c.tooltip_text = ""
	c.tooltip_seen = false
}

open_modal :: proc(s: ^State, kind: Modal_Kind) {
	s.modal = kind
	s.stroke_active = false
	s.pan_drag = false
	s.drag_undo_active = false
	s.shader_drag_undo_active = false
	s.shader_text_undo_active = false
	s.shader_text_edit_id = 0
	s.ctx.modal = true
	s.ctx.modal_all = true
	reset_ctx_interaction(&s.ctx)
	reset_ctx_interaction(&s.modal_ctx)
}

close_modal :: proc(s: ^State) {
	s.modal = .None
	s.ctx.modal = false
	s.ctx.modal_all = false
	reset_ctx_interaction(&s.modal_ctx)
}

select_layer_index :: proc(s: ^State, ctx: ^ui.Context, idx: int) {
	if idx < 0 || idx >= len(s.doc.layers) do return
	if s.selected_layer == idx do return
	s.selected_layer = idx
	ui.clear_number_focus(ctx)
	ctx.focus_id = 0
	ctx.text_fresh = false
	ctx.picker = {}
}

// ---------------------------------------------------------------------------
// Dialog request API for the main loop.

dialog_request :: proc(s: ^State) -> (kind: Dialog_Kind, default_name: string, serial: u64) {
	if !s.dialog_pending do return .None, "", s.dialog_serial
	return s.dialog_kind, buf_string(s.dialog_default_buf[:], s.dialog_default_len), s.dialog_serial
}

// The main loop calls this after handling a request, before asking the platform for the dialog.
dialog_request_ack :: proc(s: ^State, serial: u64) -> bool {
	if !s.dialog_pending || s.dialog_serial != serial do return false
	s.dialog_pending = false
	s.native_pending = true
	s.native_kind = s.dialog_kind
	return true
}

request_dialog :: proc(s: ^State, kind: Dialog_Kind, default_name := "") {
	if kind == .None do return
	if s.dialog_pending || s.native_pending do return
	s.dialog_serial += 1
	s.dialog_pending = true
	s.dialog_kind = kind
	s.dialog_default_len = copy_text(s.dialog_default_buf[:], default_name)
}

typing :: proc(s: ^State) -> bool {
	return s.ctx.focus_id != 0 || ui.color_picker_open(&s.ctx) ||
	       s.modal_ctx.focus_id != 0 || ui.color_picker_open(&s.modal_ctx)
}

// ---------------------------------------------------------------------------
// Lifecycle.

state_init :: proc() -> State {
	s: State
	s.doc = texsuite.doc_init(texsuite.DEFAULT_TEXTURE_SIZE, texsuite.DEFAULT_TEXTURE_SIZE, 1)
	_ = texsuite.doc_add_layer(&s.doc, .Flat)
	_ = texsuite.doc_add_layer(&s.doc, .Bricks)
	_ = texsuite.doc_add_layer(&s.doc, .Grime)
	_ = texsuite.doc_add_layer(&s.doc, .Edge_Wear)
	s.doc.palette = make([dynamic][3]u8, 0, len(DEFAULT_PALETTE))
	for colour in DEFAULT_PALETTE do append(&s.doc.palette, colour)
	s.doc.use_palette = false
	s.history = texsuite.history_init()
	s.saved_doc = texsuite.doc_clone(&s.doc)
	s.dirty = false
	s.selected_layer = len(s.doc.layers) - 1
	s.selected_palette = 6
	s.current_colour = DEFAULT_PALETTE[6]
	s.tool = .Brush
	s.brush_size = 4
	s.add_kind = .Noise
	s.zoom = fit_zoom(s.doc.width, s.doc.height)
	s.pan_x, s.pan_y = 0, 0
	s.export_base_len = copy_text(s.export_base_buf[:], "texture")
	s.export_folder_len = copy_text(s.export_folder_buf[:], "exports")
	s.export_sizes_on = [6]bool{false, true, true, false, false, false}
	s.ctx = ui.Context{}
	s.modal_ctx = ui.Context{}
	s.new_width_choice = texsuite.DEFAULT_TEXTURE_SIZE
	s.new_height_choice = texsuite.DEFAULT_TEXTURE_SIZE
	s.pending_action = .None
	s.unsaved_mode = .Texture
	s.quit_requested = false
	s.quit_skip_texture = false
	s.quit_skip_atlas = false
	s.quit_skip_shader = false
	s.mode = .Texture
	s.atlas = texsuite.atlas_init()
	s.saved_atlas = texsuite.atlas_clone(&s.atlas)
	s.atlas_history = texsuite.atlas_history_init()
	s.atlas_dirty = false
	s.atlas_force_dirty = false
	s.atlas_path_len = 0
	s.pending_atlas_len = 0
	s.selected_picture = -1
	s.atlas_scroll = 0
	s.atlas_drag_undo_active = false
	s.atlas_pack_valid = false
	s.atlas_pack_ok = false
	s.atlas_fit_message_len = 0
	s.atlas_export_base_len = copy_text(s.atlas_export_base_buf[:], "atlas")
	s.atlas_export_folder_len = copy_text(s.atlas_export_folder_buf[:], "exports")
	s.shader_file = {}
	_ = texsuite.shader_file_add_shader(&s.shader_file)
	block := texsuite.shader_file_shader_at(&s.shader_file, 0)
	if block != nil { _ = texsuite.shader_block_add_stage(block) }
	s.shader_saved = texsuite.shader_file_clone(&s.shader_file)
	s.shader_dirty = false
	s.shader_undo = make([dynamic]texsuite.Shader_File)
	s.shader_redo = make([dynamic]texsuite.Shader_File)
	s.shader_path_len = 0
	s.pending_shader_len = 0
	s.selected_shader = 0
	s.selected_stage = 0
	s.selected_surfaceparm = -1
	s.selected_tcmod = -1
	s.shader_parm_input_len = 0
	s.shader_name_len = 0
	s.shader_editorimage_len = 0
	s.shader_map_path_len = 0
	s.shader_frames_len = 0
	s.shader_blend_src_len = 0
	s.shader_blend_dst_len = 0
	s.shader_edit_field = 0
	texsuite.shader_preview_init(&s.shader_preview, nil, 0, 0, "")
	s.shader_preview_pixels = nil
	s.shader_preview_panel = 192
	s.shader_preview_pixels_panel = 0
	s.shader_preview_paused = false
	s.shader_preview_time = 0
	s.shader_preview_last_now = 0
	s.shader_preview_dirty = true
	s.shader_preview_draws = 0
	s.shader_open_synced = false
	s.shader_missing_len = 0
	s.shader_drag_undo_active = false
	s.shader_text_undo_active = false
	s.shader_text_edit_id = 0
	s.shader_list_scroll = 0
	s.shader_parm_scroll = 0
	s.shader_stage_scroll = 0
	s.shader_tcmod_scroll = 0
	s.shader_tcmod_type_choice = 0
	s.status_len = 0
	shader_sync_text_field_buffers(&s)
	return s
}

state_destroy :: proc(s: ^State) {
	if s == nil do return
	texsuite.doc_destroy(&s.doc)
	texsuite.history_destroy(&s.history)
	texsuite.doc_destroy(&s.saved_doc)
	texsuite.doc_destroy(&s.pending_picture)
	texsuite.doc_destroy(&s.replaced)
	texsuite.renderer_destroy(&s.renderer)
	if s.preview != nil do delete(s.preview)
	s.cached = nil
	s.preview = nil
	texsuite.atlas_destroy(&s.atlas)
	texsuite.atlas_destroy(&s.saved_atlas)
	texsuite.atlas_history_destroy(&s.atlas_history)
	if s.atlas_pixels != nil {
		delete(s.atlas_pixels)
		s.atlas_pixels = nil
	}
	if s.atlas_pack_valid {
		texsuite.atlas_pack_destroy(&s.atlas_pack)
	}
	s.atlas_pack = {}
	texsuite.shader_file_destroy(&s.shader_file)
	texsuite.shader_file_destroy(&s.shader_saved)
	for i in 0 ..< len(s.shader_undo) {
		texsuite.shader_file_destroy(&s.shader_undo[i])
	}
	delete(s.shader_undo)
	s.shader_undo = nil
	for i in 0 ..< len(s.shader_redo) {
		texsuite.shader_file_destroy(&s.shader_redo[i])
	}
	delete(s.shader_redo)
	s.shader_redo = nil
	texsuite.shader_preview_destroy(&s.shader_preview)
	if s.shader_preview_pixels != nil {
		delete(s.shader_preview_pixels)
		s.shader_preview_pixels = nil
	}
	s^ = State{}
}
