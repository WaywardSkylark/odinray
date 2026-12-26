// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

Param_Kind :: enum {
	Number,
	Text,
	Select,
	Formula,
}

Param_Value :: struct {
	kind:   Param_Kind,
	number: f64,
	text:   string,
}

Node :: struct {
	id:     string,
	kind:   string,
	x, y:   f64,
	serial: u64,
	params: map[string]Param_Value,
	inputs: map[string]Value,   // numbers and true/false set for inputs without a wire; an input at its default is not in here
}

Edge :: struct {
	id:                     string,
	from_node, from_port:   string,
	to_node, to_port:       string,
}

Port :: struct {
	name, label: string,
	type:        Type,
	has_default: bool,
	default:     Value,
	whole:       bool,   // the node rounds this number itself
}

Param_Option :: struct {
	value, label: string,
}

Param_Def :: struct {
	name, label:   string,
	kind:          Param_Kind,
	default_number: f64,
	default_text:  string,
	min, max, step: f64,
	has_range:     bool,
	options:       []Param_Option,
}

Compute_Context :: struct {
	time:      f64,
	work:      ^int,   // what the node adds to the graph's formula work; nil: not counted
	work_left: int,
	data:      rawptr,   // the engine's
}

Node_Type :: struct {
	kind, title, description, category: string,
	inputs:         []Port,
	outputs:        []Port,
	params:         []Param_Def,
	time_dependent: proc(node: ^Node, data: rawptr) -> bool,
	compute:        proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool),
}

mk_port :: proc "contextless" (name, label: string, t: Type, has_default := false, default := Value{}, whole := false) -> Port {
	return Port{name = name, label = label, type = t, has_default = has_default, default = default, whole = whole}
}

mk_num_param :: proc "contextless" (name, label: string, def: f64) -> Param_Def {
	return Param_Def{name = name, label = label, kind = .Number, default_number = def}
}

mk_range_param :: proc "contextless" (name, label: string, def, min, max, step: f64) -> Param_Def {
	return Param_Def{
		name = name, label = label, kind = .Number,
		default_number = def, min = min, max = max, step = step, has_range = true,
	}
}

mk_select_param :: proc "contextless" (name, label, def: string, options: []Param_Option) -> Param_Def {
	return Param_Def{name = name, label = label, kind = .Select, default_text = def, options = options}
}

mk_text_param :: proc "contextless" (name, label: string) -> Param_Def {
	return Param_Def{name = name, label = label, kind = .Text}
}

mk_formula_param :: proc "contextless" (name, label, def: string) -> Param_Def {
	return Param_Def{name = name, label = label, kind = .Formula, default_text = def}
}

time_node_is_time_dependent :: proc(node: ^Node, data: rawptr) -> bool {
	return true
}

formula_node_is_time_dependent :: proc(node: ^Node, data: rawptr) -> bool {
	if node == nil {
		return false
	}
	once: Formula
	defer destroy_formula(&once)
	f, ok := formula_from(node_param_text(node, "formula"), data, &once, nil)
	return ok && formula_uses_time(f)
}

NODE_TYPES := []Node_Type{
	{
		kind = "number",
		title = "Number",
		description = "A fixed number you can type in.",
		category = "Input",
		inputs = {},
		outputs = {mk_port("value", "Value", .Number)},
		params = {mk_num_param("value", "Value", 0), mk_text_param("name", "Name")},
		time_dependent = nil,
		compute = compute_number,
	},
	{
		kind = "slider",
		title = "Slider",
		description = "A number chosen with a slider between a minimum and a maximum.",
		category = "Input",
		inputs = {},
		outputs = {mk_port("value", "Value", .Number)},
		params = {
			mk_range_param("value", "Value", 0.5, 0, 1, 0.01),
			mk_num_param("min", "Minimum", 0),
			mk_num_param("max", "Maximum", 1),
			mk_num_param("step", "Step", 0.01),
			mk_text_param("name", "Name"),
		},
		time_dependent = nil,
		compute = compute_slider,
	},
	{
		kind = "time",
		title = "Time",
		description = "The number of seconds since the graph started playing, scaled by the speed.",
		category = "Input",
		inputs = {},
		outputs = {mk_port("seconds", "Seconds", .Number)},
		params = {mk_num_param("speed", "Speed", 1)},
		time_dependent = time_node_is_time_dependent,
		compute = compute_time,
	},
	{
		kind = "maths",
		title = "Maths",
		description = "Add, subtract, multiply or divide two numbers.",
		category = "Maths",
		inputs = {
			mk_port("a", "A", .Number, true, value_number(0)),
			mk_port("b", "B", .Number, true, value_number(0)),
		},
		outputs = {mk_port("result", "Result", .Number)},
		params = {
			mk_select_param("operation", "Operation", "add", []Param_Option{
				{value = "add", label = "Add"},
				{value = "subtract", label = "Subtract"},
				{value = "multiply", label = "Multiply"},
				{value = "divide", label = "Divide"},
				{value = "remainder", label = "Remainder"},
				{value = "power", label = "Power (a to the b)"},
				{value = "min", label = "Smaller"},
				{value = "max", label = "Larger"},
			}),
		},
		time_dependent = nil,
		compute = compute_maths,
	},
	{
		kind = "compare",
		title = "Compare",
		description = "Checks how two numbers compare and gives true or false.",
		category = "Maths",
		inputs = {
			mk_port("a", "A", .Number, true, value_number(0)),
			mk_port("b", "B", .Number, true, value_number(0)),
		},
		outputs = {mk_port("result", "Result", .Boolean)},
		params = {
			mk_select_param("operation", "Operation", "greater", []Param_Option{
				{value = "greater", label = "Greater than (a > b)"},
				{value = "less", label = "Less than (a < b)"},
				{value = "greaterEqual", label = "Greater or equal (a >= b)"},
				{value = "lessEqual", label = "Less or equal (a <= b)"},
				{value = "equal", label = "Equal (a = b)"},
				{value = "notEqual", label = "Not equal (a not = b)"},
			}),
		},
		time_dependent = nil,
		compute = compute_compare,
	},
	{
		kind = "and",
		title = "And",
		description = "Gives true when both inputs are true.",
		category = "Logic",
		inputs = {
			mk_port("a", "A", .Boolean, true, value_boolean(true)),
			mk_port("b", "B", .Boolean, true, value_boolean(true)),
		},
		outputs = {mk_port("result", "Result", .Boolean)},
		params = {},
		time_dependent = nil,
		compute = compute_and,
	},
	{
		kind = "or",
		title = "Or",
		description = "Gives true when at least one input is true.",
		category = "Logic",
		inputs = {
			mk_port("a", "A", .Boolean, true, value_boolean(false)),
			mk_port("b", "B", .Boolean, true, value_boolean(false)),
		},
		outputs = {mk_port("result", "Result", .Boolean)},
		params = {},
		time_dependent = nil,
		compute = compute_or,
	},
	{
		kind = "not",
		title = "Not",
		description = "Gives the opposite of true or false.",
		category = "Logic",
		inputs = {
			mk_port("value", "Value", .Boolean, true, value_boolean(false)),
		},
		outputs = {mk_port("result", "Result", .Boolean)},
		params = {},
		time_dependent = nil,
		compute = compute_not,
	},
	{
		kind = "if",
		title = "If",
		description = "Chooses one of two values: when the condition is true it gives Then, otherwise Else.",
		category = "Logic",
		inputs = {
			mk_port("condition", "Condition", .Boolean, true, value_boolean(false)),
			mk_port("then", "Then", .Any, true, value_number(0)),
			mk_port("else", "Else", .Any, true, value_number(0)),
		},
		outputs = {mk_port("result", "Result", .Any)},
		params = {},
		time_dependent = nil,
		compute = compute_if,
	},
	{
		kind = "noise",
		title = "Noise",
		description = "Smooth random-looking value between 0 and 1 at a point (X, Y); the same Seed always gives the same result.",
		category = "Maths",
		inputs = {
			mk_port("x", "X", .Number, true, value_number(0)),
			mk_port("y", "Y", .Number, true, value_number(0)),
			mk_port("seed", "Seed", .Number, true, value_number(0)),
		},
		outputs = {mk_port("value", "Value", .Number)},
		params = {},
		time_dependent = nil,
		compute = compute_noise,
	},
	{
		kind = "random",
		title = "Random",
		description = "A random number between Low and High. The same Seed always gives the same number; press Random for another one.",
		category = "Maths",
		inputs = {
			mk_port("low", "Low", .Number, true, value_number(0)),
			mk_port("high", "High", .Number, true, value_number(1)),
			mk_port("seed", "Seed", .Number, true, value_number(0)),
		},
		outputs = {mk_port("value", "Value", .Number)},
		params = {
			mk_select_param("numbers", "Numbers", "any", {{"any", "Any"}, {"whole", "Whole only"}}),
		},
		time_dependent = nil,
		compute = compute_random,
	},
	{
		kind = "box",
		title = "Box",
		description = "Makes a rectangular box centred at the origin.",
		category = "Shapes",
		inputs = {
			mk_port("width", "Width", .Number, true, value_number(1)),
			mk_port("height", "Height", .Number, true, value_number(1)),
			mk_port("depth", "Depth", .Number, true, value_number(1)),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_box,
	},
	{
		kind = "ball",
		title = "Ball",
		description = "Makes a ball with no holes, built from rings that meet at two single pole points.",
		category = "Shapes",
		inputs = {
			mk_port("radius", "Radius", .Number, true, value_number(1)),
			mk_port("detail", "Detail", .Number, true, value_number(12), true),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_ball,
	},
	{
		kind = "tube",
		title = "Tube",
		description = "Makes a tube or cone, closed at both ends and centred vertically. Bottom and Top are the radius of each end.",
		category = "Shapes",
		inputs = {
			mk_port("bottom_radius", "Bottom", .Number, true, value_number(1)),
			mk_port("top_radius", "Top", .Number, true, value_number(1)),
			mk_port("height", "Height", .Number, true, value_number(2)),
			mk_port("sides", "Sides", .Number, true, value_number(12), true),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_tube,
	},
	{
		kind = "grid",
		title = "Grid",
		description = "Makes a flat grid on the ground, facing up.",
		category = "Shapes",
		inputs = {
			mk_port("width", "Width", .Number, true, value_number(1)),
			mk_port("depth", "Depth", .Number, true, value_number(1)),
			mk_port("columns", "Columns", .Number, true, value_number(4), true),
			mk_port("rows", "Rows", .Number, true, value_number(4), true),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_grid,
	},
	{
		kind = "move",
		title = "Move",
		description = "Moves, turns and scales a shape. A negative size keeps the faces outside.",
		category = "Shapes",
		inputs = {
			mk_port("shape", "Shape", .Shape),
			mk_port("position_x", "Position X", .Number, true, value_number(0)),
			mk_port("position_y", "Position Y", .Number, true, value_number(0)),
			mk_port("position_z", "Position Z", .Number, true, value_number(0)),
			mk_port("turn_x", "Turn X", .Number, true, value_number(0)),
			mk_port("turn_y", "Turn Y", .Number, true, value_number(0)),
			mk_port("turn_z", "Turn Z", .Number, true, value_number(0)),
			mk_port("size_x", "Size X", .Number, true, value_number(1)),
			mk_port("size_y", "Size Y", .Number, true, value_number(1)),
			mk_port("size_z", "Size Z", .Number, true, value_number(1)),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_move,
	},
	{
		kind = "repeat",
		title = "Repeat",
		description = "Makes copies of a shape, adding a step in position and turn for each copy. Size each makes every copy that much bigger or smaller than the one before.",
		category = "Shapes",
		inputs = {
			mk_port("shape", "Shape", .Shape),
			mk_port("count", "Count", .Number, true, value_number(3), true),
			mk_port("add_x", "Add X", .Number, true, value_number(1)),
			mk_port("add_y", "Add Y", .Number, true, value_number(0)),
			mk_port("add_z", "Add Z", .Number, true, value_number(0)),
			mk_port("turn_x", "Turn X", .Number, true, value_number(0)),
			mk_port("turn_y", "Turn Y", .Number, true, value_number(0)),
			mk_port("turn_z", "Turn Z", .Number, true, value_number(0)),
			mk_port("size_factor", "Size each", .Number, true, value_number(1)),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_repeat,
	},
	{
		kind = "join",
		title = "Join",
		description = "Joins two shapes into one.",
		category = "Shapes",
		inputs = {
			mk_port("a", "Shape A", .Shape),
			mk_port("b", "Shape B", .Shape),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {},
		time_dependent = nil,
		compute = compute_join,
	},
	{
		kind = "bendFormula",
		title = "Bend by formula",
		description = "Moves each point of a shape with a formula. Use x, y, z for the point, i for its index, count for the number of points and t for time; the usual functions work too, and noise(x, z) and random(low, high, i) give random values. Press Random for a new formula. It must give a list of 3 numbers [x, y, z].",
		category = "Shapes",
		inputs = {
			mk_port("shape", "Shape", .Shape),
		},
		outputs = {mk_port("shape", "Shape", .Shape)},
		params = {
			mk_formula_param("formula", "Formula for each point", "[x, y, z]"),
		},
		time_dependent = formula_node_is_time_dependent,
		compute = compute_bend_formula,
	},
	{
		kind = "output",
		title = "Output",
		description = "The finished shape: this is what goes to the scene.",
		category = "Output",
		inputs = {
			mk_port("value", "Value", .Any),
		},
		outputs = {mk_port("value", "Value", .Any)},
		params = {},
		time_dependent = nil,
		compute = compute_output,
	},
}

get_node_type :: proc(kind: string) -> ^Node_Type {
	for i in 0..<len(NODE_TYPES) {
		if NODE_TYPES[i].kind == kind {
			return &NODE_TYPES[i]
		}
	}
	return nil
}

node_param_number :: proc(node: ^Node, name: string) -> f64 {
	if node == nil {
		return 0
	}
	pv, ok := node.params[name]
	if !ok {
		return 0
	}
	return pv.number
}

node_param_text :: proc(node: ^Node, name: string) -> string {
	if node == nil {
		return ""
	}
	pv, ok := node.params[name]
	if !ok {
		return ""
	}
	return pv.text
}

node_param_value :: proc(node: ^Node, name: string) -> (Param_Value, bool) {
	if node == nil {
		return Param_Value{}, false
	}
	pv, ok := node.params[name]
	return pv, ok
}

input_at :: proc(inputs: []Value, idx: int) -> Value {
	if idx >= 0 && idx < len(inputs) {
		return inputs[idx]
	}
	return Value{}
}

node_param_number_or :: proc(node: ^Node, name: string, fallback: f64) -> f64 {
	pv, ok := node_param_value(node, name)
	if !ok {
		return fallback
	}
	return pv.number
}

node_param_text_or :: proc(node: ^Node, name: string, fallback: string) -> string {
	pv, ok := node_param_value(node, name)
	if !ok {
		return fallback
	}
	return pv.text
}
