// SPDX-License-Identifier: GPL-2.0-or-later
// Write a Quake 1 .map and .wad, run qbsp/vis/light from tools/bin, and read/check the BSP.
package quake

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:levels"

BSP_VERSION :: 29
BSP_LUMP_COUNT :: 15

BSP_Lump :: struct {
	offset: int,
	length: int,
}

// Read a BSP29 header (version and the 15 lump table entries).
read_bsp_header :: proc(data: []u8) -> (version: int, lumps: [BSP_LUMP_COUNT]BSP_Lump, ok: bool) {
	if len(data) < 4 + BSP_LUMP_COUNT * 8 do return
	version = int(read_le32(data, 0))
	if version < 0 do return
	for i in 0 ..< BSP_LUMP_COUNT {
		at := 4 + i * 8
		lumps[i].offset = int(read_le32(data, at))
		lumps[i].length = int(read_le32(data, at + 4))
	}
	return version, lumps, true
}

// Export a plain level description as a Quake 1 level. Writes <stem>.map and <stem>.wad beside
// bsp_path, runs qbsp, vis and light from tools/bin, and leaves <stem>.bsp there. On success
// message may list skipped objects ("skipped: ...", owned by the caller when not ""). On
// failure message is a short plain error, owned by the caller.
export_level :: proc(lvl: ^levels.Level, bsp_path: string, quake_dir: string = "", progress: Progress_Proc = nil) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	out_dir, stem, out_ok, out_msg := level_output(bsp_path)
	if !out_ok do return false, out_msg
	if mine, why := level_files_ours(out_dir, stem, {".bsp", ".wad"}); !mine do return false, why
	wad_file := strings.concatenate({stem, ".wad"}, context.temp_allocator)
	map_path, _ := filepath.join({out_dir, strings.concatenate({stem, ".map"}, context.temp_allocator)}, context.temp_allocator)
	wad_path, _ := filepath.join({out_dir, wad_file}, context.temp_allocator)

	pal := palette_for_dir(quake_dir)
	res := build_map(lvl, wad_file)
	defer delete(res.text)
	wad := build_wad(lvl, pal)
	defer delete(wad)
	if os.write_entire_file(map_path, transmute([]u8)res.text) != nil {
		return false, fmt.aprintf("could not write %s", map_path)
	}
	if os.write_entire_file(wad_path, wad) != nil {
		return false, fmt.aprintf("could not write %s", wad_path)
	}

	data, built, build_msg := compile_level(out_dir, stem, {"-wadpath", out_dir}, progress)
	if !built do return false, build_msg
	version, _, header_ok := read_bsp_header(data)
	if !header_ok || version != BSP_VERSION {
		return false, fmt.aprintf("%s.bsp is BSP version %d, expected 29", stem, version)
	}
	msg := ""
	if lvl.skipped_message != "" do msg = strings.clone(lvl.skipped_message)
	if note := skipped_surface_note(lvl); note != "" {
		if msg == "" {
			msg = note
		} else {
			combined := fmt.aprintf("%s; %s", msg, note)
			delete(msg)
			delete(note)
			msg = combined
		}
	}
	return true, msg
}
