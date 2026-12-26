// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:os"
import "core:strings"
import "src:lib/savefile"

palette_add :: proc(pal: ^[dynamic][3]u8, colour: [3]u8) -> int {
	if pal == nil do return -1
	for existing, i in pal^ {
		if existing == colour do return i
	}
	if len(pal^) >= MAX_PALETTE do return -1
	append(pal, colour)
	return len(pal^) - 1
}

palette_remove :: proc(pal: ^[dynamic][3]u8, index: int) -> bool {
	if pal == nil do return false
	if index < 0 || index >= len(pal^) do return false
	ordered_remove(pal, index)
	return true
}

nearest_palette_index :: proc(palette: [][3]u8, colour: [3]u8) -> int {
	if len(palette) == 0 do return -1
	best_index := 0
	best_dist := max(int)
	for entry, i in palette {
		dr := int(colour[0]) - int(entry[0])
		dg := int(colour[1]) - int(entry[1])
		db := int(colour[2]) - int(entry[2])
		dist := dr * dr + dg * dg + db * db
		if dist < best_dist {
			best_dist = dist
			best_index = i
		}
	}
	return best_index
}

reduce_pixels :: proc(pixels: []u8, palette: [][3]u8) -> int {
	if len(palette) == 0 do return 0
	changed := 0
	for i := 0; i + 3 < len(pixels); i += 4 {
		colour := [3]u8{pixels[i], pixels[i + 1], pixels[i + 2]}
		index := nearest_palette_index(palette, colour)
		target := palette[index]
		if target != colour {
			pixels[i] = target[0]
			pixels[i + 1] = target[1]
			pixels[i + 2] = target[2]
			changed += 1
		}
	}
	return changed
}

@(private)
hex_digit :: proc(c: u8) -> (v: int, ok: bool) {
	switch c {
	case '0' ..= '9':
		return int(c - '0'), true
	case 'a' ..= 'f':
		return int(c - 'a') + 10, true
	case 'A' ..= 'F':
		return int(c - 'A') + 10, true
	}
	return 0, false
}

@(private)
parse_hex_colour :: proc(text: string) -> (colour: [3]u8, ok: bool) {
	if len(text) != 6 do return [3]u8{}, false
	out: [3]u8
	for i in 0 ..< 3 {
		hi, hi_ok := hex_digit(text[i * 2])
		if !hi_ok do return [3]u8{}, false
		lo, lo_ok := hex_digit(text[i * 2 + 1])
		if !lo_ok do return [3]u8{}, false
		out[i] = u8(hi * 16 + lo)
	}
	return out, true
}

@(private)
parse_u8_token :: proc(it: ^Token_Iter) -> (v: int, ok: bool) {
	r, rok := parse_next_int(it)
	if !rok do return 0, false
	if r < 0 || r > 255 do return 0, false
	return r, true
}

palette_load :: proc(path: string) -> (pal: [dynamic][3]u8, ok: bool, message: string) {
	loaded, loaded_ok, loaded_msg := palette_load_impl(path)
	if !loaded_ok {
		delete(loaded)
		return [dynamic][3]u8{}, false, loaded_msg
	}
	return loaded, true, loaded_msg
}

@(private = "file")
palette_load_impl :: proc(path: string) -> (pal: [dynamic][3]u8, ok: bool, message: string) {
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		message = "could not read the palette file"
		return
	}
	defer delete(data)
	pal = make([dynamic][3]u8)
	text := string(data)
	if len(text) >= 3 && text[0] == 0xEF && text[1] == 0xBB && text[2] == 0xBF {
		text = text[3:]
	}
	it := text
	first, has_first := next_text_line(&it)
	if !has_first {
		message = "the palette file is empty"
		return
	}
	if first == "GIMP Palette" {
		for {
			line, has_line := next_text_line(&it)
			if !has_line do break
			if line[0] == '#' do continue
			if strings.has_prefix(line, "Name:") || strings.has_prefix(line, "Columns:") do continue
			lit := Token_Iter{text = line}
			r, rok := parse_u8_token(&lit)
			g, gok := parse_u8_token(&lit)
			b, bok := parse_u8_token(&lit)
			if !rok || !gok || !bok {
				message = "the palette file has a bad colour line"
				return
			}
			if len(pal) >= MAX_PALETTE {
				message = "the palette has more than 256 colours"
				return
			}
			append(&pal, [3]u8{u8(r), u8(g), u8(b)})
		}
	} else if first == "JASC-PAL" {
		version_line, has_version := next_text_line(&it)
		if !has_version || version_line != "0100" {
			message = "the palette file is not a valid JASC palette"
			return
		}
		count_line, has_count := next_text_line(&it)
		if !has_count {
			message = "the palette file is incomplete"
			return
		}
		cit := Token_Iter{text = count_line}
		count, count_ok := parse_next_int(&cit)
		if !count_ok || !token_no_more(&cit) || count < 0 {
			message = "the palette file has a bad colour count"
			return
		}
		if count > MAX_PALETTE {
			message = "the palette has more than 256 colours"
			return
		}
		for _ in 0 ..< count {
			line, has_line := next_text_line(&it)
			if !has_line {
				message = "the palette file is incomplete"
				return
			}
			lit := Token_Iter{text = line}
			r, rok := parse_u8_token(&lit)
			g, gok := parse_u8_token(&lit)
			b, bok := parse_u8_token(&lit)
			if !rok || !gok || !bok || !token_no_more(&lit) {
				message = "the palette file has a bad colour line"
				return
			}
			append(&pal, [3]u8{u8(r), u8(g), u8(b)})
		}
		if _, extra := next_text_line(&it); extra {
			message = "the palette file has extra data"
			return
		}
	} else {
		it = text
		for {
			line, has_line := next_text_line(&it)
			if !has_line do break
			if line[0] == '#' {
				rest := line[1:]
				handled := false
				if len(rest) >= 6 {
					raw, hex_ok := parse_hex_colour(rest[:6])
					if hex_ok && (len(rest) == 6 || is_space_byte(rest[6])) {
						if len(pal) >= MAX_PALETTE {
							message = "the palette has more than 256 colours"
							return
						}
						append(&pal, raw)
						handled = true
					}
				}
				if handled do continue
				continue
			}
			tit := Token_Iter{text = line}
			tok, has_tok := token_next(&tit)
			if !has_tok do continue
			raw, hex_ok := parse_hex_colour(tok)
			if !hex_ok {
				message = "the palette file has a bad colour line"
				return
			}
			if len(pal) >= MAX_PALETTE {
				message = "the palette has more than 256 colours"
				return
			}
			append(&pal, raw)
		}
	}
	if len(pal) == 0 {
		message = "the palette has no colours"
		return
	}
	ok = true
	message = ""
	return
}

palette_save :: proc(path: string, pal: [][3]u8, overwrite := false) -> (ok: bool, message: string) {
	if !overwrite && os.exists(path) {
		return false, "that file already exists"
	}
	if len(pal) == 0 {
		return false, "the palette is empty"
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "GIMP Palette\n")
	strings.write_string(&b, "Name: Texture suite\n")
	strings.write_string(&b, "Columns: 8\n")
	strings.write_string(&b, "#\n")
	for colour in pal {
		fmt.sbprintf(&b, "%d %d %d\n", colour[0], colour[1], colour[2])
	}
	if savefile.write(path, transmute([]u8)strings.to_string(b)) != nil {
		return false, "could not write the palette file"
	}
	return true, ""
}
