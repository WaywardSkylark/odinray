// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:image"
import "core:image/tga"
import "core:math"
import "core:os"
import "core:path/filepath"
import "src:lib/savefile"
import "src:texture"

export_dims :: proc(size, src_w, src_h: int) -> (w, h: int) {
	if src_w <= 0 || src_h <= 0 do return size, size
	if src_w >= src_h {
		w = size
		h = max(1, int(math.round(f32(size) * f32(src_h) / f32(src_w))))
	} else {
		h = size
		w = max(1, int(math.round(f32(size) * f32(src_w) / f32(src_h))))
	}
	return
}

@(private)
make_export_path :: proc(dir, base: string, width, height: int, ext: string) -> (path: string, ok: bool) {
	name := fmt.aprintf("%s-%dx%d.%s", base, width, height, ext)
	defer delete(name)
	joined, join_err := filepath.join({dir, name}, context.allocator)
	if join_err != .None do return "", false
	return joined, true
}

@(private)
collect_export_sizes :: proc(sizes: []int) -> [dynamic]int {
	out := make([dynamic]int)
	for size in sizes {
		if size < 1 || size > 2048 do continue
		duplicate := false
		for existing in out {
			if existing == size {
				duplicate = true
				break
			}
		}
		if duplicate do continue
		append(&out, size)
	}
	return out
}

export_paths :: proc(dir, base_name: string, sizes: []int, src_w := 1, src_h := 1) -> [dynamic]string {
	out: [dynamic]string
	dir_part := dir
	if dir_part == "" do dir_part = "."
	base := base_name
	if base == "" do base = "texture"
	valid := collect_export_sizes(sizes)
	defer delete(valid)
	for size in valid {
		out_w, out_h := export_dims(size, src_w, src_h)
		if path, path_ok := make_export_path(dir_part, base, out_w, out_h, "png"); path_ok {
			append(&out, path)
		}
		if path, path_ok := make_export_path(dir_part, base, out_w, out_h, "tga"); path_ok {
			append(&out, path)
		}
	}
	return out
}

export_conflicts :: proc(dir, base_name: string, sizes: []int, src_w := 1, src_h := 1) -> [dynamic]string {
	paths := export_paths(dir, base_name, sizes, src_w, src_h)
	conflicts: [dynamic]string
	for path in paths {
		if os.exists(path) {
			append(&conflicts, path)
		} else {
			delete(path)
		}
	}
	delete(paths)
	return conflicts
}

@(private)
write_png_file :: proc(path: string, pixels: []u8, w, h: int) -> bool {
	data, ok := texture.texture_png(&{width = w, height = h, pixels = pixels})
	return ok && savefile.write(path, data) == nil
}

@(private)
write_tga_file :: proc(path: string, pixels: []u8, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, len(pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], pixels)
	buf := make([dynamic]u8)
	defer delete(buf)
	if tga.save_to_buffer(&buf, &img) != nil do return false
	if savefile.write(path, buf[:]) != nil do return false
	return true
}

export_all :: proc(doc: ^Document, dir, base_name: string, sizes: []int, overwrite := false) -> (ok: bool, message: string) {
	if doc == nil do return false, "no document to export"
	valid := collect_export_sizes(sizes)
	defer delete(valid)
	if len(valid) == 0 do return false, "no sizes chosen"
	dir_part := dir
	if dir_part == "" do dir_part = "."
	base := base_name
	if base == "" do base = "texture"
	if !overwrite {
		conflicts := export_conflicts(dir_part, base, valid[:], doc.width, doc.height)
		if len(conflicts) > 0 {
			first := conflicts[0]
			conflict_message := fmt.tprintf("files already exist: %s", first)
			for path in conflicts do delete(path)
			delete(conflicts)
			return false, conflict_message
		}
		delete(conflicts)
	}
	if !os.is_dir(dir_part) {
		mkdir_err := os.make_directory_all(dir_part)
		if mkdir_err != nil && !os.is_dir(dir_part) {
			return false, "could not create the output folder"
		}
	}
	files := 0
	for size in valid {
		out_w, out_h := export_dims(size, doc.width, doc.height)
		pixels, render_ok := render_at(doc, out_w, out_h)
		if !render_ok do return false, "could not render the texture"
		png_path, png_path_ok := make_export_path(dir_part, base, out_w, out_h, "png")
		if !png_path_ok {
			delete(pixels)
			return false, "could not build the export paths"
		}
		tga_path, tga_path_ok := make_export_path(dir_part, base, out_w, out_h, "tga")
		if !tga_path_ok {
			delete(pixels)
			delete(png_path)
			return false, "could not build the export paths"
		}
		png_ok := write_png_file(png_path, pixels, out_w, out_h)
		tga_ok := false
		if png_ok do tga_ok = write_tga_file(tga_path, pixels, out_w, out_h)
		delete(pixels)
		delete(png_path)
		delete(tga_path)
		if !png_ok do return false, "could not write the png files"
		if !tga_ok do return false, "could not write the tga files"
		files += 2
	}
	return true, fmt.tprintf("exported %d files", files)
}
