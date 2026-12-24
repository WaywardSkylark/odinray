// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:texsuite"

atlas_test_add_mem_picture :: proc(a: ^texsuite.Atlas, name: string, w, h: int, seed: u8 = 17) -> int {
	return texsuite.atlas_append_picture(a, atlas_test_picture(name, w, h, seed))
}

@(test)
atlas_packing_has_no_overlap_and_is_stable :: proc(t: ^testing.T) {
	sizes := [5][2]int{{40, 10}, {30, 20}, {20, 30}, {10, 40}, {25, 25}}
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 2
	for size, i in sizes {
		idx := atlas_test_add_mem_picture(&a, fmt.tprintf("pic %d", i + 1), size[0], size[1], u8(11 + i))
		testing.expectf(t, idx == i, "append picture %d gave index %d", i, idx)
	}
	testing.expectf(t, len(a.pictures) == len(sizes), "atlas has %d pictures", len(a.pictures))

	pack1, ok1, msg1 := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack1)
	testing.expectf(t, ok1 && len(msg1) == 0, "first pack failed: %s", msg1)
	if ok1 {
		atlas_test_expect_pack(t, &a, &pack1, "first pack")
		testing.expect(t, pack1.width == pack1.height, "auto pack is square")
		testing.expect(t, pack1.width > 0 && (pack1.width & (pack1.width - 1)) == 0 && pack1.width <= texsuite.ATLAS_MAX_SIZE,
			"auto pack is a power of two up to 2048")
	}
	pack2, ok2, msg2 := texsuite.atlas_pack(&a)
	defer texsuite.atlas_pack_destroy(&pack2)
	testing.expectf(t, ok2 && len(msg2) == 0, "second pack failed: %s", msg2)
	testing.expect(t, atlas_test_pack_equal(&pack1, &pack2), "packing the same atlas twice gives identical placements")

	clone := texsuite.atlas_clone(&a)
	defer texsuite.atlas_destroy(&clone)
	testing.expect(t, texsuite.atlas_equal(&a, &clone), "clone equals its source")
	clone_pack, clone_ok, clone_msg := texsuite.atlas_pack(&clone)
	defer texsuite.atlas_pack_destroy(&clone_pack)
	testing.expectf(t, clone_ok && len(clone_msg) == 0, "clone pack failed: %s", clone_msg)
	testing.expect(t, atlas_test_pack_equal(&pack1, &clone_pack), "clone packs identically")

	// Reversing the input order gives the same placement for each named picture when the
	// footprint ordering has no ties.
	reversed := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&reversed)
	reversed.padding = a.padding
	for i := len(sizes) - 1; i >= 0; i -= 1 {
		_ = atlas_test_add_mem_picture(&reversed, fmt.tprintf("pic %d", i + 1), sizes[i][0], sizes[i][1], u8(11 + i))
	}
	rpack, rok, rmsg := texsuite.atlas_pack(&reversed)
	defer texsuite.atlas_pack_destroy(&rpack)
	testing.expectf(t, rok && len(rmsg) == 0, "reversed pack failed: %s", rmsg)
	if rok && ok1 {
		atlas_test_expect_pack(t, &reversed, &rpack, "reversed pack")
		bad := 0
		for pl_r in rpack.placements {
			name := reversed.pictures[pl_r.index].name
			orig_idx := texsuite.atlas_find_picture(&a, name)
			if orig_idx < 0 {
				bad += 1
				continue
			}
			pl_o := pack1.placements[orig_idx]
			if pl_r.x != pl_o.x || pl_r.y != pl_o.y || pl_r.w != pl_o.w || pl_r.h != pl_o.h do bad += 1
		}
		testing.expectf(t, bad == 0, "reordered input produced %d different placements per picture", bad)
	}
}

@(test)
atlas_auto_and_fixed_sizes_follow_the_rules :: proc(t: ^testing.T) {
	// One 33x33 picture with padding 0 needs the next power of two: 64.
	one := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&one)
	one.padding = 0
	_ = atlas_test_add_mem_picture(&one, "thirty three", 33, 33, 3)
	pack1, ok1, msg1 := texsuite.atlas_pack(&one)
	defer texsuite.atlas_pack_destroy(&pack1)
	testing.expectf(t, ok1 && len(msg1) == 0, "33x33 pack failed: %s", msg1)
	testing.expectf(t, pack1.width == 64 && pack1.height == 64, "33x33 auto size is %dx%d, expected 64x64", pack1.width, pack1.height)
	if ok1 do atlas_test_expect_pack(t, &one, &pack1, "single 33x33")

	// Two 40x40 pictures cannot share 64x64, so auto size is 128x128.
	two := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&two)
	two.padding = 0
	_ = atlas_test_add_mem_picture(&two, "forty a", 40, 40, 4)
	_ = atlas_test_add_mem_picture(&two, "forty b", 40, 40, 5)
	pack2, ok2, msg2 := texsuite.atlas_pack(&two)
	defer texsuite.atlas_pack_destroy(&pack2)
	testing.expectf(t, ok2 && len(msg2) == 0, "two 40x40 pack failed: %s", msg2)
	testing.expectf(t, pack2.width == 128 && pack2.height == 128, "two 40x40 auto size is %dx%d, expected 128x128", pack2.width, pack2.height)
	if ok2 do atlas_test_expect_pack(t, &two, &pack2, "two 40x40")

	// Fixed mode uses exactly the requested size, even when a smaller one would fit.
	fixed := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&fixed)
	fixed.padding = 2
	_ = atlas_test_add_mem_picture(&fixed, "small", 8, 8, 6)
	fixed.size_mode = .Fixed
	fixed.fixed_size = 128
	fpack, fok, fmsg := texsuite.atlas_pack(&fixed)
	defer texsuite.atlas_pack_destroy(&fpack)
	testing.expectf(t, fok && len(fmsg) == 0, "fixed pack failed: %s", fmsg)
	testing.expectf(t, fpack.width == 128 && fpack.height == 128, "fixed size is %dx%d, expected 128x128", fpack.width, fpack.height)
	if fok do atlas_test_expect_pack(t, &fixed, &fpack, "fixed 128")

	// Fixed size too small fails and names the picture that does not fit.
	fixed.padding = 16
	fixed.fixed_size = 32
	spack, sok, smsg := texsuite.atlas_pack(&fixed)
	defer texsuite.atlas_pack_destroy(&spack)
	testing.expect(t, !sok, "a 32x32 atlas should not fit an 8x8 picture with padding 16 in fixed mode")
	testing.expectf(t, strings.contains(smsg, "small") && strings.contains(smsg, "32 x 32"),
		"too-small fixed message should name the picture and size, got %q", smsg)

	// Invalid fixed size and invalid padding are refused cleanly.
	fixed.fixed_size = 0
	_, vok, vmsg := texsuite.atlas_pack(&fixed)
	testing.expectf(t, !vok && len(vmsg) > 0, "fixed_size 0 should fail with a message")
	fixed.fixed_size = 128
	fixed.padding = -1
	_, pok, pmsg := texsuite.atlas_pack(&fixed)
	testing.expectf(t, !pok && len(pmsg) > 0, "negative padding should fail with a message")
}

@(test)
atlas_too_big_failures_name_the_picture_and_write_nothing :: proc(t: ^testing.T) {
	big := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&big)
	big.padding = 1
	idx := texsuite.atlas_append_picture(&big, texsuite.Atlas_Picture{
		name   = strings.clone("huge slab"),
		path   = strings.clone("huge slab.png"),
		width  = 2048,
		height = 2048,
	})
	testing.expectf(t, idx == 0 && len(big.pictures) == 1, "appended oversized picture")
	pack, pok, pmsg := texsuite.atlas_pack(&big)
	defer texsuite.atlas_pack_destroy(&pack)
	testing.expect(t, !pok, "a 2048x2048 picture with padding 1 should not fit an auto atlas")
	testing.expectf(t, strings.contains(pmsg, "huge slab") && strings.contains(pmsg, "2048"),
		"auto too-big message should name the picture and 2048, got %q", pmsg)

	rendered, rw, rh, rok, rmsg := texsuite.atlas_render(&big)
	defer delete(rendered)
	testing.expect(t, !rok && rw == 0 && rh == 0 && rendered == nil, "atlas_render fails on oversize atlas")
	testing.expectf(t, rmsg == pmsg, "atlas_render and atlas_pack messages differ: %q vs %q", rmsg, pmsg)

	dir := suite_temp_dir("atlas_big_fail")
	defer suite_temp_cleanup(dir)
	existing_empty := fmt.aprintf("%s/existing empty", dir)
	defer delete(existing_empty)
	_ = os.make_directory_all(existing_empty)
	ok, msg := texsuite.atlas_export(&big, existing_empty, "atlas_fail", false)
	testing.expectf(t, !ok && strings.contains(msg, "huge slab") && strings.contains(msg, "2048"),
		"failed atlas_export message: %q", msg)
	files, derr := os.read_all_directory_by_path(existing_empty, context.temp_allocator)
	testing.expectf(t, derr == nil && len(files) == 0, "failed export left %d files in an existing folder (err %v)", len(files), derr)
	missing_dir := fmt.aprintf("%s/not created", dir)
	defer delete(missing_dir)
	ok2, msg2 := texsuite.atlas_export(&big, missing_dir, "atlas_fail", false)
	testing.expectf(t, !ok2 && len(msg2) > 0, "failed export into missing folder returns a message")
	testing.expectf(t, !os.exists(missing_dir), "failed export must not create the output folder")
}

@(test)
atlas_padding_replicates_edge_pixels_and_leaves_unused_transparent :: proc(t: ^testing.T) {
	paddings := [4]int{0, 1, 2, 16}
	for padding in paddings {
		a := texsuite.atlas_init()
		defer texsuite.atlas_destroy(&a)
		a.padding = padding
		a.size_mode = .Auto
		pic := atlas_test_picture("tile", 4, 3, 9)
		_ = texsuite.atlas_append_picture(&a, pic)
		pack, pok, pmsg := texsuite.atlas_pack(&a)
		defer texsuite.atlas_pack_destroy(&pack)
		if !testing.expectf(t, pok && len(pmsg) == 0, "packing padding %d failed: %s", padding, pmsg) do continue
		atlas_test_expect_pack(t, &a, &pack, fmt.tprintf("padding %d", padding))
		pixels := texsuite.atlas_render_with_pack(&a, &pack)
		defer delete(pixels)
		width := pack.width
		height := pack.height
		if !testing.expect(t, len(pixels) == width * height * 4) do continue
		pl := pack.placements[0]
		src := a.pictures[0]
		foot_x := pl.x - padding
		foot_y := pl.y - padding
		foot_w := pl.w + padding * 2
		foot_h := pl.h + padding * 2
		bad_content, bad_padding, bad_outside := 0, 0, 0
		for y in 0 ..< height {
			for x in 0 ..< width {
				di := (y * width + x) * 4
				inside_foot := x >= foot_x && x < foot_x + foot_w && y >= foot_y && y < foot_y + foot_h
				if !inside_foot {
					if pixels[di] != 0 || pixels[di + 1] != 0 || pixels[di + 2] != 0 || pixels[di + 3] != 0 {
						bad_outside += 1
					}
					continue
				}
				lx := x - foot_x
				ly := y - foot_y
				sx := clamp(lx - padding, 0, src.width - 1)
				sy := clamp(ly - padding, 0, src.height - 1)
				si := (sy * src.width + sx) * 4
				if pixels[di] != src.pixels[si] || pixels[di + 1] != src.pixels[si + 1] ||
				   pixels[di + 2] != src.pixels[si + 2] || pixels[di + 3] != src.pixels[si + 3] {
					bad_padding += 1
				}
				if lx >= padding && lx < padding + pl.w && ly >= padding && ly < padding + pl.h {
					cx := lx - padding
					cy := ly - padding
					ci := (cy * src.width + cx) * 4
					if pixels[di] != src.pixels[ci] || pixels[di + 1] != src.pixels[ci + 1] ||
					   pixels[di + 2] != src.pixels[ci + 2] || pixels[di + 3] != src.pixels[ci + 3] {
						bad_content += 1
					}
				}
			}
		}
		testing.expectf(t, bad_content == 0, "padding %d: %d content pixels are not exact", padding, bad_content)
		testing.expectf(t, bad_padding == 0, "padding %d: %d content/padding pixels do not match clamped edges", padding, bad_padding)
		testing.expectf(t, bad_outside == 0, "padding %d: %d unused pixels are not transparent", padding, bad_outside)
		if padding == 0 {
			// Content is 4x3 in a 4x4 atlas: the unused row must not be an edge copy.
			if pl.y + pl.h < height {
				got := [4]u8{pixels[(height - 1) * width * 4], pixels[(height - 1) * width * 4 + 1],
					pixels[(height - 1) * width * 4 + 2], pixels[(height - 1) * width * 4 + 3]}
				testing.expectf(t, got == [4]u8{0, 0, 0, 0}, "padding 0 has no replicated border, unused pixel is %v", got)
			}
		}
	}

	// Two neighbouring pictures with padding 2 must not bleed into each other's footprints.
	two := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&two)
	two.padding = 2
	_ = atlas_test_add_mem_picture(&two, "left", 3, 2, 21)
	_ = atlas_test_add_mem_picture(&two, "right", 2, 3, 22)
	pack, pok, pmsg := texsuite.atlas_pack(&two)
	defer texsuite.atlas_pack_destroy(&pack)
	if !testing.expectf(t, pok && len(pmsg) == 0, "two-picture pack failed: %s", pmsg) do return
	atlas_test_expect_pack(t, &two, &pack, "two pictures")
	pixels := texsuite.atlas_render_with_pack(&two, &pack)
	defer delete(pixels)
	width := pack.width
	height := pack.height
	bad := 0
	for pl in pack.placements {
		src := two.pictures[pl.index]
		for ly in 0 ..< pl.h + 4 {
			for lx in 0 ..< pl.w + 4 {
				x := pl.x - 2 + lx
				y := pl.y - 2 + ly
				if x < 0 || y < 0 || x >= width || y >= height {
					bad += 1
					continue
				}
				sx := clamp(lx - 2, 0, src.width - 1)
				sy := clamp(ly - 2, 0, src.height - 1)
				si := (sy * src.width + sx) * 4
				di := (y * width + x) * 4
				if pixels[di] != src.pixels[si] || pixels[di + 1] != src.pixels[si + 1] ||
				   pixels[di + 2] != src.pixels[si + 2] || pixels[di + 3] != src.pixels[si + 3] {
					bad += 1
				}
			}
		}
	}
	testing.expectf(t, bad == 0, "neighbouring pictures have %d bleeding/mismatched pixels", bad)

	// atlas_render is the atlas_render_with_pack convenience.
	all_pixels, rw, rh, rok, rmsg := texsuite.atlas_render(&two)
	defer delete(all_pixels)
	testing.expectf(t, rok && len(rmsg) == 0, "atlas_render failed: %s", rmsg)
	testing.expectf(t, rw == width && rh == height && slice.equal(all_pixels, pixels),
		"atlas_render differs from atlas_render_with_pack")
}

@(test)
atlas_picture_names_rename_remove_equal_clone_clear :: proc(t: ^testing.T) {
	a := texsuite.atlas_init()
	defer texsuite.atlas_destroy(&a)
	a.padding = 3
	a.size_mode = .Fixed
	a.fixed_size = 128
	_ = atlas_test_add_mem_picture(&a, "tile", 4, 3, 1)
	_ = atlas_test_add_mem_picture(&a, "tile", 5, 2, 2)
	_ = atlas_test_add_mem_picture(&a, "tile", 2, 5, 3)
	testing.expect(t, len(a.pictures) == 3, "three appended pictures")
	testing.expectf(t, a.pictures[0].name == "tile" && a.pictures[1].name == "tile 2" && a.pictures[2].name == "tile 3",
		"duplicate names were %q, %q, %q", a.pictures[0].name, a.pictures[1].name, a.pictures[2].name)
	_ = texsuite.atlas_append_picture(&a, atlas_test_picture("", 2, 1, 4))
	_ = texsuite.atlas_append_picture(&a, atlas_test_picture("", 1, 2, 5))
	testing.expectf(t, a.pictures[3].name == "picture" && a.pictures[4].name == "picture 2",
		"empty names became %q and %q", a.pictures[3].name, a.pictures[4].name)

	// Rename refuses empty, whitespace and duplicate names, and works otherwise.
	ok, msg := texsuite.atlas_rename_picture(&a, 0, "")
	testing.expect(t, !ok && len(msg) > 0, "empty rename refused with a message")
	ok, msg = texsuite.atlas_rename_picture(&a, 0, "   ")
	testing.expect(t, !ok && len(msg) > 0, "whitespace rename refused with a message")
	ok, msg = texsuite.atlas_rename_picture(&a, 0, "tile 2")
	testing.expect(t, !ok && len(msg) > 0, "duplicate rename refused with a message")
	ok, msg = texsuite.atlas_rename_picture(&a, -1, "x")
	testing.expect(t, !ok && len(msg) > 0, "invalid rename index refused with a message")
	ok, msg = texsuite.atlas_rename_picture(&a, 99, "x")
	testing.expect(t, !ok && len(msg) > 0, "past-the-end rename index refused with a message")
	ok, msg = texsuite.atlas_rename_picture(&a, 0, "renamed tile")
	testing.expectf(t, ok && len(msg) == 0 && a.pictures[0].name == "renamed tile", "rename works, got %q", a.pictures[0].name)

	// Remove refuses bad indices and shifts the remaining pictures in order.
	testing.expect(t, !texsuite.atlas_remove_picture(&a, -1), "negative remove refused")
	testing.expect(t, !texsuite.atlas_remove_picture(&a, len(a.pictures)), "past-the-end remove refused")
	first_pixels := make([]u8, len(a.pictures[0].pixels))
	defer delete(first_pixels)
	copy(first_pixels, a.pictures[0].pixels)
	testing.expect(t, texsuite.atlas_remove_picture(&a, 1), "remove valid index")
	testing.expect(t, len(a.pictures) == 4 && a.pictures[0].name == "renamed tile" && a.pictures[1].name == "tile 3", "remove shifts pictures")
	testing.expect(t, slice.equal(a.pictures[0].pixels, first_pixels), "remove leaves other pixels intact")

	// Equal, shared pixel buffers, independent metadata, and clear.
	clone := texsuite.atlas_clone(&a)
	defer texsuite.atlas_destroy(&clone)
	testing.expect(t, texsuite.atlas_equal(&a, &clone), "clone equals original")
	testing.expect(t, len(clone.pictures) == len(a.pictures), "clone has the same picture count")
	for i in 0 ..< len(a.pictures) {
		testing.expectf(t, clone.pictures[i].pixels_ref != nil && clone.pictures[i].pixels_ref == a.pictures[i].pixels_ref,
			"clone picture %d shares the pixels_ref pointer", i)
		testing.expectf(t, raw_data(clone.pictures[i].pixels) == raw_data(a.pictures[i].pixels),
			"clone picture %d shares the pixel buffer", i)
		testing.expectf(t, texsuite.atlas_picture_refs(&clone.pictures[i]) == 2 && texsuite.atlas_picture_refs(&a.pictures[i]) == 2,
			"clone picture %d refcount is %d/%d, expected 2/2", i,
			texsuite.atlas_picture_refs(&clone.pictures[i]), texsuite.atlas_picture_refs(&a.pictures[i]))
		testing.expectf(t, raw_data(clone.pictures[i].name) != raw_data(a.pictures[i].name) &&
			raw_data(clone.pictures[i].path) != raw_data(a.pictures[i].path),
			"clone picture %d has independent name and path strings", i)
	}
	rename_ok, rename_msg := texsuite.atlas_rename_picture(&clone, 0, "clone name")
	testing.expectf(t, rename_ok && len(rename_msg) == 0, "renaming clone picture failed: %s", rename_msg)
	testing.expect(t, clone.pictures[0].name == "clone name" && a.pictures[0].name == "renamed tile", "renaming clone does not rename original")
	testing.expect(t, !texsuite.atlas_equal(&a, &clone), "different picture name breaks equality")
	rename_ok, rename_msg = texsuite.atlas_rename_picture(&clone, 0, "renamed tile")
	testing.expectf(t, rename_ok && len(rename_msg) == 0, "renaming clone picture back failed: %s", rename_msg)
	testing.expect(t, texsuite.atlas_equal(&a, &clone), "restored clone metadata equals original")
	clone.padding += 1
	testing.expect(t, !texsuite.atlas_equal(&a, &clone), "different settings break equality")
	clone.padding -= 1
	testing.expect(t, texsuite.atlas_equal(&a, &clone), "restored settings equal original")
	texsuite.atlas_clear(&clone)
	testing.expectf(t, len(clone.pictures) == 0 && clone.padding == a.padding && clone.size_mode == a.size_mode && clone.fixed_size == a.fixed_size,
		"clear keeps settings and removes pictures")
	testing.expect(t, !texsuite.atlas_equal(&a, &clone), "cleared clone differs")
	for i in 0 ..< len(a.pictures) {
		testing.expectf(t, texsuite.atlas_picture_refs(&a.pictures[i]) == 1,
			"after clearing clone, picture %d refcount is %d, expected 1", i, texsuite.atlas_picture_refs(&a.pictures[i]))
		testing.expect(t, len(a.pictures[i].pixels) > 0, "original pixel buffer survives clone clear")
	}
	testing.expect(t, texsuite.atlas_equal(&a, &a), "same pointer equality")
	unadopted := atlas_test_picture("unadopted", 2, 2, 9)
	testing.expectf(t, texsuite.atlas_picture_refs(&unadopted) == 0, "unadopted picture refs is %d, expected 0", texsuite.atlas_picture_refs(&unadopted))
	atlas_test_free_picture(&unadopted)
	nil_pic: ^texsuite.Atlas_Picture = nil
	testing.expect(t, texsuite.atlas_picture_refs(nil_pic) == 0, "nil picture refs is 0")
	nil_atlas: ^texsuite.Atlas = nil
	testing.expect(t, texsuite.atlas_equal(nil_atlas, nil_atlas), "nil equality")
	testing.expect(t, !texsuite.atlas_equal(&a, nil_atlas), "non-nil vs nil inequality")
	texsuite.atlas_clear(nil_atlas)
	texsuite.atlas_destroy(nil_atlas)
	check_nil_clone := texsuite.atlas_clone(nil_atlas)
	testing.expect(t, len(check_nil_clone.pictures) == 0, "clone of nil atlas is empty")
	texsuite.atlas_destroy(&check_nil_clone)

	// Appending to a nil atlas returns -1 and takes ownership of the discarded picture.
	discarded := atlas_test_picture("discarded", 2, 2, 9)
	testing.expect(t, texsuite.atlas_append_picture(nil_atlas, discarded) == -1, "append to nil atlas returns -1")
}
