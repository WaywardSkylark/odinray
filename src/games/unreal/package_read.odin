// SPDX-License-Identifier: GPL-2.0-or-later
// Reader for Unreal packages, the one binary file format behind Unreal Tournament's maps (.unr),
// textures (.utx) and UT2004's maps (.ut2) and static meshes (.usx): a header, a name table, an
// import table (things from other packages), an export table (things in this one) and each
// export's own bytes.
package unreal

import "core:fmt"
import "core:strings"

PACKAGE_TAG :: u32(0x9E2A83C1)
RF_HAS_STACK :: u32(0x02000000)
// Sanity limits: a table larger than this is a broken or hostile file, not a real package.
MAX_TABLE :: 1 << 20

// A cursor over bytes. Reading past the end sets bad and returns zeroes, so a parser checks
// bad once at the end of a record instead of after every field.
Reader :: struct {
	data: []u8,
	at:   int,
	bad:  bool,
}

r_take :: proc(r: ^Reader, n: int) -> []u8 {
	if n < 0 || r.at < 0 || n > len(r.data) - r.at {
		r.bad = true
		return nil
	}
	out := r.data[r.at:][:n]
	r.at += n
	return out
}

r_u8 :: proc(r: ^Reader) -> u8 {
	b := r_take(r, 1)
	return b[0] if b != nil else 0
}

r_u16 :: proc(r: ^Reader) -> u16 {
	b := r_take(r, 2)
	return u16(b[0]) | u16(b[1]) << 8 if b != nil else 0
}

r_u32 :: proc(r: ^Reader) -> u32 {
	b := r_take(r, 4)
	return u32(b[0]) | u32(b[1]) << 8 | u32(b[2]) << 16 | u32(b[3]) << 24 if b != nil else 0
}

r_i32 :: proc(r: ^Reader) -> int {
	return int(i32(r_u32(r)))
}

r_f32 :: proc(r: ^Reader) -> f32 {
	return transmute(f32)r_u32(r)
}

r_vec :: proc(r: ^Reader) -> [3]f32 {
	x := r_f32(r)
	y := r_f32(r)
	z := r_f32(r)
	return {x, y, z}
}

// Unreal's "compact index": a signed number in one to five bytes. The first byte holds the sign
// (0x80), a more-bytes flag (0x40) and six bits; each later byte holds a more-bytes flag (0x80)
// and seven bits, the fifth byte the last bits.
r_index :: proc(r: ^Reader) -> int {
	b0 := r_u8(r)
	v := int(b0 & 0x3f)
	if b0 & 0x40 != 0 {
		shift := uint(6)
		for i in 0 ..< 4 {
			b := r_u8(r)
			if i == 3 {
				v |= int(b & 0x1f) << shift
				break
			}
			v |= int(b & 0x7f) << shift
			shift += 7
			if b & 0x80 == 0 do break
		}
	}
	return -v if b0 & 0x80 != 0 else v
}

// A length-prefixed string: the length (a compact index) counts the closing zero; a negative
// length means two-byte characters, of which only the low bytes are kept.
r_string :: proc(r: ^Reader, allocator := context.temp_allocator) -> string {
	n := r_index(r)
	if n == 0 do return ""
	if n < 0 {
		raw := r_take(r, -n * 2)
		if raw == nil do return ""
		out := make([]u8, -n, allocator)
		used := 0
		for i in 0 ..< -n {
			c := raw[i * 2]
			if c == 0 && raw[i * 2 + 1] == 0 do break
			out[used] = c if raw[i * 2 + 1] == 0 else '?'
			used += 1
		}
		return string(out[:used])
	}
	raw := r_take(r, n)
	if raw == nil do return ""
	used := 0
	for used < n && raw[used] != 0 do used += 1
	return strings.clone(string(raw[:used]), allocator)
}

Import :: struct {
	class_package: string,
	class_name:    string,
	outer:         int,      // object reference of the package or group it lives in
	name:          string,
}

Export :: struct {
	class:  int,      // object reference; 0 means the export is itself a class
	super:  int,
	outer:  int,      // object reference of its group, 0 at the top
	name:   string,
	flags:  u32,
	size:   int,
	offset: int,
}

// An opened package. It keeps slices of the file's bytes: data must outlive it.
Package :: struct {
	data:     []u8,
	version:  int,
	licensee: int,
	names:    []string,
	imports:  []Import,
	exports:  []Export,
}

destroy_package :: proc(p: ^Package) {
	for n in p.names do delete(n)
	delete(p.names)
	delete(p.imports)
	delete(p.exports)
	p^ = {}
}

// True for the newer engine (UT2003/UT2004); false for Unreal and UT99.
is_ue2 :: proc(p: ^Package) -> bool {
	return p.version >= 100
}

pkg_name :: proc(p: ^Package, index: int) -> string {
	if index < 0 || index >= len(p.names) do return ""
	return p.names[index]
}

// Object references: 0 is nothing, n > 0 is export n-1, n < 0 is import -n-1.
export_of :: proc(p: ^Package, ref: int) -> ^Export {
	if ref <= 0 || ref > len(p.exports) do return nil
	return &p.exports[ref - 1]
}

import_of :: proc(p: ^Package, ref: int) -> ^Import {
	if ref >= 0 || -ref > len(p.imports) do return nil
	return &p.imports[-ref - 1]
}

ref_name :: proc(p: ^Package, ref: int) -> string {
	if e := export_of(p, ref); e != nil do return e.name
	if i := import_of(p, ref); i != nil do return i.name
	return ""
}

@(private)
ref_outer :: proc(p: ^Package, ref: int) -> int {
	if e := export_of(p, ref); e != nil do return e.outer
	if i := import_of(p, ref); i != nil do return i.outer
	return 0
}

// The top package an object comes from: for an import its outermost name (the other package's
// file name without ending), for an export "" (this package).
ref_package :: proc(p: ^Package, ref: int) -> string {
	if ref >= 0 do return ""
	cur := ref
	for _ in 0 ..< 16 {
		up := ref_outer(p, cur)
		if up == 0 do return ref_name(p, cur)
		cur = up
	}
	return ""
}

// The class name of an export ("Brush", "Light", "Texture"...); "Class" for a class itself.
export_class :: proc(p: ^Package, e: ^Export) -> string {
	if e.class == 0 do return "Class"
	return ref_name(p, e.class)
}

// The export's own bytes, or nil when they lie outside the file.
export_data :: proc(p: ^Package, e: ^Export) -> []u8 {
	if e.size <= 0 || e.offset < 0 || e.offset > len(p.data) || e.size > len(p.data) - e.offset do return nil
	return p.data[e.offset:][:e.size]
}

// Read the header and the three tables. On failure message is a plain error owned by the caller.
read_package :: proc(data: []u8) -> (p: Package, ok: bool, message: string) {
	r := Reader{data = data}
	if r_u32(&r) != PACKAGE_TAG do return {}, false, fmt.aprintf("not an Unreal package")
	p.data = data
	p.version = int(r_u16(&r))
	p.licensee = int(r_u16(&r))
	r_u32(&r)   // package flags
	name_count, name_offset := r_i32(&r), r_i32(&r)
	export_count, export_offset := r_i32(&r), r_i32(&r)
	import_count, import_offset := r_i32(&r), r_i32(&r)
	if r.bad do return {}, false, fmt.aprintf("Unreal package header is cut short")
	if p.version < 60 || p.version > 129 {
		return {}, false, fmt.aprintf("Unreal package version %d is not supported (Unreal Tournament and UT2004 are)", p.version)
	}
	for c in ([3]int{name_count, export_count, import_count}) {
		if c < 0 || c > MAX_TABLE do return {}, false, fmt.aprintf("Unreal package tables are damaged")
	}

	p.names = make([]string, name_count)
	p.imports = make([]Import, import_count)
	p.exports = make([]Export, export_count)
	r.at = name_offset
	for &n in p.names {
		if p.version < 64 {
			start := r.at
			for !r.bad && r_u8(&r) != 0 {}
			if !r.bad do n = strings.clone(string(data[start:r.at - 1]))
		} else {
			n = r_string(&r, context.allocator)
		}
		r_u32(&r)   // name flags
		if r.bad do break
	}
	r.at = import_offset
	for &im in p.imports {
		im.class_package = pkg_name(&p, r_index(&r))
		im.class_name = pkg_name(&p, r_index(&r))
		im.outer = r_i32(&r)
		im.name = pkg_name(&p, r_index(&r))
		if r.bad do break
	}
	r.at = export_offset
	for &e in p.exports {
		e.class = r_index(&r)
		e.super = r_index(&r)
		e.outer = r_i32(&r)
		e.name = pkg_name(&p, r_index(&r))
		e.flags = r_u32(&r)
		e.size = r_index(&r)
		if e.size > 0 do e.offset = r_index(&r)
		if r.bad do break
	}
	if r.bad {
		destroy_package(&p)
		return {}, false, fmt.aprintf("Unreal package tables run past the end of the file")
	}
	return p, true, ""
}

// The first export of a class, by name without regard to case ("" for any name), or nil.
find_export :: proc(p: ^Package, class, name: string) -> ^Export {
	if p == nil do return nil
	for &e in p.exports {
		if name != "" && !strings.equal_fold(e.name, name) do continue
		if strings.equal_fold(export_class(p, &e), class) do return &e
	}
	return nil
}
