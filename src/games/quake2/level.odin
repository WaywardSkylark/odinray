// SPDX-License-Identifier: GPL-2.0-or-later
// Write a Quake II .map and WAL textures, run qbsp/vis/light from tools/bin, and read/check the BSP.
package quake2

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:levels"

BSP_MAGIC :: "IBSP"
BSP_VERSION :: 38
BSP_LUMP_COUNT :: 19

BSP_Lump :: struct {
	offset: int,
	length: int,
}

@(private)
q2_le32 :: proc(b: []u8, at: int) -> u32 {
	if at < 0 || at + 4 > len(b) do return 0
	return u32(b[at]) | (u32(b[at + 1]) << 8) | (u32(b[at + 2]) << 16) | (u32(b[at + 3]) << 24)
}

// Read a Quake II BSP38 header (magic, version and the 19 lump table entries).
read_bsp_header :: proc(data: []u8) -> (version: int, lumps: [BSP_LUMP_COUNT]BSP_Lump, ok: bool) {
	if len(data) < 8 + BSP_LUMP_COUNT * 8 do return
	if data[0] != 'I' || data[1] != 'B' || data[2] != 'S' || data[3] != 'P' do return
	version = int(q2_le32(data, 4))
	for i in 0 ..< BSP_LUMP_COUNT {
		at := 8 + i * 8
		lumps[i].offset = int(q2_le32(data, at))
		lumps[i].length = int(q2_le32(data, at + 4))
	}
	return version, lumps, true
}

@(private)
has_bsp_suffix :: proc(path: string) -> bool {
	if len(path) < 4 do return false
	i := len(path) - 4
	return (path[i] == '.' && (path[i + 1] == 'b' || path[i + 1] == 'B') &&
		(path[i + 2] == 's' || path[i + 2] == 'S') && (path[i + 3] == 'p' || path[i + 3] == 'P'))
}

// Export a plain level description as a Quake II level. Writes <stem>.map and
// textures/odinray/*.wal beside bsp_path, runs qbsp, vis and light from tools/bin, and leaves
// <stem>.bsp there. On success message may list skipped objects ("skipped: ...", owned by the
// caller when not ""). On failure message is a short plain error, owned by the caller.
export_level :: proc(lvl: ^levels.Level, bsp_path: string, game_dir: string = "") -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	if bsp_path == "" do return false, fmt.aprintf("level export needs an output .bsp path")
	out_arg := bsp_path
	if os.is_dir(out_arg) || strings.has_suffix(out_arg, "/") || strings.has_suffix(out_arg, "\\") {
		joined, je := filepath.join({out_arg, "level.bsp"}, context.temp_allocator)
		if je != .None do return false, fmt.aprintf("bad output folder %s", bsp_path)
		out_arg = joined
	} else if !has_bsp_suffix(out_arg) {
		out_arg = strings.concatenate({out_arg, ".bsp"}, context.temp_allocator)
	}
	abs := out_arg
	if !filepath.is_abs(abs) {
		cwd, cwderr := os.get_working_directory(context.temp_allocator)
		if cwderr != nil do return false, fmt.aprintf("bad output path %s", bsp_path)
		joined, je := filepath.join({cwd, out_arg}, context.temp_allocator)
		if je != .None do return false, fmt.aprintf("bad output path %s", bsp_path)
		abs = joined
	}
	out_dir := filepath.dir(abs)
	out_name := filepath.base(abs)
	stem := out_name[:len(out_name) - 4] if has_bsp_suffix(out_name) else out_name
	map_file := strings.concatenate({stem, ".map"}, context.temp_allocator)
	bsp_file := strings.concatenate({stem, ".bsp"}, context.temp_allocator)
	map_path, _ := filepath.join({out_dir, map_file}, context.temp_allocator)
	bsp_path_final, _ := filepath.join({out_dir, bsp_file}, context.temp_allocator)

	if derr := os.make_directory_all(out_dir); derr != nil && !os.is_dir(out_dir) {
		return false, fmt.aprintf("cannot create output folder %s", out_dir)
	}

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

	tools := find_tools_bin()
	if tools == "" do return false, fmt.aprintf("map tools not found in tools/bin (run tools/get-tools.sh first)")
	qbsp_path, _ := filepath.join({tools, "qbsp"}, context.temp_allocator)
	vis_path, _ := filepath.join({tools, "vis"}, context.temp_allocator)
	light_path, _ := filepath.join({tools, "light"}, context.temp_allocator)
	tool_paths := [3]string{qbsp_path, vis_path, light_path}
	tool_names := [3]string{"qbsp", "vis", "light"}
	for k in 0 ..< 3 {
		if !os.exists(tool_paths[k]) do return false, fmt.aprintf("missing %s in tools/bin (run tools/get-tools.sh first)", tool_names[k])
	}

	_ = os.remove(bsp_path_final)
	cleanup_tool_files(out_dir, stem)
	tool_ok: bool
	tool_msg: string
	tool_ok, tool_msg = run_tool(qbsp_path, "qbsp", {"-q2bsp", map_file}, out_dir)
	if !tool_ok {
		cleanup_tool_files(out_dir, stem)
		return false, tool_msg
	}
	tool_ok, tool_msg = run_tool(vis_path, "vis", {bsp_file}, out_dir)
	if !tool_ok {
		cleanup_tool_files(out_dir, stem)
		return false, tool_msg
	}
	tool_ok, tool_msg = run_tool(light_path, "light", {bsp_file}, out_dir)
	if !tool_ok {
		cleanup_tool_files(out_dir, stem)
		return false, tool_msg
	}

	data, rerr := os.read_entire_file(bsp_path_final, context.temp_allocator)
	if rerr != nil {
		cleanup_tool_files(out_dir, stem)
		return false, fmt.aprintf("qbsp did not write %s", bsp_path_final)
	}
	version, _, header_ok := read_bsp_header(data)
	if !header_ok || version != BSP_VERSION {
		cleanup_tool_files(out_dir, stem)
		return false, fmt.aprintf("%s is not a Quake II BSP (IBSP version 38)", bsp_path_final)
	}
	cleanup_tool_files(out_dir, stem)
	msg := ""
	if lvl.skipped_message != "" do msg = strings.clone(lvl.skipped_message)
	return true, msg
}
