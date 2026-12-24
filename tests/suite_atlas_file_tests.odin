// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/json"
import "core:fmt"
import "core:image/png"
import "core:image/tga"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:texsuite"

@(private = "file")
atlas_file_free_paths :: proc(paths: [dynamic]string) {
	for p in paths do delete(p)
	delete(paths)
}

@(private = "file")
atlas_file_expect_load_fail :: proc(t: ^testing.T, path, label: string) {
	a, ok, msg := texsuite.atlas_load(path)
	testing.expectf(t, !ok, "%s: expected atlas_load to fail", label)
	testing.expectf(t, len(msg) > 0, "%s: expected a non-empty message", label)
	testing.expectf(t, len(a.pictures) == 0 && a.fixed_size == 0 && a.padding == 0,
		"%s: failed load should return an empty Atlas", label)
	texsuite.atlas_destroy(&a)
}

@(private = "file")
atlas_json_int :: proc(value: json.Value) -> (n: int, ok: bool) {
	if x, is_int := value.(json.Integer); is_int do return int(x), true
	return 0, false
}

@(private = "file")
atlas_json_string :: proc(value: json.Value) -> (s: string, ok: bool) {
	if x, is_string := value.(json.String); is_string do return string(x), true
	return "", false
}

@(private = "file")
atlas_json_object :: proc(value: json.Value) -> (obj: json.Object, ok: bool) {
	if x, is_object := value.(json.Object); is_object do return x, true
	return {}, false
}

@(private = "file")
atlas_json_array :: proc(value: json.Value) -> (arr: []json.Value, ok: bool) {
	if x, is_array := value.(json.Array); is_array do return x[:], true
	return nil, false
}

@(test)
atlas_load_picture_reads_texlab_png_and_tga :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_load_pictures")
	defer suite_temp_cleanup(dir)

	// .texlab picture: rendered pixels match the loaded picture.
	texlab_path := fmt.aprintf("%s/doc pic.texlab", dir)
	defer delete(texlab_path)
	doc := texsuite.doc_init(10, 7, 55)
	_ = texsuite.doc_add_layer(&doc, .Noise)
	save_ok, save_msg := texsuite.save_doc(&doc, texlab_path, false)
	expected := texsuite.render(&doc)
	defer delete(expected)
	texsuite.doc_destroy(&doc)
	if !testing.expectf(t, save_ok && len(save_msg) == 0, "could not save texlab picture: %s", save_msg) do return
	pic, ok, msg := texsuite.atlas_load_picture(texlab_path)
	testing.expectf(t, ok && len(msg) == 0, "loading texlab picture failed: %s", msg)
	if ok {
		testing.expectf(t, pic.width == 10 && pic.height == 7, "texlab picture size is %dx%d", pic.width, pic.height)
		testing.expectf(t, pic.name == "doc pic", "texlab picture name is %q", pic.name)
		testing.expectf(t, len(pic.path) > 0, "texlab picture path is set")
		testing.expectf(t, len(pic.pixels) == len(expected) && slice.equal(pic.pixels, expected),
			"texlab picture pixels match render(doc)")
	}
	atlas_test_free_picture(&pic)

	// PNG and TGA pictures decoded through atlas_load_picture.
	png_path, tga_path, export_ok := atlas_test_export_picture_files(dir, "png tga", 8, 6, 77, .Bricks)
	defer delete(png_path)
	defer delete(tga_path)
	if !testing.expect(t, export_ok, "could not export PNG/TGA picture files") do return
	doc2 := texsuite.doc_init(8, 6, 77)
	_ = texsuite.doc_add_layer(&doc2, .Bricks)
	expected2 := texsuite.render(&doc2)
	defer delete(expected2)
	texsuite.doc_destroy(&doc2)
	for path in ([2]string{png_path, tga_path}) {
		p, pok, pmsg := texsuite.atlas_load_picture(path)
		testing.expectf(t, pok && len(pmsg) == 0, "loading %s failed: %s", path, pmsg)
		if pok {
			testing.expectf(t, p.width == 8 && p.height == 6, "%s size is %dx%d", path, p.width, p.height)
			testing.expectf(t, strings.has_prefix(p.name, "png tga-8x6"), "%s name is %q", path, p.name)
			testing.expectf(t, len(p.pixels) == len(expected2) && slice.equal(p.pixels, expected2),
				"%s pixels match the exported render", path)
		}
		atlas_test_free_picture(&p)
	}

	// Empty path is rejected with a message.
	empty_pic, empty_ok, empty_msg := texsuite.atlas_load_picture("")
	testing.expectf(t, !empty_ok && len(empty_msg) > 0, "empty picture path should fail with a message")
	atlas_test_free_picture(&empty_pic)
}

@(test)
atlas_load_picture_and_add_picture_report_missing_or_broken_files :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas_bad_pictures")
	defer suite_temp_cleanup(dir)
	missing := fmt.aprintf("%s/missing pic.png", dir)
	defer delete(missing)
	missing_pic, mok, mmsg := texsuite.atlas_load_picture(missing)
	testing.expectf(t, !mok && strings.contains(mmsg, "missing pic.png"), "missing picture message: %q", mmsg)
	atlas_test_free_picture(&missing_pic)

	broken_texlab := fmt.aprintf("%s/broken doc.texlab", dir)
	defer delete(broken_texlab)
	testing.expect(t, suite_write_text(broken_texlab, "this is not a texlab document\n"), "write broken texlab")
	broken_png := fmt.aprintf("%s/broken image.png", dir)
	defer delete(broken_png)
	testing.expect(t, suite_write_text(broken_png, "not a png"), "write broken png")
	broken_tga := fmt.aprintf("%s/broken image.tga", dir)
	defer delete(broken_tga)
	testing.expect(t, suite_write_text(broken_tga, "not a tga"), "write broken tga")
	empty_png := fmt.aprintf("%s/empty image.png", dir)
	defer delete(empty_png)
	testing.expect(t, suite_write_text(empty_png, ""), "write empty png")

	for entry in ([5][2]string{
		{missing, "missing pic.png"},
		{broken_texlab, "broken doc.texlab"},
		{broken_png, "broken image.png"},
		{broken_tga, "broken image.tga"},
		{empty_png, "empty image.png"},
	}) {
		path := entry[0]
		label := entry[1]
		p, pok, pmsg := texsuite.atlas_load_picture(path)
		testing.expectf(t, !pok, "broken/missing %s should fail", label)
		testing.expectf(t, strings.contains(pmsg, label), "message %q should name %s", pmsg, label)
		atlas_test_free_picture(&p)

		a := texsuite.atlas_init()
		defer texsuite.atlas_destroy(&a)
		_ = atlas_test_add_mem_picture(&a, "keep", 4, 4, 5)
		before := texsuite.atlas_clone(&a)
		defer texsuite.atlas_destroy(&before)
		idx, aok, amsg := texsuite.atlas_add_picture(&a, path)
		testing.expectf(t, !aok && idx == -1, "atlas_add_picture %s should fail", label)
		testing.expectf(t, strings.contains(amsg, label), "atlas_add_picture message %q should name %s", amsg, label)
		testing.expectf(t, texsuite.atlas_equal(&a, &before), "failed add leaves atlas unchanged")
	}
}

@(test)
atlas_save_load_relative_paths_spaces_and_copied_directory :: proc(t: ^testing.T) {
	root := suite_temp_dir("atlas relative root")
	defer suite_temp_cleanup(root)
	atlas_dir := fmt.aprintf("%s/my atlas dir", root)
	defer delete(atlas_dir)
	pics_dir := fmt.aprintf("%s/pics", atlas_dir)
	defer delete(pics_dir)
	other_dir := fmt.aprintf("%s/other", root)
	defer delete(other_dir)
	_ = os.make_directory_all(pics_dir)
	_ = os.make_directory_all(other_dir)

	local_path, local_ok := atlas_test_make_doc_file(atlas_dir, "local tile.texlab", 6, 4, 101, .Noise)
	defer delete(local_path)
	png_path, tga_unused, png_ok := atlas_test_export_picture_files(pics_dir, "wide tile", 8, 4, 102, .Bricks)
	defer delete(png_path)
	defer delete(tga_unused)
	png_unused, tga_path, tga_ok := atlas_test_export_picture_files(other_dir, "tall pic", 4, 8, 103, .Tiles)
	defer delete(tga_path)
	defer delete(png_unused)
	if !testing.expect(t, local_ok && png_ok && tga_ok, "could not create pictures for relative atlas") do return

	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 3
	a.size_mode = .Fixed
	a.fixed_size = 128
	for path in ([3]string{local_path, png_path, tga_path}) {
		idx, ok, msg := texsuite.atlas_add_picture(&a, path)
		testing.expectf(t, ok && idx >= 0 && len(msg) == 0, "atlas_add_picture %s failed: %s", path, msg)
	}
	testing.expect(t, len(a.pictures) == 3, "three pictures added")
	special_name := "tile \"quoted\" \\ slash\nline"
	rok, rmsg := texsuite.atlas_rename_picture(&a, 0, special_name)
	testing.expectf(t, rok && len(rmsg) == 0 && a.pictures[0].name == special_name, "special rename failed: %s", rmsg)

	saved_path := fmt.aprintf("%s/test atlas.texatlas", atlas_dir)
	defer delete(saved_path)
	ok, msg := texsuite.atlas_save(&a, saved_path, false)
	testing.expectf(t, ok && len(msg) == 0, "atlas_save failed: %s", msg)
	data, read_err := os.read_entire_file(saved_path, context.allocator)
	defer delete(data)
	if !testing.expect(t, read_err == nil) do return
	text := string(data)
	testing.expect(t, strings.has_prefix(text, "texatlas 1\n"), "saved atlas starts with header")
	testing.expect(t, strings.contains(text, "size_mode fixed"), "saved atlas stores fixed size mode")
	testing.expect(t, strings.contains(text, "fixed_size 128"), "saved atlas stores fixed_size")
	testing.expect(t, strings.contains(text, "padding 3"), "saved atlas stores padding")
	testing.expect(t, strings.contains(text, "picture_count 3"), "saved atlas stores picture count")
	testing.expectf(t, strings.contains(text, "local tile.texlab"), "same-dir picture path should be relative")
	testing.expectf(t, strings.contains(text, "pics/wide tile-8x4.png"),
		"pics subdirectory path should be relative, text:\n%s", text)
	testing.expectf(t, strings.contains(text, "../other/tall pic-4x8.tga"),
		"sibling path should be relative with .., text:\n%s", text)
	testing.expectf(t, !strings.contains(text, root), "saved atlas should not store absolute temp root paths")

	loaded, lok, lmsg := texsuite.atlas_load(saved_path)
	defer texsuite.atlas_destroy(&loaded)
	testing.expectf(t, lok && len(lmsg) == 0, "atlas_load failed: %s", lmsg)
	if lok {
		testing.expect(t, loaded.size_mode == .Fixed && loaded.fixed_size == 128 && loaded.padding == 3,
			"loaded atlas settings match")
		testing.expect(t, atlas_test_content_equal(&a, &loaded, false), "loaded atlas names, dimensions and pixels match")
		testing.expect(t, len(loaded.pictures) == 3 && loaded.pictures[0].name == special_name, "special escaped name roundtrips")
		for pic in loaded.pictures {
			testing.expectf(t, len(pic.path) > 0 && os.exists(pic.path), "loaded picture path resolves to an existing file: %s", pic.path)
		}
		pack_a, ap_ok, ap_msg := texsuite.atlas_pack(&a)
		defer texsuite.atlas_pack_destroy(&pack_a)
		pack_b, bp_ok, bp_msg := texsuite.atlas_pack(&loaded)
		defer texsuite.atlas_pack_destroy(&pack_b)
		testing.expectf(t, ap_ok && bp_ok && len(ap_msg) == 0 && len(bp_msg) == 0, "packing saved/loaded atlas")
		testing.expect(t, atlas_test_pack_equal(&pack_a, &pack_b), "save then load then pack gives identical placements")
	}

	// Copy the atlas directory (and its sibling directory) to another temp root.
	root2 := suite_temp_dir("atlas relative copy")
	defer suite_temp_cleanup(root2)
	copy_atlas_dir := fmt.aprintf("%s/my atlas dir", root2)
	defer delete(copy_atlas_dir)
	copy_pics := fmt.aprintf("%s/pics", copy_atlas_dir)
	defer delete(copy_pics)
	copy_other := fmt.aprintf("%s/other", root2)
	defer delete(copy_other)
	_ = os.make_directory_all(copy_pics)
	_ = os.make_directory_all(copy_other)
	copy_saved := fmt.aprintf("%s/test atlas.texatlas", copy_atlas_dir)
	defer delete(copy_saved)
	copy_local := fmt.aprintf("%s/local tile.texlab", copy_atlas_dir)
	defer delete(copy_local)
	copy_png := fmt.aprintf("%s/wide tile-8x4.png", copy_pics)
	defer delete(copy_png)
	copy_tga := fmt.aprintf("%s/tall pic-4x8.tga", copy_other)
	defer delete(copy_tga)
	testing.expect(t,
		atlas_test_copy_file(saved_path, copy_saved) &&
		atlas_test_copy_file(local_path, copy_local) &&
		atlas_test_copy_file(png_path, copy_png) &&
		atlas_test_copy_file(tga_path, copy_tga), "copying atlas tree")
	copied, cok, cmsg := texsuite.atlas_load(copy_saved)
	defer texsuite.atlas_destroy(&copied)
	testing.expectf(t, cok && len(cmsg) == 0, "loading copied atlas failed: %s", cmsg)
	if cok {
		testing.expect(t, atlas_test_content_equal(&a, &copied, false), "copied directory atlas content matches")
		pack_a, ap_ok, _ := texsuite.atlas_pack(&a)
		defer texsuite.atlas_pack_destroy(&pack_a)
		pack_c, cp_ok, _ := texsuite.atlas_pack(&copied)
		defer texsuite.atlas_pack_destroy(&pack_c)
		testing.expect(t, ap_ok && cp_ok && atlas_test_pack_equal(&pack_a, &pack_c), "copied atlas packs identically")
	}
}

@(test)
atlas_save_overwrite_refusal_and_malformed_files_fail_cleanly :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas save malformed")
	defer suite_temp_cleanup(dir)

	// Overwrite refusal leaves the file byte-for-byte unchanged; overwrite=true replaces it.
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	_ = atlas_test_add_mem_picture(&a, "tile", 4, 3, 1)
	path := fmt.aprintf("%s/refuse.texatlas", dir)
	defer delete(path)
	ok, msg := texsuite.atlas_save(&a, path, false)
	testing.expectf(t, ok && len(msg) == 0, "initial atlas_save failed: %s", msg)
	before, before_err := os.read_entire_file(path, context.allocator)
	defer delete(before)
	testing.expect(t, before_err == nil, "read saved atlas")
	a.padding = 4
	refused, rmsg := texsuite.atlas_save(&a, path, false)
	testing.expect(t, !refused && len(rmsg) > 0, "overwrite refusal returns message")
	testing.expectf(t, strings.contains(rmsg, "already exists"), "refusal message %q should mention already exists", rmsg)
	after, after_err := os.read_entire_file(path, context.allocator)
	defer delete(after)
	testing.expect(t, after_err == nil && slice.equal(after, before), "refused overwrite leaves file bytes unchanged")
	replaced, pmsg := texsuite.atlas_save(&a, path, true)
	testing.expectf(t, replaced && len(pmsg) == 0, "overwrite=true save failed: %s", pmsg)
	changed, changed_err := os.read_entire_file(path, context.allocator)
	defer delete(changed)
	testing.expect(t, changed_err == nil && strings.contains(string(changed), "padding 4"), "overwrite wrote the new content")

	nil_ok, nil_msg := texsuite.atlas_save(nil, path, true)
	testing.expectf(t, !nil_ok && len(nil_msg) > 0, "saving nil atlas fails with message")

	// Missing atlas file.
	missing_path := fmt.aprintf("%s/missing atlas.texatlas", dir)
	defer delete(missing_path)
	atlas_file_expect_load_fail(t, missing_path, "missing atlas file")

	// Empty and garble files.
	empty_path := fmt.aprintf("%s/empty.texatlas", dir)
	defer delete(empty_path)
	testing.expect(t, suite_write_text(empty_path, ""), "write empty atlas")
	atlas_file_expect_load_fail(t, empty_path, "empty atlas file")

	garbage_path := fmt.aprintf("%s/garbage.texatlas", dir)
	defer delete(garbage_path)
	testing.expect(t, suite_write_text(garbage_path, "not an atlas\n"), "write garbage atlas")
	atlas_file_expect_load_fail(t, garbage_path, "garbage atlas file")

	bad_version_path := fmt.aprintf("%s/bad_version.texatlas", dir)
	defer delete(bad_version_path)
	testing.expect(t, suite_write_text(bad_version_path, "texatlas 2\nsize_mode auto\nfixed_size 256\npadding 2\npicture_count 0\n"),
		"write bad version atlas")
	atlas_file_expect_load_fail(t, bad_version_path, "bad version atlas")

	bad_mode_path := fmt.aprintf("%s/bad_mode.texatlas", dir)
	defer delete(bad_mode_path)
	testing.expect(t, suite_write_text(bad_mode_path, "texatlas 1\nsize_mode huge\nfixed_size 256\npadding 2\npicture_count 0\n"),
		"write bad mode atlas")
	atlas_file_expect_load_fail(t, bad_mode_path, "bad size mode atlas")

	bad_padding_path := fmt.aprintf("%s/bad_padding.texatlas", dir)
	defer delete(bad_padding_path)
	testing.expect(t, suite_write_text(bad_padding_path, "texatlas 1\nsize_mode auto\nfixed_size 256\npadding 99\npicture_count 0\n"),
		"write bad padding atlas")
	atlas_file_expect_load_fail(t, bad_padding_path, "bad padding atlas")

	bad_picture_path := fmt.aprintf("%s/bad_picture.texatlas", dir)
	defer delete(bad_picture_path)
	testing.expect(t, suite_write_text(bad_picture_path, "texatlas 1\nsize_mode auto\nfixed_size 256\npadding 2\npicture_count 1\npicture \"no path\"\n"),
		"write bad picture line atlas")
	atlas_file_expect_load_fail(t, bad_picture_path, "bad picture line atlas")

	// Truncated valid file.
	good_path := fmt.aprintf("%s/good.texatlas", dir)
	defer delete(good_path)
	good_atlas := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&good_atlas)
	good_ok, good_msg := texsuite.atlas_save(&good_atlas, good_path, true)
	testing.expectf(t, good_ok && len(good_msg) == 0, "save good atlas failed: %s", good_msg)
	good_data, good_err := os.read_entire_file(good_path, context.allocator)
	defer delete(good_data)
	if testing.expect(t, good_err == nil && len(good_data) > 10) {
		truncated_path := fmt.aprintf("%s/truncated.texatlas", dir)
		defer delete(truncated_path)
		testing.expect(t, os.write_entire_file(truncated_path, good_data[:len(good_data) / 2]) == nil, "write truncated atlas")
		atlas_file_expect_load_fail(t, truncated_path, "truncated atlas file")
		extra_path := fmt.aprintf("%s/extra.texatlas", dir)
		defer delete(extra_path)
		testing.expect(t, suite_write_text(extra_path, fmt.tprintf("%sextra line\n", string(good_data))), "write atlas with extra data")
		atlas_file_expect_load_fail(t, extra_path, "atlas with extra data")
	}
}

@(test)
atlas_load_reports_missing_or_broken_referenced_pictures :: proc(t: ^testing.T) {
	root := suite_temp_dir("atlas broken refs")
	defer suite_temp_cleanup(root)

	// Save an atlas referring to a real .texlab picture, then delete the picture.
	pic_path, pic_ok := atlas_test_make_doc_file(root, "gone pic.texlab", 5, 4, 808, .Noise)
	defer delete(pic_path)
	if !testing.expect(t, pic_ok) do return
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	_, _, _ = texsuite.atlas_add_picture(&a, pic_path)
	saved := fmt.aprintf("%s/gone atlas.texatlas", root)
	defer delete(saved)
	save_ok, save_msg := texsuite.atlas_save(&a, saved, false)
	testing.expectf(t, save_ok && len(save_msg) == 0, "save atlas with missing-later picture failed: %s", save_msg)
	_ = os.remove(pic_path)
	missing, mok, mmsg := texsuite.atlas_load(saved)
	testing.expect(t, !mok, "atlas_load with missing picture should fail")
	testing.expectf(t, strings.contains(mmsg, "gone pic.texlab"), "missing picture message %q should name gone pic.texlab", mmsg)
	testing.expect(t, len(missing.pictures) == 0 && missing.fixed_size == 0 && missing.padding == 0, "failed load returns empty Atlas")
	texsuite.atlas_destroy(&missing)

	// Save an atlas referring to a PNG, then corrupt the PNG.
	png_path, tga_unused, png_ok := atlas_test_export_picture_files(root, "broken ref", 6, 6, 809, .Bricks)
	defer delete(png_path)
	defer delete(tga_unused)
	if !testing.expect(t, png_ok) do return
	b := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&b)
	add_idx, add_ok, add_msg := texsuite.atlas_add_picture(&b, png_path)
	testing.expectf(t, add_ok && add_idx == 0 && len(add_msg) == 0, "add PNG picture failed: %s", add_msg)
	broken_saved := fmt.aprintf("%s/broken atlas.texatlas", root)
	defer delete(broken_saved)
	bok, bmsg := texsuite.atlas_save(&b, broken_saved, false)
	testing.expectf(t, bok && len(bmsg) == 0, "save atlas with PNG failed: %s", bmsg)
	testing.expect(t, suite_write_text(png_path, "corrupted png data"), "corrupt referenced PNG")
	broken, br_ok, br_msg := texsuite.atlas_load(broken_saved)
	testing.expect(t, !br_ok, "atlas_load with broken referenced PNG should fail")
	testing.expectf(t, strings.contains(br_msg, "broken ref-6x6.png"), "broken picture message %q should name the PNG", br_msg)
	testing.expect(t, len(broken.pictures) == 0 && broken.padding == 0 && broken.fixed_size == 0, "broken load returns empty Atlas")
	texsuite.atlas_destroy(&broken)
}

@(test)
atlas_export_paths_conflicts_png_tga_and_json :: proc(t: ^testing.T) {
	dir := suite_temp_dir("atlas export files")
	defer suite_temp_cleanup(dir)

	// Path naming and conflicts.
	default_paths := texsuite.atlas_export_paths("", "")
	defer atlas_file_free_paths(default_paths)
	testing.expectf(t, len(default_paths) == 3, "default atlas_export_paths gave %d paths", len(default_paths))
	if len(default_paths) == 3 {
		want_names := [3]string{"atlas.png", "atlas.tga", "atlas.json"}
		for i in 0 ..< 3 {
			want, _ := filepath.join({".", want_names[i]}, context.temp_allocator)
			testing.expectf(t, default_paths[i] == want, "default atlas path %d is %q, expected %q", i, default_paths[i], want)
		}
	}
	paths := texsuite.atlas_export_paths(dir, "tiles set")
	defer atlas_file_free_paths(paths)
	testing.expect(t, len(paths) == 3, "three atlas export paths for custom base")
	if len(paths) == 3 {
		exts := [3]string{"tiles set.png", "tiles set.tga", "tiles set.json"}
		for i in 0 ..< 3 {
			want, _ := filepath.join({dir, exts[i]}, context.temp_allocator)
			testing.expectf(t, paths[i] == want, "custom atlas path %d is %q", i, paths[i])
		}
	}
	if len(paths) == 3 {
		testing.expect(t, suite_write_text(paths[1], "old tga"), "write a conflicting tga")
		conflicts := texsuite.atlas_export_conflicts(dir, "tiles set")
		defer atlas_file_free_paths(conflicts)
		testing.expectf(t, len(conflicts) == 1 && conflicts[0] == paths[1], "conflicts should contain just the existing file")
		_ = os.remove(paths[1])
		none := texsuite.atlas_export_conflicts(dir, "tiles set")
		defer atlas_file_free_paths(none)
		testing.expectf(t, len(none) == 0, "no conflicts after removing the file, got %d", len(none))
	}

	// Build an atlas whose names need JSON escaping.
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 2
	a.size_mode = .Auto
	names := [3]string{"plain", "quote \" and \\ slash", "tab\tand\nnewline"}
	sizes := [3][2]int{{12, 8}, {7, 9}, {5, 5}}
	for name, i in names {
		_ = texsuite.atlas_append_picture(&a, atlas_test_picture(name, sizes[i][0], sizes[i][1], u8(31 + i)))
	}
	pack, pack_ok, pack_msg := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack)
	if !testing.expectf(t, pack_ok && len(pack_msg) == 0, "export fixture pack failed: %s", pack_msg) do return
	rendered, rw, rh, rok, rmsg := texsuite.atlas_render(&a)
	defer delete(rendered)
	if !testing.expectf(t, rok && len(rmsg) == 0 && rw == pack.width && rh == pack.height, "atlas_render fixture failed: %s", rmsg) do return

	ok, msg := texsuite.atlas_export(&a, dir, "export set", false)
	testing.expectf(t, ok && len(msg) > 0, "atlas_export failed: %s", msg)
	export_paths := texsuite.atlas_export_paths(dir, "export set")
	defer atlas_file_free_paths(export_paths)
	testing.expect(t, len(export_paths) == 3, "export paths count")
	if len(export_paths) != 3 do return
	for p in export_paths {
		testing.expectf(t, os.exists(p), "exported atlas file exists: %s", p)
	}

	// PNG and TGA decode to the packed size and rendered pixels.
	pimg, perr := png.load_from_file(export_paths[0])
	if testing.expectf(t, perr == nil && pimg != nil, "exported atlas PNG decode failed: %v", perr) {
		testing.expectf(t, pimg.width == pack.width && pimg.height == pack.height,
			"exported PNG size %dx%d, expected %dx%d", pimg.width, pimg.height, pack.width, pack.height)
		testing.expectf(t, len(pimg.pixels) == len(rendered) && slice.equal(pimg.pixels[:], rendered),
			"exported PNG pixels match atlas_render")
		png.destroy(pimg)
	} else if pimg != nil {
		png.destroy(pimg)
	}
	timg, terr := tga.load_from_file(export_paths[1])
	if testing.expectf(t, terr == nil && timg != nil, "exported atlas TGA decode failed: %v", terr) {
		testing.expectf(t, timg.width == pack.width && timg.height == pack.height,
			"exported TGA size %dx%d, expected %dx%d", timg.width, timg.height, pack.width, pack.height)
		testing.expectf(t, len(timg.pixels) == len(rendered) && slice.equal(timg.pixels[:], rendered),
			"exported TGA pixels match atlas_render")
		tga.destroy(timg)
	} else if timg != nil {
		tga.destroy(timg)
	}

	// JSON: valid strict JSON, integer top-level size, integer placements in picture order,
	// escaped names decoded back exactly.
	json_data, json_err := os.read_entire_file(export_paths[2], context.allocator)
	defer delete(json_data)
	if testing.expect(t, json_err == nil && len(json_data) > 0, "could not read atlas JSON") {
		json_text := string(json_data)
		testing.expect(t, !strings.contains(json_text, "\"width\": \""), "width is not a quoted string")
		root, parse_err := json.parse(json_text, .JSON, true, context.allocator)
		testing.expectf(t, parse_err == nil, "atlas JSON is not valid strict JSON: %v\n%s", parse_err, json_text)
		if parse_err == nil {
			defer json.destroy_value(root)
			root_obj, obj_ok := atlas_json_object(root)
			testing.expect(t, obj_ok, "JSON root is an object")
			if obj_ok {
				width_val, has_w := root_obj["width"]
				height_val, has_h := root_obj["height"]
				w_int, w_ok := atlas_json_int(width_val)
				h_int, h_ok := atlas_json_int(height_val)
				testing.expectf(t, has_w && has_h && w_ok && h_ok && w_int == pack.width && h_int == pack.height,
					"JSON width/height are integer %d/%d, expected %d/%d", w_int, h_int, pack.width, pack.height)
				pics_val, has_pics := root_obj["pictures"]
				pics_arr, arr_ok := atlas_json_array(pics_val)
				testing.expectf(t, has_pics && arr_ok && len(pics_arr) == len(a.pictures),
					"JSON pictures array has %d entries, expected %d", len(pics_arr), len(a.pictures))
				if arr_ok && len(pics_arr) == len(a.pictures) {
					for i in 0 ..< len(pics_arr) {
						entry_obj, entry_ok := atlas_json_object(pics_arr[i])
						if !testing.expectf(t, entry_ok, "JSON picture %d is not an object", i) do continue
						name_val, has_name := entry_obj["name"]
						name_str, name_ok := atlas_json_string(name_val)
						testing.expectf(t, has_name && name_ok && name_str == a.pictures[i].name,
							"JSON picture %d name is %q, expected %q", i, name_str, a.pictures[i].name)
						pl := pack.placements[i]
						fields := [4]string{"x", "y", "w", "h"}
						values := [4]int{pl.x, pl.y, pl.w, pl.h}
						for field, k in fields {
							val, has := entry_obj[field]
							num, num_ok := atlas_json_int(val)
							testing.expectf(t, has && num_ok && num == values[k],
								"JSON picture %d %s is integer %d (ok=%v), expected %d", i, field, num, num_ok, values[k])
						}
					}
				}
			}
		}
	}

	// Conflict refusal writes nothing and leaves existing files untouched; overwrite replaces.
	testing.expect(t, suite_write_text(export_paths[0], "old png bytes"), "replace exported png with sentinel")
	_ = os.remove(export_paths[1])
	_ = os.remove(export_paths[2])
	refused, refuse_msg := texsuite.atlas_export(&a, dir, "export set", false)
	testing.expectf(t, !refused && len(refuse_msg) > 0, "conflicting atlas_export should fail with message")
	unchanged, unchanged_err := os.read_entire_file(export_paths[0], context.allocator)
	defer delete(unchanged)
	testing.expect(t, unchanged_err == nil && string(unchanged) == "old png bytes", "conflicting PNG unchanged")
	testing.expect(t, !os.exists(export_paths[1]) && !os.exists(export_paths[2]),
		"conflict refusal writes no missing TGA/JSON files")
	overwritten, omsg := texsuite.atlas_export(&a, dir, "export set", true)
	testing.expectf(t, overwritten && len(omsg) > 0, "overwrite atlas_export failed: %s", omsg)
	for p in export_paths {
		testing.expectf(t, os.exists(p), "overwritten export exists: %s", p)
	}
	new_png, new_err := os.read_entire_file(export_paths[0], context.allocator)
	defer delete(new_png)
	testing.expect(t, new_err == nil && len(new_png) > 8 && new_png[0] == 0x89 && new_png[1] == 'P', "overwritten PNG is a real PNG")

	// An atlas with no pictures cannot export and creates nothing.
	empty_dir := fmt.aprintf("%s/empty atlas export", dir)
	defer delete(empty_dir)
	empty := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&empty)
	eok, emsg := texsuite.atlas_export(&empty, empty_dir, "none", false)
	testing.expectf(t, !eok && len(emsg) > 0, "empty atlas export fails with message")
	testing.expect(t, !os.exists(empty_dir), "empty atlas export does not create the output directory")
}

@(test)
atlas_load_partial_success_preserves_readable_pictures_and_names_failures :: proc(t: ^testing.T) {
	root := suite_temp_dir("atlas partial load")
	defer suite_temp_cleanup(root)
	p1, ok1 := atlas_test_make_doc_file(root, "first pic.texlab", 8, 6, 911, .Noise)
	defer delete(p1)
	p3, ok3 := atlas_test_make_doc_file(root, "last pic.texlab", 6, 8, 913, .Bricks)
	defer delete(p3)
	png_path, tga_unused, ok2 := atlas_test_export_picture_files(root, "middle pic", 10, 7, 912, .Tiles)
	defer delete(png_path)
	defer delete(tga_unused)
	if !testing.expect(t, ok1 && ok2 && ok3, "could not create partial-load pictures") do return

	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 4
	a.size_mode = .Fixed
	a.fixed_size = 256
	for path in ([3]string{p1, png_path, p3}) {
		idx, add_ok, add_msg := texsuite.atlas_add_picture(&a, path)
		testing.expectf(t, add_ok && idx >= 0, "add partial picture %s failed: %s", path, add_msg)
	}
	saved := fmt.aprintf("%s/partial atlas.texatlas", root)
	defer delete(saved)
	save_ok, save_msg := texsuite.atlas_save(&a, saved, false)
	testing.expectf(t, save_ok && len(save_msg) == 0, "save partial fixture failed: %s", save_msg)

	// Delete the middle referenced picture: the two readable pictures load in order.
	_ = os.remove(png_path)
	loaded, lok, lmsg := texsuite.atlas_load(saved)
	defer texsuite.atlas_destroy(&loaded)
	testing.expectf(t, lok, "partial atlas_load should succeed with readable pictures, msg=%q", lmsg)
	testing.expectf(t, len(lmsg) > 0 && strings.contains(lmsg, "middle pic-10x7.png"),
		"partial load message should name the missing picture: %q", lmsg)
	testing.expectf(t, loaded.size_mode == .Fixed && loaded.fixed_size == 256 && loaded.padding == 4,
		"partial load restores settings: mode=%v fixed=%d padding=%d", loaded.size_mode, loaded.fixed_size, loaded.padding)
	testing.expectf(t, len(loaded.pictures) == 2, "partial load should keep 2 readable pictures, got %d", len(loaded.pictures))
	if len(loaded.pictures) == 2 {
		for pair in ([2][2]int{{0, 0}, {1, 2}}) {
			got := loaded.pictures[pair[0]]
			want := a.pictures[pair[1]]
			testing.expectf(t, got.name == want.name && got.width == want.width && got.height == want.height,
				"partial picture %d is %q %dx%d, expected %q %dx%d", pair[0], got.name, got.width, got.height,
				want.name, want.width, want.height)
			testing.expectf(t, slice.equal(got.pixels, want.pixels), "partial picture %d pixels match the readable source", pair[0])
			testing.expectf(t, texsuite.atlas_picture_refs(&loaded.pictures[pair[0]]) == 1,
				"partial picture %d is adopted with refcount 1, got %d", pair[0], texsuite.atlas_picture_refs(&loaded.pictures[pair[0]]))
		}
	}

	// Replace the missing picture with a broken referenced picture: the others still load.
	testing.expect(t, suite_write_text(png_path, "not a picture"), "write broken referenced PNG")
	loaded_broken, bok, bmsg := texsuite.atlas_load(saved)
	defer texsuite.atlas_destroy(&loaded_broken)
	testing.expectf(t, bok, "partial atlas_load with broken picture should succeed, msg=%q", bmsg)
	testing.expectf(t, len(bmsg) > 0 && strings.contains(bmsg, "middle pic-10x7.png"),
		"broken partial load message should name the broken picture: %q", bmsg)
	testing.expectf(t, len(loaded_broken.pictures) == 2 && loaded_broken.pictures[0].name == "first pic" &&
		loaded_broken.pictures[1].name == "last pic", "broken partial load keeps first and last pictures in order")
	testing.expectf(t, loaded_broken.padding == 4 && loaded_broken.fixed_size == 256 && loaded_broken.size_mode == .Fixed,
		"broken partial load restores settings")
	if len(loaded_broken.pictures) == 2 {
		testing.expect(t, slice.equal(loaded_broken.pictures[0].pixels, a.pictures[0].pixels), "first readable pixels match")
		testing.expect(t, slice.equal(loaded_broken.pictures[1].pixels, a.pictures[2].pixels), "last readable pixels match")
	}

	// When every referenced picture fails, the whole load fails and names all of them.
	_ = os.remove(p1)
	_ = os.remove(p3)
	all_bad, all_ok, all_msg := texsuite.atlas_load(saved)
	testing.expect(t, !all_ok, "atlas_load should fail when all referenced pictures fail")
	testing.expectf(t, strings.contains(all_msg, "first pic.texlab") && strings.contains(all_msg, "middle pic-10x7.png") &&
		strings.contains(all_msg, "last pic.texlab"), "all-failed message should name all pictures: %q", all_msg)
	testing.expectf(t, len(all_bad.pictures) == 0 && all_bad.fixed_size == 0 && all_bad.padding == 0,
		"all-failed load returns an empty Atlas")
	texsuite.atlas_destroy(&all_bad)

	// A malformed atlas file still fails cleanly.
	bad_path := fmt.aprintf("%s/partial bad.texatlas", root)
	defer delete(bad_path)
	testing.expect(t, suite_write_text(bad_path, "this is not a texatlas file\n"), "write malformed atlas")
	bad, bad_ok, bad_msg := texsuite.atlas_load(bad_path)
	testing.expectf(t, !bad_ok && len(bad_msg) > 0, "malformed atlas should fail with a message")
	testing.expect(t, len(bad.pictures) == 0 && bad.fixed_size == 0 && bad.padding == 0, "malformed atlas returns empty Atlas")
	texsuite.atlas_destroy(&bad)
}
