// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "src:texsuite"

// A unique folder for one test, under the platform temp directory.
suite_temp_dir :: proc(name: string) -> string {
	dir, err := os.make_directory_temp("", fmt.tprintf("texsuite-%s-", name), context.allocator)
	if err != nil {
		base := os.temp_directory(context.temp_allocator) or_else "/tmp"
		fallback := fmt.aprintf("%s/texsuite-%s", base, name)
		_ = os.make_directory_all(fallback)
		return fallback
	}
	return dir
}

suite_temp_cleanup :: proc(dir: string) {
	_ = os.remove_all(dir)
	delete(dir)
}

suite_write_text :: proc(path, text: string) -> bool {
	return os.write_entire_file(path, transmute([]u8)text) == nil
}

suite_document_equal :: proc(a, b: ^texsuite.Document) -> bool {
	if a == nil || b == nil do return a == b
	if a.width != b.width || a.height != b.height || a.seed != b.seed || a.use_palette != b.use_palette {
		return false
	}
	if len(a.palette) != len(b.palette) do return false
	for i in 0 ..< len(a.palette) {
		if a.palette[i] != b.palette[i] do return false
	}
	if len(a.layers) != len(b.layers) do return false
	for i in 0 ..< len(a.layers) {
		la := a.layers[i]
		lb := b.layers[i]
		if la.kind != lb.kind || la.on != lb.on || la.strength != lb.strength || la.blend != lb.blend {
			return false
		}
		if la.color_a != lb.color_a || la.color_b != lb.color_b do return false
		if la.scale != lb.scale || la.detail != lb.detail do return false
		if la.cells_x != lb.cells_x || la.cells_y != lb.cells_y do return false
		if la.mortar != lb.mortar || la.variation != lb.variation do return false
		if la.corrosion_amount != lb.corrosion_amount || la.corrosion_size != lb.corrosion_size do return false
		if la.corrosion_roughness != lb.corrosion_roughness || la.corrosion_streaks != lb.corrosion_streaks do return false
		if la.detail_kind != lb.detail_kind || la.detail_size != lb.detail_size do return false
		if la.detail_spacing != lb.detail_spacing || la.detail_count != lb.detail_count do return false
		if la.detail_depth != lb.detail_depth do return false
		if la.seed_offset != lb.seed_offset do return false
		if len(la.pixels) != len(lb.pixels) do return false
		if !slice.equal(la.pixels, lb.pixels) do return false
	}
	return true
}

// A 64 x 64 document that exercises every layer kind, every blend mode, a painted layer and a
// palette. The seed uses the high bit on purpose.
suite_build_rich_doc :: proc(use_palette: bool, seed := u64(0xFEDCBA9876543210)) -> texsuite.Document {
	doc := texsuite.doc_init(64, 64, seed)

	flat := texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[flat].color_a = {0.25, 0.50, 0.75}
	doc.layers[flat].strength = 0.90
	doc.layers[flat].blend = .Normal

	noise := texsuite.doc_add_layer(&doc, .Noise)
	doc.layers[noise].color_a = {0.05, 0.15, 0.25}
	doc.layers[noise].color_b = {0.85, 0.75, 0.65}
	doc.layers[noise].scale = 5
	doc.layers[noise].detail = 0.75
	doc.layers[noise].strength = 0.80
	doc.layers[noise].blend = .Screen

	bricks := texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[bricks].color_a = {0.50, 0.28, 0.20}
	doc.layers[bricks].color_b = {0.24, 0.22, 0.20}
	doc.layers[bricks].cells_x = 5
	doc.layers[bricks].cells_y = 6
	doc.layers[bricks].mortar = 0.12
	doc.layers[bricks].variation = 0.30
	doc.layers[bricks].strength = 0.70
	doc.layers[bricks].blend = .Overlay

	tiles := texsuite.doc_add_layer(&doc, .Tiles)
	doc.layers[tiles].color_a = {0.58, 0.68, 0.78}
	doc.layers[tiles].color_b = {0.12, 0.18, 0.26}
	doc.layers[tiles].cells_x = 3
	doc.layers[tiles].cells_y = 5
	doc.layers[tiles].mortar = 0.15
	doc.layers[tiles].variation = 0.40
	doc.layers[tiles].strength = 0.65
	doc.layers[tiles].blend = .Multiply
	doc.layers[tiles].seed_offset = u32(0x13579BDF)

	grime := texsuite.doc_add_layer(&doc, .Grime)
	doc.layers[grime].color_a = {0.20, 0.10, 0.05}
	doc.layers[grime].scale = 4
	doc.layers[grime].detail = 0.60
	doc.layers[grime].strength = 0.55
	doc.layers[grime].blend = .Multiply

	wear := texsuite.doc_add_layer(&doc, .Edge_Wear)
	doc.layers[wear].color_a = {0.90, 0.85, 0.70}
	doc.layers[wear].scale = 3
	doc.layers[wear].detail = 0.50
	doc.layers[wear].strength = 0.75
	doc.layers[wear].blend = .Add

	paint := texsuite.doc_ensure_paint(&doc)
	layer := &doc.layers[paint]
	texsuite.brush_stamp(layer, doc.width, doc.height, 3, 4, 5, {200, 30, 40})
	texsuite.brush_line(layer, doc.width, doc.height, doc.width - 2, 10, 5, 10, 3, {20, 220, 90})
	_ = texsuite.flood_fill(layer, doc.width, doc.height, 0, 0, {10, 20, 240})
	texsuite.brush_stamp(layer, doc.width, doc.height, 10, 10, 2, {0, 0, 0}, erase = true)
	layer.strength = 0.90
	layer.blend = .Normal

	texsuite.palette_add(&doc.palette, {10, 20, 30})
	texsuite.palette_add(&doc.palette, {200, 40, 60})
	texsuite.palette_add(&doc.palette, {40, 220, 90})
	texsuite.palette_add(&doc.palette, {30, 60, 240})
	texsuite.palette_add(&doc.palette, {250, 250, 250})
	texsuite.palette_add(&doc.palette, {5, 5, 5})
	doc.use_palette = use_palette
	return doc
}
