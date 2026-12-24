// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II as a game core: its .wal textures, .pcx pictures and .md2 models with their skins.
package quake2

import "core:strings"
import "src:games/gamecore"
import "src:games/quake"
import "src:scene"
import "src:texture"

CORE :: gamecore.Core{
	code = "q2", name = "Quake II",
	model_units = quake.Q1_SCALE,
	mark = "baseq2/pak0.pak",
	open = core_open, close = core_close, list = core_list, sources = core_sources, picture = core_picture, model = core_model, level_name = core_level_name,
}

@(private = "file")
Core_Files :: struct {
	using files: gamecore.Files,
	palette:     quake.Palette,
}

@(private = "file")
core_open :: proc(folder: string) -> (files: rawptr, why: string) {
	dir := gamecore.data_folder(folder, "baseq2", ".pak")
	if dir == "" do return nil, "there is no baseq2 folder with a .pak in it"
	f := new(Core_Files)
	gamecore.files_add_dir(&f.files, dir, ".pak", quake.pak_archive_open)
	data, ok := gamecore.files_read(&f.files, "pics/colormap.pcx")
	defer delete(data)
	if ok do f.palette, ok = palette_from_pcx(data)
	if !ok {
		core_close(f)
		return nil, "its colours (pics/colormap.pcx) can't be read"
	}
	return f, ""
}

@(private = "file")
core_sources :: proc(folder: string) -> []gamecore.Source {
	return gamecore.folder_sources(gamecore.data_folder(folder, "baseq2", ".pak"), {".pak", ".wal", ".pcx", ".tga", ".jpg", ".png", ".md2"})
}

@(private = "file")
core_close :: proc(files: rawptr) {
	f := (^Core_Files)(files)
	gamecore.files_destroy(&f.files)
	free(f)
}

@(private = "file")
core_list :: proc(files: rawptr, step: int, found: gamecore.Found, user: rawptr) -> (done: bool) {
	for e in (^Core_Files)(files).entries {
		_, ending := gamecore.split_ending(e.name)
		switch ending {
		case ".wal", ".pcx", ".tga", ".jpg", ".png": found(user, {e.name, .Picture})
		case ".md2": found(user, {e.name, .Model})
		}
	}
	return true
}

@(private = "file")
core_picture :: proc(files: rawptr, path: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool) {
	f := (^Core_Files)(files)
	data := gamecore.files_read(&f.files, path) or_return
	defer delete(data)
	_, ending := gamecore.split_ending(path)
	switch ending {
	case ".wal":
		header := read_wal_header(data) or_return
		pixels := read_wal_mip(data, 0) or_return
		w, h, rgba = header.width, header.height, quake.palette_rgba(pixels, f.palette)
	case ".pcx":
		pixels: []u8
		w, h, pixels = pcx_pixels(data) or_return
		defer delete(pixels)
		pal := palette_from_pcx(data) or_return
		rgba = quake.palette_rgba(pixels, pal, 255)   // its last colour is see-through in the game
	case:
		w, h, rgba = texture.decode_image(data, path) or_return
	}
	return w, h, w, h, rgba, true
}

@(private = "file")
core_level_name :: proc(files: rawptr, path: string) -> string {
	stem, ending := gamecore.split_ending(path)
	if ending != ".wal" || !strings.has_prefix(stem, "textures/") do return ""
	return stem[len("textures/"):]
}

// An 8-bit PCX picture's palette numbers, row by row; the caller owns them.
pcx_pixels :: proc(data: []u8) -> (w, h: int, pixels: []u8, ok: bool) {
	if _, is_pcx := palette_from_pcx(data); !is_pcx do return
	word :: proc(b: []u8, at: int) -> int { return int(b[at]) | int(b[at + 1]) << 8 }
	w, h = word(data, 8) - word(data, 4) + 1, word(data, 10) - word(data, 6) + 1
	row := word(data, 66)   // bytes a row is stored in, padding and all
	if w <= 0 || h <= 0 || w > 4096 || h > 4096 || row < w do return
	pixels = make([]u8, w * h)
	at, end := 128, len(data) - 768
	for y in 0 ..< h {
		for x := 0; x < row; {
			if at >= end {
				delete(pixels)
				return 0, 0, nil, false
			}
			v, run := data[at], 1
			at += 1
			if v >= 0xC0 {   // a run: how many, then the value
				run = int(v & 0x3F)
				if at >= end do continue   // ends above
				v = data[at]
				at += 1
			}
			for _ in 0 ..< run {
				if x < w do pixels[y * w + x] = v
				x += 1
			}
		}
	}
	return w, h, pixels, true
}

@(private = "file")
core_model :: proc(files: rawptr, path: string, ref: proc(code, path: string) -> string) -> (m: scene.Mesh, ok: bool, why: string) {
	f := (^Core_Files)(files)
	data, found := gamecore.files_read(&f.files, path)
	defer delete(data)
	if !found do return {}, false, "it is not in the game's files"
	m, ok, why = quake.read_md2(data)
	if !ok do return
	skin := m.group_images[0] if len(m.group_images) > 0 else ""
	if skin == "" || !gamecore.files_has(&f.files, skin) {
		// a player names no skin: the first beside it stands in (one ending in _i is its small face)
		skin = ""
		dir := path[:strings.last_index_byte(path, '/') + 1]
		for e in f.entries {
			if !strings.has_prefix(e.name, strings.to_lower(dir, context.temp_allocator)) || strings.index_byte(e.name[len(dir):], '/') >= 0 do continue
			stem, ending := gamecore.split_ending(e.name)
			if ending != ".pcx" || strings.has_suffix(stem, "_i") || (skin != "" && skin < e.name) do continue
			skin = e.name
		}
	}
	quake.model_picture(&m, 0, ref("q2", skin) if skin != "" else strings.clone(""))
	m.import_scale = 1 / quake.Q1_SCALE
	return
}

