// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

details_kind_default_color :: proc(kind: Details_Kind) -> Colour {
	switch kind {
	case .Rivets:
		return Colour{0.66, 0.66, 0.64}
	case .Scratches:
		return Colour{0.78, 0.76, 0.72}
	case .Cracks:
		return Colour{0.10, 0.09, 0.08}
	case .Panel_Lines:
		return Colour{0.12, 0.12, 0.13}
	}
	return Colour{0.66, 0.66, 0.64}
}

layer_default :: proc(kind: Layer_Kind, width := 0, height := 0) -> Layer {
	layer := Layer{
		kind  = kind,
		on    = true,
		blend = .Normal,
	}
	switch kind {
	case .Flat:
		layer.color_a = {0.5, 0.5, 0.5}
		layer.strength = 1
	case .Noise:
		layer.color_a = {0.12, 0.12, 0.12}
		layer.color_b = {0.88, 0.88, 0.88}
		layer.scale = 4
		layer.detail = 0.5
		layer.strength = 1
	case .Bricks:
		layer.color_a = {0.55, 0.30, 0.22}
		layer.color_b = {0.30, 0.28, 0.26}
		layer.cells_x = 4
		layer.cells_y = 8
		layer.mortar = 0.08
		layer.variation = 0.25
		layer.strength = 1
	case .Tiles:
		layer.color_a = {0.62, 0.66, 0.70}
		layer.color_b = {0.32, 0.34, 0.36}
		layer.cells_x = 4
		layer.cells_y = 4
		layer.mortar = 0.08
		layer.variation = 0.2
		layer.strength = 1
	case .Grime:
		layer.color_a = {0.12, 0.10, 0.07}
		layer.scale = 3
		layer.detail = 0.5
		layer.strength = 0.7
		layer.blend = .Multiply
	case .Edge_Wear:
		layer.color_a = {0.85, 0.82, 0.74}
		layer.scale = 2
		layer.detail = 0.4
		layer.strength = 0.8
	case .Corrosion:
		layer.color_a = {0.72, 0.40, 0.18}
		layer.color_b = {0.24, 0.10, 0.05}
		layer.strength = 0.85
		layer.corrosion_amount = 0.6
		layer.corrosion_size = 4
		layer.corrosion_roughness = 0.5
		layer.corrosion_streaks = 0.4
	case .Details:
		layer.color_a = details_kind_default_color(.Rivets)
		layer.strength = 0.85
		layer.detail_kind = .Rivets
		layer.detail_size = 4
		layer.detail_spacing = 16
		layer.detail_count = 6
		layer.detail_depth = 2
	case .Paint:
		layer.strength = 1
		if width > 0 && height > 0 {
			layer.pixels = make([]u8, width * height * 4)
		}
	}
	return layer
}

doc_init :: proc(width, height: int, seed: u64) -> Document {
	if width < MIN_TEXTURE_SIZE || width > MAX_TEXTURE_SIZE ||
	   height < MIN_TEXTURE_SIZE || height > MAX_TEXTURE_SIZE {
		return Document{}
	}
	return Document{
		width  = width,
		height = height,
		seed   = seed,
	}
}

doc_destroy :: proc(doc: ^Document) {
	if doc == nil do return
	for &layer in doc.layers {
		if layer.pixels != nil {
			delete(layer.pixels)
		}
	}
	delete(doc.layers)
	delete(doc.palette)
	doc^ = Document{}
}

doc_clone :: proc(doc: ^Document, pixels := true) -> Document {
	if doc == nil do return Document{}
	out := Document{
		width       = doc.width,
		height      = doc.height,
		seed        = doc.seed,
		use_palette = doc.use_palette,
		see_through = doc.see_through,
	}
	if len(doc.layers) > 0 {
		out.layers = make([dynamic]Layer, 0, len(doc.layers))
		for layer in doc.layers {
			copied := layer
			copied.pixels = nil
			if pixels && layer.pixels != nil {
				copied.pixels = make([]u8, len(layer.pixels))
				copy(copied.pixels, layer.pixels)
			}
			append(&out.layers, copied)
		}
	}
	if len(doc.palette) > 0 {
		out.palette = make([dynamic][3]u8, 0, len(doc.palette))
		for colour in doc.palette {
			append(&out.palette, colour)
		}
	}
	return out
}

doc_add_layer :: proc(doc: ^Document, kind: Layer_Kind) -> int {
	if doc == nil do return -1
	if len(doc.layers) >= MAX_LAYERS do return -1
	layer := layer_default(kind, doc.width, doc.height)
	layer.seed_offset = u32(len(doc.layers) + 1) * u32(0x9e3779b9)
	append(&doc.layers, layer)
	return len(doc.layers) - 1
}

doc_remove_layer :: proc(doc: ^Document, index: int) -> bool {
	if doc == nil do return false
	if index < 0 || index >= len(doc.layers) do return false
	if doc.layers[index].pixels != nil {
		delete(doc.layers[index].pixels)
	}
	ordered_remove(&doc.layers, index)
	return true
}

doc_move_layer :: proc(doc: ^Document, index, delta: int) -> bool {
	if doc == nil do return false
	n := len(doc.layers)
	if index < 0 || index >= n do return false
	target := index + delta
	if target < 0 || target >= n do return false
	if target == index do return true
	moved := doc.layers[index]
	if target > index {
		for i in index ..< target {
			doc.layers[i] = doc.layers[i + 1]
		}
	} else {
		for i := index; i > target; i -= 1 {
			doc.layers[i] = doc.layers[i - 1]
		}
	}
	doc.layers[target] = moved
	return true
}

doc_find_paint :: proc(doc: ^Document) -> int {
	if doc == nil do return -1
	for i := len(doc.layers) - 1; i >= 0; i -= 1 {
		if doc.layers[i].kind == .Paint do return i
	}
	return -1
}

doc_ensure_paint :: proc(doc: ^Document) -> int {
	if doc == nil do return -1
	existing := doc_find_paint(doc)
	if existing >= 0 do return existing
	return doc_add_layer(doc, .Paint)
}
