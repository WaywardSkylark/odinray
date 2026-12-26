// SPDX-License-Identifier: GPL-2.0-or-later
package graphs

import "core:math"
import "core:strconv"
import "core:strings"
import "../errortext"

JSON_MAX_NESTING :: 64

Json_Kind :: enum {
	Null,
	Bool,
	Number,
	String,
	Array,
	Object,
}

Json_Member :: struct {
	key:   string,
	value: ^Json_Value,
}

Json_Value :: struct {
	kind:    Json_Kind,
	boolean: bool,
	number:  f64,
	string:  string,
	array:   [dynamic]^Json_Value,
	members: [dynamic]Json_Member,
}

// Frees a whole tree; give the allocator json_parse_text got.
json_destroy :: proc(v: ^Json_Value, allocator := context.allocator) {
	context.allocator = allocator
	if v == nil {
		return
	}
	#partial switch v.kind {
	case .String:
		free_owned_string(v.string)
	case .Array:
		for c in v.array {
			json_destroy(c)
		}
		delete(v.array)
	case .Object:
		for m in v.members {
			free_owned_string(m.key)
			json_destroy(m.value)
		}
		delete(v.members)
	}
	free(v)
}

@(private)
Json_Parser :: struct {
	text:   string,
	pos:    int,
	err:    ^errortext.Error,
	failed: bool,
}

@(private)
json_parse_fail :: proc(p: ^Json_Parser, format: string, args: ..any) {
	if p.failed {
		return
	}
	p.failed = true
	errortext.set(p.err, format, ..args)
}

@(private)
json_skip_ws :: proc(p: ^Json_Parser) {
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			p.pos += 1
		} else {
			break
		}
	}
}

@(private)
json_append_utf8 :: proc(buf: ^[dynamic]u8, r: u32) {
	cp := r
	if cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) {
		cp = 0xFFFD
	}
	if cp <= 0x7F {
		append(buf, u8(cp))
	} else if cp <= 0x7FF {
		append(buf, u8(0xC0 | (cp >> 6)))
		append(buf, u8(0x80 | (cp & 0x3F)))
	} else if cp <= 0xFFFF {
		append(buf, u8(0xE0 | (cp >> 12)))
		append(buf, u8(0x80 | ((cp >> 6) & 0x3F)))
		append(buf, u8(0x80 | (cp & 0x3F)))
	} else {
		append(buf, u8(0xF0 | (cp >> 18)))
		append(buf, u8(0x80 | ((cp >> 12) & 0x3F)))
		append(buf, u8(0x80 | ((cp >> 6) & 0x3F)))
		append(buf, u8(0x80 | (cp & 0x3F)))
	}
}

@(private)
json_hex_val :: proc(c: byte) -> (u32, bool) {
	if c >= '0' && c <= '9' {
		return u32(c - '0'), true
	}
	if c >= 'a' && c <= 'f' {
		return u32(c-'a') + 10, true
	}
	if c >= 'A' && c <= 'F' {
		return u32(c-'A') + 10, true
	}
	return 0, false
}

@(private)
json_parse_hex4 :: proc(p: ^Json_Parser) -> (u32, bool) {
	if p.pos+4 > len(p.text) {
		json_parse_fail(p, "Invalid JSON at position %d: incomplete unicode escape.", p.pos)
		return 0, false
	}
	val: u32 = 0
	for i in 0..<4 {
		h, ok := json_hex_val(p.text[p.pos+i])
		if !ok {
			json_parse_fail(p, "Invalid JSON at position %d: bad unicode escape.", p.pos+i)
			return 0, false
		}
		val = val*16 + h
	}
	p.pos += 4
	return val, true
}

@(private)
json_bytes_to_string :: proc(buf: ^[dynamic]u8) -> string {
	if len(buf) == 0 {
		delete(buf^)
		return ""
	}
	out := make([]u8, len(buf))
	copy(out, buf[:])
	delete(buf^)
	return string(out)
}

@(private)
json_parse_string :: proc(p: ^Json_Parser) -> (string, bool) {
	// Assumes p.text[p.pos] == '"'
	p.pos += 1
	buf := make([dynamic]u8)
	for {
		if p.pos >= len(p.text) {
			delete(buf)
			json_parse_fail(p, "Invalid JSON: unterminated text string.")
			return "", false
		}
		c := p.text[p.pos]
		if c == '"' {
			p.pos += 1
			return json_bytes_to_string(&buf), true
		}
		if c == '\\' {
			p.pos += 1
			if p.pos >= len(p.text) {
				delete(buf)
				json_parse_fail(p, "Invalid JSON: unterminated escape sequence.")
				return "", false
			}
			e := p.text[p.pos]
			p.pos += 1
			switch e {
			case '"':
				append(&buf, '"')
			case '\\':
				append(&buf, '\\')
			case '/':
				append(&buf, '/')
			case 'b':
				append(&buf, 8)
			case 'f':
				append(&buf, 12)
			case 'n':
				append(&buf, '\n')
			case 'r':
				append(&buf, '\r')
			case 't':
				append(&buf, '\t')
			case 'u':
				code, ok := json_parse_hex4(p)
				if !ok {
					delete(buf)
					return "", false
				}
				if code >= 0xD800 && code <= 0xDBFF {
					// Try to combine a surrogate pair, but do not fail if the next
					// escape is not a valid low surrogate: it is decoded as its own escape.
					combined := false
					if p.pos+6 <= len(p.text) && p.text[p.pos] == '\\' && p.text[p.pos+1] == 'u' {
						h0, ok0 := json_hex_val(p.text[p.pos+2])
						h1, ok1 := json_hex_val(p.text[p.pos+3])
						h2, ok2 := json_hex_val(p.text[p.pos+4])
						h3, ok3 := json_hex_val(p.text[p.pos+5])
						if ok0 && ok1 && ok2 && ok3 {
							low := h0*4096 + h1*256 + h2*16 + h3
							if low >= 0xDC00 && low <= 0xDFFF {
								full := 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
								json_append_utf8(&buf, full)
								p.pos += 6
								combined = true
							}
						}
					}
					if !combined {
						json_append_utf8(&buf, code)
					}
				} else {
					json_append_utf8(&buf, code)
				}
			case:
				delete(buf)
				json_parse_fail(p, "Invalid JSON at position %d: bad escape sequence.", p.pos-1)
				return "", false
			}
			continue
		}
		if c < 0x20 {
			delete(buf)
			json_parse_fail(p, "Invalid JSON at position %d: control character in string.", p.pos)
			return "", false
		}
		append(&buf, c)
		p.pos += 1
	}
}

@(private)
is_digit_byte :: proc(c: byte) -> bool {
	return c >= '0' && c <= '9'
}

@(private)
json_parse_number :: proc(p: ^Json_Parser) -> (f64, bool) {
	start := p.pos
	if p.pos < len(p.text) && p.text[p.pos] == '-' {
		p.pos += 1
	}
	if p.pos >= len(p.text) || !is_digit_byte(p.text[p.pos]) {
		json_parse_fail(p, "Invalid JSON at position %d: bad number.", start)
		return 0, false
	}
	if p.text[p.pos] == '0' {
		p.pos += 1
		if p.pos < len(p.text) && is_digit_byte(p.text[p.pos]) {
			json_parse_fail(p, "Invalid JSON at position %d: leading zero in number.", p.pos)
			return 0, false
		}
	} else {
		for p.pos < len(p.text) && is_digit_byte(p.text[p.pos]) {
			p.pos += 1
		}
	}
	if p.pos < len(p.text) && p.text[p.pos] == '.' {
		p.pos += 1
		if p.pos >= len(p.text) || !is_digit_byte(p.text[p.pos]) {
			json_parse_fail(p, "Invalid JSON at position %d: bad fraction.", p.pos)
			return 0, false
		}
		for p.pos < len(p.text) && is_digit_byte(p.text[p.pos]) {
			p.pos += 1
		}
	}
	if p.pos < len(p.text) && (p.text[p.pos] == 'e' || p.text[p.pos] == 'E') {
		p.pos += 1
		if p.pos < len(p.text) && (p.text[p.pos] == '+' || p.text[p.pos] == '-') {
			p.pos += 1
		}
		if p.pos >= len(p.text) || !is_digit_byte(p.text[p.pos]) {
			json_parse_fail(p, "Invalid JSON at position %d: bad exponent.", p.pos)
			return 0, false
		}
		for p.pos < len(p.text) && is_digit_byte(p.text[p.pos]) {
			p.pos += 1
		}
	}
	text := p.text[start:p.pos]
	val, ok := strconv.parse_f64(text)
	if !ok && !math.is_inf(val, 0) {
		json_parse_fail(p, "Invalid JSON number '%s'.", text)
		return 0, false
	}
	return val, true
}

@(private)
json_parse_value :: proc(p: ^Json_Parser, depth: int) -> (^Json_Value, bool) {
	json_skip_ws(p)
	if p.pos >= len(p.text) {
		json_parse_fail(p, "Invalid JSON: unexpected end of text.")
		return nil, false
	}
	c := p.text[p.pos]
	switch c {
	case '{':
		if depth >= JSON_MAX_NESTING {
			json_parse_fail(p, "The file is nested too deeply (the limit is 64 levels).")
			return nil, false
		}
		p.pos += 1
		obj := new(Json_Value)
		obj.kind = .Object
		json_skip_ws(p)
		if p.pos < len(p.text) && p.text[p.pos] == '}' {
			p.pos += 1
			return obj, true
		}
		for {
			json_skip_ws(p)
			if p.pos >= len(p.text) || p.text[p.pos] != '"' {
				json_parse_fail(p, "Invalid JSON at position %d: object key must be a string.", p.pos)
				json_destroy(obj)
				return nil, false
			}
			key, kok := json_parse_string(p)
			if !kok {
				json_destroy(obj)
				return nil, false
			}
			json_skip_ws(p)
			if p.pos >= len(p.text) || p.text[p.pos] != ':' {
				free_owned_string(key)
				json_parse_fail(p, "Invalid JSON at position %d: expected ':'.", p.pos)
				json_destroy(obj)
				return nil, false
			}
			p.pos += 1
			val, vok := json_parse_value(p, depth+1)
			if !vok {
				free_owned_string(key)
				json_destroy(obj)
				return nil, false
			}
			append(&obj.members, Json_Member{key = key, value = val})
			json_skip_ws(p)
			if p.pos < len(p.text) && p.text[p.pos] == ',' {
				p.pos += 1
				continue
			}
			if p.pos < len(p.text) && p.text[p.pos] == '}' {
				p.pos += 1
				return obj, true
			}
			json_parse_fail(p, "Invalid JSON at position %d: expected ',' or '}'.", p.pos)
			json_destroy(obj)
			return nil, false
		}
	case '[':
		if depth >= JSON_MAX_NESTING {
			json_parse_fail(p, "The file is nested too deeply (the limit is 64 levels).")
			return nil, false
		}
		p.pos += 1
		arr := new(Json_Value)
		arr.kind = .Array
		json_skip_ws(p)
		if p.pos < len(p.text) && p.text[p.pos] == ']' {
			p.pos += 1
			return arr, true
		}
		for {
			val, vok := json_parse_value(p, depth+1)
			if !vok {
				json_destroy(arr)
				return nil, false
			}
			append(&arr.array, val)
			json_skip_ws(p)
			if p.pos < len(p.text) && p.text[p.pos] == ',' {
				p.pos += 1
				continue
			}
			if p.pos < len(p.text) && p.text[p.pos] == ']' {
				p.pos += 1
				return arr, true
			}
			json_parse_fail(p, "Invalid JSON at position %d: expected ',' or ']'.", p.pos)
			json_destroy(arr)
			return nil, false
		}
	case '"':
		s, sok := json_parse_string(p)
		if !sok {
			return nil, false
		}
		v := new(Json_Value)
		v.kind = .String
		v.string = s
		return v, true
	case 't':
		if p.pos+4 <= len(p.text) && p.text[p.pos:p.pos+4] == "true" {
			p.pos += 4
			v := new(Json_Value)
			v.kind = .Bool
			v.boolean = true
			return v, true
		}
		json_parse_fail(p, "Invalid JSON at position %d: bad literal.", p.pos)
		return nil, false
	case 'f':
		if p.pos+5 <= len(p.text) && p.text[p.pos:p.pos+5] == "false" {
			p.pos += 5
			v := new(Json_Value)
			v.kind = .Bool
			v.boolean = false
			return v, true
		}
		json_parse_fail(p, "Invalid JSON at position %d: bad literal.", p.pos)
		return nil, false
	case 'n':
		if p.pos+4 <= len(p.text) && p.text[p.pos:p.pos+4] == "null" {
			p.pos += 4
			v := new(Json_Value)
			v.kind = .Null
			return v, true
		}
		json_parse_fail(p, "Invalid JSON at position %d: bad literal.", p.pos)
		return nil, false
	case '-', '0'..='9':
		val, ok := json_parse_number(p)
		if !ok {
			return nil, false
		}
		v := new(Json_Value)
		v.kind = .Number
		v.number = val
		return v, true
	}
	json_parse_fail(p, "Invalid JSON at position %d: unexpected character '%s'.", p.pos, p.text[p.pos:p.pos+1])
	return nil, false
}

// Reads any JSON text into a tree of its own, up to JSON_MAX_NESTING deep. The caller frees it with json_destroy; after
// an error there is nothing to free.
json_parse_text :: proc(text: string, err: ^errortext.Error, allocator := context.allocator) -> (^Json_Value, bool) {
	context.allocator = allocator
	errortext.clear(err)
	p := Json_Parser{text = text, pos = 0, err = err}
	json_skip_ws(&p)
	if p.pos >= len(p.text) {
		json_parse_fail(&p, "Invalid JSON: the document is empty.")
		return nil, false
	}
	val, ok := json_parse_value(&p, 0)
	if !ok {
		return nil, false
	}
	json_skip_ws(&p)
	if p.pos != len(p.text) {
		json_parse_fail(&p, "Invalid JSON: trailing text at position %d.", p.pos)
		json_destroy(val)
		return nil, false
	}
	return val, true
}

// A member of an object. It is the tree's.
json_lookup :: proc(obj: ^Json_Value, key: string) -> (^Json_Value, bool) {
	if obj == nil || obj.kind != .Object {
		return nil, false
	}
	// Last duplicate key wins, like JSON.parse / JS object literals.
	for i := len(obj.members)-1; i >= 0; i -= 1 {
		if obj.members[i].key == key {
			return obj.members[i].value, true
		}
	}
	return nil, false
}

// ---- JSON writing ----

@(private)
builder_finish :: proc(sb: ^strings.Builder) -> string {
	s := string(sb.buf[:])
	out := strings.clone(s)
	delete(sb.buf)
	return out
}

json_write_escaped_string :: proc(sb: ^strings.Builder, s: string) {
	strings.write_byte(sb, '"')
	for i in 0..<len(s) {
		c := s[i]
		switch c {
		case '"':
			strings.write_string(sb, "\\\"")
		case '\\':
			strings.write_string(sb, "\\\\")
		case 8:
			strings.write_string(sb, "\\b")
		case 12:
			strings.write_string(sb, "\\f")
		case '\n':
			strings.write_string(sb, "\\n")
		case '\r':
			strings.write_string(sb, "\\r")
		case '\t':
			strings.write_string(sb, "\\t")
		case:
			if c < 0x20 {
				hex := "0123456789abcdef"
				strings.write_string(sb, "\\u00")
				strings.write_byte(sb, hex[(c >> 4) & 0xF])
				strings.write_byte(sb, hex[c & 0xF])
			} else {
				strings.write_byte(sb, c)
			}
		}
	}
	strings.write_byte(sb, '"')
}

json_write_number :: proc(sb: ^strings.Builder, v: f64) {
	if !is_finite(v) {
		strings.write_string(sb, "null")
		return
	}
	if v == 0 {
		strings.write_string(sb, "0")
		return
	}
	if v == math.trunc(v) && math.abs(v) < 1e15 {
		strings.write_i64(sb, i64(v))
		return
	}
	buf: [64]u8
	out, ok := strconv.write_float(buf[:], v, 'g', -1, 64, flags = {})
	if ok {
		strings.write_string(sb, out)
	} else {
		strings.write_f64(sb, v, 'g', false)
	}
}
