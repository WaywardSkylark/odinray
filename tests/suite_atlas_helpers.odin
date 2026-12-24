// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "src:texsuite"

// A small deterministic picture with distinct bytes and varied alpha for each pixel.
atlas_test_picture :: proc(name: string, w, h: int, seed: u8 = 17) -> texsuite.Atlas_Picture {
	pixels := make([]u8, w * h * 4)
	for y in 0 ..< h {
		for x in 0 ..< w {
			i := (y * w + x) * 4
			pixels[i] = u8((int(seed) + x * 43 + y * 7) % 256)
			pixels[i + 1] = u8((int(seed) * 3 + y * 59 + x * 11) % 256)
			pixels[i + 2] = u8((int(seed) * 5 + x * 17 + y * 29) % 256)
			a := u8(70 + (x * 29 + y * 53 + int(seed) * 7) % 170)
			if x == 0 && y == 0 do a = 0
			if x == w - 1 && y == h - 1 do a = 255
			pixels[i + 3] = a
		}
	}
	return texsuite.Atlas_Picture{
		name   = strings.clone(name),
		path   = fmt.aprintf("%s.png", name),
		width  = w,
		height = h,
		pixels = pixels,
	}
}

atlas_test_free_picture :: proc(pic: ^texsuite.Atlas_Picture) {
	if pic == nil do return
	if len(pic.name) > 0 do delete(pic.name)
	if len(pic.path) > 0 do delete(pic.path)
	if pic.pixels != nil do delete(pic.pixels)
	pic^ = texsuite.Atlas_Picture{}
}

atlas_test_content_equal :: proc(a, b: ^texsuite.Atlas, check_paths := false) -> bool {
	if a == nil || b == nil do return a == b
	if a.size_mode != b.size_mode || a.fixed_size != b.fixed_size || a.padding != b.padding do return false
	if len(a.pictures) != len(b.pictures) do return false
	for i in 0 ..< len(a.pictures) {
		pa := a.pictures[i]
		pb := b.pictures[i]
		if pa.name != pb.name || pa.width != pb.width || pa.height != pb.height do return false
		if check_paths && pa.path != pb.path do return false
		if len(pa.pixels) != len(pb.pixels) do return false
		for j in 0 ..< len(pa.pixels) {
			if pa.pixels[j] != pb.pixels[j] do return false
		}
	}
	return true
}

atlas_test_pack_equal :: proc(a, b: ^texsuite.Atlas_Pack) -> bool {
	if a == nil || b == nil do return a == b
	if a.width != b.width || a.height != b.height do return false
	if len(a.placements) != len(b.placements) do return false
	for i in 0 ..< len(a.placements) {
		if a.placements[i] != b.placements[i] do return false
	}
	return true
}

@(private = "file")
Atlas_Test_Rect :: struct {
	x, y, w, h: int,
}

@(private = "file")
atlas_test_rects_overlap :: proc(a, b: Atlas_Test_Rect) -> bool {
	if a.w <= 0 || a.h <= 0 || b.w <= 0 || b.h <= 0 do return false
	return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

atlas_test_expect_pack :: proc(t: ^testing.T, a: ^texsuite.Atlas, pack: ^texsuite.Atlas_Pack, label: string) {
	n := len(a.pictures)
	padding := a.padding
	if !testing.expectf(t, len(pack.placements) == n, "%s: placements %d, pictures %d", label, len(pack.placements), n) {
		return
	}
	seen := make([]bool, n)
	defer delete(seen)
	bad_index, bad_bounds, bad_content, bad_size, bad_offset := 0, 0, 0, 0, 0
	for pl in pack.placements {
		if pl.index < 0 || pl.index >= n {
			bad_index += 1
			continue
		}
		if seen[pl.index] do bad_index += 1
		seen[pl.index] = true
		pic := a.pictures[pl.index]
		if pl.w != pic.width || pl.h != pic.height do bad_size += 1
		fx := pl.x - padding
		fy := pl.y - padding
		fw := pl.w + padding * 2
		fh := pl.h + padding * 2
		if fx < 0 || fy < 0 || fx + fw > pack.width || fy + fh > pack.height do bad_bounds += 1
		if pl.x < 0 || pl.y < 0 || pl.x + pl.w > pack.width || pl.y + pl.h > pack.height do bad_content += 1
		if fx < 0 || fy < 0 || fw != pl.w + 2 * padding || fh != pl.h + 2 * padding ||
		   pl.x != fx + padding || pl.y != fy + padding {
			bad_offset += 1
		}
	}
	missing_index := 0
	for s in seen {
		if !s do missing_index += 1
	}
	testing.expectf(t, bad_index == 0 && missing_index == 0,
		"%s: indexing/duplicate placement errors: bad=%d missing=%d", label, bad_index, missing_index)
	testing.expectf(t, bad_size == 0, "%s: %d placements have wrong picture dimensions", label, bad_size)
	testing.expectf(t, bad_bounds == 0, "%s: %d padded footprints fall outside the atlas", label, bad_bounds)
	testing.expectf(t, bad_content == 0, "%s: %d content rectangles fall outside the atlas", label, bad_content)
	testing.expectf(t, bad_offset == 0, "%s: %d placement/content/padding offsets are inconsistent", label, bad_offset)

	content_overlaps := 0
	footprint_overlaps := 0
	for i in 0 ..< n {
		pi := pack.placements[i]
		ai := Atlas_Test_Rect{pi.x, pi.y, pi.w, pi.h}
		fi := Atlas_Test_Rect{pi.x - padding, pi.y - padding, pi.w + 2 * padding, pi.h + 2 * padding}
		for j in i + 1 ..< n {
			pj := pack.placements[j]
			aj := Atlas_Test_Rect{pj.x, pj.y, pj.w, pj.h}
			fj := Atlas_Test_Rect{pj.x - padding, pj.y - padding, pj.w + 2 * padding, pj.h + 2 * padding}
			if atlas_test_rects_overlap(ai, aj) do content_overlaps += 1
			if atlas_test_rects_overlap(fi, fj) do footprint_overlaps += 1
		}
	}
	testing.expectf(t, content_overlaps == 0, "%s: %d overlapping content rectangles", label, content_overlaps)
	testing.expectf(t, footprint_overlaps == 0, "%s: %d overlapping padded footprints", label, footprint_overlaps)
}

atlas_test_make_doc_file :: proc(dir, filename: string, w, h: int, seed: u64, kind: texsuite.Layer_Kind) -> (path: string, ok: bool) {
	path = fmt.aprintf("%s/%s", dir, filename)
	doc := texsuite.doc_init(w, h, seed)
	defer texsuite.doc_destroy(&doc)
	if doc.width < 1 || doc.height < 1 do return path, false
	_ = texsuite.doc_add_layer(&doc, kind)
	save_ok, message := texsuite.save_doc(&doc, path, false)
	return path, save_ok && len(message) == 0
}

atlas_test_export_picture_files :: proc(dir, base: string, w, h: int, seed: u64, kind: texsuite.Layer_Kind) -> (png_path, tga_path: string, ok: bool) {
	png_path = fmt.aprintf("%s/%s-%dx%d.png", dir, base, w, h)
	tga_path = fmt.aprintf("%s/%s-%dx%d.tga", dir, base, w, h)
	doc := texsuite.doc_init(w, h, seed)
	defer texsuite.doc_destroy(&doc)
	if doc.width < 1 || doc.height < 1 do return png_path, tga_path, false
	_ = texsuite.doc_add_layer(&doc, kind)
	size := max(w, h)
	sizes := [1]int{size}
	export_ok, _ := texsuite.export_all(&doc, dir, base, sizes[:], false)
	return png_path, tga_path, export_ok
}

atlas_test_copy_file :: proc(src, dst: string) -> bool {
	data, err := os.read_entire_file(src, context.allocator)
	defer delete(data)
	if err != nil do return false
	return os.write_entire_file(dst, data) == nil
}
