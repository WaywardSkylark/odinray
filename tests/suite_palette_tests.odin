// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:texsuite"

@(private = "file")
palette_load_fails :: proc(t: ^testing.T, path, what: string) {
	pal, ok, message := texsuite.palette_load(path)
	delete(pal)
	testing.expectf(t, !ok, "%s: expected load to fail", what)
	testing.expectf(t, len(message) > 0, "%s: expected a non-empty message", what)
}

@(private = "file")
palette_has_colour :: proc(palette: [][3]u8, colour: [3]u8) -> bool {
	for entry in palette {
		if entry == colour do return true
	}
	return false
}

@(test)
palette_add_dedupes_and_remove_shifts :: proc(t: ^testing.T) {
	pal := make([dynamic][3]u8)
	defer delete(pal)
	no_pal: ^[dynamic][3]u8 = nil
	testing.expect(t, texsuite.palette_add(no_pal, {1, 2, 3}) == -1, "palette_add on nil returns -1")
	testing.expect(t, !texsuite.palette_remove(no_pal, 0), "palette_remove on nil returns false")

	testing.expect(t, texsuite.palette_add(&pal, {255, 0, 0}) == 0, "first colour gets index 0")
	testing.expect(t, texsuite.palette_add(&pal, {0, 255, 0}) == 1, "second colour gets index 1")
	testing.expect(t, texsuite.palette_add(&pal, {255, 0, 0}) == 0, "duplicate returns its existing index")
	testing.expect(t, len(pal) == 2, "duplicate is not appended")
	testing.expect(t, texsuite.palette_add(&pal, {0, 0, 255}) == 2, "third colour gets index 2")
	testing.expect(t, len(pal) == 3, "three colours stored")

	testing.expect(t, !texsuite.palette_remove(&pal, -1), "negative remove index is refused")
	testing.expect(t, !texsuite.palette_remove(&pal, 3), "past-the-end remove index is refused")
	testing.expect(t, texsuite.palette_remove(&pal, 1), "removing a valid index succeeds")
	testing.expect(t, len(pal) == 2, "one colour removed")
	testing.expect(t, pal[0] == [3]u8{255, 0, 0} && pal[1] == [3]u8{0, 0, 255}, "remove keeps order")
	testing.expect(t, texsuite.palette_add(&pal, {0, 255, 0}) == 2, "append after remove uses the end")

	// Maximum palette capacity and dedupe at the limit.
	full := make([dynamic][3]u8)
	defer delete(full)
	for i in 0 ..< texsuite.MAX_PALETTE {
		colour := [3]u8{u8(i), u8(i / 3), u8(i * 7)}
		idx := texsuite.palette_add(&full, colour)
		if idx != i {
			testing.expectf(t, false, "colour %d got index %d", i, idx)
			break
		}
	}
	testing.expect(t, len(full) == texsuite.MAX_PALETTE, "palette holds 256 colours")
	testing.expect(t, texsuite.palette_add(&full, {250, 250, 251}) == -1, "new colour refused at capacity")
	testing.expect(t, texsuite.palette_add(&full, [3]u8{0, 0, 0}) == 0, "existing colour still found at capacity")

	// Nearest colour lookup.
	empty: [][3]u8
	testing.expect(t, texsuite.nearest_palette_index(empty, {1, 2, 3}) == -1, "empty palette has no nearest")
	testing.expect(t, texsuite.nearest_palette_index(pal[:], {250, 5, 0}) == 0, "nearest is red")
	testing.expect(t, texsuite.nearest_palette_index(pal[:], {0, 0, 240}) == 1, "nearest is blue")
	testing.expect(t, texsuite.nearest_palette_index(pal[:], {10, 250, 10}) == 2, "nearest is green")
	testing.expect(t, texsuite.nearest_palette_index(pal[:], {255, 0, 0}) == 0, "exact colour picks itself")
}

@(test)
reduce_pixels_maps_to_exact_palette_and_preserves_alpha :: proc(t: ^testing.T) {
	palette_array := [3][3]u8{{0, 0, 0}, {255, 0, 0}, {255, 255, 255}}
	palette := palette_array[:]
	pixels := make([]u8, 16)
	defer delete(pixels)
	// Exact red with alpha 128; near red with alpha 200; near white; exact black with alpha 0.
	copy(pixels[0:4], []u8{255, 0, 0, 128})
	copy(pixels[4:8], []u8{250, 5, 5, 200})
	copy(pixels[8:12], []u8{240, 240, 240, 255})
	copy(pixels[12:16], []u8{0, 0, 0, 0})

	changed := texsuite.reduce_pixels(pixels, palette)
	testing.expectf(t, changed == 2, "changed %d pixels, expected 2", changed)
	testing.expect(t, slice.equal(pixels[0:4], []u8{255, 0, 0, 128}), "exact colour untouched and alpha kept")
	testing.expect(t, slice.equal(pixels[4:8], []u8{255, 0, 0, 200}), "near red mapped to red with alpha kept")
	testing.expect(t, slice.equal(pixels[8:12], []u8{255, 255, 255, 255}), "near white mapped to white")
	testing.expect(t, slice.equal(pixels[12:16], []u8{0, 0, 0, 0}), "exact black untouched with transparent alpha")

	for p in 0 ..< 4 {
		colour := [3]u8{pixels[p * 4], pixels[p * 4 + 1], pixels[p * 4 + 2]}
		testing.expectf(t, palette_has_colour(palette, colour), "pixel %d maps to an exact palette colour", p)
	}

	before := make([]u8, len(pixels))
	defer delete(before)
	copy(before, pixels)
	empty: [][3]u8
	testing.expect(t, texsuite.reduce_pixels(pixels, empty) == 0, "empty palette reports no changes")
	testing.expect(t, slice.equal(pixels, before), "empty palette leaves pixels unchanged")
}

@(test)
palette_save_and_load_roundtrip_with_overwrite_refusal :: proc(t: ^testing.T) {
	dir := suite_temp_dir("palette_save_load")
	defer suite_temp_cleanup(dir)
	path := fmt.aprintf("%s/my palette.gpl", dir)
	defer delete(path)

	original := [4][3]u8{{1, 2, 3}, {255, 0, 128}, {0, 255, 0}, {10, 20, 30}}
	ok, message := texsuite.palette_save(path, original[:], false)
	testing.expectf(t, ok && len(message) == 0, "palette_save failed: %s", message)

	data, read_err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	if testing.expect(t, read_err == nil, "saved palette file can be read") {
		text := string(data)
		testing.expect(t, strings.has_prefix(text, "GIMP Palette\n"), "file starts with the GIMP header")
		testing.expect(t, strings.contains(text, "Name: Texture suite"), "file has a name line")
		testing.expect(t, strings.contains(text, "1 2 3"), "file lists the first colour")
		testing.expect(t, strings.contains(text, "10 20 30"), "file lists the last colour")
	}

	loaded, load_ok, load_message := texsuite.palette_load(path)
	defer delete(loaded)
	testing.expectf(t, load_ok && len(load_message) == 0, "palette_load failed: %s", load_message)
	testing.expect(t, len(loaded) == len(original), "loaded palette has the same count")
	if len(loaded) == len(original) {
		for i in 0 ..< len(original) {
			testing.expectf(t, loaded[i] == original[i], "colour %d roundtrips", i)
		}
	}

	// Refusing to overwrite leaves the existing file byte for byte unchanged.
	before := make([]u8, len(data))
	defer delete(before)
	copy(before, data)
	other := [2][3]u8{{9, 8, 7}, {6, 5, 4}}
	refused, refused_message := texsuite.palette_save(path, other[:], false)
	testing.expectf(t, !refused && len(refused_message) > 0, "palette_save overwrite refusal has a message")
	after, after_err := os.read_entire_file(path, context.allocator)
	defer delete(after)
	testing.expect(t, after_err == nil && slice.equal(after, before), "refused overwrite leaves file unchanged")

	// Overwrite allowed replaces the file with the new palette.
	replaced, replace_message := texsuite.palette_save(path, other[:], true)
	testing.expectf(t, replaced && len(replace_message) == 0, "overwrite failed: %s", replace_message)
	loaded2, load2_ok, _ := texsuite.palette_load(path)
	defer delete(loaded2)
	testing.expect(t, load2_ok && len(loaded2) == 2, "overwritten palette loads with two colours")
	if len(loaded2) == 2 {
		testing.expect(t, loaded2[0] == other[0] && loaded2[1] == other[1], "overwritten colours match")
	}

	// Saving an empty palette fails cleanly and does not create the file.
	empty_path := fmt.aprintf("%s/empty.gpl", dir)
	defer delete(empty_path)
	empty: [][3]u8
	empty_ok, empty_message := texsuite.palette_save(empty_path, empty, true)
	testing.expectf(t, !empty_ok && len(empty_message) > 0, "empty palette save refused with a message")
	testing.expect(t, !os.exists(empty_path), "empty palette save writes no file")
}

@(test)
palette_load_reads_jasc_and_plain_hex_formats :: proc(t: ^testing.T) {
	dir := suite_temp_dir("palette_formats")
	defer suite_temp_cleanup(dir)

	jasc_path := fmt.aprintf("%s/test.pal", dir)
	defer delete(jasc_path)
	testing.expect(t, suite_write_text(jasc_path, "JASC-PAL\n0100\n3\n255 0 0\n0 255 0\n0 0 255\n"), "write JASC file")
	jasc, jasc_ok, jasc_message := texsuite.palette_load(jasc_path)
	defer delete(jasc)
	testing.expectf(t, jasc_ok && len(jasc_message) == 0, "JASC load failed: %s", jasc_message)
	testing.expect(t, len(jasc) == 3, "JASC palette has three colours")
	if len(jasc) == 3 {
		testing.expect(t, jasc[0] == [3]u8{255, 0, 0} && jasc[1] == [3]u8{0, 255, 0} && jasc[2] == [3]u8{0, 0, 255},
			"JASC colours match")
	}

	plain_path := fmt.aprintf("%s/plain.txt", dir)
	defer delete(plain_path)
	testing.expect(t, suite_write_text(plain_path, "#ff0000\n00ff00\n#0000ff\n"), "write plain hex file")
	plain, plain_ok, plain_message := texsuite.palette_load(plain_path)
	defer delete(plain)
	testing.expectf(t, plain_ok && len(plain_message) == 0, "plain hex load failed: %s", plain_message)
	testing.expect(t, len(plain) == 3, "plain hex palette has three colours")
	if len(plain) == 3 {
		testing.expect(t, plain[0] == [3]u8{255, 0, 0} && plain[1] == [3]u8{0, 255, 0} && plain[2] == [3]u8{0, 0, 255},
			"plain hex colours match")
	}

	comment_path := fmt.aprintf("%s/comments.txt", dir)
	defer delete(comment_path)
	testing.expect(t, suite_write_text(comment_path, "# a comment line\n#AABBCC\n101010\n"), "write commented hex file")
	commented, commented_ok, commented_message := texsuite.palette_load(comment_path)
	defer delete(commented)
	testing.expectf(t, commented_ok && len(commented_message) == 0, "commented hex load failed: %s", commented_message)
	testing.expect(t, len(commented) == 2, "commented hex file has two colours")
	if len(commented) == 2 {
		testing.expect(t, commented[0] == [3]u8{170, 187, 204}, "hash-prefixed uppercase colour parses")
		testing.expect(t, commented[1] == [3]u8{16, 16, 16}, "bare lowercase hex colour parses")
	}
}

@(test)
palette_load_rejects_malformed_and_empty_files_cleanly :: proc(t: ^testing.T) {
	dir := suite_temp_dir("palette_bad")
	defer suite_temp_cleanup(dir)

	missing := fmt.aprintf("%s/missing.pal", dir)
	defer delete(missing)
	palette_load_fails(t, missing, "missing file")

	empty_path := fmt.aprintf("%s/empty.pal", dir)
	defer delete(empty_path)
	testing.expect(t, suite_write_text(empty_path, ""), "write empty palette file")
	palette_load_fails(t, empty_path, "empty file")

	comment_only := fmt.aprintf("%s/comment.pal", dir)
	defer delete(comment_only)
	testing.expect(t, suite_write_text(comment_only, "# only a comment\n"), "write comment-only palette")
	palette_load_fails(t, comment_only, "comment-only file")

	garbage := fmt.aprintf("%s/garbage.pal", dir)
	defer delete(garbage)
	testing.expect(t, suite_write_text(garbage, "not a palette at all\n"), "write garbage palette")
	palette_load_fails(t, garbage, "garbage file")

	bad_hex := fmt.aprintf("%s/bad_hex.pal", dir)
	defer delete(bad_hex)
	testing.expect(t, suite_write_text(bad_hex, "zzzzzz\n"), "write bad hex palette")
	palette_load_fails(t, bad_hex, "bad hex line")

	bad_gimp := fmt.aprintf("%s/bad_gimp.gpl", dir)
	defer delete(bad_gimp)
	testing.expect(t, suite_write_text(bad_gimp, "GIMP Palette\n255 0\n"), "write bad GIMP palette")
	palette_load_fails(t, bad_gimp, "GIMP colour line with two channels")

	no_gimp_colours := fmt.aprintf("%s/no_colours.gpl", dir)
	defer delete(no_gimp_colours)
	testing.expect(t, suite_write_text(no_gimp_colours, "GIMP Palette\nName: none\n#\n"), "write empty GIMP palette")
	palette_load_fails(t, no_gimp_colours, "GIMP palette with no colours")

	bad_jasc_version := fmt.aprintf("%s/bad_jasc_version.pal", dir)
	defer delete(bad_jasc_version)
	testing.expect(t, suite_write_text(bad_jasc_version, "JASC-PAL\n0200\n1\n1 2 3\n"), "write bad JASC version")
	palette_load_fails(t, bad_jasc_version, "JASC wrong version")

	bad_jasc_count := fmt.aprintf("%s/bad_jasc_count.pal", dir)
	defer delete(bad_jasc_count)
	testing.expect(t, suite_write_text(bad_jasc_count, "JASC-PAL\n0100\nnot-a-number\n"), "write bad JASC count")
	palette_load_fails(t, bad_jasc_count, "JASC bad count")

	short_jasc := fmt.aprintf("%s/short_jasc.pal", dir)
	defer delete(short_jasc)
	testing.expect(t, suite_write_text(short_jasc, "JASC-PAL\n0100\n2\n1 2 3\n"), "write truncated JASC palette")
	palette_load_fails(t, short_jasc, "JASC missing colour")

	extra_jasc := fmt.aprintf("%s/extra_jasc.pal", dir)
	defer delete(extra_jasc)
	testing.expect(t, suite_write_text(extra_jasc, "JASC-PAL\n0100\n1\n1 2 3\n4 5 6\n"), "write JASC with extra data")
	palette_load_fails(t, extra_jasc, "JASC extra data")

	bad_range := fmt.aprintf("%s/bad_range.pal", dir)
	defer delete(bad_range)
	testing.expect(t, suite_write_text(bad_range, "JASC-PAL\n0100\n1\n256 0 0\n"), "write out-of-range JASC colour")
	palette_load_fails(t, bad_range, "JASC colour out of range")
}

@(test)
doc_use_palette_renders_only_palette_colours_and_toggles_back :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(32, 32, 4242)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Noise)
	texsuite.palette_add(&doc.palette, {10, 20, 30})
	texsuite.palette_add(&doc.palette, {200, 40, 50})
	texsuite.palette_add(&doc.palette, {20, 210, 60})
	texsuite.palette_add(&doc.palette, {30, 70, 230})
	palette := doc.palette[:]

	doc.use_palette = false
	plain := texsuite.render(&doc)
	defer delete(plain)
	if !testing.expect(t, len(plain) == 32 * 32 * 4) do return
	non_palette := 0
	for p in 0 ..< 32 * 32 {
		if plain[p * 4 + 3] != 255 do non_palette += 1
		colour := [3]u8{plain[p * 4], plain[p * 4 + 1], plain[p * 4 + 2]}
		if !palette_has_colour(palette, colour) do non_palette += 1
	}
	testing.expect(t, non_palette > 0, "without palette reduction there are colours outside the palette")

	doc.use_palette = true
	reduced := texsuite.render(&doc)
	defer delete(reduced)
	if testing.expect(t, len(reduced) == 32 * 32 * 4) {
		off_palette := 0
		for p in 0 ..< 32 * 32 {
			colour := [3]u8{reduced[p * 4], reduced[p * 4 + 1], reduced[p * 4 + 2]}
			if !palette_has_colour(palette, colour) || reduced[p * 4 + 3] != 255 {
				off_palette += 1
			}
		}
		testing.expectf(t, off_palette == 0, "%d pixels are not palette colours with alpha 255", off_palette)
		testing.expect(t, !slice.equal(plain, reduced), "enabling the palette changes the render")
	}

	doc.use_palette = false
	restored := texsuite.render(&doc)
	defer delete(restored)
	testing.expect(t, slice.equal(restored, plain), "toggling the palette off restores the render")

	// Empty palette with the flag set leaves pixels alone.
	empty_doc := texsuite.doc_init(8, 8, 7)
	defer texsuite.doc_destroy(&empty_doc)
	_ = texsuite.doc_add_layer(&empty_doc, .Noise)
	empty_doc.use_palette = false
	off_px := texsuite.render(&empty_doc)
	defer delete(off_px)
	empty_doc.use_palette = true
	on_px := texsuite.render(&empty_doc)
	defer delete(on_px)
	testing.expect(t, slice.equal(off_px, on_px), "empty palette leaves pixels unchanged")
}
