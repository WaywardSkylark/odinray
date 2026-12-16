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
	version = int(le32(data, 0))
	if version < 0 do return
	for i in 0 ..< BSP_LUMP_COUNT {
		at := 4 + i * 8
		lumps[i].offset = int(le32(data, at))
		lumps[i].length = int(le32(data, at + 4))
	}
	return version, lumps, true
}

@(private)
find_tools_bin :: proc() -> string {
	check :: proc(dir: string) -> bool {
		q, e1 := filepath.join({dir, "qbsp"}, context.temp_allocator)
		v, e2 := filepath.join({dir, "vis"}, context.temp_allocator)
		l, e3 := filepath.join({dir, "light"}, context.temp_allocator)
		if e1 != .None || e2 != .None || e3 != .None do return false
		return os.exists(q) && os.exists(v) && os.exists(l)
	}
	cwd, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err == nil {
		if p, err := filepath.join({cwd, "tools", "bin"}, context.temp_allocator); err == .None && check(p) do return p
	}
	exe_dir, exe_err := os.get_executable_directory(context.temp_allocator)
	if exe_err == nil {
		if p, err := filepath.join({exe_dir, "tools", "bin"}, context.temp_allocator); err == .None && check(p) do return p
		if p, err := filepath.join({exe_dir, "..", "tools", "bin"}, context.temp_allocator); err == .None && check(p) do return p
	}
	return ""
}

@(private)
find_error_line :: proc(text: string) -> string {
	start := 0
	for i in 0 ..= len(text) {
		if i == len(text) || text[i] == '\n' {
			line := strings.trim_space(text[start:i])
			if len(line) > 0 && (strings.contains(line, "ERROR") || strings.contains(line, "Error") || strings.contains(line, "error")) {
				if len(line) > 180 do line = line[:180]
				return line
			}
			start = i + 1
		}
	}
	return ""
}

@(private)
run_tool :: proc(tool, name: string, args: []string, dir: string) -> (ok: bool, message: string) {
	cmd := make([]string, len(args) + 1, context.temp_allocator)
	cmd[0] = tool
	copy(cmd[1:], args)
	state, out, errout, err := os.process_exec(os.Process_Desc{working_dir = dir, command = cmd}, context.allocator)
	defer {
		delete(out)
		delete(errout)
	}
	if err != nil do return false, fmt.aprintf("%s could not run", name)
	combined := strings.concatenate({string(out), "\n", string(errout)}, context.temp_allocator)
	if strings.contains(combined, "Reached occupant") || strings.contains(combined, "Leak file written") {
		return false, fmt.aprintf("%s leaked: the level is not sealed", name)
	}
	if state.exit_code != 0 || !state.success {
		line := find_error_line(combined)
		if line != "" do return false, fmt.aprintf("%s failed: %s", name, line)
		return false, fmt.aprintf("%s failed", name)
	}
	if strings.contains(combined, "*** ERROR") {
		line := find_error_line(combined)
		if line == "" do line = "error"
		return false, fmt.aprintf("%s failed: %s", name, line)
	}
	return true, ""
}

@(private)
cleanup_tool_files :: proc(dir, stem: string) {
	suffixes := [11]string{".prt", ".log", "-vis.log", "-light.log", ".pts", ".srf", ".lit", ".content.json", ".texinfo.json", ".leak.prt", ".leak-leaf-volumes.map"}
	for suffix in suffixes {
		p, err := filepath.join({dir, strings.concatenate({stem, suffix}, context.temp_allocator)}, context.temp_allocator)
		if err == .None do os.remove(p)
	}
}

@(private)
has_bsp_suffix :: proc(path: string) -> bool {
	if len(path) < 4 do return false
	i := len(path) - 4
	return (path[i] == '.' && (path[i + 1] == 'b' || path[i + 1] == 'B') &&
		(path[i + 2] == 's' || path[i + 2] == 'S') && (path[i + 3] == 'p' || path[i + 3] == 'P'))
}

// Export a plain level description as a Quake 1 level. Writes <stem>.map and <stem>.wad beside
// bsp_path, runs qbsp, vis and light from tools/bin, and leaves <stem>.bsp there. On success
// message may list skipped objects ("skipped: ...", owned by the caller when not ""). On
// failure message is a short plain error, owned by the caller.
export_level :: proc(lvl: ^levels.Level, bsp_path: string, quake_dir: string = "") -> (ok: bool, message: string) {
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
	wad_file := strings.concatenate({stem, ".wad"}, context.temp_allocator)
	bsp_file := strings.concatenate({stem, ".bsp"}, context.temp_allocator)
	map_path, _ := filepath.join({out_dir, map_file}, context.temp_allocator)
	wad_path, _ := filepath.join({out_dir, wad_file}, context.temp_allocator)
	bsp_path_final, _ := filepath.join({out_dir, bsp_file}, context.temp_allocator)

	if derr := os.make_directory_all(out_dir); derr != nil && !os.is_dir(out_dir) {
		return false, fmt.aprintf("cannot create output folder %s", out_dir)
	}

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
	tool_ok, tool_msg = run_tool(qbsp_path, "qbsp", {"-wadpath", out_dir, map_file}, out_dir)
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
		return false, fmt.aprintf("%s is BSP version %d, expected 29", bsp_path_final, version)
	}
	cleanup_tool_files(out_dir, stem)
	msg := ""
	if lvl.skipped_message != "" do msg = strings.clone(lvl.skipped_message)
	return true, msg
}
