// SPDX-License-Identifier: GPL-2.0-or-later
// Writer for Unreal packages, the mirror of package_read.odin: names, imports and exports are
// gathered as objects are written, then laid out as the engine does (header, names, the
// objects' bytes, the import table and the export table).
package unreal

import "core:strings"

// Flags a name or an object carries in Unreal Tournament's own maps.
NAME_FLAGS       :: u32(0x00070010)
RF_TRANSACTIONAL :: u32(0x00000001)
RF_PUBLIC        :: u32(0x00000004)
RF_LOAD_ALL      :: u32(0x00070000)   // for the client, the server and the editor
RF_STANDALONE    :: u32(0x00080000)   // kept though nothing names it, as the game's own textures
RF_EDITOR_ONLY   :: u32(0x00340000)   // brushes: not for the client nor the server
PKG_ALLOW_DOWNLOAD :: u32(0x00000001)
UE2_PACKAGE_FLAGS  :: u32(0x00000021)   // UT2004's own maps, as is the licensee number
UE2_LICENSEE       :: u16(29)

@(private)
Write_Import :: struct {
	class_package, class_name, name: int,   // in the name table
	outer:                           int,   // object reference
}

@(private)
Write_Export :: struct {
	class, outer, name: int,
	flags:              u32,
	data:               [dynamic]u8,
	fixups:             [dynamic]int,   // places in data of a u32 counted from the data's start, made a file offset
}

// A package under construction; all of it uses the temp allocator.
Package_Writer :: struct {
	names:   [dynamic]string,
	name_at: map[string]int,   // by lower case: Unreal names ignore case
	imports: [dynamic]Write_Import,
	exports: [dynamic]Write_Export,
	ue2:     bool,   // UT2004's format: structs as property lists, and its own header numbers
}

package_writer :: proc(ue2 := false) -> Package_Writer {
	w := Package_Writer{
		ue2 = ue2,
		names = make([dynamic]string, 0, 256, context.temp_allocator),
		name_at = make(map[string]int, 256, context.temp_allocator),
		imports = make([dynamic]Write_Import, 0, 64, context.temp_allocator),
		exports = make([dynamic]Write_Export, 0, 256, context.temp_allocator),
	}
	pw_name(&w, "None")   // name 0, as in the game's own packages
	return w
}

w_u8 :: proc(o: ^[dynamic]u8, v: u8) { append(o, v) }
w_u16 :: proc(o: ^[dynamic]u8, v: u16) { append(o, u8(v), u8(v >> 8)) }
w_u32 :: proc(o: ^[dynamic]u8, v: u32) { append(o, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)) }
w_i32 :: proc(o: ^[dynamic]u8, v: int) { w_u32(o, u32(i32(v))) }
w_f32 :: proc(o: ^[dynamic]u8, v: f32) { w_u32(o, transmute(u32)v) }
w_vec :: proc(o: ^[dynamic]u8, v: [3]f32) { for c in v do w_f32(o, c) }

// The compact index of r_index: sign and six bits, then seven bits a byte, the fifth byte the last.
w_index :: proc(o: ^[dynamic]u8, value: int) {
	v := u32(abs(value))
	b0 := u8(v & 0x3f)
	if value < 0 do b0 |= 0x80
	v >>= 6
	if v != 0 do b0 |= 0x40
	append(o, b0)
	for i := 0; v != 0; i += 1 {
		b := u8(v & 0x7f)
		v >>= 7
		if v != 0 && i < 3 do b |= 0x80
		append(o, b)
	}
}

// A one-byte-character string with its closing zero, as r_string reads it.
w_string :: proc(o: ^[dynamic]u8, s: string) {
	w_index(o, len(s) + 1)
	append(o, ..transmute([]u8)s)
	append(o, 0)
}

pw_name :: proc(w: ^Package_Writer, s: string) -> int {
	key := strings.to_lower(s, context.temp_allocator)
	if i, ok := w.name_at[key]; ok do return i
	w.name_at[key] = len(w.names)
	append(&w.names, strings.clone(s, context.temp_allocator))
	return len(w.names) - 1
}

// An object from another package (reference -n-1), added once.
pw_import :: proc(w: ^Package_Writer, class_package, class_name, name: string, outer: int) -> int {
	im := Write_Import{pw_name(w, class_package), pw_name(w, class_name), pw_name(w, name), outer}
	for have, i in w.imports do if have == im do return -i - 1
	append(&w.imports, im)
	return -len(w.imports)
}

// A whole package, as the outer of the things imported from it.
pw_package :: proc(w: ^Package_Writer, name: string) -> int {
	return pw_import(w, "Core", "Package", name, 0)
}

// A class of another package ("Engine", "LevelInfo").
pw_class :: proc(w: ^Package_Writer, pkg, name: string) -> int {
	return pw_import(w, "Core", "Class", name, pw_package(w, pkg))
}

// A new object of this package (reference n+1); its bytes go in pw_data.
pw_export :: proc(w: ^Package_Writer, class: int, name: string, flags: u32) -> int {
	append(&w.exports, Write_Export{class = class, name = pw_name(w, name), flags = flags, data = make([dynamic]u8, 0, 64, context.temp_allocator), fixups = make([dynamic]int, 0, 0, context.temp_allocator)})
	return len(w.exports)
}

pw_data :: proc(w: ^Package_Writer, ref: int) -> ^[dynamic]u8 {
	return &w.exports[ref - 1].data
}

// An object ended with put_end, open again for more properties and another put_end.
actor_reopen :: proc(w: ^Package_Writer, ref: int) -> ^[dynamic]u8 {
	o := pw_data(w, ref)
	pop(o)   // "None", name 0
	return o
}

// FNV-1a over the bytes, from a given start: the package's GUID must differ between maps, as
// the game caches downloaded packages by it.
@(private)
fnv64 :: proc(data: []u8, seed: u64) -> u64 {
	h := seed
	for b in data {
		h ~= u64(b)
		h *= 0x100000001b3
	}
	return h
}

// The finished file (temp allocator).
pw_bytes :: proc(w: ^Package_Writer, version: int) -> []u8 {
	o := make([dynamic]u8, 0, 1 << 16, context.temp_allocator)
	HEADER :: 64
	resize(&o, HEADER)
	name_offset := len(o)
	for n in w.names {
		w_string(&o, n)
		w_u32(&o, NAME_FLAGS)
	}
	offsets := make([]int, len(w.exports), context.temp_allocator)
	for e, i in w.exports {
		offsets[i] = len(o)
		append(&o, ..e.data[:])
		for at in e.fixups {
			v := u32(e.data[at]) | u32(e.data[at + 1]) << 8 | u32(e.data[at + 2]) << 16 | u32(e.data[at + 3]) << 24
			v += u32(offsets[i])
			for k in 0 ..< 4 do o[offsets[i] + at + k] = u8(v >> uint(8 * k))
		}
	}
	import_offset := len(o)
	for im in w.imports {
		w_index(&o, im.class_package)
		w_index(&o, im.class_name)
		w_i32(&o, im.outer)
		w_index(&o, im.name)
	}
	export_offset := len(o)
	for e, i in w.exports {
		w_index(&o, e.class)
		w_index(&o, 0)   // super
		w_i32(&o, e.outer)
		w_index(&o, e.name)
		w_u32(&o, e.flags)
		w_index(&o, len(e.data))
		if len(e.data) > 0 do w_index(&o, offsets[i])
	}
	h := make([dynamic]u8, 0, HEADER, context.temp_allocator)
	w_u32(&h, PACKAGE_TAG)
	w_u16(&h, u16(version))
	w_u16(&h, UE2_LICENSEE if w.ue2 else 0)
	w_u32(&h, UE2_PACKAGE_FLAGS if w.ue2 else PKG_ALLOW_DOWNLOAD)
	w_i32(&h, len(w.names))
	w_i32(&h, name_offset)
	w_i32(&h, len(w.exports))
	w_i32(&h, export_offset)
	w_i32(&h, len(w.imports))
	w_i32(&h, import_offset)
	body := o[HEADER:]
	w_u32(&h, u32(fnv64(body, 0xcbf29ce484222325)))
	w_u32(&h, u32(fnv64(body, 0xcbf29ce484222325) >> 32))
	w_u32(&h, u32(fnv64(body, 0x84222325cbf29ce4)))
	w_u32(&h, u32(fnv64(body, 0x84222325cbf29ce4) >> 32))
	w_i32(&h, 1)   // one generation: this one
	w_i32(&h, len(w.exports))
	w_i32(&h, len(w.names))
	assert(len(h) == HEADER)
	copy(o[:HEADER], h[:])
	return o[:]
}

// Tagged properties -----------------------------------------------------------------------

// A property's header: name, info byte (type, size code, array or bool bit), struct name, size
// and array place, in the order read_props reads them.
@(private)
prop_head :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, type: Prop_Type, size: int, struct_name := "", index := 0, flag := false) {
	w_index(o, pw_name(w, name))
	code: u8
	switch size {
	case 1:  code = 0
	case 2:  code = 1
	case 4:  code = 2
	case 12: code = 3
	case 16: code = 4
	case:    code = 5 if size < 0x100 else 6 if size < 0x10000 else 7
	}
	info := u8(type) | code << 4
	if (type == .Bool && flag) || (type != .Bool && index > 0) do info |= 0x80
	w_u8(o, info)
	if type == .Struct do w_index(o, pw_name(w, struct_name))
	switch code {
	case 5: w_u8(o, u8(size))
	case 6: w_u16(o, u16(size))
	case 7: w_i32(o, size)
	}
	if type != .Bool && index > 0 {
		assert(index < 0x80)
		w_u8(o, u8(index))
	}
}

@(private)
index_size :: proc(v: int) -> int {
	b := make([dynamic]u8, 0, 5, context.temp_allocator)
	w_index(&b, v)
	return len(b)
}

put_byte :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, v: int) {
	prop_head(w, o, name, .Byte, 1)
	w_u8(o, u8(v))
}

put_int :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, v: int) {
	prop_head(w, o, name, .Int, 4)
	w_i32(o, v)
}

put_float :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, v: f32) {
	prop_head(w, o, name, .Float, 4)
	w_f32(o, v)
}

put_bool :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, v: bool) {
	prop_head(w, o, name, .Bool, 0, flag = v)
}

put_object :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, ref: int) {
	prop_head(w, o, name, .Object, index_size(ref))
	w_index(o, ref)
}

put_name :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name, value: string) {
	n := pw_name(w, value)
	prop_head(w, o, name, .Name, index_size(n))
	w_index(o, n)
}

put_str :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name, value: string) {
	prop_head(w, o, name, .Str, index_size(len(value) + 1) + len(value) + 1)
	w_string(o, value)
}

put_vector :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, v: [3]f32) {
	prop_head(w, o, name, .Struct, 12, "Vector")
	w_vec(o, v)
}

put_rotator :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, pitch, yaw, roll: int) {
	prop_head(w, o, name, .Struct, 12, "Rotator")
	w_i32(o, pitch)
	w_i32(o, yaw)
	w_i32(o, roll)
}

// An actor's PointRegion: its zone's actor, BSP leaf and zone number.
put_region :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string, zone_actor, leaf, zone: int) {
	if w.ue2 {
		in_struct := make([dynamic]u8, 0, 24, context.temp_allocator)
		put_object(w, &in_struct, "Zone", zone_actor)
		put_int(w, &in_struct, "iLeaf", leaf)
		put_byte(w, &in_struct, "ZoneNumber", zone)
		put_struct(w, o, name, "PointRegion", &in_struct)
		return
	}
	prop_head(w, o, name, .Struct, index_size(zone_actor) + 5, "PointRegion")
	w_index(o, zone_actor)
	w_i32(o, leaf)
	w_u8(o, u8(zone))
}

// UT2004's way with structs other than vectors, rotators and colours: a property list of its
// own. in_struct holds the properties, not yet ended.
put_struct :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name, struct_name: string, in_struct: ^[dynamic]u8) {
	put_end(w, in_struct)
	prop_head(w, o, name, .Struct, len(in_struct), struct_name)
	append(o, ..in_struct[:])
}

put_end :: proc(w: ^Package_Writer, o: ^[dynamic]u8) {
	w_index(o, pw_name(w, "None"))
}

// The state frame an actor of the game's own maps starts with: at its class's start, every
// probe on, nothing latent.
put_state_frame :: proc(o: ^[dynamic]u8, class: int) {
	w_index(o, class)
	w_index(o, class)
	for _ in 0 ..< 8 do w_u8(o, 0xff)
	w_u32(o, 0)
	w_index(o, -1)
}
