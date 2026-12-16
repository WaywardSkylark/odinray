// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II palette loading from baseq2/pak0.pak (pics/colormap.pcx) or a loose colormap.pcx.
package quake2

import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:maths"
import "src:scene"

Palette :: [256][3]u8

// Fallback when no Quake II installation is known: a 256-step greyscale ramp.  The Quake II
// palette itself is game data and is never stored in odinray.
fallback_palette :: proc() -> Palette {
	p: Palette
	for i in 0 ..< 256 do p[i] = {u8(i), u8(i), u8(i)}
	return p
}

@(private)
palette_le32 :: proc(b: []u8, at: int) -> u32 {
	if at < 0 || at + 4 > len(b) do return 0
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

// Read the 768-byte VGA palette at the end of an 8bpp PCX v5 (Quake II pics/colormap.pcx is 256x320).
palette_from_pcx :: proc(data: []u8) -> (pal: Palette, ok: bool) {
	if len(data) < 128 + 768 do return
	if data[0] != 0x0A do return
	if data[2] != 1 do return
	if data[3] != 8 do return
	if data[65] != 1 do return
	start := len(data) - 768
	for i in 0 ..< 768 do pal[i / 3][i % 3] = data[start + i]
	return pal, true
}

// Find a file in a PAK archive by case-insensitive name; the returned slice aliases data.
read_pak_entry :: proc(data: []u8, want_name: string) -> ([]u8, bool) {
	if len(data) < 12 || string(data[:4]) != "PACK" do return nil, false
	dirofs := int(palette_le32(data, 4))
	dirlen := int(palette_le32(data, 8))
	if dirofs < 0 || dirlen < 0 || dirlen % 64 != 0 || dirofs > len(data) - dirlen do return nil, false
	for i in 0 ..< dirlen / 64 {
		entry := data[dirofs + i * 64 : dirofs + i * 64 + 64]
		n := 0
		for n < 56 && entry[n] != 0 do n += 1
		if n != len(want_name) do continue
		match := true
		for k in 0 ..< n {
			c := entry[k]
			if c >= 'A' && c <= 'Z' do c += 'a' - 'A'
			w := want_name[k]
			if w >= 'A' && w <= 'Z' do w += 'a' - 'A'
			if c != w {
				match = false
				break
			}
		}
		if !match do continue
		pos := int(palette_le32(entry, 56))
		length := int(palette_le32(entry, 60))
		if pos < 0 || length < 0 || length > len(data) || pos > len(data) - length do continue
		return data[pos : pos + length], true
	}
	return nil, false
}

@(private)
palette_from_pak :: proc(data: []u8) -> (Palette, bool) {
	p: Palette
	entry, ok := read_pak_entry(data, "pics/colormap.pcx")
	if !ok do return p, false
	return palette_from_pcx(entry)
}

@(private)
palette_from_file :: proc(path: string) -> (Palette, bool) {
	p: Palette
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return p, false
	if len(data) >= 12 && string(data[:4]) == "PACK" do return palette_from_pak(data)
	return palette_from_pcx(data)
}

// Read pics/colormap.pcx from a user's Quake II folder (the folder holding baseq2/pak0.pak,
// pak0.pak itself, or a loose pics/colormap.pcx).  Returns found = false when none is there.
read_quake2_palette :: proc(game_dir: string) -> (pal: Palette, found: bool) {
	if game_dir == "" do return fallback_palette(), false
	dir := strings.trim_space(game_dir)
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
	return fallback_palette(), false
}

palette_for_dir :: proc(game_dir: string) -> Palette {
	if p, ok := read_quake2_palette(game_dir); ok do return p
	return fallback_palette()
}

// Nearest Quake II palette entry to a linear odinray colour (palette bytes are sRGB).
palette_index :: proc(color: scene.Vec3, pal: Palette) -> u8 {
	r := u8(maths.to_srgb8(color.x))
	g := u8(maths.to_srgb8(color.y))
	b := u8(maths.to_srgb8(color.z))
	best := 0
	best_d := u32(max(u32))
	for i in 0 ..< 256 {
		dr := i32(int(pal[i][0]) - int(r))
		dg := i32(int(pal[i][1]) - int(g))
		db := i32(int(pal[i][2]) - int(b))
		d := u32(dr * dr + dg * dg + db * db)
		if d < best_d {
			best_d = d
			best = i
			if d == 0 do break
		}
	}
	return u8(best)
}
