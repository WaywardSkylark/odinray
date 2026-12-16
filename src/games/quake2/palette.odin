// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II palette loading from baseq2/pak0.pak (pics/colormap.pcx) or a loose colormap.pcx.
package quake2

import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"

// Read the 768-byte VGA palette at the end of an 8bpp PCX v5 (Quake II pics/colormap.pcx is 256x320).
palette_from_pcx :: proc(data: []u8) -> (pal: quake.Palette, ok: bool) {
	if len(data) < 128 + 768 do return
	if data[0] != 0x0A do return
	if data[2] != 1 do return
	if data[3] != 8 do return
	if data[65] != 1 do return
	start := len(data) - 768
	for i in 0 ..< 768 do pal[i / 3][i % 3] = data[start + i]
	return pal, true
}

@(private)
palette_from_pak :: proc(data: []u8) -> (quake.Palette, bool) {
	return quake.palette_from_pak(data, "pics/colormap.pcx", palette_from_pcx)
}

@(private)
palette_from_file :: proc(path: string) -> (quake.Palette, bool) {
	p: quake.Palette
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return p, false
	if len(data) >= 12 && string(data[:4]) == "PACK" do return palette_from_pak(data)
	return palette_from_pcx(data)
}

// Read pics/colormap.pcx from a user's Quake II folder (the folder holding baseq2/pak0.pak,
// pak0.pak itself, or a loose pics/colormap.pcx).  Returns found = false when none is there.
read_quake2_palette :: proc(game_dir: string) -> (pal: quake.Palette, found: bool) {
	if game_dir == "" do return quake.fallback_palette(), false
	dir := strings.trim_space(game_dir)
	if dir == "" do return quake.fallback_palette(), false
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
	add3 :: proc(dst: ^[dynamic]string, a, b, c, d: string) {
		joined, err := filepath.join({a, b, c, d}, context.temp_allocator)
		if err == .None do append(dst, joined)
	}
	add2(&candidates, dir, "baseq2", "pak0.pak")
	add2(&candidates, dir, "baseq2", "PAK0.PAK")
	add1(&candidates, dir, "pak0.pak")
	add1(&candidates, dir, "PAK0.PAK")
	add3(&candidates, dir, "baseq2", "pics", "colormap.pcx")
	add2(&candidates, dir, "pics", "colormap.pcx")
	for path in candidates {
		if !os.exists(path) || os.is_dir(path) do continue
		if p, ok := palette_from_file(path); ok do return p, true
	}
	return quake.fallback_palette(), false
}

palette_for_dir :: proc(game_dir: string) -> quake.Palette {
	if p, ok := read_quake2_palette(game_dir); ok do return p
	return quake.fallback_palette()
}
