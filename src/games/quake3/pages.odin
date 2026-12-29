// SPDX-License-Identifier: GPL-2.0-or-later
package quake3

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:lib/material/q3shader"

@(private)
page_name :: proc(stem: string, n: int) -> string {
	return fmt.tprintf("maps/%s/lm_%04d.tga", stem, n)
}

// An external picture bypasses the engine's conversion of the two extra
// lightmap bits. Apply the same gain and hue-preserving clamp here.
@(private = "file")
page_gain :: proc(pixels: []u8) {
	for i := 0; i < len(pixels); i += 3 {
		p := pixels[i:][:3]
		scale := max(255, 4 * int(max(p[0], p[1], p[2])))
		for &v in p do v = u8(int(v) * 4 * 255 / scale)
	}
}

// q3map2 -external keeps the page number on the draw surface even though
// the lightmap lump is empty. Give each (shader, page) pair its own shader.
// Leave the brush shaders, light grid and every surface's UVs in place.
bind_pages :: proc(data: ^[]u8, stem, script: string) -> (text: string, count: int, why: string) {
	b := data^
	version, lumps, ok := read_bsp_header(b)
	if !ok || version != BSP_VERSION || lumps[1].length % 72 != 0 || lumps[13].length % 104 != 0 {
		return "", 0, fmt.aprintf("bad BSP for external light")
	}
	for l in lumps do if l.offset < 0 || l.length < 0 || l.offset + l.length > len(b) do return "", 0, fmt.aprintf("a BSP lump is outside the file")
	names := b[lumps[1].offset:][:lumps[1].length]
	faces := b[lumps[13].offset:][:lumps[13].length]
	lib: q3shader.Library
	defer q3shader.destroy(&lib)
	q3shader.add(&lib, script)
	if q3shader.index_files(&lib) != 0 do return "", 0, fmt.aprintf("could not read the level's shaders")
	out := strings.builder_make(context.temp_allocator)
	strings.write_string(&out, script)
	ids := make(map[[2]int]int, context.temp_allocator)
	extra := make([dynamic]u8, context.temp_allocator)
	for i := 0; i < len(faces); i += 104 {
		page := int(i32(quake.read_le32(faces, i+28)))
		if page < 0 do continue
		shader := int(quake.read_le32(faces, i))
		if shader >= len(names)/72 || page >= 10000 do return "", 0, fmt.aprintf("bad shader or page on surface %d", i/104)
		count = max(count, page+1)
		pair := [2]int{shader, page}
		id, found := ids[pair]
		if !found {
			record := names[shader*72:][:72]
			name := strings.trim_right(string(record[:64]), "\x00")
			body, known := q3shader.lookup(&lib, name)
			if !known do return "", 0, fmt.aprintf("no shader for lightmapped surface %s", name)
			if !strings.contains(body, "$lightmap") {
				quake.write_le32(faces, i+28, 0xfffffffd)
				continue
			}
			variant := fmt.tprintf("%s_p%d", name, page)
			if len(variant) > 63 do return "", 0, fmt.aprintf("shader name too long: %s", variant)
			stage := fmt.tprintf("%s\n  tcGen lightmap", page_name(stem, page))
			def, _ := strings.replace_all(body, "$lightmap", stage, context.temp_allocator)
			fmt.sbprintf(&out, "\n%s\n%s\n", variant, def)
			id = (len(names)+len(extra))/72
			ids[pair] = id
			entry: [72]u8
			copy(entry[:64], variant)
			copy(entry[64:], record[64:])
			append(&extra, ..entry[:])
		}
		quake.write_le32(faces, i, u32(id))
		quake.write_le32(faces, i+28, 0xfffffffd) // no internal page (LIGHTMAP_BY_VERTEX)
	}
	if len(extra) > 0 {
		// Grow just the shader lump, shifting the later lumps by a multiple of four.
		at := lumps[1].offset + len(names)
		grown := make([]u8, len(b)+len(extra))
		copy(grown, b[:at])
		copy(grown[at:], extra[:])
		copy(grown[at+len(extra):], b[at:])
		quake.write_le32(grown, 8+8+4, u32(len(names)+len(extra)))
		for l, i in lumps do if l.offset >= at do quake.write_le32(grown, 8+i*8, u32(l.offset+len(extra)))
		delete(b)
		data^ = grown
	}
	return strings.to_string(out), count, ""
}

// Read just the fresh compiler output. A previous export may have had more pages.
@(private)
external_pages :: proc(data: ^[]u8, stage, folder, stem, dir: string, baker: levels.Lightmap_Baker, entries: ^[dynamic]Zip_Entry) -> string {
	for n := 0; n < 10000; n += 1 {
		name := page_name(stem, n)
		path, _ := filepath.join({stage, name}, context.temp_allocator)
		if !os.exists(path) do break
		tga, read := read_file_temp(path)
		if !read || !page_format(tga) {
			return fmt.aprintf("expected a 1024 by 1024 light picture in %s", name)
		}
		// Only compiler texels need the shift. The baker writes full sRGB.
		page_gain(tga[18:])
		if baker.bake != nil {
			if baked, why := bake_lightmaps(data^, baker, n, tga, BOXER.light); !baked do return why
		}
		append(entries, Zip_Entry{name, tga})
	}
	path, _ := filepath.join({folder, shader_file_name(dir)}, context.temp_allocator)
	original, read := read_file_temp(path)
	if !read do return fmt.aprintf("could not read %s", path)
	script, count, why := bind_pages(data, stem, string(original))
	if why != "" do return why
	if count > len(entries^) do return fmt.aprintf("q3map2 did not write %s", page_name(stem, len(entries^)))
	if !write_asset_file(path, transmute([]u8)script) do return fmt.aprintf("could not write %s", path)
	if count == 0 do return ""
	base, _ := filepath.join({folder, "maps", stem}, context.temp_allocator)
	if os.make_directory_all(base) != nil && !os.is_dir(base) do return fmt.aprintf("could not create %s", base)
	for entry in entries^[:] {
		dst, _ := filepath.join({folder, entry.name}, context.temp_allocator)
		if !write_asset_file(dst, entry.data) do return fmt.aprintf("could not write %s", dst)
	}
	return ""
}

@(private)
page_format :: proc(tga: []u8) -> bool {
	return len(tga) == 18+3*BOXER_PAGE*BOXER_PAGE && tga[0] == 0 && tga[1] == 0 && tga[2] == 2 &&
		   quake.read_le32(tga, 12) == BOXER_PAGE*65537 && tga[16] == 24 && tga[17] == 0
}

// Only accept the relative paths written by page_name.
@(private)
is_page_name :: proc(name: string) -> bool {
	if !strings.has_prefix(name, "maps/") || !strings.has_suffix(name, ".tga") || len(name) < 18 do return false
	tail := name[len(name)-12:]
	if !strings.has_prefix(tail, "/lm_") do return false
	for c in tail[4:8] do if c < '0' || c > '9' do return false
	dir := name[5:len(name)-12]
	return dir != "." && dir != ".." && !strings.contains_any(dir, "/\\:\x00")
}

@(private)
page_picture :: proc(r: ^Q3_Texture_Resolver, name: string) -> []u8 {
	for root in r.roots {
		path, _ := filepath.join({root, name}, context.temp_allocator)
		if data, err := os.read_entire_file(path, context.allocator); err == nil do return data
	}
	for pk3 in r.pk3s {
		idx := q3_resolver_archive(r, pk3)
		if _, data, ok := zip_index_find(idx, {{path=name}}); ok do return data
	}
	return nil
}

// Game! reads the same picture as Boxer. The atlas is drawn at double brightness.
@(private)
preview_page :: proc(r: ^Q3_Texture_Resolver, atlas: ^levels.Lightmap_Atlas, name: string) -> Maybe(Q3_Light) {
	tga := page_picture(r, name)
	defer delete(tga)
	if !page_format(tga) do return nil
	side :: BOXER_PAGE
	rgb := make([]u8, side*side*3)
	defer delete(rgb)
	for y in 0..<side do for x in 0..<side {
		i := 18 + ((side-1-y)*side+x)*3
		j := (y*side+x)*3
		rgb[j], rgb[j+1], rgb[j+2] = tga[i+2]/2, tga[i+1]/2, tga[i]/2
	}
	ax, ay, ok := levels.lightmap_atlas_add(atlas, side, side, rgb)
	if ok do return Q3_Light{x=ax, y=ay, large=true}
	return nil
}
