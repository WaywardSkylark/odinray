// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

History :: struct {
	undo_stack: [dynamic]Document,
	redo_stack: [dynamic]Document,
	limit:      int,
}

@(private)
history_free_stack :: proc(stack: ^[dynamic]Document) {
	for &snapshot in stack^ {
		doc_destroy(&snapshot)
	}
	delete(stack^)
	stack^ = nil
}

history_init :: proc(limit := HISTORY_LIMIT) -> History {
	cap := max(limit, 1)
	return History{limit = cap}
}

history_destroy :: proc(h: ^History) {
	if h == nil do return
	history_free_stack(&h.undo_stack)
	history_free_stack(&h.redo_stack)
	h^ = History{}
}

history_clear :: proc(h: ^History) {
	if h == nil do return
	history_free_stack(&h.undo_stack)
	history_free_stack(&h.redo_stack)
}

history_push :: proc(h: ^History, doc: ^Document) {
	if h == nil || doc == nil do return
	if h.limit < 1 do h.limit = 1
	for len(h.undo_stack) >= h.limit {
		doc_destroy(&h.undo_stack[0])
		ordered_remove(&h.undo_stack, 0)
	}
	append(&h.undo_stack, doc_clone(doc))
	history_free_stack(&h.redo_stack)
}

history_can_undo :: proc(h: ^History) -> bool {
	if h == nil do return false
	return len(h.undo_stack) > 0
}

history_can_redo :: proc(h: ^History) -> bool {
	if h == nil do return false
	return len(h.redo_stack) > 0
}

history_undo :: proc(h: ^History, doc: ^Document) -> bool {
	if h == nil || doc == nil do return false
	if len(h.undo_stack) == 0 do return false
	limit := h.limit
	if limit < 1 do limit = 1
	for len(h.redo_stack) >= limit {
		doc_destroy(&h.redo_stack[0])
		ordered_remove(&h.redo_stack, 0)
	}
	snapshot := pop(&h.undo_stack)
	append(&h.redo_stack, doc_clone(doc))
	doc_destroy(doc)
	doc^ = snapshot
	return true
}

history_redo :: proc(h: ^History, doc: ^Document) -> bool {
	if h == nil || doc == nil do return false
	if len(h.redo_stack) == 0 do return false
	limit := h.limit
	if limit < 1 do limit = 1
	for len(h.undo_stack) >= limit {
		doc_destroy(&h.undo_stack[0])
		ordered_remove(&h.undo_stack, 0)
	}
	snapshot := pop(&h.redo_stack)
	append(&h.undo_stack, doc_clone(doc))
	doc_destroy(doc)
	doc^ = snapshot
	return true
}
