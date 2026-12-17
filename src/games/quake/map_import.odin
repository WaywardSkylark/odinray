// SPDX-License-Identifier: GPL-2.0-or-later
// Import id Tech .map files as plain imported levels with meshes, player starts and lights.
package quake

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:levels"
import "src:scene"

@(private)
map_import_summary :: proc(doc: ^Map_Document) -> string {
	unique: [dynamic]string
	unique.allocator = context.temp_allocator
	seen := make(map[string]bool, context.temp_allocator)
	for class in doc.ignored {
		if class == "" do continue
		if _, has := seen[class]; has do continue
		seen[class] = true
		append(&unique, class)
	}
	has_skipped := doc.skipped_patches > 0 || doc.skipped_brush_primitives > 0
	if !has_skipped && len(unique) == 0 do return ""
	b := strings.builder_make(context.allocator)
	if has_skipped {
		strings.write_string(&b, "skipped ")
		wrote := false
		if doc.skipped_patches > 0 {
			word := "patch" if doc.skipped_patches == 1 else "patches"
			fmt.sbprintf(&b, "%d %s", doc.skipped_patches, word)
			wrote = true
		}
		if doc.skipped_brush_primitives > 0 {
			if wrote do strings.write_string(&b, ", ")
			word := "brush primitive" if doc.skipped_brush_primitives == 1 else "brush primitives"
			fmt.sbprintf(&b, "%d %s", doc.skipped_brush_primitives, word)
		}
	}
	if len(unique) > 0 {
		if has_skipped do strings.write_string(&b, "; ")
		strings.write_string(&b, "ignored entities: ")
		for class, i in unique {
			if i > 0 do strings.write_string(&b, ", ")
			strings.write_string(&b, class)
		}
	}
	return strings.to_string(b)
}

// Read .map text into game-agnostic imported-level data. game_dir enables texture lookup;
// map_dir is where relative worldspawn "wad" libraries live. On success summary is an owned
// string ("" when nothing was skipped or ignored). On failure message is an owned plain error.
read_map_level :: proc(data: []u8, map_dir: string = "", game_dir: string = "") -> (out: levels.Imported_Level, summary: string, ok: bool, message: string) {
	doc, pok, pmsg := map_parse_text(string(data))
	if !pok do return out, "", false, pmsg
	resolver: Map_Texture_Resolver
	map_texture_resolver_init(&resolver, map_dir, game_dir, doc.wad_libs[:])
	defer map_texture_resolver_destroy(&resolver)
	map_build_models(&out, &doc, &resolver)
	append(&out.spawns, ..doc.spawns[:])
	append(&out.items, ..doc.items[:])
	append(&out.lights, ..doc.lights[:])
	summary = map_import_summary(&doc)
	return out, summary, true, ""
}

// Read a .map file and return its imported-level data. On success summary is owned by caller.
load_map_level :: proc(path: string, game_dir: string = "") -> (out: levels.Imported_Level, summary: string, ok: bool, message: string) {
	if path == "" do return out, "", false, fmt.aprintf("no map file was given")
	abs := map_abs_path(path)
	data, rerr := os.read_entire_file(abs, context.allocator)
	if rerr != nil {
		if data != nil do delete(data)
		return out, "", false, fmt.aprintf("could not read the map file %s", path)
	}
	defer delete(data)
	return read_map_level(data, filepath.dir(abs), game_dir)
}

// Add a .map file to the scene through levels.add_imported_level. Returns the first new node and,
// on success, an owned summary message ("" when nothing was skipped or ignored).
import_map_scene :: proc(s: ^scene.Scene, history: ^scene.History, path, game_dir: string) -> (node: scene.Node_ID, ok: bool, message: string) {
	imp, summary, rok, rmsg := load_map_level(path, game_dir)
	if !rok do return 0, false, rmsg
	defer levels.destroy_imported_level(&imp)
	res, aok, amsg := levels.add_imported_level(s, history, &imp)
	defer levels.destroy_import_result(&res)
	if !aok {
		delete(summary)
		return 0, false, amsg if amsg != "" else fmt.aprintf("could not import map")
	}
	if len(res.nodes) > 0 do return res.nodes[0], true, summary
	if len(res.spawns) > 0 do return res.spawns[0], true, summary
	delete(summary)
	return 0, false, fmt.aprintf("the map has no brushes, player starts, items or lights")
}
