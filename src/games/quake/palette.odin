// SPDX-License-Identifier: GPL-2.0-or-later
// Shared palette type, PAK lookup and nearest-colour matching for id Tech games.
package quake

import "src:maths"
import "src:scene"

Palette :: [256][3]u8

// Fallback when no game installation is known: a 256-step greyscale ramp.  Game palettes
// themselves are game data and are never stored in odinray.
fallback_palette :: proc() -> Palette {
	p: Palette
	for i in 0 ..< 256 do p[i] = {u8(i), u8(i), u8(i)}
	return p
}

// Find a file in a PAK archive by case-insensitive name; the returned slice aliases data.
read_pak_entry :: proc(data: []u8, want_name: string) -> ([]u8, bool) {
	if len(data) < 12 || string(data[:4]) != "PACK" do return nil, false
	dirofs := int(read_le32(data, 4))
	dirlen := int(read_le32(data, 8))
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
		pos := int(read_le32(entry, 56))
		length := int(read_le32(entry, 60))
		if pos < 0 || length < 0 || length > len(data) || pos > len(data) - length do continue
		return data[pos : pos + length], true
	}
	return nil, false
}

// Read a palette entry from a full PAK file and decode its bytes with the game's decoder.
palette_from_pak :: proc(data: []u8, entry_name: string, decode: proc(data: []u8) -> (Palette, bool)) -> (Palette, bool) {
	p: Palette
	entry, ok := read_pak_entry(data, entry_name)
	if !ok do return p, false
	return decode(entry)
}

// Quake draws the palette's entries from here on at full brightness, whatever the light.
Q1_FULLBRIGHT :: 224

// Nearest palette entry to an sRGB byte triplet, among the first `count`.
palette_index_rgb :: proc(r, g, b: u8, pal: Palette, count := 256) -> u8 {
	best := 0
	best_d := u32(max(u32))
	for i in 0 ..< count {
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

// Nearest palette entry to a linear odinray colour (palette bytes are sRGB).
palette_index :: proc(color: scene.Vec3, pal: Palette, count := 256) -> u8 {
	return palette_index_rgb(u8(maths.to_srgb8(color.x)), u8(maths.to_srgb8(color.y)), u8(maths.to_srgb8(color.z)), pal, count)
}
