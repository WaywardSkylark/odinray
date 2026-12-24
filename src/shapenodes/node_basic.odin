// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:math"

// JS Boolean(value) semantics for node logic inputs.
js_boolean :: proc(v: Value) -> bool {
	switch v.kind {
	case .None:
		return false
	case .Boolean:
		return v.boolean
	case .Number:
		return v.number != 0
	case .List, .Shape:
		return true
	}
	return false
}

is_finite_number_value :: proc(v: Value) -> bool {
	return v.kind == .Number && is_finite_f64(v.number)
}

compute_number :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	pv, has := node_param_value(node, "value")
	val: f64 = 0
	if has {
		if pv.kind != .Number {
			err_set(err, "the value must be a number.")
			return Value{}, false
		}
		val = pv.number
	}
	if !is_finite_f64(val) {
		err_set(err, "the value must be a number.")
		return Value{}, false
	}
	return value_number(val), true
}

compute_slider :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	values := [?]f64{0.5, 0, 1, 0.01}
	names := [?]string{"value", "min", "max", "step"}
	for i in 0..<4 {
		pv, ok := node_param_value(node, names[i])
		if !ok {
			continue
		}
		if pv.kind != .Number || !is_finite_f64(pv.number) {
			err_set(err, "the slider settings must be numbers.")
			return Value{}, false
		}
		values[i] = pv.number
	}
	low := js_min2(values[1], values[2])
	high := js_max2(values[1], values[2])
	res := js_min2(high, js_max2(low, values[0]))
	return value_number(res), true
}

compute_time :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	speed: f64 = 1
	if pv, ok := node_param_value(node, "speed"); ok {
		if pv.kind != .Number || !is_finite_f64(pv.number) {
			err_set(err, "the speed must be a number.")
			return Value{}, false
		}
		speed = pv.number
	}
	seconds := is_finite_f64(ctx.time) ? ctx.time : 0
	return value_number(seconds * speed), true
}

compute_maths :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	a := input_at(inputs, 0)
	b := input_at(inputs, 1)
	if !is_finite_number_value(a) || !is_finite_number_value(b) {
		err_set(err, "the inputs must be numbers.")
		return Value{}, false
	}
	av := a.number
	bv := b.number
	operation := node_param_text_or(node, "operation", "add")
	if pv, ok := node_param_value(node, "operation"); ok && pv.kind == .Number {
		operation = ""
	}
	result: f64
	switch operation {
	case "add":
		result = av + bv
	case "subtract":
		result = av - bv
	case "multiply":
		result = av * bv
	case "divide":
		if bv == 0 {
			err_set(err, "cannot divide by zero.")
			return Value{}, false
		}
		result = av / bv
	case "remainder":
		if bv == 0 {
			err_set(err, "cannot divide by zero.")
			return Value{}, false
		}
		result = math.mod(av, bv)
	case "power":
		result = math.pow(av, bv)
	case "min":
		result = js_min2(av, bv)
	case "max":
		result = js_max2(av, bv)
	case:
		err_set(err, "the operation is not known.")
		return Value{}, false
	}
	if !is_finite_f64(result) {
		err_set(err, "the result is not a finite number.")
		return Value{}, false
	}
	return value_number(result), true
}

compute_compare :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	a := input_at(inputs, 0)
	b := input_at(inputs, 1)
	if !is_finite_number_value(a) || !is_finite_number_value(b) {
		err_set(err, "the inputs must be numbers.")
		return Value{}, false
	}
	av := a.number
	bv := b.number
	operation := node_param_text_or(node, "operation", "greater")
	if pv, ok := node_param_value(node, "operation"); ok && pv.kind == .Number {
		operation = ""
	}
	switch operation {
	case "greater":
		return value_boolean(av > bv), true
	case "less":
		return value_boolean(av < bv), true
	case "greaterEqual":
		return value_boolean(av >= bv), true
	case "lessEqual":
		return value_boolean(av <= bv), true
	case "equal":
		return value_boolean(av == bv), true
	case "notEqual":
		return value_boolean(av != bv), true
	case:
		err_set(err, "the operation is not known.")
		return Value{}, false
	}
}

compute_and :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	a := js_boolean(input_at(inputs, 0))
	b := js_boolean(input_at(inputs, 1))
	return value_boolean(a && b), true
}

compute_or :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	a := js_boolean(input_at(inputs, 0))
	b := js_boolean(input_at(inputs, 1))
	return value_boolean(a || b), true
}

compute_not :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	v := js_boolean(input_at(inputs, 0))
	return value_boolean(!v), true
}

compute_if :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	cond := js_boolean(input_at(inputs, 0))
	selected := cond ? input_at(inputs, 1) : input_at(inputs, 2)
	return value_clone(selected), true
}

compute_noise :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	x := input_at(inputs, 0)
	y := input_at(inputs, 1)
	seed := input_at(inputs, 2)
	if !is_finite_number_value(x) || !is_finite_number_value(y) || !is_finite_number_value(seed) {
		err_set(err, "the inputs must be numbers.")
		return Value{}, false
	}
	value := noise2(x.number, y.number, seed.number)
	if !is_finite_f64(value) {
		err_set(err, "the noise gave a number that is not finite.")
		return Value{}, false
	}
	return value_number(value), true
}

compute_random :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	a, b, seed := input_at(inputs, 0), input_at(inputs, 1), input_at(inputs, 2)
	if !is_finite_number_value(a) || !is_finite_number_value(b) || !is_finite_number_value(seed) {
		err_set(err, "the inputs must be numbers.")
		return Value{}, false
	}
	low, high := min(a.number, b.number), max(a.number, b.number)
	at := random_at(seed.number)
	value := low + (high - low) * at
	if node_param_text_or(node, "numbers", "any") == "whole" {
		low, high = math.ceil(low), math.floor(high)
		if high < low {
			err_set(err, "there is no whole number between Low and High.")
			return Value{}, false
		}
		value = min(low + math.floor((high - low + 1) * at), high)
	}
	if !is_finite_f64(value) {
		err_set(err, "the result is not a finite number.")
		return Value{}, false
	}
	return value_number(value), true
}

compute_output :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	return value_clone(input_at(inputs, 0)), true
}
