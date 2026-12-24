// SPDX-License-Identifier: GPL-2.0-or-later
// Shared node layout, preview formatting and wire geometry.  World units are pixels at 100% zoom.
package shapewindow

import "core:fmt"
import "core:math"
import "core:strings"
import "src:shapenodes"
import "src:ui"

NODE_WIDTH :: 190.0
OUTPUT_NODE_WIDTH :: 240.0
PORT_RADIUS :: 6.0
PORT_HIT_RADIUS :: 11.0
PORTS_TOP :: 30.0
PORT_ROW_H :: 22.0
PREVIEW_SIDE :: 8.0
PREVIEW_PAD :: 6.0
NODE_BOTTOM_PAD :: 8.0
PREVIEW_LINE_H :: 11.0
PREVIEW_LINE_H_BIG :: 14.0
MAX_ERROR_LINES :: 40
NODE_HEAD_H :: 22.0

Preview_Kind :: enum {
	Empty,
	Error,
	Value,
	Shape,
}

Port_Layout :: struct {
	name:        string,
	label:       string,
	type:        shapenodes.Type,
	x, y:        f64,
	label_x:     f64,
	align_right: bool,
}

Text_Line :: struct {
	text:  string,
	x, y:  f64,
	color: u32,
}

Node_Layout :: struct {
	id:           string,
	kind:         string,
	title:        string,
	big:          bool,
	x, y, w, h:   f64,
	inputs:       []Port_Layout,
	outputs:      []Port_Layout,
	error:        string,
	has_value:    bool,
	value:        shapenodes.Value,
	preview_kind: Preview_Kind,
	preview_x, preview_y, preview_w, preview_h: f64,
	lines:        []Text_Line,
}

Edge_Layout :: struct {
	id:        string,
	from_node: string,
	from_port: string,
	to_node:   string,
	to_port:   string,
}

Scene :: struct {
	nodes: []Node_Layout,
	edges: []Edge_Layout,
}

Wire_Curve :: struct {
	x1, y1:   f64,
	c1x, c1y: f64,
	c2x, c2y: f64,
	x2, y2:   f64,
}

format_number :: proc(v: f64) -> string {
	if math.is_nan(v) do return "not a number"
	if math.is_inf(v, 1) do return "infinity"
	if math.is_inf(v, -1) do return "-infinity"
	if v == 0 do return "0"
	absv := abs(v)
	if absv >= 1e-9 && absv < 1e15 {
		mag := int(math.floor(math.log10(absv)))
		digits_after := max(0, 3 - mag)
		scale := math.pow(10.0, f64(3 - mag))
		rounded := math.round(v * scale) / scale
		if rounded == 0 do return "0"
		text := fmt.tprintf("%.*f", digits_after, rounded)
		if strings.contains_rune(text, '.') {
			end := len(text)
			for end > 0 && text[end - 1] == '0' do end -= 1
			if end > 0 && text[end - 1] == '.' do end -= 1
			text = text[:end]
		}
		return text
	}
	return fmt.tprintf("%.4g", v)
}

wrap_text :: proc(text: string, max_chars: int, max_lines: int, allocator := context.temp_allocator) -> []string {
	lines := make([dynamic]string, 0, 4, allocator)
	max_chars := max(max_chars, 1)
	max_lines := max_lines
	if max_lines < 0 do max_lines = 0
	if max_lines == 0 do return lines[:]

	i := 0
	n := len(text)
	for i <= n && len(lines) < max_lines {
		// One paragraph, up to a newline or the end.
		para_start := i
		para_end := i
		for para_end < n && text[para_end] != '\n' do para_end += 1
		if para_start == para_end {
			append(&lines, "")
			i = para_end + 1
			continue
		}
		line_start := para_start
		for line_start < para_end && len(lines) < max_lines {
			limit := min(line_start + max_chars, para_end)
			piece_end := limit
			next_start := limit
			if limit < para_end {
				last_space := -1
				for k in line_start ..< limit {
					if text[k] == ' ' do last_space = k
				}
				if last_space > line_start {
					piece_end = last_space
					next_start = last_space + 1
				} else if text[limit] == ' ' {
					next_start = limit + 1
				}
			} else {
				piece_end = para_end
				next_start = para_end + 1
			}
			for piece_end > line_start && text[piece_end - 1] == ' ' do piece_end -= 1
			append(&lines, text[line_start:piece_end])
			if len(lines) >= max_lines do break
			for next_start < para_end && text[next_start] == ' ' do next_start += 1
			line_start = next_start
		}
		i = para_end + 1
	}
	return lines[:]
}

LABEL_INSET :: 14   // from the node's edge to a port's name

// Wide enough at full size for the title and for each pair of port names.
node_width :: proc(entry: ^shapenodes.Node_Type) -> f64 {
	if entry == nil do return NODE_WIDTH
	w := f64(OUTPUT_NODE_WIDTH if entry.kind == "output" else NODE_WIDTH)
	w = max(w, f64(ui.text_width(entry.title) + 16))
	for i in 0 ..< max(len(entry.inputs), len(entry.outputs)) {
		used := 2 * LABEL_INSET + ui.GLYPH_W
		if i < len(entry.inputs) do used += ui.text_width(shapenodes.port_display_name(entry.inputs[i]))
		if i < len(entry.outputs) do used += ui.text_width(shapenodes.port_display_name(entry.outputs[i]))
		w = max(w, f64(used))
	}
	return w
}

// Text keeps its size when the view zooms out: what doesn't fit is cut at its end, with dots.
text_fitted :: proc(text: string, w: int) -> string {
	if ui.text_width(text) <= w do return text
	keep := w / ui.GLYPH_W - 2
	return fmt.tprintf("%s..", text[:keep]) if keep > 0 else ""
}

build_node_layout :: proc(s: ^State, node: ^shapenodes.Node, allocator := context.temp_allocator) -> Node_Layout {
	entry := shapenodes.get_node_type(node.kind)
	lay: Node_Layout
	lay.id = node.id
	lay.kind = node.kind
	lay.title = node.kind
	if entry != nil {
		lay.title = node_title(node, entry)
		lay.big = entry.kind == "output"
	}
	lay.w = node_width(entry)
	lay.x = f64(node.x)
	lay.y = f64(node.y)

	inputs_n, outputs_n := 0, 0
	if entry != nil {
		inputs_n = len(entry.inputs)
		outputs_n = len(entry.outputs)
	}
	lay.inputs = make([]Port_Layout, inputs_n, allocator)
	lay.outputs = make([]Port_Layout, outputs_n, allocator)
	ports_top := lay.y + PORTS_TOP
	for i in 0 ..< inputs_n {
		p := entry.inputs[i]
		cy := ports_top + f64(i) * PORT_ROW_H + PORT_ROW_H / 2
		lay.inputs[i] = Port_Layout{
			name    = p.name,
			label   = p.label if p.label != "" else p.name,
			type    = p.type,
			x       = lay.x,
			y       = cy,
			label_x = lay.x + LABEL_INSET,
		}
	}
	for i in 0 ..< outputs_n {
		p := entry.outputs[i]
		cy := ports_top + f64(i) * PORT_ROW_H + PORT_ROW_H / 2
		lay.outputs[i] = Port_Layout{
			name        = p.name,
			label       = p.label if p.label != "" else p.name,
			type        = p.type,
			x           = lay.x + lay.w,
			y           = cy,
			label_x     = lay.x + lay.w - LABEL_INSET,
			align_right = true,
		}
	}
	rows := max(inputs_n, outputs_n)
	preview_x := lay.x + PREVIEW_SIDE
	preview_w := lay.w - PREVIEW_SIDE * 2
	preview_y := lay.y + PORTS_TOP if rows == 0 else ports_top + f64(rows) * PORT_ROW_H + 4
	inner_x := preview_x + PREVIEW_PAD
	inner_w := preview_w - PREVIEW_PAD * 2
	max_chars := max(4, int(inner_w / f64(ui.GLYPH_W)))

	err_text := shapenodes.engine_error(&s.engine, node.id)
	value, has_value := shapenodes.engine_value(&s.engine, node.id)
	lay.error = err_text
	lay.has_value = has_value
	lay.value = value

	lay.preview_x = preview_x
	lay.preview_y = preview_y
	lay.preview_w = preview_w
	lay.preview_h = 24

	if err_text != "" {
		lay.preview_kind = .Error
		wrapped := wrap_text(err_text, max_chars, MAX_ERROR_LINES, allocator)
		lines := make([]Text_Line, len(wrapped), allocator)
		for text, i in wrapped {
			lines[i] = Text_Line{text = text, x = inner_x, y = preview_y + PREVIEW_PAD + f64(i) * PREVIEW_LINE_H, color = s.paint.error_text}
		}
		lay.lines = lines
		lay.preview_h = max(24.0, f64(len(wrapped)) * PREVIEW_LINE_H + PREVIEW_PAD * 2)
	} else if !has_value || value.kind == .None {
		lay.preview_kind = .Empty
		lines := make([]Text_Line, 1, allocator)
		lines[0] = Text_Line{text = "No value yet", x = inner_x, y = preview_y + PREVIEW_PAD, color = ui.COLORS.dim}
		lay.lines = lines
		lay.preview_h = 24
	} else {
		#partial switch value.kind {
		case .Number:
			lay.preview_kind = .Value
			line_h := PREVIEW_LINE_H_BIG if lay.big else PREVIEW_LINE_H
			wrapped := wrap_text(format_number(value.number), max_chars, 30, allocator)
			lines := make([]Text_Line, len(wrapped), allocator)
			for text, i in wrapped {
				lines[i] = Text_Line{text = text, x = inner_x, y = preview_y + PREVIEW_PAD + f64(i) * line_h, color = ui.COLORS.text}
			}
			lay.lines = lines
			lay.preview_h = max(24.0, f64(len(wrapped)) * line_h + PREVIEW_PAD * 2)
		case .Boolean:
			lay.preview_kind = .Value
			line_h := PREVIEW_LINE_H_BIG if lay.big else PREVIEW_LINE_H
			text := "true" if value.boolean else "false"
			lines := make([]Text_Line, 1, allocator)
			lines[0] = Text_Line{text = text, x = inner_x, y = preview_y + PREVIEW_PAD, color = ui.COLORS.text}
			lay.lines = lines
			lay.preview_h = f64(line_h + PREVIEW_PAD * 2)
		case .Shape:
			lay.preview_kind = .Shape
			shp := value.shape
			if len(shp.points) == 0 || len(shp.faces) == 0 {
				first := "Empty shape"
				second := "No points" if len(shp.points) == 0 else "No faces"
				lines := make([]Text_Line, 2, allocator)
				lines[0] = Text_Line{text = first, x = inner_x, y = preview_y + PREVIEW_PAD, color = ui.COLORS.dim}
				lines[1] = Text_Line{text = second, x = inner_x, y = preview_y + PREVIEW_PAD + PREVIEW_LINE_H, color = ui.COLORS.dim}
				lay.lines = lines
				lay.preview_h = max(24.0, 2.0 * PREVIEW_LINE_H + PREVIEW_PAD * 2)
			} else {
				max_h := f64(200) if lay.big else f64(140)
				box_h := min(max_h, preview_w)
				lay.preview_h = max(24.0, box_h)
			}
		case .None:
			lay.preview_kind = .Empty
			lines := make([]Text_Line, 1, allocator)
			lines[0] = Text_Line{text = "No value yet", x = inner_x, y = preview_y + PREVIEW_PAD, color = ui.COLORS.dim}
			lay.lines = lines
			lay.preview_h = 24
		}
	}
	lay.h = lay.preview_y + lay.preview_h + NODE_BOTTOM_PAD - lay.y
	return lay
}

// World-space preview estimate used when placing a new node without building a full scene.
estimate_node_size :: proc(entry: ^shapenodes.Node_Type) -> (w, h: f64) {
	if entry == nil do return NODE_WIDTH, 120
	big := entry.kind == "output"
	w = node_width(entry)
	rows := max(len(entry.inputs), len(entry.outputs))
	has_shape_out := false
	for o in entry.outputs {
		if o.type == .Shape {
			has_shape_out = true
			break
		}
	}
	if has_shape_out {
		max_h := f64(200) if big else f64(140)
		box_h := min(max_h, w - PREVIEW_SIDE * 2)
		return w, PORTS_TOP + f64(rows) * PORT_ROW_H + 4 + max(24.0, box_h) + NODE_BOTTOM_PAD
	}
	if rows == 0 do return w, 100
	return w, PORTS_TOP + f64(rows) * PORT_ROW_H + 24 + 24 + NODE_BOTTOM_PAD
}

node_layout_contains :: proc(lay: ^Node_Layout, wx, wy: f64) -> bool {
	return wx >= lay.x && wx <= lay.x + lay.w && wy >= lay.y && wy <= lay.y + lay.h
}

wire_curve :: proc(x1, y1, x2, y2: f64) -> Wire_Curve {
	dx := x2 - x1
	bend := max(36.0, abs(dx) * 0.5)
	if dx < 0 do bend = max(64.0, abs(dx) * 0.5 + 26.0)
	return Wire_Curve{x1 = x1, y1 = y1, c1x = x1 + bend, c1y = y1, c2x = x2 - bend, c2y = y2, x2 = x2, y2 = y2}
}

point_on_curve :: proc(c: Wire_Curve, t: f64) -> (x, y: f64) {
	u := 1.0 - t
	a := u * u * u
	b := 3 * u * u * t
	cc := 3 * u * t * t
	d := t * t * t
	x = a * c.x1 + b * c.c1x + cc * c.c2x + d * c.x2
	y = a * c.y1 + b * c.c1y + cc * c.c2y + d * c.y2
	return
}

// UTF-8-aware-enough case-insensitive substring check for ASCII registry text.
ascii_lower :: proc(b: u8) -> u8 {
	if b >= 'A' && b <= 'Z' do return b + 32
	return b
}

contains_fold :: proc(hay, needle: string) -> bool {
	if len(needle) == 0 do return true
	if len(needle) > len(hay) do return false
	for start in 0 ..= len(hay) - len(needle) {
		ok := true
		for i in 0 ..< len(needle) {
			if ascii_lower(hay[start + i]) != ascii_lower(needle[i]) {
				ok = false
				break
			}
		}
		if ok do return true
	}
	return false
}

node_title_of :: proc(s: ^State, id: string) -> string {
	node := shapenodes.graph_get_node(&s.graph, id)
	if node == nil do return "node"
	entry := shapenodes.get_node_type(node.kind)
	return node_title(node, entry) if entry != nil else node.kind
}

// The name it was given, or its kind's.
node_title :: proc(node: ^shapenodes.Node, entry: ^shapenodes.Node_Type) -> string {
	name := strings.trim_space(shapenodes.node_param_text(node, "name"))
	return name if name != "" else entry.title
}

// ---------------------------------------------------------------------------
// Scene construction shared by drawing and hit-testing.

build_scene :: proc(s: ^State, allocator := context.temp_allocator) -> Scene {
	err: shapenodes.Error
	order, ok := shapenodes.graph_nodes_in_order(&s.graph, &err)
	nodes := make([dynamic]Node_Layout, 0, len(s.graph.nodes), allocator)
	if ok {
		for idx in order {
			if idx >= 0 && idx < len(s.graph.nodes) {
				append(&nodes, build_node_layout(s, &s.graph.nodes[idx], allocator))
			}
		}
		delete(order)
	} else {
		for &node in s.graph.nodes {
			append(&nodes, build_node_layout(s, &node, allocator))
		}
	}
	edges := make([]Edge_Layout, len(s.graph.edges), allocator)
	for edge, i in s.graph.edges {
		edges[i] = Edge_Layout{
			id        = edge.id,
			from_node = edge.from_node,
			from_port = edge.from_port,
			to_node   = edge.to_node,
			to_port   = edge.to_port,
		}
	}
	return Scene{nodes = nodes[:], edges = edges}
}

scene_find_node :: proc(scene: ^Scene, id: string) -> ^Node_Layout {
	for &lay in scene.nodes {
		if lay.id == id do return &lay
	}
	return nil
}

scene_find_port :: proc(lay: ^Node_Layout, name: string, output: bool) -> ^Port_Layout {
	ports := lay.outputs if output else lay.inputs
	for &p in ports {
		if p.name == name do return &p
	}
	return nil
}


// ---------------------------------------------------------------------------
// Exported geometry helpers for tests and hit checks.

node_screen_rect :: proc(s: ^State, id: string) -> (r: ui.Rect, ok: bool) {
	scene := build_scene(s)
	lay := scene_find_node(&scene, id)
	if lay == nil do return {}, false
	sx0 := int(math.round(f64(CANVAS_X) + s.pan_x + lay.x * s.zoom))
	sy0 := int(math.round(f64(CANVAS_Y) + s.pan_y + lay.y * s.zoom))
	sx1 := int(math.round(f64(CANVAS_X) + s.pan_x + (lay.x + lay.w) * s.zoom))
	sy1 := int(math.round(f64(CANVAS_Y) + s.pan_y + (lay.y + lay.h) * s.zoom))
	return ui.Rect{sx0, sy0, max(1, sx1 - sx0), max(1, sy1 - sy0)}, true
}

// Screen-space shape preview rect for a node; false unless the node shows a shape preview.
node_preview_screen_rect :: proc(s: ^State, id: string) -> (r: ui.Rect, ok: bool) {
	scene := build_scene(s)
	lay := scene_find_node(&scene, id)
	if lay == nil || lay.preview_kind != .Shape do return {}, false
	sx0 := int(math.round(f64(CANVAS_X) + s.pan_x + lay.preview_x * s.zoom))
	sy0 := int(math.round(f64(CANVAS_Y) + s.pan_y + lay.preview_y * s.zoom))
	sx1 := int(math.round(f64(CANVAS_X) + s.pan_x + (lay.preview_x + lay.preview_w) * s.zoom))
	sy1 := int(math.round(f64(CANVAS_Y) + s.pan_y + (lay.preview_y + lay.preview_h) * s.zoom))
	return ui.Rect{sx0, sy0, max(1, sx1 - sx0), max(1, sy1 - sy0)}, true
}

port_screen_pos :: proc(s: ^State, id, port_name: string, output: bool) -> (x, y: int, ok: bool) {
	scene := build_scene(s)
	lay := scene_find_node(&scene, id)
	if lay == nil do return 0, 0, false
	p := scene_find_port(lay, port_name, output)
	if p == nil do return 0, 0, false
	return int(math.round(f64(CANVAS_X) + s.pan_x + p.x * s.zoom)),
		int(math.round(f64(CANVAS_Y) + s.pan_y + p.y * s.zoom)), true
}

// The whole description of the selected node, wrapped to the settings panel width.
settings_description_lines :: proc(s: ^State, allocator := context.temp_allocator) -> []string {
	id := selection_single(s)
	if id == "" do return nil
	node := shapenodes.graph_get_node(&s.graph, id)
	if node == nil do return nil
	entry := shapenodes.get_node_type(node.kind)
	desc := "This node kind is not available in this app."
	if entry != nil do desc = entry.description
	return wrap_text(desc, max(4, SETTINGS_INNER_W / ui.GLYPH_W), 1000, allocator)
}

settings_value_y_from_lines :: proc(line_count: int) -> int {
	return SETTINGS_DESC_Y + line_count * SETTINGS_DESC_LINE_H + 2
}

settings_value_y :: proc(s: ^State) -> int {
	return settings_value_y_from_lines(len(settings_description_lines(s)))
}

// Height of one parameter row in the settings panel.
settings_param_row_height :: proc(p: shapenodes.Param_Def) -> int {
	return TEXT_PARAM_ROW_H if p.kind == .Formula else PARAM_ROW_H
}

// Geometry of a settings parameter row and its control, shared by drawing and tests.
settings_param_geom :: proc(s: ^State, index: int) -> (row: ui.Rect, control: ui.Rect, ok: bool) {
	id := selection_single(s)
	if id == "" do return {}, {}, false
	node := shapenodes.graph_get_node(&s.graph, id)
	if node == nil do return {}, {}, false
	entry := shapenodes.get_node_type(node.kind)
	if entry == nil || index < 0 || index >= len(entry.params) do return {}, {}, false
	py := settings_value_y(s) + 14
	for p, i in entry.params {
		h := settings_param_row_height(p)
		if i == index {
			row = ui.Rect{SETTINGS_INNER_X, py, SETTINGS_INNER_W, h}
			#partial switch p.kind {
			case .Number, .Formula:
				control = ui.Rect{SETTINGS_INNER_X, py + 2, SETTINGS_INNER_W, 20}
				if p.kind == .Formula {
					control = ui.Rect{SETTINGS_INNER_X, py + TEXT_PARAM_LABEL_H, SETTINGS_INNER_W, TEXT_PARAM_BOX_H}
				}
			case .Select, .Text:
				control = ui.Rect{PARAM_CONTROL_X, py + 2, PARAM_CONTROL_W, 20}
			}
			return row, control, true
		}
		py += h
	}
	return {}, {}, false
}

// Inputs that can be set by hand, in rows: X, Y and Z of one thing share a row, all others have their own.
Input_Row :: struct {
	first, count: int,   // which of the node kind's inputs
	label:        string,
}

settings_input_rows :: proc(entry: ^shapenodes.Node_Type, allocator := context.temp_allocator) -> []Input_Row {
	rows := make([dynamic]Input_Row, 0, 8, allocator)
	for i := 0; i < len(entry.inputs); i += 1 {
		p := entry.inputs[i]
		if !shapenodes.port_is_editable(p) do continue
		label := p.label if p.label != "" else p.name
		if i + 2 < len(entry.inputs) && strings.has_suffix(p.name, "_x") {
			thing := p.name[:len(p.name) - 1]
			y, z := entry.inputs[i + 1].name, entry.inputs[i + 2].name
			if strings.has_prefix(y, thing) && strings.has_suffix(y, "_y") && strings.has_prefix(z, thing) && strings.has_suffix(z, "_z") {
				append(&rows, Input_Row{i, 3, strings.trim_suffix(label, " X")})
				i += 2
				continue
			}
		}
		append(&rows, Input_Row{i, 1, label})
	}
	return rows[:]
}

settings_inputs_y :: proc(s: ^State, entry: ^shapenodes.Node_Type) -> int {
	y := settings_value_y(s) + 14
	for p in entry.params do y += settings_param_row_height(p)
	return y
}

settings_input_rect :: proc(row: Input_Row, cell, y: int) -> ui.Rect {
	if row.count == 1 do return ui.Rect{SETTINGS_INNER_X, y + 2, SETTINGS_INNER_W, 20}
	return ui.Rect{INPUT_CELLS_X + cell * INPUT_CELL_W, y + 2, INPUT_CELL_W - 2, 20}
}

// Where the selected node's input of that name is set; false when it has no field.
settings_input_control_rect :: proc(s: ^State, name: string) -> (r: ui.Rect, ok: bool) {
	node := shapenodes.graph_get_node(&s.graph, selection_single(s))
	if node == nil do return {}, false
	entry := shapenodes.get_node_type(node.kind)
	if entry == nil do return {}, false
	y := settings_inputs_y(s, entry)
	for row in settings_input_rows(entry) {
		for cell in 0 ..< row.count do if entry.inputs[row.first + cell].name == name do return settings_input_rect(row, cell, y), true
		y += PARAM_ROW_H
	}
	return {}, false
}

// Where the Random button is: beside a formula's label, or at the end of a Seed that has no wire.
settings_random_rect :: proc(row: ui.Rect) -> ui.Rect {
	return {row.x + row.w - RANDOM_BUTTON_W, row.y, RANDOM_BUTTON_W - ui.SHADOW, min(row.h, 20) - ui.SHADOW}
}

settings_param_control_rect :: proc(s: ^State, index: int) -> (r: ui.Rect, ok: bool) {
	_, control, ok2 := settings_param_geom(s, index)
	return control, ok2
}

settings_param_row_rect :: proc(s: ^State, index: int) -> (r: ui.Rect, ok: bool) {
	row, _, ok2 := settings_param_geom(s, index)
	return row, ok2
}

// The "Save shape..." button rect; ok is true when the single selected node currently has a shape.
settings_save_shape_rect :: proc(s: ^State) -> (r: ui.Rect, ok: bool) {
	return SAVE_SHAPE_RECT, can_save_selected_shape(s)
}

// The multi-line text box of a formula.
settings_formula_box_rect :: proc(s: ^State, index: int) -> (r: ui.Rect, ok: bool) {
	id := selection_single(s)
	if id == "" do return {}, false
	node := shapenodes.graph_get_node(&s.graph, id)
	if node == nil do return {}, false
	entry := shapenodes.get_node_type(node.kind)
	if entry == nil || index < 0 || index >= len(entry.params) do return {}, false
	p := entry.params[index]
	if p.kind != .Formula do return {}, false
	return settings_param_control_rect(s, index)
}
