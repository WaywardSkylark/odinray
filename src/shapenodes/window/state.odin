// SPDX-License-Identifier: GPL-2.0-or-later
// The Shape nodes window: its state, layout and shared helpers. No system calls for windows here.
package shapewindow

import "src:shapenodes"
import "src:ui"
import "core:strings"
import clock "core:time"

WINDOW_W :: 1120
WINDOW_H :: 720

TOP_H :: 34
STATUS_X :: 6
STATUS_Y :: 690
STATUS_W :: 1108
STATUS_H :: 24

CANVAS_X :: 6
CANVAS_Y :: 36
CANVAS_W :: 772
CANVAS_H :: 650

RIGHT_X :: 784
RIGHT_Y :: 36
RIGHT_W :: 330
RIGHT_H :: 650

SEARCH_PANEL_Y :: RIGHT_Y
SEARCH_PANEL_H :: 214
SEARCH_FIELD_X :: RIGHT_X + 8
SEARCH_FIELD_Y :: RIGHT_Y + 28
SEARCH_FIELD_W :: RIGHT_W - 16
SEARCH_FIELD_H :: 22
SEARCH_LIST_X :: RIGHT_X + 8
SEARCH_LIST_Y :: RIGHT_Y + 56
SEARCH_LIST_W :: RIGHT_W - 16
SEARCH_LIST_H :: 154
SEARCH_ROW_H :: 30
SEARCH_VISIBLE_ROWS :: 5
SEARCH_SCROLLBAR_W :: 10
SEARCH_SCROLLBAR_MIN_THUMB_H :: 12
SEARCH_SCROLLBAR_X :: SEARCH_LIST_X + SEARCH_LIST_W - 2 - SEARCH_SCROLLBAR_W
SEARCH_SCROLLBAR_Y :: SEARCH_LIST_Y + 2
SEARCH_SCROLLBAR_H :: SEARCH_LIST_H - 4
SEARCH_ROW_X :: SEARCH_LIST_X + 2
SEARCH_ROW_W :: SEARCH_SCROLLBAR_X - 2 - SEARCH_ROW_X

SETTINGS_PANEL_Y :: RIGHT_Y + 220
SETTINGS_INNER_X :: RIGHT_X + 10
SETTINGS_INNER_W :: RIGHT_W - 20
SETTINGS_TITLE_Y :: SETTINGS_PANEL_Y + 30
SETTINGS_DESC_Y :: SETTINGS_PANEL_Y + 44
SETTINGS_DESC_LINE_H :: 10
PARAM_ROW_H :: 24
PARAM_LABEL_W :: 120
PARAM_CONTROL_X :: SETTINGS_INNER_X + PARAM_LABEL_W
PARAM_CONTROL_W :: SETTINGS_INNER_W - PARAM_LABEL_W
INPUT_NAME_W :: 62   // where the program's number fields put the value
INPUT_CELLS_X :: SETTINGS_INNER_X + 62
INPUT_CELL_W :: (SETTINGS_INNER_W - 62) / 3
TEXT_PARAM_LABEL_H :: 18   // the Random button is beside the label
RANDOM_BUTTON_W :: 50
TEXT_PARAM_BOX_PAD_X :: 4
TEXT_PARAM_BOX_PAD_Y :: 3
TEXT_PARAM_LINE_H :: 10
TEXT_PARAM_VISIBLE_LINES :: 6
TEXT_PARAM_BOX_H :: TEXT_PARAM_VISIBLE_LINES * TEXT_PARAM_LINE_H + TEXT_PARAM_BOX_PAD_Y * 2
TEXT_PARAM_GAP :: 4
TEXT_PARAM_ROW_H :: TEXT_PARAM_LABEL_H + TEXT_PARAM_BOX_H + TEXT_PARAM_GAP

LEGEND_PANEL_H :: 96
LEGEND_PANEL_Y :: RIGHT_Y + RIGHT_H - LEGEND_PANEL_H
SETTINGS_PANEL_H :: LEGEND_PANEL_Y - 4 - SETTINGS_PANEL_Y

DELETE_NODE_RECT := ui.Rect{RIGHT_X + 10, SETTINGS_PANEL_Y + SETTINGS_PANEL_H - 32, 150, 22}
SAVE_SHAPE_RECT := ui.Rect{RIGHT_X + 10 + 150 + 8, DELETE_NODE_RECT.y, SETTINGS_INNER_W - 150 - 8, 22}

// With nothing selected, Settings shows the graph's own: its sliders, texture and moment.
FRONT_SLIDERS :: 6
FRONT_SLIDER_Y :: SETTINGS_PANEL_Y + 46
TEXTURE_RECT := ui.Rect{RIGHT_X + 10, SETTINGS_PANEL_Y + 200, 100, 22}
NO_TEXTURE_RECT := ui.Rect{RIGHT_X + 116, SETTINGS_PANEL_Y + 200, 60, 22}
MOMENT_RECT := ui.Rect{RIGHT_X + 10, SETTINGS_PANEL_Y + 284, 180, 20}
MOMENT_NOW_RECT := ui.Rect{RIGHT_X + 196, SETTINGS_PANEL_Y + 283, 124, 22}

front_slider_rect :: proc(index: int) -> ui.Rect {
	return ui.Rect{SETTINGS_INNER_X, FRONT_SLIDER_Y + index * 22, SETTINGS_INNER_W, 20}
}

TOP_NEW_RECT := ui.Rect{96, 6, 52, 22}
TOP_OPEN_RECT := ui.Rect{152, 6, 52, 22}
TOP_SAVE_RECT := ui.Rect{208, 6, 52, 22}
TOP_SAVE_AS_RECT := ui.Rect{264, 6, 78, 22}
TOP_UNDO_RECT := ui.Rect{352, 6, 58, 22}
TOP_REDO_RECT := ui.Rect{414, 6, 58, 22}
TOP_DELETE_RECT := ui.Rect{476, 6, 74, 22}
TOP_PLAY_RECT := ui.Rect{560, 6, 64, 22}
TOP_UPDATE_RECT := ui.Rect{850, 6, 126, 22}
TOP_ADD_RECT := ui.Rect{984, 6, 128, 22}

SEARCH_FIELD_RECT := ui.Rect{SEARCH_FIELD_X, SEARCH_FIELD_Y, SEARCH_FIELD_W, SEARCH_FIELD_H}
SEARCH_LIST_RECT := ui.Rect{SEARCH_LIST_X, SEARCH_LIST_Y, SEARCH_LIST_W, SEARCH_LIST_H}
SEARCH_RESULT_0_RECT := ui.Rect{SEARCH_ROW_X, SEARCH_LIST_Y + 2, SEARCH_ROW_W, SEARCH_ROW_H - 2}

search_row_rect :: proc(index: int) -> ui.Rect {
	return ui.Rect{SEARCH_ROW_X, SEARCH_LIST_Y + 2 + index * SEARCH_ROW_H, SEARCH_ROW_W, SEARCH_ROW_H - 2}
}

search_result_rect :: proc(index: int) -> ui.Rect {
	return search_row_rect(index)
}

// The number of search result rows visible in the list at once.
search_visible_rows :: proc() -> int {
	return max(1, (SEARCH_LIST_H - 2) / SEARCH_ROW_H)
}

// The largest useful search_scroll value for a match count.
search_max_scroll :: proc(match_count: int) -> int {
	return max(0, match_count - search_visible_rows())
}

// The full scrollbar track at the right of the search result list.
search_scrollbar_track_rect :: proc() -> ui.Rect {
	return ui.Rect{SEARCH_SCROLLBAR_X, SEARCH_SCROLLBAR_Y, SEARCH_SCROLLBAR_W, SEARCH_SCROLLBAR_H}
}

search_scrollbar_rect :: proc() -> ui.Rect {
	return search_scrollbar_track_rect()
}

// The scrollbar thumb for the current scroll state and match count.
search_scrollbar_thumb_rect :: proc(s: ^State, match_count: int) -> ui.Rect {
	track := search_scrollbar_track_rect()
	visible := search_visible_rows()
	if match_count <= visible do return track
	thumb_h := max(SEARCH_SCROLLBAR_MIN_THUMB_H, int(f64(track.h) * f64(visible) / f64(match_count)))
	thumb_h = min(thumb_h, track.h)
	max_scroll := match_count - visible
	scroll := clamp(s.search_scroll, 0, max_scroll)
	travel := track.h - thumb_h
	thumb_y := track.y + int(f64(travel) * f64(scroll) / f64(max_scroll))
	return ui.Rect{track.x, thumb_y, track.w, thumb_h}
}

SETTINGS_PANEL_RECT := ui.Rect{RIGHT_X, SETTINGS_PANEL_Y, RIGHT_W, SETTINGS_PANEL_H}
LEGEND_PANEL_RECT := ui.Rect{RIGHT_X, LEGEND_PANEL_Y, RIGHT_W, LEGEND_PANEL_H}
CANVAS_RECT := ui.Rect{CANVAS_X, CANVAS_Y, CANVAS_W, CANVAS_H}

UNSAVED_MODAL_X :: 330
UNSAVED_MODAL_Y :: 270
UNSAVED_MODAL_W :: 460
UNSAVED_MODAL_H :: 180

UNSAVED_SAVE_RECT := ui.Rect{350, 380, 132, 26}
UNSAVED_DONT_SAVE_RECT := ui.Rect{494, 380, 132, 26}
UNSAVED_CANCEL_RECT := ui.Rect{638, 380, 132, 26}

REPLACE_YES_RECT := ui.Rect{422, 380, 132, 26}
REPLACE_CANCEL_RECT := ui.Rect{566, 380, 132, 26}

PATH_CAP :: shapenodes.MAX_PATH_CHARS
NAME_CAP :: 128
STATUS_CAP :: 512
SEARCH_CAP :: 256
TEXT_PARAM_CAP :: 2048
EDIT_NAME_CAP :: 128
DIALOG_DEFAULT_CAP :: 128

DEFAULT_HINT :: "Drag from an output dot to an input dot to connect. Wheel zooms."

MIN_ZOOM :: 0.25
MAX_ZOOM :: 3.0

LIVE_MIN_STEP :: 1.0 / 30.0 - 0.004
LIVE_MAX_STEP :: 0.1

TITLE :: "Shape nodes"
DEFAULT_SAVE_NAME :: "shape-nodes.json"

// Shape preview view defaults and drag limits.
DEFAULT_PREVIEW_YAW :: -35.0
DEFAULT_PREVIEW_PITCH :: 20.0
PREVIEW_PITCH_MIN :: -85.0
PREVIEW_PITCH_MAX :: 85.0
PREVIEW_ROTATE_SPEED :: 0.6
PREVIEW_DOUBLE_CLICK_TIME :: 0.4
PREVIEW_DOUBLE_CLICK_DIST :: 6.0

DEFAULT_SHAPE_SAVE_NAME :: "shape.obj"

Modal_Kind :: enum {
	None,
	Confirm_Unsaved,
	Confirm_Replace,
	New_Graph,
}

Pending_Action :: enum {
	None,
	Quit,
	Open,
	New,
	Open_Graph,
}

Dialog_Kind :: enum {
	None,
	Open_Document,
	Save_Document,
	Save_Shape,
	Open_Texture,
}

Drag_Mode :: enum {
	None,
	Pan,
	Node,
	Wire,
	Preview,
}

Preview_View :: struct {
	yaw, pitch: f64,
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
	delete:                  bool,
}

Drag_Node :: struct {
	id:      string,
	x, y:    f64,
}

State :: struct {
	// Document, engine and history.
	graph:             shapenodes.Graph,
	engine:            shapenodes.Engine,
	history:           shapenodes.History,
	last_result:       shapenodes.Engine_Result,
	has_result:        bool,
	saved_json:        string,
	kept:                    bool, // the host keeps the open graph with an object: it is not asked about
	dirty:             bool,
	// Between the window and the program that shows it.
	shape_request:     Shape_Request,
	finished:          shapenodes.Shape,
	finished_error:    string,
	finished_stale:    bool,
	shape_version:     u64,
	still:             shapenodes.Engine,   // works out the graph at its moment while the other one plays
	graph_number:      u64,
	linked_buf:        [NAME_CAP]u8,
	linked_len:        int,
	name_buf:          [NAME_CAP]u8,
	name_len:          int,
	pending_graph:     shapenodes.Graph,
	pending_name_buf:  [NAME_CAP]u8,
	pending_name_len:  int,
	text_out:          string,
	host_changed:      bool,
	paint:             Paint,
	current_path_buf:  [PATH_CAP]u8,
	current_path_len:  int,
	status_buf:        [STATUS_CAP]u8,
	status_len:        int,
	status_is_error:   bool,
	// Live time.
	time:              f64,
	uses_time:         bool,
	last_frame:        clock.Tick,
	playing:           bool,
	last_live_now:     f64,
	has_last_live:     bool,
	live_acc:          f64,
	// Selection.
	selection:         [dynamic]string,
	selected_edge:     string,
	// View.
	zoom:              f64,
	pan_x, pan_y:      f64,
	// Canvas interaction.
	drag_mode:         Drag_Mode,
	pan_left:          bool,
	pan_last_mx:       f32,
	pan_last_my:       f32,
	node_drag_starts:  [dynamic]Drag_Node,
	node_drag_start_wx, node_drag_start_wy: f64,
	node_drag_start_mx, node_drag_start_my: f32,
	node_drag_moved:   bool,
	wire_from_node:    string,
	wire_from_port:    string,
	wire_from_type:    shapenodes.Type,
	wire_from_x, wire_from_y: f64,
	wire_cur_x, wire_cur_y:   f64,
	// Shape preview view rotation, keyed by node id. View-only state: not in graph, file or history.
	preview_views:            map[string]Preview_View,
	preview_drag_id:          string,
	preview_drag_last_mx:     f32,
	preview_drag_last_my:     f32,
	preview_drag_start_mx:    f32,
	preview_drag_start_my:    f32,
	preview_drag_moved:       bool,
	has_last_preview_press:   bool,
	last_preview_press_time:  f64,
	last_preview_press_x:     f32,
	last_preview_press_y:     f32,
	last_preview_press_id:    string,
	// The file a save would replace, while that is asked.
	replace_kind:             Dialog_Kind,
	replace_buf:              [PATH_CAP]u8,
	replace_len:              int,
	// The picture the previews wear: the graph's, as last read from its file.
	texture:                  shapenodes.Texture,
	texture_path:             string,
	texture_time:             clock.Time,
	texture_size:             i64,
	texture_checked:          clock.Tick,
	texture_number:           u64,   // goes up with each picture read
	previews:                 map[string]Preview,
	texture_missing:          bool,
	// Pending Save shape dialog node id.
	save_shape_node:          string,
	// UI contexts.
	ctx:               ui.Context,
	modal_ctx:         ui.Context,
	modal:             Modal_Kind,
	pending_action:    Pending_Action,
	quit_requested:    bool,
	// Search panel.
	search_buf:        [SEARCH_CAP]u8,
	search_len:        int,
	search_scroll:     int,
	search_scroll_drag_offset: int,
	// Parameter text/formula editing.
	edit_id:           int,
	edit_node_buf:     [EDIT_NAME_CAP]u8,
	edit_node_len:     int,
	edit_param_buf:    [EDIT_NAME_CAP]u8,
	edit_param_len:    int,
	edit_buf:          [TEXT_PARAM_CAP]u8,
	edit_len:          int,
	edit_start_buf:    [TEXT_PARAM_CAP]u8,
	edit_start_len:    int,
	edit_active:       bool,
	edit_changed:      bool,
	param_edit_active: bool,
	// Dialog requests.
	dialog_serial:     u64,
	dialog_pending:    bool,
	dialog_kind:       Dialog_Kind,
	dialog_default_buf: [DIALOG_DEFAULT_CAP]u8,
	dialog_default_len: int,
	native_pending:    bool,
	native_kind:       Dialog_Kind,
	// Frame scheduling.
	needs_present:     bool,
}

// Widget ids in the main context.
ID_NEW :: 101
ID_OPEN :: 102
ID_SAVE :: 103
ID_SAVE_AS :: 104
ID_UNDO :: 105
ID_REDO :: 106
ID_PLAY :: 107
ID_DELETE :: 108
ID_SEARCH :: 120
ID_DELETE_NODE :: 121
ID_SEARCH_SCROLLBAR :: 122
ID_SAVE_SHAPE :: 123
ID_PARAM_BASE :: 200
ID_PARAM_COUNT :: 48
ID_INPUT_BASE :: 300
ID_FRONT_BASE :: 400
ID_ADD_TO_SCENE :: 109
ID_UPDATE_OBJECT :: 110
ID_MOMENT :: 127
ID_MOMENT_NOW :: 128
ID_TEXTURE :: 125
ID_NO_TEXTURE :: 126
ID_RANDOM :: 129

// Widget ids in the modal context.
ID_UNSAVED_SAVE :: 650
ID_UNSAVED_DONT_SAVE :: 651
ID_UNSAVED_CANCEL :: 652
ID_REPLACE_YES :: 653
ID_REPLACE_CANCEL :: 654
ID_NEW_EMPTY :: 655
ID_NEW_EXAMPLE :: 656
ID_NEW_CANCEL :: 657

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

set_status :: proc(s: ^State, text: string, is_error := false) {
	s.status_len = copy_text(s.status_buf[:], text)
	s.status_is_error = is_error
	s.needs_present = true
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

announce :: proc(s: ^State, message: string) {
	if s.has_result && s.last_result.error != "" {
		set_status(s, s.last_result.error, true)
		return
	}
	set_status(s, message)
}

port_type_label :: proc(t: shapenodes.Type) -> string {
	switch t {
	case .Number:  return "number"
	case .Boolean: return "true/false"
	case .Shape:   return "shape"
	case .Any:     return "any"
	}
	return "any"
}

// ---------------------------------------------------------------------------
// Shape preview view helpers. Rotations are degrees and live only in app state.

preview_view_get :: proc(s: ^State, id: string) -> (yaw, pitch: f64) {
	if s == nil || id == "" do return DEFAULT_PREVIEW_YAW, DEFAULT_PREVIEW_PITCH
	if v, ok := s.preview_views[id]; ok do return v.yaw, v.pitch
	return DEFAULT_PREVIEW_YAW, DEFAULT_PREVIEW_PITCH
}

preview_view_set :: proc(s: ^State, id: string, yaw, pitch: f64) {
	if s == nil || id == "" do return
	if s.preview_views == nil do s.preview_views = make(map[string]Preview_View)
	v := Preview_View{yaw = yaw, pitch = clamp(pitch, PREVIEW_PITCH_MIN, PREVIEW_PITCH_MAX)}
	if id in s.preview_views {
		s.preview_views[id] = v
	} else {
		s.preview_views[strings.clone(id)] = v
	}
}

preview_view_reset :: proc(s: ^State, id: string) {
	preview_view_set(s, id, DEFAULT_PREVIEW_YAW, DEFAULT_PREVIEW_PITCH)
}

clear_preview_views :: proc(s: ^State) {
	if s == nil do return
	for key in s.preview_views do delete(key)
	clear(&s.preview_views)
}

clear_preview_drag :: proc(s: ^State) {
	if s == nil do return
	if s.preview_drag_id != "" {
		delete(s.preview_drag_id)
		s.preview_drag_id = ""
	}
	s.preview_drag_moved = false
}

clear_preview_press :: proc(s: ^State) {
	if s == nil do return
	if s.last_preview_press_id != "" {
		delete(s.last_preview_press_id)
		s.last_preview_press_id = ""
	}
	s.has_last_preview_press = false
}

set_preview_press :: proc(s: ^State, id: string, now: f64, mx, my: f32) {
	if s.last_preview_press_id != "" do delete(s.last_preview_press_id)
	s.last_preview_press_id = strings.clone(id)
	s.last_preview_press_time = now
	s.last_preview_press_x = mx
	s.last_preview_press_y = my
	s.has_last_preview_press = true
}

clear_save_shape_node :: proc(s: ^State) {
	if s == nil do return
	if s.save_shape_node != "" {
		delete(s.save_shape_node)
		s.save_shape_node = ""
	}
}

// ---------------------------------------------------------------------------
// Selection helpers.

selection_clear :: proc(s: ^State) {
	for id in s.selection do delete(id)
	clear(&s.selection)
}

selection_has :: proc(s: ^State, id: string) -> bool {
	for existing in s.selection {
		if existing == id do return true
	}
	return false
}

selection_add :: proc(s: ^State, id: string) {
	if selection_has(s, id) do return
	append(&s.selection, strings.clone(id))
}

selection_remove :: proc(s: ^State, id: string) {
	for existing, i in s.selection {
		if existing == id {
			delete(existing)
			for j in i ..< len(s.selection) - 1 do s.selection[j] = s.selection[j + 1]
			pop(&s.selection)
			return
		}
	}
}

selection_single :: proc(s: ^State) -> string {
	if len(s.selection) == 1 do return s.selection[0]
	return ""
}

selected_count :: proc(s: ^State) -> int {
	return len(s.selection)
}

set_selected_edge :: proc(s: ^State, id: string) {
	if s.selected_edge != "" do delete(s.selected_edge)
	s.selected_edge = ""
	if id != "" do s.selected_edge = strings.clone(id)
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
	cancel_wire_drag(s)
	clear_node_drag_starts(s)
	clear_preview_drag(s)
	s.drag_mode = .None
	s.ctx.modal = true
	s.ctx.modal_all = true
	reset_ctx_interaction(&s.ctx)
	reset_ctx_interaction(&s.modal_ctx)
	s.needs_present = true
}

close_modal :: proc(s: ^State) {
	s.modal = .None
	s.ctx.modal = false
	s.ctx.modal_all = false
	reset_ctx_interaction(&s.modal_ctx)
	s.needs_present = true
}

// ---------------------------------------------------------------------------
// Dialog request API for the main loop.

dialog_request :: proc(s: ^State) -> (kind: Dialog_Kind, default_name: string, serial: u64) {
	if !s.dialog_pending do return .None, "", s.dialog_serial
	return s.dialog_kind, buf_string(s.dialog_default_buf[:], s.dialog_default_len), s.dialog_serial
}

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
	s.needs_present = true
}

typing :: proc(s: ^State) -> bool {
	return s.ctx.focus_id != 0 || s.modal_ctx.focus_id != 0
}

// ---------------------------------------------------------------------------
// Lifecycle.

state_init :: proc() -> State {
	s: State
	s.engine = shapenodes.engine_init()
	s.still = shapenodes.engine_init()
	s.history = shapenodes.history_init(100)
	s.playing = true
	s.paint = look_paint(ui.COLORS)
	start_graph(&s, true)
	set_status(&s, "Drag the sliders in Settings, or add a node.")
	return s
}

state_destroy :: proc(s: ^State) {
	if s == nil do return
	shapenodes.engine_destroy(&s.engine)
	shapenodes.engine_destroy(&s.still)
	shapenodes.shape_destroy(&s.finished)
	delete(s.finished_error)
	shapenodes.graph_destroy(&s.pending_graph)
	delete(s.text_out)
	shapenodes.graph_destroy(&s.graph)
	shapenodes.history_destroy(&s.history)
	if s.saved_json != "" do delete(s.saved_json)
	if s.selected_edge != "" do delete(s.selected_edge)
	selection_clear(s)
	delete(s.selection)
	for d in s.node_drag_starts do delete(d.id)
	delete(s.node_drag_starts)
	if s.wire_from_node != "" do delete(s.wire_from_node)
	if s.wire_from_port != "" do delete(s.wire_from_port)
	clear_preview_views(s)
	delete(s.preview_views)
	clear_preview_drag(s)
	clear_preview_press(s)
	clear_save_shape_node(s)
	clear_previews(s)
	delete(s.previews)
	shapenodes.texture_destroy(&s.texture)
	delete(s.texture_path)
	s^ = State{}
}
