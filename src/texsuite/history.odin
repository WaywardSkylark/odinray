// SPDX-License-Identifier: GPL-2.0-or-later
// Undo and redo. A step keeps the settings of all layers, and of the painted pixels only the tiles
// that changed, or the whole layer when it is gone from the other side of the step.
package texsuite

import "core:slice"

// What the steps may hold together; past it the oldest go, but the last one always stays.
HISTORY_BYTES :: 256 << 20

// One change, as what it takes to get to the other side of it.
History_Step :: struct {
	doc:     Document,             // painted layers have their pixels only if the other side lacks the layer
	match:   [dynamic]int,         // for each layer its index on the other side, or -1
	changes: [dynamic]Tile_Change,
	bytes:   int,
}

@(private)
Tile_Change :: struct {
	layer:  int,   // in step.doc
	tiles:  []int,
	pixels: []u8,  // TILE x TILE pixels for each tile
}

// Between undos, `before` is the document as it was at the newest change that can be undone; the
// steps lead back from there.
History :: struct {
	before:       Document,
	can_undo:     bool,
	undo_stack:   [dynamic]History_Step,
	redo_stack:   [dynamic]History_Step,
	limit, bytes: int,
}

@(private)
TILE_BYTES :: TILE * TILE * 4

@(private)
step_destroy :: proc(s: ^History_Step) {
	doc_destroy(&s.doc)
	delete(s.match)
	for c in s.changes {
		delete(c.tiles)
		delete(c.pixels)
	}
	delete(s.changes)
	s^ = {}
}

@(private)
steps_clear :: proc(steps: ^[dynamic]History_Step) {
	for &s in steps do step_destroy(&s)
	delete(steps^)
	steps^ = nil
}

@(private)
step_measure :: proc(s: ^History_Step) {
	s.bytes = size_of(History_Step) + len(s.doc.layers) * size_of(Layer) + len(s.doc.palette) * 3
	for l in s.doc.layers do s.bytes += len(l.pixels)
	for c in s.changes do s.bytes += len(c.tiles) * size_of(int) + len(c.pixels)
}

// What turns `to` back into `from`.
@(private)
step_between :: proc(from, to: ^Document) -> (s: History_Step) {
	w, h := from.width, from.height
	need := w * h * 4
	s.doc = doc_clone(from, pixels = false)
	taken: [MAX_LAYERS]bool
	for layer, i in from.layers {
		found := -1
		if layer.kind == .Paint && len(layer.pixels) == need && w == to.width && h == to.height {
			for other, j in to.layers do if !taken[j] && other.kind == .Paint && other.seed_offset == layer.seed_offset && len(other.pixels) == need {
				found, taken[j] = j, true
				break
			}
		}
		append(&s.match, found)
		if found < 0 {
			s.doc.layers[i].pixels = slice.clone(layer.pixels) if layer.pixels != nil else nil
			continue
		}
		tiles := make([dynamic]int, context.temp_allocator)
		for tile in 0 ..< (w + TILE - 1) / TILE * ((h + TILE - 1) / TILE) {
			x0, y0, x1, y1 := tile_rect(tile, w, h)
			for y in y0 ..< y1 {
				at, n := (y * w + x0) * 4, (x1 - x0) * 4
				if slice.equal(layer.pixels[at:][:n], to.layers[found].pixels[at:][:n]) do continue
				append(&tiles, tile)
				break
			}
		}
		if len(tiles) == 0 do continue
		c := Tile_Change{i, slice.clone(tiles[:]), make([]u8, len(tiles) * TILE_BYTES)}
		for tile, k in tiles do tile_swap(layer.pixels, c.pixels[k * TILE_BYTES:], w, h, tile, only_take = true)
		append(&s.changes, c)
	}
	step_measure(&s)
	return
}

@(private)
tile_swap :: proc(pixels, kept: []u8, w, h, tile: int, only_take := false) {
	x0, y0, x1, y1 := tile_rect(tile, w, h)
	for y in y0 ..< y1 {
		a, b := pixels[(y * w + x0) * 4:][:(x1 - x0) * 4], kept[(y - y0) * TILE * 4:][:(x1 - x0) * 4]
		if only_take {
			copy(b, a)
		} else {
			for &v, i in a do v, b[i] = b[i], v
		}
	}
}

// Takes the document to the other side of the step, and turns the step round.
@(private)
step_apply :: proc(s: ^History_Step, doc: ^Document) {
	there := s.doc
	back := make([dynamic]int, len(doc.layers))
	for &b in back do b = -1
	for m, i in s.match do if m >= 0 {
		there.layers[i].pixels, doc.layers[m].pixels = doc.layers[m].pixels, nil
		back[m] = i
	}
	for &c in s.changes {
		for tile, k in c.tiles do tile_swap(there.layers[c.layer].pixels, c.pixels[k * TILE_BYTES:], there.width, there.height, tile)
		c.layer = s.match[c.layer]
	}
	delete(s.match)
	s.doc, s.match = doc^, back
	doc^ = there
	step_measure(s)
}

history_init :: proc(limit := HISTORY_LIMIT, bytes := HISTORY_BYTES) -> History {
	return History{limit = max(limit, 1), bytes = bytes}
}

history_destroy :: proc(h: ^History) {
	if h == nil do return
	history_clear(h)
	h^ = History{}
}

history_clear :: proc(h: ^History) {
	if h == nil do return
	steps_clear(&h.undo_stack)
	steps_clear(&h.redo_stack)
	doc_destroy(&h.before)
	h.can_undo = false
}

// What the steps hold. The document they lead from, history.before, comes on top.
history_bytes :: proc(h: ^History) -> (n: int) {
	for s in h.undo_stack do n += s.bytes
	for s in h.redo_stack do n += s.bytes
	return
}

@(private)
history_trim :: proc(h: ^History) {
	for len(h.undo_stack) > 0 && (len(h.undo_stack) >= max(h.limit, 1) || history_bytes(h) > h.bytes) {
		step_destroy(&h.undo_stack[0])
		ordered_remove(&h.undo_stack, 0)
	}
}

// Remembers the document as it is, for the newest undo.
@(private)
history_remember :: proc(h: ^History, doc: ^Document) {
	if h.can_undo do append(&h.undo_stack, step_between(&h.before, doc))
	same := len(h.before.layers) == len(doc.layers)
	if same do for layer, i in doc.layers do if len(layer.pixels) != len(h.before.layers[i].pixels) do same = false
	if h.can_undo && same {
		// The pixels are there already: copy into them.
		fresh := doc_clone(doc, pixels = false)
		for &layer, i in fresh.layers {
			layer.pixels, h.before.layers[i].pixels = h.before.layers[i].pixels, nil
			copy(layer.pixels, doc.layers[i].pixels)
		}
		doc_destroy(&h.before)
		h.before = fresh
	} else {
		doc_destroy(&h.before)
		h.before = doc_clone(doc)
	}
	h.can_undo = true
	history_trim(h)
}

// Call before a change.
history_push :: proc(h: ^History, doc: ^Document) {
	if h == nil || doc == nil do return
	steps_clear(&h.redo_stack)
	history_remember(h, doc)
}

history_can_undo :: proc(h: ^History) -> bool {
	return h != nil && h.can_undo
}

history_can_redo :: proc(h: ^History) -> bool {
	return h != nil && len(h.redo_stack) > 0
}

history_undo_count :: proc(h: ^History) -> int {
	return len(h.undo_stack) + 1 if h.can_undo else 0
}

history_undo :: proc(h: ^History, doc: ^Document) -> bool {
	if h == nil || doc == nil || !h.can_undo do return false
	step := step_between(&h.before, doc)
	step_apply(&step, doc)
	append(&h.redo_stack, step)
	if len(h.undo_stack) == 0 {
		doc_destroy(&h.before)
		h.can_undo = false
		return true
	}
	older := pop(&h.undo_stack)
	step_apply(&older, &h.before)
	step_destroy(&older)
	return true
}

history_redo :: proc(h: ^History, doc: ^Document) -> bool {
	if h == nil || doc == nil || len(h.redo_stack) == 0 do return false
	step := pop(&h.redo_stack)
	defer step_destroy(&step)
	history_remember(h, doc)
	step_apply(&step, doc)
	return true
}
