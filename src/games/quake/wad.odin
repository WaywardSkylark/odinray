// SPDX-License-Identifier: GPL-2.0-or-later
// Quake 1 WAD2 writing/reading for level export.
package quake

import "core:fmt"
import "src:scene"
import "src:levels"
import "src:texture"

Q1_MIPTEX_SIZE :: 64
Q1_WAD_MIPTEX_NAME :: 16
Q1_TILES :: levels.Tile_Rule{max = 256, dense = 2}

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
	header = WAD2_Header{lumps = int(read_le32(data, 4)), dir_offset = int(read_le32(data, 8))}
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
		offset = int(read_le32(entry, 0)),
		disksize = int(read_le32(entry, 4)),
		size = int(read_le32(entry, 8)),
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
copy_lump_name :: proc(dst: []u8, name: string) {
	for i in 0 ..< len(dst) do dst[i] = 0
	n := min(len(name), len(dst) - 1)
	for i in 0 ..< n do dst[i] = name[i]
}

@(private)
append_miptex :: proc(out: ^[dynamic]u8, entries: ^[dynamic]Wad_Entry, name: string, color: scene.Vec3, pal: Palette, shades := 256) {
	start := len(out)
	name_buf: [Q1_WAD_MIPTEX_NAME]u8
	copy_lump_name(name_buf[:], name)
	append(out, ..name_buf[:])
	append_le32(out, Q1_MIPTEX_SIZE)
	append_le32(out, Q1_MIPTEX_SIZE)
	// Four mip levels: 64, 32, 16 and 8 square, all the same solid palette index.
	offs: [4]u32
	off := u32(40)
	for level in 0 ..< 4 {
		offs[level] = off
		size := Q1_MIPTEX_SIZE >> uint(level)
		off += u32(size * size)
	}
	for o in offs do append_le32(out, o)
	pixel := palette_index(color, pal, shades)
	for level in 0 ..< 4 {
		size := Q1_MIPTEX_SIZE >> uint(level)
		for _ in 0 ..< size * size do append(out, pixel)
	}
	size := u32(len(out) - start)
	append(entries, Wad_Entry{name = name_buf, pos = u32(start), size = size})
}

@(private)
append_miptex_tile :: proc(out: ^[dynamic]u8, entries: ^[dynamic]Wad_Entry, name: string, material: levels.Material, pal: Palette, shades: int) {
	start := len(out)
	name_buf: [Q1_WAD_MIPTEX_NAME]u8
	copy_lump_name(name_buf[:], name)
	append(out, ..name_buf[:])
	full := levels.tile_size(material, Q1_TILES)
	append_le32(out, u32(full.x))
	append_le32(out, u32(full.y))
	offs: [4]u32
	off := u32(40)
	for level in 0 ..< 4 {
		offs[level] = off
		off += u32((full.x >> uint(level)) * (full.y >> uint(level)))
	}
	for o in offs do append_le32(out, o)
	for level in 0 ..< 4 {
		size := [2]int{full.x >> uint(level), full.y >> uint(level)}
		tile := levels.render_material_tile(material, size)
		for i in 0 ..< size.x * size.y {
			append(out, palette_index_rgb(tile[i * 4 + 0], tile[i * 4 + 1], tile[i * 4 + 2], pal, shades))
		}
		delete(tile)
	}
	size := u32(len(out) - start)
	append(entries, Wad_Entry{name = name_buf, pos = u32(start), size = size})
}

// Quake's sky texture: 256 by 128, the clouds in front in its left half (colour 0 is a hole) and those
// behind in its right. A sky from the game keeps both; any other tiled picture goes behind. The game
// draws every sky at one size and heading, and with its rows the other way up from the view's.
@(private)
append_sky_picture :: proc(out: ^[dynamic]u8, entries: ^[dynamic]Wad_Entry, k: scene.Sky, pal: Palette) -> bool {
	if k.image == "" || k.image_kind != .Tiles do return false
	tex, ok, _ := texture.texture_load(k.image)
	if !ok do return false
	W :: 256
	H :: 128
	light := k.image_light if k.image_light > 0 else 1
	layered := texture.sky_is_quake(k.image, tex)
	pixels := make([]u8, W * H, context.temp_allocator)
	for y in 0 ..< H do for x in 0 ..< W {
		c: [4]f32
		if layered {   // the nearest one, so that a hole stays a hole
			sx, sy := x * tex.width / W, y * tex.height / H
			at := (sy * tex.width + sx) * 4
			if x < H && tex.pixels[at] == 0 && tex.pixels[at + 1] == 0 && tex.pixels[at + 2] == 0 do continue
			c = texture.sample(tex, {(f32(sx) + 0.5) / f32(tex.width), (f32(sy) + 0.5) / f32(tex.height)})
		} else {
			if x < H do continue
			N :: 4   // looks each way in one pixel
			for j in 0 ..< N do for i in 0 ..< N {
				c += texture.sample(tex, {(f32(x - H) + (f32(i) + 0.5) / N) / H, (f32(H - 1 - y) + (f32(j) + 0.5) / N) / H}) / (N * N)
			}
		}
		pixels[y * W + x] = palette_index(scene.Vec3{c[0], c[1], c[2]} * light, pal, Q1_FULLBRIGHT)
	}
	start := len(out)
	name_buf: [Q1_WAD_MIPTEX_NAME]u8
	copy_lump_name(name_buf[:], "sky")
	append(out, ..name_buf[:])
	append_le32(out, W)
	append_le32(out, H)
	off := u32(40)
	for level in uint(0) ..< 4 {
		append_le32(out, off)
		off += u32((W >> level) * (H >> level))
	}
	for level in uint(0) ..< 4 {
		for y in 0 ..< H >> level do for x in 0 ..< W >> level do append(out, pixels[(y << level) * W + x << level])
	}
	append(entries, Wad_Entry{name = name_buf, pos = u32(start), size = u32(len(out) - start)})
	return true
}

// One miptex per level material (its picture or pattern, or a flat colour), plus the seal's "sky", in a WAD2 file.
build_wad :: proc(lvl: ^levels.Level, pal: Palette) -> []u8 {
	out: [dynamic]u8
	entries: [dynamic]Wad_Entry
	out.allocator = context.allocator
	entries.allocator = context.temp_allocator
	// Header placeholder: WAD2, lump count, directory offset.
	append(&out, u8('W'), u8('A'), u8('D'), u8('2'))
	append_le32(&out, 0)
	append_le32(&out, 0)
	for m, i in lvl.materials {
		name := fmt.tprintf("mat%d", i)
		shades := 256 if m.glows else Q1_FULLBRIGHT
		if !levels.patterned(m) {
			append_miptex(&out, &entries, name, m.color, pal, shades)
		} else {
			append_miptex_tile(&out, &entries, name, m, pal, shades)
		}
	}
	// The hollow sky seal needs its special "sky" texture present, not just named.
	sky_color := lvl.background_color
	if sky_color == {} do sky_color = {0.4, 0.55, 0.85}
	if !append_sky_picture(&out, &entries, lvl.sky, pal) do append_miptex(&out, &entries, "sky", sky_color, pal)
	if lvl.surfaces_used[.Water] > 0 {
		append_miptex(&out, &entries, Q1_WATER_TEXTURE, scene.Vec3{0.15, 0.35, 0.75}, pal)
	}
	write_le32(out[:], 4, u32(len(entries)))
	write_le32(out[:], 8, u32(len(out)))
	for &e in entries {
		append_le32(&out, e.pos)
		append_le32(&out, e.size)
		append_le32(&out, e.size)
		append(&out, u8(0x43), 0, 0, 0)   // miptex, uncompressed, pad
		append(&out, ..e.name[:])
	}
	return out[:]
}
