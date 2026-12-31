// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III Arena and OpenArena as game cores: the pictures and .md3 models in their .pk3 files. A
// model's pictures are found as the game finds them: a .skin file, then the shader scripts.
package quake3

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "src:lib/archive"
import "src:games/gamecore"
import "src:games/quake"
import "src:scene"
import "src:texture"

CORE_Q3 :: gamecore.Core{
	code = "q3", name = "Quake III Arena",
	model_units = quake.Q1_SCALE,
	mark = "baseq3/pak0.pk3",
	open = q3_open, close = core_close, list = core_list, sources = q3_sources, picture = core_picture, model = core_model, level_name = core_level_name,
}
CORE_OA :: gamecore.Core{
	code = "oa", name = "OpenArena",
	model_units = quake.Q1_SCALE,
	mark = "baseoa/pak0.pk3",
	open = oa_open, close = core_close, list = core_list, sources = oa_sources, picture = core_picture, model = core_model, level_name = core_level_name,
}

CORE_BOXER :: gamecore.Core{
	code = BOXER.code, name = BOXER.name, model_units = quake.Q1_SCALE,
	mark = "base/boxer-base.pk3",
	open = boxer_open, close = core_close, list = core_list, sources = boxer_sources, picture = core_picture, model = core_model, level_name = core_level_name,
}

@(private = "file")
boxer_open :: proc(folder: string) -> (rawptr, string) {
	if !os.is_file(folder) do return core_open(folder, BOXER.code, BOXER.folder)
	if !archive.is_game(folder) do return nil, "Choose a finished Boxer game or its folder"
	f := new(Core_Files)
	f.code = BOXER.code
	if !gamecore.files_add_archive(&f.files, folder, pk3_archive_open) {
		core_close(f)
		return nil, "Cannot read the game"
	}
	return f, ""
}
@(private = "file")
boxer_sources :: proc(folder: string) -> []gamecore.Source {
	if info, err := os.stat(folder, context.temp_allocator); err == nil && info.type == .Regular {
		out := make([]gamecore.Source, 1, context.temp_allocator)
		out[0] = {folder, info.size, time.to_unix_nanoseconds(info.modification_time)}
		return out
	}
	return core_sources(folder, BOXER.folder)
}

@(private = "file")
Core_Files :: struct {
	using files: gamecore.Files,
	code:        string,
	scripts:     string,              // every scripts/*.shader, one after another; read for the first model
	shaders:     map[string]string,   // a shader's lower-case name to the first picture it draws
	read:        bool,
}

@(private = "file")
q3_open :: proc(folder: string) -> (rawptr, string) { return core_open(folder, "q3", "baseq3") }
@(private = "file")
oa_open :: proc(folder: string) -> (rawptr, string) { return core_open(folder, "oa", "baseoa") }

@(private = "file")
core_open :: proc(folder, code, sub: string) -> (files: rawptr, why: string) {
	dir := gamecore.data_folder(folder, sub, ".pk3")
	if dir == "" do return nil, strings.concatenate({"there is no ", sub, " folder with a .pk3 in it"}, context.temp_allocator)
	f := new(Core_Files)
	f.code = code
	gamecore.files_add_dir(&f.files, dir, ".pk3", pk3_archive_open)
	return f, ""
}

@(private = "file")
q3_sources :: proc(folder: string) -> []gamecore.Source { return core_sources(folder, "baseq3") }
@(private = "file")
oa_sources :: proc(folder: string) -> []gamecore.Source { return core_sources(folder, "baseoa") }

@(private = "file")
core_sources :: proc(folder, sub: string) -> []gamecore.Source {
	return gamecore.folder_sources(gamecore.data_folder(folder, sub, ".pk3"), {".pk3", ".tga", ".jpg", ".jpeg", ".png", ".md3"})
}

@(private = "file")
core_close :: proc(files: rawptr) {
	f := (^Core_Files)(files)
	gamecore.files_destroy(&f.files)
	delete(f.scripts)
	for k, v in f.shaders {
		delete(k)
		delete(v)
	}
	delete(f.shaders)
	free(f)
}

@(private = "file")
pk3_archive_open :: proc(path: string) -> (a: gamecore.Archive, ok: bool) {
	idx := zip_index_open(path) or_return
	if idx.fallback != "" {
		zip_index_destroy(idx)
		return {}, false
	}
	names :: proc(data: rawptr, user: rawptr, add: proc(user: rawptr, name: string, index: int)) {
		for e, i in (^Zip_Index)(data).source.entries do if zip_visible(e) do add(user, e.name, i)
	}
	read :: proc(data: rawptr, index: int) -> (bytes: []u8, ok: bool) {
		idx := (^Zip_Index)(data)
		return zip_read(idx, index)
	}
	close :: proc(data: rawptr) { zip_index_destroy((^Zip_Index)(data)) }
	return {idx, names, read, close}, true
}

@(private = "file")
core_list :: proc(files: rawptr, step: int, found: gamecore.Found, user: rawptr) -> (done: bool) {
	for e in (^Core_Files)(files).entries {
		_, ending := gamecore.split_ending(e.name)
		switch ending {
		case ".tga", ".jpg", ".jpeg", ".png": found(user, {e.name, .Picture})
		case ".md3": found(user, {e.name, .Model})
		}
	}
	return true
}

@(private = "file")
core_picture :: proc(files: rawptr, path: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool) {
	data := gamecore.files_read(&(^Core_Files)(files).files, path) or_return
	defer delete(data)
	w, h, rgba = texture.decode_image(data, path) or_return
	return w, h, w, h, rgba, true
}

@(private = "file")
core_level_name :: proc(files: rawptr, path: string) -> string {
	return "" if strings.contains_any(path, " \t\"") else path   // a shader script has no quotes
}

// The picture file a name stands for, whatever ending it was given; "" for none.
@(private = "file")
image_file :: proc(f: ^Core_Files, name: string) -> string {
	stem, _ := gamecore.split_ending(name)
	for ending in ([4]string{".tga", ".jpg", ".jpeg", ".png"}) {
		full := strings.to_lower(strings.concatenate({stem, ending}, context.temp_allocator), context.temp_allocator)
		if gamecore.files_has(&f.files, full) do return full
	}
	return ""
}

@(private = "file")
read_scripts :: proc(f: ^Core_Files) {
	if f.read do return
	f.read = true
	all := strings.builder_make()
	for e in f.entries {
		if !strings.has_prefix(e.name, "scripts/") || !strings.has_suffix(e.name, ".shader") do continue
		data, ok := gamecore.files_read(&f.files, e.name)
		defer delete(data)
		if !ok do continue
		strings.write_string(&all, string(data))
		strings.write_byte(&all, '\n')
	}
	f.scripts = strings.to_string(all)
	quake.shader_pictures(f.scripts, &f.shaders)
}

// The shader a model's .skin file gives a part of it, or what the model itself names.
@(private = "file")
skin_shader :: proc(f: ^Core_Files, path, group, own: string) -> string {
	stem, _ := gamecore.split_ending(path)
	for ending in ([2]string{".skin", "_default.skin"}) {
		data, ok := gamecore.files_read(&f.files, strings.concatenate({stem, ending}, context.temp_allocator))
		defer delete(data)
		if !ok do continue
		rest := string(data)
		for line in strings.split_lines_iterator(&rest) {
			comma := strings.index_byte(line, ',')
			if comma < 0 || !strings.equal_fold(strings.trim_space(line[:comma]), group) do continue
			if shader := strings.trim_space(line[comma + 1:]); shader != "" do return strings.clone(shader, context.temp_allocator)
		}
		return own
	}
	return own
}

// An .md3 in a package, dressed from the package's own skins, shaders and pictures. why lists what can be read, when it
// isn't there.
read_pk3_model :: proc(package_path, entry: string) -> (m: scene.Mesh, ok: bool, why: string) {
	f := new(Core_Files)
	defer core_close(f)
	if !gamecore.files_add_archive(&f.files, package_path, pk3_archive_open) do return {}, false, fmt.tprintf("could not read the package %s", package_path)
	name, _ := strings.replace_all(entry, "\\", "/", context.temp_allocator)
	_, ending := gamecore.split_ending(strings.to_lower(name, context.temp_allocator))
	if ending != ".md3" || !gamecore.files_has(&f.files, name) {
		SHOWN :: 8
		list := make([dynamic]string, context.temp_allocator)
		for e in f.entries do if strings.has_suffix(e.name, ".md3") || strings.has_suffix(e.name, ".bsp") do append(&list, e.name)
		more := fmt.tprintf(" and %d more", len(list) - SHOWN) if len(list) > SHOWN else ""
		return {}, false, fmt.tprintf("from a .pk3 come models (.md3) and levels (.bsp), and %s is none in it; it has %s%s", entry,
			strings.join(list[:min(len(list), SHOWN)], ", ", context.temp_allocator) if len(list) > 0 else "neither", more)
	}
	m, ok, why = core_model(f, name, proc(code, path: string) -> string { return strings.clone(path) })
	if !ok do return
	warnings := strings.builder_make(context.temp_allocator)
	for file, g in m.group_images {
		if file == "" {
			shader := m.group_shaders[g]
			key := strings.to_lower(skin_shader(f, name, m.groups[g], shader), context.temp_allocator)
			stem, _ := gamecore.split_ending(key)
			image := f.shaders[key] or_else (f.shaders[stem] or_else key)
			if image == "" do continue
			if len(strings.to_string(warnings)) > 0 do strings.write_byte(&warnings, '\n')
			fmt.sbprintf(&warnings, "Surface %s keeps shader %s. No preview in %s. Tried scripts/*.shader, %s and %s (.tga, .jpg, .jpeg, .png)", m.groups[g], shader, package_path, image, key)
			continue
		}
		data, read := gamecore.files_read(&f.files, file)
		defer delete(data)
		_, kind := gamecore.split_ending(file)
		quake.model_picture(&m, g, q3_data_uri(data, q3_mime_for_ext(kind)) if read else strings.clone(""))
	}
	why = strings.to_string(warnings)
	m.version += 1
	return
}

@(private = "file")
core_model :: proc(files: rawptr, path: string, ref: proc(code, path: string) -> string) -> (m: scene.Mesh, ok: bool, why: string) {
	f := (^Core_Files)(files)
	data, found := gamecore.files_read(&f.files, path)
	defer delete(data)
	if !found do return {}, false, "it is not in the game's files"
	m, ok, why = quake.read_md3(data)
	if !ok do return
	// Boxer toy and weapon parts sample the same atlas, regardless of the
	// surface shader (the surface name selects the material).
	dir := path[:strings.last_index_byte(path, '/')+1]
	base := fmt.tprintf("%sbase.tga", dir)
	shared := gamecore.files_has(&f.files, base) &&
	          (gamecore.files_has(&f.files, fmt.tprintf("%stoy.json5", dir)) ||
	           gamecore.files_has(&f.files, fmt.tprintf("%sweapon.json5", dir)))
	if !shared do read_scripts(f)
	for len(m.group_alpha_cutoff) < len(m.groups) do append(&m.group_alpha_cutoff, 0)
	for len(m.group_alpha_invert) < len(m.groups) do append(&m.group_alpha_invert, false)
	for group, g in m.groups {
		if shared {
			quake.model_picture(&m, g, ref(f.code, base))
			continue
		}
		shader := strings.to_lower(skin_shader(f, path, group, m.group_images[g]), context.temp_allocator)
		stem, _ := gamecore.split_ending(shader)
		image := f.shaders[shader] or_else (f.shaders[stem] or_else shader)
		file := image_file(f, image)
		if file == "" do file = image_file(f, shader)
		quake.model_picture(&m, g, ref(f.code, file) if file != "" else strings.clone(""))
		m.group_alpha_cutoff[g], m.group_alpha_invert[g] = quake.alpha_cutoff(quake.shader_lookup(f.scripts, shader, stem))
	}
	m.import_scale = 1 / quake.Q1_SCALE
	return
}
