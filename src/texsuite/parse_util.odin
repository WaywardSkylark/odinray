// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:math"
import "core:strconv"
import "core:strings"

@(private)
is_space_byte :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f'
}

@(private)
Token_Iter :: struct {
	text: string,
	pos:  int,
}

@(private)
token_next :: proc(it: ^Token_Iter) -> (tok: string, ok: bool) {
	s := it.text
	i := it.pos
	for i < len(s) && is_space_byte(s[i]) {
		i += 1
	}
	if i >= len(s) {
		it.pos = i
		return "", false
	}
	start := i
	for i < len(s) && !is_space_byte(s[i]) {
		i += 1
	}
	it.pos = i
	return s[start:i], true
}

@(private)
token_no_more :: proc(it: ^Token_Iter) -> bool {
	_, has := token_next(it)
	return !has
}

@(private)
parse_next_int :: proc(it: ^Token_Iter) -> (v: int, ok: bool) {
	tok, has := token_next(it)
	if !has do return 0, false
	return strconv.parse_int(tok, 10)
}

@(private)
parse_next_u64 :: proc(it: ^Token_Iter) -> (v: u64, ok: bool) {
	tok, has := token_next(it)
	if !has do return 0, false
	return strconv.parse_u64(tok, 10)
}

@(private)
parse_next_f32 :: proc(it: ^Token_Iter) -> (v: f32, ok: bool) {
	tok, has := token_next(it)
	if !has do return 0, false
	v, ok = strconv.parse_f32(tok)
	if !ok do return 0, false
	if math.is_nan(v) || math.is_inf(v, 0) do return 0, false
	return v, true
}

@(private)
next_text_line :: proc(it: ^string) -> (line: string, ok: bool) {
	for {
		raw, has := strings.split_lines_iterator(it)
		if !has do return "", false
		line = strings.trim_space(raw)
		if line != "" do return line, true
	}
}
