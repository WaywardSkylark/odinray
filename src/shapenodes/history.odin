// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:strings"

History :: struct {
	entries: [dynamic]string,
	index:   int,
	limit:   int,
}

history_init :: proc(limit := 100) -> History {
	lim := limit
	if lim < 2 {
		lim = 2
	}
	return History{index = -1, limit = lim}
}

history_destroy :: proc(h: ^History) {
	if h == nil {
		return
	}
	for s in h.entries {
		free_owned_string(s)
	}
	delete(h.entries)
	h.entries = nil
	h.index = -1
}

history_reset :: proc(h: ^History, json: string) {
	if h == nil {
		return
	}
	for s in h.entries {
		free_owned_string(s)
	}
	clear(&h.entries)
	append(&h.entries, strings.clone(json))
	h.index = 0
}

history_current :: proc(h: ^History) -> (string, bool) {
	if h == nil || h.index < 0 || h.index >= len(h.entries) {
		return "", false
	}
	return h.entries[h.index], true
}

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
			free_owned_string(h.entries[i])
		}
		resize(&h.entries, h.index+1)
	}
	append(&h.entries, strings.clone(json))
	// Trim to limit from the front.
	for len(h.entries) > h.limit {
		free_owned_string(h.entries[0])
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
