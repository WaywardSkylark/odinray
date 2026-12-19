// SPDX-License-Identifier: GPL-2.0-or-later
// Write a Quake II .map and WAL textures, run qbsp/vis/light from tools/bin, and read/check the BSP.
package quake2

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:levels"

BSP_MAGIC :: "IBSP"
BSP_VERSION :: 38
BSP_LUMP_COUNT :: 19

BSP_Lump :: struct {
	offset: int,
	length: int,
}

// Read a Quake II BSP38 header (magic, version and the 19 lump table entries).
read_bsp_header :: proc(data: []u8) -> (version: int, lumps: [BSP_LUMP_COUNT]BSP_Lump, ok: bool) {
	if len(data) < 8 + BSP_LUMP_COUNT * 8 do return
	if data[0] != 'I' || data[1] != 'B' || data[2] != 'S' || data[3] != 'P' do return
	version = int(quake.read_le32(data, 4))
	for i in 0 ..< BSP_LUMP_COUNT {
		at := 8 + i * 8
		lumps[i].offset = int(quake.read_le32(data, at))
		lumps[i].length = int(quake.read_le32(data, at + 4))
	}
	return version, lumps, true
}

// Export a plain level description as a Quake II level. Writes <stem>.map and
// textures/<asset folder>/*.wal beside bsp_path, runs qbsp, vis and light from tools/bin, and leaves
// <stem>.bsp there. On success message may list skipped objects ("skipped: ...", owned by the
// caller when not ""). On failure message is a short plain error, owned by the caller.
export_level :: proc(lvl: ^levels.Level, bsp_path: string, game_dir: string = "", progress: quake.Progress_Proc = nil) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	out_dir, stem, out_ok, out_msg := quake.level_output(bsp_path)
	if !out_ok do return false, out_msg
	if mine, why := quake.level_files_ours(out_dir, stem, {".bsp"}); !mine do return false, why
	// The level's textures, shaders and sky go under a folder of its own name, so another
	// odinray level in the same game folder cannot replace them.
	lvl.asset_dir = levels.asset_dir_for_stem(stem)
	defer lvl.asset_dir = ""
	map_path, _ := filepath.join({out_dir, strings.concatenate({stem, ".map"}, context.temp_allocator)}, context.temp_allocator)

	pal := palette_for_dir(game_dir)
	res := build_map(lvl)
	defer delete(res.text)
	if os.write_entire_file(map_path, transmute([]u8)res.text) != nil {
		return false, fmt.aprintf("could not write %s", map_path)
	}
	wal_ok, wal_msg := write_level_wals(lvl, out_dir, pal)
	if !wal_ok {
		msg := ""
		if wal_msg != "" {
			msg = fmt.aprintf("could not write level textures: %s", wal_msg)
			delete(wal_msg)
		} else {
			msg = fmt.aprintf("could not write level textures")
		}
		return false, msg
	}
	if wal_msg != "" do delete(wal_msg)

	// light's Quake II defaults bake twice Quake's light (range 1, not 0.5) and turn on a bounce
	// Quake and odinray's Normal render do not have. Half range and no bounce make the level read
	// as bright as Quake and odinray.
	data, built, build_msg := quake.compile_level(out_dir, stem, {"-q2bsp"}, progress, light_args = {"-range", "0.5", "-bounce", "0"})
	if !built do return false, build_msg
	version, _, header_ok := read_bsp_header(data)
	if !header_ok || version != BSP_VERSION {
		return false, fmt.aprintf("%s.bsp is not a Quake II BSP (IBSP version 38)", stem)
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
