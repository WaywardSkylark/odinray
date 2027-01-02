// SPDX-License-Identifier: GPL-2.0-or-later
// A .sculta script, made into a model by the outside program sculta (https://github.com/wrong-nebula/sculta), which
// whoever wants it installs. Its .glb comes in metres with Y up, whatever units the script counts in.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:scene"

@(private)
SCULTA_MISSING :: "it takes the program sculta (https://github.com/wrong-nebula/sculta): put it in tools/bin beside odinray, or on the PATH"

// As import_model. tool: another program than the one that is found.
import_sculta :: proc(s: ^scene.Scene, history: ^scene.History, path: string, tool := "") -> (scene.Node_ID, string) {
	tool := tool
	if tool == "" do tool = quake.find_tool_bin("sculta")
	if tool == "" do tool, _ = find_on_path("sculta")
	if tool == "" do return 0, SCULTA_MISSING
	full, full_err := filepath.abs(path, context.temp_allocator)
	if full_err != nil || !os.is_file(full) do return 0, "there is no such file"
	made, made_err := os.make_directory_temp("", "odinray-sculta-*", context.temp_allocator)
	if made_err != nil do return 0, "no temp folder could be made"
	model, _ := filepath.join({made, fmt.tprintf("%s.glb", filepath.short_stem(full))}, context.temp_allocator)   // the name is the thing's
	defer {
		os.remove(model)
		os.remove(made)
	}
	folder := filepath.dir(full)
	// It starts in the script's folder, which is all it may read.
	ok, message := quake.run_tool(tool, "sculta", {"eval", "--strict", "--scene", "--fs-root", folder, "--out", model, full}, folder)
	defer delete(message)
	if !ok do return 0, strings.clone(message, context.temp_allocator)
	return import_gltf(s, history, model)
}
