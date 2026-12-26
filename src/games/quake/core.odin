// SPDX-License-Identifier: GPL-2.0-or-later
// Quake as a game core: the pictures in its levels and .wad files, and its models with their skins.
package quake

import "core:fmt"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"
import "src:games/gamecore"
import "src:levels"
import "src:lib/archive"
import "src:scene"

CORE :: gamecore.Core{
	code = "q1", name = "Quake",
	model_units = Q1_SCALE,
	mark = "id1/pak0.pak",
	open = core_open, close = core_close, list = core_list, sources = core_sources, picture = core_picture, model = core_model,
}

@(private = "file")
MIPTEX_LUMP :: 2

@(private = "file")
Core_Files :: struct {
	using files: gamecore.Files,
	palette:     Palette,
	step_of:     [dynamic]int,       // the entries worth listing, one a step
	seen:        map[string]bool,    // pictures listed already: levels share many
}

// The library lists valid ranges even after a damaged record. Keep the
// mapping for large members and directories with a partial final record.
@(private = "file")
Pak :: struct {
	data:  []u8,
	files: [dynamic][2]int,   // where and how long
}

pak_archive_open :: proc(path: string) -> (a: gamecore.Archive, ok: bool) {
	data, err := virtual.map_file(path, {.Read})
	if err != nil do return {}, false
	if len(data) < 12 || string(data[:4]) != "PACK" {
		virtual.unmap_file(data)
		return {}, false
	}
	pak := new(Pak)
	pak.data = data
	names :: proc(data: rawptr, user: rawptr, add: proc(user: rawptr, name: string, index: int)) {
		p := (^Pak)(data)
		seen := make(map[string]bool, context.temp_allocator)
		at, size := int(read_le32(p.data, 4)), int(read_le32(p.data, 8))
		if at < 0 || size < 0 || at > len(p.data) || size > len(p.data) - at do return
		for i in 0 ..< size / 64 {
			e := p.data[at + i * 64:][:64]
			n := 0
			for n < 56 && e[n] != 0 do n += 1
			pos, length := int(read_le32(e, 56)), int(read_le32(e, 60))
			if n == 0 || pos < 0 || length <= 0 || length > len(p.data) || pos > len(p.data) - length do continue
			// Only the first copy in this PAK wins. A later PAK can override it.
			key := archive.normalize(string(e[:n]), context.temp_allocator)
			if key in seen do continue
			seen[key] = true
			append(&p.files, [2]int{pos, length})
			add(user, string(e[:n]), len(p.files) - 1)
		}
	}
	read :: proc(data: rawptr, index: int) -> (bytes: []u8, ok: bool) {
		p := (^Pak)(data)
		if index < 0 || index >= len(p.files) do return
		f := p.files[index]
		bytes = make([]u8, f[1])
		copy(bytes, p.data[f[0]:][:f[1]])
		return bytes, true
	}
	close :: proc(data: rawptr) {
		p := (^Pak)(data)
		virtual.unmap_file(p.data)
		delete(p.files)
		free(p)
	}
	return {pak, names, read, close}, true
}

@(private = "file")
core_open :: proc(folder: string) -> (files: rawptr, why: string) {
	dir := gamecore.data_folder(folder, "id1", ".pak")
	if dir == "" do return nil, "there is no id1 folder with a .pak in it"
	f := new(Core_Files)
	gamecore.files_add_dir(&f.files, dir, ".pak", pak_archive_open)
	data, ok := gamecore.files_read(&f.files, "gfx/palette.lmp")
	defer delete(data)
	if ok do f.palette, ok = palette_from_lmp(data)
	if !ok {
		core_close(f)
		return nil, "its colours (gfx/palette.lmp) can't be read"
	}
	for e, i in f.entries {
		_, ending := gamecore.split_ending(e.name)
		switch ending {
		case ".bsp", ".wad", ".mdl": append(&f.step_of, i)
		}
	}
	return f, ""
}

@(private = "file")
core_sources :: proc(folder: string) -> []gamecore.Source {
	return gamecore.folder_sources(gamecore.data_folder(folder, "id1", ".pak"), {".pak", ".bsp", ".wad", ".mdl"})
}

@(private = "file")
core_close :: proc(files: rawptr) {
	f := (^Core_Files)(files)
	gamecore.files_destroy(&f.files)
	delete(f.step_of)
	for k in f.seen do delete(k)
	delete(f.seen)
	free(f)
}

// Every picture in a level's or .wad's bytes.
@(private = "file")
each_miptex :: proc(data: []u8, ending: string, user: rawptr, got: proc(user: rawptr, m: Miptex_Info) -> (stop: bool)) {
	if ending == ".bsp" {
		version, lumps, ok := read_bsp_header(data)
		if !ok || version != BSP_VERSION do return
		l := lumps[MIPTEX_LUMP]
		if l.offset < 0 || l.length < 4 || l.offset > len(data) - l.length do return
		lump := data[l.offset:][:l.length]
		for i in 0 ..< clamp(int(read_le32(lump, 0)), 0, l.length / 4) {
			m := miptex_from_lump(lump, i) or_continue
			if got(user, m) do return
		}
		return
	}
	header, ok := read_wad2_header(data)
	if !ok do return
	for i in 0 ..< header.lumps {
		l := read_wad2_lump(data, i) or_continue
		// 'D' in Quake's own files; 'C' is what later tools, and odinray, write
		if (l.kind != 'D' && l.kind != 'C') || l.compression != 0 || l.size < 40 do continue
		b := data[l.offset:][:l.size]
		m := Miptex_Info{name = l.name, width = int(read_le32(b, 16)), height = int(read_le32(b, 20))}
		at := int(read_le32(b, 24))
		if m.width <= 0 || m.height <= 0 || m.width > 4096 || m.height > 4096 || at < 40 || at > len(b) || m.width * m.height > len(b) - at do continue
		m.pixels = b[at:][:m.width * m.height]
		if got(user, m) do return
	}
}

@(private = "file")
core_list :: proc(files: rawptr, step: int, found: gamecore.Found, user: rawptr) -> (done: bool) {
	f := (^Core_Files)(files)
	if step == 0 {   // listed again from the start
		for k in f.seen do delete(k)
		clear(&f.seen)
	}
	if step >= len(f.step_of) do return true
	e := f.entries[f.step_of[step]]
	_, ending := gamecore.split_ending(e.name)
	if ending == ".mdl" {
		found(user, {e.name, .Model})
		return false
	}
	data, ok := gamecore.files_read(&f.files, e.name)
	defer delete(data)
	if !ok do return false
	Look :: struct { f: ^Core_Files, file: string, found: gamecore.Found, user: rawptr }
	look := Look{f, e.name, found, user}
	each_miptex(data, ending, &look, proc(user: rawptr, m: Miptex_Info) -> bool {
		l := (^Look)(user)
		key := fmt.tprintf("%s %d %d", strings.to_lower(m.name, context.temp_allocator), m.width, m.height)
		if key in l.f.seen do return false
		l.f.seen[strings.clone(key)] = true
		l.found(l.user, {fmt.tprintf("%s#%s", l.file, m.name), .Picture})
		return false
	})
	return false
}

palette_rgba :: proc(pixels: []u8, pal: Palette, clear_index := -1) -> []u8 {
	rgba := make([]u8, len(pixels) * 4)
	for p, i in pixels {
		c := pal[p]
		rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = c[0], c[1], c[2], 0 if int(p) == clear_index else 255
	}
	return rgba
}

@(private = "file")
core_picture :: proc(files: rawptr, path: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool) {
	f := (^Core_Files)(files)
	file, part := gamecore.split_part(path)
	data := gamecore.files_read(&f.files, file) or_return
	defer delete(data)
	_, ending := gamecore.split_ending(file)
	if ending == ".mdl" {
		pixels: []u8
		w, h, pixels = mdl_skin(data, strconv.parse_int(part, 10) or_return) or_return
		return w, h, w, h, palette_rgba(pixels, f.palette), true
	}
	Look :: struct { name: string, m: Miptex_Info, ok: bool }
	look := Look{name = part}
	each_miptex(data, ending, &look, proc(user: rawptr, m: Miptex_Info) -> bool {
		l := (^Look)(user)
		if strings.equal_fold(m.name, l.name) do l.m, l.ok = m, true
		return l.ok
	})
	if !look.ok do return
	w, h = look.m.width, look.m.height
	// a name that starts with { is see-through where it uses the last colour
	return w, h, w, h, palette_rgba(look.m.pixels, f.palette, 255 if strings.has_prefix(look.m.name, "{") else -1), true
}

@(private = "file")
core_model :: proc(files: rawptr, path: string, ref: proc(code, path: string) -> string) -> (m: scene.Mesh, ok: bool, why: string) {
	f := (^Core_Files)(files)
	file, part := gamecore.split_part(path)
	data, found := gamecore.files_read(&f.files, file)
	defer delete(data)
	if !found do return {}, false, "it is not in the game's files"
	if strings.has_suffix(file, ".bsp") do return level_model(data, file, ref)
	m, ok, why = read_mdl(data)
	if !ok do return
	skin := strconv.parse_int(part, 10) or_else 0   // "progs/armor.mdl#2": its third skin
	if _, _, _, skinned := mdl_skin(data, skin); skinned do model_picture(&m, 0, ref("q1", fmt.tprintf("%s#%d", file, skin)))
	m.import_scale = 1 / Q1_SCALE
	return
}

// A small level that is a pickup (health and ammo boxes): its walls and their textures.
@(private = "file")
level_model :: proc(data: []u8, file: string, ref: proc(code, path: string) -> string) -> (m: scene.Mesh, ok: bool, why: string) {
	level, read, message := read_bsp_level(data)
	defer levels.destroy_imported_level(&level)
	defer delete(message)
	if !read do return {}, false, fmt.tprintf("%s", message)
	if len(level.models) == 0 || len(level.models[0].faces) == 0 do return {}, false, "there is nothing in it"
	meshes, names, built, wrong := levels.build_imported_meshes(&level)
	defer {
		for n in names do delete(n)
		delete(names)
		delete(meshes)
		delete(wrong)
	}
	if !built do return {}, false, fmt.tprintf("%s", wrong)
	m = meshes[0]
	for &other in meshes[1:] do scene.mesh_destroy(&other)
	delete(m.lightmap)
	m.lightmap = ""
	for g, i in m.groups do model_picture(&m, i, ref("q1", fmt.tprintf("%s#%s", file, g)))
	return m, true, ""
}

// Name a group's picture; name becomes the mesh's.
model_picture :: proc(m: ^scene.Mesh, group: int, name: string) {
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	for len(m.group_texture_paths) < len(m.groups) do append(&m.group_texture_paths, strings.clone(""))
	delete(m.group_images[group])
	delete(m.group_texture_paths[group])
	m.group_images[group], m.group_texture_paths[group] = name, strings.clone(name)
}
