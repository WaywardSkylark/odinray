// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:encoding/base64"
import "core:fmt"
import "core:os"
import "core:strings"
import "src:lib/savefile"

@(private)
layer_kind_name :: proc(kind: Layer_Kind) -> string {
	switch kind {
	case .Flat:
		return "Flat"
	case .Noise:
		return "Noise"
	case .Bricks:
		return "Bricks"
	case .Tiles:
		return "Tiles"
	case .Grime:
		return "Grime"
	case .Edge_Wear:
		return "Edge_Wear"
	case .Corrosion:
		return "Corrosion"
	case .Details:
		return "Details"
	case .Paint:
		return "Paint"
	}
	return "Flat"
}

@(private)
layer_kind_from_name :: proc(name: string) -> (kind: Layer_Kind, ok: bool) {
	switch name {
	case "Flat":
		return .Flat, true
	case "Noise":
		return .Noise, true
	case "Bricks":
		return .Bricks, true
	case "Tiles":
		return .Tiles, true
	case "Grime":
		return .Grime, true
	case "Edge_Wear":
		return .Edge_Wear, true
	case "Corrosion":
		return .Corrosion, true
	case "Details":
		return .Details, true
	case "Paint":
		return .Paint, true
	case:
		return .Flat, false
	}
}

@(private)
detail_kind_name :: proc(kind: Details_Kind) -> string {
	switch kind {
	case .Rivets:
		return "Rivets"
	case .Scratches:
		return "Scratches"
	case .Cracks:
		return "Cracks"
	case .Panel_Lines:
		return "Panel_Lines"
	}
	return "Rivets"
}

@(private)
detail_kind_from_name :: proc(name: string) -> (kind: Details_Kind, ok: bool) {
	switch name {
	case "Rivets":
		return .Rivets, true
	case "Scratches":
		return .Scratches, true
	case "Cracks":
		return .Cracks, true
	case "Panel_Lines":
		return .Panel_Lines, true
	case:
		return .Rivets, false
	}
}

@(private)
blend_mode_name :: proc(mode: Blend_Mode) -> string {
	switch mode {
	case .Normal:
		return "Normal"
	case .Multiply:
		return "Multiply"
	case .Screen:
		return "Screen"
	case .Overlay:
		return "Overlay"
	case .Add:
		return "Add"
	}
	return "Normal"
}

@(private)
blend_mode_from_name :: proc(name: string) -> (mode: Blend_Mode, ok: bool) {
	switch name {
	case "Normal":
		return .Normal, true
	case "Multiply":
		return .Multiply, true
	case "Screen":
		return .Screen, true
	case "Overlay":
		return .Overlay, true
	case "Add":
		return .Add, true
	case:
		return .Normal, false
	}
}

@(private)
Doc_Reader :: struct {
	it:      string,
	failed:  bool,
	message: string,
}

@(private)
reader_fail :: proc(r: ^Doc_Reader, text: string) -> bool {
	r.failed = true
	r.message = text
	return false
}

@(private)
reader_expect :: proc(r: ^Doc_Reader, key: string) -> (tokens: Token_Iter, ok: bool) {
	if r.failed do return Token_Iter{}, false
	line, has_line := next_text_line(&r.it)
	if !has_line {
		reader_fail(r, "the document file is incomplete")
		return Token_Iter{}, false
	}
	it := Token_Iter{text = line}
	got, has_key := token_next(&it)
	if !has_key || got != key {
		reader_fail(r, "the document file has an unexpected line")
		return Token_Iter{}, false
	}
	return it, true
}

@(private)
reader_exact :: proc(r: ^Doc_Reader, key: string) -> bool {
	it, ok := reader_expect(r, key)
	if !ok do return false
	if !token_no_more(&it) {
		return reader_fail(r, "the document file has an unexpected line")
	}
	return true
}

@(private)
reader_single_token :: proc(r: ^Doc_Reader, key: string) -> (tok: string, ok: bool) {
	it, has_key := reader_expect(r, key)
	if !has_key do return "", false
	value, has_value := token_next(&it)
	if !has_value || !token_no_more(&it) {
		reader_fail(r, "the document file has an unexpected line")
		return "", false
	}
	return value, true
}

@(private)
reader_int :: proc(r: ^Doc_Reader, key: string, value: ^int) -> bool {
	it, has_key := reader_expect(r, key)
	if !has_key do return false
	v, v_ok := parse_next_int(&it)
	if !v_ok || !token_no_more(&it) {
		return reader_fail(r, "the document file has a bad number")
	}
	value^ = v
	return true
}

@(private)
reader_u64 :: proc(r: ^Doc_Reader, key: string, value: ^u64) -> bool {
	it, has_key := reader_expect(r, key)
	if !has_key do return false
	v, v_ok := parse_next_u64(&it)
	if !v_ok || !token_no_more(&it) {
		return reader_fail(r, "the document file has a bad number")
	}
	value^ = v
	return true
}

@(private)
reader_f32 :: proc(r: ^Doc_Reader, key: string, value: ^f32) -> bool {
	it, has_key := reader_expect(r, key)
	if !has_key do return false
	v, v_ok := parse_next_f32(&it)
	if !v_ok || !token_no_more(&it) {
		return reader_fail(r, "the document file has a bad number")
	}
	value^ = v
	return true
}

@(private)
peek_next_key :: proc(r: ^Doc_Reader) -> (key: string, ok: bool) {
	saved := r.it
	line, has_line := next_text_line(&r.it)
	r.it = saved
	if !has_line do return "", false
	it := Token_Iter{text = line}
	tok, has_tok := token_next(&it)
	if !has_tok do return "", false
	return tok, true
}

@(private)
reader_colour3 :: proc(r: ^Doc_Reader, key: string, value: ^Colour) -> bool {
	it, has_key := reader_expect(r, key)
	if !has_key do return false
	x, x_ok := parse_next_f32(&it)
	y, y_ok := parse_next_f32(&it)
	z, z_ok := parse_next_f32(&it)
	if !x_ok || !y_ok || !z_ok || !token_no_more(&it) {
		return reader_fail(r, "the document file has a bad number")
	}
	value^ = Colour{x, y, z}
	return true
}

@(private)
Extra_Value_Kind :: enum {
	F32,
	Int,
	Detail_Kind,
}

@(private)
Extra_Setting :: struct {
	key:  string,
	kind: Extra_Value_Kind,
	ptr:  rawptr,
}

@(private)
read_extra_setting :: proc(r: ^Doc_Reader, entry: Extra_Setting) -> (message: string, ok: bool) {
	switch entry.kind {
	case .F32:
		if !reader_f32(r, entry.key, (^f32)(entry.ptr)) {
			return r.message, false
		}
	case .Int:
		value := (^int)(entry.ptr)
		if !reader_int(r, entry.key, value) {
			return r.message, false
		}
		if entry.key == "detail_count" && (value^ < 0 || value^ > 128) {
			return "the document file has a bad detail count", false
		}
	case .Detail_Kind:
		name, has_name := reader_single_token(r, entry.key)
		if !has_name {
			return r.message, false
		}
		kind, kind_ok := detail_kind_from_name(name)
		if !kind_ok {
			return "the document file has an unknown detail kind", false
		}
		value := (^Details_Kind)(entry.ptr)
		value^ = kind
	}
	return "", true
}

save_doc :: proc(doc: ^Document, path: string, overwrite := false) -> (ok: bool, message: string) {
	if doc == nil do return false, "no document to save"
	if !overwrite && os.exists(path) do return false, "that file already exists"
	if doc.width < MIN_TEXTURE_SIZE || doc.width > MAX_TEXTURE_SIZE ||
	   doc.height < MIN_TEXTURE_SIZE || doc.height > MAX_TEXTURE_SIZE {
		return false, "the texture size is out of range"
	}
	if len(doc.layers) > MAX_LAYERS do return false, "the document has too many layers"
	if len(doc.palette) > MAX_PALETTE do return false, "the palette has more than 256 colours"
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintf(&b, "texlab 1\n")
	fmt.sbprintf(&b, "width %d\n", doc.width)
	fmt.sbprintf(&b, "height %d\n", doc.height)
	fmt.sbprintf(&b, "seed %d\n", doc.seed)
	use_pal := 1 if doc.use_palette else 0
	fmt.sbprintf(&b, "use_palette %d\n", use_pal)
	if doc.see_through do strings.write_string(&b, "see_through 1\n")
	fmt.sbprintf(&b, "palette_count %d\n", len(doc.palette))
	for colour in doc.palette {
		fmt.sbprintf(&b, "palette %d %d %d\n", colour[0], colour[1], colour[2])
	}
	fmt.sbprintf(&b, "layer_count %d\n", len(doc.layers))
	for layer in doc.layers {
		strings.write_string(&b, "layer\n")
		fmt.sbprintf(&b, "kind %s\n", layer_kind_name(layer.kind))
		on_value := 1 if layer.on else 0
		fmt.sbprintf(&b, "on %d\n", on_value)
		fmt.sbprintf(&b, "strength %.9g\n", layer.strength)
		fmt.sbprintf(&b, "blend %s\n", blend_mode_name(layer.blend))
		fmt.sbprintf(&b, "color_a %.9g %.9g %.9g\n", layer.color_a[0], layer.color_a[1], layer.color_a[2])
		fmt.sbprintf(&b, "color_b %.9g %.9g %.9g\n", layer.color_b[0], layer.color_b[1], layer.color_b[2])
		fmt.sbprintf(&b, "scale %.9g\n", layer.scale)
		fmt.sbprintf(&b, "detail %.9g\n", layer.detail)
		fmt.sbprintf(&b, "cells_x %d\n", layer.cells_x)
		fmt.sbprintf(&b, "cells_y %d\n", layer.cells_y)
		fmt.sbprintf(&b, "mortar %.9g\n", layer.mortar)
		fmt.sbprintf(&b, "variation %.9g\n", layer.variation)
		fmt.sbprintf(&b, "seed_offset %d\n", layer.seed_offset)
		if layer.kind == .Corrosion {
			fmt.sbprintf(&b, "corrosion_amount %.9g\n", layer.corrosion_amount)
			fmt.sbprintf(&b, "corrosion_size %.9g\n", layer.corrosion_size)
			fmt.sbprintf(&b, "corrosion_roughness %.9g\n", layer.corrosion_roughness)
			fmt.sbprintf(&b, "corrosion_streaks %.9g\n", layer.corrosion_streaks)
		} else if layer.kind == .Details {
			fmt.sbprintf(&b, "detail_kind %s\n", detail_kind_name(layer.detail_kind))
			fmt.sbprintf(&b, "detail_size %.9g\n", layer.detail_size)
			fmt.sbprintf(&b, "detail_spacing %.9g\n", layer.detail_spacing)
			fmt.sbprintf(&b, "detail_count %d\n", layer.detail_count)
			fmt.sbprintf(&b, "detail_depth %.9g\n", layer.detail_depth)
		}
		if layer.kind == .Paint {
			need := doc.width * doc.height * 4
			if len(layer.pixels) >= need {
				encoded, _ := base64.encode(layer.pixels[:need], base64.ENC_TABLE, context.allocator)
				strings.write_string(&b, "pixels ")
				strings.write_string(&b, encoded)
				strings.write_string(&b, "\n")
				delete(encoded)
			} else {
				tmp := make([]u8, need)
				copy(tmp, layer.pixels)
				encoded, _ := base64.encode(tmp, base64.ENC_TABLE, context.allocator)
				delete(tmp)
				strings.write_string(&b, "pixels ")
				strings.write_string(&b, encoded)
				strings.write_string(&b, "\n")
				delete(encoded)
			}
		}
		strings.write_string(&b, "layer_end\n")
	}
	if savefile.write(path, transmute([]u8)strings.to_string(b)) != nil {
		return false, "could not write the document file"
	}
	return true, ""
}

load_doc :: proc(path: string) -> (doc: Document, ok: bool, message: string) {
	loaded, loaded_ok, loaded_msg := load_doc_impl(path)
	if !loaded_ok {
		doc_destroy(&loaded)
		return Document{}, false, loaded_msg
	}
	return loaded, true, loaded_msg
}

@(private = "file")
load_doc_impl :: proc(path: string) -> (doc: Document, ok: bool, message: string) {
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		message = "could not read the document file"
		return
	}
	defer delete(data)
	text := string(data)
	if len(text) >= 3 && text[0] == 0xEF && text[1] == 0xBB && text[2] == 0xBF {
		text = text[3:]
	}
	r := Doc_Reader{it = text}
	header, has_header := next_text_line(&r.it)
	if !has_header {
		message = "the document file is empty"
		return
	}
	hit := Token_Iter{text = header}
	magic, has_magic := token_next(&hit)
	if !has_magic || magic != "texlab" {
		message = "not a .texlab file"
		return
	}
	version, has_version := token_next(&hit)
	if !has_version {
		message = "the document file is incomplete"
		return
	}
	if version != "1" {
		message = "a .texlab file from a newer version"
		return
	}
	if !token_no_more(&hit) {
		message = "the document file has an unexpected line"
		return
	}
	width, height := 0, 0
	if !reader_int(&r, "width", &width) {
		message = r.message
		return
	}
	if !reader_int(&r, "height", &height) {
		message = r.message
		return
	}
	if width < MIN_TEXTURE_SIZE || width > MAX_TEXTURE_SIZE ||
	   height < MIN_TEXTURE_SIZE || height > MAX_TEXTURE_SIZE {
		message = "the texture size is out of range"
		return
	}
	seed: u64
	if !reader_u64(&r, "seed", &seed) {
		message = r.message
		return
	}
	use_pal := 0
	if !reader_int(&r, "use_palette", &use_pal) {
		message = r.message
		return
	}
	if use_pal != 0 && use_pal != 1 {
		message = "the document file has a bad flag"
		return
	}
	see_through := 0   // only written when it is on: older files do not have it
	if key, _ := peek_next_key(&r); key == "see_through" {
		if !reader_int(&r, "see_through", &see_through) {
			message = r.message
			return
		}
		if see_through != 0 && see_through != 1 {
			message = "the document file has a bad flag"
			return
		}
	}
	palette_count := 0
	if !reader_int(&r, "palette_count", &palette_count) {
		message = r.message
		return
	}
	if palette_count < 0 {
		message = "the document file has a bad palette count"
		return
	}
	if palette_count > MAX_PALETTE {
		message = "the palette has more than 256 colours"
		return
	}
	doc.width = width
	doc.height = height
	doc.seed = seed
	doc.use_palette = use_pal == 1
	doc.see_through = see_through == 1
	if palette_count > 0 {
		doc.palette = make([dynamic][3]u8, 0, palette_count)
	}
	for _ in 0 ..< palette_count {
		tokens, has_key := reader_expect(&r, "palette")
		if !has_key {
			message = r.message
			return
		}
		cr, cr_ok := parse_next_int(&tokens)
		cg, cg_ok := parse_next_int(&tokens)
		cb, cb_ok := parse_next_int(&tokens)
		if !cr_ok || !cg_ok || !cb_ok || !token_no_more(&tokens) ||
		   cr < 0 || cr > 255 || cg < 0 || cg > 255 || cb < 0 || cb > 255 {
			message = "the document file has a bad palette colour"
			return
		}
		append(&doc.palette, [3]u8{u8(cr), u8(cg), u8(cb)})
	}
	layer_count := 0
	if !reader_int(&r, "layer_count", &layer_count) {
		message = r.message
		return
	}
	if layer_count < 0 {
		message = "the document file has a bad layer count"
		return
	}
	if layer_count > MAX_LAYERS {
		message = "the document has too many layers"
		return
	}
	if layer_count > 0 {
		doc.layers = make([dynamic]Layer, 0, layer_count)
	}
	for _ in 0 ..< layer_count {
		if !reader_exact(&r, "layer") {
			message = r.message
			return
		}
		layer: Layer
		kind_name, kind_has := reader_single_token(&r, "kind")
		if !kind_has {
			message = r.message
			return
		}
		kind, kind_ok := layer_kind_from_name(kind_name)
		if !kind_ok {
			message = "the document file has an unknown layer kind"
			return
		}
		if kind == .Corrosion || kind == .Details {
			layer = layer_default(kind)
		}
		layer.kind = kind
		on_value := 0
		if !reader_int(&r, "on", &on_value) {
			message = r.message
			return
		}
		if on_value != 0 && on_value != 1 {
			message = "the document file has a bad flag"
			return
		}
		layer.on = on_value == 1
		if !reader_f32(&r, "strength", &layer.strength) {
			message = r.message
			return
		}
		blend_name, blend_has := reader_single_token(&r, "blend")
		if !blend_has {
			message = r.message
			return
		}
		blend, blend_ok := blend_mode_from_name(blend_name)
		if !blend_ok {
			message = "the document file has an unknown blend mode"
			return
		}
		layer.blend = blend
		if !reader_colour3(&r, "color_a", &layer.color_a) {
			message = r.message
			return
		}
		if !reader_colour3(&r, "color_b", &layer.color_b) {
			message = r.message
			return
		}
		if !reader_f32(&r, "scale", &layer.scale) {
			message = r.message
			return
		}
		if !reader_f32(&r, "detail", &layer.detail) {
			message = r.message
			return
		}
		if !reader_int(&r, "cells_x", &layer.cells_x) {
			message = r.message
			return
		}
		if !reader_int(&r, "cells_y", &layer.cells_y) {
			message = r.message
			return
		}
		if !reader_f32(&r, "mortar", &layer.mortar) {
			message = r.message
			return
		}
		if !reader_f32(&r, "variation", &layer.variation) {
			message = r.message
			return
		}
		offset_value: u64
		if !reader_u64(&r, "seed_offset", &offset_value) {
			message = r.message
			return
		}
		if offset_value > u64(max(u32)) {
			message = "the document file has a bad seed offset"
			return
		}
		layer.seed_offset = u32(offset_value)
		extras: []Extra_Setting
		#partial switch layer.kind {
		case .Corrosion:
			extras = []Extra_Setting{
				Extra_Setting{"corrosion_amount", .F32, rawptr(&layer.corrosion_amount)},
				Extra_Setting{"corrosion_size", .F32, rawptr(&layer.corrosion_size)},
				Extra_Setting{"corrosion_roughness", .F32, rawptr(&layer.corrosion_roughness)},
				Extra_Setting{"corrosion_streaks", .F32, rawptr(&layer.corrosion_streaks)},
			}
		case .Details:
			extras = []Extra_Setting{
				Extra_Setting{"detail_kind", .Detail_Kind, rawptr(&layer.detail_kind)},
				Extra_Setting{"detail_size", .F32, rawptr(&layer.detail_size)},
				Extra_Setting{"detail_spacing", .F32, rawptr(&layer.detail_spacing)},
				Extra_Setting{"detail_count", .Int, rawptr(&layer.detail_count)},
				Extra_Setting{"detail_depth", .F32, rawptr(&layer.detail_depth)},
			}
		case:
			extras = nil
		}
		if len(extras) > 0 {
			for {
				next_key, has_next := peek_next_key(&r)
				if !has_next do break
				entry: Extra_Setting
				found := false
				for candidate in extras {
					if candidate.key == next_key {
						entry = candidate
						found = true
						break
					}
				}
				if !found do break
				extra_message, extra_ok := read_extra_setting(&r, entry)
				if !extra_ok {
					message = extra_message
					return
				}
			}
		}
		if layer.kind == .Paint {
			b64, b64_has := reader_single_token(&r, "pixels")
			if !b64_has {
				message = r.message
				return
			}
			decoded, decode_err := base64.decode(b64, base64.DEC_TABLE, context.allocator)
			if decode_err != nil {
				if decoded != nil do delete(decoded)
				message = "the document file has bad paint pixels"
				return
			}
			need := width * height * 4
			if len(decoded) != need {
				delete(decoded)
				message = "the document file has the wrong number of paint pixels"
				return
			}
			layer.pixels = decoded
			if !reader_exact(&r, "layer_end") {
				delete(layer.pixels)
				message = r.message
				return
			}
			append(&doc.layers, layer)
		} else {
			if !reader_exact(&r, "layer_end") {
				message = r.message
				return
			}
			append(&doc.layers, layer)
		}
	}
	if _, has_extra := next_text_line(&r.it); has_extra {
		message = "the document file has extra data"
		return
	}
	ok = true
	message = ""
	return
}
