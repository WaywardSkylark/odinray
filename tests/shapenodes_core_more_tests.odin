// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:strings"
import "core:os"
import "core:fmt"
import "core:time"
import "core:mem"
import "src:shapenodes"

json_nesting_array_text :: proc(depth: int) -> string {
	b := strings.builder_make()
	for _ in 0..<depth {
		strings.write_byte(&b, '[')
	}
	strings.write_string(&b, "0")
	for _ in 0..<depth {
		strings.write_byte(&b, ']')
	}
	out := strings.clone(strings.to_string(b))
	strings.builder_destroy(&b)
	return out
}

json_nesting_object_text :: proc(depth: int) -> string {
	b := strings.builder_make()
	for _ in 0..<depth {
		strings.write_string(&b, "{\"a\":")
	}
	strings.write_string(&b, "0")
	for _ in 0..<depth {
		strings.write_byte(&b, '}')
	}
	out := strings.clone(strings.to_string(b))
	strings.builder_destroy(&b)
	return out
}

expect_nesting_error_message :: proc(t: ^testing.T, msg, label: string) {
	lower := strings.to_lower(msg)
	defer delete(lower)
	ok := strings.contains(lower, "nest") || strings.contains(lower, "deep") || strings.contains(lower, "64")
	testing.expectf(t, ok, "%s: message %q should mention nesting/deep/64", label, msg)
}

@(test)
shapenodes_core_json_nesting_limit_and_deep_input :: proc(t: ^testing.T) {
	err: shapenodes.Error

	// 1,000,000 '[' must be rejected quickly with a plain nesting message, not crash.
	if true {
		n := 1_000_000
		big := make([]u8, n)
		defer delete(big)
		for i in 0..<n {
			big[i] = '['
		}
		sw := time.Stopwatch{}
		time.stopwatch_start(&sw)
		g, ok := shapenodes.graph_from_json_text(string(big), &err)
		elapsed_ms := time.duration_milliseconds(time.stopwatch_duration(sw))
		if ok {
			shapenodes.graph_destroy(&g)
		}
		testing.expect(t, !ok, "1,000,000 '[' is rejected")
		msg := shapenodes.err_text(&err)
		expect_nesting_error_message(t, msg, "deep input error")
		testing.expectf(t, elapsed_ms < 1000.0, "1,000,000 '[' rejected fast: took %.2f ms", elapsed_ms)
	}

	// Boundary: 64-deep arrays and objects parse, 65-deep fail with the nesting message.
	for is_object in ([2]bool{false, true}) {
		kind_names := is_object ? "object" : "array"
		make_deep := proc(is_obj: bool, depth: int) -> string {
			if is_obj {
				return json_nesting_object_text(depth)
			}
			return json_nesting_array_text(depth)
		}

		t64 := make_deep(is_object, 64)
		root64, ok64 := shapenodes.json_parse_text(t64, &err)
		testing.expectf(t, ok64, "%s depth 64 parses: %s", kind_names, shapenodes.err_text(&err))
		if ok64 {
			testing.expect(t, root64 != nil, "%s depth 64 has a value", kind_names)
			shapenodes.json_destroy(root64)
		}
		delete(t64)

		t65 := make_deep(is_object, 65)
		root65, ok65 := shapenodes.json_parse_text(t65, &err)
		if ok65 {
			shapenodes.json_destroy(root65)
		}
		testing.expectf(t, !ok65, "%s depth 65 is rejected", kind_names)
		msg65 := shapenodes.err_text(&err)
		expect_nesting_error_message(t, msg65, fmt.tprintf("%s depth 65 error", kind_names))
		delete(t65)
	}

	// A valid 64-deep object root is still a valid graph object only if it has the
	// required "nodes" field; keep the graph-level check to a malformed-but-shallow
	// document and the 65-deep nested document.
	deep_array := json_nesting_array_text(65)
	defer delete(deep_array)
	deep_builder := strings.builder_make()
	strings.write_string(&deep_builder, "{\"version\":1,\"nodes\":[],\"extra\":")
	strings.write_string(&deep_builder, deep_array)
	strings.write_byte(&deep_builder, '}')
	deep_graph_text := strings.clone(strings.to_string(deep_builder))
	strings.builder_destroy(&deep_builder)
	defer delete(deep_graph_text)
	g, gok := shapenodes.graph_from_json_text(deep_graph_text, &err)
	if gok {
		shapenodes.graph_destroy(&g)
	}
	testing.expect(t, !gok, "graph with 65-deep nested value is rejected")
	expect_nesting_error_message(t, shapenodes.err_text(&err), "graph nesting error")
}

@(test)
shapenodes_core_formula_hot_eval_allocations :: proc(t: ^testing.T) {

	err: shapenodes.Error
	scalar_src := "sin(u * 6 + t * 2)"
	f_scalar: shapenodes.Formula
	f_list: shapenodes.Formula
	sok, lok := false, false
	f_scalar, sok = shapenodes.compile_formula(scalar_src, &err)
	testing.expectf(t, sok, "compile scalar formula: %s", shapenodes.err_text(&err))
	list_src := "[0.5 + 0.5 * sin(u * 6 + t), 0.5 + 0.5 * cos(v * 6 + t), 0.5 + 0.5 * sin((u + v) * 4 - t)]"
	f_list, lok = shapenodes.compile_formula(list_src, &err)
	testing.expectf(t, lok, "compile list formula: %s", shapenodes.err_text(&err))
	defer {
		if sok do shapenodes.destroy_formula(&f_scalar)
		if lok do shapenodes.destroy_formula(&f_list)
	}

	scope: shapenodes.Scope
	shapenodes.scope_set_number(&scope, "u", 0.37)
	shapenodes.scope_set_number(&scope, "v", 0.61)
	shapenodes.scope_set_number(&scope, "t", 1.25)

	old_alloc := context.allocator
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, old_alloc)
	defer mem.tracking_allocator_destroy(&track)
	defer context.allocator = old_alloc
	context.allocator = mem.tracking_allocator(&track)

	if sok {
		scalar_ok := true
		scalar_sum: f64 = 0
		before := track.total_allocation_count
		for _ in 0..<500 {
			v, vok := shapenodes.evaluate_formula(&f_scalar, &scope, &err)
			if !vok || v.kind != .Number {
				scalar_ok = false
			} else {
				scalar_sum += v.number
			}
			shapenodes.value_destroy(&v)
		}
		scalar_allocs := track.total_allocation_count - before
		testing.expect(t, scalar_ok, "scalar evaluate_formula calls succeed")
		testing.expectf(t, scalar_sum == scalar_sum, "scalar sum is finite")
		testing.expectf(t, scalar_allocs == 0,
			"scalar evaluate_formula allocates nothing over 500 calls: got %d allocations", scalar_allocs)
	}

	if lok {
		list_ok := true
		list_sum: f64 = 0
		before := track.total_allocation_count
		for _ in 0..<500 {
			fv, vok := shapenodes.evaluate_formula_fast(&f_list, &scope, &err)
			if !vok || fv.kind != .List {
				list_ok = false
			} else {
				xs := shapenodes.f_value_list_data(&fv)
				if len(xs) != 3 {
					list_ok = false
				} else {
					list_sum += xs[0] + xs[1] + xs[2]
				}
			}
			shapenodes.f_value_destroy(&fv)
		}
		fast_allocs := track.total_allocation_count - before
		testing.expect(t, list_ok, "list evaluate_formula_fast calls succeed")
		testing.expectf(t, list_sum == list_sum, "list sum is finite")
		testing.expectf(t, fast_allocs == 0,
			"list literal evaluate_formula_fast allocates nothing over 500 calls: got %d allocations", fast_allocs)

		// The public ownership-returning API may allocate the returned list, but only boundedly.
		before_pub := track.total_allocation_count
		pub_ok := true
		for _ in 0..<20 {
			v, vok := shapenodes.evaluate_formula(&f_list, &scope, &err)
			if !vok || v.kind != .List || len(v.list) != 3 {
				pub_ok = false
			}
			shapenodes.value_destroy(&v)
		}
		pub_allocs := track.total_allocation_count - before_pub
		testing.expect(t, pub_ok, "public list evaluate_formula returns 3-item lists")
		testing.expectf(t, pub_allocs <= 20 * 2,
			"public list evaluate_formula allocations are bounded: got %d over 20 calls", pub_allocs)
	}

}
