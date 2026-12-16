// SPDX-License-Identifier: GPL-2.0-or-later
// Resolve .map texture names: loose TGA/JPG/PNG, Quake II WAL, then Quake 1 WAD2 miptex.
package quake

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "src:texture"

@(private)
Map_Wad :: struct {
	path:   string,
	data:   []u8,
	loaded: bool,
}

@(private)
Map_Texture_Resolver :: struct {
	enabled:   bool,
	game_dir:  string,
	map_dir:   string,
	roots:     [dynamic]string,
	wads:      [dynamic]Map_Wad,
	wal:       Wal_Texture_Finder,
	q1_pal:    Palette,
	q1_loaded: bool,
}

// Absolute path with native separators for a local file or folder; temp memory.
map_abs_path :: proc(path: string) -> string {
	if path == "" do return path
	native, nerr := os.replace_path_separators(path, rune(filepath.SEPARATOR), context.temp_allocator)
	norm := native if nerr == nil else path
	abs, aerr := filepath.abs(norm, context.temp_allocator)
	return abs if aerr == nil else norm
}

@(private)
map_tex_add_root :: proc(r: ^Map_Texture_Resolver, dir: string) {
	if dir == "" do return
	abs := map_abs_path(dir)
	if !os.is_dir(abs) do return
	for root in r.roots do if root == abs do return
	append(&r.roots, strings.clone(abs, context.temp_allocator))
}

@(private)
map_tex_add_wad :: proc(r: ^Map_Texture_Resolver, path: string) {
	if path == "" || !os.exists(path) || os.is_dir(path) do return
	abs := map_abs_path(path)
	for w in r.wads do if w.path == abs do return
	append(&r.wads, Map_Wad{path = strings.clone(abs, context.temp_allocator)})
}

@(private)
map_tex_scan_wads :: proc(r: ^Map_Texture_Resolver, dir: string) {
	if dir == "" || !os.is_dir(dir) do return
	entries, derr := os.read_all_directory_by_path(dir, context.temp_allocator)
	if derr != nil do return
	defer os.file_info_slice_delete(entries, context.temp_allocator)
	paths: [dynamic]string
	paths.allocator = context.temp_allocator
	for e in entries {
		if e.type == .Directory do continue
		if strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".wad") do append(&paths, e.fullpath)
	}
	slice.sort(paths[:])
	for p in paths do map_tex_add_wad(r, p)
}

@(private)
map_pcx_palette :: proc(data: []u8) -> (pal: Palette, ok: bool) {
	if len(data) < 128 + 768 do return
	if data[0] != 0x0A || data[2] != 1 || data[3] != 8 || data[65] != 1 do return
	start := len(data) - 768
	for i in 0 ..< 768 do pal[i / 3][i % 3] = data[start + i]
	return pal, true
}

@(private)
map_q2_palette :: proc(game_dir: string) -> Palette {
	if game_dir == "" do return fallback_palette()
	candidates: [dynamic]string
	candidates.allocator = context.temp_allocator
	add :: proc(dst: ^[dynamic]string, parts: []string) {
		if joined, err := filepath.join(parts, context.temp_allocator); err == .None do append(dst, joined)
	}
	add(&candidates, []string{game_dir, "baseq2", "pak0.pak"})
	add(&candidates, []string{game_dir, "baseq2", "PAK0.PAK"})
	add(&candidates, []string{game_dir, "baseq2", "pics", "colormap.pcx"})
	add(&candidates, []string{game_dir, "pics", "colormap.pcx"})
	add(&candidates, []string{game_dir, "pak0.pak"})
	add(&candidates, []string{game_dir, "PAK0.PAK"})
	for path in candidates {
		if !os.exists(path) || os.is_dir(path) do continue
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil do continue
		if len(data) >= 12 && string(data[:4]) == "PACK" {
			if entry, eok := read_pak_entry(data, "pics/colormap.pcx"); eok {
				if p, pok := map_pcx_palette(entry); pok do return p
			}
		} else if p, pok := map_pcx_palette(data); pok {
			return p
		}
	}
	return fallback_palette()
}

@(private)
map_texture_resolver_init :: proc(r: ^Map_Texture_Resolver, map_dir, game_dir: string, libs: []string) {
	r.roots.allocator = context.temp_allocator
	r.wads.allocator = context.temp_allocator
	trimmed := strings.trim_space(game_dir)
	r.enabled = trimmed != ""
	if !r.enabled do return
	r.map_dir = map_dir
	r.game_dir = map_abs_path(trimmed)
	map_tex_add_root(r, map_dir)
	map_tex_add_root(r, r.game_dir)
	for sub in ([4]string{"id1", "baseq2", "baseq3", "baseoa"}) {
		if joined, err := filepath.join({r.game_dir, sub}, context.temp_allocator); err == .None do map_tex_add_root(r, joined)
	}
	for lib in libs {
		for part in strings.split(lib, ";", context.temp_allocator) {
			token := strings.trim_space(part)
			if len(token) >= 2 && (token[0] == '"' || token[0] == '\'') && token[len(token) - 1] == token[0] {
				token = strings.trim_space(token[1 : len(token) - 1])
			}
			if token == "" do continue
			norm, nerr := os.replace_path_separators(token, rune(filepath.SEPARATOR), context.temp_allocator)
			if nerr != nil do norm = token
			if filepath.is_abs(norm) {
				map_tex_add_wad(r, norm)
				continue
			}
			for root in r.roots {
				if joined, err := filepath.join({root, norm}, context.temp_allocator); err == .None do map_tex_add_wad(r, joined)
			}
		}
	}
	id1_dir := ""
	if joined, err := filepath.join({r.game_dir, "id1"}, context.temp_allocator); err == .None do id1_dir = joined
	map_tex_scan_wads(r, id1_dir)
	map_tex_scan_wads(r, r.game_dir)
	r.wal.dir = r.game_dir
	r.wal.palette = map_q2_palette(r.game_dir)
}

@(private)
map_texture_resolver_destroy :: proc(r: ^Map_Texture_Resolver) {
	wal_finder_destroy(&r.wal)
	for w in r.wads do if w.data != nil do delete(w.data)
	r^ = {}
}

@(private)
map_wad_find :: proc(r: ^Map_Texture_Resolver, lookup: string) -> (width, height: int, uri: string) {
	if len(r.wads) == 0 do return
	base := lookup
	if idx := strings.last_index_any(base, `/\`); idx >= 0 do base = base[idx + 1:]
	for &w in r.wads {
		if !w.loaded {
			w.loaded = true
			data, err := os.read_entire_file(w.path, context.allocator)
			if err == nil { w.data = data } else if data != nil { delete(data) }
		}
		if w.data == nil do continue
		header, hok := read_wad2_header(w.data)
		if !hok do continue
		for index in 0 ..< header.lumps {
			lump, lok := read_wad2_lump(w.data, index)
			if !lok || lump.kind != 0x43 || lump.compression != 0 || lump.name == "" || lump.size < 40 do continue
			if !strings.equal_fold(lump.name, lookup) && !(base != "" && strings.equal_fold(lump.name, base)) do continue
			buf := make([]u8, 8 + lump.size, context.temp_allocator)
			write_le32(buf, 0, 1)
			write_le32(buf, 4, 8)
			copy(buf[8:], w.data[lump.offset : lump.offset + lump.size])
			m, mok := miptex_from_lump(buf, 0)
			if !mok do continue
			uri = bsp_decode_texture(m, r.q1_pal)
			if uri == "" do continue
			return m.width, m.height, uri
		}
	}
	return 0, 0, ""
}

// Resolve one .map texture name. Returns dimensions for UV normalization (64 fallback) and an
// owned image path or data URI ("" when nothing was found).
@(private)
map_texture_resolve :: proc(r: ^Map_Texture_Resolver, name: string) -> (width, height: int, image_path: string) {
	if !r.enabled do return 64, 64, ""
	lookup := strings.trim_space(name)
	if lookup == "" do return 64, 64, ""
	if norm, nerr := os.replace_path_separators(lookup, '/', context.temp_allocator); nerr == nil do lookup = norm
	for len(lookup) > 0 && lookup[0] == '/' do lookup = lookup[1:]
	if lookup == "" do return 64, 64, ""

	variants: [dynamic]string
	variants.allocator = context.temp_allocator
	append(&variants, lookup)
	if strings.has_prefix(strings.to_lower(lookup, context.temp_allocator), "textures/") {
		if rest := lookup[len("textures/"):]; rest != "" do append(&variants, rest)
	} else {
		append(&variants, strings.concatenate({"textures/", lookup}, context.temp_allocator))
	}
	if path := find_image_file(r.roots[:], variants[:]); path != "" {
		if tex, tok, _ := texture.texture_load(path); tok && tex != nil do return tex.width, tex.height, path
		delete(path)
	}
	if w, h, uri := wal_finder_find(&r.wal, lookup); w > 0 && h > 0 do return w, h, uri
	if !r.q1_loaded {
		r.q1_loaded = true
		r.q1_pal = palette_for_dir(r.game_dir)
	}
	if w, h, uri := map_wad_find(r, lookup); w > 0 && h > 0 do return w, h, uri
	return 64, 64, ""
}
