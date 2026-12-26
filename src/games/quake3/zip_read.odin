// SPDX-License-Identifier: GPL-2.0-or-later
// ZIP image lookup in requested order, with local-header recovery for broken directories.
package quake3

import "core:compress/deflate"
import "core:os"
import "core:slice"
import "core:strings"
import "src:lib/archive"

// One image path to look for inside a PK3, with the MIME type to use for its data URI.
@(private="package")
Zip_Name :: struct {
	path: string,
	mime: string,
}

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
zip_decompress :: proc(method: u16, comp: []u8, uncomp_size: u32) -> (data: []u8, ok: bool) {
	if len(comp) > archive.MAX_MEMBER || uncomp_size == 0 || uncomp_size > u32(archive.MAX_MEMBER) do return nil, false
	expected := int(uncomp_size)
	switch method {
	case 0:
		if len(comp) != expected do return nil, false
		data = make([]u8, expected, context.allocator)
		copy(data, comp)
		return data, true
	case 8:
		out: [dynamic]u8
		err := deflate.decompress_raw_from_bytes(&out, comp, expected, {max_output_size = expected})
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

// Keep the file open for the lifetime of the library or import. The library
// has its own name table. Build the image table only on the first lookup.
@(private)
Zip_Index :: struct {
	source: archive.Archive,
	fallback: string,
	by_name: map[string]int,
}

@(private)
zip_index_destroy :: proc(idx: ^Zip_Index) {
	if idx == nil do return
	archive.close(&idx.source)
	for key in idx.by_name do delete(key)
	delete(idx.by_name)
	delete(idx.fallback)
	free(idx)
}

@(private)
zip_index_open :: proc(path: string) -> (^Zip_Index, bool) {
	a, err := archive.open(path, mode = .Catalog)
	if err != nil {
		if !os.exists(path) || os.is_dir(path) do return nil, false
		idx := new(Zip_Index)
		idx.fallback = strings.clone(path)
		return idx, true
	}
	if a.format != .PK3 {
		archive.close(&a)
		return nil, false
	}
	idx := new(Zip_Index)
	idx.source = a
	return idx, true
}

@(private)
zip_visible :: proc(e: archive.Entry) -> bool {
	return e.name != "" && e.flags & 1 == 0 && (e.method == 0 || e.method == 8) && e.packed > 0 && e.size > 0
}

@(private)
zip_read :: proc(idx: ^Zip_Index, i: int) -> ([]byte, bool) {
	data, err := archive.read(&idx.source, i)
	return data, err == nil
}

// The caller owns data. MIME borrows the selected element of wanted.
@(private)
zip_index_find :: proc(idx: ^Zip_Index, wanted: []Zip_Name) -> (mime: string, data: []u8, ok: bool) {
	if idx == nil || len(wanted) == 0 do return
	if idx.fallback != "" {
		data, mime, ok = zip_find_local(idx.fallback, wanted)
		return
	}
	if idx.by_name == nil {
		idx.by_name = make(map[string]int, len(idx.source.entries))
		for e, i in idx.source.entries {
			if !zip_visible(e) do continue
			key := strings.to_lower(e.name, context.allocator)
			if key in idx.by_name do delete(key)
			else do idx.by_name[key] = i
		}
	}
	for w in wanted {
		i := idx.by_name[strings.to_lower(w.path, context.temp_allocator)] or_continue
		if d, found := zip_read(idx, i); found do return w.mime, d, true
		// First readable duplicate in directory order, even when the first failed.
		for e, j in idx.source.entries {
			if j <= i || !zip_visible(e) || !strings.equal_fold(e.name, w.path) do continue
			if d, found := zip_read(idx, j); found do return w.mime, d, true
		}
	}
	return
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
	idx, iok := zip_index_open(path)
	if !iok do return "", nil, false
	defer zip_index_destroy(idx)
	return zip_index_find(idx, wanted)
}
