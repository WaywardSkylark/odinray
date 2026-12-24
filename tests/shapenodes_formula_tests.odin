// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:strings"
import "core:math"
import "src:shapenodes"

formula_eval_value :: proc(t: ^testing.T, source: string, scope: ^shapenodes.Scope = nil) -> shapenodes.Value {
	err: shapenodes.Error
	f, ok := shapenodes.compile_formula(source, &err)
	if !ok {
		testing.expectf(t, false, "compile_formula(%q) failed: %s", source, shapenodes.err_text(&err))
		return {}
	}
	defer shapenodes.destroy_formula(&f)
	v, vok := shapenodes.evaluate_formula(&f, scope, &err)
	if !vok {
		testing.expectf(t, false, "evaluate_formula(%q) failed: %s", source, shapenodes.err_text(&err))
		return {}
	}
	return v
}

formula_num :: proc(t: ^testing.T, source: string, scope: ^shapenodes.Scope = nil) -> f64 {
	v := formula_eval_value(t, source, scope)
	defer shapenodes.value_destroy(&v)
	if v.kind != .Number {
		testing.expectf(t, false, "%q returned kind %v, want number", source, v.kind)
		return 0
	}
	return v.number
}

formula_bool :: proc(t: ^testing.T, source: string, scope: ^shapenodes.Scope = nil) -> bool {
	v := formula_eval_value(t, source, scope)
	defer shapenodes.value_destroy(&v)
	if v.kind != .Boolean {
		testing.expectf(t, false, "%q returned kind %v, want boolean", source, v.kind)
		return false
	}
	return v.boolean
}

formula_expect_error :: proc(t: ^testing.T, source: string, needle: string, scope: ^shapenodes.Scope = nil) {
	err: shapenodes.Error
	f, ok := shapenodes.compile_formula(source, &err)
	if !ok {
		testing.expectf(t, strings.contains(shapenodes.err_text(&err), needle), "compile(%q) error %q should contain %q", source, shapenodes.err_text(&err), needle)
		return
	}
	defer shapenodes.destroy_formula(&f)
	v, vok := shapenodes.evaluate_formula(&f, scope, &err)
	shapenodes.value_destroy(&v)
	if vok {
		testing.expectf(t, false, "formula %q should have failed (wanted error containing %q)", source, needle)
		return
	}
	testing.expectf(t, strings.contains(shapenodes.err_text(&err), needle), "runtime error for %q: %q should contain %q", source, shapenodes.err_text(&err), needle)
}

expect_num_close :: proc(t: ^testing.T, actual, expected, eps: f64, label: string) {
	ok := math.abs(actual - expected) <= eps
	testing.expectf(t, ok, "%s: got %.17g, want %.17g (eps %.3g)", label, actual, expected, eps)
}

@(test)
shapenodes_formula_arithmetic_precedence_powers :: proc(t: ^testing.T) {
	testing.expect_value(t, formula_num(t, "2 + 3 * 4"), 14.0)
	testing.expect_value(t, formula_num(t, "(2 + 3) * 4"), 20.0)
	testing.expect_value(t, formula_num(t, "10 - 2 - 3"), 5.0)
	testing.expect_value(t, formula_num(t, "20 / 4 / 5"), 1.0)
	testing.expect_value(t, formula_num(t, "2 + 3 * 4 - 6 / 2"), 11.0)
	testing.expect_value(t, formula_num(t, "7 % 4"), 3.0)
	testing.expect_value(t, formula_num(t, "2 + 10 % 3"), 3.0)
	testing.expect_value(t, formula_num(t, "-5 + 2"), -3.0)
	testing.expect_value(t, formula_num(t, "+3"), 3.0)
	testing.expect_value(t, formula_num(t, "--5"), 5.0)
	testing.expect_value(t, formula_num(t, "-(2 + 3)"), -5.0)
	testing.expect_value(t, formula_num(t, "-2^2"), -4.0)
	testing.expect_value(t, formula_num(t, "(-2)^2"), 4.0)
	testing.expect_value(t, formula_num(t, "2^3^2"), 512.0)
	testing.expect_value(t, formula_num(t, "2^-1"), 0.5)
	testing.expect_value(t, formula_num(t, "2 ^ 3 * 2"), 16.0)
}

@(test)
shapenodes_formula_comparisons :: proc(t: ^testing.T) {
	testing.expect(t, formula_bool(t, "1 == 1"), "1 == 1")
	testing.expect(t, !formula_bool(t, "1 == 2"), "1 == 2 false")
	testing.expect(t, formula_bool(t, "1 != 2"), "1 != 2")
	testing.expect(t, !formula_bool(t, "1 != 1"), "1 != 1 false")
	testing.expect(t, formula_bool(t, "1 < 2"), "1 < 2")
	testing.expect(t, !formula_bool(t, "2 < 1"), "2 < 1 false")
	testing.expect(t, formula_bool(t, "1 <= 1"), "1 <= 1")
	testing.expect(t, !formula_bool(t, "2 <= 1"), "2 <= 1 false")
	testing.expect(t, formula_bool(t, "2 > 1"), "2 > 1")
	testing.expect(t, !formula_bool(t, "1 > 2"), "1 > 2 false")
	testing.expect(t, formula_bool(t, "2 >= 2"), "2 >= 2")
	testing.expect(t, !formula_bool(t, "1 >= 2"), "1 >= 2 false")
}

@(test)
shapenodes_formula_logical_short_circuit_ternary :: proc(t: ^testing.T) {
	testing.expect(t, formula_bool(t, "true && true"), "true && true")
	testing.expect(t, !formula_bool(t, "true && false"), "true && false")
	testing.expect(t, formula_bool(t, "false || true"), "false || true")
	testing.expect(t, !formula_bool(t, "false || false"), "false || false")
	testing.expect(t, !formula_bool(t, "!true"), "!true")
	testing.expect(t, formula_bool(t, "!false"), "!false")
	testing.expect(t, formula_bool(t, "!0"), "!0")
	testing.expect(t, !formula_bool(t, "!5"), "!5")
	testing.expect(t, formula_bool(t, "true || false && false"), "precedence")
	testing.expect(t, formula_bool(t, "false && true || true"), "precedence 2")
	testing.expect(t, !formula_bool(t, "false && nope"), "short circuit &&")
	testing.expect(t, formula_bool(t, "true || nope"), "short circuit ||")
	testing.expect_value(t, formula_num(t, "true ? 1 : nope"), 1.0)
	testing.expect_value(t, formula_num(t, "false ? nope : 2"), 2.0)
	testing.expect_value(t, formula_num(t, "true ? 1 : 2"), 1.0)
	testing.expect_value(t, formula_num(t, "false ? 1 : 2"), 2.0)
	testing.expect_value(t, formula_num(t, "1 ? 10 : 20"), 10.0)
	testing.expect_value(t, formula_num(t, "0 ? 10 : 20"), 20.0)
	testing.expect_value(t, formula_num(t, "false ? 1 : true ? 2 : 3"), 2.0)
	testing.expect_value(t, formula_num(t, "true ? false ? 1 : 2 : 3"), 2.0)
}

@(test)
shapenodes_formula_lists_indexing_scope :: proc(t: ^testing.T) {
	v := formula_eval_value(t, "[1, 2, 3]")
	if v.kind == .List {
		testing.expect_value(t, len(v.list), 3)
		if len(v.list) == 3 {
			testing.expect_value(t, v.list[0], 1.0)
			testing.expect_value(t, v.list[1], 2.0)
			testing.expect_value(t, v.list[2], 3.0)
		}
	} else {
		testing.expectf(t, false, "expected list, got %v", v.kind)
	}
	shapenodes.value_destroy(&v)

	empty := formula_eval_value(t, "[]")
	testing.expect(t, empty.kind == .List && len(empty.list) == 0, "[] is empty list")
	shapenodes.value_destroy(&empty)

	testing.expect_value(t, formula_num(t, "[10, 20, 30][1]"), 20.0)

	scope: shapenodes.Scope
	vals := []f64{4, 5, 6}
	shapenodes.scope_set_list(&scope, "values", vals)
	shapenodes.scope_set_number(&scope, "i", 1)
	shapenodes.scope_set_number(&scope, "x", 1)
	shapenodes.scope_set_number(&scope, "len", 3)
	shapenodes.scope_set_number(&scope, "t", 4)
	testing.expect_value(t, formula_num(t, "values[0] + values[2]", &scope), 10.0)
	testing.expect_value(t, formula_num(t, "values[i]", &scope), 5.0)
	testing.expect_value(t, formula_num(t, "values[1 + 1]", &scope), 6.0)
	testing.expect_value(t, formula_num(t, "x + i + len(values) + t", &scope), 9.0)

	scope2: shapenodes.Scope
	shapenodes.scope_set_number(&scope2, "len", 7)
	testing.expect_value(t, formula_num(t, "len", &scope2), 7.0)
	scope3: shapenodes.Scope
	shapenodes.scope_set_list(&scope3, "values", []f64{1, 2})
	shapenodes.scope_set_number(&scope3, "len", 2)
	testing.expect_value(t, formula_num(t, "len(values) + len", &scope3), 4.0)
}

@(test)
shapenodes_formula_constants :: proc(t: ^testing.T) {
	expect_num_close(t, formula_num(t, "pi"), math.PI, 1e-12, "pi")
	expect_num_close(t, formula_num(t, "tau"), math.PI * 2, 1e-12, "tau")
	expect_num_close(t, formula_num(t, "e"), math.E, 1e-12, "e")
}

@(test)
shapenodes_formula_builtins :: proc(t: ^testing.T) {
	expect_num_close(t, formula_num(t, "sin(0)"), 0, 1e-12, "sin(0)")
	expect_num_close(t, formula_num(t, "sin(pi / 2)"), 1, 1e-12, "sin(pi/2)")
	expect_num_close(t, formula_num(t, "cos(0)"), 1, 1e-12, "cos(0)")
	expect_num_close(t, formula_num(t, "cos(pi)"), -1, 1e-12, "cos(pi)")
	expect_num_close(t, formula_num(t, "tan(0)"), 0, 1e-12, "tan(0)")
	testing.expect_value(t, formula_num(t, "abs(-3)"), 3.0)
	testing.expect_value(t, formula_num(t, "abs(3)"), 3.0)
	testing.expect_value(t, formula_num(t, "floor(2.9)"), 2.0)
	testing.expect_value(t, formula_num(t, "floor(-2.1)"), -3.0)
	testing.expect_value(t, formula_num(t, "ceil(2.1)"), 3.0)
	testing.expect_value(t, formula_num(t, "ceil(-2.9)"), -2.0)
	testing.expect_value(t, formula_num(t, "round(2.5)"), 3.0)
	testing.expect_value(t, formula_num(t, "round(2.4)"), 2.0)
	testing.expect_value(t, formula_num(t, "sqrt(9)"), 3.0)
	testing.expect_value(t, formula_num(t, "pow(2, 10)"), 1024.0)
	testing.expect_value(t, formula_num(t, "min(3, 1, 2)"), 1.0)
	testing.expect_value(t, formula_num(t, "max(3, 1, 2)"), 3.0)
	testing.expect_value(t, formula_num(t, "min(5)"), 5.0)
	testing.expect_value(t, formula_num(t, "clamp(5, 0, 1)"), 1.0)
	testing.expect_value(t, formula_num(t, "clamp(-1, 0, 1)"), 0.0)
	testing.expect_value(t, formula_num(t, "clamp(0.5, 0, 1)"), 0.5)
	testing.expect_value(t, formula_num(t, "lerp(10, 20, 0.25)"), 12.5)
	testing.expect_value(t, formula_num(t, "step(0.5, 0.5)"), 1.0)
	testing.expect_value(t, formula_num(t, "step(0.5, 0.4)"), 0.0)
	testing.expect_value(t, formula_num(t, "step(0.5, 0.6)"), 1.0)
	testing.expect_value(t, formula_num(t, "smoothstep(0, 1, 0)"), 0.0)
	testing.expect_value(t, formula_num(t, "smoothstep(0, 1, 0.5)"), 0.5)
	testing.expect_value(t, formula_num(t, "smoothstep(0, 1, 1)"), 1.0)
	testing.expect_value(t, formula_num(t, "smoothstep(0, 1, 2)"), 1.0)
	testing.expect_value(t, formula_num(t, "smoothstep(0, 1, -1)"), 0.0)
	testing.expect_value(t, formula_num(t, "smoothstep(2, 2, 1)"), 0.0)
	testing.expect_value(t, formula_num(t, "smoothstep(2, 2, 3)"), 1.0)
	testing.expect_value(t, formula_num(t, "len([1, 2, 3])"), 3.0)
	testing.expect_value(t, formula_num(t, "len([])"), 0.0)
	expect_num_close(t, formula_num(t, "atan2(1, 1)"), math.PI / 4, 1e-12, "atan2")
	expect_num_close(t, formula_num(t, "log(e)"), 1, 1e-12, "log(e)")
	testing.expect_value(t, formula_num(t, "exp(0)"), 1.0)
	expect_num_close(t, formula_num(t, "exp(1)"), math.E, 1e-12, "exp(1)")
	testing.expect_value(t, formula_num(t, "sign(-3)"), -1.0)
	testing.expect_value(t, formula_num(t, "sign(0)"), 0.0)
	testing.expect_value(t, formula_num(t, "sign(4)"), 1.0)
}

@(test)
shapenodes_formula_noise_deterministic_range :: proc(t: ^testing.T) {
	value := formula_num(t, "noise(0.25, 0.75, 3)")
	testing.expect_value(t, value, formula_num(t, "noise(0.25, 0.75, 3)"))
	testing.expect_value(t, value, shapenodes.noise2(0.25, 0.75, 3))
	testing.expect(t, finite_f64(value) && value >= 0 && value <= 1, "noise finite and in [0,1]")
	testing.expect_value(t, formula_num(t, "noise(0.5)"), shapenodes.noise2(0.5, 0, 0))
	testing.expect_value(t, formula_num(t, "noise(0.5, 0.25)"), shapenodes.noise2(0.5, 0.25, 0))

	xs := []f64{-2.5, -1, 0, 0.1, 0.5, 1.25, 10.7}
	ys := []f64{-1.3, 0, 0.33, 4.2}
	seeds := []f64{0, 1, 7, 42}
	scope: shapenodes.Scope
	for x in xs {
		for y in ys {
			for seed in seeds {
				shapenodes.scope_set_number(&scope, "x", x)
				shapenodes.scope_set_number(&scope, "y", y)
				shapenodes.scope_set_number(&scope, "seed", seed)
				n := formula_num(t, "noise(x, y, seed)", &scope)
				testing.expectf(t, finite_f64(n) && n >= 0 && n <= 1, "noise(%v,%v,%v) out of range: %v", x, y, seed, n)
				testing.expect_value(t, n, formula_num(t, "noise(x, y, seed)", &scope))
			}
		}
	}
}

@(test)
shapenodes_formula_errors_length_and_names :: proc(t: ^testing.T) {
	formula_expect_error(t, "", "empty")
	formula_expect_error(t, "   \n\t ", "empty")
	long_builder := strings.builder_make()
	defer strings.builder_destroy(&long_builder)
	for _ in 0..<2001 {
		strings.write_string(&long_builder, "1")
	}
	formula_expect_error(t, strings.to_string(long_builder), "too long")

	formula_expect_error(t, "nope", "Unknown name 'nope'")
	formula_expect_error(t, "Math", "Unknown name 'Math'")
	formula_expect_error(t, "foo(1)", "Unknown function 'foo'")
	formula_expect_error(t, "globalThis()", "Unknown function 'globalThis'")
	formula_expect_error(t, "toString", "Unknown name 'toString'")
	formula_expect_error(t, "constructor", "Unknown name 'constructor'")
	formula_expect_error(t, "__proto__", "Unknown name '__proto__'")
}

@(test)
shapenodes_formula_errors_arity_types_indexing :: proc(t: ^testing.T) {
	formula_expect_error(t, "sin()", "sin expects 1 value, got 0")
	formula_expect_error(t, "sin(1, 2)", "sin expects 1 value, got 2")
	formula_expect_error(t, "atan2(1)", "atan2 expects 2 values, got 1")
	formula_expect_error(t, "clamp(1, 2)", "clamp expects 3 values, got 2")
	formula_expect_error(t, "min()", "min expects at least 1 value, got 0")
	formula_expect_error(t, "len(1, 2)", "len expects 1 value, got 2")
	formula_expect_error(t, "noise(1, 2, 3, 4)", "noise expects 1, 2, or 3 values, got 4")
	formula_expect_error(t, "noise()", "noise expects 1, 2, or 3 values, got 0")

	formula_expect_error(t, "sin([1])", "sin expects a number")
	formula_expect_error(t, "len(3)", "len expects a list")
	formula_expect_error(t, "[1, true]", "Lists can only contain numbers")
	formula_expect_error(t, "true + 1", "The '+' operator needs numbers")
	formula_expect_error(t, "1 < true", "needs numbers")
	formula_expect_error(t, "(1 < 2) == (3 > 0)", "needs numbers")
	formula_expect_error(t, "-[1]", "needs a number")
	formula_expect_error(t, "[1] ? 1 : 2", "condition")

	scope: shapenodes.Scope
	shapenodes.scope_set_list(&scope, "values", []f64{1, 2, 3})
	shapenodes.scope_set_number(&scope, "x", 5)
	formula_expect_error(t, "values[3]", "outside the list (length 3)", &scope)
	formula_expect_error(t, "values[-1]", "outside the list", &scope)
	formula_expect_error(t, "values[1.5]", "whole number", &scope)
	formula_expect_error(t, "values[true]", "must be a number", &scope)
	formula_expect_error(t, "x[0]", "Only a list can be indexed", &scope)
	formula_expect_error(t, "5[0]", "Only a list can be indexed")
}

@(test)
shapenodes_formula_errors_syntax_and_rejected_tokens :: proc(t: ^testing.T) {
	formula_expect_error(t, "1 +", "Expected a value")
	formula_expect_error(t, "1 2", "Unexpected '2'")
	formula_expect_error(t, "(1 + 2", "Expected ')'")
	formula_expect_error(t, "[1, 2", "Expected ']'")
	formula_expect_error(t, "sin(1", "Expected ')'")
	formula_expect_error(t, "1 ? 2", "Expected ':'")
	formula_expect_error(t, "1 ? 2 :", "Expected a value")
	formula_expect_error(t, "1 + * 2", "Expected a value")
	formula_expect_error(t, ")", "Expected a value")

	formula_expect_error(t, "Math.sin", "Unexpected character '.'")
	formula_expect_error(t, "Math.sin(0)", "Unexpected character '.'")
	formula_expect_error(t, "x.y", "Unexpected character '.'")
	formula_expect_error(t, "1; 2", "Unexpected character ';'")
	formula_expect_error(t, "x = 1", "Unexpected character '='")
	formula_expect_error(t, "\"abc\"", "Unexpected character '\"'")
	formula_expect_error(t, "'abc'", "Unexpected character")
	formula_expect_error(t, "`1`", "Unexpected character '`'")
}

@(test)
shapenodes_formula_security_dangerous_expressions_scope_not_mutated :: proc(t: ^testing.T) {
	dangerous := []string{
		"globalThis",
		"globalThis.process",
		"process.exit(1)",
		"this",
		"constructor",
		"__proto__",
		"prototype",
		"1; 2",
		"function(){}",
		"(() => 1)()",
		"Math.sin(0)",
		"`${1}`",
		"eval(\"1\")",
		"new Function(\"return 1\")()",
		"import(\"fs\")",
	}
	for expr in dangerous {
		err: shapenodes.Error
		f, ok := shapenodes.compile_formula(expr, &err)
		if ok {
			defer shapenodes.destroy_formula(&f)
			v, vok := shapenodes.evaluate_formula(&f, nil, &err)
			shapenodes.value_destroy(&v)
			testing.expectf(t, !vok, "dangerous expression %q must fail", expr)
		} else {
			testing.expectf(t, len(shapenodes.err_text(&err)) > 0, "dangerous expression %q needs error message", expr)
		}
	}

	scope: shapenodes.Scope
	vals := []f64{1, 2, 3}
	shapenodes.scope_set_number(&scope, "x", 1)
	shapenodes.scope_set_list(&scope, "values", vals)
	testing.expect_value(t, formula_num(t, "x + 1", &scope), 2.0)
	testing.expect_value(t, formula_num(t, "values[1] + len(values)", &scope), 5.0)
	formula_expect_error(t, "x = 2", "Unexpected character '='", &scope)
	formula_expect_error(t, "values[0] = 9", "Unexpected character '='", &scope)
	formula_expect_error(t, "delete values[0]", "Unexpected", &scope)
	// Scope values are unchanged after reads and failed writes.
	xk, xv, _, xok := shapenodes.scope_get(&scope, "x")
	testing.expect(t, xok && xk == .Number && xv == 1, "scope x unchanged")
	lk, _, lv, lok := shapenodes.scope_get(&scope, "values")
	testing.expect(t, lok && lk == .List && len(lv) == 3 && lv[0] == 1 && lv[1] == 2 && lv[2] == 3, "scope values unchanged")
}

@(test)
shapenodes_formula_uses_name_ast_behaviour :: proc(t: ^testing.T) {
	uses_t := proc(source: string) -> bool {
		err: shapenodes.Error
		f, ok := shapenodes.compile_formula(source, &err)
		if !ok {
			return false
		}
		defer shapenodes.destroy_formula(&f)
		return shapenodes.formula_uses_name(&f, "t")
	}
	for source in ([]string{"t * 2", "x + t", "sin(t)", "atan(t)", "values[t]"}) {
		testing.expectf(t, uses_t(source), "%q should use t", source)
	}

	err: shapenodes.Error
	indexed, iok := shapenodes.compile_formula("values[t]", &err)
	testing.expect(t, iok, "compile values[t]")
	if iok {
		testing.expect(t, shapenodes.formula_uses_name(&indexed, "values"), "uses values")
		testing.expect(t, !shapenodes.formula_uses_name(&indexed, "value"), "does not use value")
		testing.expect(t, shapenodes.formula_uses_name(&indexed, "t"), "uses t")
		shapenodes.destroy_formula(&indexed)
	}

	theta, tok := shapenodes.compile_formula("theta + tan(x)", &err)
	testing.expect(t, tok, "compile theta + tan(x)")
	if tok {
		testing.expect(t, !shapenodes.formula_uses_name(&theta, "t"), "theta/tan is not t")
		testing.expect(t, shapenodes.formula_uses_name(&theta, "theta"), "uses theta")
		testing.expect(t, !shapenodes.formula_uses_name(&theta, "tan"), "function name not counted")
		testing.expect(t, shapenodes.formula_uses_name(&theta, "x"), "uses x")
		shapenodes.destroy_formula(&theta)
	}

	noise_case, nok := shapenodes.compile_formula("noise(x, 7)", &err)
	testing.expect(t, nok, "compile noise(x, 7)")
	if nok {
		testing.expect(t, !shapenodes.formula_uses_name(&noise_case, "t"), "noise(x,7) no t")
		testing.expect(t, !shapenodes.formula_uses_name(&noise_case, "noise"), "noise function name not counted")
		testing.expect(t, shapenodes.formula_uses_name(&noise_case, "x"), "noise uses x")
		shapenodes.destroy_formula(&noise_case)
	}

	for source in ([]string{"x * 2", "true", "false", "17.5"}) {
		testing.expectf(t, !uses_t(source), "%q should not use t", source)
	}

	upper, uok := shapenodes.compile_formula("T", &err)
	testing.expect(t, uok, "compile T")
	if uok {
		testing.expect(t, shapenodes.formula_uses_name(&upper, "T"), "T uses T")
		testing.expect(t, !shapenodes.formula_uses_name(&upper, "t"), "names case-sensitive")
		shapenodes.destroy_formula(&upper)
	}

	sin_t, sok := shapenodes.compile_formula("sin(t)", &err)
	testing.expect(t, sok, "compile sin(t)")
	if sok {
		testing.expect(t, !shapenodes.formula_uses_name(&sin_t, "sin"), "sin not a variable")
		shapenodes.destroy_formula(&sin_t)
	}

	// Invalid formulas still fail at compile time.
	bad1, ok1 := shapenodes.compile_formula("t +", &err)
	testing.expect(t, !ok1, "t + rejected")
	if ok1 { shapenodes.destroy_formula(&bad1) }
	bad2, ok2 := shapenodes.compile_formula("sin(t", &err)
	testing.expect(t, !ok2, "sin(t rejected")
	if ok2 { shapenodes.destroy_formula(&bad2) }
}

@(test)
shapenodes_formula_compiled_reusable :: proc(t: ^testing.T) {
	err: shapenodes.Error
	f, ok := shapenodes.compile_formula("x * 2 + 1", &err)
	testing.expect(t, ok, "compile x * 2 + 1")
	if !ok { return }
	defer shapenodes.destroy_formula(&f)
	scope: shapenodes.Scope
	for pair in ([][2]f64{{2, 5}, {5, 11}, {-1, -1}, {1, 3}, {2, 5}}) {
		shapenodes.scope_set_number(&scope, "x", pair[0])
		v, vok := shapenodes.evaluate_formula(&f, &scope, &err)
		testing.expectf(t, vok, "evaluate failed: %s", shapenodes.err_text(&err))
		if vok {
			testing.expect_value(t, v.number, pair[1])
		}
		shapenodes.value_destroy(&v)
	}
	// Invalid formulas rejected at compile time.
	badf, badok := shapenodes.compile_formula("1 +", &err)
	testing.expect(t, !badok, "1 + rejected")
	if badok { shapenodes.destroy_formula(&badf) }
	badf2, badok2 := shapenodes.compile_formula("sin(", &err)
	testing.expect(t, !badok2, "sin( rejected")
	if badok2 { shapenodes.destroy_formula(&badf2) }

	// Runtime errors leave compiled formula reusable.
	f2, ok2 := shapenodes.compile_formula("x + 1", &err)
	testing.expect(t, ok2, "compile x + 1")
	if ok2 {
		defer shapenodes.destroy_formula(&f2)
		empty_scope: shapenodes.Scope
		v, vok := shapenodes.evaluate_formula(&f2, &empty_scope, &err)
		shapenodes.value_destroy(&v)
		testing.expect(t, !vok, "missing x errors")
		shapenodes.scope_set_number(&scope, "x", 2)
		v2, vok2 := shapenodes.evaluate_formula(&f2, &scope, &err)
		testing.expect(t, vok2, "reusable after error")
		if vok2 { testing.expect_value(t, v2.number, 3.0) }
		shapenodes.value_destroy(&v2)
	}

	// Bad index errors repeatedly without corrupting the compiled formula.
	f3, ok3 := shapenodes.compile_formula("values[10]", &err)
	testing.expect(t, ok3, "compile values[10]")
	if ok3 {
		defer shapenodes.destroy_formula(&f3)
		list_scope: shapenodes.Scope
		shapenodes.scope_set_list(&list_scope, "values", []f64{1})
		for _ in 0..<2 {
			v, vok := shapenodes.evaluate_formula(&f3, &list_scope, &err)
			shapenodes.value_destroy(&v)
			testing.expect(t, !vok, "bad index fails")
		}
	}
}

@(test)
shapenodes_history_semantics :: proc(t: ^testing.T) {
	h := shapenodes.history_init()
	defer shapenodes.history_destroy(&h)

	// Opening (reset then commit) can undo/redo the opened graph.
	shapenodes.history_reset(&h, "A")
	cur, ok := shapenodes.history_current(&h)
	testing.expect(t, ok && cur == "A", "current A")
	testing.expect(t, !shapenodes.history_can_undo(&h), "cannot undo at reset")
	testing.expect(t, !shapenodes.history_can_redo(&h), "cannot redo at reset")
	testing.expect(t, shapenodes.history_commit(&h, "B"), "commit B")
	cur, ok = shapenodes.history_current(&h)
	testing.expect(t, ok && cur == "B", "current B")
	testing.expect(t, shapenodes.history_can_undo(&h), "can undo B")
	testing.expect(t, !shapenodes.history_can_redo(&h), "cannot redo B")
	cur, ok = shapenodes.history_undo(&h)
	testing.expect(t, ok && cur == "A", "undo returns A")
	cur, ok = shapenodes.history_current(&h)
	testing.expect(t, ok && cur == "A", "current A after undo")
	testing.expect(t, !shapenodes.history_can_undo(&h), "cannot undo at A")
	testing.expect(t, shapenodes.history_can_redo(&h), "can redo")
	cur, ok = shapenodes.history_redo(&h)
	testing.expect(t, ok && cur == "B", "redo returns B")
	testing.expect(t, shapenodes.history_can_undo(&h), "can undo B again")
	testing.expect(t, !shapenodes.history_can_redo(&h), "cannot redo B again")

	// commit after undo clears redo; duplicate commit false; undo/redo boundaries.
	h2 := shapenodes.history_init()
	defer shapenodes.history_destroy(&h2)
	shapenodes.history_reset(&h2, "A")
	testing.expect(t, shapenodes.history_commit(&h2, "B"), "commit B")
	testing.expect(t, shapenodes.history_commit(&h2, "C"), "commit C")
	cur, ok = shapenodes.history_undo(&h2)
	testing.expect(t, ok && cur == "B", "undo C -> B")
	testing.expect(t, shapenodes.history_can_redo(&h2), "redo available")
	testing.expect(t, shapenodes.history_commit(&h2, "D"), "commit D after undo")
	cur, ok = shapenodes.history_current(&h2)
	testing.expect(t, ok && cur == "D", "current D")
	testing.expect(t, !shapenodes.history_can_redo(&h2), "redo cleared")
	_, ok = shapenodes.history_redo(&h2)
	testing.expect(t, !ok, "redo returns false when empty")
	cur, ok = shapenodes.history_undo(&h2)
	testing.expect(t, ok && cur == "B", "undo D -> B")
	cur, ok = shapenodes.history_undo(&h2)
	testing.expect(t, ok && cur == "A", "undo B -> A")
	testing.expect(t, !shapenodes.history_can_undo(&h2), "no more undo")
	_, ok = shapenodes.history_undo(&h2)
	testing.expect(t, !ok, "undo returns false at start")

	// Duplicate commit does nothing.
	h3 := shapenodes.history_init()
	defer shapenodes.history_destroy(&h3)
	shapenodes.history_reset(&h3, "A")
	testing.expect(t, !shapenodes.history_commit(&h3, "A"), "duplicate A false")
	cur, ok = shapenodes.history_current(&h3)
	testing.expect(t, ok && cur == "A", "current still A")
	testing.expect(t, !shapenodes.history_can_undo(&h3), "no undo from duplicate")
	testing.expect(t, shapenodes.history_commit(&h3, "B"), "commit B")
	testing.expect(t, !shapenodes.history_commit(&h3, "B"), "duplicate B false")
	cur, ok = shapenodes.history_undo(&h3)
	testing.expect(t, ok && cur == "A", "undo B -> A")

	// Reset discards old undo and redo history.
	h4 := shapenodes.history_init()
	defer shapenodes.history_destroy(&h4)
	shapenodes.history_reset(&h4, "A")
	shapenodes.history_commit(&h4, "B")
	testing.expect(t, shapenodes.history_can_undo(&h4), "has undo before reset")
	shapenodes.history_reset(&h4, "C")
	cur, ok = shapenodes.history_current(&h4)
	testing.expect(t, ok && cur == "C", "current C")
	testing.expect(t, !shapenodes.history_can_undo(&h4), "no undo after reset")
	testing.expect(t, !shapenodes.history_can_redo(&h4), "no redo after reset")
	_, ok = shapenodes.history_undo(&h4)
	testing.expect(t, !ok, "undo empty after reset")
	_, ok = shapenodes.history_redo(&h4)
	testing.expect(t, !ok, "redo empty after reset")

	// Limit trims oldest entries; minimum limit is 2.
	hl := shapenodes.history_init(3)
	defer shapenodes.history_destroy(&hl)
	shapenodes.history_reset(&hl, "A")
	shapenodes.history_commit(&hl, "B")
	shapenodes.history_commit(&hl, "C")
	shapenodes.history_commit(&hl, "D")
	cur, ok = shapenodes.history_current(&hl)
	testing.expect(t, ok && cur == "D", "current D after trim")
	cur, ok = shapenodes.history_undo(&hl)
	testing.expect(t, ok && cur == "C", "undo to C")
	cur, ok = shapenodes.history_undo(&hl)
	testing.expect(t, ok && cur == "B", "undo to B")
	testing.expect(t, !shapenodes.history_can_undo(&hl), "A trimmed away at limit 3")
	_, ok = shapenodes.history_undo(&hl)
	testing.expect(t, !ok, "cannot undo past limit")
}
