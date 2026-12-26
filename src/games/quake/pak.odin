// SPDX-License-Identifier: GPL-2.0-or-later
// Shared Quake PAK archive lookup (directory walk and cached archive bytes).
package quake

import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "src:lib/archive"

Pak_Files :: struct {
	files: [dynamic][]u8,
}

pak_files_destroy :: proc(p: ^Pak_Files) {
	for data in p.files do delete(data)
	delete(p.files)
	p^ = {}
}

pak_files_add :: proc(p: ^Pak_Files, path: string) -> bool {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		if data != nil do delete(data)
		return false
	}
	if len(data) < 12 || string(data[:4]) != "PACK" {
		delete(data)
		return false
	}
	append(&p.files, data)
	return true
}

// Add every pak*.pak in dir, sorted by file name whatever its case. Archives added later win, so
// pak1 replaces files of pak0 as in the games. If the directory cannot be listed, try the usual
// pak0 names directly.
pak_files_add_dir :: proc(p: ^Pak_Files, dir: string) -> bool {
	if dir == "" do return false
	added := false
	entries, derr := os.read_all_directory_by_path(dir, context.temp_allocator)
	if derr != nil {
		for name in ([2]string{"pak0.pak", "PAK0.PAK"}) {
			path, perr := filepath.join({dir, name}, context.temp_allocator)
			if perr == .None && os.exists(path) && !os.is_dir(path) {
				if pak_files_add(p, path) do added = true
			}
		}
		return added
	}
	paths: [dynamic]string
	paths.allocator = context.temp_allocator
	for entry in entries {
		if entry.type == .Directory do continue
		lower := strings.to_lower(entry.name, context.temp_allocator)
		if strings.has_prefix(lower, "pak") && strings.has_suffix(lower, ".pak") {
			append(&paths, entry.fullpath)
		}
	}
	slice.sort_by(paths[:], proc(a, b: string) -> bool {
		return strings.to_lower(a, context.temp_allocator) < strings.to_lower(b, context.temp_allocator)
	})
	for path in paths {
		if pak_files_add(p, path) do added = true
	}
	os.file_info_slice_delete(entries, context.temp_allocator)
	return added
}

// Find a file in a PAK archive by case-insensitive name; the returned slice aliases data.
read_pak_entry :: proc(data: []u8, want_name: string) -> ([]u8, bool) {
	entry, err := archive.find_pak(data, want_name)
	return entry, err == nil
}

// Read one file from a PAK archive by internal path. Returned bytes are owned by the caller.
pak_read_entry_file :: proc(archive_path, want: string) -> ([]u8, bool) {
	data, err := virtual.map_file(archive_path, {.Read})
	if err != nil do return nil, false
	defer virtual.unmap_file(data)
	entry, ok := read_pak_entry(data, want)
	if !ok do return nil, false
	out := make([]u8, len(entry), context.allocator)
	copy(out, entry)
	return out, true
}

// Find a file in the loaded PAK archives (case-insensitive), the last one added first; returned
// slice aliases archive memory owned by p until pak_files_destroy.
pak_files_find :: proc(p: ^Pak_Files, want: string) -> ([]u8, bool) {
	#reverse for data in p.files {
		if entry, ok := read_pak_entry(data, want); ok do return entry, true
	}
	return nil, false
}
