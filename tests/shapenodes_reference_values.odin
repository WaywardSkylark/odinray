// SPDX-License-Identifier: GPL-2.0-or-later
// What formulas and nodes give for a set of inputs. Saved graphs count on these values: they do not change.
package tests

Shape_Ref_FormulaNumber :: struct { source: string, expected: f64 }
Shape_Ref_FormulaBool :: struct { source: string, expected: bool }
Shape_Ref_FormulaList :: struct { source: string, expected: []f64 }
Shape_Ref_ScopedNumber :: struct { source: string, expected: f64, x: f64, i: f64, len: f64, t: f64, values: []f64 }
Shape_Ref_Param :: struct { name: string, ptype: string, num: f64, text: string, boolean: bool }
Shape_Ref_Input :: struct { name: string, vtype: string, num: f64, text: string, boolean: bool, list: []f64 }
Shape_Ref_Expected :: struct { kind: string, num: f64, boolean: bool, list: []f64, error: string }
Shape_Ref_NodeCase :: struct { kind: string, time: f64, params: []Shape_Ref_Param, inputs: []Shape_Ref_Input, expected: Shape_Ref_Expected }

ref_formula_numbers := []Shape_Ref_FormulaNumber{
	{"2 + 3 * 4", 14.000000000000000},
	{"(2 + 3) * 4", 20.000000000000000},
	{"10 - 2 - 3", 5.0000000000000000},
	{"20 / 4 / 5", 1.0000000000000000},
	{"2 + 3 * 4 - 6 / 2", 11.000000000000000},
	{"7 % 4", 3.0000000000000000},
	{"2 + 10 % 3", 3.0000000000000000},
	{"-5 + 2", -3.0000000000000000},
	{"+3", 3.0000000000000000},
	{"--5", 5.0000000000000000},
	{"-(2 + 3)", -5.0000000000000000},
	{"-2^2", -4.0000000000000000},
	{"(-2)^2", 4.0000000000000000},
	{"2^3^2", 512.00000000000000},
	{"2^-1", 0.50000000000000000},
	{"2 ^ 3 * 2", 16.000000000000000},
	{"1 + 2 * 3 ^ 2", 19.000000000000000},
	{"0.1 + 0.2", 0.30000000000000004},
	{"1.5e-3 * 2", 0.0030000000000000001},
	{".5 + 1", 1.5000000000000000},
	{"7 % -3", 1.0000000000000000},
	{"-7 % 3", -1.0000000000000000},
	{"1 / 3", 0.33333333333333331},
	{"pi", 3.1415926535897931},
	{"tau", 6.2831853071795862},
	{"e", 2.7182818284590451},
	{"pi * 2", 6.2831853071795862},
	{"tau / 2", 3.1415926535897931},
	{"true ? 1 : nope", 1.0000000000000000},
	{"false ? nope : 2", 2.0000000000000000},
	{"true ? 1 : 2", 1.0000000000000000},
	{"false ? 1 : 2", 2.0000000000000000},
	{"1 ? 10 : 20", 10.000000000000000},
	{"0 ? 10 : 20", 20.000000000000000},
	{"false ? 1 : true ? 2 : 3", 2.0000000000000000},
	{"true ? false ? 1 : 2 : 3", 2.0000000000000000},
	{"[10, 20, 30][1]", 20.000000000000000},
	{"[1, 2, 3, 4][2]", 3.0000000000000000},
	{"sin(0)", 0.0000000000000000},
	{"sin(pi / 2)", 1.0000000000000000},
	{"cos(0)", 1.0000000000000000},
	{"cos(pi)", -1.0000000000000000},
	{"tan(0)", 0.0000000000000000},
	{"tan(1)", 1.5574077246549023},
	{"asin(0.5)", 0.52359877559829893},
	{"acos(0.5)", 1.0471975511965979},
	{"atan(1)", 0.78539816339744828},
	{"abs(-3)", 3.0000000000000000},
	{"abs(3)", 3.0000000000000000},
	{"floor(2.9)", 2.0000000000000000},
	{"floor(-2.1)", -3.0000000000000000},
	{"ceil(2.1)", 3.0000000000000000},
	{"ceil(-2.9)", -2.0000000000000000},
	{"round(2.5)", 3.0000000000000000},
	{"round(2.4)", 2.0000000000000000},
	{"round(-2.5)", -2.0000000000000000},
	{"sqrt(9)", 3.0000000000000000},
	{"exp(0)", 1.0000000000000000},
	{"exp(1)", 2.7182818284590451},
	{"log(e)", 1.0000000000000000},
	{"log(2)", 0.69314718055994529},
	{"sign(-3)", -1.0000000000000000},
	{"sign(0)", 0.0000000000000000},
	{"sign(4)", 1.0000000000000000},
	{"atan2(1, 1)", 0.78539816339744828},
	{"atan2(-1, -1)", -2.3561944901923448},
	{"pow(2, 10)", 1024.0000000000000},
	{"pow(2, 0.5)", 1.4142135623730951},
	{"step(0.5, 0.5)", 1.0000000000000000},
	{"step(0.5, 0.4)", 0.0000000000000000},
	{"step(0.5, 0.6)", 1.0000000000000000},
	{"clamp(5, 0, 1)", 1.0000000000000000},
	{"clamp(-1, 0, 1)", 0.0000000000000000},
	{"clamp(0.5, 0, 1)", 0.50000000000000000},
	{"lerp(10, 20, 0.25)", 12.500000000000000},
	{"smoothstep(0, 1, 0)", 0.0000000000000000},
	{"smoothstep(0, 1, 0.5)", 0.50000000000000000},
	{"smoothstep(0, 1, 1)", 1.0000000000000000},
	{"smoothstep(0, 1, 2)", 1.0000000000000000},
	{"smoothstep(0, 1, -1)", 0.0000000000000000},
	{"smoothstep(2, 2, 1)", 0.0000000000000000},
	{"smoothstep(2, 2, 3)", 1.0000000000000000},
	{"min(3, 1, 2)", 1.0000000000000000},
	{"max(3, 1, 2)", 3.0000000000000000},
	{"min(5)", 5.0000000000000000},
	{"max(-1, -2)", -1.0000000000000000},
	{"len([1, 2, 3])", 3.0000000000000000},
	{"len([])", 0.0000000000000000},
	{"noise(0.25, 0.75, 3)", 0.27934826827929715},
	{"noise(0.5)", 0.25187271670438349},
	{"noise(0.5, 0.25)", 0.25159154491666413},
	{"noise(0, 0, 0)", 0.0000000000000000},
	{"noise(-2.5, -1.3, 0)", 0.80944154116979328},
	{"noise(10.7, 4.2, 42)", 0.31801975990633574},
	{"noise(0.1, 0.33, 7)", 0.13862409235131901},
	{"noise(1.25, 0, 1)", 0.17297346767554700},
	{"noise(0.3, 0.7, 5)", 0.38679880580955395},
	{"noise(0.25, 0.75, 3)", 0.27934826827929715},
	{"noise(0, 0, 0)", 0.0000000000000000},
	{"noise(-2.5, -1.3, 0)", 0.80944154116979328},
	{"noise(10.7, 4.2, 42)", 0.31801975990633574},
	{"noise(0.1, 0.33, 7)", 0.13862409235131901},
	{"noise(1.25, 0, 1)", 0.17297346767554700},
}
ref_formula_bools := []Shape_Ref_FormulaBool{
	{"1 == 1", true},
	{"1 == 2", false},
	{"1 != 2", true},
	{"1 != 1", false},
	{"1 < 2", true},
	{"2 < 1", false},
	{"1 <= 1", true},
	{"2 <= 1", false},
	{"2 > 1", true},
	{"1 > 2", false},
	{"2 >= 2", true},
	{"1 >= 2", false},
	{"true && true", true},
	{"true && false", false},
	{"false || true", true},
	{"false || false", false},
	{"!true", false},
	{"!false", true},
	{"!0", true},
	{"!5", false},
	{"true || false && false", true},
	{"false && true || true", true},
	{"false && nope", false},
	{"true || nope", true},
	{"2 && 3", true},
	{"0 || 4", true},
	{"true ? true : false", true},
	{"1 < 2 ? 3 > 1 : false", true},
}
ref_formula_lists := []Shape_Ref_FormulaList{
	{"[1, 2, 3]", []f64{1.0000000000000000, 2.0000000000000000, 3.0000000000000000}},
	{"[]", []f64{}},
	{"[1 + 1, 2 * 3]", []f64{2.0000000000000000, 6.0000000000000000}},
}
ref_formula_scoped_numbers := []Shape_Ref_ScopedNumber{
	{source = "values[0] + values[2]", expected = 10.000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "values[i]", expected = 5.0000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "x + i + len(values) + t", expected = 9.0000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "len(values) + len", expected = 6.0000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "x * 2 + i", expected = 3.0000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "values[1 + 1]", expected = 6.0000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "t * 10 + x", expected = 41.000000000000000, x = 1.0000000000000000, i = 1.0000000000000000, len = 3.0000000000000000, t = 4.0000000000000000, values = []f64{4.0000000000000000, 5.0000000000000000, 6.0000000000000000}},
	{source = "len", expected = 7.0000000000000000, x = 0.0000000000000000, i = 0.0000000000000000, len = 7.0000000000000000, t = 0.0000000000000000, values = []f64{1.0000000000000000, 2.0000000000000000}},
	{source = "len(values) + len", expected = 4.0000000000000000, x = 0.0000000000000000, i = 0.0000000000000000, len = 2.0000000000000000, t = 0.0000000000000000, values = []f64{1.0000000000000000, 2.0000000000000000}},
	{source = "x * 2 + 1", expected = 5.0000000000000000, x = 2.0000000000000000, i = 0.0000000000000000, len = 0.0000000000000000, t = 0.0000000000000000, values = []f64{}},
	{source = "values[0]", expected = 9.0000000000000000, x = 0.0000000000000000, i = 0.0000000000000000, len = 0.0000000000000000, t = 0.0000000000000000, values = []f64{9.0000000000000000, 8.0000000000000000}},
	{source = "x + t", expected = 6.5000000000000000, x = 2.0000000000000000, i = 0.0000000000000000, len = 0.0000000000000000, t = 4.5000000000000000, values = []f64{}},
}

ref_node_cases := []Shape_Ref_NodeCase{
	{kind = "number", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "value", ptype = "number", num = 7.0000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 7.0000000000000000}},
	{kind = "number", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "value", ptype = "number", num = -2.5000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = -2.5000000000000000}},
	{kind = "slider", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "value", ptype = "number", num = 0.50000000000000000, text = "", boolean = false},
			{name = "min", ptype = "number", num = 0.0000000000000000, text = "", boolean = false},
			{name = "max", ptype = "number", num = 1.0000000000000000, text = "", boolean = false},
			{name = "step", ptype = "number", num = 0.010000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 0.50000000000000000}},
	{kind = "slider", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "value", ptype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "min", ptype = "number", num = 0.0000000000000000, text = "", boolean = false},
			{name = "max", ptype = "number", num = 1.0000000000000000, text = "", boolean = false},
			{name = "step", ptype = "number", num = 0.010000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 1.0000000000000000}},
	{kind = "slider", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "value", ptype = "number", num = 20.000000000000000, text = "", boolean = false},
			{name = "min", ptype = "number", num = 10.000000000000000, text = "", boolean = false},
			{name = "max", ptype = "number", num = 0.0000000000000000, text = "", boolean = false},
			{name = "step", ptype = "number", num = 1.0000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 10.000000000000000}},
	{kind = "slider", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "value", ptype = "number", num = -3.0000000000000000, text = "", boolean = false},
			{name = "min", ptype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "max", ptype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "step", ptype = "number", num = 0.50000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 2.0000000000000000}},
	{kind = "time", time = 3.0000000000000000, params = []Shape_Ref_Param{
			{name = "speed", ptype = "number", num = 2.0000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 6.0000000000000000}},
	{kind = "time", time = 2.5000000000000000, params = []Shape_Ref_Param{
			{name = "speed", ptype = "number", num = 1.0000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 2.5000000000000000}},
	{kind = "time", time = 100.00000000000000, params = []Shape_Ref_Param{
			{name = "speed", ptype = "number", num = 0.0000000000000000, text = "", boolean = false},
		}, inputs = []Shape_Ref_Input{}, expected = Shape_Ref_Expected{kind = "number", num = 0.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "add", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 5.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "subtract", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 7.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 5.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "multiply", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 4.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 20.000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "divide", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 12.000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 4.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 3.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "remainder", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 7.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 1.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "power", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 8.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 256.00000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "min", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 2.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "max", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 3.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "subtract", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 7.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = -5.0000000000000000}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "divide", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 1.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "error", error = "cannot divide by zero."}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "remainder", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 1.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "error", error = "cannot divide by zero."}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "nope", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 1.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "error", error = "the operation is not known."}},
	{kind = "maths", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "multiply", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 1.0000000000000000e308, text = "", boolean = false},
			{name = "b", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "error", error = "the result is not a finite number."}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "greater", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "greater", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "less", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "less", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "greaterEqual", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "greaterEqual", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 6.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "lessEqual", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "lessEqual", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 6.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "equal", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "equal", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 4.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "notEqual", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 4.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "notEqual", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "compare", time = 0.0000000000000000, params = []Shape_Ref_Param{
			{name = "operation", ptype = "select", num = 0.0000000000000000, text = "nope", boolean = false},
		}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "number", num = 1.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "number", num = 2.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "error", error = "the operation is not known."}},
	{kind = "and", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "and", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "and", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "and", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "or", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "or", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "or", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "or", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "a", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
			{name = "b", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "not", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "value", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "not", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "value", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "if", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "condition", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "then", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "else", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
	{kind = "if", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "condition", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
			{name = "then", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
			{name = "else", vtype = "bool", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = false}},
	{kind = "noise", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "x", vtype = "number", num = 0.29999999999999999, text = "", boolean = false},
			{name = "y", vtype = "number", num = 0.69999999999999996, text = "", boolean = false},
			{name = "seed", vtype = "number", num = 5.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 0.38679880580955395}},
	{kind = "noise", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "x", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
			{name = "y", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
			{name = "seed", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 0.0000000000000000}},
	{kind = "noise", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "x", vtype = "number", num = -2.0000000000000000, text = "", boolean = false},
			{name = "y", vtype = "number", num = -1.0000000000000000, text = "", boolean = false},
			{name = "seed", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 0.85669943853281438}},
	{kind = "noise", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "x", vtype = "number", num = 0.25000000000000000, text = "", boolean = false},
			{name = "y", vtype = "number", num = 0.40000000000000002, text = "", boolean = false},
			{name = "seed", vtype = "number", num = 3.0000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 0.34328239505368241}},
	{kind = "noise", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "x", vtype = "number", num = 9.6999999999999993, text = "", boolean = false},
			{name = "y", vtype = "number", num = 3.2999999999999998, text = "", boolean = false},
			{name = "seed", vtype = "number", num = 99.000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 0.76105298769973539}},
	{kind = "noise", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "x", vtype = "number", num = 1.5000000000000000, text = "", boolean = false},
			{name = "y", vtype = "number", num = 0.0000000000000000, text = "", boolean = false},
			{name = "seed", vtype = "number", num = 42.000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 0.34683128981851041}},
	{kind = "output", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "value", vtype = "number", num = 42.000000000000000, text = "", boolean = false},
		}, expected = Shape_Ref_Expected{kind = "number", num = 42.000000000000000}},
	{kind = "output", time = 0.0000000000000000, params = []Shape_Ref_Param{}, inputs = []Shape_Ref_Input{
			{name = "value", vtype = "bool", num = 0.0000000000000000, text = "", boolean = true},
		}, expected = Shape_Ref_Expected{kind = "bool", boolean = true}},
}
