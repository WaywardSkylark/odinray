// SPDX-License-Identifier: GPL-2.0-or-later
// Find the map tools, run them, and clean up the temporary files they leave behind.
package quake

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

@(private)
TOOL_EXE_SUFFIX :: ".exe" when ODIN_OS == .Windows else ""

@(private)
TOOLS_SCRIPT :: "tools\\get-tools.ps1" when ODIN_OS == .Windows else "tools/get-tools.sh"

@(private)
tool_file :: proc(dir, name: string) -> string {
	exe := strings.concatenate({name, TOOL_EXE_SUFFIX}, context.temp_allocator)
	p, err := filepath.join({dir, exe}, context.temp_allocator)
	if err != .None do return ""
	return p if os.exists(p) else ""
}

find_tools_bin :: proc() -> string {
	check :: proc(dir: string) -> bool {
		return tool_file(dir, "qbsp") != "" && tool_file(dir, "vis") != "" && tool_file(dir, "light") != ""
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
			// ericw-tools print a "**** ERROR ****" banner and the message on the next line.
			if strings.trim(line, "* ") == "ERROR" {
				rest := text[i:]
				for next in strings.split_lines_iterator(&rest) {
					next := strings.trim_space(next)
					if next == "" do continue
					return next[:min(len(next), 180)]
				}
			}
			if strings.has_prefix(line, "ERR: ") {   // sculta: then a list of all it knows may follow
				line, _, _ = strings.partition(line[5:], "; accepted:")
				return line[:min(len(line), 180)]
			}
			if len(line) > 0 && (strings.contains(line, "ERROR") || strings.contains(line, "Error") || strings.contains(line, "error")) {
				// bspc prints its error after progress counters on the same line; start at the error word.
				if e := strings.index(line, "ERROR"); e > 0 do line = line[e:]
				if len(line) > 180 do line = line[:180]
				return line
			}
			start = i + 1
		}
	}
	return ""
}

// Asked while a tool runs on this thread; true kills the tool. The export worker sets it.
@(thread_local)
tool_stop: proc() -> bool

// Run one compiler with its output in a temp file, waiting in short slices so a stop request
// (tool_stop) can kill a tool that hangs.
run_tool :: proc(tool, name: string, args: []string, dir: string) -> (ok: bool, message: string) {
	cmd := make([]string, len(args) + 1, context.temp_allocator)
	cmd[0] = tool
	copy(cmd[1:], args)
	made, made_err := os.create_temp_file("", "odinray-tool-*.log")
	if made_err != nil do return false, fmt.aprintf("%s could not run: no temp file", name)
	log_path := strings.clone(os.name(made), context.temp_allocator)
	os.close(made)
	defer os.remove(log_path)
	// Opened again as inheritable: on Windows the tool cannot write to a handle it does not inherit,
	// and its output (with the error line) would be lost.
	log, log_err := os.open(log_path, {.Write, .Inheritable})   // (new and empty; Windows refuses .Trunc here)
	if log_err != nil do return false, fmt.aprintf("%s could not run: no temp file", name)
	process, err := os.process_start(os.Process_Desc{working_dir = dir, command = cmd, stdout = log, stderr = log})
	if err != nil {
		os.close(log)
		return false, fmt.aprintf("%s could not run", name)
	}
	state: os.Process_State
	for {
		state, err = os.process_wait(process, 50 * time.Millisecond)
		if state.exited || (err != nil && err != .Timeout) do break
		if tool_stop != nil && tool_stop() {
			_ = os.process_kill(process)
			_, _ = os.process_wait(process)
			os.close(log)
			return false, fmt.aprintf("export canceled")
		}
	}
	os.close(log)
	if err != nil && !state.exited do return false, fmt.aprintf("%s could not run", name)
	out, _ := os.read_entire_file(log_path, context.allocator)
	defer delete(out)
	combined := string(out)
	if strings.contains(combined, "Reached occupant") || strings.contains(combined, "Leak file written") || strings.contains(combined, "leaked") {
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

// Called before each tool runs (step 1..total, label "qbsp", "vis", "light").
// Returning false stops the compile before that step (used for cancellation).
Progress_Proc :: #type proc(step, total: int, label: string) -> bool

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

// Where a level goes: a folder gets level.bsp, a name without .bsp gets it added, and a relative
// path starts at the working folder. The folder is made when missing. On failure message is a
// short plain error owned by the caller; out_dir and stem are temp memory.
level_output :: proc(bsp_path: string) -> (out_dir, stem: string, ok: bool, message: string) {
	if bsp_path == "" do return "", "", false, fmt.aprintf("level export needs an output .bsp path")
	out_arg := bsp_path
	if os.is_dir(out_arg) || strings.has_suffix(out_arg, "/") || strings.has_suffix(out_arg, "\\") {
		joined, je := filepath.join({out_arg, "level.bsp"}, context.temp_allocator)
		if je != .None do return "", "", false, fmt.aprintf("bad output folder %s", bsp_path)
		out_arg = joined
	} else if !has_bsp_suffix(out_arg) {
		out_arg = strings.concatenate({out_arg, ".bsp"}, context.temp_allocator)
	}
	abs := out_arg
	if !filepath.is_abs(abs) {
		cwd, cwderr := os.get_working_directory(context.temp_allocator)
		if cwderr != nil do return "", "", false, fmt.aprintf("bad output path %s", bsp_path)
		joined, je := filepath.join({cwd, out_arg}, context.temp_allocator)
		if je != .None do return "", "", false, fmt.aprintf("bad output path %s", bsp_path)
		abs = joined
	}
	out_dir = filepath.dir(abs)
	out_name := filepath.base(abs)
	stem = out_name[:len(out_name) - 4] if has_bsp_suffix(out_name) else out_name
	if derr := os.make_directory_all(out_dir); derr != nil && !os.is_dir(out_dir) {
		return "", "", false, fmt.aprintf("cannot create output folder %s", out_dir)
	}
	return out_dir, stem, true, ""
}

// The first line of every .map odinray writes: export only replaces files it can tell it wrote.
MAP_MARK :: "// Written by odinray; export replaces this file.\n"

// odinray 1.0 wrote no MAP_MARK. Its .map starts with the worldspawn and names its own textures:
// "odinray/matN" for Quake II and III, or "matN" from the "<stem>.wad" it wrote for Quake.
map_from_odinray_1_0 :: proc(head, stem: string) -> bool {
	text := strings.trim_left_space(head)
	if !strings.has_prefix(text, "{\n\"classname\" \"worldspawn\"") && !strings.has_prefix(text, "{\r\n\"classname\" \"worldspawn\"") do return false
	if strings.contains(text, ") odinray/mat") do return true
	wad := fmt.tprintf("\"wad\" \"%s.wad\"", stem)
	return strings.contains(text, wad) && strings.contains(text, ") mat")
}

// Whether export may write <stem> in out_dir. The rule: an existing <stem>.map must start with
// MAP_MARK (or be odinray 1.0's), and then the files the level compiles to (outputs: ".bsp", ".wad", ...) are its own;
// with no .map, none of them may exist. On refusal message is owned by the caller.
level_files_ours :: proc(out_dir, stem: string, outputs: []string) -> (ok: bool, message: string) {
	file :: proc(out_dir, stem, suffix: string) -> string {
		p, _ := filepath.join({out_dir, strings.concatenate({stem, suffix}, context.temp_allocator)}, context.temp_allocator)
		return p
	}
	map_path := file(out_dir, stem, ".map")
	if os.exists(map_path) {
		f, err := os.open(map_path)
		if err != nil do return false, fmt.aprintf("cannot read %s.map", stem)
		head: [4096]u8
		n, _ := os.read(f, head[:])
		os.close(f)
		if !strings.has_prefix(string(head[:n]), MAP_MARK) && !map_from_odinray_1_0(string(head[:n]), stem) {
			return false, fmt.aprintf("%s.map was not written by odinray: save the scene under another name, or move that file", stem)
		}
		return true, ""
	}
	for suffix in outputs do if os.exists(file(out_dir, stem, suffix)) {
		return false, fmt.aprintf("%s%s was not made by odinray: save the scene under another name, or move that file", stem, suffix)
	}
	return true, ""
}

// Run qbsp (qbsp_args go before the map name), vis and light (light_args before the .bsp) from tools/bin on <stem>.map in
// out_dir. Returns the compiled .bsp in temp memory; the tools' side files are always removed.
// On failure message is a short plain error owned by the caller.
compile_level :: proc(out_dir, stem: string, qbsp_args: []string, progress: Progress_Proc = nil, light_args: []string = nil) -> (bsp: []u8, ok: bool, message: string) {
	tools := find_tools_bin()
	if tools == "" do return nil, false, fmt.aprintf("map tools not found in tools/bin (run %s first)", TOOLS_SCRIPT)
	names := [3]string{"qbsp", "vis", "light"}
	paths: [3]string
	for name, k in names {
		paths[k] = tool_file(tools, name)
		if paths[k] == "" do return nil, false, fmt.aprintf("missing %s%s in tools/bin (run %s first)", name, TOOL_EXE_SUFFIX, TOOLS_SCRIPT)
	}
	map_file := strings.concatenate({stem, ".map"}, context.temp_allocator)
	bsp_file := strings.concatenate({stem, ".bsp"}, context.temp_allocator)
	bsp_path, _ := filepath.join({out_dir, bsp_file}, context.temp_allocator)
	_ = os.remove(bsp_path)
	cleanup_tool_files(out_dir, stem)
	defer cleanup_tool_files(out_dir, stem)
	qbsp_cmd := make([dynamic]string, context.temp_allocator)
	append(&qbsp_cmd, ..qbsp_args)
	append(&qbsp_cmd, map_file)
	light_cmd := make([dynamic]string, context.temp_allocator)
	append(&light_cmd, ..light_args)
	append(&light_cmd, bsp_file)
	steps := [3][]string{qbsp_cmd[:], {bsp_file}, light_cmd[:]}
	for args, k in steps {
		if progress != nil {
			if !progress(k + 1, len(steps), names[k]) do return nil, false, fmt.aprintf("export canceled")
		}
		if tool_ok, tool_msg := run_tool(paths[k], names[k], args, out_dir); !tool_ok do return nil, false, tool_msg
	}
	data, rerr := os.read_entire_file(bsp_path, context.temp_allocator)
	if rerr != nil do return nil, false, fmt.aprintf("qbsp did not write %s", bsp_path)
	return data, true, ""
}


// Locate a tool in the same tools folders as the qbsp tools.
find_tool_bin :: proc(name: string) -> string {
	check :: proc(dir, name: string) -> string {
		return tool_file(dir, name)
	}
	cwd, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err == nil {
		if dir, err := filepath.join({cwd, "tools", "bin"}, context.temp_allocator); err == .None {
			if p := check(dir, name); p != "" do return p
		}
	}
	exe_dir, exe_err := os.get_executable_directory(context.temp_allocator)
	if exe_err == nil {
		if dir, err := filepath.join({exe_dir, "tools", "bin"}, context.temp_allocator); err == .None {
			if p := check(dir, name); p != "" do return p
		}
		if dir, err := filepath.join({exe_dir, "..", "tools", "bin"}, context.temp_allocator); err == .None {
			if p := check(dir, name); p != "" do return p
		}
	}
	return ""
}

find_q3map2_bin :: proc() -> string {
	return find_tool_bin("q3map2")
}

find_bspc_bin :: proc() -> string {
	return find_tool_bin("bspc")
}

// Run q3map2's -bsp, -vis and -light stages on a map below root. Assets the map needs live
// under root/<baseq3 or baseoa>/; map_rel and bsp_rel are relative to root. The returned BSP
// data is owned by the caller. On failure message is a short plain error, also owned by the caller.
compile_q3map2_level :: proc(root, map_rel, bsp_rel: string, basegame: string = "", progress: Progress_Proc = nil, model_lightmaps := false, bake := false, page_side := 0) -> (bsp: []u8, ok: bool, message: string) {
	q3map2 := find_q3map2_bin()
	if q3map2 == "" do return nil, false, fmt.aprintf("q3map2 not found in tools/bin (run %s first)", TOOLS_SCRIPT)
	home, home_err := filepath.join({root, "home"}, context.temp_allocator)
	if home_err != .None do return nil, false, fmt.aprintf("bad build folder %s", root)
	common: [dynamic]string
	common.allocator = context.temp_allocator
	append(&common, "-game", "quake3")
	if basegame != "" do append(&common, "-fs_basegame", basegame)
	append(&common, "-fs_basepath", root, "-fs_home", home)
	steps := [3]struct{flag, target: string}{
		{"-bsp", map_rel},
		{"-vis", bsp_rel},
		{"-light", bsp_rel},
	}
	for step, k in steps {
		if progress != nil {
			labels := [3]string{"qbsp", "vis", "light"}
			if !progress(k + 1, len(steps) + int(bake), labels[k]) do return nil, false, fmt.aprintf("export canceled")
		}
		args := make([dynamic]string, context.temp_allocator)
		append(&args, ..common[:])
		append(&args, step.flag)
		// The BSP stage records each surface's sample spacing. The light stage
		// uses that record in preference to its own default.
		if page_side > 0 && k != 1 do append(&args, "-samplesize", "4")
		if k == 0 do append(&args, "-keeplights")
		if k == 0 && model_lightmaps do append(&args, "-meta")   // else misc_models get light only at their corners
		if k == 2 {
			// q3map2 stores linear lightmap bytes by default, which the games and odinray's
			// game-light display assume; gamma-encoding them flattens non-metal shadow depth.
			// Its Q3 point-light unit is a little dimmer than the shared light value's odinray
			// brightness, so scale point lights to land a lit room on the Normal render's level.
			append(&args, "-pointscale", "1.05")
			// Else evenly lit surfaces share one texel, whichever way they face, and it can hold the light of one only.
			if bake do append(&args, "-nocollapse")
			if page_side > 0 do append(&args, "-external", "-lightmapsize", fmt.tprintf("%d", page_side))
		}
		append(&args, step.target)
		if tool_ok, tool_msg := run_tool(q3map2, "q3map2", args[:], root); !tool_ok do return nil, false, tool_msg
	}
	bsp_path, path_err := filepath.join({root, bsp_rel}, context.temp_allocator)
	if path_err != .None do return nil, false, fmt.aprintf("bad build folder %s", root)
	data, rerr := os.read_entire_file(bsp_path, context.allocator)
	if rerr != nil do return nil, false, fmt.aprintf("q3map2 did not write %s", bsp_path)
	return data, true, ""
}


// Run bspc -bsp2aas on bsp_rel below root, writing aas_rel. The returned AAS data is owned by
// the caller. On failure message is a short plain error, also owned by the caller.
compile_bspc_aas :: proc(root, bsp_rel, aas_rel: string) -> (aas: []u8, ok: bool, message: string) {
	bspc := find_bspc_bin()
	if bspc == "" do return nil, false, fmt.aprintf("bspc not found in tools/bin (run %s first)", TOOLS_SCRIPT)
	aas_path, path_err := filepath.join({root, aas_rel}, context.temp_allocator)
	if path_err != .None do return nil, false, fmt.aprintf("bad build folder %s", root)
	_ = os.remove(aas_path)
	// Else it goes by the sides it finds drawn: a model's have none, nor has any brush after q3map2 -meta.
	args := [3]string{"-forcesidesvisible", "-bsp2aas", bsp_rel}
	if tool_ok, tool_msg := run_tool(bspc, "bspc", args[:], root); !tool_ok do return nil, false, tool_msg
	data, rerr := os.read_entire_file(aas_path, context.allocator)
	if rerr != nil do return nil, false, fmt.aprintf("bspc did not write %s", aas_rel)
	if len(data) < 4 || string(data[:4]) != "EAAS" {
		delete(data)
		return nil, false, fmt.aprintf("bspc did not write a valid %s", aas_rel)
	}
	return data, true, ""
}
