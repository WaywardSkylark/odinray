// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:math"
import "core:strconv"
import "core:strings"

MAX_FORMULA_CHARS :: 2000
MAX_FORMULA_TOKENS :: 600
MAX_FORMULA_NODES :: 600
MAX_FORMULA_DEPTH :: 100

SCOPE_MAX_NUMBERS :: 8
SCOPE_MAX_LISTS :: 2

// Known formula variable names get fixed numeric slots, so formula evaluation
// never searches the scope by name. Unknown names still work through the
// generic name arrays below.
Formula_Var :: enum u8 {
	Unknown = 0,
	X,
	Y,
	U,
	V,
	T,
	Width,
	Height,
	I,
	Len,
	Seed,
	Values,
	Z,
	Count,
}

FORMULA_SLOT_COUNT :: 14

SLOT_UNSET :: u8(0)
SLOT_NUMBER :: u8(1)
SLOT_LIST :: u8(2)

Scope :: struct {
	slot_kinds:   [FORMULA_SLOT_COUNT]u8,
	slot_numbers: [FORMULA_SLOT_COUNT]f64,
	slot_lists:   [FORMULA_SLOT_COUNT][]f64,
	num_names:    [SCOPE_MAX_NUMBERS]string,
	num_values:   [SCOPE_MAX_NUMBERS]f64,
	num_used:     [SCOPE_MAX_NUMBERS]bool,
	list_names:   [SCOPE_MAX_LISTS]string,
	list_values:  [SCOPE_MAX_LISTS][]f64,
	list_used:    [SCOPE_MAX_LISTS]bool,
}

formula_var_from_name :: proc(name: string) -> Formula_Var {
	switch name {
	case "x":
		return .X
	case "y":
		return .Y
	case "u":
		return .U
	case "v":
		return .V
	case "t":
		return .T
	case "width":
		return .Width
	case "height":
		return .Height
	case "i":
		return .I
	case "len":
		return .Len
	case "seed":
		return .Seed
	case "values":
		return .Values
	case "z":
		return .Z
	case "count":
		return .Count
	}
	return .Unknown
}

scope_set_slot_number :: #force_inline proc(s: ^Scope, slot: Formula_Var, v: f64) {
	if s == nil {
		return
	}
	idx := int(slot)
	if idx <= 0 || idx >= FORMULA_SLOT_COUNT {
		return
	}
	s.slot_kinds[idx] = SLOT_NUMBER
	s.slot_numbers[idx] = v
	s.slot_lists[idx] = nil
}

scope_set_slot_list :: proc(s: ^Scope, slot: Formula_Var, xs: []f64) {
	if s == nil {
		return
	}
	idx := int(slot)
	if idx <= 0 || idx >= FORMULA_SLOT_COUNT {
		return
	}
	s.slot_kinds[idx] = SLOT_LIST
	s.slot_numbers[idx] = 0
	s.slot_lists[idx] = xs
}

scope_set_number :: proc(s: ^Scope, name: string, v: f64) {
	if s == nil {
		return
	}
	if slot := formula_var_from_name(name); slot != .Unknown {
		scope_set_slot_number(s, slot, v)
		return
	}
	for i in 0..<SCOPE_MAX_NUMBERS {
		if s.num_used[i] && s.num_names[i] == name {
			s.num_values[i] = v
			return
		}
	}
	for i in 0..<SCOPE_MAX_LISTS {
		if s.list_used[i] && s.list_names[i] == name {
			s.list_used[i] = false
			s.list_names[i] = ""
			s.list_values[i] = nil
		}
	}
	for i in 0..<SCOPE_MAX_NUMBERS {
		if !s.num_used[i] {
			s.num_used[i] = true
			s.num_names[i] = name
			s.num_values[i] = v
			return
		}
	}
}

scope_set_list :: proc(s: ^Scope, name: string, xs: []f64) {
	if s == nil {
		return
	}
	if slot := formula_var_from_name(name); slot != .Unknown {
		scope_set_slot_list(s, slot, xs)
		return
	}
	for i in 0..<SCOPE_MAX_LISTS {
		if s.list_used[i] && s.list_names[i] == name {
			s.list_values[i] = xs
			return
		}
	}
	for i in 0..<SCOPE_MAX_NUMBERS {
		if s.num_used[i] && s.num_names[i] == name {
			s.num_used[i] = false
			s.num_names[i] = ""
			s.num_values[i] = 0
		}
	}
	for i in 0..<SCOPE_MAX_LISTS {
		if !s.list_used[i] {
			s.list_used[i] = true
			s.list_names[i] = name
			s.list_values[i] = xs
			return
		}
	}
}

scope_get :: proc(s: ^Scope, name: string) -> (kind: Value_Kind, number: f64, xs: []f64, ok: bool) {
	if s == nil {
		return .None, 0, nil, false
	}
	if slot := formula_var_from_name(name); slot != .Unknown {
		idx := int(slot)
		switch s.slot_kinds[idx] {
		case SLOT_NUMBER:
			return .Number, s.slot_numbers[idx], nil, true
		case SLOT_LIST:
			return .List, 0, s.slot_lists[idx], true
		}
		return .None, 0, nil, false
	}
	for i in 0..<SCOPE_MAX_NUMBERS {
		if s.num_used[i] && s.num_names[i] == name {
			return .Number, s.num_values[i], nil, true
		}
	}
	for i in 0..<SCOPE_MAX_LISTS {
		if s.list_used[i] && s.list_names[i] == name {
			return .List, 0, s.list_values[i], true
		}
	}
	return .None, 0, nil, false
}

Tok_Kind :: enum {
	Number,
	Name,
	Op,
	EOF,
}

Token :: struct {
	kind:   Tok_Kind,
	number: f64,
	text:   string,
	pos:    int,
}

Ast_Kind :: enum {
	Number,
	Constant,
	Boolean,
	Name,
	List,
	Unary,
	Power,
	Arithmetic,
	Comparison,
	Logical,
	Ternary,
	Index,
	Call,
}

Formula_Op :: enum u8 {
	None,
	Add,
	Sub,
	Mul,
	Div,
	Mod,
	Eq,
	Ne,
	Lt,
	Le,
	Gt,
	Ge,
	And,
	Or,
	Unary_Plus,
	Unary_Minus,
	Not,
	Pow,
}

Builtin_Fn :: enum u8 {
	Unknown,
	Sin,
	Cos,
	Tan,
	Asin,
	Acos,
	Atan,
	Abs,
	Floor,
	Ceil,
	Round,
	Sqrt,
	Exp,
	Log,
	Sign,
	Atan2,
	Pow,
	Step,
	Clamp,
	Lerp,
	Smoothstep,
	Min,
	Max,
	Len,
	Noise,
	Random,
}

Ast_Node :: struct {
	kind:    Ast_Kind,
	number:  f64,
	boolean: bool,
	name:    string,
	op:      string,
	a, b, c: int,
	start:   int,
	count:   int,
	op_code: Formula_Op,
	builtin: Builtin_Fn,
	slot:    Formula_Var,
	numeric: bool,
}

F_MAX_NUM_STACK :: 32

Num_Op :: enum u8 {
	Push_Const,
	Load_Slot,
	Neg,
	Add,
	Sub,
	Mul,
	Div,
	Mod,
	Pow,
	Add_RC,
	Sub_RC,
	Mul_RC,
	Div_RC,
	Mod_RC,
	Pow_RC,
	Add_LC,
	Sub_LC,
	Mul_LC,
	Div_LC,
	Mod_LC,
	Pow_LC,
	Call,
}

Num_Instr :: struct {
	op:        Num_Op,
	builtin:   Builtin_Fn,
	slot:      u8,
	_pad:      u8,
	arg_count: u16,
	value:     f64,
}

Num_Program :: struct {
	start:     int,
	len:       int,
	max_stack: int,
}

Num_Mode :: enum u8 {
	None,
	Number,
	List,
}

Formula :: struct {
	source:    string,
	nodes:     [dynamic]Ast_Node,
	extra:     [dynamic]int,
	names:     [dynamic]string,
	root:      int,
	num_mode:  Num_Mode,
	num_code:  [dynamic]Num_Instr,
	num_root:  Num_Program,
}

destroy_formula :: proc(f: ^Formula) {
	if f == nil {
		return
	}
	delete(f.nodes)
	delete(f.extra)
	delete(f.names)
	delete(f.num_code)
	free_owned_string(f.source)
	f^ = Formula{}
}

formula_uses_name :: proc(f: ^Formula, name: string) -> bool {
	if f == nil {
		return false
	}
	for n in f.names {
		if n == name {
			return true
		}
	}
	return false
}

formula_uses_time :: proc(f: ^Formula) -> bool {
	return formula_uses_name(f, "t")
}

is_digit_byte :: proc(c: byte) -> bool {
	return c >= '0' && c <= '9'
}

is_ident_start_byte :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

is_ident_part_byte :: proc(c: byte) -> bool {
	return is_ident_start_byte(c) || is_digit_byte(c)
}

is_op_char :: proc(c: byte) -> bool {
	switch c {
	case '+', '-', '*', '/', '%', '^', '!', '<', '>', '?', ':', ',', '(', ')', '[', ']':
		return true
	}
	return false
}

tokenize_formula :: proc(source: string, tokens: ^[dynamic]Token, err: ^Error) -> bool {
	n := len(source)
	i := 0
	for i < n {
		ch := source[i]
		if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
			i += 1
			continue
		}
		start := i

		if is_digit_byte(ch) || (ch == '.' && i+1 < n && is_digit_byte(source[i+1])) {
			j := i
			if ch == '.' {
				j += 1
				for j < n && is_digit_byte(source[j]) {
					j += 1
				}
			} else {
				for j < n && is_digit_byte(source[j]) {
					j += 1
				}
				if j < n && source[j] == '.' {
					j += 1
					for j < n && is_digit_byte(source[j]) {
						j += 1
					}
				}
			}
			if j < n && (source[j] == 'e' || source[j] == 'E') {
				k := j + 1
				if k < n && (source[k] == '+' || source[k] == '-') {
					k += 1
				}
				if k < n && is_digit_byte(source[k]) {
					j = k
					for j < n && is_digit_byte(source[j]) {
						j += 1
					}
				}
			}
			text := source[start:j]
			value, ok := strconv.parse_f64(text)
			if !ok || !is_finite_f64(value) {
				err_set(err, "The number '%s' is out of range.", text)
				return false
			}
			append(tokens, Token{kind = .Number, number = value, text = text, pos = start})
			if len(tokens) > MAX_FORMULA_TOKENS {
				err_set(err, "The formula has too many tokens.")
				return false
			}
			i = j
			continue
		}

		if is_ident_start_byte(ch) {
			j := i + 1
			for j < n && is_ident_part_byte(source[j]) {
				j += 1
			}
			text := source[start:j]
			append(tokens, Token{kind = .Name, text = text, pos = start})
			if len(tokens) > MAX_FORMULA_TOKENS {
				err_set(err, "The formula has too many tokens.")
				return false
			}
			i = j
			continue
		}

		if i+1 < n {
			two := source[i:i+2]
			if two == "||" || two == "&&" || two == "==" || two == "!=" || two == "<=" || two == ">=" {
				append(tokens, Token{kind = .Op, text = two, pos = start})
				if len(tokens) > MAX_FORMULA_TOKENS {
					err_set(err, "The formula has too many tokens.")
					return false
				}
				i += 2
				continue
			}
		}

		if is_op_char(ch) {
			one := source[start:start+1]
			append(tokens, Token{kind = .Op, text = one, pos = start})
			if len(tokens) > MAX_FORMULA_TOKENS {
				err_set(err, "The formula has too many tokens.")
				return false
			}
			i += 1
			continue
		}

		err_set(err, "Unexpected character '%s' at position %d.", source[start:start+1], start)
		return false
	}
	append(tokens, Token{kind = .EOF, text = "", pos = n})
	return true
}

Parser :: struct {
	tokens:     []Token,
	index:      int,
	node_count: int,
	depth:      int,
	nodes:      [dynamic]Ast_Node,
	extra:      [dynamic]int,
	names:      [dynamic]string,
	err:        ^Error,
	failed:     bool,
}

parser_fail :: proc(p: ^Parser, format: string, args: ..any) {
	if p.failed {
		return
	}
	p.failed = true
	err_set(p.err, format, ..args)
}

parser_peek :: proc(p: ^Parser) -> Token {
	if p.index >= 0 && p.index < len(p.tokens) {
		return p.tokens[p.index]
	}
	return Token{kind = .EOF}
}

parser_next :: proc(p: ^Parser) -> Token {
	t := parser_peek(p)
	if p.index < len(p.tokens) {
		p.index += 1
	}
	return t
}

parser_is_op :: proc(p: ^Parser, op: string) -> bool {
	t := parser_peek(p)
	return t.kind == .Op && t.text == op
}

parser_match_op :: proc(p: ^Parser, op: string) -> bool {
	if parser_is_op(p, op) {
		p.index += 1
		return true
	}
	return false
}

parser_expect_op :: proc(p: ^Parser, op: string, message: string) -> bool {
	if parser_match_op(p, op) {
		return true
	}
	parser_fail(p, "%s", message)
	return false
}

parser_enter_depth :: proc(p: ^Parser) {
	p.depth += 1
	if p.depth > MAX_FORMULA_DEPTH {
		parser_fail(p, "The formula is nested too deeply.")
	}
}

parser_leave_depth :: proc(p: ^Parser) {
	p.depth -= 1
}

parser_add_node :: proc(p: ^Parser, n: Ast_Node) -> int {
	p.node_count += 1
	if p.node_count > MAX_FORMULA_NODES {
		parser_fail(p, "The formula has too many parts.")
		return -1
	}
	append(&p.nodes, n)
	return len(p.nodes) - 1
}

parser_add_name :: proc(p: ^Parser, name: string) {
	for n in p.names {
		if n == name {
			return
		}
	}
	append(&p.names, name)
}

parse_primary :: proc(p: ^Parser) -> int {
	tok := parser_peek(p)
	if tok.kind == .Number {
		parser_next(p)
		return parser_add_node(p, Ast_Node{kind = .Number, number = tok.number})
	}
	if tok.kind == .Op && tok.text == "(" {
		parser_next(p)
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		expr := parse_conditional(p)
		parser_leave_depth(p)
		if p.failed {
			return -1
		}
		if !parser_expect_op(p, ")", "Expected ')'.") {
			return -1
		}
		return expr
	}
	if tok.kind == .Op && tok.text == "[" {
		parser_next(p)
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		items := make([dynamic]int)
		if !parser_is_op(p, "]") {
			for {
				item := parse_conditional(p)
				if p.failed {
					delete(items)
					return -1
				}
				append(&items, item)
				if parser_match_op(p, ",") {
					continue
				}
				break
			}
		}
		parser_leave_depth(p)
		if !parser_expect_op(p, "]", "Expected ']'.") {
			delete(items)
			return -1
		}
		start := len(p.extra)
		for it in items {
			append(&p.extra, it)
		}
		count := len(items)
		delete(items)
		return parser_add_node(p, Ast_Node{kind = .List, start = start, count = count})
	}
	if tok.kind == .Name {
		parser_next(p)
		if tok.text == "true" {
			return parser_add_node(p, Ast_Node{kind = .Boolean, boolean = true})
		}
		if tok.text == "false" {
			return parser_add_node(p, Ast_Node{kind = .Boolean, boolean = false})
		}
		if parser_is_op(p, "(") {
			parser_next(p)
			parser_enter_depth(p)
			if p.failed {
				return -1
			}
			args := make([dynamic]int)
			if !parser_is_op(p, ")") {
				for {
					arg := parse_conditional(p)
					if p.failed {
						delete(args)
						return -1
					}
					append(&args, arg)
					if parser_match_op(p, ",") {
						continue
					}
					break
				}
			}
			parser_leave_depth(p)
			if !parser_expect_op(p, ")", "Expected ')'.") {
				delete(args)
				return -1
			}
			start := len(p.extra)
			for arg in args {
				append(&p.extra, arg)
			}
			count := len(args)
			delete(args)
			return parser_add_node(p, Ast_Node{kind = .Call, name = tok.text, start = start, count = count})
		}
		parser_add_name(p, tok.text)
		return parser_add_node(p, Ast_Node{kind = .Name, name = tok.text})
	}
	parser_fail(p, "Expected a value.")
	return -1
}

parse_postfix :: proc(p: ^Parser) -> int {
	expr := parse_primary(p)
	if p.failed {
		return -1
	}
	for parser_is_op(p, "[") {
		parser_next(p)
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		index := parse_conditional(p)
		parser_leave_depth(p)
		if p.failed {
			return -1
		}
		if !parser_expect_op(p, "]", "Expected ']'.") {
			return -1
		}
		expr = parser_add_node(p, Ast_Node{kind = .Index, a = expr, b = index})
		if p.failed {
			return -1
		}
	}
	return expr
}

parse_power :: proc(p: ^Parser) -> int {
	base := parse_postfix(p)
	if p.failed {
		return -1
	}
	if parser_match_op(p, "^") {
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		exponent := parse_unary(p)
		parser_leave_depth(p)
		if p.failed {
			return -1
		}
		return parser_add_node(p, Ast_Node{kind = .Power, op = "^", a = base, b = exponent})
	}
	return base
}

parse_unary :: proc(p: ^Parser) -> int {
	tok := parser_peek(p)
	if tok.kind == .Op && (tok.text == "+" || tok.text == "-" || tok.text == "!") {
		parser_next(p)
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		arg := parse_unary(p)
		parser_leave_depth(p)
		if p.failed {
			return -1
		}
		return parser_add_node(p, Ast_Node{kind = .Unary, op = tok.text, a = arg})
	}
	return parse_power(p)
}

parse_multiplicative :: proc(p: ^Parser) -> int {
	left := parse_unary(p)
	if p.failed {
		return -1
	}
	for parser_is_op(p, "*") || parser_is_op(p, "/") || parser_is_op(p, "%") {
		op := parser_next(p).text
		right := parse_unary(p)
		if p.failed {
			return -1
		}
		left = parser_add_node(p, Ast_Node{kind = .Arithmetic, op = op, a = left, b = right})
		if p.failed {
			return -1
		}
	}
	return left
}

parse_additive :: proc(p: ^Parser) -> int {
	left := parse_multiplicative(p)
	if p.failed {
		return -1
	}
	for parser_is_op(p, "+") || parser_is_op(p, "-") {
		op := parser_next(p).text
		right := parse_multiplicative(p)
		if p.failed {
			return -1
		}
		left = parser_add_node(p, Ast_Node{kind = .Arithmetic, op = op, a = left, b = right})
		if p.failed {
			return -1
		}
	}
	return left
}

is_comparison_op :: proc(op: string) -> bool {
	return op == "==" || op == "!=" || op == "<" || op == "<=" || op == ">" || op == ">="
}

parse_comparison :: proc(p: ^Parser) -> int {
	left := parse_additive(p)
	if p.failed {
		return -1
	}
	for {
		t := parser_peek(p)
		if t.kind != .Op || !is_comparison_op(t.text) {
			break
		}
		op := parser_next(p).text
		right := parse_additive(p)
		if p.failed {
			return -1
		}
		left = parser_add_node(p, Ast_Node{kind = .Comparison, op = op, a = left, b = right})
		if p.failed {
			return -1
		}
	}
	return left
}

parse_and :: proc(p: ^Parser) -> int {
	left := parse_comparison(p)
	if p.failed {
		return -1
	}
	for parser_match_op(p, "&&") {
		right := parse_comparison(p)
		if p.failed {
			return -1
		}
		left = parser_add_node(p, Ast_Node{kind = .Logical, op = "&&", a = left, b = right})
		if p.failed {
			return -1
		}
	}
	return left
}

parse_or :: proc(p: ^Parser) -> int {
	left := parse_and(p)
	if p.failed {
		return -1
	}
	for parser_match_op(p, "||") {
		right := parse_and(p)
		if p.failed {
			return -1
		}
		left = parser_add_node(p, Ast_Node{kind = .Logical, op = "||", a = left, b = right})
		if p.failed {
			return -1
		}
	}
	return left
}

parse_conditional :: proc(p: ^Parser) -> int {
	cond := parse_or(p)
	if p.failed {
		return -1
	}
	if parser_match_op(p, "?") {
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		when_true := parse_conditional(p)
		parser_leave_depth(p)
		if p.failed {
			return -1
		}
		if !parser_expect_op(p, ":", "Expected ':'.") {
			return -1
		}
		parser_enter_depth(p)
		if p.failed {
			return -1
		}
		when_false := parse_conditional(p)
		parser_leave_depth(p)
		if p.failed {
			return -1
		}
		return parser_add_node(p, Ast_Node{kind = .Ternary, a = cond, b = when_true, c = when_false})
	}
	return cond
}

builtin_from_name :: proc(name: string) -> Builtin_Fn {
	switch name {
	case "sin":
		return .Sin
	case "cos":
		return .Cos
	case "tan":
		return .Tan
	case "asin":
		return .Asin
	case "acos":
		return .Acos
	case "atan":
		return .Atan
	case "abs":
		return .Abs
	case "floor":
		return .Floor
	case "ceil":
		return .Ceil
	case "round":
		return .Round
	case "sqrt":
		return .Sqrt
	case "exp":
		return .Exp
	case "log":
		return .Log
	case "sign":
		return .Sign
	case "atan2":
		return .Atan2
	case "pow":
		return .Pow
	case "step":
		return .Step
	case "clamp":
		return .Clamp
	case "lerp":
		return .Lerp
	case "smoothstep":
		return .Smoothstep
	case "min":
		return .Min
	case "max":
		return .Max
	case "len":
		return .Len
	case "noise":
		return .Noise
	case "random":
		return .Random
	}
	return .Unknown
}

// Resolve operators, builtin functions, constants, and hot variable names once
// at compile time so evaluation has no text comparisons on its hot path.
resolve_ast_nodes :: proc(nodes: []Ast_Node, extra: []int) {
	for &n in nodes {
		switch n.kind {
		case .Number, .Constant, .Boolean, .List, .Ternary, .Index:
		case .Name:
			switch n.name {
			case "x":
				n.slot = .X
			case "y":
				n.slot = .Y
			case "u":
				n.slot = .U
			case "v":
				n.slot = .V
			case "t":
				n.slot = .T
			case "width":
				n.slot = .Width
			case "height":
				n.slot = .Height
			case "i":
				n.slot = .I
			case "len":
				n.slot = .Len
			case "seed":
				n.slot = .Seed
			case "values":
				n.slot = .Values
			case "z":
				n.slot = .Z
			case "count":
				n.slot = .Count
			case "pi":
				n.kind = .Constant
				n.number = math.PI
				n.slot = .Unknown
			case "tau":
				n.kind = .Constant
				n.number = math.PI * 2
				n.slot = .Unknown
			case "e":
				n.kind = .Constant
				n.number = math.E
				n.slot = .Unknown
			case:
				n.slot = .Unknown
			}
		case .Unary:
			switch n.op {
			case "+":
				n.op_code = .Unary_Plus
			case "-":
				n.op_code = .Unary_Minus
			case "!":
				n.op_code = .Not
			}
		case .Power:
			n.op_code = .Pow
		case .Arithmetic:
			switch n.op {
			case "+":
				n.op_code = .Add
			case "-":
				n.op_code = .Sub
			case "*":
				n.op_code = .Mul
			case "/":
				n.op_code = .Div
			case "%":
				n.op_code = .Mod
			}
		case .Comparison:
			switch n.op {
			case "==":
				n.op_code = .Eq
			case "!=":
				n.op_code = .Ne
			case "<":
				n.op_code = .Lt
			case "<=":
				n.op_code = .Le
			case ">":
				n.op_code = .Gt
			case ">=":
				n.op_code = .Ge
			}
		case .Logical:
			switch n.op {
			case "&&":
				n.op_code = .And
			case "||":
				n.op_code = .Or
			}
		case .Call:
			n.builtin = builtin_from_name(n.name)
		}

		// Mark expressions that are guaranteed to evaluate to a number so the
		// evaluator can use the compact numeric path without generic values.
		switch n.kind {
		case .Number, .Constant:
			n.numeric = true
		case .Name:
			n.numeric = n.slot != .Unknown && n.slot != .Values
		case .Unary:
			n.numeric = (n.op_code == .Unary_Plus || n.op_code == .Unary_Minus) &&
				n.a >= 0 && n.a < len(nodes) && nodes[n.a].numeric
		case .Power:
			n.numeric = n.a >= 0 && n.a < len(nodes) && nodes[n.a].numeric &&
				n.b >= 0 && n.b < len(nodes) && nodes[n.b].numeric
		case .Arithmetic:
			n.numeric = n.a >= 0 && n.a < len(nodes) && nodes[n.a].numeric &&
				n.b >= 0 && n.b < len(nodes) && nodes[n.b].numeric
		case .Call:
			if n.builtin == .Unknown || n.builtin == .Len {
				n.numeric = false
			} else {
				all_numeric := true
				for i in 0..<n.count {
					ei := n.start + i
					if ei < 0 || ei >= len(extra) {
						all_numeric = false
						break
					}
					ci := extra[ei]
					if ci < 0 || ci >= len(nodes) || !nodes[ci].numeric {
						all_numeric = false
						break
					}
				}
				n.numeric = all_numeric
			}
		case .Boolean, .List, .Comparison, .Logical, .Ternary, .Index:
			n.numeric = false
		}
	}
}

builtin_arity_ok :: proc(code: Builtin_Fn, count: int) -> bool {
	switch code {
	case .Unknown, .Len:
		return false
	case .Sin, .Cos, .Tan, .Asin, .Acos, .Atan, .Abs, .Floor, .Ceil,
		.Round, .Sqrt, .Exp, .Log, .Sign:
		return count == 1
	case .Atan2, .Pow, .Step:
		return count == 2
	case .Clamp, .Lerp, .Smoothstep:
		return count == 3
	case .Min, .Max:
		return count >= 1
	case .Noise:
		return count >= 1 && count <= 3
	case .Random:
		return count == 1 || count == 3
	}
	return false
}

num_raise_stack :: proc(max_stack: ^int, depth: int) -> bool {
	if depth > max_stack^ {
		max_stack^ = depth
	}
	return depth <= F_MAX_NUM_STACK
}

binary_num_ops :: proc(op_code: Formula_Op) -> (base, rc, lc: Num_Op, ok: bool) {
	#partial switch op_code {
	case .Add:
		return .Add, .Add_RC, .Add_LC, true
	case .Sub:
		return .Sub, .Sub_RC, .Sub_LC, true
	case .Mul:
		return .Mul, .Mul_RC, .Mul_LC, true
	case .Div:
		return .Div, .Div_RC, .Div_LC, true
	case .Mod:
		return .Mod, .Mod_RC, .Mod_LC, true
	case .Pow:
		return .Pow, .Pow_RC, .Pow_LC, true
	}
	return .Add, .Add_RC, .Add_LC, false
}

node_is_const :: proc(f: ^Formula, idx: int) -> bool {
	if idx < 0 || idx >= len(f.nodes) {
		return false
	}
	k := f.nodes[idx].kind
	return k == .Number || k == .Constant
}

compile_num_binary :: proc(f: ^Formula, n: Ast_Node, code: ^[dynamic]Num_Instr, depth: int, max_stack: ^int) -> bool {
	base, rc, lc, ok := binary_num_ops(n.op_code)
	if !ok {
		return false
	}
	left_const := node_is_const(f, n.a)
	right_const := node_is_const(f, n.b)
	if right_const {
		if !compile_num_node(f, n.a, code, depth, max_stack) {
			return false
		}
		append(code, Num_Instr{op = rc, value = f.nodes[n.b].number})
		return true
	}
	if left_const {
		if !compile_num_node(f, n.b, code, depth, max_stack) {
			return false
		}
		append(code, Num_Instr{op = lc, value = f.nodes[n.a].number})
		return true
	}
	if !compile_num_node(f, n.a, code, depth, max_stack) {
		return false
	}
	if !compile_num_node(f, n.b, code, depth+1, max_stack) {
		return false
	}
	append(code, Num_Instr{op = base})
	return true
}

compile_num_node :: proc(f: ^Formula, idx: int, code: ^[dynamic]Num_Instr, depth: int, max_stack: ^int) -> bool {
	if idx < 0 || idx >= len(f.nodes) {
		return false
	}
	n := f.nodes[idx]
	if !n.numeric {
		return false
	}
	switch n.kind {
	case .Number, .Constant:
		if !num_raise_stack(max_stack, depth+1) {
			return false
		}
		append(code, Num_Instr{op = .Push_Const, value = n.number})
		return true
	case .Name:
		if n.slot == .Unknown || n.slot == .Values {
			return false
		}
		if !num_raise_stack(max_stack, depth+1) {
			return false
		}
		append(code, Num_Instr{op = .Load_Slot, slot = u8(n.slot)})
		return true
	case .Unary:
		if !compile_num_node(f, n.a, code, depth, max_stack) {
			return false
		}
		if n.op_code == .Unary_Minus {
			append(code, Num_Instr{op = .Neg})
		} else if n.op_code != .Unary_Plus {
			return false
		}
		return true
	case .Power:
		return compile_num_binary(f, n, code, depth, max_stack)
	case .Arithmetic:
		return compile_num_binary(f, n, code, depth, max_stack)
	case .Call:
		if !builtin_arity_ok(n.builtin, n.count) {
			return false
		}
		for i in 0..<n.count {
			child := f.extra[n.start+i]
			if !compile_num_node(f, child, code, depth+i, max_stack) {
				return false
			}
		}
		if !num_raise_stack(max_stack, depth+n.count) {
			return false
		}
		append(code, Num_Instr{op = .Call, builtin = n.builtin, arg_count = u16(n.count)})
		return true
	case .Boolean, .List, .Comparison, .Logical, .Ternary, .Index:
		return false
	}
	return false
}

compile_numeric_program :: proc(f: ^Formula) {
	if f == nil || f.root < 0 || f.root >= len(f.nodes) {
		return
	}
	root := &f.nodes[f.root]
	if root.kind == .List {
		if root.count > F_INLINE_LIST_MAX {
			return
		}
		code := make([dynamic]Num_Instr)
		max_st := 0
		ok := true
		for i in 0..<root.count {
			child := f.extra[root.start+i]
			if !compile_num_node(f, child, &code, i, &max_st) {
				ok = false
				break
			}
		}
		if !ok {
			delete(code)
			return
		}
		f.num_code = code
		f.num_root = Num_Program{start = 0, len = len(code), max_stack = max_st}
		f.num_mode = .List
		return
	}
	if root.numeric {
		code := make([dynamic]Num_Instr)
		max_st := 0
		if !compile_num_node(f, f.root, &code, 0, &max_st) {
			delete(code)
			return
		}
		f.num_code = code
		f.num_root = Num_Program{start = 0, len = len(code), max_stack = max_st}
		f.num_mode = .Number
	}
}

compile_formula :: proc(source: string, err: ^Error) -> (f: Formula, ok: bool) {
	err_clear(err)
	trimmed := strings.trim_space(source)
	if len(trimmed) == 0 {
		err_set(err, "The formula is empty.")
		return Formula{}, false
	}
	if len(trimmed) > MAX_FORMULA_CHARS {
		err_set(err, "The formula is too long.")
		return Formula{}, false
	}
	owned_source := strings.clone(trimmed)
	tokens := make([dynamic]Token)
	if !tokenize_formula(owned_source, &tokens, err) {
		delete(tokens)
		free_owned_string(owned_source)
		return Formula{}, false
	}
	parser := Parser{
		tokens  = tokens[:],
		nodes   = make([dynamic]Ast_Node),
		extra   = make([dynamic]int),
		names   = make([dynamic]string),
		err     = err,
	}
	root := parse_conditional(&parser)
	if !parser.failed {
		tok := parser_peek(&parser)
		if tok.kind != .EOF {
			parser_fail(&parser, "Unexpected '%s' at position %d.", tok.text, tok.pos)
		}
	}
	if parser.failed {
		delete(parser.nodes)
		delete(parser.extra)
		delete(parser.names)
		delete(tokens)
		free_owned_string(owned_source)
		return Formula{}, false
	}
	delete(tokens)
	resolve_ast_nodes(parser.nodes[:], parser.extra[:])
	result := Formula{
		source = owned_source,
		nodes  = parser.nodes,
		extra  = parser.extra,
		names  = parser.names,
		root   = root,
	}
	compile_numeric_program(&result)
	return result, true
}

// ---- Formula evaluation ----

F_INLINE_LIST_MAX :: 4
F_MAX_STACK_ARGS :: 8

F_Value :: struct {
	kind:        Value_Kind,
	number:      f64,
	boolean:     bool,
	list:        []f64,
	inline:      [F_INLINE_LIST_MAX]f64,
	inline_len:  int,
	list_inline: bool,
	owned:       bool,
}

f_value_list_data :: proc(v: ^F_Value) -> []f64 {
	if v.list_inline {
		return v.inline[:v.inline_len]
	}
	return v.list
}

f_value_destroy :: proc(v: ^F_Value) {
	if v == nil {
		return
	}
	if v.kind == .List && v.owned && !v.list_inline && v.list != nil {
		delete(v.list)
	}
	v^ = F_Value{}
}

f_truthy :: proc(v: ^F_Value, err: ^Error) -> (bool, bool) {
	if v.kind == .Boolean {
		return v.boolean, true
	}
	if v.kind == .Number {
		return v.number != 0, true
	}
	err_set(err, "Expected true/false or a number for a condition.")
	return false, false
}

formula_check_numbers :: proc(name: string, args: []F_Value, err: ^Error) -> bool {
	for i in 0..<len(args) {
		if args[i].kind != .Number {
			err_set(err, "%s expects a number.", name)
			return false
		}
	}
	return true
}

// The checked arguments of a call, handed to the one place that does the maths.
call_builtin_numbers :: proc(code: Builtin_Fn, args: []F_Value) -> F_Value {
	numbers: [MAX_FORMULA_NODES]f64 = ---
	for arg, i in args do numbers[i] = arg.number
	return F_Value{kind = .Number, number = apply_builtin_number(code, numbers[:len(args)])}
}

call_builtin :: proc(code: Builtin_Fn, name: string, args: []F_Value, err: ^Error) -> (F_Value, bool) {
	switch code {
	case .Unknown:
		err_set(err, "Unknown function '%s'.", name)
		return F_Value{}, false

	case .Sin, .Cos, .Tan, .Asin, .Acos, .Atan, .Abs, .Floor, .Ceil,
		.Round, .Sqrt, .Exp, .Log, .Sign:
		if len(args) != 1 {
			err_set(err, "%s expects 1 value, got %d.", name, len(args))
			return F_Value{}, false
		}
		if !formula_check_numbers(name, args, err) {
			return F_Value{}, false
		}
		return call_builtin_numbers(code, args), true

	case .Atan2, .Pow, .Step:
		if len(args) != 2 {
			err_set(err, "%s expects 2 values, got %d.", name, len(args))
			return F_Value{}, false
		}
		if !formula_check_numbers(name, args, err) {
			return F_Value{}, false
		}
		return call_builtin_numbers(code, args), true

	case .Clamp, .Lerp, .Smoothstep:
		if len(args) != 3 {
			err_set(err, "%s expects 3 values, got %d.", name, len(args))
			return F_Value{}, false
		}
		if !formula_check_numbers(name, args, err) {
			return F_Value{}, false
		}
		return call_builtin_numbers(code, args), true

	case .Min, .Max:
		if len(args) < 1 {
			err_set(err, "%s expects at least 1 value, got %d.", name, len(args))
			return F_Value{}, false
		}
		if !formula_check_numbers(name, args, err) {
			return F_Value{}, false
		}
		return call_builtin_numbers(code, args), true

	case .Len:
		if len(args) != 1 {
			err_set(err, "len expects 1 value, got %d.", len(args))
			return F_Value{}, false
		}
		if args[0].kind != .List {
			err_set(err, "len expects a list.")
			return F_Value{}, false
		}
		xs := f_value_list_data(&args[0])
		return F_Value{kind = .Number, number = f64(len(xs))}, true

	case .Noise:
		if len(args) < 1 || len(args) > 3 {
			err_set(err, "noise expects 1, 2, or 3 values, got %d.", len(args))
			return F_Value{}, false
		}
		if !formula_check_numbers("noise", args, err) {
			return F_Value{}, false
		}
		return call_builtin_numbers(code, args), true

	case .Random:
		if len(args) != 1 && len(args) != 3 {
			err_set(err, "random expects 1 value (n) or 3 (low, high, n), got %d.", len(args))
			return F_Value{}, false
		}
		if !formula_check_numbers("random", args, err) {
			return F_Value{}, false
		}
		return call_builtin_numbers(code, args), true
	}

	err_set(err, "Unknown function '%s'.", name)
	return F_Value{}, false
}

apply_builtin_number :: #force_inline proc(code: Builtin_Fn, args: []f64) -> f64 #no_bounds_check {
	#partial switch code {
	case .Sin:
		return math.sin(args[0])
	case .Cos:
		return math.cos(args[0])
	case .Tan:
		return math.tan(args[0])
	case .Asin:
		return math.asin(args[0])
	case .Acos:
		return math.acos(args[0])
	case .Atan:
		return math.atan(args[0])
	case .Abs:
		return math.abs(args[0])
	case .Floor:
		return math.floor(args[0])
	case .Ceil:
		return math.ceil(args[0])
	case .Round:
		return js_round(args[0])
	case .Sqrt:
		return math.sqrt(args[0])
	case .Exp:
		return math.exp(args[0])
	case .Log:
		return math.ln(args[0])
	case .Sign:
		v := args[0]
		if v == 0 {
			return 0
		} else if math.is_nan(v) {
			return math.nan_f64()
		} else if v > 0 {
			return 1
		}
		return -1
	case .Atan2:
		return math.atan2(args[0], args[1])
	case .Pow:
		return math.pow(args[0], args[1])
	case .Step:
		return args[1] >= args[0] ? 1 : 0
	case .Clamp:
		return js_min2(js_max2(args[0], args[1]), args[2])
	case .Lerp:
		a := args[0]
		b := args[1]
		c := args[2]
		return a + (b-a)*c
	case .Smoothstep:
		a := args[0]
		b := args[1]
		c := args[2]
		if a == b {
			return c < a ? 0 : 1
		}
		t := (c-a)/(b-a)
		if t <= 0 {
			return 0
		} else if t >= 1 {
			return 1
		}
		return t*t*(3-2*t)
	case .Min:
		res := args[0]
		for i in 1..<len(args) {
			res = js_min2(res, args[i])
		}
		return res
	case .Max:
		res := args[0]
		for i in 1..<len(args) {
			res = js_max2(res, args[i])
		}
		return res
	case .Noise:
		x := args[0]
		y: f64 = 0
		seed: f64 = 0
		if len(args) >= 2 {
			y = args[1]
		}
		if len(args) >= 3 {
			seed = args[2]
		}
		return noise2(x, y, seed)
	case .Random:
		if len(args) == 1 do return random_at(args[0])
		return args[0] + (args[1] - args[0]) * random_at(args[2])
	case .Unknown, .Len:
		return 0
	}
	return 0
}

eval_num_program :: #force_inline proc(f: ^Formula, prog: Num_Program, scope: ^Scope, stack: []f64) -> (int, bool) #no_bounds_check {
	sp := 0
	pc := prog.start
	end := prog.start + prog.len
	for pc < end {
		ins := f.num_code[pc]
		pc += 1
		switch ins.op {
		case .Push_Const:
			stack[sp] = ins.value
			sp += 1
		case .Load_Slot:
			si := int(ins.slot)
			if scope == nil || scope.slot_kinds[si] != SLOT_NUMBER {
				return 0, false
			}
			stack[sp] = scope.slot_numbers[si]
			sp += 1
		case .Neg:
			stack[sp-1] = -stack[sp-1]
		case .Add:
			stack[sp-2] = stack[sp-2] + stack[sp-1]
			sp -= 1
		case .Sub:
			stack[sp-2] = stack[sp-2] - stack[sp-1]
			sp -= 1
		case .Mul:
			stack[sp-2] = stack[sp-2] * stack[sp-1]
			sp -= 1
		case .Div:
			stack[sp-2] = stack[sp-2] / stack[sp-1]
			sp -= 1
		case .Mod:
			stack[sp-2] = math.mod(stack[sp-2], stack[sp-1])
			sp -= 1
		case .Pow:
			stack[sp-2] = math.pow(stack[sp-2], stack[sp-1])
			sp -= 1
		case .Add_RC:
			stack[sp-1] = stack[sp-1] + ins.value
		case .Sub_RC:
			stack[sp-1] = stack[sp-1] - ins.value
		case .Mul_RC:
			stack[sp-1] = stack[sp-1] * ins.value
		case .Div_RC:
			stack[sp-1] = stack[sp-1] / ins.value
		case .Mod_RC:
			stack[sp-1] = math.mod(stack[sp-1], ins.value)
		case .Pow_RC:
			stack[sp-1] = math.pow(stack[sp-1], ins.value)
		case .Add_LC:
			stack[sp-1] = ins.value + stack[sp-1]
		case .Sub_LC:
			stack[sp-1] = ins.value - stack[sp-1]
		case .Mul_LC:
			stack[sp-1] = ins.value * stack[sp-1]
		case .Div_LC:
			stack[sp-1] = ins.value / stack[sp-1]
		case .Mod_LC:
			stack[sp-1] = math.mod(ins.value, stack[sp-1])
		case .Pow_LC:
			stack[sp-1] = math.pow(ins.value, stack[sp-1])
		case .Call:
			nargs := int(ins.arg_count)
			arg_start := sp - nargs
			res := apply_builtin_number(ins.builtin, stack[arg_start:sp])
			stack[arg_start] = res
			sp = arg_start + 1
		}
	}
	return sp, true
}

eval_node :: proc(f: ^Formula, idx: int, scope: ^Scope, err: ^Error) -> (F_Value, bool) {
	if idx < 0 || idx >= len(f.nodes) {
		err_set(err, "The formula could not be compiled.")
		return F_Value{}, false
	}
	n := &f.nodes[idx]
	switch n.kind {
	case .Number, .Constant:
		return F_Value{kind = .Number, number = n.number}, true

	case .Boolean:
		return F_Value{kind = .Boolean, boolean = n.boolean}, true

	case .Name:
		if n.slot != .Unknown {
			if scope != nil {
				si := int(n.slot)
				kind := scope.slot_kinds[si]
				if kind == SLOT_NUMBER {
					return F_Value{kind = .Number, number = scope.slot_numbers[si]}, true
				}
				if kind == SLOT_LIST {
					return F_Value{kind = .List, list = scope.slot_lists[si]}, true
				}
			}
			err_set(err, "Unknown name '%s'.", n.name)
			return F_Value{}, false
		}
		sk, sn, sx, sok := scope_get(scope, n.name)
		if sok {
			if sk == .List {
				return F_Value{kind = .List, list = sx}, true
			}
			return F_Value{kind = .Number, number = sn}, true
		}
		err_set(err, "Unknown name '%s'.", n.name)
		return F_Value{}, false

	case .List:
		count := n.count
		if count <= F_INLINE_LIST_MAX {
			res := F_Value{kind = .List, list_inline = true, inline_len = count}
			for i in 0..<count {
				child := f.extra[n.start+i]
				ev, ok := eval_node(f, child, scope, err)
				if !ok {
					return F_Value{}, false
				}
				if ev.kind != .Number {
					f_value_destroy(&ev)
					err_set(err, "Lists can only contain numbers.")
					return F_Value{}, false
				}
				res.inline[i] = ev.number
			}
			return res, true
		}
		res := F_Value{kind = .List, owned = true}
		res.list = make([]f64, count)
		for i in 0..<count {
			child := f.extra[n.start+i]
			ev, ok := eval_node(f, child, scope, err)
			if !ok {
				f_value_destroy(&res)
				return F_Value{}, false
			}
			if ev.kind != .Number {
				f_value_destroy(&ev)
				f_value_destroy(&res)
				err_set(err, "Lists can only contain numbers.")
				return F_Value{}, false
			}
			res.list[i] = ev.number
		}
		return res, true

	case .Unary:
		arg, ok := eval_node(f, n.a, scope, err)
		if !ok {
			return F_Value{}, false
		}
		if n.op_code == .Not {
			truthy, tok := f_truthy(&arg, err)
			f_value_destroy(&arg)
			if !tok {
				return F_Value{}, false
			}
			return F_Value{kind = .Boolean, boolean = !truthy}, true
		}
		if arg.kind != .Number {
			f_value_destroy(&arg)
			err_set(err, "The '%s' operator needs a number.", n.op)
			return F_Value{}, false
		}
		v := arg.number
		if n.op_code == .Unary_Minus {
			return F_Value{kind = .Number, number = -v}, true
		}
		return F_Value{kind = .Number, number = v}, true

	case .Power:
		a, aok := eval_node(f, n.a, scope, err)
		if !aok {
			return F_Value{}, false
		}
		b, bok := eval_node(f, n.b, scope, err)
		if !bok {
			f_value_destroy(&a)
			return F_Value{}, false
		}
		if a.kind != .Number || b.kind != .Number {
			f_value_destroy(&a)
			f_value_destroy(&b)
			err_set(err, "The '^' operator needs numbers.")
			return F_Value{}, false
		}
		return F_Value{kind = .Number, number = math.pow(a.number, b.number)}, true

	case .Arithmetic:
		a, aok := eval_node(f, n.a, scope, err)
		if !aok {
			return F_Value{}, false
		}
		b, bok := eval_node(f, n.b, scope, err)
		if !bok {
			f_value_destroy(&a)
			return F_Value{}, false
		}
		if a.kind != .Number || b.kind != .Number {
			f_value_destroy(&a)
			f_value_destroy(&b)
			err_set(err, "The '%s' operator needs numbers.", n.op)
			return F_Value{}, false
		}
		res: f64
		#partial switch n.op_code {
		case .Add:
			res = a.number + b.number
		case .Sub:
			res = a.number - b.number
		case .Mul:
			res = a.number * b.number
		case .Div:
			res = a.number / b.number
		case .Mod:
			res = math.mod(a.number, b.number)
		case:
			res = math.nan_f64()
		}
		return F_Value{kind = .Number, number = res}, true

	case .Comparison:
		a, aok := eval_node(f, n.a, scope, err)
		if !aok {
			return F_Value{}, false
		}
		b, bok := eval_node(f, n.b, scope, err)
		if !bok {
			f_value_destroy(&a)
			return F_Value{}, false
		}
		if a.kind != .Number || b.kind != .Number {
			f_value_destroy(&a)
			f_value_destroy(&b)
			err_set(err, "The '%s' operator needs numbers on both sides.", n.op)
			return F_Value{}, false
		}
		av := a.number
		bv := b.number
		res := false
		#partial switch n.op_code {
		case .Eq:
			res = av == bv
		case .Ne:
			res = av != bv
		case .Lt:
			res = av < bv
		case .Le:
			res = av <= bv
		case .Gt:
			res = av > bv
		case .Ge:
			res = av >= bv
		case:
		}
		return F_Value{kind = .Boolean, boolean = res}, true

	case .Logical:
		lv, lok := eval_node(f, n.a, scope, err)
		if !lok {
			return F_Value{}, false
		}
		ltruth, ltok := f_truthy(&lv, err)
		f_value_destroy(&lv)
		if !ltok {
			return F_Value{}, false
		}
		if n.op_code == .And {
			if !ltruth {
				return F_Value{kind = .Boolean, boolean = false}, true
			}
			rv, rok := eval_node(f, n.b, scope, err)
			if !rok {
				return F_Value{}, false
			}
			rtruth, rtok := f_truthy(&rv, err)
			f_value_destroy(&rv)
			if !rtok {
				return F_Value{}, false
			}
			return F_Value{kind = .Boolean, boolean = rtruth}, true
		}
		if ltruth {
			return F_Value{kind = .Boolean, boolean = true}, true
		}
		rv, rok := eval_node(f, n.b, scope, err)
		if !rok {
			return F_Value{}, false
		}
		rtruth, rtok := f_truthy(&rv, err)
		f_value_destroy(&rv)
		if !rtok {
			return F_Value{}, false
		}
		return F_Value{kind = .Boolean, boolean = rtruth}, true

	case .Ternary:
		cv, cok := eval_node(f, n.a, scope, err)
		if !cok {
			return F_Value{}, false
		}
		ctruth, ctok := f_truthy(&cv, err)
		f_value_destroy(&cv)
		if !ctok {
			return F_Value{}, false
		}
		if ctruth {
			return eval_node(f, n.b, scope, err)
		}
		return eval_node(f, n.c, scope, err)

	case .Index:
		obj, ook := eval_node(f, n.a, scope, err)
		if !ook {
			return F_Value{}, false
		}
		if obj.kind != .List {
			f_value_destroy(&obj)
			err_set(err, "Only a list can be indexed.")
			return F_Value{}, false
		}
		idxv, iok := eval_node(f, n.b, scope, err)
		if !iok {
			f_value_destroy(&obj)
			return F_Value{}, false
		}
		if idxv.kind != .Number {
			f_value_destroy(&obj)
			f_value_destroy(&idxv)
			err_set(err, "A list index must be a number.")
			return F_Value{}, false
		}
		index := idxv.number
		if !is_finite_f64(index) || math.trunc(index) != index {
			f_value_destroy(&obj)
			f_value_destroy(&idxv)
			err_set(err, "A list index must be a whole number.")
			return F_Value{}, false
		}
		xs := f_value_list_data(&obj)
		if index < 0 || index >= f64(len(xs)) {
			list_len := len(xs)
			f_value_destroy(&obj)
			f_value_destroy(&idxv)
			err_set(err, "Index %v is outside the list (length %d).", index, list_len)
			return F_Value{}, false
		}
		res := xs[int(index)]
		f_value_destroy(&obj)
		f_value_destroy(&idxv)
		return F_Value{kind = .Number, number = res}, true

	case .Call:
		count := n.count
		stack_args: [F_MAX_STACK_ARGS]F_Value = ---
		heap_args: []F_Value
		args: []F_Value
		if count <= F_MAX_STACK_ARGS {
			args = stack_args[:count]
		} else {
			heap_args = make([]F_Value, count)
			args = heap_args
		}
		evaluated := 0
		for i in 0..<count {
			child := f.extra[n.start+i]
			av, aok := eval_node(f, child, scope, err)
			if !aok {
				for j in 0..<evaluated {
					f_value_destroy(&args[j])
				}
				if heap_args != nil {
					delete(heap_args)
				}
				return F_Value{}, false
			}
			args[i] = av
			evaluated += 1
		}
		res, rok := call_builtin(n.builtin, n.name, args, err)
		for i in 0..<count {
			f_value_destroy(&args[i])
		}
		if heap_args != nil {
			delete(heap_args)
		}
		if !rok {
			return F_Value{}, false
		}
		return res, true
	}

	err_set(err, "The formula could not be compiled.")
	return F_Value{}, false
}

evaluate_formula_fast :: #force_inline proc(f: ^Formula, scope: ^Scope, err: ^Error) -> (F_Value, bool) #no_bounds_check {
	err_clear(err)
	if f == nil {
		err_set(err, "The formula could not be compiled.")
		return F_Value{}, false
	}
	switch f.num_mode {
	case .Number:
		stack: [F_MAX_NUM_STACK]f64 = ---
		sp, ok := eval_num_program(f, f.num_root, scope, stack[:])
		if ok && sp > 0 {
			return F_Value{kind = .Number, number = stack[sp-1]}, true
		}
	case .List:
		root := &f.nodes[f.root]
		count := root.count
		stack: [F_MAX_NUM_STACK]f64 = ---
		sp, ok := eval_num_program(f, f.num_root, scope, stack[:])
		if ok && sp == count {
			res := F_Value{kind = .List, list_inline = true, inline_len = count}
			for i in 0..<count {
				res.inline[i] = stack[i]
			}
			return res, true
		}
	case .None:
	}
	return eval_node(f, f.root, scope, err)
}

evaluate_formula :: proc(f: ^Formula, scope: ^Scope, err: ^Error) -> (Value, bool) {
	fv, ok := evaluate_formula_fast(f, scope, err)
	if !ok {
		return Value{}, false
	}
	switch fv.kind {
	case .Number:
		return value_number(fv.number), true
	case .Boolean:
		return value_boolean(fv.boolean), true
	case .List:
		if fv.owned && !fv.list_inline {
			res := fv.list
			fv.owned = false
			return value_list_take(res), true
		}
		data := f_value_list_data(&fv)
		res := make([]f64, len(data))
		copy(res, data)
		return value_list_take(res), true
	case .None, .Shape:
		f_value_destroy(&fv)
		return Value{}, false
	}
	return Value{}, false
}

formula_source_uses_time :: proc(source: string) -> bool {
	err: Error
	f, ok := compile_formula(source, &err)
	if !ok {
		return false
	}
	defer destroy_formula(&f)
	return formula_uses_time(&f)
}
