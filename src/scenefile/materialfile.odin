// SPDX-License-Identifier: GPL-2.0-or-later
// A material as a file of its own (.odinmat), to use in other scenes: the lines a scene file has
// for it, under a header of their own. Its pictures are named by their files, beside it if they
// are there (paint_save_scene writes painted ones first, given a scene with only the material).
package scenefile

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "src:lib/savefile"
import "src:scene"

MATERIAL_EXT :: ".odinmat"
MATERIAL_HEADER :: "odinray material "
MATERIAL_VERSION :: 1

save_material :: proc(path: string, m: scene.Material) -> bool {
	b := strings.builder_make(context.temp_allocator)
	w := Writer{b = &b}
	w.base, _ = filepath.abs(filepath.dir(path), context.temp_allocator)
	wstr(w, fmt.tprintf("%s%d", MATERIAL_HEADER, MATERIAL_VERSION))
	wline(w)
	write_materials(w, {m})
	return savefile.write(path, transmute([]u8)strings.to_string(b)) == nil
}

// The message says what is wrong, in temp memory; "" when it was read.
load_material :: proc(path: string) -> (m: scene.Material, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return {}, false, fmt.tprintf("cannot read %s: %v", path, err)
	tmp: scene.Scene
	tmp.materials = make([dynamic]scene.Material, 0, 1, context.temp_allocator)
	r := Reader{base = filepath.dir(path)}   // as scenes do, so a picture both use is one picture
	defer delete(r.err)
	headed := false
	text := string(data)
	for raw in strings.split_lines_iterator(&text) {
		r.line += 1
		line := strings.trim_space(raw)
		if line == "" || line[0] == '#' do continue
		if !headed {
			version, is_number := strconv.parse_int(strings.trim_prefix(line, MATERIAL_HEADER), 10)
			if !strings.has_prefix(line, MATERIAL_HEADER) || !is_number do return {}, false, "this is not an odinray material file"
			if version < 1 || version > MATERIAL_VERSION do return {}, false, "a newer odinray made this material file"
			headed = true
			continue
		}
		r.fields = strings.fields(line, context.temp_allocator)
		r.rest = line
		switch r.fields[0] {
		case "material":
			if len(tmp.materials) > 0 do fail(&r, "more than one material")
			else do read_material(&r, &tmp)
		case "pattern": read_pattern(&r, &tmp)
		case "graph":   read_graph(&r, &tmp)
		case:           fail(&r, fmt.tprintf("unknown line \"%s\"", r.fields[0]))
		}
		if r.err != "" do return {}, false, strings.clone(r.err, context.temp_allocator)
	}
	if len(tmp.materials) == 0 do return {}, false, "the file has no material in it"
	return tmp.materials[0], true, ""
}
