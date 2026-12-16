// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II WAL texture writing/reading and per-level texture folder output.
package quake2

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "src:scene"
import "src:levels"

Q2_WAL_WIDTH :: 64
Q2_WAL_HEADER_SIZE :: 100
Q2_WAL_SIZE :: 5540
Q2_SURF_SKY :: u32(4)

SKY_NAME :: "odinray/sky"

material_name :: proc(index: int) -> string {
	return fmt.tprintf("odinray/mat%d", index)
}

@(private)
wal_le32 :: proc(b: []u8, at: int) -> u32 {
	if at < 0 || at + 4 > len(b) do return 0
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

@(private)
wal_put_u32 :: proc(b: []u8, at: int, v: u32) {
	if at < 0 || at + 4 > len(b) do return
	b[at] = u8(v)
	b[at + 1] = u8(v >> 8)
	b[at + 2] = u8(v >> 16)
	b[at + 3] = u8(v >> 24)
}

// Build one solid 64x64 WAL with the four mip levels all filled with the nearest palette index.
build_wal :: proc(texture_name: string, color: scene.Vec3, pal: Palette, flags: u32 = 0) -> []u8 {
	out := make([]u8, Q2_WAL_SIZE, context.allocator)
	n := min(len(texture_name), 31)
	for i in 0 ..< n do out[i] = texture_name[i]
	wal_put_u32(out, 32, Q2_WAL_WIDTH)
	wal_put_u32(out, 36, Q2_WAL_WIDTH)
	offsets := [4]u32{100, 4196, 5220, 5476}
	for off, i in offsets do wal_put_u32(out, 40 + i * 4, off)
	wal_put_u32(out, 88, flags)
	pixel := palette_index(color, pal)
	for i in Q2_WAL_HEADER_SIZE ..< Q2_WAL_SIZE do out[i] = pixel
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
	header.width = int(wal_le32(data, 32))
	header.height = int(wal_le32(data, 36))
	if header.width <= 0 || header.height <= 0 do return {}, false
	for i in 0 ..< 4 do header.offsets[i] = int(wal_le32(data, 40 + i * 4))
	header.flags = wal_le32(data, 88)
	header.contents = wal_le32(data, 92)
	header.value = wal_le32(data, 96)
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

// Write one solid WAL per level material plus a sky WAL under <out_dir>/textures/odinray.
// On failure message is a plain error owned by the caller; it is "" on success.
write_level_wals :: proc(lvl: ^levels.Level, out_dir: string, pal: Palette) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	tex_dir, join_err := filepath.join({out_dir, "textures", "odinray"}, context.temp_allocator)
	if join_err != .None do return false, fmt.aprintf("bad output folder %s", out_dir)
	if derr := os.make_directory_all(tex_dir); derr != nil && !os.is_dir(tex_dir) {
		return false, fmt.aprintf("cannot create output folder %s", tex_dir)
	}
	for m, i in lvl.materials {
		file_name := fmt.tprintf("mat%d.wal", i)
		path, path_err := filepath.join({tex_dir, file_name}, context.temp_allocator)
		if path_err != .None do return false, fmt.aprintf("could not write %s", file_name)
		wal := build_wal(material_name(i), m.color, pal, 0)
		write_err := os.write_entire_file(path, wal)
		delete(wal)
		if write_err != nil do return false, fmt.aprintf("could not write %s", path)
	}
	sky_color := lvl.background_color
	if sky_color == {} do sky_color = {0.4, 0.55, 0.85}
	sky_path, sky_err := filepath.join({tex_dir, "sky.wal"}, context.temp_allocator)
	if sky_err != .None do return false, fmt.aprintf("could not write %s", "sky.wal")
	sky := build_wal(SKY_NAME, sky_color, pal, Q2_SURF_SKY)
	sky_write_err := os.write_entire_file(sky_path, sky)
	delete(sky)
	if sky_write_err != nil do return false, fmt.aprintf("could not write %s", sky_path)
	return true, ""
}
