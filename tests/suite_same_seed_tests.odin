// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:math"
import "core:slice"
import "core:testing"
import "src:texsuite"

@(private = "file")
unit_byte :: proc(v: f32) -> u8 {
	x := clamp(v, 0, 1)
	if math.is_nan(x) do return 0
	return u8(clamp(int(math.round(x * 255)), 0, 255))
}

@(private = "file")
blend_expected_byte :: proc(d_base: u8, src: f32, mode: texsuite.Blend_Mode) -> u8 {
	d := f32(d_base) / 255
	s := clamp(src, 0, 1)
	blended := s
	switch mode {
	case .Normal:
		blended = s
	case .Multiply:
		blended = d * s
	case .Screen:
		blended = 1 - (1 - d) * (1 - s)
	case .Overlay:
		if d < 0.5 {
			blended = 2 * d * s
		} else {
			blended = 1 - 2 * (1 - d) * (1 - s)
		}
	case .Add:
		blended = clamp(d + s, 0, 1)
	}
	return unit_byte(blended)
}

@(private = "file")
noisy_doc :: proc() -> texsuite.Document {
	doc := texsuite.doc_init(32, 32, 555)
	_ = texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[0].color_a = {0.5, 0.5, 0.5}
	_ = texsuite.doc_add_layer(&doc, .Noise)
	return doc
}

@(test)
same_document_renders_identically_and_render_into_matches :: proc(t: ^testing.T) {
	doc := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&doc)
	first := texsuite.render(&doc)
	defer delete(first)
	second := texsuite.render(&doc)
	defer delete(second)
	if !testing.expect(t, len(first) == 64 * 64 * 4) do return
	testing.expect(t, slice.equal(first, second), "rendering the same document twice is byte-identical")

	into := make([]u8, len(first))
	defer delete(into)
	texsuite.render_into(&doc, into)
	testing.expect(t, slice.equal(into, first), "render_into matches render")
}

@(test)
clone_renders_identically_and_is_independent :: proc(t: ^testing.T) {
	doc := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&doc)
	clone := texsuite.doc_clone(&doc)
	defer texsuite.doc_destroy(&clone)
	testing.expect(t, suite_document_equal(&doc, &clone), "clone has the same document fields")

	original_px := texsuite.render(&doc)
	defer delete(original_px)
	clone_px := texsuite.render(&clone)
	defer delete(clone_px)
	testing.expect(t, slice.equal(original_px, clone_px), "clone renders identically")

	// Deep copy: mutating the clone must not touch the original.
	clone.seed += 1
	texsuite.palette_add(&clone.palette, {1, 2, 3})
	clone.layers[0].on = false
	paint_idx := texsuite.doc_find_paint(&clone)
	if paint_idx >= 0 && len(clone.layers[paint_idx].pixels) >= 4 {
		clone.layers[paint_idx].pixels[0] = 0
		clone.layers[paint_idx].pixels[1] = 0
		clone.layers[paint_idx].pixels[2] = 0
		clone.layers[paint_idx].pixels[3] = 0
	}
	original_after := texsuite.render(&doc)
	defer delete(original_after)
	testing.expect(t, slice.equal(original_after, original_px), "original is unchanged by mutating its clone")
	clone_after := texsuite.render(&clone)
	defer delete(clone_after)
	testing.expect(t, !slice.equal(clone_after, clone_px), "the mutated clone renders differently")
}

@(test)
documents_built_the_same_way_match_and_a_new_seed_changes_noise :: proc(t: ^testing.T) {
	seed_a := u64(0x123456789ABCDEF0)
	seed_b := u64(0x123456789ABCDEF1)
	doc_a := suite_build_rich_doc(false, seed_a)
	defer texsuite.doc_destroy(&doc_a)
	doc_b := suite_build_rich_doc(false, seed_a)
	defer texsuite.doc_destroy(&doc_b)
	testing.expect(t, suite_document_equal(&doc_a, &doc_b), "two identical builds have equal fields")
	px_a := texsuite.render(&doc_a)
	defer delete(px_a)
	px_b := texsuite.render(&doc_b)
	defer delete(px_b)
	testing.expect(t, slice.equal(px_a, px_b), "two documents built the same way render identically")

	doc_c := suite_build_rich_doc(false, seed_b)
	defer texsuite.doc_destroy(&doc_c)
	px_c := texsuite.render(&doc_c)
	defer delete(px_c)
	testing.expect(t, !slice.equal(px_a, px_c), "a different document seed changes the render")

	// Noise specifically: same seed matches, another seed differs.
	n1 := texsuite.doc_init(32, 32, 111)
	defer texsuite.doc_destroy(&n1)
	_ = texsuite.doc_add_layer(&n1, .Noise)
	n2 := texsuite.doc_init(32, 32, 111)
	defer texsuite.doc_destroy(&n2)
	_ = texsuite.doc_add_layer(&n2, .Noise)
	n3 := texsuite.doc_init(32, 32, 222)
	defer texsuite.doc_destroy(&n3)
	_ = texsuite.doc_add_layer(&n3, .Noise)
	p1 := texsuite.render(&n1)
	defer delete(p1)
	p2 := texsuite.render(&n2)
	defer delete(p2)
	p3 := texsuite.render(&n3)
	defer delete(p3)
	testing.expect(t, slice.equal(p1, p2), "same noise seed renders identically")
	testing.expect(t, !slice.equal(p1, p3), "different noise seed renders differently")
}

@(test)
layer_off_and_zero_strength_equal_omitting_the_layer :: proc(t: ^testing.T) {
	flat_only := texsuite.doc_init(32, 32, 555)
	defer texsuite.doc_destroy(&flat_only)
	_ = texsuite.doc_add_layer(&flat_only, .Flat)
	flat_only.layers[0].color_a = {0.5, 0.5, 0.5}

	normal := noisy_doc()
	defer texsuite.doc_destroy(&normal)
	off := noisy_doc()
	defer texsuite.doc_destroy(&off)
	off.layers[1].on = false
	zero := noisy_doc()
	defer texsuite.doc_destroy(&zero)
	zero.layers[1].strength = 0
	half := noisy_doc()
	defer texsuite.doc_destroy(&half)
	half.layers[1].strength = 0.5

	base_px := texsuite.render(&flat_only)
	defer delete(base_px)
	normal_px := texsuite.render(&normal)
	defer delete(normal_px)
	off_px := texsuite.render(&off)
	defer delete(off_px)
	zero_px := texsuite.render(&zero)
	defer delete(zero_px)
	half_px := texsuite.render(&half)
	defer delete(half_px)

	testing.expect(t, !slice.equal(normal_px, base_px), "the noise layer visibly changes the flat image")
	testing.expect(t, slice.equal(off_px, base_px), "a layer switched off equals omitting it")
	testing.expect(t, slice.equal(zero_px, base_px), "strength 0 equals omitting the layer")
	testing.expect(t, !slice.equal(half_px, normal_px) && !slice.equal(half_px, base_px),
		"half strength lies between omitted and full strength")

	// Toggling off and back on restores the original render exactly.
	normal.layers[1].on = false
	toggled_off := texsuite.render(&normal)
	defer delete(toggled_off)
	testing.expect(t, slice.equal(toggled_off, base_px), "turning the layer off equals the base")
	normal.layers[1].on = true
	toggled_on := texsuite.render(&normal)
	defer delete(toggled_on)
	testing.expect(t, slice.equal(toggled_on, normal_px), "turning the layer back on restores the render")
}

@(test)
blend_modes_follow_the_documented_blend :: proc(t: ^testing.T) {
	base_colour := [3]f32{0.8, 0.6, 0.4}
	top_colour := [3]f32{0.2, 0.4, 0.6}
	base_bytes := [3]u8{unit_byte(base_colour[0]), unit_byte(base_colour[1]), unit_byte(base_colour[2])}

	normal_px: []u8
	defer {
		if normal_px != nil {
			delete(normal_px)
		}
	}
	multiply_px: []u8
	defer {
		if multiply_px != nil {
			delete(multiply_px)
		}
	}

	for mode in ([5]texsuite.Blend_Mode{.Normal, .Multiply, .Screen, .Overlay, .Add}) {
		doc := texsuite.doc_init(8, 8, 3)
		_ = texsuite.doc_add_layer(&doc, .Flat)
		doc.layers[0].color_a = base_colour
		_ = texsuite.doc_add_layer(&doc, .Flat)
		doc.layers[1].color_a = top_colour
		doc.layers[1].strength = 1
		doc.layers[1].blend = mode
		doc.layers[1].on = true
		pixels := texsuite.render(&doc)
		if testing.expectf(t, len(pixels) == 8 * 8 * 4, "render size for blend %v", mode) {
			bad := 0
			for p in 0 ..< 8 * 8 {
				for c in 0 ..< 3 {
					want := blend_expected_byte(base_bytes[c], top_colour[c], mode)
					if pixels[p * 4 + c] != want {
						bad += 1
					}
				}
			}
			testing.expectf(t, bad == 0, "blend %v: %d channels differ from the expected blend", mode, bad)
		}
		if mode == .Normal {
			normal_px = pixels
		} else if mode == .Multiply {
			multiply_px = pixels
		} else {
			delete(pixels)
		}
		texsuite.doc_destroy(&doc)
	}
	if normal_px != nil && multiply_px != nil {
		testing.expect(t, !slice.equal(normal_px, multiply_px), "changing the blend mode changes the output")
	}
}

@(test)
own_file_roundtrip_renders_identically :: proc(t: ^testing.T) {
	dir := suite_temp_dir("same_seed_roundtrip")
	defer suite_temp_cleanup(dir)
	doc := suite_build_rich_doc(true)
	defer texsuite.doc_destroy(&doc)
	path := fmt.aprintf("%s/roundtrip.txlab", dir)
	defer delete(path)
	ok, message := texsuite.save_doc(&doc, path, false)
	testing.expectf(t, ok && len(message) == 0, "save failed: %s", message)
	loaded, load_ok, load_message := texsuite.load_doc(path)
	defer texsuite.doc_destroy(&loaded)
	testing.expectf(t, load_ok && len(load_message) == 0, "load failed: %s", load_message)
	before := texsuite.render(&doc)
	defer delete(before)
	after := texsuite.render(&loaded)
	defer delete(after)
	testing.expect(t, slice.equal(before, after), "own-file roundtrip renders identically")
}
