// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:lib/savefile"

@(private)
atlas_hex_value :: proc(c: u8) -> (v: int, ok: bool) {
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
atlas_write_quoted :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for ch in transmute([]u8)s {
		switch ch {
		case '\\':
			strings.write_string(b, "\\\\")
		case '"':
			strings.write_string(b, "\\\"")
		case '\n':
			strings.write_string(b, "\\n")
		case '\r':
			strings.write_string(b, "\\r")
		case '\t':
			strings.write_string(b, "\\t")
		case:
			if ch < 0x20 {
				fmt.sbprintf(b, "\\x%02x", ch)
			} else {
				strings.write_byte(b, ch)
			}
		}
	}
	strings.write_byte(b, '"')
}

@(private)
atlas_write_json_string :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for ch in transmute([]u8)s {
		switch ch {
		case '"':
			strings.write_string(b, "\\\"")
		case '\\':
			strings.write_string(b, "\\\\")
		case '\n':
			strings.write_string(b, "\\n")
		case '\r':
			strings.write_string(b, "\\r")
		case '\t':
			strings.write_string(b, "\\t")
		case 0x08:
			strings.write_string(b, "\\b")
		case 0x0C:
			strings.write_string(b, "\\f")
		case:
			if ch < 0x20 {
				fmt.sbprintf(b, "\\u%04x", ch)
			} else {
				strings.write_byte(b, ch)
			}
		}
	}
	strings.write_byte(b, '"')
}

@(private)
atlas_skip_spaces :: proc(s: string, pos: ^int) {
	for pos^ < len(s) && is_space_byte(s[pos^]) do pos^ += 1
}

@(private)
atlas_parse_quoted :: proc(s: string, pos: ^int) -> (value: string, ok: bool) {
	atlas_skip_spaces(s, pos)
	if pos^ >= len(s) || s[pos^] != '"' do return "", false
	pos^ += 1
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for pos^ < len(s) {
		ch := s[pos^]
		pos^ += 1
		if ch == '"' {
			return strings.clone(strings.to_string(b)), true
		}
		if ch == '\\' {
			if pos^ >= len(s) do return "", false
			esc := s[pos^]
			pos^ += 1
			switch esc {
			case '\\':
				strings.write_byte(&b, '\\')
			case '"':
				strings.write_byte(&b, '"')
			case 'n':
				strings.write_byte(&b, '\n')
			case 'r':
				strings.write_byte(&b, '\r')
			case 't':
				strings.write_byte(&b, '\t')
			case 'x':
				if pos^ + 2 > len(s) do return "", false
				hi, hi_ok := atlas_hex_value(s[pos^])
				lo, lo_ok := atlas_hex_value(s[pos^ + 1])
				if !hi_ok || !lo_ok do return "", false
				strings.write_byte(&b, u8(hi * 16 + lo))
				pos^ += 2
			case:
				return "", false
			}
		} else {
			strings.write_byte(&b, ch)
		}
	}
	return "", false
}

@(private)
atlas_parse_picture_line :: proc(line: string) -> (name: string, stored: string, ok: bool) {
	pos := 0
	atlas_skip_spaces(line, &pos)
	start := pos
	for pos < len(line) && !is_space_byte(line[pos]) do pos += 1
	if start == pos || line[start:pos] != "picture" do return "", "", false
	parsed_name, name_ok := atlas_parse_quoted(line, &pos)
	if !name_ok do return "", "", false
	parsed_path, path_ok := atlas_parse_quoted(line, &pos)
	if !path_ok {
		if len(parsed_name) > 0 do delete(parsed_name)
		return "", "", false
	}
	atlas_skip_spaces(line, &pos)
	if pos != len(line) {
		if len(parsed_name) > 0 do delete(parsed_name)
		if len(parsed_path) > 0 do delete(parsed_path)
		return "", "", false
	}
	return parsed_name, parsed_path, true
}

@(private)
atlas_reader_line :: proc(it: ^string, key: string) -> (rest: Token_Iter, ok: bool) {
	line, has_line := next_text_line(it)
	if !has_line do return Token_Iter{}, false
	tit := Token_Iter{text = line}
	got, has_key := token_next(&tit)
	if !has_key || got != key do return Token_Iter{}, false
	return tit, true
}

@(private)
atlas_make_export_path :: proc(dir, base, extension: string) -> (path: string, ok: bool) {
	name := fmt.aprintf("%s%s", base, extension)
	defer delete(name)
	joined, join_err := filepath.join({dir, name}, context.allocator)
	if join_err != .None {
		if len(joined) > 0 do delete(joined)
		return "", false
	}
	return joined, true
}

atlas_export_paths :: proc(dir, base_name: string) -> [dynamic]string {
	out: [dynamic]string
	dir_part := dir
	if dir_part == "" do dir_part = "."
	base := base_name
	if base == "" do base = "atlas"
	extensions := [3]string{".png", ".tga", ".json"}
	for extension in extensions {
		if path, path_ok := atlas_make_export_path(dir_part, base, extension); path_ok {
			append(&out, path)
		}
	}
	return out
}

atlas_export_conflicts :: proc(dir, base_name: string) -> [dynamic]string {
	paths := atlas_export_paths(dir, base_name)
	conflicts: [dynamic]string
	for path in paths {
		if os.exists(path) {
			append(&conflicts, path)
		} else {
			delete(path)
		}
	}
	delete(paths)
	return conflicts
}

atlas_save :: proc(a: ^Atlas, path: string, overwrite := false) -> (ok: bool, message: string) {
	if a == nil do return false, "no atlas to save"
	if !overwrite && os.exists(path) do return false, "that file already exists"
	if a.padding < 0 || a.padding > ATLAS_MAX_PADDING {
		return false, "the padding must be between 0 and 16"
	}
	if a.fixed_size < 1 || a.fixed_size > ATLAS_MAX_SIZE {
		return false, "the fixed size must be between 1 and 2048"
	}
	if len(a.pictures) > ATLAS_MAX_PICTURES do return false, "the atlas has too many pictures"
	for i in 0 ..< len(a.pictures) {
		pic := a.pictures[i]
		if strings.trim_space(pic.name) == "" do return false, "a picture name is empty"
		for j in 0 ..< i {
			if a.pictures[j].name == pic.name do return false, "picture names must be unique"
		}
		if len(pic.path) == 0 do return false, "a picture path is empty"
	}
	atlas_abs_path, abs_err := filepath.abs(path, context.allocator)
	atlas_abs := atlas_abs_path
	if abs_err != nil || len(atlas_abs_path) == 0 {
		if len(atlas_abs_path) > 0 do delete(atlas_abs_path)
		atlas_abs = strings.clone(path)
	}
	defer delete(atlas_abs)
	atlas_dir := filepath.dir(atlas_abs)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintf(&b, "texatlas 1\n")
	mode_name := "auto"
	if a.size_mode == .Fixed do mode_name = "fixed"
	fmt.sbprintf(&b, "size_mode %s\n", mode_name)
	fmt.sbprintf(&b, "fixed_size %d\n", a.fixed_size)
	fmt.sbprintf(&b, "padding %d\n", a.padding)
	fmt.sbprintf(&b, "picture_count %d\n", len(a.pictures))
	for i in 0 ..< len(a.pictures) {
		pic := a.pictures[i]
		abs_pic, pic_abs_err := filepath.abs(pic.path, context.allocator)
		stored := ""
		if pic_abs_err == nil && len(abs_pic) > 0 {
			rel, rel_err := filepath.rel(atlas_dir, abs_pic, context.allocator)
			if rel_err == .None && len(rel) > 0 {
				stored = rel
				delete(abs_pic)
			} else {
				if len(rel) > 0 do delete(rel)
				stored = abs_pic
			}
		} else {
			if len(abs_pic) > 0 do delete(abs_pic)
			stored = strings.clone(pic.path)
		}
		strings.write_string(&b, "picture ")
		atlas_write_quoted(&b, pic.name)
		strings.write_byte(&b, ' ')
		atlas_write_quoted(&b, savefile.written_path(stored, allocator = context.temp_allocator))
		strings.write_byte(&b, '\n')
		delete(stored)
	}
	if savefile.write(path, transmute([]u8)strings.to_string(b)) != nil {
		return false, "could not write the atlas file"
	}
	return true, ""
}

atlas_load :: proc(path: string) -> (atlas: Atlas, ok: bool, message: string) {
	loaded, loaded_ok, loaded_msg := atlas_load_impl(path)
	if !loaded_ok {
		atlas_destroy(&loaded)
		return Atlas{}, false, loaded_msg
	}
	return loaded, true, loaded_msg
}

@(private = "file")
atlas_load_impl :: proc(path: string) -> (atlas: Atlas, ok: bool, message: string) {
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		message = "could not read the atlas file"
		return
	}
	defer delete(data)
	text := string(data)
	if len(text) >= 3 && text[0] == 0xEF && text[1] == 0xBB && text[2] == 0xBF {
		text = text[3:]
	}
	it := text
	header, has_header := next_text_line(&it)
	if !has_header {
		message = "the atlas file is empty"
		return
	}
	hit := Token_Iter{text = header}
	magic, has_magic := token_next(&hit)
	if !has_magic || magic != "texatlas" {
		message = "not a texatlas file"
		return
	}
	version, has_version := token_next(&hit)
	if !has_version {
		message = "the atlas file is incomplete"
		return
	}
	if version != "1" {
		message = "unsupported texatlas version"
		return
	}
	if !token_no_more(&hit) {
		message = "the atlas file has an unexpected line"
		return
	}
	mode_rest, mode_line_ok := atlas_reader_line(&it, "size_mode")
	if !mode_line_ok {
		message = "the atlas file is incomplete or damaged"
		return
	}
	mode_token, has_mode_token := token_next(&mode_rest)
	if !has_mode_token || !token_no_more(&mode_rest) {
		message = "the atlas file has a bad size mode"
		return
	}
	if mode_token == "auto" {
		atlas.size_mode = .Auto
	} else if mode_token == "fixed" {
		atlas.size_mode = .Fixed
	} else {
		message = "the atlas file has a bad size mode"
		return
	}
	fixed_rest, fixed_line_ok := atlas_reader_line(&it, "fixed_size")
	if !fixed_line_ok {
		message = "the atlas file is incomplete or damaged"
		return
	}
	fixed_value, fixed_ok := parse_next_int(&fixed_rest)
	if !fixed_ok || !token_no_more(&fixed_rest) {
		message = "the atlas file has a bad fixed size"
		return
	}
	if fixed_value < 1 || fixed_value > ATLAS_MAX_SIZE {
		message = "the atlas file has an invalid fixed size"
		return
	}
	atlas.fixed_size = fixed_value
	pad_rest, pad_line_ok := atlas_reader_line(&it, "padding")
	if !pad_line_ok {
		message = "the atlas file is incomplete or damaged"
		return
	}
	pad_value, pad_ok := parse_next_int(&pad_rest)
	if !pad_ok || !token_no_more(&pad_rest) {
		message = "the atlas file has a bad padding"
		return
	}
	if pad_value < 0 || pad_value > ATLAS_MAX_PADDING {
		message = "the atlas file has an invalid padding"
		return
	}
	atlas.padding = pad_value
	count_rest, count_line_ok := atlas_reader_line(&it, "picture_count")
	if !count_line_ok {
		message = "the atlas file is incomplete or damaged"
		return
	}
	count_value, count_ok := parse_next_int(&count_rest)
	if !count_ok || !token_no_more(&count_rest) {
		message = "the atlas file has a bad picture count"
		return
	}
	if count_value < 0 {
		message = "the atlas file has a bad picture count"
		return
	}
	if count_value > ATLAS_MAX_PICTURES {
		message = "the atlas has too many pictures"
		return
	}
	atlas_abs_path, abs_err := filepath.abs(path, context.allocator)
	atlas_abs := atlas_abs_path
	if abs_err != nil || len(atlas_abs_path) == 0 {
		if len(atlas_abs_path) > 0 do delete(atlas_abs_path)
		atlas_abs = strings.clone(path)
	}
	defer delete(atlas_abs)
	atlas_dir := filepath.dir(atlas_abs)
	if count_value > 0 {
		atlas.pictures = make([dynamic]Atlas_Picture, 0, count_value)
	}
	seen_names: [dynamic]string
	defer {
		for seen in seen_names {
			if len(seen) > 0 do delete(seen)
		}
		delete(seen_names)
	}
	failures := strings.builder_make(context.temp_allocator)
	failed_count := 0
	for _ in 0 ..< count_value {
		line, has_line := next_text_line(&it)
		if !has_line {
			message = "the atlas file is incomplete"
			return
		}
		stored_name, stored_path, parse_ok := atlas_parse_picture_line(line)
		if !parse_ok {
			message = "the atlas file has a bad picture line"
			return
		}
		if strings.trim_space(stored_name) == "" {
			if len(stored_name) > 0 do delete(stored_name)
			if len(stored_path) > 0 do delete(stored_path)
			message = "the atlas file has a picture with an empty name"
			return
		}
		if len(stored_path) == 0 {
			if len(stored_name) > 0 do delete(stored_name)
			if len(stored_path) > 0 do delete(stored_path)
			message = "the atlas file has a picture with an empty path"
			return
		}
		duplicate := false
		for existing_name in seen_names {
			if existing_name == stored_name {
				duplicate = true
				break
			}
		}
		if duplicate {
			if len(stored_name) > 0 do delete(stored_name)
			if len(stored_path) > 0 do delete(stored_path)
			message = "the atlas file has duplicate picture names"
			return
		}
		append(&seen_names, strings.clone(stored_name))
		resolved_path := ""
		if filepath.is_abs(stored_path) {
			resolved_path = strings.clone(stored_path)
		} else {
			joined, join_err := filepath.join({atlas_dir, stored_path}, context.allocator)
			if join_err == .None && len(joined) > 0 {
				resolved_path = joined
			} else {
				if len(joined) > 0 do delete(joined)
				resolved_path = strings.clone(stored_path)
			}
		}
		pic, pic_ok, pic_message := atlas_load_picture_with_label(resolved_path, stored_path)
		if len(resolved_path) > 0 do delete(resolved_path)
		if !pic_ok {
			if pic_message == "" do pic_message = fmt.tprintf("%s: could not read the picture", stored_path)
			if failed_count > 0 do strings.write_string(&failures, "; ")
			strings.write_string(&failures, pic_message)
			failed_count += 1
			if len(stored_name) > 0 do delete(stored_name)
			if len(stored_path) > 0 do delete(stored_path)
			continue
		}
		if len(pic.name) > 0 do delete(pic.name)
		pic.name = stored_name
		if len(stored_path) > 0 do delete(stored_path)
		atlas_picture_adopt(&pic)
		append(&atlas.pictures, pic)
	}
	if _, has_extra := next_text_line(&it); has_extra {
		message = "the atlas file has extra data"
		return
	}
	if count_value > 0 && len(atlas.pictures) == 0 {
		if failed_count > 0 {
			message = strings.to_string(failures)
		}
		if message == "" do message = "no pictures could be loaded"
		return
	}
	if failed_count > 0 {
		message = strings.to_string(failures)
	} else {
		message = ""
	}
	ok = true
	return
}

atlas_export :: proc(a: ^Atlas, dir, base_name: string, overwrite := false) -> (ok: bool, message: string) {
	if a == nil do return false, "no atlas to export"
	pack, pack_ok, pack_message := atlas_pack(a)
	if !pack_ok do return false, pack_message
	defer atlas_pack_destroy(&pack)
	pixels := atlas_render_with_pack(a, &pack)
	if pixels == nil do return false, "could not render the atlas"
	defer delete(pixels)
	dir_part := dir
	if dir_part == "" do dir_part = "."
	base := base_name
	if base == "" do base = "atlas"
	paths := atlas_export_paths(dir_part, base)
	defer {
		for path in paths do delete(path)
		delete(paths)
	}
	if len(paths) != 3 do return false, "could not build the export paths"
	if !overwrite {
		for path in paths {
			if os.exists(path) {
				return false, fmt.tprintf("files already exist: %s", path)
			}
		}
	}
	if !os.is_dir(dir_part) {
		mkdir_err := os.make_directory_all(dir_part)
		if mkdir_err != nil && !os.is_dir(dir_part) {
			return false, "could not create the output folder"
		}
	}
	if !write_png_file(paths[0], pixels, pack.width, pack.height) {
		return false, "could not write the png file"
	}
	if !write_tga_file(paths[1], pixels, pack.width, pack.height) {
		return false, "could not write the tga file"
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "{\n")
	fmt.sbprintf(&b, "  \"width\": %d,\n", pack.width)
	fmt.sbprintf(&b, "  \"height\": %d,\n", pack.height)
	strings.write_string(&b, "  \"pictures\": [\n")
	for pl, i in pack.placements {
		name := ""
		if pl.index >= 0 && pl.index < len(a.pictures) do name = a.pictures[pl.index].name
		strings.write_string(&b, "    {\"name\": ")
		atlas_write_json_string(&b, name)
		fmt.sbprintf(&b, ", \"x\": %d, \"y\": %d, \"w\": %d, \"h\": %d", pl.x, pl.y, pl.w, pl.h)
		strings.write_byte(&b, '}')
		if i + 1 < len(pack.placements) do strings.write_byte(&b, ',')
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, "  ]\n}\n")
	if savefile.write(paths[2], transmute([]u8)strings.to_string(b)) != nil {
		return false, "could not write the json file"
	}
	return true, "exported 3 files"
}
