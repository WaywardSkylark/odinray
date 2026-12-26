// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:image/tga"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:texsuite"
import "src:texture"

@(private = "file")
free_export_paths :: proc(paths: [dynamic]string) {
	for path in paths {
		delete(path)
	}
	delete(paths)
}

@(test)
export_paths_and_conflicts_follow_the_naming_rule :: proc(t: ^testing.T) {
	dir := suite_temp_dir("export_paths")
	defer suite_temp_cleanup(dir)

	sizes := [2]int{64, 32}
	paths := texsuite.export_paths(dir, "brick", sizes[:])
	defer free_export_paths(paths)
	expected_names := [4]string{"brick-64x64.png", "brick-64x64.tga", "brick-32x32.png", "brick-32x32.tga"}
	testing.expectf(t, len(paths) == 4, "export_paths returned %d paths, expected 4", len(paths))
	if len(paths) == 4 {
		for i in 0 ..< 4 {
			want, _ := filepath.join({dir, expected_names[i]}, context.temp_allocator)
			testing.expectf(t, paths[i] == want, "path %d is %q, expected %q", i, paths[i], want)
		}
	}

	// Duplicates and out-of-range sizes are filtered while keeping first-seen order.
	mixed_sizes := [5]int{64, 64, 0, -1, 2049}
	mixed_paths := texsuite.export_paths(dir, "brick", mixed_sizes[:])
	defer free_export_paths(mixed_paths)
	testing.expectf(t, len(mixed_paths) == 2, "duplicate/invalid sizes gave %d paths", len(mixed_paths))
	if len(mixed_paths) == 2 {
		first, _ := filepath.join({dir, "brick-64x64.png"}, context.temp_allocator)
		second, _ := filepath.join({dir, "brick-64x64.tga"}, context.temp_allocator)
		testing.expect(t, mixed_paths[0] == first && mixed_paths[1] == second, "filtered paths match")
	}

	order_sizes := [3]int{32, 64, 32}
	order_paths := texsuite.export_paths(dir, "brick", order_sizes[:])
	defer free_export_paths(order_paths)
	testing.expect(t, len(order_paths) == 4, "first occurrence order kept")
	if len(order_paths) == 4 {
		want_names := [4]string{"brick-32x32.png", "brick-32x32.tga", "brick-64x64.png", "brick-64x64.tga"}
		for i in 0 ..< 4 {
			want, _ := filepath.join({dir, want_names[i]}, context.temp_allocator)
			testing.expectf(t, order_paths[i] == want, "ordered path %d is %q", i, order_paths[i])
		}
	}

	none_sizes: []int
	none_paths := texsuite.export_paths(dir, "brick", none_sizes)
	defer free_export_paths(none_paths)
	testing.expectf(t, len(none_paths) == 0, "no sizes gives %d paths", len(none_paths))

	default_sizes := [1]int{16}
	default_paths := texsuite.export_paths("", "", default_sizes[:])
	defer free_export_paths(default_paths)
	testing.expectf(t, len(default_paths) == 2, "default dir/base gives %d paths", len(default_paths))
	if len(default_paths) == 2 {
		want_png, _ := filepath.join({".", "texture-16x16.png"}, context.temp_allocator)
		want_tga, _ := filepath.join({".", "texture-16x16.tga"}, context.temp_allocator)
		testing.expect(t, default_paths[0] == want_png && default_paths[1] == want_tga,
			"default dir/base path names match")
	}

	conflict_path, _ := filepath.join({dir, "brick-64x64.tga"}, context.temp_allocator)
	testing.expect(t, suite_write_text(conflict_path, "already here"), "write an existing export target")
	conflicts := texsuite.export_conflicts(dir, "brick", sizes[:])
	defer free_export_paths(conflicts)
	testing.expectf(t, len(conflicts) == 1, "export_conflicts found %d conflicts", len(conflicts))
	if len(conflicts) == 1 {
		testing.expectf(t, conflicts[0] == conflict_path, "conflict is %q, expected %q", conflicts[0], conflict_path)
	}

	_ = os.remove(conflict_path)
	no_conflicts := texsuite.export_conflicts(dir, "brick", sizes[:])
	defer free_export_paths(no_conflicts)
	testing.expectf(t, len(no_conflicts) == 0, "export_conflicts found %d conflicts after cleanup", len(no_conflicts))
}

@(test)
export_all_writes_png_and_tga_that_decode_to_the_rendered_pixels :: proc(t: ^testing.T) {
	dir := suite_temp_dir("export_all")
	defer suite_temp_cleanup(dir)
	doc := suite_build_rich_doc(false, u64(0x0BADF00DCAFEBABE))
	defer texsuite.doc_destroy(&doc)
	sizes := [3]int{32, 64, 128}

	ok, message := texsuite.export_all(&doc, dir, "wall", sizes[:], false)
	testing.expectf(t, ok && strings.contains(message, "6"), "export_all failed: %s", message)
	paths := texsuite.export_paths(dir, "wall", sizes[:])
	defer free_export_paths(paths)
	testing.expectf(t, len(paths) == 6, "export paths count is %d", len(paths))
	for path in paths {
		testing.expectf(t, os.exists(path), "exported file exists: %s", path)
	}
	if len(paths) != 6 do return

	for k in 0 ..< len(sizes) {
		size := sizes[k]
		expected, render_ok := texsuite.render_at(&doc, size, size)
		if !testing.expectf(t, render_ok, "render_at %d failed", size) do continue

		png_path := paths[k * 2]
		pimg, perr := png.load_from_file(png_path)
		if perr == nil && pimg != nil {
			testing.expectf(t, pimg.width == size && pimg.height == size,
				"PNG %d has size %dx%d", size, pimg.width, pimg.height)
			testing.expectf(t, pimg.channels == 4 && pimg.depth == 8,
				"PNG %d has %d channels at depth %d", size, pimg.channels, pimg.depth)
			testing.expectf(t, len(pimg.pixels) == len(expected),
				"PNG %d has %d pixel bytes, expected %d", size, len(pimg.pixels), len(expected))
			if len(pimg.pixels) == len(expected) {
				testing.expectf(t, slice.equal(pimg.pixels[:], expected), "PNG %d pixels match render_at", size)
			}
			if len(pimg.pixels) >= size * size * 4 {
				opaque := true
				for p in 0 ..< size * size {
					if pimg.pixels[p * 4 + 3] != 255 {
						opaque = false
						break
					}
				}
				testing.expectf(t, opaque, "PNG %d alpha is 255 everywhere", size)
			}
			png.destroy(pimg)
		} else {
			testing.expectf(t, false, "PNG %d decode failed: %v", size, perr)
			if pimg != nil {
				png.destroy(pimg)
			}
		}

		tga_path := paths[k * 2 + 1]
		timg, terr := tga.load_from_file(tga_path)
		if terr == nil && timg != nil {
			testing.expectf(t, timg.width == size && timg.height == size,
				"TGA %d has size %dx%d", size, timg.width, timg.height)
			testing.expectf(t, timg.channels == 4 && timg.depth == 8,
				"TGA %d has %d channels at depth %d", size, timg.channels, timg.depth)
			testing.expectf(t, len(timg.pixels) == len(expected),
				"TGA %d has %d pixel bytes, expected %d", size, len(timg.pixels), len(expected))
			if len(timg.pixels) == len(expected) {
				testing.expectf(t, slice.equal(timg.pixels[:], expected), "TGA %d pixels match render_at", size)
			}
			if len(timg.pixels) >= size * size * 4 {
				opaque := true
				for p in 0 ..< size * size {
					if timg.pixels[p * 4 + 3] != 255 {
						opaque = false
						break
					}
				}
				testing.expectf(t, opaque, "TGA %d alpha is 255 everywhere", size)
			}
			tga.destroy(timg)
		} else {
			testing.expectf(t, false, "TGA %d decode failed: %v", size, terr)
			if timg != nil {
				tga.destroy(timg)
			}
		}
		delete(expected)
	}
}

@(test)
export_all_refuses_conflicts_and_rejects_empty_size_lists :: proc(t: ^testing.T) {
	dir := suite_temp_dir("export_conflict")
	defer suite_temp_cleanup(dir)
	doc := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&doc)
	sizes := [2]int{32, 64}
	paths := texsuite.export_paths(dir, "wall", sizes[:])
	defer free_export_paths(paths)
	if !testing.expect(t, len(paths) == 4) do return

	sentinel := "sentinel bytes"
	testing.expect(t, suite_write_text(paths[3], sentinel), "write an existing target")
	ok, message := texsuite.export_all(&doc, dir, "wall", sizes[:], false)
	testing.expectf(t, !ok && len(message) > 0, "conflicting export should fail with a message")
	existing, read_err := os.read_entire_file(paths[3], context.allocator)
	if testing.expect(t, read_err == nil) {
		testing.expect(t, string(existing) == sentinel, "existing conflicting file is unchanged")
	}
	delete(existing)
	for i in 0 ..< 3 {
		testing.expectf(t, !os.exists(paths[i]), "no new file written at %s", paths[i])
	}

	overwritten, overwrite_message := texsuite.export_all(&doc, dir, "wall", sizes[:], true)
	testing.expectf(t, overwritten && len(overwrite_message) > 0, "overwrite export failed: %s", overwrite_message)
	for path in paths {
		testing.expectf(t, os.exists(path), "overwrite wrote %s", path)
	}
	after, after_err := os.read_entire_file(paths[3], context.allocator)
	if testing.expect(t, after_err == nil) {
		testing.expect(t, len(after) > len(sentinel), "conflicting target was replaced by the exported TGA")
	}
	delete(after)

	no_sizes_dir := fmt.aprintf("%s/no_sizes", dir)
	defer delete(no_sizes_dir)
	no_sizes: []int
	empty_ok, empty_message := texsuite.export_all(&doc, no_sizes_dir, "wall", no_sizes, false)
	testing.expectf(t, !empty_ok && len(empty_message) > 0, "no sizes should fail with a message")
	testing.expect(t, !os.exists(no_sizes_dir), "no sizes chosen writes nothing and creates no folder")

	bad_sizes := [3]int{0, -1, 4096}
	bad_ok, bad_message := texsuite.export_all(&doc, no_sizes_dir, "wall", bad_sizes[:], false)
	testing.expectf(t, !bad_ok && len(bad_message) > 0, "only invalid sizes should fail with a message")
	testing.expect(t, !os.exists(no_sizes_dir), "invalid sizes write nothing")
}

@(test)
export_dims_scales_by_the_longer_side_with_rounding_and_minimum :: proc(t: ^testing.T) {
	w, h := texsuite.export_dims(64, 64, 64)
	testing.expectf(t, w == 64 && h == 64, "square export dims gave %dx%d", w, h)
	w, h = texsuite.export_dims(128, 64, 32)
	testing.expectf(t, w == 128 && h == 64, "64x32 at 128 gave %dx%d", w, h)
	w, h = texsuite.export_dims(32, 64, 32)
	testing.expectf(t, w == 32 && h == 16, "64x32 at 32 gave %dx%d", w, h)
	w, h = texsuite.export_dims(128, 32, 64)
	testing.expectf(t, w == 64 && h == 128, "32x64 at 128 gave %dx%d", w, h)
	w, h = texsuite.export_dims(32, 32, 64)
	testing.expectf(t, w == 16 && h == 32, "32x64 at 32 gave %dx%d", w, h)
	w, h = texsuite.export_dims(11, 64, 32)
	testing.expectf(t, w == 11 && h == 6, "rounding 11 * 32 / 64 gave %dx%d, expected 11x6", w, h)
	w, h = texsuite.export_dims(1, 100, 1)
	testing.expectf(t, w == 1 && h == 1, "minimum dimension gave %dx%d", w, h)
	w, h = texsuite.export_dims(5, 1, 100)
	testing.expectf(t, w == 1 && h == 5, "minimum width gave %dx%d", w, h)
	w, h = texsuite.export_dims(48, 0, 32)
	testing.expectf(t, w == 48 && h == 48, "invalid source dimensions fall back to square, got %dx%d", w, h)
}

@(test)
export_paths_and_conflicts_use_the_document_dimensions :: proc(t: ^testing.T) {
	dir := suite_temp_dir("export_non_square_paths")
	defer suite_temp_cleanup(dir)
	sizes := [3]int{64, 32, 128}
	paths := texsuite.export_paths(dir, "base", sizes[:], 64, 32)
	defer free_export_paths(paths)
	testing.expectf(t, len(paths) == 6, "non-square export_paths returned %d paths", len(paths))
	if len(paths) == 6 {
		expected_names := [6]string{
			"base-64x32.png", "base-64x32.tga",
			"base-32x16.png", "base-32x16.tga",
			"base-128x64.png", "base-128x64.tga",
		}
		for i in 0 ..< 6 {
			want, _ := filepath.join({dir, expected_names[i]}, context.temp_allocator)
			testing.expectf(t, paths[i] == want, "non-square path %d is %q, expected %q", i, paths[i], want)
		}
	}

	conflict_path, _ := filepath.join({dir, "base-128x64.tga"}, context.temp_allocator)
	testing.expect(t, suite_write_text(conflict_path, "already here"), "write a non-square conflict target")
	conflicts := texsuite.export_conflicts(dir, "base", sizes[:], 64, 32)
	defer free_export_paths(conflicts)
	testing.expectf(t, len(conflicts) == 1, "non-square conflicts count is %d", len(conflicts))
	if len(conflicts) == 1 {
		testing.expectf(t, conflicts[0] == conflict_path, "non-square conflict is %q", conflicts[0])
	}
	_ = os.remove(conflict_path)

	// A square name from the old naming rule is not a conflict for a 64x32 document.
	square_path, _ := filepath.join({dir, "base-64x64.png"}, context.temp_allocator)
	testing.expect(t, suite_write_text(square_path, "square name"), "write a square-name file")
	no_conflicts := texsuite.export_conflicts(dir, "base", sizes[:], 64, 32)
	defer free_export_paths(no_conflicts)
	testing.expectf(t, len(no_conflicts) == 0, "square names are not conflicts for a non-square doc: %d", len(no_conflicts))
	_ = os.remove(square_path)
}

@(test)
export_all_non_square_document_writes_scaled_dimensions_and_pixels :: proc(t: ^testing.T) {
	dir := suite_temp_dir("export_all_non_square")
	defer suite_temp_cleanup(dir)
	doc := texsuite.doc_init(64, 32, u64(0x13572468))
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[0].color_a = {0.25, 0.35, 0.45}
	_ = texsuite.doc_add_layer(&doc, .Noise)
	_ = texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[2].cells_x = 4
	doc.layers[2].cells_y = 8
	doc.layers[2].mortar = 0.12
	doc.layers[2].variation = 0.3
	doc.layers[2].strength = 0.6
	_ = texsuite.doc_add_layer(&doc, .Paint)
	paint := &doc.layers[3]
	texsuite.brush_stamp(paint, 64, 32, 5, 5, 4, {220, 60, 40})
	texsuite.brush_line(paint, 64, 32, 60, 10, 4, 10, 2, {20, 220, 90})
	_ = texsuite.flood_fill(paint, 64, 32, 0, 0, {10, 20, 240})

	sizes := [3]int{32, 64, 128}
	ok, message := texsuite.export_all(&doc, dir, "panel", sizes[:], false)
	testing.expectf(t, ok && strings.contains(message, "6"), "non-square export_all failed: %s", message)
	paths := texsuite.export_paths(dir, "panel", sizes[:], doc.width, doc.height)
	defer free_export_paths(paths)
	testing.expectf(t, len(paths) == 6, "non-square export path count is %d", len(paths))
	if len(paths) != 6 do return

	canvas := texsuite.render(&doc)
	defer delete(canvas)
	for k in 0 ..< len(sizes) {
		size := sizes[k]
		out_w, out_h := texsuite.export_dims(size, doc.width, doc.height)
		expected, render_ok := texsuite.render_at(&doc, out_w, out_h)
		if !testing.expectf(t, render_ok, "render_at %dx%d failed", out_w, out_h) do continue
		if size == 64 {
			testing.expectf(t, out_w == 64 && out_h == 32, "own size is %dx%d, expected 64x32", out_w, out_h)
			testing.expectf(t, slice.equal(expected, canvas), "own-size render_at equals render(doc)")
		}

		pimg, perr := png.load_from_file(paths[k * 2])
		if perr == nil && pimg != nil {
			testing.expectf(t, pimg.width == out_w && pimg.height == out_h,
				"PNG %d has size %dx%d, expected %dx%d", size, pimg.width, pimg.height, out_w, out_h)
			testing.expectf(t, len(pimg.pixels) == len(expected),
				"PNG %d has %d bytes, expected %d", size, len(pimg.pixels), len(expected))
			if len(pimg.pixels) == len(expected) {
				testing.expectf(t, slice.equal(pimg.pixels[:], expected), "PNG %d pixels match render_at", size)
			}
			png.destroy(pimg)
		} else {
			testing.expectf(t, false, "PNG %d decode failed: %v", size, perr)
			if pimg != nil {
				png.destroy(pimg)
			}
		}

		timg, terr := tga.load_from_file(paths[k * 2 + 1])
		if terr == nil && timg != nil {
			testing.expectf(t, timg.width == out_w && timg.height == out_h,
				"TGA %d has size %dx%d, expected %dx%d", size, timg.width, timg.height, out_w, out_h)
			testing.expectf(t, len(timg.pixels) == len(expected),
				"TGA %d has %d bytes, expected %d", size, len(timg.pixels), len(expected))
			if len(timg.pixels) == len(expected) {
				testing.expectf(t, slice.equal(timg.pixels[:], expected), "TGA %d pixels match render_at", size)
			}
			tga.destroy(timg)
		} else {
			testing.expectf(t, false, "TGA %d decode failed: %v", size, terr)
			if timg != nil {
				tga.destroy(timg)
			}
		}
		delete(expected)
	}
}

@(test)
suite_tga_rows_go_from_the_bottom_up :: proc(t: ^testing.T) {
	// ioquake3 reads them so whatever the header says. 2 x 3 pixels, each row of its own colour, one see-through.
	pixels := [24]u8{255, 0, 0, 255, 255, 0, 0, 255, 0, 255, 0, 9, 0, 255, 0, 9, 0, 0, 255, 255, 0, 0, 255, 255}
	doc := texsuite.doc_init(2, 3, 1)
	defer texsuite.doc_destroy(&doc)
	doc.see_through = true
	texsuite.doc_add_layer(&doc, .Paint)
	copy(doc.layers[0].pixels, pixels[:])
	dir := test_temp_path(t, "suite_tga_rows")
	defer os.remove_all(dir)
	_ = os.make_directory_all(dir)
	ok, message := texsuite.export_all(&doc, dir, "rows", {3})
	testing.expect(t, ok, message)
	data, err := os.read_entire_file(fmt.tprintf("%s/rows-2x3.tga", dir), context.temp_allocator)
	testing.expect(t, err == nil && len(data) >= 18 + 24)
	if len(data) < 18 + 24 do return
	testing.expect(t, data[17] & 0x20 == 0 && data[18] == 255 && data[20] == 0, "the blue row comes first")

	// Files from before have the top row first and say so: both read the same.
	img := image.Image{width = 2, height = 3, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, 0, 24, context.temp_allocator)
	append(&img.pixels, ..pixels[:])
	old := make([dynamic]u8, context.temp_allocator)
	testing.expect(t, tga.save_to_buffer(&old, &img) == nil && old[17] & 0x20 != 0)
	for file in ([2][]u8{data, old[:]}) {
		w, h, rgba, read := texture.decode_image(file, "rows")
		defer delete(rgba)
		testing.expect(t, read && w == 2 && h == 3 && string(rgba) == string(pixels[:]), "as it was painted")
	}
}
