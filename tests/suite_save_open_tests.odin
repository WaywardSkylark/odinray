// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:testing"
import "src:texsuite"

@(private = "file")
expect_load_doc_fails :: proc(t: ^testing.T, path, what: string) {
	doc, ok, message := texsuite.load_doc(path)
	testing.expectf(t, !ok, "%s: expected load_doc to fail", what)
	testing.expectf(t, len(message) > 0, "%s: expected a non-empty message", what)
	testing.expectf(t, doc.width == 0 && doc.height == 0 && len(doc.layers) == 0 && len(doc.palette) == 0,
		"%s: failed load returns an empty document", what)
	texsuite.doc_destroy(&doc)
}

@(test)
rich_document_roundtrips_through_save_and_load :: proc(t: ^testing.T) {
	dir := suite_temp_dir("save_open_rich")
	defer suite_temp_cleanup(dir)

	for use_palette in ([2]bool{false, true}) {
		doc := suite_build_rich_doc(use_palette)
		testing.expectf(t, len(doc.layers) == 7 && len(doc.palette) == 6, "rich fixture has all layers and palette")
		paint_idx := texsuite.doc_find_paint(&doc)
		if testing.expect(t, paint_idx >= 0) {
			has_paint := false
			pixels := doc.layers[paint_idx].pixels
			for i := 3; i < len(pixels); i += 4 {
				if pixels[i] != 0 {
					has_paint = true
					break
				}
			}
			testing.expect(t, has_paint, "rich fixture has painted pixels")
		}

		path := fmt.aprintf("%s/rich-palette-%v.txlab", dir, use_palette)
		ok, message := texsuite.save_doc(&doc, path, false)
		testing.expectf(t, ok && len(message) == 0, "save_doc failed: %s", message)

		loaded, load_ok, load_message := texsuite.load_doc(path)
		testing.expectf(t, load_ok && len(load_message) == 0, "load_doc failed: %s", load_message)
		if load_ok {
			testing.expect(t, loaded.width == doc.width && loaded.height == doc.height, "size matches")
			testing.expectf(t, loaded.seed == doc.seed && loaded.seed == u64(0xFEDCBA9876543210),
				"large seed roundtrips: got %d", loaded.seed)
			testing.expect(t, loaded.use_palette == use_palette, "use_palette flag matches")
			testing.expectf(t, len(loaded.layers) == len(doc.layers), "layer count %d vs %d", len(loaded.layers), len(doc.layers))
			testing.expect(t, len(loaded.palette) == len(doc.palette), "palette length matches")
			testing.expect(t, suite_document_equal(&doc, &loaded), "all document fields and pixels match")
			if len(loaded.layers) == len(doc.layers) {
				for i in 0 ..< len(doc.layers) {
					testing.expectf(t, loaded.layers[i].kind == doc.layers[i].kind &&
						loaded.layers[i].strength == doc.layers[i].strength &&
						loaded.layers[i].blend == doc.layers[i].blend &&
						loaded.layers[i].on == doc.layers[i].on,
						"layer %d fields match", i)
					testing.expectf(t, slice.equal(loaded.layers[i].pixels, doc.layers[i].pixels),
						"layer %d paint pixels match", i)
				}
			}
			before := texsuite.render(&doc)
			after := texsuite.render(&loaded)
			testing.expect(t, slice.equal(before, after), "render bytes match after reload")
			delete(before)
			delete(after)
		}
		texsuite.doc_destroy(&loaded)
		delete(path)
		texsuite.doc_destroy(&doc)
	}
}

@(test)
save_doc_refuses_overwrite_then_allows_it :: proc(t: ^testing.T) {
	dir := suite_temp_dir("save_open_overwrite")
	defer suite_temp_cleanup(dir)
	doc := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&doc)
	path := fmt.aprintf("%s/overwrite.txlab", dir)
	defer delete(path)

	ok, message := texsuite.save_doc(&doc, path, false)
	testing.expectf(t, ok && len(message) == 0, "initial save failed: %s", message)
	original_bytes, read_err := os.read_entire_file(path, context.allocator)
	defer delete(original_bytes)
	if !testing.expect(t, read_err == nil) do return

	doc.seed += 12345
	doc.layers[0].strength = 0.42
	_ = texsuite.palette_add(&doc.palette, {123, 45, 67})

	refused, refused_message := texsuite.save_doc(&doc, path, false)
	testing.expectf(t, !refused && len(refused_message) > 0, "overwrite refusal has a message")
	after_refusal, after_err := os.read_entire_file(path, context.allocator)
	defer delete(after_refusal)
	testing.expect(t, after_err == nil && slice.equal(after_refusal, original_bytes), "refusal leaves file bytes unchanged")

	replaced, replaced_message := texsuite.save_doc(&doc, path, true)
	testing.expectf(t, replaced && len(replaced_message) == 0, "overwrite save failed: %s", replaced_message)
	loaded, load_ok, load_message := texsuite.load_doc(path)
	defer texsuite.doc_destroy(&loaded)
	testing.expectf(t, load_ok && len(load_message) == 0, "reloaded overwritten file failed: %s", load_message)
	testing.expect(t, suite_document_equal(&doc, &loaded), "overwritten document matches the new state")
}

@(test)
load_doc_rejects_missing_garbage_truncated_and_bad_header_files :: proc(t: ^testing.T) {
	dir := suite_temp_dir("save_open_bad")
	defer suite_temp_cleanup(dir)

	missing := fmt.aprintf("%s/missing.txlab", dir)
	defer delete(missing)
	expect_load_doc_fails(t, missing, "missing file")

	empty_path := fmt.aprintf("%s/empty.txlab", dir)
	defer delete(empty_path)
	testing.expect(t, suite_write_text(empty_path, ""), "write empty document file")
	expect_load_doc_fails(t, empty_path, "empty document file")

	blank_path := fmt.aprintf("%s/blank.txlab", dir)
	defer delete(blank_path)
	testing.expect(t, suite_write_text(blank_path, "\n   \n"), "write blank document file")
	expect_load_doc_fails(t, blank_path, "blank document file")

	garbage_path := fmt.aprintf("%s/garbage.txlab", dir)
	defer delete(garbage_path)
	testing.expect(t, suite_write_text(garbage_path, "this is not a texlab document\n"), "write garbage document")
	expect_load_doc_fails(t, garbage_path, "garbage file")

	bad_magic_path := fmt.aprintf("%s/bad_magic.txlab", dir)
	defer delete(bad_magic_path)
	testing.expect(t, suite_write_text(bad_magic_path, "nottexlab 1\nwidth 8\nheight 8\nseed 1\nuse_palette 0\npalette_count 0\nlayer_count 0\n"),
		"write bad magic document")
	expect_load_doc_fails(t, bad_magic_path, "bad magic")

	bad_version_path := fmt.aprintf("%s/bad_version.txlab", dir)
	defer delete(bad_version_path)
	testing.expect(t, suite_write_text(bad_version_path, "texlab 2\nwidth 8\nheight 8\nseed 1\nuse_palette 0\npalette_count 0\nlayer_count 0\n"),
		"write bad version document")
	expect_load_doc_fails(t, bad_version_path, "bad version")

	valid_path := fmt.aprintf("%s/valid.txlab", dir)
	defer delete(valid_path)
	doc := texsuite.doc_init(16, 16, 77)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Noise)
	ok, message := texsuite.save_doc(&doc, valid_path, false)
	testing.expectf(t, ok && len(message) == 0, "valid save failed: %s", message)
	data, read_err := os.read_entire_file(valid_path, context.allocator)
	defer delete(data)
	if testing.expect(t, read_err == nil && len(data) > 20) {
		truncated_path := fmt.aprintf("%s/truncated.txlab", dir)
		defer delete(truncated_path)
		half := len(data) / 2
		testing.expect(t, os.write_entire_file(truncated_path, data[:half]) == nil, "write truncated document")
		expect_load_doc_fails(t, truncated_path, "truncated file")
	}
}

@(test)
empty_document_and_paths_with_spaces_roundtrip :: proc(t: ^testing.T) {
	dir := suite_temp_dir("save open spaces")
	defer suite_temp_cleanup(dir)

	// A document with no layers and no palette is still a valid file.
	empty_doc := texsuite.doc_init(16, 16, 7)
	defer texsuite.doc_destroy(&empty_doc)
	empty_path := fmt.aprintf("%s/empty texture.txlab", dir)
	defer delete(empty_path)
	ok, message := texsuite.save_doc(&empty_doc, empty_path, false)
	testing.expectf(t, ok && len(message) == 0, "empty document save failed: %s", message)
	loaded_empty, load_ok, load_message := texsuite.load_doc(empty_path)
	defer texsuite.doc_destroy(&loaded_empty)
	testing.expectf(t, load_ok && len(load_message) == 0, "empty document load failed: %s", load_message)
	testing.expect(t, suite_document_equal(&empty_doc, &loaded_empty), "empty document fields match")

	// A rich document saved under a path containing spaces.
	rich := suite_build_rich_doc(true)
	defer texsuite.doc_destroy(&rich)
	spaced_path := fmt.aprintf("%s/my texture 01.txlab", dir)
	defer delete(spaced_path)
	ok2, message2 := texsuite.save_doc(&rich, spaced_path, false)
	testing.expectf(t, ok2 && len(message2) == 0, "spaced path save failed: %s", message2)
	loaded_rich, load2_ok, load2_message := texsuite.load_doc(spaced_path)
	defer texsuite.doc_destroy(&loaded_rich)
	testing.expectf(t, load2_ok && len(load2_message) == 0, "spaced path load failed: %s", load2_message)
	testing.expect(t, suite_document_equal(&rich, &loaded_rich), "spaced path roundtrip matches")
}
