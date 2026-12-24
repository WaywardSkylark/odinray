// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:slice"
import "core:testing"
import "src:texsuite"

@(private = "file")
expect_doc_state :: proc(t: ^testing.T, doc, expected: ^texsuite.Document, expected_px: []u8, label: string) {
	testing.expectf(t, suite_document_equal(doc, expected), "%s: document fields or pixels differ", label)
	px := texsuite.render(doc)
	defer delete(px)
	testing.expectf(t, slice.equal(px, expected_px), "%s: render bytes differ", label)
}

@(private = "file")
expect_paint_state :: proc(t: ^testing.T, doc: ^texsuite.Document, expected_pixels, expected_px: []u8, label: string) {
	idx := texsuite.doc_find_paint(doc)
	if testing.expectf(t, idx >= 0, "%s: paint layer missing", label) {
		testing.expectf(t, slice.equal(doc.layers[idx].pixels, expected_pixels), "%s: paint pixels differ", label)
	}
	px := texsuite.render(doc)
	defer delete(px)
	testing.expectf(t, slice.equal(px, expected_px), "%s: render bytes differ", label)
}

@(test)
history_restores_exact_document_and_render_through_multiple_steps :: proc(t: ^testing.T) {
	doc := suite_build_rich_doc(false, u64(0x1122334455667788))
	defer texsuite.doc_destroy(&doc)
	history := texsuite.history_init(8)
	defer texsuite.history_destroy(&history)

	baseline := texsuite.doc_clone(&doc)
	defer texsuite.doc_destroy(&baseline)
	base_px := texsuite.render(&doc)
	defer delete(base_px)

	testing.expect(t, !texsuite.history_can_undo(&history) && !texsuite.history_can_redo(&history), "new history is empty")
	texsuite.history_push(&history, &doc)
	testing.expect(t, texsuite.history_can_undo(&history) && !texsuite.history_can_redo(&history), "push enables undo")

	// State 1: seed, use_palette, layer flags/strength, new layer, new palette entry, new paint.
	doc.seed += 1
	doc.use_palette = !doc.use_palette
	doc.layers[0].strength = 0.37
	doc.layers[1].on = false
	_ = texsuite.doc_add_layer(&doc, .Flat)
	_ = texsuite.palette_add(&doc.palette, {77, 88, 99})
	paint_idx := texsuite.doc_find_paint(&doc)
	if paint_idx >= 0 {
		texsuite.brush_stamp(&doc.layers[paint_idx], doc.width, doc.height, 1, 1, 3, {255, 255, 0})
	}
	state1 := texsuite.doc_clone(&doc)
	defer texsuite.doc_destroy(&state1)
	state1_px := texsuite.render(&doc)
	defer delete(state1_px)
	testing.expect(t, !suite_document_equal(&doc, &baseline), "state 1 differs from baseline")
	texsuite.history_push(&history, &doc)

	// State 2: more seed, layer visibility, blend, palette removal and another paint fill.
	doc.seed += 100
	doc.layers[2].on = false
	doc.layers[3].blend = .Add
	_ = texsuite.palette_remove(&doc.palette, 0)
	paint_idx = texsuite.doc_find_paint(&doc)
	if paint_idx >= 0 {
		_ = texsuite.flood_fill(&doc.layers[paint_idx], doc.width, doc.height, 0, doc.height - 1, {1, 2, 3})
	}
	state2 := texsuite.doc_clone(&doc)
	defer texsuite.doc_destroy(&state2)
	state2_px := texsuite.render(&doc)
	defer delete(state2_px)

	testing.expect(t, texsuite.history_undo(&history, &doc), "first undo succeeds")
	expect_doc_state(t, &doc, &state1, state1_px, "undo to state 1")
	testing.expect(t, texsuite.history_can_redo(&history), "undo enables redo")

	testing.expect(t, texsuite.history_undo(&history, &doc), "second undo succeeds")
	expect_doc_state(t, &doc, &baseline, base_px, "undo to baseline")
	testing.expect(t, !texsuite.history_can_undo(&history), "undo stack is empty")
	testing.expect(t, !texsuite.history_undo(&history, &doc), "undo on empty returns false")
	expect_doc_state(t, &doc, &baseline, base_px, "failed undo leaves document untouched")

	testing.expect(t, texsuite.history_redo(&history, &doc), "first redo succeeds")
	expect_doc_state(t, &doc, &state1, state1_px, "redo to state 1")

	testing.expect(t, texsuite.history_redo(&history, &doc), "second redo succeeds")
	expect_doc_state(t, &doc, &state2, state2_px, "redo to state 2")
	testing.expect(t, !texsuite.history_can_redo(&history), "redo stack is empty")
	testing.expect(t, !texsuite.history_redo(&history, &doc), "redo on empty returns false")
	expect_doc_state(t, &doc, &state2, state2_px, "failed redo leaves document untouched")
}

@(test)
new_push_clears_redo :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(8, 8, 1)
	defer texsuite.doc_destroy(&doc)
	history := texsuite.history_init(4)
	defer texsuite.history_destroy(&history)

	doc.seed = 1
	texsuite.history_push(&history, &doc)
	doc.seed = 2
	testing.expect(t, texsuite.history_undo(&history, &doc), "undo prepares a redo entry")
	testing.expect(t, doc.seed == 1 && texsuite.history_can_redo(&history), "undo restored the old seed and has redo")

	doc.seed = 3
	texsuite.history_push(&history, &doc)
	testing.expect(t, !texsuite.history_can_redo(&history), "a new push clears the redo stack")
	testing.expect(t, !texsuite.history_redo(&history, &doc), "redo after a new push returns false")
	testing.expect(t, doc.seed == 3, "failed redo leaves the new state")
}

@(test)
history_limit_drops_the_oldest_snapshots :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(8, 8, 0)
	defer texsuite.doc_destroy(&doc)
	history := texsuite.history_init(3)
	defer texsuite.history_destroy(&history)

	for v in 1 ..= 5 {
		doc.seed = u64(v)
		texsuite.history_push(&history, &doc)
	}
	doc.seed = 99

	// Pushes 1 and 2 fell off the back; only snapshots 3, 4 and 5 remain.
	for want in ([3]u64{5, 4, 3}) {
		if !testing.expect(t, texsuite.history_undo(&history, &doc), "limited undo still has a snapshot") do return
		testing.expectf(t, doc.seed == want, "limited undo got seed %d, expected %d", doc.seed, want)
	}
	testing.expect(t, !texsuite.history_can_undo(&history), "the oldest snapshots were dropped")
	testing.expect(t, !texsuite.history_undo(&history, &doc), "undo past the limit returns false")
	testing.expect(t, doc.seed == 3, "limited undo left seed 3")

	for want in ([3]u64{4, 5, 99}) {
		if !testing.expect(t, texsuite.history_redo(&history, &doc), "limited redo has a snapshot") do return
		testing.expectf(t, doc.seed == want, "limited redo got seed %d, expected %d", doc.seed, want)
	}
	testing.expect(t, !texsuite.history_can_redo(&history), "redo stack is exhausted")
}

@(test)
history_empty_and_destroy_are_safe :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(4, 4, 1)
	defer texsuite.doc_destroy(&doc)
	empty_history := texsuite.history_init()
	testing.expect(t, !texsuite.history_can_undo(&empty_history) && !texsuite.history_can_redo(&empty_history), "fresh history is empty")
	testing.expect(t, !texsuite.history_undo(&empty_history, &doc), "undo on fresh history returns false")
	testing.expect(t, !texsuite.history_redo(&empty_history, &doc), "redo on fresh history returns false")
	texsuite.history_push(&empty_history, &doc)
	doc.seed = 77
	texsuite.history_clear(&empty_history)
	testing.expect(t, !texsuite.history_can_undo(&empty_history) && !texsuite.history_can_redo(&empty_history), "clear empties both stacks")
	texsuite.history_push(&empty_history, &doc)
	texsuite.history_destroy(&empty_history)
	testing.expect(t, len(empty_history.undo_stack) == 0 && len(empty_history.redo_stack) == 0, "destroy empties the stacks")
}

@(test)
paint_strokes_undo_and_redo_pixel_for_pixel :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(16, 16, 5)
	defer texsuite.doc_destroy(&doc)
	paint_idx := texsuite.doc_ensure_paint(&doc)
	if !testing.expect(t, paint_idx >= 0) do return
	layer := &doc.layers[paint_idx]
	original_pixels := make([]u8, len(layer.pixels))
	defer delete(original_pixels)
	copy(original_pixels, layer.pixels)
	original_px := texsuite.render(&doc)
	defer delete(original_px)

	history := texsuite.history_init(8)
	defer texsuite.history_destroy(&history)
	texsuite.history_push(&history, &doc)

	texsuite.brush_line(layer, 16, 16, 1, 1, 5, 1, 1, {255, 0, 0})
	stroke_pixels := make([]u8, len(layer.pixels))
	defer delete(stroke_pixels)
	copy(stroke_pixels, layer.pixels)
	stroke_px := texsuite.render(&doc)
	defer delete(stroke_px)
	texsuite.history_push(&history, &doc)

	changed := texsuite.flood_fill(layer, 16, 16, 0, 0, {0, 0, 255})
	testing.expectf(t, changed == 16 * 16 - 5, "fill changed %d pixels, expected 251", changed)
	fill_pixels := make([]u8, len(layer.pixels))
	defer delete(fill_pixels)
	copy(fill_pixels, layer.pixels)
	fill_px := texsuite.render(&doc)
	defer delete(fill_px)
	testing.expect(t, !slice.equal(fill_pixels, stroke_pixels), "fill changed the paint pixels")
	testing.expect(t, !slice.equal(fill_pixels, original_pixels), "fill changed the starting pixels")

	testing.expect(t, texsuite.history_undo(&history, &doc), "undo after fill succeeds")
	expect_paint_state(t, &doc, stroke_pixels, stroke_px, "undo fill")
	testing.expect(t, texsuite.history_undo(&history, &doc), "undo after stroke succeeds")
	expect_paint_state(t, &doc, original_pixels, original_px, "undo stroke")
	testing.expect(t, texsuite.history_redo(&history, &doc), "redo stroke succeeds")
	expect_paint_state(t, &doc, stroke_pixels, stroke_px, "redo stroke")
	testing.expect(t, texsuite.history_redo(&history, &doc), "redo fill succeeds")
	expect_paint_state(t, &doc, fill_pixels, fill_px, "redo fill")
}
