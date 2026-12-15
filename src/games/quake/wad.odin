// SPDX-License-Identifier: GPL-2.0-or-later
// Quake 1 palette, PAK lookup and WAD2 writing/reading for level export.
package quake

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:maths"
import "src:scene"
import "src:levels"

Palette :: [256][3]u8

Q1_MIPTEX_SIZE :: 64
Q1_WAD_MIPTEX_NAME :: 16

// Fallback when no Quake installation is known: a 256-step greyscale ramp.  The Quake palette
// itself is game data and is never stored in odinray.
fallback_palette :: proc() -> Palette {
	p: Palette
	for i in 0 ..< 256 do p[i] = {u8(i), u8(i), u8(i)}
	return p
}

@(private)
le32 :: proc(b: []u8, at: int) -> u32 {
	if at < 0 || at + 4 > len(b) do return 0
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

@(private)
palette_from_lmp :: proc(data: []u8) -> (Palette, bool) {
	p: Palette
	if len(data) < 768 do return p, false
	for i in 0 ..< 768 do p[i / 3][i % 3] = data[i]
	return p, true
}

@(private)
palette_from_pak :: proc(data: []u8) -> (Palette, bool) {
	p: Palette
	if len(data) < 12 || string(data[:4]) != "PACK" do return p, false
	dirofs := int(le32(data, 4))
	dirlen := int(le32(data, 8))
	if dirofs < 0 || dirlen < 0 || dirlen % 64 != 0 || dirofs > len(data) - dirlen do return p, false
	want := "gfx/palette.lmp"
	for i in 0 ..< dirlen / 64 {
		entry := data[dirofs + i * 64 : dirofs + i * 64 + 64]
		n := 0
		for n < 56 && entry[n] != 0 do n += 1
		if n != len(want) do continue
		match := true
		for k in 0 ..< n {
			c := entry[k]
			if c >= 'A' && c <= 'Z' do c += 'a' - 'A'
			if c != want[k] {
				match = false
				break
			}
		}
		if !match do continue
		pos := int(le32(entry, 56))
		length := int(le32(entry, 60))
		if pos < 0 || length < 768 || pos > len(data) - 768 do continue
		return palette_from_lmp(data[pos : pos + 768])
	}
	return p, false
}

@(private)
palette_from_file :: proc(path: string) -> (Palette, bool) {
	p: Palette
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return p, false
	if len(data) >= 12 && string(data[:4]) == "PACK" do return palette_from_pak(data)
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

// Nearest Quake palette entry to a linear odinray colour (palette bytes are sRGB).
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

WAD2_Header :: struct {
	lumps:      int,
	dir_offset: int,
}

WAD2_Lump :: struct {
	name:        string,
	offset:      int,
	disksize:    int,
	size:        int,
	kind:        u8,
	compression: u8,
}

// Read a WAD2 header and directory entry from the bytes of a .wad file.
read_wad2_header :: proc(data: []u8) -> (header: WAD2_Header, ok: bool) {
	if len(data) < 12 || string(data[:4]) != "WAD2" do return
	header = WAD2_Header{lumps = int(le32(data, 4)), dir_offset = int(le32(data, 8))}
	if header.lumps < 0 || header.dir_offset < 0 || header.lumps > (len(data) - header.dir_offset) / 32 do return {}, false
	return header, true
}

read_wad2_lump :: proc(data: []u8, index: int) -> (lump: WAD2_Lump, ok: bool) {
	header, hok := read_wad2_header(data)
	if !hok || index < 0 || index >= header.lumps do return
	entry := data[header.dir_offset + index * 32 : header.dir_offset + index * 32 + 32]
	n := 0
	for n < 16 && entry[16 + n] != 0 do n += 1
	lump = WAD2_Lump{
		name = string(entry[16 : 16 + n]),
		offset = int(le32(entry, 0)),
		disksize = int(le32(entry, 4)),
		size = int(le32(entry, 8)),
		kind = entry[12],
		compression = entry[13],
	}
	if lump.offset < 0 || lump.size < 0 || lump.offset > len(data) - lump.size do return {}, false
	return lump, true
}

@(private)
Wad_Entry :: struct {
	name: [Q1_WAD_MIPTEX_NAME]u8,
	pos:  u32,
	size: u32,
}

@(private)
append_u32 :: proc(out: ^[dynamic]u8, v: u32) {
	append(out, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
put_u32_at :: proc(out: ^[dynamic]u8, at: int, v: u32) {
	out[at] = u8(v)
	out[at + 1] = u8(v >> 8)
	out[at + 2] = u8(v >> 16)
	out[at + 3] = u8(v >> 24)
}

@(private)
copy_lump_name :: proc(dst: []u8, name: string) {
	for i in 0 ..< len(dst) do dst[i] = 0
	n := min(len(name), len(dst) - 1)
	for i in 0 ..< n do dst[i] = name[i]
}

@(private)
append_miptex :: proc(out: ^[dynamic]u8, entries: ^[dynamic]Wad_Entry, name: string, color: scene.Vec3, pal: Palette) {
	start := len(out)
	name_buf: [Q1_WAD_MIPTEX_NAME]u8
	copy_lump_name(name_buf[:], name)
	append(out, ..name_buf[:])
	append_u32(out, Q1_MIPTEX_SIZE)
	append_u32(out, Q1_MIPTEX_SIZE)
	// Four mip levels: 64, 32, 16 and 8 square, all the same solid palette index.
	offs: [4]u32
	off := u32(40)
	for level in 0 ..< 4 {
		offs[level] = off
		size := Q1_MIPTEX_SIZE >> uint(level)
		off += u32(size * size)
	}
	for o in offs do append_u32(out, o)
	pixel := palette_index(color, pal)
	for level in 0 ..< 4 {
		size := Q1_MIPTEX_SIZE >> uint(level)
		for _ in 0 ..< size * size do append(out, pixel)
	}
	size := u32(len(out) - start)
	append(entries, Wad_Entry{name = name_buf, pos = u32(start), size = size})
}

// One solid 64x64 miptex per level material, plus the seal's "sky" texture, in a WAD2 file.
build_wad :: proc(lvl: ^levels.Level, pal: Palette) -> []u8 {
	out: [dynamic]u8
	entries: [dynamic]Wad_Entry
	out.allocator = context.allocator
	entries.allocator = context.temp_allocator
	// Header placeholder: WAD2, lump count, directory offset.
	append(&out, u8('W'), u8('A'), u8('D'), u8('2'))
	append_u32(&out, 0)
	append_u32(&out, 0)
	for m, i in lvl.materials {
		name := fmt.tprintf("mat%d", i)
		append_miptex(&out, &entries, name, m.color, pal)
	}
	// The hollow sky seal needs its special "sky" texture present, not just named.
	sky_color := lvl.background_color
	if sky_color == {} do sky_color = {0.4, 0.55, 0.85}
	append_miptex(&out, &entries, "sky", sky_color, pal)
	put_u32_at(&out, 4, u32(len(entries)))
	put_u32_at(&out, 8, u32(len(out)))
	for &e in entries {
		append_u32(&out, e.pos)
		append_u32(&out, e.size)
		append_u32(&out, e.size)
		append(&out, u8(0x43), 0, 0, 0)   // miptex, uncompressed, pad
		append(&out, ..e.name[:])
	}
	return out[:]
}
