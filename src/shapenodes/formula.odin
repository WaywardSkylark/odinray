// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "src:lib/formula"

// Formulas come from the shared package; here is what turns their results into the values of nodes.
Formula :: formula.Formula
Scope :: formula.Scope
F_Value :: formula.Value
Formula_Cache :: formula.Cache
MAX_FORMULA_CHARS :: formula.MAX_CHARS

compile_formula :: formula.compile
destroy_formula :: formula.destroy
formula_uses_name :: formula.uses_name
formula_uses_time :: formula.uses_time
evaluate_formula_fast :: formula.evaluate
f_value_list_data :: formula.value_list
f_value_destroy :: formula.value_destroy
scope_get :: formula.scope_get
scope_set_number :: formula.scope_set_number
scope_set_list :: formula.scope_set_list
scope_set_slot_number :: formula.scope_set_slot_number

// The caller owns the value: free it with value_destroy.
evaluate_formula :: proc(f: ^Formula, scope: ^Scope, err: ^Error) -> (v: Value, ok: bool) {
	fv := formula.evaluate(f, scope, err) or_return
	#partial switch fv.kind {
	case .Number:
		return value_number(fv.number), true
	case .Boolean:
		return value_boolean(fv.boolean), true
	case .List:
		if fv.owned do return value_list_take(fv.list), true
		data := formula.value_list(&fv)
		res := make([]f64, len(data))
		copy(res, data)
		return value_list_take(res), true
	}
	return Value{}, false
}

// A formula read before, when data is the Formula_Cache an engine was given, or else read into once, which the caller
// destroys either way.
formula_from :: proc(source: string, data: rawptr, once: ^Formula, err: ^Error) -> (f: ^Formula, ok: bool) {
	if data != nil do return formula.cached((^Formula_Cache)(data), source, err)
	once^ = compile_formula(source, err) or_return
	return once, true
}
