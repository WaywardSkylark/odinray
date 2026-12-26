// SPDX-License-Identifier: GPL-2.0-or-later
// A message for the user from a call that failed, kept in the caller's own memory: nothing is allocated.
//
// Limit: 512 bytes. A longer message is cut there, never in the middle of a character.
//
//	err: errortext.Error
//	if !load(path, &err) do show(errortext.text(&err))
//	...
//	errortext.set(err, "Could not read '%s'.", path)
//
// Every procedure takes nil for "no message wanted".
package errortext

import "core:fmt"
import "core:unicode/utf8"

MAX_BYTES :: 512

Error :: struct {
	buf: [MAX_BYTES]u8,
	len: int,
}

clear :: proc(e: ^Error) {
	if e != nil do e.len = 0
}

set :: proc(e: ^Error, format: string, args: ..any) {
	if e == nil do return
	n := len(fmt.bprintf(e.buf[:], format, ..args))
	if n == len(e.buf) {   // full, so perhaps cut
		start := n - 1
		for start > n - utf8.UTF_MAX && !utf8.rune_start(e.buf[start]) do start -= 1
		if !utf8.full_rune(e.buf[start:n]) do n = start
	}
	e.len = n
}

// The message, "" for none. It borrows from e: valid until e is set or cleared again, or goes away.
text :: proc(e: ^Error) -> string {
	return string(e.buf[:e.len]) if e != nil else ""
}
