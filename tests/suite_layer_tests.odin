// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:texsuite"

@(test)
doc_init_bounds_and_layer_defaults :: proc(t: ^testing.T) {
	for dims in ([4][2]int{{0, 64}, {64, 0}, {-1, 64}, {texsuite.MAX_TEXTURE_SIZE + 1, 64}}) {
		bad := texsuite.doc_init(dims[0], dims[1], 1)
		testing.expectf(t, bad.width == 0 && bad.height == 0 && bad.seed == 0 && len(bad.layers) == 0,
			"invalid size %v returns an empty document", dims)
		texsuite.doc_destroy(&bad)
	}
	small := texsuite.doc_init(1, 1, 42)
	testing.expect(t, small.width == 1 && small.height == 1 && small.seed == 42 &&
		len(small.layers) == 0 && len(small.palette) == 0 && !small.use_palette, "minimal document")
	texsuite.doc_destroy(&small)
	large := texsuite.doc_init(texsuite.MAX_TEXTURE_SIZE, texsuite.MAX_TEXTURE_SIZE, 43)
	testing.expect(t, large.width == texsuite.MAX_TEXTURE_SIZE && large.height == texsuite.MAX_TEXTURE_SIZE &&
		large.seed == 43, "maximum-size document")
	texsuite.doc_destroy(&large)

	flat := texsuite.layer_default(.Flat)
	testing.expect(t, flat.kind == .Flat && flat.on && flat.blend == .Normal && flat.strength == 1, "Flat defaults")
	testing.expect(t, flat.color_a == [3]f32{0.5, 0.5, 0.5}, "Flat colour default")

	noise := texsuite.layer_default(.Noise)
	testing.expect(t, noise.kind == .Noise && noise.on && noise.blend == .Normal && noise.strength == 1, "Noise defaults")
	testing.expect(t, noise.color_a == [3]f32{0.12, 0.12, 0.12} && noise.color_b == [3]f32{0.88, 0.88, 0.88},
		"Noise colour defaults")
	testing.expect(t, noise.scale == 4 && noise.detail == 0.5, "Noise scale/detail defaults")

	bricks := texsuite.layer_default(.Bricks)
	testing.expect(t, bricks.kind == .Bricks && bricks.on && bricks.strength == 1, "Bricks defaults")
	testing.expect(t, bricks.color_a == [3]f32{0.55, 0.30, 0.22} && bricks.color_b == [3]f32{0.30, 0.28, 0.26},
		"Bricks colour defaults")
	testing.expect(t, bricks.cells_x == 4 && bricks.cells_y == 8 && bricks.mortar == 0.08 && bricks.variation == 0.25,
		"Bricks grid defaults")

	tiles := texsuite.layer_default(.Tiles)
	testing.expect(t, tiles.kind == .Tiles && tiles.on && tiles.strength == 1, "Tiles defaults")
	testing.expect(t, tiles.color_a == [3]f32{0.62, 0.66, 0.70} && tiles.color_b == [3]f32{0.32, 0.34, 0.36},
		"Tiles colour defaults")
	testing.expect(t, tiles.cells_x == 4 && tiles.cells_y == 4 && tiles.mortar == 0.08 && tiles.variation == 0.2,
		"Tiles grid defaults")

	grime := texsuite.layer_default(.Grime)
	testing.expect(t, grime.kind == .Grime && grime.on && grime.blend == .Multiply && grime.strength == 0.7,
		"Grime defaults")
	testing.expect(t, grime.color_a == [3]f32{0.12, 0.10, 0.07} && grime.scale == 3 && grime.detail == 0.5,
		"Grime noise defaults")

	wear := texsuite.layer_default(.Edge_Wear)
	testing.expect(t, wear.kind == .Edge_Wear && wear.on && wear.blend == .Normal && wear.strength == 0.8,
		"Edge_Wear defaults")
	testing.expect(t, wear.color_a == [3]f32{0.85, 0.82, 0.74} && wear.scale == 2 && wear.detail == 0.4,
		"Edge_Wear noise defaults")

	paint := texsuite.layer_default(.Paint, 8, 6)
	defer delete(paint.pixels)
	testing.expect(t, paint.kind == .Paint && paint.on && paint.strength == 1 && paint.blend == .Normal,
		"Paint defaults")
	testing.expect(t, len(paint.pixels) == 8 * 6 * 4, "Paint allocates width*height*4 bytes")
	zero := true
	for b in paint.pixels {
		if b != 0 {
			zero = false
			break
		}
	}
	testing.expect(t, zero, "Paint pixels start zeroed")
	paint_empty := texsuite.layer_default(.Paint)
	testing.expect(t, len(paint_empty.pixels) == 0, "Paint without dimensions has no pixels")
}

@(test)
layer_add_move_remove_and_ensure_paint :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(16, 16, 9)
	defer texsuite.doc_destroy(&doc)

	i0 := texsuite.doc_add_layer(&doc, .Flat)
	testing.expect(t, i0 == 0 && doc.layers[0].kind == .Flat && doc.layers[0].on, "first layer added")
	testing.expect(t, doc.layers[0].seed_offset == u32(0x9e3779b9), "first seed offset")
	i1 := texsuite.doc_add_layer(&doc, .Noise)
	testing.expect(t, i1 == 1 && doc.layers[1].kind == .Noise, "second layer added")
	testing.expect(t, doc.layers[1].seed_offset == u32(0x3c6ef372), "second seed offset")
	i2 := texsuite.doc_add_layer(&doc, .Bricks)
	testing.expect(t, i2 == 2 && doc.layers[2].kind == .Bricks && len(doc.layers) == 3, "third layer added")

	testing.expect(t, texsuite.doc_move_layer(&doc, 0, 1), "move forward")
	testing.expect(t, doc.layers[0].kind == .Noise && doc.layers[1].kind == .Flat && doc.layers[2].kind == .Bricks,
		"order after moving forward")

	testing.expect(t, texsuite.doc_move_layer(&doc, 2, -2), "move backward")
	testing.expect(t, doc.layers[0].kind == .Bricks && doc.layers[1].kind == .Noise && doc.layers[2].kind == .Flat,
		"order after moving backward")

	nil_doc: ^texsuite.Document = nil
	testing.expect(t, !texsuite.doc_move_layer(&doc, 0, -1), "move past the front refused")
	testing.expect(t, !texsuite.doc_move_layer(&doc, 2, 1), "move past the end refused")
	testing.expect(t, !texsuite.doc_move_layer(&doc, -1, 1), "negative move index refused")
	testing.expect(t, !texsuite.doc_move_layer(&doc, 3, 0), "past-the-end move index refused")
	testing.expect(t, !texsuite.doc_move_layer(nil_doc, 0, 1), "move on nil document refused")
	testing.expect(t, texsuite.doc_move_layer(&doc, 1, 0), "zero delta move succeeds")
	testing.expect(t, doc.layers[0].kind == .Bricks && doc.layers[1].kind == .Noise && doc.layers[2].kind == .Flat,
		"failed and zero moves leave order unchanged")

	testing.expect(t, texsuite.doc_remove_layer(&doc, 1), "remove middle layer")
	testing.expect(t, len(doc.layers) == 2 && doc.layers[0].kind == .Bricks && doc.layers[1].kind == .Flat,
		"remove preserves order")
	testing.expect(t, !texsuite.doc_remove_layer(&doc, -1) && !texsuite.doc_remove_layer(&doc, 2), "bad remove refused")
	testing.expect(t, !texsuite.doc_remove_layer(nil_doc, 0), "remove on nil document refused")
	testing.expect(t, len(doc.layers) == 2, "bad removes leave layer count")

	testing.expect(t, texsuite.doc_find_paint(&doc) == -1, "no paint layer yet")
	p1 := texsuite.doc_ensure_paint(&doc)
	testing.expect(t, p1 == 2 && doc.layers[p1].kind == .Paint && len(doc.layers[p1].pixels) == 16 * 16 * 4,
		"ensure_paint adds a sized paint layer")
	p2 := texsuite.doc_add_layer(&doc, .Paint)
	testing.expect(t, p2 == 3 && doc.layers[p2].kind == .Paint, "second paint layer added")
	testing.expect(t, texsuite.doc_find_paint(&doc) == p2, "find_paint returns the last paint layer")
	before := len(doc.layers)
	testing.expect(t, texsuite.doc_ensure_paint(&doc) == p2 && len(doc.layers) == before,
		"ensure_paint reuses the existing paint layer")
	testing.expect(t, texsuite.doc_remove_layer(&doc, p2) && texsuite.doc_remove_layer(&doc, p1), "remove both paint layers")
	testing.expect(t, texsuite.doc_find_paint(&doc) == -1, "no paint layer remains")
	recreated := texsuite.doc_ensure_paint(&doc)
	testing.expect(t, recreated == len(doc.layers) - 1 && doc.layers[recreated].kind == .Paint && texsuite.doc_find_paint(&doc) == recreated,
		"ensure_paint creates one again after removal")

	testing.expect(t, texsuite.doc_find_paint(nil_doc) == -1 && texsuite.doc_ensure_paint(nil_doc) == -1,
		"paint lookup on nil document is safe")
}

@(test)
layer_limit_and_nil_document_guards :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(8, 8, 1)
	defer texsuite.doc_destroy(&doc)
	for i in 0 ..< texsuite.MAX_LAYERS {
		idx := texsuite.doc_add_layer(&doc, .Flat)
		if idx != i {
			testing.expectf(t, false, "layer %d got index %d", i, idx)
			break
		}
	}
	testing.expectf(t, len(doc.layers) == texsuite.MAX_LAYERS, "layer count %d", len(doc.layers))
	testing.expect(t, texsuite.doc_add_layer(&doc, .Paint) == -1, "extra layer beyond the limit refused")
	testing.expect(t, len(doc.layers) == texsuite.MAX_LAYERS, "refused add leaves layer count")

	nil_doc: ^texsuite.Document = nil
	testing.expect(t, texsuite.doc_add_layer(nil_doc, .Flat) == -1, "add on nil refused")
	testing.expect(t, !texsuite.doc_remove_layer(nil_doc, 0), "remove on nil refused")
	empty_clone := texsuite.doc_clone(nil_doc)
	testing.expect(t, empty_clone.width == 0 && empty_clone.height == 0 && len(empty_clone.layers) == 0 &&
		len(empty_clone.palette) == 0, "clone of nil is an empty document")
	texsuite.doc_destroy(&empty_clone)
}
