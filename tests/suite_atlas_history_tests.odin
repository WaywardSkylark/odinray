// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:slice"
import "core:testing"
import "src:texsuite"

@(test)
atlas_history_restores_exact_atlas_pixels_and_settings :: proc(t: ^testing.T) {
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 2
	_ = atlas_test_add_mem_picture(&a, "first", 6, 4, 1)
	_ = atlas_test_add_mem_picture(&a, "second", 4, 6, 2)
	baseline := texsuite.atlas_clone(&a)
	defer texsuite.atlas_destroy(&baseline)
	base_pack, base_ok, _ := texsuite.atlas_pack(&baseline)
	defer texsuite.atlas_pack_destroy(&base_pack)
	if !testing.expect(t, base_ok) do return

	h := texsuite.atlas_history_init(8)
	defer texsuite.atlas_history_destroy(&h)
	testing.expect(t, !texsuite.atlas_history_can_undo(&h) && !texsuite.atlas_history_can_redo(&h), "fresh atlas history is empty")
	texsuite.atlas_history_push(&h, &a)
	testing.expect(t, texsuite.atlas_history_can_undo(&h) && !texsuite.atlas_history_can_redo(&h), "push enables undo")

	// State 1: picture added, padding and fixed size settings changed.
	_ = atlas_test_add_mem_picture(&a, "third", 7, 3, 3)
	a.padding = 5
	a.size_mode = .Fixed
	a.fixed_size = 128
	state1 := texsuite.atlas_clone(&a)
	defer texsuite.atlas_destroy(&state1)
	state1_pack, s1_ok, _ := texsuite.atlas_pack(&state1)
	defer texsuite.atlas_pack_destroy(&state1_pack)
	testing.expect(t, s1_ok && !texsuite.atlas_equal(&a, &baseline), "state 1 differs from baseline")
	texsuite.atlas_history_push(&h, &a)

	// State 2: picture removed, settings changed back, and another picture renamed.
	testing.expect(t, texsuite.atlas_remove_picture(&a, 1), "remove picture for state 2")
	a.padding = 0
	a.size_mode = .Auto
	testing.expect(t, texsuite.atlas_rename_picture(&a, 0, "renamed"), "rename for state 2")
	state2 := texsuite.atlas_clone(&a)
	defer texsuite.atlas_destroy(&state2)
	state2_pack, s2_ok, _ := texsuite.atlas_pack(&state2)
	defer texsuite.atlas_pack_destroy(&state2_pack)
	testing.expect(t, s2_ok, "state 2 packs")

	testing.expect(t, texsuite.atlas_history_undo(&h, &a), "first undo")
	testing.expectf(t, texsuite.atlas_equal(&a, &state1), "undo to state 1 differs")
	pack_undo1, u1_ok, _ := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack_undo1)
	testing.expect(t, u1_ok && atlas_test_pack_equal(&pack_undo1, &state1_pack), "undo to state 1 restores packing")

	testing.expect(t, texsuite.atlas_history_undo(&h, &a), "second undo")
	testing.expectf(t, texsuite.atlas_equal(&a, &baseline), "undo to baseline differs")
	pack_undo2, u2_ok, _ := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack_undo2)
	testing.expect(t, u2_ok && atlas_test_pack_equal(&pack_undo2, &base_pack), "undo to baseline restores packing")
	testing.expect(t, !texsuite.atlas_history_can_undo(&h), "undo stack is empty")
	testing.expect(t, !texsuite.atlas_history_undo(&h, &a), "undo on empty returns false")
	testing.expect(t, texsuite.atlas_equal(&a, &baseline), "failed undo leaves atlas unchanged")

	testing.expect(t, texsuite.atlas_history_redo(&h, &a), "first redo")
	testing.expectf(t, texsuite.atlas_equal(&a, &state1), "redo to state 1 differs")
	pack_redo1, r1_ok, _ := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack_redo1)
	testing.expect(t, r1_ok && atlas_test_pack_equal(&pack_redo1, &state1_pack), "redo to state 1 restores packing")

	testing.expect(t, texsuite.atlas_history_redo(&h, &a), "second redo")
	testing.expectf(t, texsuite.atlas_equal(&a, &state2), "redo to state 2 differs")
	pack_redo2, r2_ok, _ := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack_redo2)
	testing.expect(t, r2_ok && atlas_test_pack_equal(&pack_redo2, &state2_pack), "redo to state 2 restores packing")
	testing.expect(t, !texsuite.atlas_history_can_redo(&h), "redo stack is empty")
	testing.expect(t, !texsuite.atlas_history_redo(&h, &a), "redo on empty returns false")
	testing.expect(t, texsuite.atlas_equal(&a, &state2), "failed redo leaves atlas unchanged")
}

@(test)
atlas_history_new_push_clears_redo_and_limit_drops_oldest :: proc(t: ^testing.T) {
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	h := texsuite.atlas_history_init(4)
	defer texsuite.atlas_history_destroy(&h)
	texsuite.atlas_history_push(&h, &a)
	a.padding = 1
	testing.expect(t, texsuite.atlas_history_undo(&h, &a), "undo prepares a redo entry")
	testing.expect(t, a.padding == texsuite.ATLAS_DEFAULT_PADDING && texsuite.atlas_history_can_redo(&h), "undo restored padding and has redo")
	a.padding = 2
	texsuite.atlas_history_push(&h, &a)
	testing.expect(t, !texsuite.atlas_history_can_redo(&h), "new push clears redo")
	testing.expect(t, !texsuite.atlas_history_redo(&h, &a), "redo after new push returns false")
	testing.expect(t, a.padding == 2, "failed redo leaves the new state")

	limited := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&limited)
	lh := texsuite.atlas_history_init(3)
	defer texsuite.atlas_history_destroy(&lh)
	for v in 1 ..= 5 {
		limited.padding = v
		texsuite.atlas_history_push(&lh, &limited)
	}
	limited.padding = 7
	for want in ([3]int{5, 4, 3}) {
		if !testing.expect(t, texsuite.atlas_history_undo(&lh, &limited), "limited undo has a snapshot") do return
		testing.expectf(t, limited.padding == want, "limited undo got padding %d, expected %d", limited.padding, want)
	}
	testing.expect(t, !texsuite.atlas_history_can_undo(&lh), "oldest snapshots were dropped")
	testing.expect(t, !texsuite.atlas_history_undo(&lh, &limited), "undo past limit false")
	testing.expect(t, limited.padding == 3, "failed limited undo leaves state")
	for want in ([3]int{4, 5, 7}) {
		if !testing.expect(t, texsuite.atlas_history_redo(&lh, &limited), "limited redo has a snapshot") do return
		testing.expectf(t, limited.padding == want, "limited redo got padding %d, expected %d", limited.padding, want)
	}
	testing.expect(t, !texsuite.atlas_history_can_redo(&lh), "redo exhausted")
}

@(test)
atlas_history_clear_destroy_and_nil_guards_are_safe :: proc(t: ^testing.T) {
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	h := texsuite.atlas_history_init()
	defer texsuite.atlas_history_destroy(&h)
	texsuite.atlas_history_push(&h, &a)
	a.padding = 4
	texsuite.atlas_history_push(&h, &a)
	texsuite.atlas_history_clear(&h)
	testing.expect(t, !texsuite.atlas_history_can_undo(&h) && !texsuite.atlas_history_can_redo(&h), "clear empties both stacks")
	texsuite.atlas_history_push(&h, &a)
	testing.expect(t, texsuite.atlas_history_can_undo(&h), "push after clear works")
	texsuite.atlas_history_destroy(&h)
	testing.expect(t, len(h.undo_stack) == 0 && len(h.redo_stack) == 0, "destroy empties stacks")

	texsuite.atlas_history_push(nil, &a)
	texsuite.atlas_history_push(&h, nil)
	texsuite.atlas_history_clear(nil)
	texsuite.atlas_history_destroy(nil)
	testing.expect(t, !texsuite.atlas_history_undo(nil, &a) && !texsuite.atlas_history_redo(nil, &a), "nil history undo/redo false")
	testing.expect(t, !texsuite.atlas_history_undo(&h, nil) && !texsuite.atlas_history_redo(&h, nil), "nil atlas undo/redo false")
	testing.expect(t, !texsuite.atlas_history_can_undo(nil) && !texsuite.atlas_history_can_redo(nil), "nil history can checks false")

	zero := texsuite.atlas_history_init(0)
	testing.expectf(t, zero.limit == 1, "history_init(0) limit is %d, expected 1", zero.limit)
	texsuite.atlas_history_destroy(&zero)
}

@(test)
atlas_history_pushes_share_pixel_buffers_without_copying :: proc(t: ^testing.T) {
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 2
	sizes := [4][2]int{{7, 5}, {4, 9}, {6, 6}, {3, 3}}
	for size, i in sizes {
		_ = atlas_test_add_mem_picture(&a, fmt.tprintf("shared %d", i), size[0], size[1], u8(40 + i))
	}
	n := len(a.pictures)
	base_pixels := make([][]u8, n)
	defer delete(base_pixels)
	for i in 0 ..< n {
		base_pixels[i] = a.pictures[i].pixels
		testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[i]) == 1,
			"fresh picture %d refcount is %d, expected 1", i, texsuite.atlas_picture_refs(&a.pictures[i]))
		testing.expect(t, a.pictures[i].pixels_ref != nil, "fresh picture is adopted with a pixels_ref")
	}

	h := texsuite.atlas_history_init(64)
	texsuite.atlas_history_push(&h, &a)
	for i in 0 ..< 32 {
		a.padding = (i + 1) % 17
		if i % 2 == 0 {
			a.size_mode = .Fixed
		} else {
			a.size_mode = .Auto
		}
		a.fixed_size = 64 << uint((i % 4) + 1)
		texsuite.atlas_history_push(&h, &a)
	}
	testing.expectf(t, len(h.undo_stack) == 33, "expected 33 snapshots, got %d", len(h.undo_stack))
	expected_refs := 1 + len(h.undo_stack)
	for i in 0 ..< n {
		testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[i]) == expected_refs,
			"live picture %d refcount is %d, expected %d", i, texsuite.atlas_picture_refs(&a.pictures[i]), expected_refs)
		testing.expectf(t, raw_data(a.pictures[i].pixels) == raw_data(base_pixels[i]),
			"live picture %d pixel buffer changed", i)
	}
	for &snapshot in h.undo_stack {
		testing.expectf(t, len(snapshot.pictures) == n, "snapshot has %d pictures, expected %d", len(snapshot.pictures), n)
		if len(snapshot.pictures) != n do continue
		for i in 0 ..< n {
			pic := &snapshot.pictures[i]
			testing.expectf(t, raw_data(pic.pixels) == raw_data(base_pixels[i]),
				"snapshot picture %d points at a new pixel array", i)
			testing.expectf(t, pic.pixels_ref == a.pictures[i].pixels_ref,
				"snapshot picture %d does not share the pixels_ref pointer", i)
			testing.expectf(t, texsuite.atlas_picture_refs(pic) == expected_refs,
				"snapshot picture %d refcount is %d, expected %d", i, texsuite.atlas_picture_refs(pic), expected_refs)
		}
	}
	texsuite.atlas_history_destroy(&h)
	for i in 0 ..< n {
		testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[i]) == 1,
			"after history destroy, picture %d refcount is %d, expected 1", i, texsuite.atlas_picture_refs(&a.pictures[i]))
		testing.expectf(t, raw_data(a.pictures[i].pixels) == raw_data(base_pixels[i]),
			"after history destroy, picture %d still uses its original buffer", i)
	}
}

@(test)
atlas_remove_undo_redo_keeps_removed_pixels_alive_in_history :: proc(t: ^testing.T) {
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	_ = atlas_test_add_mem_picture(&a, "one", 5, 4, 71)
	_ = atlas_test_add_mem_picture(&a, "two", 6, 3, 72)
	_ = atlas_test_add_mem_picture(&a, "three", 4, 6, 73)
	h := texsuite.atlas_history_init(8)
	defer texsuite.atlas_history_destroy(&h)

	removed_slice := a.pictures[1].pixels
	removed_ref := a.pictures[1].pixels_ref
	removed_copy := make([]u8, len(removed_slice))
	defer delete(removed_copy)
	copy(removed_copy, removed_slice)
	testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[1]) == 1, "removed picture starts with refcount 1")

	texsuite.atlas_history_push(&h, &a)
	testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[1]) == 2, "history push shares the picture buffer")
	testing.expect(t, texsuite.atlas_remove_picture(&a, 1), "remove the middle picture")
	testing.expectf(t, len(a.pictures) == 2, "two pictures remain after remove")
	testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[1]) == 2, "remaining picture is shared with history")
	if testing.expect(t, len(h.undo_stack) == 1 && len(h.undo_stack[0].pictures) == 3) {
		snap_pic := &h.undo_stack[0].pictures[1]
		testing.expectf(t, raw_data(snap_pic.pixels) == raw_data(removed_slice), "history snapshot keeps the removed pixel slice")
		testing.expectf(t, slice.equal(snap_pic.pixels, removed_copy), "history snapshot keeps removed pixel bytes")
		testing.expectf(t, texsuite.atlas_picture_refs(snap_pic) == 1, "removed picture is owned only by the history snapshot")
	}

	testing.expect(t, texsuite.atlas_history_undo(&h, &a), "undo restores the removed picture")
	testing.expectf(t, len(a.pictures) == 3, "three pictures restored after undo, got %d", len(a.pictures))
	if len(a.pictures) == 3 {
		restored := &a.pictures[1]
		testing.expectf(t, restored.name == "two", "restored picture name is %q", restored.name)
		testing.expectf(t, raw_data(restored.pixels) == raw_data(removed_slice),
			"restored picture reuses the original shared pixel buffer")
		testing.expectf(t, restored.pixels_ref == removed_ref,
			"restored picture reuses the original pixels_ref pointer")
		testing.expectf(t, texsuite.atlas_picture_refs(restored) == 1,
			"restored picture is owned by the live atlas, refs=%d", texsuite.atlas_picture_refs(restored))
		testing.expectf(t, slice.equal(restored.pixels, removed_copy), "restored picture bytes match the original")
	}

	testing.expect(t, texsuite.atlas_history_redo(&h, &a), "redo removes the picture again")
	testing.expectf(t, len(a.pictures) == 2, "two pictures after redo, got %d", len(a.pictures))
	if len(h.undo_stack) > 0 {
		last_undo := &h.undo_stack[len(h.undo_stack) - 1]
		if testing.expectf(t, len(last_undo.pictures) == 3, "undo stack keeps three-picture snapshot, got %d", len(last_undo.pictures)) {
			held := &last_undo.pictures[1]
			testing.expectf(t, raw_data(held.pixels) == raw_data(removed_slice) && slice.equal(held.pixels, removed_copy),
				"removed pixels stay alive in history after redo")
			testing.expectf(t, texsuite.atlas_picture_refs(held) >= 1, "removed pixels still referenced")
		}
	}
	testing.expect(t, texsuite.atlas_history_undo(&h, &a), "undo restores removed picture again")
	testing.expectf(t, len(a.pictures) == 3, "three pictures after second undo")
	if len(a.pictures) == 3 {
		testing.expectf(t, slice.equal(a.pictures[1].pixels, removed_copy), "second restore keeps exact removed pixels")
	}
}
