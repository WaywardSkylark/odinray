// SPDX-License-Identifier: GPL-2.0-or-later
package formula

import "core:strings"
import "../errortext"

CACHE_MAX :: 50

// Formulas already read, for a caller that works from the text each time. An empty one is ready to use; the caller
// owns it and frees it with cache_destroy. Not for several threads at once.
Cache :: struct {
	entries: [dynamic]Cache_Entry,
}

@(private)
Cache_Entry :: struct {
	source:  string,
	formula: ^Formula,
}

// The compiled formula for source, read now or before. The cache owns it: use it until the next call with this cache,
// which may empty it when CACHE_MAX formulas are in. The first call decides the allocator. Errors are not kept.
cached :: proc(c: ^Cache, source: string, err: ^errortext.Error, allocator := context.allocator) -> (f: ^Formula, ok: bool) {
	errortext.clear(err)
	for entry in c.entries do if entry.source == source do return entry.formula, true
	if c.entries == nil do c.entries.allocator = allocator
	context.allocator = c.entries.allocator
	made := compile(source, err) or_return
	if len(c.entries) >= CACHE_MAX do cache_clear(c)
	f = new_clone(made)
	append(&c.entries, Cache_Entry{strings.clone(source), f})
	return f, true
}

@(private)
cache_clear :: proc(c: ^Cache) {
	context.allocator = c.entries.allocator
	for entry in c.entries {
		destroy(entry.formula)
		free(entry.formula)
		delete(entry.source)
	}
	clear(&c.entries)
}

cache_destroy :: proc(c: ^Cache) {
	if c.entries == nil do return
	cache_clear(c)
	delete(c.entries)
	c^ = {}
}
