// SPDX-License-Identifier: GPL-2.0-or-later
// Find the map tools, run them, and clean up the temporary files they leave behind.
package quake

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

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

cleanup_tool_files :: proc(dir, stem: string) {
	suffixes := [11]string{".prt", ".log", "-vis.log", "-light.log", ".pts", ".srf", ".lit", ".content.json", ".texinfo.json", ".leak.prt", ".leak-leaf-volumes.map"}
	for suffix in suffixes {
		p, err := filepath.join({dir, strings.concatenate({stem, suffix}, context.temp_allocator)}, context.temp_allocator)
		if err == .None do os.remove(p)
	}
}

has_bsp_suffix :: proc(path: string) -> bool {
	if len(path) < 4 do return false
	i := len(path) - 4
	return (path[i] == '.' && (path[i + 1] == 'b' || path[i + 1] == 'B') &&
		(path[i + 2] == 's' || path[i + 2] == 'S') && (path[i + 3] == 'p' || path[i + 3] == 'P'))
}
