// SPDX-License-Identifier: GPL-2.0-or-later
// The one picture all shapes of a graph wear, and where its file is.
package shapenodes

import "core:image"
import "core:image/tga"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:texture"

Texture :: struct {
	pixels: []u32,   // 0xRRGGBB, top row first; see-through parts are drawn solid
	w, h:   int,
}

texture_destroy :: proc(tex: ^Texture) {
	delete(tex.pixels)
	tex^ = {}
}

// Reads PNG, TGA or JPG.
texture_load :: proc(path: string) -> (tex: Texture, ok: bool) {
	info, stat_err := os.stat(path, context.temp_allocator)
	if stat_err != nil || info.type != .Regular || info.size > texture.MAX_FILE_BYTES do return
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return
	defer delete(data)
	if strings.equal_fold(filepath.ext(path), ".tga") do return tga_load(data)   // many have nothing in them that says they are one
	w, h: int
	rgba: []u8
	read: bool
	{
		context.allocator = context.temp_allocator // the decoder keeps a little of a damaged PNG
		w, h, rgba, read = texture.decode_image(data, path)
	}
	if !read do return
	tex = {make([]u32, w * h), w, h}
	for &out, i in tex.pixels do out = u32(rgba[i * 4]) << 16 | u32(rgba[i * 4 + 1]) << 8 | u32(rgba[i * 4 + 2])
	return tex, true
}

@(private)
tga_load :: proc(data: []u8) -> (tex: Texture, ok: bool) {
	if len(data) < 18 do return
	if max(int(data[12]) | int(data[13]) << 8, int(data[14]) | int(data[15]) << 8) > texture.MAX_DIMENSION do return
	img, err := tga.load_from_bytes(data)
	defer image.destroy(img)
	if err != nil || img == nil || img.width < 1 || img.height < 1 || img.depth != 8 do return
	n := img.channels
	if n < 1 || len(img.pixels) < img.width * img.height * n do return
	tex = {make([]u32, img.width * img.height), img.width, img.height}
	for &out, i in tex.pixels {
		px := img.pixels[i * n:][:n]
		out = u32(px[0]) << 16 | u32(px[1]) << 8 | u32(px[2]) if n >= 3 else u32(px[0]) * 0x010101
	}
	return tex, true
}

graph_set_texture :: proc(g: ^Graph, path: string) {
	old := g.texture
	g.texture = strings.clone(path) if path != "" else ""
	free_owned_string(old)
}

@(private)
folder_of :: proc(path: string) -> string {
	folder := filepath.dir(path)
	return folder if folder != "" else "."
}

// Absolute on any system: a graph file may come from another one.
@(private)
path_is_absolute :: proc(path: string) -> bool {
	return path != "" && (path[0] == '/' || path[0] == '\\' || len(path) > 1 && path[1] == ':')
}

// The path from the root, by its text alone: the file need not be there. Temporary text.
full_path :: proc(path: string) -> string {
	if path_is_absolute(path) do return path
	here, _ := os.get_working_directory(context.temp_allocator)
	full, _ := filepath.join({here, path}, context.temp_allocator)
	return full
}

// How a graph file in folder names the texture: from the folder when it lies beside or below it.
@(private)
texture_for_file :: proc(path, folder: string) -> string {
	base, base_err := filepath.clean(full_path(folder), context.temp_allocator)
	full, full_err := filepath.clean(path, context.temp_allocator)
	if base_err != nil || full_err != nil || !filepath.is_abs(path) do return path
	rel, rel_err := os.get_relative_path(base, full, context.temp_allocator)
	if rel_err != nil || rel == ".." || strings.has_prefix(rel, "../") || strings.has_prefix(rel, "..\\") do return path
	when ODIN_OS == .Windows do rel, _ = strings.replace_all(rel, "\\", "/", context.temp_allocator)
	return rel
}

@(private)
texture_from_file :: proc(name, folder: string) -> string {
	if path_is_absolute(name) do return name
	full, _ := filepath.join({full_path(folder), name}, context.temp_allocator)
	return full
}
