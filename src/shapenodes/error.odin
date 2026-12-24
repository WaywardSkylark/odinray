// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:fmt"

Error :: struct {
	buf: [512]u8,
	len: int,
}

err_clear :: proc(e: ^Error) {
	if e == nil {
		return
	}
	e.len = 0
}

err_set :: proc(e: ^Error, format: string, args: ..any) {
	if e == nil {
		return
	}
	s := fmt.bprintf(e.buf[:], format, ..args)
	n := len(s)
	if n > len(e.buf) {
		n = len(e.buf)
	}
	e.len = n
}

err_text :: proc(e: ^Error) -> string {
	if e == nil || e.len <= 0 {
		return ""
	}
	n := e.len
	if n > len(e.buf) {
		n = len(e.buf)
	}
	return string(e.buf[:n])
}
