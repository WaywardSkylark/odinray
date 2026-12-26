// SPDX-License-Identifier: GPL-2.0-or-later
package graphs

import "base:runtime"
import "core:strings"

// The steps to undo and redo, each a whole text, usually from graph_to_json.
History :: struct {
	entries: [dynamic]string,
	index:   int,
	limit:   int,   // how many are kept, the current one included
	allocator: runtime.Allocator,
}

history_init :: proc(limit := 100, allocator := context.allocator) -> History {
	lim := limit
	if lim < 2 {
		lim = 2
	}
	return History{index = -1, limit = lim, allocator = allocator, entries = make([dynamic]string, allocator)}
}

history_destroy :: proc(h: ^History) {
	if h == nil {
		return
	}
	for s in h.entries {
		history_free(h, s)
	}
	delete(h.entries)
	h.entries = nil
	h.index = -1
}

// Forgets every step and starts again from json.
history_reset :: proc(h: ^History, json: string) {
	if h == nil {
		return
	}
	for s in h.entries {
		history_free(h, s)
	}
	clear(&h.entries)
	append(&h.entries, strings.clone(json, history_allocator(h)))
	h.index = 0
}

// The text at the current step. Like those of undo and redo it is the history's, valid until the next commit or reset.
history_current :: proc(h: ^History) -> (string, bool) {
	if h == nil || h.index < 0 || h.index >= len(h.entries) {
		return "", false
	}
	return h.entries[h.index], true
}

// Keeps a copy of json as the next step and drops what could be redone. False when it is what the current step holds.
history_commit :: proc(h: ^History, json: string) -> bool {
	if h == nil {
		return false
	}
	if h.index < 0 {
		history_reset(h, json)
		return true
	}
	if json == h.entries[h.index] {
		return false
	}
	// Truncate redo entries.
	if h.index+1 < len(h.entries) {
		for i in h.index + 1 ..< len(h.entries) {
			history_free(h, h.entries[i])
		}
		resize(&h.entries, h.index+1)
	}
	append(&h.entries, strings.clone(json, history_allocator(h)))
	// Trim to limit from the front.
	for len(h.entries) > h.limit {
		history_free(h, h.entries[0])
		for i in 0 ..< len(h.entries)-1 {
			h.entries[i] = h.entries[i+1]
		}
		resize(&h.entries, len(h.entries)-1)
	}
	h.index = len(h.entries) - 1
	return true
}

history_undo :: proc(h: ^History) -> (string, bool) {
	if h == nil || !history_can_undo(h) {
		return "", false
	}
	h.index -= 1
	return h.entries[h.index], true
}

history_redo :: proc(h: ^History) -> (string, bool) {
	if h == nil || !history_can_redo(h) {
		return "", false
	}
	h.index += 1
	return h.entries[h.index], true
}

history_can_undo :: proc(h: ^History) -> bool {
	if h == nil {
		return false
	}
	return h.index > 0
}

history_can_redo :: proc(h: ^History) -> bool {
	if h == nil {
		return false
	}
	return h.index >= 0 && h.index < len(h.entries)-1
}

@(private)
history_allocator :: proc(h: ^History) -> runtime.Allocator {
	return h.allocator if h.allocator.procedure != nil else context.allocator
}

@(private)
history_free :: proc(h: ^History, s: string) {
	if len(s) > 0 do delete(s, history_allocator(h))
}
