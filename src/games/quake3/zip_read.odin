// SPDX-License-Identifier: GPL-2.0-or-later
// Minimal read-only ZIP/PK3 lookup supporting stored and raw-deflate entries.
package quake3

import "core:compress/deflate"
import "core:os"
import "core:slice"
import "core:strings"

// One image path to look for inside a PK3, with the MIME type to use for its data URI.
@(private="package")
Zip_Name :: struct {
	path: string,
	mime: string,
}

@(private)
ZIP_MAX_ENTRY_BYTES :: 256 * 1024 * 1024

@(private)
zip_u16 :: proc(b: []u8, at: int) -> u16 {
	if at < 0 || at + 2 > len(b) do return 0
	return u16(b[at]) | u16(b[at + 1]) << 8
}

@(private)
zip_u32 :: proc(b: []u8, at: int) -> u32 {
	if at < 0 || at + 4 > len(b) do return 0
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

@(private)
Zip_Entry_Ref :: struct {
	name:        string,
	method:      u16,
	comp_size:   u32,
	uncomp_size: u32,
	local_off:   u32,
}

@(private)
zip_decompress :: proc(method: u16, comp: []u8, uncomp_size: u32) -> (data: []u8, ok: bool) {
	if uncomp_size == 0 || uncomp_size > u32(ZIP_MAX_ENTRY_BYTES) do return nil, false
	expected := int(uncomp_size)
	switch method {
	case 0:
		if len(comp) != expected do return nil, false
		data = make([]u8, expected, context.allocator)
		copy(data, comp)
		return data, true
	case 8:
		out: [dynamic]u8
		err := deflate.decompress_raw(&out, comp, expected_output_size = expected, allocator = context.allocator)
		if err != nil {
			delete(out)
			return nil, false
		}
		if len(out) != expected {
			delete(out)
			return nil, false
		}
		data = slice.clone(out[:], context.allocator)
		delete(out)
		return data, true
	case:
		return nil, false
	}
}

@(private)
zip_read_at_exact :: proc(f: ^os.File, buf: []u8, offset: i64) -> bool {
	if len(buf) == 0 do return true
	n, err := os.read_at(f, buf, offset)
	return err == nil && n == len(buf)
}

@(private)
zip_read_central_entry :: proc(f: ^os.File, size: i64, e: Zip_Entry_Ref) -> (data: []u8, ok: bool) {
	hdr: [30]u8
	if !zip_read_at_exact(f, hdr[:], i64(e.local_off)) do return nil, false
	if zip_u32(hdr[:], 0) != zip_local_sig do return nil, false
	name_len := int(zip_u16(hdr[:], 26))
	extra_len := int(zip_u16(hdr[:], 28))
	data_off := i64(e.local_off) + 30 + i64(name_len) + i64(extra_len)
	if data_off < 0 || data_off > size do return nil, false
	if e.comp_size > u32(ZIP_MAX_ENTRY_BYTES) do return nil, false
	if i64(e.comp_size) > size - data_off do return nil, false
	comp := make([]u8, int(e.comp_size), context.allocator)
	defer delete(comp)
	if !zip_read_at_exact(f, comp, data_off) do return nil, false
	return zip_decompress(e.method, comp, e.uncomp_size)
}

// Look for the first wanted name (in priority order) in a ZIP central directory. Returns
// central_ok = false when the file has no usable central directory so the caller may try
// scanning local headers instead. Data is owned by the caller.
@(private)
zip_find_central :: proc(f: ^os.File, size: i64, wanted: []Zip_Name) -> (data: []u8, mime: string, found: bool, central_ok: bool) {
	if size < 22 do return nil, "", false, false
	tail_len := int(min(size, i64(22 + 65535)))
	tail := make([]u8, tail_len, context.allocator)
	defer delete(tail)
	if !zip_read_at_exact(f, tail, size - i64(tail_len)) do return nil, "", false, false

	eocd := -1
	cd_size := 0
	cd_off := 0
	entries_total := 0
	for i := len(tail) - 22; i >= 0; i -= 1 {
		if zip_u32(tail, i) != zip_eocd_sig do continue
		comment_len := int(zip_u16(tail, i + 20))
		if i + 22 + comment_len > len(tail) do continue
		size_u := zip_u32(tail, i + 12)
		off_u := zip_u32(tail, i + 16)
		if i64(off_u) + i64(size_u) > size do continue
		eocd = i
		entries_total = int(zip_u16(tail, i + 10))
		cd_size = int(size_u)
		cd_off = int(off_u)
		break
	}
	if eocd < 0 do return nil, "", false, false
	if cd_size == 0 {
		return nil, "", false, true
	}
	if cd_off < 0 || cd_size < 0 || i64(cd_off) + i64(cd_size) > size do return nil, "", false, false
	cd := make([]u8, cd_size, context.allocator)
	defer delete(cd)
	if !zip_read_at_exact(f, cd, i64(cd_off)) do return nil, "", false, false

	entries: [dynamic]Zip_Entry_Ref
	entries.allocator = context.allocator
	defer delete(entries)
	parsed := 0
	at := 0
	for at + 46 <= cd_size {
		if zip_u32(cd, at) != zip_central_sig do break
		flags := zip_u16(cd, at + 8)
		method := zip_u16(cd, at + 10)
		comp_size := zip_u32(cd, at + 20)
		uncomp_size := zip_u32(cd, at + 24)
		name_len := int(zip_u16(cd, at + 28))
		extra_len := int(zip_u16(cd, at + 30))
		comment_len := int(zip_u16(cd, at + 32))
		local_off := zip_u32(cd, at + 42)
		name_start := at + 46
		name_end := name_start + name_len
		next := name_end + extra_len + comment_len
		if name_end > cd_size || next > cd_size do break
		parsed += 1
		if (flags & 1) == 0 && (method == 0 || method == 8) && name_len > 0 && comp_size > 0 && uncomp_size > 0 {
			append(&entries, Zip_Entry_Ref{
				name = string(cd[name_start:name_end]),
				method = method,
				comp_size = comp_size,
				uncomp_size = uncomp_size,
				local_off = local_off,
			})
		}
		at = next
	}
	if entries_total > 0 && parsed == 0 do return nil, "", false, false

	for w in wanted {
		for e in entries {
			if len(e.name) != len(w.path) || !strings.equal_fold(e.name, w.path) do continue
			if d, dok := zip_read_central_entry(f, size, e); dok {
				return d, w.mime, true, true
			}
		}
	}
	return nil, "", false, true
}

@(private)
Zip_Local_Ref :: struct {
	name:        string,
	method:      u16,
	comp_off:    int,
	comp_size:   u32,
	uncomp_size: u32,
}

@(private)
zip_find_local :: proc(path: string, wanted: []Zip_Name) -> (data: []u8, mime: string, found: bool) {
	all, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil || len(all) < 30 do return nil, "", false
	refs: [dynamic]Zip_Local_Ref
	refs.allocator = context.temp_allocator
	at := 0
	for at + 30 <= len(all) {
		if zip_u32(all, at) != zip_local_sig {
			at += 1
			continue
		}
		flags := zip_u16(all, at + 6)
		method := zip_u16(all, at + 8)
		comp_size := zip_u32(all, at + 18)
		uncomp_size := zip_u32(all, at + 22)
		name_len := int(zip_u16(all, at + 26))
		extra_len := int(zip_u16(all, at + 28))
		name_start := at + 30
		name_end := name_start + name_len
		data_start := name_end + extra_len
		if name_end > len(all) || data_start > len(all) do break
		name := string(all[name_start:name_end])
		next := data_start
		if (flags & 8) == 0 && comp_size > 0 {
			if i64(data_start) + i64(comp_size) > i64(len(all)) do break
			if (flags & 1) == 0 && (method == 0 || method == 8) && uncomp_size > 0 {
				append(&refs, Zip_Local_Ref{
					name = name,
					method = method,
					comp_off = data_start,
					comp_size = comp_size,
					uncomp_size = uncomp_size,
				})
			}
			next = data_start + int(comp_size)
		}
		if next <= at do next = at + 4
		at = next
	}
	for w in wanted {
		for ref in refs {
			if len(ref.name) != len(w.path) || !strings.equal_fold(ref.name, w.path) do continue
			comp := all[ref.comp_off:ref.comp_off + int(ref.comp_size)]
			if d, dok := zip_decompress(ref.method, comp, ref.uncomp_size); dok {
				return d, w.mime, true
			}
		}
	}
	return nil, "", false
}

// Read one entry from a PK3/ZIP archive by internal path. Returned bytes are owned by the caller.
read_pk3_entry :: proc(archive_path, entry: string) -> ([]u8, bool) {
	wanted := [1]Zip_Name{{path = entry, mime = "application/octet-stream"}}
	_, data, ok := find_zip_entry(archive_path, wanted[:])
	if !ok {
		if data != nil do delete(data)
		return nil, false
	}
	return data, true
}

// Find one archive entry matching any wanted name (case-insensitive, in wanted order).
// Returned data is owned by the caller; mime is a slice of the matched wanted entry.
@(private="package")
find_zip_entry :: proc(path: string, wanted: []Zip_Name) -> (mime: string, data: []u8, ok: bool) {
	if len(wanted) == 0 do return "", nil, false
	f, oerr := os.open(path)
	if oerr != nil do return "", nil, false
	defer os.close(f)
	size, serr := os.file_size(f)
	if serr != nil || size <= 0 do return "", nil, false
	d, m, fnd, central_ok := zip_find_central(f, size, wanted)
	if central_ok {
		if !fnd do return "", nil, false
		return m, d, true
	}
	d2, m2, fnd2 := zip_find_local(path, wanted)
	if !fnd2 do return "", nil, false
	return m2, d2, true
}
