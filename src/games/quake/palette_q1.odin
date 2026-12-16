// SPDX-License-Identifier: GPL-2.0-or-later
// Quake 1 palette loading from id1/pak0.pak (gfx/palette.lmp) or a loose palette.lmp.
package quake

import "core:os"
import "core:path/filepath"
import "core:strings"

@(private)
palette_from_lmp :: proc(data: []u8) -> (Palette, bool) {
	p: Palette
	if len(data) < 768 do return p, false
	for i in 0 ..< 768 do p[i / 3][i % 3] = data[i]
	return p, true
}

@(private)
palette_from_file :: proc(path: string) -> (Palette, bool) {
	p: Palette
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return p, false
	if len(data) >= 12 && string(data[:4]) == "PACK" do return palette_from_pak(data, "gfx/palette.lmp", palette_from_lmp)
	return palette_from_lmp(data)
}

// Read gfx/palette.lmp from a user's Quake folder (the folder holding id1/pak0.pak, or id1
// itself, or a loose gfx/palette.lmp).  Returns found = false when none is there.
read_quake_palette :: proc(quake_dir: string) -> (pal: Palette, found: bool) {
	if quake_dir == "" do return fallback_palette(), false
	dir := strings.trim_space(quake_dir)
	if dir == "" do return fallback_palette(), false
	candidates: [dynamic]string
	candidates.allocator = context.temp_allocator
	add1 :: proc(dst: ^[dynamic]string, a, b: string) {
		joined, err := filepath.join({a, b}, context.temp_allocator)
		if err == .None do append(dst, joined)
	}
	add2 :: proc(dst: ^[dynamic]string, a, b, c: string) {
		joined, err := filepath.join({a, b, c}, context.temp_allocator)
		if err == .None do append(dst, joined)
	}
	add2(&candidates, dir, "id1", "pak0.pak")
	add2(&candidates, dir, "id1", "PAK0.PAK")
	add1(&candidates, dir, "pak0.pak")
	add1(&candidates, dir, "PAK0.PAK")
	add2(&candidates, dir, "id1", "gfx/palette.lmp")
	add1(&candidates, dir, "gfx/palette.lmp")
	for path in candidates {
		if !os.exists(path) || os.is_dir(path) do continue
		if p, ok := palette_from_file(path); ok do return p, true
	}
	return fallback_palette(), false
}

palette_for_dir :: proc(quake_dir: string) -> Palette {
	if p, ok := read_quake_palette(quake_dir); ok do return p
	return fallback_palette()
}
