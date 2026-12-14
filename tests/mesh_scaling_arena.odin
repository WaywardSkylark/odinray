// SPDX-License-Identifier: MIT
package tests

import "core:mem"

// Scaling tests allocate through a plain arena so the test harness's tracking allocator does not
// distort wall-clock ratios. The arena is reset before each timed operation.
@(private)
Scaling_Arena :: struct {
	arena: mem.Arena,
	buf:   []byte,
}

@(private)
scaling_arena_init :: proc(a: ^Scaling_Arena) {
	a.buf = make([]byte, 64 << 20)
}

@(private)
scaling_arena_destroy :: proc(a: ^Scaling_Arena) {
	delete(a.buf)
}

@(private)
scaling_begin :: proc(a: ^Scaling_Arena) -> (old_alloc, old_temp: mem.Allocator) {
	mem.arena_init(&a.arena, a.buf)
	old_alloc = context.allocator
	old_temp = context.temp_allocator
	al := mem.arena_allocator(&a.arena)
	context.allocator = al
	context.temp_allocator = al
	return
}

@(private)
scaling_end :: proc(old_alloc, old_temp: mem.Allocator) {
	context.allocator = old_alloc
	context.temp_allocator = old_temp
}
