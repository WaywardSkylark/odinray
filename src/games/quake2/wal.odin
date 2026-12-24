// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II WAL texture writing/reading and per-level texture folder output.
package quake2

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "src:scene"
import "src:levels"
import "src:games/quake"
import "src:texture"

Q2_WAL_WIDTH :: 64
Q2_WAL_HEADER_SIZE :: 100
Q2_WAL_SIZE :: 5540   // of one 64 x 64
Q2_TILES :: levels.Tile_Rule{max = 256, dense = 2}   // its OpenGL renderer shows no more
Q2_SURF_SKY :: u32(4)
Q2_SKY_MAX :: 512   // a side of its box; the original game shows 256
Q2_SURF_NODRAW :: u32(0x80)

// Texture names live under the level's own folder (levels.asset_dir), e.g. odinray_hall/mat0.
// The six sides of a level's own sky are env/NAMErt.tga and so on.
sky_box_name :: proc(dir: string) -> string { return fmt.tprintf("%s_", dir) }

sky_name :: proc(dir: string) -> string {
	return fmt.tprintf("%s/sky", dir)
}

material_name :: proc(dir: string, index: int) -> string {
	return fmt.tprintf("%s/mat%d", dir, index)
}

// Build one solid 64x64 WAL with the four mip levels all filled with the nearest palette index.
build_wal :: proc(texture_name: string, color: scene.Vec3, pal: quake.Palette, flags: u32 = 0) -> []u8 {
	out := make([]u8, Q2_WAL_SIZE, context.allocator)
	n := min(len(texture_name), 31)
	for i in 0 ..< n do out[i] = texture_name[i]
	quake.write_le32(out, 32, Q2_WAL_WIDTH)
	quake.write_le32(out, 36, Q2_WAL_WIDTH)
	offsets := [4]u32{100, 4196, 5220, 5476}
	for off, i in offsets do quake.write_le32(out, 40 + i * 4, off)
	quake.write_le32(out, 88, flags)
	pixel := quake.palette_index(color, pal)
	for i in Q2_WAL_HEADER_SIZE ..< Q2_WAL_SIZE do out[i] = pixel
	return out
}

// Build a material's WAL: its picture or pattern at each mip level, matched to the palette. Flat
// materials are build_wal's.
build_wal_material :: proc(texture_name: string, material: levels.Material, pal: quake.Palette, flags: u32 = 0) -> []u8 {
	if !levels.patterned(material) do return build_wal(texture_name, material.color, pal, flags)
	full := levels.tile_size(material, Q2_TILES)
	offsets: [4]int
	end := Q2_WAL_HEADER_SIZE
	for &off, level in offsets {
		off = end
		end += (full.x >> uint(level)) * (full.y >> uint(level))
	}
	out := make([]u8, end, context.allocator)
	n := min(len(texture_name), 31)
	for i in 0 ..< n do out[i] = texture_name[i]
	quake.write_le32(out, 32, u32(full.x))
	quake.write_le32(out, 36, u32(full.y))
	for off, i in offsets do quake.write_le32(out, 40 + i * 4, u32(off))
	quake.write_le32(out, 88, flags)
	for base, level in offsets {
		size := [2]int{full.x >> uint(level), full.y >> uint(level)}
		tile := levels.render_material_tile(material, size)
		for i in 0 ..< size.x * size.y {
			out[base + i] = quake.palette_index_rgb(tile[i * 4 + 0], tile[i * 4 + 1], tile[i * 4 + 2], pal)
		}
		delete(tile)
	}
	return out
}

WAL_Header :: struct {
	name:     string,
	width:    int,
	height:   int,
	offsets:  [4]int,
	flags:    u32,
	contents: u32,
	value:    u32,
}

// Read a WAL header and check that its four mip offsets describe slices inside data.
read_wal_header :: proc(data: []u8) -> (header: WAL_Header, ok: bool) {
	if len(data) < Q2_WAL_HEADER_SIZE do return
	n := 0
	for n < 32 && data[n] != 0 do n += 1
	header.name = string(data[:n])
	header.width = int(quake.read_le32(data, 32))
	header.height = int(quake.read_le32(data, 36))
	if header.width <= 0 || header.height <= 0 do return {}, false
	for i in 0 ..< 4 do header.offsets[i] = int(quake.read_le32(data, 40 + i * 4))
	header.flags = quake.read_le32(data, 88)
	header.contents = quake.read_le32(data, 92)
	header.value = quake.read_le32(data, 96)
	for level in 0 ..< 4 {
		off := header.offsets[level]
		if off < Q2_WAL_HEADER_SIZE || off > len(data) do return {}, false
		if level > 0 {
			prev_w := header.width >> uint(level - 1)
			prev_h := header.height >> uint(level - 1)
			if prev_w <= 0 || prev_h <= 0 do return {}, false
			if off < header.offsets[level - 1] + prev_w * prev_h do return {}, false
		}
	}
	last_w := header.width >> 3
	last_h := header.height >> 3
	if last_w <= 0 || last_h <= 0 do return {}, false
	if header.offsets[3] > len(data) - last_w * last_h do return {}, false
	return header, true
}

// Pixel bytes for one WAL mip level, aliasing data.
read_wal_mip :: proc(data: []u8, level: int) -> ([]u8, bool) {
	header, ok := read_wal_header(data)
	if !ok || level < 0 || level >= 4 do return nil, false
	w := header.width >> uint(level)
	h := header.height >> uint(level)
	if w <= 0 || h <= 0 do return nil, false
	off := header.offsets[level]
	size := w * h
	if off < Q2_WAL_HEADER_SIZE || size > len(data) || off > len(data) - size do return nil, false
	return data[off : off + size], true
}

// Write one WAL per level material (pattern tile or flat colour) plus a sky WAL under
// <out_dir>/textures/<the level's asset folder>.
// On failure message is a plain error owned by the caller; it is "" on success.
write_level_wals :: proc(lvl: ^levels.Level, out_dir: string, pal: quake.Palette) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	dir := levels.asset_dir(lvl)
	tex_dir, join_err := filepath.join({out_dir, "textures", dir}, context.temp_allocator)
	if join_err != .None do return false, fmt.aprintf("bad output folder %s", out_dir)
	if derr := os.make_directory_all(tex_dir); derr != nil && !os.is_dir(tex_dir) {
		return false, fmt.aprintf("cannot create output folder %s", tex_dir)
	}
	for m, i in lvl.materials {
		file_name := fmt.tprintf("mat%d.wal", i)
		path, path_err := filepath.join({tex_dir, file_name}, context.temp_allocator)
		if path_err != .None do return false, fmt.aprintf("could not write %s", file_name)
		wal := build_wal_material(material_name(dir, i), m, pal, 0)
		write_err := os.write_entire_file(path, wal)
		delete(wal)
		if write_err != nil do return false, fmt.aprintf("could not write %s", path)
	}
	sky_color := lvl.background_color
	if sky_color == {} do sky_color = {0.4, 0.55, 0.85}
	sky_path, sky_err := filepath.join({tex_dir, "sky.wal"}, context.temp_allocator)
	if sky_err != .None do return false, fmt.aprintf("could not write %s", "sky.wal")
	sky := build_wal(sky_name(dir), sky_color, pal, Q2_SURF_SKY)
	sky_write_err := os.write_entire_file(sky_path, sky)
	delete(sky)
	if sky_write_err != nil do return false, fmt.aprintf("could not write %s", sky_path)
	if lvl.sky.image != "" {
		env, _ := filepath.join({out_dir, "env"}, context.temp_allocator)
		_ = os.make_directory_all(env)
		if failed := texture.sky_write_sides(lvl.sky, env, sky_box_name(dir), Q2_SKY_MAX); failed != "" do return false, fmt.aprintf("could not write %s", failed)
	}
	return true, ""
}
