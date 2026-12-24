// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

Atlas_History :: struct {
	undo_stack: [dynamic]Atlas,
	redo_stack: [dynamic]Atlas,
	limit:      int,
}

@(private)
atlas_history_free_stack :: proc(stack: ^[dynamic]Atlas) {
	for &snapshot in stack^ {
		atlas_destroy(&snapshot)
	}
	delete(stack^)
	stack^ = nil
}

atlas_history_init :: proc(limit := ATLAS_HISTORY_LIMIT) -> Atlas_History {
	cap := max(limit, 1)
	return Atlas_History{limit = cap}
}

atlas_history_destroy :: proc(h: ^Atlas_History) {
	if h == nil do return
	atlas_history_free_stack(&h.undo_stack)
	atlas_history_free_stack(&h.redo_stack)
	h^ = Atlas_History{}
}

atlas_history_clear :: proc(h: ^Atlas_History) {
	if h == nil do return
	atlas_history_free_stack(&h.undo_stack)
	atlas_history_free_stack(&h.redo_stack)
}

atlas_history_push :: proc(h: ^Atlas_History, a: ^Atlas) {
	if h == nil || a == nil do return
	if h.limit < 1 do h.limit = 1
	for len(h.undo_stack) >= h.limit {
		atlas_destroy(&h.undo_stack[0])
		ordered_remove(&h.undo_stack, 0)
	}
	append(&h.undo_stack, atlas_clone(a))
	atlas_history_free_stack(&h.redo_stack)
}

atlas_history_can_undo :: proc(h: ^Atlas_History) -> bool {
	if h == nil do return false
	return len(h.undo_stack) > 0
}

atlas_history_can_redo :: proc(h: ^Atlas_History) -> bool {
	if h == nil do return false
	return len(h.redo_stack) > 0
}

atlas_history_undo :: proc(h: ^Atlas_History, a: ^Atlas) -> bool {
	if h == nil || a == nil do return false
	if len(h.undo_stack) == 0 do return false
	limit := h.limit
	if limit < 1 do limit = 1
	for len(h.redo_stack) >= limit {
		atlas_destroy(&h.redo_stack[0])
		ordered_remove(&h.redo_stack, 0)
	}
	snapshot := pop(&h.undo_stack)
	append(&h.redo_stack, atlas_clone(a))
	atlas_destroy(a)
	a^ = snapshot
	return true
}

atlas_history_redo :: proc(h: ^Atlas_History, a: ^Atlas) -> bool {
	if h == nil || a == nil do return false
	if len(h.redo_stack) == 0 do return false
	limit := h.limit
	if limit < 1 do limit = 1
	for len(h.undo_stack) >= limit {
		atlas_destroy(&h.undo_stack[0])
		ordered_remove(&h.undo_stack, 0)
	}
	snapshot := pop(&h.redo_stack)
	append(&h.undo_stack, atlas_clone(a))
	atlas_destroy(a)
	a^ = snapshot
	return true
}
