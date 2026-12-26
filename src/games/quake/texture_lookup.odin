// SPDX-License-Identifier: GPL-2.0-or-later
// Shared image-file and Quake II WAL lookup used by BSP readers and .map imports.
package quake

import "core:os"
import "core:path/filepath"
import "core:strings"

// Loose picture extensions in lookup order.
IMAGE_EXTS :: [4]string{".tga", ".jpg", ".jpeg", ".png"}

// Find the first existing image file below the roots, trying each name variant and extension.
// Returns an owned absolute-ish path, or "" when none exists.
find_image_file :: proc(roots, variants: []string) -> string {
	for root in roots {
		if root == "" || !os.is_dir(root) do continue
		for base in variants {
			for ext in IMAGE_EXTS {
				rel := strings.concatenate({base, ext}, context.temp_allocator)
				full, err := filepath.join({root, rel}, context.temp_allocator)
				if err != .None do continue
				if os.exists(full) && !os.is_dir(full) do return strings.clone(full)
			}
		}
	}
	return ""
}

Wal_Texture_Finder :: struct {
	dir:         string,
	palette:     Palette,
	paks:        Pak_Files,
	paks_loaded: bool,
}

wal_finder_destroy :: proc(f: ^Wal_Texture_Finder) {
	pak_files_destroy(&f.paks)
	f^ = {}
}

@(private)
wal_finder_load_paks :: proc(f: ^Wal_Texture_Finder) {
	if f.paks_loaded do return
	f.paks_loaded = true
	if f.dir == "" do return
	f.paks.files.allocator = context.allocator
	roots: [dynamic]string
	roots.allocator = context.temp_allocator
	append(&roots, f.dir)
	base2, berr := filepath.join({f.dir, "baseq2"}, context.temp_allocator)
	if berr == .None && base2 != "" do append(&roots, base2) // last, so it wins
	for root in roots do pak_files_add_dir(&f.paks, root)
}

@(private)
wal_decode :: proc(data: []u8, pal: Palette) -> (width, height: int, uri: string) {
	if len(data) < 100 do return
	w := int(read_le32(data, 32))
	h := int(read_le32(data, 36))
	if w <= 0 || h <= 0 || w > 16384 || h > 16384 || w * h > len(data) do return
	for level in 0 ..< 4 {
		off := int(read_le32(data, 40 + level * 4))
		mw := w >> uint(level)
		mh := h >> uint(level)
		if mw <= 0 || mh <= 0 || off < 100 || off > len(data) - mw * mh do return
	}
	rgba := make([]u8, w * h * 4, context.temp_allocator)
	off := int(read_le32(data, 40))
	src := data[off : off + w * h]
	for i in 0 ..< w * h {
		p := pal[src[i]]
		rgba[i * 4 + 0] = p[0]
		rgba[i * 4 + 1] = p[1]
		rgba[i * 4 + 2] = p[2]
		rgba[i * 4 + 3] = 255
	}
	return w, h, rgba_to_data_uri(w, h, rgba)
}

@(private)
wal_add_rels :: proc(rels: ^[dynamic]string, raw: string) {
	if raw == "" do return
	stem := raw
	stem_low := strings.to_lower(raw, context.temp_allocator)
	if strings.has_suffix(stem_low, ".wal") {
		cut := len(stem_low) - 4
		stem = stem[:cut]
		stem_low = stem_low[:cut]
	}
	if strings.has_prefix(stem_low, "textures/") {
		stem = stem[len("textures/"):]
	} else if strings.has_prefix(stem_low, "baseq2/textures/") {
		stem = stem[len("baseq2/textures/"):]
	}
	if stem == "" do return
	append(rels, strings.concatenate({"textures/", stem, ".wal"}, context.temp_allocator))
	append(rels, strings.concatenate({stem, ".wal"}, context.temp_allocator))
}

// Find a Quake II WAL texture in loose folders or PAK archives and decode it to a PNG data URI.
// Returned image_path is owned by the caller when non-empty.
wal_finder_find :: proc(f: ^Wal_Texture_Finder, name: string) -> (width, height: int, image_path: string) {
	if f.dir == "" do return
	clean := strings.trim_space(name)
	clean, _ = strings.replace_all(clean, "\\", "/", context.temp_allocator)
	for len(clean) > 0 && clean[0] == '/' do clean = clean[1:]
	if clean == "" do return
	rels: [dynamic]string
	rels.allocator = context.temp_allocator
	wal_add_rels(&rels, clean)
	lower_clean := strings.to_lower(clean, context.temp_allocator)
	if lower_clean != clean do wal_add_rels(&rels, lower_clean)

	roots: [2]string
	roots[0] = f.dir
	base2, berr := filepath.join({f.dir, "baseq2"}, context.temp_allocator)
	if berr == .None && base2 != "" do roots[1] = base2
	for root in roots {
		if root == "" do continue
		for rel in rels {
			path, perr := filepath.join({root, rel}, context.temp_allocator)
			if perr != .None do continue
			if !os.exists(path) || os.is_dir(path) do continue
			data, rerr := os.read_entire_file(path, context.temp_allocator)
			if rerr != nil do continue
			w, h, uri := wal_decode(data, f.palette)
			if w > 0 && h > 0 do return w, h, uri
		}
	}
	if len(rels) > 0 {
		wal_finder_load_paks(f)
		for rel in rels {
			entry, eok := pak_files_find(&f.paks, rel)
			if !eok do continue
			w, h, uri := wal_decode(entry, f.palette)
			if w > 0 && h > 0 do return w, h, uri
		}
	}
	return 0, 0, ""
}
