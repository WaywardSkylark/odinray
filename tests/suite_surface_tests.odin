// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:fmt"
import "core:image"
import "core:image/png"
import "core:image/tga"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "src:texsuite"

@(private = "file")
Surface_Seam_Stats :: struct {
	h_mean:       f32,
	h_max:        f32,
	h_inner_mean: f32,
	h_inner_max:  f32,
	v_mean:       f32,
	v_max:        f32,
	v_inner_mean: f32,
	v_inner_max:  f32,
}

@(private = "file")
surface_pixel_at :: proc(pixels: []u8, w, x, y: int) -> [4]u8 {
	i := (y * w + x) * 4
	return {pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]}
}

@(private = "file")
surface_seam_stats :: proc(pixels: []u8, w, h: int) -> Surface_Seam_Stats {
	s: Surface_Seam_Stats
	if w < 2 || h < 2 do return s
	h_sum, h_max, hi_sum, hi_max := 0, 0, 0, 0
	v_sum, v_max, vi_sum, vi_max := 0, 0, 0, 0

	for y in 0 ..< h {
		a := (y * w + 0) * 4
		b := (y * w + w - 1) * 4
		for c in 0 ..< 3 {
			d := abs(int(pixels[a + c]) - int(pixels[b + c]))
			h_sum += d
			if d > h_max do h_max = d
		}
		for x in 0 ..< w - 1 {
			i := (y * w + x) * 4
			j := (y * w + x + 1) * 4
			for c in 0 ..< 3 {
				d := abs(int(pixels[i + c]) - int(pixels[j + c]))
				hi_sum += d
				if d > hi_max do hi_max = d
			}
		}
	}

	for x in 0 ..< w {
		a := x * 4
		b := ((h - 1) * w + x) * 4
		for c in 0 ..< 3 {
			d := abs(int(pixels[a + c]) - int(pixels[b + c]))
			v_sum += d
			if d > v_max do v_max = d
		}
		for y in 0 ..< h - 1 {
			i := (y * w + x) * 4
			j := ((y + 1) * w + x) * 4
			for c in 0 ..< 3 {
				d := abs(int(pixels[i + c]) - int(pixels[j + c]))
				vi_sum += d
				if d > vi_max do vi_max = d
			}
		}
	}

	s.h_mean = f32(h_sum) / f32(h * 3)
	s.h_max = f32(h_max)
	s.h_inner_mean = f32(hi_sum) / f32((w - 1) * h * 3)
	s.h_inner_max = f32(hi_max)
	s.v_mean = f32(v_sum) / f32(w * 3)
	s.v_max = f32(v_max)
	s.v_inner_mean = f32(vi_sum) / f32(w * (h - 1) * 3)
	s.v_inner_max = f32(vi_max)
	return s
}

@(private = "file")
surface_all_pixels_opaque :: proc(pixels: []u8) -> bool {
	for i := 3; i < len(pixels); i += 4 {
		if pixels[i] != 255 do return false
	}
	return true
}

@(private = "file")
surface_expect_seam_reasonable :: proc(t: ^testing.T, label: string, s: Surface_Seam_Stats) {
	testing.expectf(t, s.h_mean <= s.h_inner_mean * 2.0 + 2.0,
		"%s: left/right seam mean %.3f vs interior mean %.3f", label, s.h_mean, s.h_inner_mean)
	testing.expectf(t, s.h_max <= max(s.h_inner_max * 2.0, 32.0),
		"%s: left/right seam max %.0f vs interior max %.0f", label, s.h_max, s.h_inner_max)
	testing.expectf(t, s.v_mean <= s.v_inner_mean * 2.0 + 2.0,
		"%s: top/bottom seam mean %.3f vs interior mean %.3f", label, s.v_mean, s.v_inner_mean)
	testing.expectf(t, s.v_max <= max(s.v_inner_max * 2.0, 32.0),
		"%s: top/bottom seam max %.0f vs interior max %.0f", label, s.v_max, s.v_inner_max)
}

@(private = "file")
surface_pixel_changed :: proc(a, b: []u8, i: int) -> bool {
	return a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2]
}

@(private = "file")
surface_changed_pixels :: proc(a, b: []u8) -> int {
	if len(a) != len(b) do return -1
	count := 0
	for i := 0; i < len(a); i += 4 {
		if surface_pixel_changed(a, b, i) do count += 1
	}
	return count
}

@(private = "file")
surface_edge_changed_pixels :: proc(base, changed: []u8, w, h: int) -> int {
	if len(base) < w * h * 4 || len(changed) < w * h * 4 do return 0
	count := 0
	deltas := [4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
	for y in 0 ..< h {
		for x in 0 ..< w {
			i := (y * w + x) * 4
			if !surface_pixel_changed(base, changed, i) do continue
			edge := false
			for delta in deltas {
				nx := x + delta[0]
				ny := y + delta[1]
				if nx < 0 do nx = w - 1
				if nx >= w do nx = 0
				if ny < 0 do ny = h - 1
				if ny >= h do ny = 0
				j := (ny * w + nx) * 4
				for c in 0 ..< 3 {
					d := int(base[i + c]) - int(base[j + c])
					if d < 0 do d = -d
					if d > 8 do edge = true
				}
			}
			if edge do count += 1
		}
	}
	return count
}

@(private = "file")
surface_set_detail_defaults :: proc(layer: ^texsuite.Layer, kind: texsuite.Details_Kind) {
	layer.detail_kind = kind
	layer.color_a = texsuite.details_kind_default_color(kind)
	switch kind {
	case .Rivets:
		layer.detail_size = 4
		layer.detail_spacing = 16
	case .Scratches:
		layer.detail_size = 16
		layer.detail_count = 8
	case .Cracks:
		layer.detail_size = 28
		layer.detail_count = 3
	case .Panel_Lines:
		layer.detail_size = 2
		layer.detail_spacing = 16
	}
}

@(private = "file")
surface_detail_kind_label :: proc(kind: texsuite.Details_Kind) -> string {
	switch kind {
	case .Rivets:
		return "Rivets"
	case .Scratches:
		return "Scratches"
	case .Cracks:
		return "Cracks"
	case .Panel_Lines:
		return "Panel lines"
	}
	return "Details"
}

@(private = "file")
surface_flat_doc :: proc(seed: u64, w := 64, h := 64) -> texsuite.Document {
	doc := texsuite.doc_init(w, h, seed)
	_ = texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[0].color_a = {0.55, 0.52, 0.48}
	return doc
}

@(private = "file")
surface_base_doc :: proc(backdrop: texsuite.Layer_Kind, seed: u64, w := 64, h := 64) -> texsuite.Document {
	if backdrop == .Flat {
		return surface_flat_doc(seed, w, h)
	}
	doc := texsuite.doc_init(w, h, seed)
	_ = texsuite.doc_add_layer(&doc, backdrop)
	return doc
}

@(private = "file")
surface_add_corrosion :: proc(doc: ^texsuite.Document) -> int {
	return texsuite.doc_add_layer(doc, .Corrosion)
}

@(private = "file")
surface_add_details :: proc(doc: ^texsuite.Document, kind: texsuite.Details_Kind) -> int {
	idx := texsuite.doc_add_layer(doc, .Details)
	if idx >= 0 {
		surface_set_detail_defaults(&doc.layers[idx], kind)
	}
	return idx
}

@(private = "file")
surface_luminance_at :: proc(pixels: []u8, i: int) -> f32 {
	return f32(0.2126) * f32(pixels[i]) + f32(0.7152) * f32(pixels[i + 1]) + f32(0.0722) * f32(pixels[i + 2])
}

@(private = "file")
surface_paint_edge_doc :: proc(split_x: int, seed: u64) -> texsuite.Document {
	doc := texsuite.doc_init(64, 64, seed)
	paint := texsuite.doc_ensure_paint(&doc)
	left := [3]u8{220, 120, 60}
	right := [3]u8{40, 60, 180}
	for y in 0 ..< doc.height {
		for x in 0 ..< doc.width {
			i := (y * doc.width + x) * 4
			c := left if x < split_x else right
			doc.layers[paint].pixels[i] = c[0]
			doc.layers[paint].pixels[i + 1] = c[1]
			doc.layers[paint].pixels[i + 2] = c[2]
			doc.layers[paint].pixels[i + 3] = 255
		}
	}
	return doc
}

@(private = "file")
surface_write_old_layer :: proc(
	b: ^strings.Builder,
	kind: string,
	on: int,
	strength: f32,
	blend: string,
	ca, cb: texsuite.Colour,
	scale, detail: f32,
	cells_x, cells_y: int,
	mortar, variation: f32,
	seed_offset: u32,
) {
	strings.write_string(b, "layer\n")
	fmt.sbprintf(b, "kind %s\n", kind)
	fmt.sbprintf(b, "on %d\n", on)
	fmt.sbprintf(b, "strength %.9g\n", strength)
	fmt.sbprintf(b, "blend %s\n", blend)
	fmt.sbprintf(b, "color_a %.9g %.9g %.9g\n", ca[0], ca[1], ca[2])
	fmt.sbprintf(b, "color_b %.9g %.9g %.9g\n", cb[0], cb[1], cb[2])
	fmt.sbprintf(b, "scale %.9g\n", scale)
	fmt.sbprintf(b, "detail %.9g\n", detail)
	fmt.sbprintf(b, "cells_x %d\n", cells_x)
	fmt.sbprintf(b, "cells_y %d\n", cells_y)
	fmt.sbprintf(b, "mortar %.9g\n", mortar)
	fmt.sbprintf(b, "variation %.9g\n", variation)
	fmt.sbprintf(b, "seed_offset %d\n", seed_offset)
}

@(private = "file")
surface_write_png :: proc(path: string, pixels: []u8, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 4, depth = 8}
	img.pixels = make([dynamic]u8, len(pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], pixels)
	buf := make([dynamic]u8)
	defer delete(buf)
	if png.save_to_buffer(&buf, &img) != nil do return false
	return os.write_entire_file(path, buf[:]) == nil
}

@(private = "file")
Surface_Old_Layer_Expect :: struct {
	kind:    texsuite.Layer_Kind,
	on:      bool,
	strength: f32,
	blend:   texsuite.Blend_Mode,
	ca:      texsuite.Colour,
	cb:      texsuite.Colour,
	scale:   f32,
	detail:  f32,
	cx:      int,
	cy:      int,
	mortar:  f32,
	variation: f32,
	offset:  u32,
}

@(test)
surface_new_layer_defaults_and_enum_order_match_contract :: proc(t: ^testing.T) {
	testing.expect(t, int(texsuite.Layer_Kind.Flat) == 0, "Layer_Kind Flat is 0")
	testing.expect(t, int(texsuite.Layer_Kind.Noise) == 1, "Layer_Kind Noise is 1")
	testing.expect(t, int(texsuite.Layer_Kind.Bricks) == 2, "Layer_Kind Bricks is 2")
	testing.expect(t, int(texsuite.Layer_Kind.Tiles) == 3, "Layer_Kind Tiles is 3")
	testing.expect(t, int(texsuite.Layer_Kind.Grime) == 4, "Layer_Kind Grime is 4")
	testing.expect(t, int(texsuite.Layer_Kind.Edge_Wear) == 5, "Layer_Kind Edge_Wear is 5")
	testing.expect(t, int(texsuite.Layer_Kind.Corrosion) == 6, "Layer_Kind Corrosion is 6")
	testing.expect(t, int(texsuite.Layer_Kind.Details) == 7, "Layer_Kind Details is 7")
	testing.expect(t, int(texsuite.Layer_Kind.Paint) == 8, "Layer_Kind Paint is 8")

	testing.expect(t, int(texsuite.Details_Kind.Rivets) == 0, "Details_Kind Rivets is 0")
	testing.expect(t, int(texsuite.Details_Kind.Scratches) == 1, "Details_Kind Scratches is 1")
	testing.expect(t, int(texsuite.Details_Kind.Cracks) == 2, "Details_Kind Cracks is 2")
	testing.expect(t, int(texsuite.Details_Kind.Panel_Lines) == 3, "Details_Kind Panel_Lines is 3")

	corrosion := texsuite.layer_default(.Corrosion)
	testing.expect(t, corrosion.kind == .Corrosion && corrosion.on && corrosion.strength == 0.85 &&
		corrosion.blend == .Normal, "Corrosion layer defaults")
	testing.expect(t, corrosion.color_a == [3]f32{0.72, 0.40, 0.18} &&
		corrosion.color_b == [3]f32{0.24, 0.10, 0.05}, "Corrosion rust colours")
	testing.expect(t, corrosion.corrosion_amount == 0.6 && corrosion.corrosion_size == 4 &&
		corrosion.corrosion_roughness == 0.5 && corrosion.corrosion_streaks == 0.4,
		"Corrosion parameter defaults")

	testing.expect(t, texsuite.details_kind_default_color(.Rivets) == [3]f32{0.66, 0.66, 0.64},
		"Rivets default colour")
	testing.expect(t, texsuite.details_kind_default_color(.Scratches) == [3]f32{0.78, 0.76, 0.72},
		"Scratches default colour")
	testing.expect(t, texsuite.details_kind_default_color(.Cracks) == [3]f32{0.10, 0.09, 0.08},
		"Cracks default colour")
	testing.expect(t, texsuite.details_kind_default_color(.Panel_Lines) == [3]f32{0.12, 0.12, 0.13},
		"Panel lines default colour")

	details := texsuite.layer_default(.Details)
	testing.expect(t, details.kind == .Details && details.on && details.strength == 0.85 &&
		details.blend == .Normal, "Details layer defaults")
	testing.expect(t, details.color_a == texsuite.details_kind_default_color(.Rivets),
		"Details colour defaults to the Rivets colour")
	testing.expect(t, details.detail_kind == .Rivets && details.detail_size == 4 &&
		details.detail_spacing == 16 && details.detail_count == 6 && details.detail_depth == 2,
		"Details parameter defaults")
}

@(test)
surface_corrosion_is_seamless_on_bricks_and_flat :: proc(t: ^testing.T) {
	backdrops := [2]texsuite.Layer_Kind{.Bricks, .Flat}
	sizes := [2]int{64, 256}
	for backdrop in backdrops {
		for size in sizes {
			doc := surface_base_doc(backdrop, 12345)
			_ = surface_add_corrosion(&doc)
			pixels, ok := texsuite.render_at(&doc, size, size)
			if testing.expectf(t, ok && len(pixels) == size * size * 4,
				"corrosion over %v at %d rendered", backdrop, size) {
				testing.expectf(t, surface_all_pixels_opaque(pixels),
					"corrosion over %v at %d is opaque", backdrop, size)
				stats := surface_seam_stats(pixels, size, size)
				label := fmt.tprintf("Corrosion over %v at %d", backdrop, size)
				surface_expect_seam_reasonable(t, label, stats)
			}
			if pixels != nil do delete(pixels)
			texsuite.doc_destroy(&doc)
		}
	}
}

@(test)
surface_corrosion_grows_from_below_edges_and_streaks_change_output :: proc(t: ^testing.T) {
	seed := u64(12345)

	bricks_doc := surface_base_doc(.Bricks, seed)
	defer texsuite.doc_destroy(&bricks_doc)
	bricks_base := texsuite.render(&bricks_doc)
	defer delete(bricks_base)
	_ = surface_add_corrosion(&bricks_doc)
	bricks_corrosion := texsuite.render(&bricks_doc)
	defer delete(bricks_corrosion)

	flat_doc := surface_flat_doc(seed)
	defer texsuite.doc_destroy(&flat_doc)
	flat_base := texsuite.render(&flat_doc)
	defer delete(flat_base)
	_ = surface_add_corrosion(&flat_doc)
	flat_corrosion := texsuite.render(&flat_doc)
	defer delete(flat_corrosion)

	brick_changed := surface_changed_pixels(bricks_base, bricks_corrosion)
	flat_changed := surface_changed_pixels(flat_base, flat_corrosion)
	testing.expectf(t, brick_changed > 0, "Corrosion over Bricks changes %d pixels", brick_changed)
	testing.expectf(t, flat_changed > 0,
		"Corrosion over Flat still makes loose-spot changes: %d pixels", flat_changed)
	testing.expectf(t, brick_changed > flat_changed,
		"Corrosion over Bricks (%d) should change more pixels than loose spots over Flat (%d)",
		brick_changed, flat_changed)
	testing.expectf(t, !slice.equal(bricks_corrosion, flat_corrosion),
		"Corrosion output depends on the layer below (Bricks vs Flat)")

	edge_changed := surface_edge_changed_pixels(bricks_base, bricks_corrosion, 64, 64)
	testing.expectf(t, edge_changed > 0,
		"Corrosion changes pixels next to brick/mortar edges: %d", edge_changed)

	// Streaks: 0 and 1 produce different output, and both stay seamless.
	streak0_doc := surface_base_doc(.Bricks, seed)
	defer texsuite.doc_destroy(&streak0_doc)
	_ = surface_add_corrosion(&streak0_doc)
	streak0_doc.layers[1].corrosion_streaks = 0
	streak1_doc := surface_base_doc(.Bricks, seed)
	defer texsuite.doc_destroy(&streak1_doc)
	_ = surface_add_corrosion(&streak1_doc)
	streak1_doc.layers[1].corrosion_streaks = 1
	streak0 := texsuite.render(&streak0_doc)
	defer delete(streak0)
	streak1 := texsuite.render(&streak1_doc)
	defer delete(streak1)
	testing.expect(t, !slice.equal(streak0, streak1), "Corrosion streaks 0 and 1 differ")
	testing.expect(t, surface_all_pixels_opaque(streak0) && surface_all_pixels_opaque(streak1),
		"Streaked corrosion is opaque")
	surface_expect_seam_reasonable(t, "Corrosion streaks 0", surface_seam_stats(streak0, 64, 64))
	surface_expect_seam_reasonable(t, "Corrosion streaks 1", surface_seam_stats(streak1, 64, 64))
	streak1_big, big_ok := texsuite.render_at(&streak1_doc, 256, 256)
	if testing.expectf(t, big_ok && len(streak1_big) == 256 * 256 * 4,
		"Streaked corrosion renders at 256") {
		testing.expect(t, surface_all_pixels_opaque(streak1_big), "Streaked corrosion at 256 is opaque")
		surface_expect_seam_reasonable(t, "Corrosion streaks 1 at 256",
			surface_seam_stats(streak1_big, 256, 256))
	}
	if streak1_big != nil do delete(streak1_big)
}

@(test)
surface_details_are_seamless_on_bricks_and_flat :: proc(t: ^testing.T) {
	backdrops := [2]texsuite.Layer_Kind{.Bricks, .Flat}
	detail_kinds := [4]texsuite.Details_Kind{.Rivets, .Scratches, .Cracks, .Panel_Lines}
	sizes := [2]int{64, 256}
	for backdrop in backdrops {
		for kind in detail_kinds {
			for size in sizes {
				doc := surface_base_doc(backdrop, 54321)
				_ = surface_add_details(&doc, kind)
				pixels, ok := texsuite.render_at(&doc, size, size)
				if testing.expectf(t, ok && len(pixels) == size * size * 4,
					"Details %s over %v at %d rendered",
					surface_detail_kind_label(kind), backdrop, size) {
					testing.expectf(t, surface_all_pixels_opaque(pixels),
						"Details %s over %v at %d is opaque",
						surface_detail_kind_label(kind), backdrop, size)
					stats := surface_seam_stats(pixels, size, size)
					label := fmt.tprintf("Details %s over %v at %d",
						surface_detail_kind_label(kind), backdrop, size)
					surface_expect_seam_reasonable(t, label, stats)
				}
				if pixels != nil do delete(pixels)
				texsuite.doc_destroy(&doc)
			}
		}
	}
}

@(test)
surface_details_kinds_are_visible_distinct_embossed_and_parameterised :: proc(t: ^testing.T) {
	seed := u64(24680)
	flat_doc := surface_flat_doc(seed)
	defer texsuite.doc_destroy(&flat_doc)
	flat_base := texsuite.render(&flat_doc)
	defer delete(flat_base)

	detail_kinds := [4]texsuite.Details_Kind{.Rivets, .Scratches, .Cracks, .Panel_Lines}
	rendered: [4][]u8
	defer {
		for pixels in rendered {
			if pixels != nil do delete(pixels)
		}
	}

	for kind, k in detail_kinds {
		label := surface_detail_kind_label(kind)
		doc := surface_flat_doc(seed)
		_ = surface_add_details(&doc, kind)
		pixels := texsuite.render(&doc)
		rendered[k] = pixels
		testing.expectf(t, pixels != nil && surface_all_pixels_opaque(pixels),
			"Details %s renders opaque pixels", label)
		if pixels != nil {
			changed := surface_changed_pixels(flat_base, pixels)
			testing.expectf(t, changed > 0,
				"Details %s visibly changes flat pixels: %d", label, changed)
		}

		// Depth 0 removes the emboss highlight/shadow, so the output must change.
		depth_doc := texsuite.doc_clone(&doc)
		depth_doc.layers[1].detail_depth = 0
		depth_pixels := texsuite.render(&depth_doc)
		testing.expectf(t, depth_pixels != nil && !slice.equal(pixels, depth_pixels),
			"Details %s depth 0 vs depth 2 differs (emboss)", label)
		if depth_pixels != nil do delete(depth_pixels)
		texsuite.doc_destroy(&depth_doc)

		// Colour change.
		colour_doc := texsuite.doc_clone(&doc)
		colour_doc.layers[1].color_a = {0.92, 0.12, 0.08}
		colour_pixels := texsuite.render(&colour_doc)
		testing.expectf(t, colour_pixels != nil && !slice.equal(pixels, colour_pixels),
			"Details %s colour change affects output", label)
		if colour_pixels != nil do delete(colour_pixels)
		texsuite.doc_destroy(&colour_doc)

		// Size change.
		size_doc := texsuite.doc_clone(&doc)
		size_doc.layers[1].detail_size += 4
		size_pixels := texsuite.render(&size_doc)
		testing.expectf(t, size_pixels != nil && !slice.equal(pixels, size_pixels),
			"Details %s size change affects output", label)
		if size_pixels != nil do delete(size_pixels)
		texsuite.doc_destroy(&size_doc)

		// Spacing for Rivets/Panel lines, count for Scratches/Cracks.
		switch kind {
		case .Rivets, .Panel_Lines:
			spacing_doc := texsuite.doc_clone(&doc)
			spacing_doc.layers[1].detail_spacing = 24
			spacing_pixels := texsuite.render(&spacing_doc)
			testing.expectf(t, spacing_pixels != nil && !slice.equal(pixels, spacing_pixels),
				"Details %s spacing change affects output", label)
			if spacing_pixels != nil do delete(spacing_pixels)
			texsuite.doc_destroy(&spacing_doc)
		case .Scratches, .Cracks:
			count_doc := texsuite.doc_clone(&doc)
			count_doc.layers[1].detail_count += 4
			count_pixels := texsuite.render(&count_doc)
			testing.expectf(t, count_pixels != nil && !slice.equal(pixels, count_pixels),
				"Details %s count change affects output", label)
			if count_pixels != nil do delete(count_pixels)
			texsuite.doc_destroy(&count_doc)
		}
		texsuite.doc_destroy(&doc)
	}

	for i in 0 ..< len(detail_kinds) {
		if rendered[i] == nil do continue
		for j in i + 1 ..< len(detail_kinds) {
			if rendered[j] == nil do continue
			testing.expectf(t, !slice.equal(rendered[i], rendered[j]),
				"Details %s and %s renders are distinct",
				surface_detail_kind_label(detail_kinds[i]), surface_detail_kind_label(detail_kinds[j]))
		}
	}
}

@(test)
surface_seed_clone_and_render_size_contract :: proc(t: ^testing.T) {
	seed := u64(0x123456789ABCDEF0)

	// Corrosion over Bricks: same seed/fields match, another seed differs, clone matches.
	c1_doc := surface_base_doc(.Bricks, seed)
	defer texsuite.doc_destroy(&c1_doc)
	_ = surface_add_corrosion(&c1_doc)
	c2_doc := surface_base_doc(.Bricks, seed)
	defer texsuite.doc_destroy(&c2_doc)
	_ = surface_add_corrosion(&c2_doc)
	c3_doc := surface_base_doc(.Bricks, seed + 1)
	defer texsuite.doc_destroy(&c3_doc)
	_ = surface_add_corrosion(&c3_doc)
	c1 := texsuite.render(&c1_doc)
	defer delete(c1)
	c2 := texsuite.render(&c2_doc)
	defer delete(c2)
	c3 := texsuite.render(&c3_doc)
	defer delete(c3)
	testing.expect(t, slice.equal(c1, c2), "same-seed Corrosion renders byte-identically")
	testing.expect(t, !slice.equal(c1, c3), "a different document seed changes Corrosion output")
	clone := texsuite.doc_clone(&c1_doc)
	defer texsuite.doc_destroy(&clone)
	testing.expect(t, suite_document_equal(&c1_doc, &clone), "Corrosion clone fields match")
	clone_px := texsuite.render(&clone)
	defer delete(clone_px)
	testing.expect(t, slice.equal(c1, clone_px), "Corrosion clone renders identically")

	detail_kinds := [4]texsuite.Details_Kind{.Rivets, .Scratches, .Cracks, .Panel_Lines}
	for kind in detail_kinds {
		label := surface_detail_kind_label(kind)
		d1_doc := surface_flat_doc(seed)
		_ = surface_add_details(&d1_doc, kind)
		d2_doc := surface_flat_doc(seed)
		_ = surface_add_details(&d2_doc, kind)
		d3_doc := surface_flat_doc(seed + 1)
		_ = surface_add_details(&d3_doc, kind)
		d1 := texsuite.render(&d1_doc)
		d2 := texsuite.render(&d2_doc)
		d3 := texsuite.render(&d3_doc)
		testing.expectf(t, slice.equal(d1, d2), "same-seed Details %s renders byte-identically", label)
		testing.expectf(t, !slice.equal(d1, d3), "a different seed changes Details %s output", label)
		dclone := texsuite.doc_clone(&d1_doc)
		testing.expectf(t, suite_document_equal(&d1_doc, &dclone), "Details %s clone fields match", label)
		dclone_px := texsuite.render(&dclone)
		testing.expectf(t, slice.equal(d1, dclone_px), "Details %s clone renders identically", label)
		delete(d1)
		delete(d2)
		delete(d3)
		delete(dclone_px)
		texsuite.doc_destroy(&dclone)
		texsuite.doc_destroy(&d1_doc)
		texsuite.doc_destroy(&d2_doc)
		texsuite.doc_destroy(&d3_doc)
	}

	// render_at at 64 and 256: correct length, opaque, fresh (not nearest-resampled),
	// seamless at 256, and export_all writes matching PNG/TGA files.
	doc := surface_flat_doc(seed)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Bricks)
	_ = surface_add_corrosion(&doc)
	_ = surface_add_details(&doc, .Scratches)

	px64, ok64 := texsuite.render_at(&doc, 64, 64)
	defer delete(px64)
	px256, ok256 := texsuite.render_at(&doc, 256, 256)
	defer delete(px256)
	if testing.expect(t, ok64 && len(px64) == 64 * 64 * 4, "render_at 64 succeeds with correct length") {
		testing.expect(t, surface_all_pixels_opaque(px64), "render_at 64 is opaque")
	}
	if testing.expect(t, ok256 && len(px256) == 256 * 256 * 4, "render_at 256 succeeds with correct length") {
		testing.expect(t, surface_all_pixels_opaque(px256), "render_at 256 is opaque")
		surface_expect_seam_reasonable(t, "new layers at 256",
			surface_seam_stats(px256, 256, 256))
	}
	if ok64 && ok256 {
		resampled, resample_ok := texsuite.resample_nearest(px64, 64, 64, 256, 256)
		if testing.expect(t, resample_ok && len(resampled) == len(px256),
			"nearest resample of 64 to 256 succeeds") {
			testing.expect(t, !slice.equal(px256, resampled),
				"render_at 256 is fresh at target size, not nearest-resampled 64")
		}
		if resampled != nil do delete(resampled)
	}

	dir := suite_temp_dir("surface_export")
	defer suite_temp_cleanup(dir)
	sizes := [2]int{64, 256}
	export_ok, export_message := texsuite.export_all(&doc, dir, "surface", sizes[:], false)
	testing.expectf(t, export_ok, "export_all with new layers failed: %s", export_message)
	paths := texsuite.export_paths(dir, "surface", sizes[:], doc.width, doc.height)
	defer {
		for path in paths do delete(path)
		delete(paths)
	}
	if testing.expectf(t, len(paths) == 4, "export_all wrote %d paths, expected 4", len(paths)) {
		for size, k in sizes {
			expected, render_ok := texsuite.render_at(&doc, size, size)
			if !testing.expectf(t, render_ok, "render_at %d for export comparison failed", size) {
				if expected != nil do delete(expected)
				continue
			}
			png_path := paths[k * 2]
			pimg, perr := png.load_from_file(png_path)
			if testing.expectf(t, perr == nil && pimg != nil, "PNG %d decode failed: %v", size, perr) {
				testing.expectf(t, pimg.width == size && pimg.height == size,
					"PNG %d size is %dx%d", size, pimg.width, pimg.height)
				testing.expectf(t, len(pimg.pixels) == len(expected),
					"PNG %d has %d bytes, expected %d", size, len(pimg.pixels), len(expected))
				if len(pimg.pixels) == len(expected) {
					testing.expectf(t, slice.equal(pimg.pixels[:], expected),
						"PNG %d pixels match render_at", size)
				}
				testing.expectf(t, surface_all_pixels_opaque(pimg.pixels[:]),
					"PNG %d pixels are opaque", size)
				png.destroy(pimg)
			} else if pimg != nil {
				png.destroy(pimg)
			}

			tga_path := paths[k * 2 + 1]
			timg, terr := tga.load_from_file(tga_path)
			if testing.expectf(t, terr == nil && timg != nil, "TGA %d decode failed: %v", size, terr) {
				testing.expectf(t, timg.width == size && timg.height == size,
					"TGA %d size is %dx%d", size, timg.width, timg.height)
				testing.expectf(t, len(timg.pixels) == len(expected),
					"TGA %d has %d bytes, expected %d", size, len(timg.pixels), len(expected))
				if len(timg.pixels) == len(expected) {
					testing.expectf(t, slice.equal(timg.pixels[:], expected),
						"TGA %d pixels match render_at", size)
				}
				testing.expectf(t, surface_all_pixels_opaque(timg.pixels[:]),
					"TGA %d pixels are opaque", size)
				tga.destroy(timg)
			} else if timg != nil {
				tga.destroy(timg)
			}
			delete(expected)
		}
	}
}

@(test)
surface_new_layers_save_open_roundtrip_and_format :: proc(t: ^testing.T) {
	dir := suite_temp_dir("surface_save_open")
	defer suite_temp_cleanup(dir)

	doc := texsuite.doc_init(32, 32, u64(0xABCDEF0123456789))
	defer texsuite.doc_destroy(&doc)
	texsuite.palette_add(&doc.palette, {10, 20, 30})
	texsuite.palette_add(&doc.palette, {200, 40, 60})

	flat := texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[flat].color_a = {0.25, 0.50, 0.75}
	doc.layers[flat].strength = 0.90

	bricks := texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[bricks].color_a = {0.50, 0.28, 0.20}
	doc.layers[bricks].color_b = {0.24, 0.22, 0.20}
	doc.layers[bricks].cells_x = 5
	doc.layers[bricks].cells_y = 6
	doc.layers[bricks].mortar = 0.12
	doc.layers[bricks].variation = 0.30
	doc.layers[bricks].strength = 0.70
	doc.layers[bricks].blend = .Overlay

	corrosion := texsuite.doc_add_layer(&doc, .Corrosion)
	doc.layers[corrosion].color_a = {0.70, 0.30, 0.10}
	doc.layers[corrosion].color_b = {0.20, 0.05, 0.02}
	doc.layers[corrosion].strength = 0.77
	doc.layers[corrosion].blend = .Multiply
	doc.layers[corrosion].corrosion_amount = 0.33
	doc.layers[corrosion].corrosion_size = 7
	doc.layers[corrosion].corrosion_roughness = 0.21
	doc.layers[corrosion].corrosion_streaks = 0.88

	rivets := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[rivets].color_a = {0.10, 0.20, 0.30}
	doc.layers[rivets].strength = 0.66
	doc.layers[rivets].blend = .Screen
	doc.layers[rivets].detail_kind = .Rivets
	doc.layers[rivets].detail_size = 5
	doc.layers[rivets].detail_spacing = 13
	doc.layers[rivets].detail_count = 4
	doc.layers[rivets].detail_depth = 1.5

	scratches := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[scratches].color_a = {0.80, 0.70, 0.60}
	doc.layers[scratches].strength = 0.55
	doc.layers[scratches].detail_kind = .Scratches
	doc.layers[scratches].detail_size = 17
	doc.layers[scratches].detail_spacing = 7
	doc.layers[scratches].detail_count = 9
	doc.layers[scratches].detail_depth = 3

	cracks := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[cracks].color_a = {0.90, 0.20, 0.10}
	doc.layers[cracks].strength = 0.60
	doc.layers[cracks].detail_kind = .Cracks
	doc.layers[cracks].detail_size = 29
	doc.layers[cracks].detail_spacing = 11
	doc.layers[cracks].detail_count = 4
	doc.layers[cracks].detail_depth = 2.5

	panel := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[panel].color_a = {0.40, 0.50, 0.60}
	doc.layers[panel].strength = 0.70
	doc.layers[panel].detail_kind = .Panel_Lines
	doc.layers[panel].detail_size = 3
	doc.layers[panel].detail_spacing = 19
	doc.layers[panel].detail_count = 7
	doc.layers[panel].detail_depth = 1

	paint := texsuite.doc_ensure_paint(&doc)
	texsuite.brush_stamp(&doc.layers[paint], doc.width, doc.height, 4, 5, 3, {200, 30, 40})
	texsuite.brush_line(&doc.layers[paint], doc.width, doc.height, 1, 1, 10, 8, 2, {20, 220, 90})
	testing.expect(t, len(doc.layers) == 8, "new-layer fixture has eight layers")

	path := fmt.aprintf("%s/new-layers.texlab", dir)
	defer delete(path)
	save_ok, save_message := texsuite.save_doc(&doc, path, false)
	testing.expectf(t, save_ok && len(save_message) == 0, "save_doc new layers failed: %s", save_message)
	text_bytes, read_err := os.read_entire_file(path, context.allocator)
	if testing.expectf(t, read_err == nil, "could not read saved new-layer file") {
		text := string(text_bytes)
		new_keys := [13]string{
			"kind Corrosion",
			"corrosion_amount",
			"corrosion_size",
			"corrosion_roughness",
			"corrosion_streaks",
			"kind Details",
			"detail_kind",
			"detail_size",
			"detail_spacing",
			"detail_count",
			"detail_depth",
			"detail_kind Rivets",
			"detail_kind Panel_Lines",
		}
		for key in new_keys {
			testing.expectf(t, strings.contains(text, key), "saved new-layer text contains %q", key)
		}
	}
	if text_bytes != nil do delete(text_bytes)

	loaded, load_ok, load_message := texsuite.load_doc(path)
	defer texsuite.doc_destroy(&loaded)
	if testing.expectf(t, load_ok && len(load_message) == 0,
		"load_doc new layers failed: %s", load_message) {
		testing.expect(t, suite_document_equal(&doc, &loaded),
			"new-layer document fields and pixels roundtrip")
		if len(loaded.layers) == len(doc.layers) {
			testing.expectf(t, loaded.layers[corrosion].corrosion_amount == 0.33 &&
				loaded.layers[corrosion].corrosion_size == 7 &&
				loaded.layers[corrosion].corrosion_roughness == 0.21 &&
				loaded.layers[corrosion].corrosion_streaks == 0.88,
				"custom corrosion fields survive save/load")
			testing.expectf(t, loaded.layers[panel].detail_kind == .Panel_Lines &&
				loaded.layers[panel].detail_size == 3 &&
				loaded.layers[panel].detail_spacing == 19 &&
				loaded.layers[panel].detail_count == 7 &&
				loaded.layers[panel].detail_depth == 1,
				"custom details fields survive save/load")
		}
		before_px := texsuite.render(&doc)
		defer delete(before_px)
		after_px := texsuite.render(&loaded)
		defer delete(after_px)
		testing.expect(t, slice.equal(before_px, after_px),
			"new-layer render bytes match after reload")
	}

	// Resave and reload the loaded document.
	resaved_path := fmt.aprintf("%s/new-layers-resaved.texlab", dir)
	defer delete(resaved_path)
	resave_ok, resave_message := texsuite.save_doc(&loaded, resaved_path, false)
	testing.expectf(t, resave_ok && len(resave_message) == 0,
		"resave new layers failed: %s", resave_message)
	reloaded, reload_ok, reload_message := texsuite.load_doc(resaved_path)
	defer texsuite.doc_destroy(&reloaded)
	if testing.expectf(t, reload_ok && len(reload_message) == 0,
		"reload resaved new layers failed: %s", reload_message) {
		testing.expect(t, suite_document_equal(&loaded, &reloaded),
			"resaved new-layer document matches")
		first_px := texsuite.render(&loaded)
		defer delete(first_px)
		second_px := texsuite.render(&reloaded)
		defer delete(second_px)
		testing.expect(t, slice.equal(first_px, second_px),
			"resaved new-layer render bytes match")
	}

	// Old kinds only: saved text must not contain any new-kind keys.
	old_doc := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&old_doc)
	old_path := fmt.aprintf("%s/old-kinds.texlab", dir)
	defer delete(old_path)
	old_save_ok, old_save_message := texsuite.save_doc(&old_doc, old_path, false)
	testing.expectf(t, old_save_ok && len(old_save_message) == 0,
		"save_doc old kinds failed: %s", old_save_message)
	old_bytes, old_read_err := os.read_entire_file(old_path, context.allocator)
	if testing.expectf(t, old_read_err == nil, "could not read old-kind file") {
		old_text := string(old_bytes)
		testing.expect(t, !strings.contains(old_text, "corrosion_amount"),
			"old-kind file omits corrosion_amount")
		testing.expect(t, !strings.contains(old_text, "corrosion_size"),
			"old-kind file omits corrosion_size")
		testing.expect(t, !strings.contains(old_text, "corrosion_roughness"),
			"old-kind file omits corrosion_roughness")
		testing.expect(t, !strings.contains(old_text, "corrosion_streaks"),
			"old-kind file omits corrosion_streaks")
		testing.expect(t, !strings.contains(old_text, "detail_kind"),
			"old-kind file omits detail_kind")
		testing.expect(t, !strings.contains(old_text, "detail_size"),
			"old-kind file omits detail_size")
		testing.expect(t, !strings.contains(old_text, "detail_spacing"),
			"old-kind file omits detail_spacing")
		testing.expect(t, !strings.contains(old_text, "detail_count"),
			"old-kind file omits detail_count")
		testing.expect(t, !strings.contains(old_text, "detail_depth"),
			"old-kind file omits detail_depth")
	}
	if old_bytes != nil do delete(old_bytes)
}

@(test)
surface_legacy_and_missing_extra_key_files_load :: proc(t: ^testing.T) {
	dir := suite_temp_dir("surface_legacy")
	defer suite_temp_cleanup(dir)

	// A handwritten legacy texlab 1 file with only old layer keys and old kinds.
	legacy_path := fmt.aprintf("%s/legacy.texlab", dir)
	defer delete(legacy_path)
	raw := make([]u8, 16 * 16 * 4)
	defer delete(raw)
	p1 := (5 * 16 + 5) * 4
	raw[p1] = 200
	raw[p1 + 1] = 30
	raw[p1 + 2] = 40
	raw[p1 + 3] = 255
	p2 := (2 * 16 + 3) * 4
	raw[p2] = 20
	raw[p2 + 1] = 220
	raw[p2 + 2] = 90
	raw[p2 + 3] = 128
	encoded, _ := base64.encode(raw, base64.ENC_TABLE, context.allocator)
	defer delete(encoded)

	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintf(&b, "texlab 1\n")
	fmt.sbprintf(&b, "width 16\n")
	fmt.sbprintf(&b, "height 16\n")
	fmt.sbprintf(&b, "seed 424242\n")
	fmt.sbprintf(&b, "use_palette 0\n")
	fmt.sbprintf(&b, "palette_count 0\n")
	fmt.sbprintf(&b, "layer_count 5\n")
	surface_write_old_layer(&b, "Flat", 1, 0.9, "Normal", {0.25, 0.5, 0.75}, {0.1, 0.2, 0.3},
		1.5, 0.25, 2, 3, 0.1, 0.2, 111)
	strings.write_string(&b, "layer_end\n")
	surface_write_old_layer(&b, "Bricks", 1, 0.8, "Normal", {0.5, 0.28, 0.2}, {0.24, 0.22, 0.2},
		0, 0, 5, 6, 0.12, 0.3, 222)
	strings.write_string(&b, "layer_end\n")
	surface_write_old_layer(&b, "Grime", 1, 0.55, "Multiply", {0.2, 0.1, 0.05}, {0, 0, 0},
		4, 0.6, 0, 0, 0, 0, 333)
	strings.write_string(&b, "layer_end\n")
	surface_write_old_layer(&b, "Edge_Wear", 1, 0.75, "Add", {0.9, 0.85, 0.7}, {0, 0, 0},
		3, 0.5, 0, 0, 0, 0, 444)
	strings.write_string(&b, "layer_end\n")
	surface_write_old_layer(&b, "Paint", 1, 1, "Normal", {0, 0, 0}, {0, 0, 0},
		0, 0, 0, 0, 0, 0, 555)
	fmt.sbprintf(&b, "pixels %s\n", encoded)
	strings.write_string(&b, "layer_end\n")
	testing.expect(t, suite_write_text(legacy_path, strings.to_string(b)), "write legacy file")

	legacy, legacy_ok, legacy_message := texsuite.load_doc(legacy_path)
	defer texsuite.doc_destroy(&legacy)
	if testing.expectf(t, legacy_ok && len(legacy_message) == 0,
		"legacy file failed to load: %s", legacy_message) {
		testing.expectf(t, legacy.width == 16 && legacy.height == 16 && legacy.seed == 424242 &&
			!legacy.use_palette && len(legacy.palette) == 0,
			"legacy document header fields")
		testing.expectf(t, len(legacy.layers) == 5, "legacy file has %d layers", len(legacy.layers))
		expected := [5]Surface_Old_Layer_Expect{
			Surface_Old_Layer_Expect{
				kind = .Flat, on = true, strength = 0.9, blend = .Normal,
				ca = [3]f32{0.25, 0.5, 0.75}, cb = [3]f32{0.1, 0.2, 0.3},
				scale = 1.5, detail = 0.25, cx = 2, cy = 3,
				mortar = 0.1, variation = 0.2, offset = 111,
			},
			Surface_Old_Layer_Expect{
				kind = .Bricks, on = true, strength = 0.8, blend = .Normal,
				ca = [3]f32{0.5, 0.28, 0.2}, cb = [3]f32{0.24, 0.22, 0.2},
				scale = 0, detail = 0, cx = 5, cy = 6,
				mortar = 0.12, variation = 0.3, offset = 222,
			},
			Surface_Old_Layer_Expect{
				kind = .Grime, on = true, strength = 0.55, blend = .Multiply,
				ca = [3]f32{0.2, 0.1, 0.05}, cb = [3]f32{0, 0, 0},
				scale = 4, detail = 0.6, cx = 0, cy = 0,
				mortar = 0, variation = 0, offset = 333,
			},
			Surface_Old_Layer_Expect{
				kind = .Edge_Wear, on = true, strength = 0.75, blend = .Add,
				ca = [3]f32{0.9, 0.85, 0.7}, cb = [3]f32{0, 0, 0},
				scale = 3, detail = 0.5, cx = 0, cy = 0,
				mortar = 0, variation = 0, offset = 444,
			},
			Surface_Old_Layer_Expect{
				kind = .Paint, on = true, strength = 1, blend = .Normal,
				ca = [3]f32{0, 0, 0}, cb = [3]f32{0, 0, 0},
				scale = 0, detail = 0, cx = 0, cy = 0,
				mortar = 0, variation = 0, offset = 555,
			},
		}
		if len(legacy.layers) == 5 {
			for i in 0 ..< 5 {
				la := legacy.layers[i]
				le := expected[i]
				testing.expectf(t, la.kind == le.kind && la.on == le.on &&
					la.strength == le.strength && la.blend == le.blend,
					"legacy layer %d kind/flags match", i)
				testing.expectf(t, la.color_a == le.ca && la.color_b == le.cb,
					"legacy layer %d colours match", i)
				testing.expectf(t, la.scale == le.scale && la.detail == le.detail,
					"legacy layer %d scale/detail match", i)
				testing.expectf(t, la.cells_x == le.cx && la.cells_y == le.cy &&
					la.mortar == le.mortar && la.variation == le.variation,
					"legacy layer %d cells/mortar/variation match", i)
				testing.expectf(t, la.seed_offset == le.offset,
					"legacy layer %d seed offset matches", i)
			}
			testing.expect(t, slice.equal(legacy.layers[4].pixels, raw),
				"legacy Paint pixels match the base64 payload")
		}
		legacy_px := texsuite.render(&legacy)
		if testing.expectf(t, len(legacy_px) == 16 * 16 * 4, "legacy file renders") {
			testing.expect(t, surface_all_pixels_opaque(legacy_px),
				"legacy render is opaque")
			testing.expect(t, surface_pixel_at(legacy_px, 16, 5, 5) == [4]u8{200, 30, 40, 255},
				"legacy Paint pixel renders")
		}
		delete(legacy_px)

		resaved_path := fmt.aprintf("%s/legacy-resaved.texlab", dir)
		defer delete(resaved_path)
		resave_ok, resave_message := texsuite.save_doc(&legacy, resaved_path, false)
		testing.expectf(t, resave_ok && len(resave_message) == 0,
			"resave legacy file failed: %s", resave_message)
		resaved_bytes, resaved_err := os.read_entire_file(resaved_path, context.allocator)
		if testing.expectf(t, resaved_err == nil, "could not read resaved legacy file") {
			resaved_text := string(resaved_bytes)
			testing.expect(t, !strings.contains(resaved_text, "corrosion_"),
				"resaved old-kind file has no corrosion keys")
			testing.expect(t, !strings.contains(resaved_text, "detail_"),
				"resaved old-kind file has no detail keys")
		}
		if resaved_bytes != nil do delete(resaved_bytes)
		reloaded, reload_ok, reload_message := texsuite.load_doc(resaved_path)
		defer texsuite.doc_destroy(&reloaded)
		if testing.expectf(t, reload_ok && len(reload_message) == 0,
			"reload resaved legacy file failed: %s", reload_message) {
			testing.expect(t, suite_document_equal(&legacy, &reloaded),
				"resaved legacy document matches")
			first_px := texsuite.render(&legacy)
			defer delete(first_px)
			second_px := texsuite.render(&reloaded)
			defer delete(second_px)
			testing.expect(t, slice.equal(first_px, second_px),
				"resaved legacy render bytes match")
		}
	}

	// A new-kind texlab 1 file with no extra keys falls back to the new-kind defaults.
	missing_path := fmt.aprintf("%s/missing-extras.texlab", dir)
	defer delete(missing_path)
	mb := strings.builder_make()
	defer strings.builder_destroy(&mb)
	fmt.sbprintf(&mb, "texlab 1\n")
	fmt.sbprintf(&mb, "width 8\n")
	fmt.sbprintf(&mb, "height 8\n")
	fmt.sbprintf(&mb, "seed 777\n")
	fmt.sbprintf(&mb, "use_palette 0\n")
	fmt.sbprintf(&mb, "palette_count 0\n")
	fmt.sbprintf(&mb, "layer_count 2\n")
	surface_write_old_layer(&mb, "Corrosion", 1, 0.7, "Normal", {0.6, 0.3, 0.1}, {0.2, 0.1, 0.05},
		0, 0, 0, 0, 0, 0, 12345)
	strings.write_string(&mb, "layer_end\n")
	surface_write_old_layer(&mb, "Details", 1, 0.65, "Normal", {0.6, 0.5, 0.4}, {0, 0, 0},
		0, 0, 0, 0, 0, 0, 54321)
	strings.write_string(&mb, "layer_end\n")
	testing.expect(t, suite_write_text(missing_path, strings.to_string(mb)),
		"write new-kind file without extra keys")

	missing, missing_ok, missing_message := texsuite.load_doc(missing_path)
	defer texsuite.doc_destroy(&missing)
	if testing.expectf(t, missing_ok && len(missing_message) == 0,
		"new-kind file missing extra keys failed to load: %s", missing_message) {
		testing.expectf(t, len(missing.layers) == 2 &&
			missing.layers[0].kind == .Corrosion && missing.layers[1].kind == .Details,
			"new-kind fallback layers are Corrosion and Details")
		if len(missing.layers) == 2 {
			corrosion := missing.layers[0]
			testing.expectf(t, corrosion.strength == 0.7 &&
				corrosion.color_a == [3]f32{0.6, 0.3, 0.1} &&
				corrosion.corrosion_amount == 0.6 &&
				corrosion.corrosion_size == 4 &&
				corrosion.corrosion_roughness == 0.5 &&
				corrosion.corrosion_streaks == 0.4,
				"Corrosion fallback keeps file fields and default new fields")
			details := missing.layers[1]
			testing.expectf(t, details.strength == 0.65 &&
				details.color_a == [3]f32{0.6, 0.5, 0.4} &&
				details.detail_kind == .Rivets &&
				details.detail_size == 4 &&
				details.detail_spacing == 16 &&
				details.detail_count == 6 &&
				details.detail_depth == 2,
				"Details fallback keeps file fields and default new fields")
		}
		missing_px := texsuite.render(&missing)
		if testing.expectf(t, len(missing_px) == 8 * 8 * 4,
			"new-kind fallback document renders") {
			testing.expect(t, surface_all_pixels_opaque(missing_px),
				"new-kind fallback render is opaque")
		}
		delete(missing_px)
	}
}

SURFACE_EDGE_MAX_BIN :: 14

@(test)
surface_corrosion_rust_band_falls_off_from_one_straight_edge :: proc(t: ^testing.T) {
	// Center vertical Paint edge on a 64x64 seed-7 document. The wrapped left/right seam
	// is 32 base pixels away, outside the 14-bin analysis window around this edge.
	split_x := 32
	sizes := [3]int{64, 256, 512}
	for size in sizes {
		doc := surface_paint_edge_doc(split_x, 7)
		corrosion := surface_add_corrosion(&doc)
		ratio := f32(size) / f32(doc.width)

		doc.layers[corrosion].on = false
		base, base_ok := texsuite.render_at(&doc, size, size)
		doc.layers[corrosion].on = true
		rust, rust_ok := texsuite.render_at(&doc, size, size)
		if testing.expectf(t, base_ok && rust_ok && len(base) == size * size * 4 &&
			len(rust) == size * size * 4, "straight edge renders at %d", size) {
			testing.expectf(t, surface_all_pixels_opaque(base) && surface_all_pixels_opaque(rust),
				"straight edge renders are opaque at %d", size)
			sums: [SURFACE_EDGE_MAX_BIN + 1]f64
			counts: [SURFACE_EDGE_MAX_BIN + 1]int
			edge_coord := f32(split_x) * ratio
			for y in 0 ..< size {
				for x in 0 ..< size {
					dist := abs((f32(x) + 0.5) - edge_coord) / ratio
					bin := int(math.floor(dist))
					if bin < 0 || bin > SURFACE_EDGE_MAX_BIN do continue
					i := (y * size + x) * 4
					diff := abs(int(rust[i]) - int(base[i])) +
						abs(int(rust[i + 1]) - int(base[i + 1])) +
						abs(int(rust[i + 2]) - int(base[i + 2]))
					sums[bin] += f64(diff)
					counts[bin] += 1
				}
			}
			profile: [SURFACE_EDGE_MAX_BIN + 1]f32
			for b in 0 ..= SURFACE_EDGE_MAX_BIN {
				if counts[b] > 0 do profile[b] = f32(sums[b] / f64(counts[b]))
				testing.expectf(t, counts[b] > 0,
					"straight edge size %d bin %d has samples", size, b)
			}
			peak_bin := 0
			peak_val := profile[0]
			for b in 1 ..= SURFACE_EDGE_MAX_BIN {
				if profile[b] > peak_val {
					peak_val = profile[b]
					peak_bin = b
				}
			}
			testing.expectf(t, peak_val > 25.0,
				"size %d rust band peak is visible: %.2f", size, peak_val)
			testing.expectf(t, peak_bin <= 2,
				"size %d rust band peaks near the edge (bin %d, value %.2f)",
				size, peak_bin, peak_val)

			near_avg := (profile[0] + profile[1]) / 2.0
			shoulder_max := profile[2]
			shoulder_sum := f32(0)
			for b in 2 ..= 5 {
				if profile[b] > shoulder_max do shoulder_max = profile[b]
				shoulder_sum += profile[b]
			}
			shoulder_avg := shoulder_sum / 4.0
			testing.expectf(t, profile[0] > profile[1] && profile[1] > profile[2],
				"size %d rust band falls off steadily from the edge: %.2f %.2f %.2f",
				size, profile[0], profile[1], profile[2])
			testing.expectf(t, near_avg > shoulder_avg * 4.0,
				"size %d rust band fades out quickly beyond the edge: near %.2f shoulder %.2f",
				size, near_avg, shoulder_avg)
			testing.expectf(t, shoulder_max <= peak_val * 0.20,
				"size %d has no secondary line beside the rust band: shoulder max %.2f, peak %.2f",
				size, shoulder_max, peak_val)

			far_max := f32(0)
			for b in 6 ..= SURFACE_EDGE_MAX_BIN {
				if profile[b] > far_max do far_max = profile[b]
			}
			testing.expectf(t, peak_val > far_max * 1.15,
				"size %d edge peak is stronger than loose-spot background: peak %.2f, far %.2f",
				size, peak_val, far_max)
			// Loose spots can make a broad far-field hump, but not a thin secondary band.
			for b in 6 ..< SURFACE_EDGE_MAX_BIN {
				nb_max := max(profile[b - 1], profile[b + 1])
				testing.expectf(t, profile[b] <= nb_max * 1.35,
					"size %d has no sharp secondary peak at bin %d: %.2f vs neighbours %.2f",
					size, b, profile[b], nb_max)
			}
		}
		if base != nil do delete(base)
		if rust != nil do delete(rust)
		texsuite.doc_destroy(&doc)
	}
}

@(test)
surface_details_cracks_are_cut_in_with_dark_upper_left_and_light_lower_right :: proc(t: ^testing.T) {
	doc := surface_flat_doc(7)
	defer texsuite.doc_destroy(&doc)
	base := texsuite.render(&doc)
	defer delete(base)

	_ = surface_add_details(&doc, .Cracks)
	layer := &doc.layers[1]
	layer.detail_size = 44
	layer.detail_count = 3
	layer.detail_depth = 2
	testing.expect(t, layer.color_a == texsuite.details_kind_default_color(.Cracks),
		"Cracks fixture uses the dark default colour")
	with_px := texsuite.render(&doc)
	defer delete(with_px)

	// Find the line core from a depth-0 red-only render with the same geometry.
	line_doc := texsuite.doc_clone(&doc)
	defer texsuite.doc_destroy(&line_doc)
	line_doc.layers[1].detail_depth = 0
	line_doc.layers[1].color_a = {1.0, 0.0, 0.0}
	line_px := texsuite.render(&line_doc)
	defer delete(line_px)

	line_count := 0
	line_dark_count := 0
	nw_sum := f32(0)
	se_sum := f32(0)
	for y in 0 ..< 64 {
		for x in 0 ..< 64 {
			i := (y * 64 + x) * 4
			// Line core pixels are strongly red in the line-only render.
			if int(line_px[i]) < 230 || int(line_px[i + 1]) > 35 do continue
			line_count += 1
			base_lum := surface_luminance_at(base, i)
			with_lum := surface_luminance_at(with_px, i)
			if with_lum < base_lum - 10.0 do line_dark_count += 1

			nw_x := texsuite.wrap_index(x - 1, 64)
			nw_y := texsuite.wrap_index(y - 1, 64)
			nw_i := (nw_y * 64 + nw_x) * 4
			nw_sum += surface_luminance_at(with_px, nw_i) - surface_luminance_at(base, nw_i)

			se_x := texsuite.wrap_index(x + 1, 64)
			se_y := texsuite.wrap_index(y + 1, 64)
			se_i := (se_y * 64 + se_x) * 4
			se_sum += surface_luminance_at(with_px, se_i) - surface_luminance_at(base, se_i)
		}
	}
	testing.expectf(t, line_count >= 20, "Cracks line has %d core pixels", line_count)
	testing.expectf(t, line_dark_count == line_count,
		"Cracks line core is one dark colour: %d of %d dark", line_dark_count, line_count)
	if line_count > 0 {
		nw_avg := nw_sum / f32(line_count)
		se_avg := se_sum / f32(line_count)
		testing.expectf(t, nw_avg < -10.0,
			"Cracks upper-left neighbours are darkened: %.2f", nw_avg)
		testing.expectf(t, se_avg > nw_avg + 20.0,
			"Cracks lower-right side is lighter than upper-left: nw %.2f se %.2f",
			nw_avg, se_avg)
	}
}

@(test)
surface_details_rivets_are_raised_domes_lighter_upper_left :: proc(t: ^testing.T) {
	doc := surface_flat_doc(7)
	defer texsuite.doc_destroy(&doc)
	base := texsuite.render(&doc)
	defer delete(base)

	_ = surface_add_details(&doc, .Rivets)
	layer := &doc.layers[1]
	layer.detail_size = 28
	layer.detail_spacing = 64
	layer.detail_depth = 2
	testing.expect(t, layer.color_a == texsuite.details_kind_default_color(.Rivets),
		"Rivets fixture uses the default colour")
	with_px := texsuite.render(&doc)
	defer delete(with_px)

	changed: [dynamic][2]int
	defer delete(changed)
	for y in 0 ..< 64 {
		for x in 0 ..< 64 {
			i := (y * 64 + x) * 4
			if surface_pixel_changed(base, with_px, i) {
				append(&changed, [2]int{x, y})
			}
		}
	}
	if !testing.expectf(t, len(changed) >= 64, "Rivet disc has %d changed pixels", len(changed)) {
		return
	}
	cx, cy := f32(0), f32(0)
	for p in changed {
		cx += f32(p[0]) + 0.5
		cy += f32(p[1]) + 0.5
	}
	cx /= f32(len(changed))
	cy /= f32(len(changed))

	nw_sum, nw_n := f32(0), 0
	se_sum, se_n := f32(0), 0
	max_r := f32(0)
	for p in changed {
		fx := f32(p[0]) + 0.5
		fy := f32(p[1]) + 0.5
		r := math.sqrt((fx - cx) * (fx - cx) + (fy - cy) * (fy - cy))
		if r > max_r do max_r = r
		i := (p[1] * 64 + p[0]) * 4
		delta := surface_luminance_at(with_px, i) - surface_luminance_at(base, i)
		if fx < cx && fy < cy {
			nw_sum += delta
			nw_n += 1
		}
		if fx > cx && fy > cy {
			se_sum += delta
			se_n += 1
		}
	}
	testing.expectf(t, nw_n > 0 && se_n > 0,
		"Rivet has both upper-left (%d) and lower-right (%d) pixels", nw_n, se_n)
	if nw_n > 0 && se_n > 0 {
		nw_avg := nw_sum / f32(nw_n)
		se_avg := se_sum / f32(se_n)
		testing.expectf(t, nw_avg > 10.0,
			"Rivet upper-left quadrant is lighter than the base: %.2f", nw_avg)
		testing.expectf(t, se_avg < -10.0,
			"Rivet lower-right quadrant is darker than the base: %.2f", se_avg)
		testing.expectf(t, nw_avg > se_avg + 20.0,
			"Rivet dome is lighter upper-left than lower-right: NW %.2f SE %.2f",
			nw_avg, se_avg)
	}

	// The dome shading is a smooth gradient, not a binary diagonal split: sample the
	// inner disc and look for many brightness levels and substantial mid-tones.
	lums: [dynamic]f32
	defer delete(lums)
	for p in changed {
		fx := f32(p[0]) + 0.5
		fy := f32(p[1]) + 0.5
		r := math.sqrt((fx - cx) * (fx - cx) + (fy - cy) * (fy - cy))
		if r > max_r * 0.65 do continue
		i := (p[1] * 64 + p[0]) * 4
		append(&lums, surface_luminance_at(with_px, i))
	}
	if testing.expectf(t, len(lums) >= 32, "Rivet inner disc has %d pixels", len(lums)) {
		lmin, lmax := lums[0], lums[0]
		for l in lums {
			if l < lmin do lmin = l
			if l > lmax do lmax = l
		}
		seen: [256]bool
		mid_count := 0
		for l in lums {
			bin := int(math.round(clamp(l, 0, 255)))
			seen[bin] = true
			if l > lmin + 0.25 * (lmax - lmin) && l < lmax - 0.25 * (lmax - lmin) {
				mid_count += 1
			}
		}
		levels := 0
		for s in seen {
			if s do levels += 1
		}
		testing.expectf(t, levels >= 12,
			"Rivet dome has smooth luminance levels: %d levels", levels)
		testing.expectf(t, mid_count * 4 >= len(lums),
			"Rivet dome has mid-tone pixels: %d of %d", mid_count, len(lums))
	}
}

@(test)
surface_env_gated_visual_artifacts :: proc(t: ^testing.T) {
	shots := os.get_env("TEXSUITE_SURFACE_SHOTS", context.allocator)
	defer delete(shots)
	if len(shots) == 0 do return
	_ = os.make_directory_all(shots)
	if !testing.expectf(t, os.is_dir(shots), "could not create TEXSUITE_SURFACE_SHOTS directory %q", shots) do return

	backdrops := [2]string{"bricks", "flat"}
	kinds := [5]string{"corrosion", "rivets", "scratches", "cracks", "panel_lines"}
	sizes := [2]int{64, 256}
	written := 0
	for backdrop in backdrops {
		for kind_name in kinds {
			doc := texsuite.doc_init(64, 64, 7)
			if backdrop == "bricks" {
				_ = texsuite.doc_add_layer(&doc, .Bricks)
			} else {
				_ = texsuite.doc_add_layer(&doc, .Flat)
				doc.layers[0].color_a = {0.55, 0.52, 0.48}
			}
			if kind_name == "corrosion" {
				_ = texsuite.doc_add_layer(&doc, .Corrosion)
			} else {
				idx := texsuite.doc_add_layer(&doc, .Details)
				layer := &doc.layers[idx]
				if kind_name == "rivets" {
					surface_set_detail_defaults(layer, .Rivets)
				} else if kind_name == "scratches" {
					surface_set_detail_defaults(layer, .Scratches)
				} else if kind_name == "cracks" {
					surface_set_detail_defaults(layer, .Cracks)
				} else if kind_name == "panel_lines" {
					surface_set_detail_defaults(layer, .Panel_Lines)
				}
				layer.detail_depth = 2
			}
			for size in sizes {
				pixels, render_ok := texsuite.render_at(&doc, size, size)
				if testing.expectf(t, render_ok && len(pixels) == size * size * 4,
					"surface artifact %s/%s at %d rendered", backdrop, kind_name, size) {
					path := fmt.aprintf("%s/surface-%s-%s-%d.png", shots, backdrop, kind_name, size)
					if testing.expectf(t, surface_write_png(path, pixels, size, size),
						"could not write surface artifact %s", path) {
						written += 1
					}
					delete(path)
				}
				if pixels != nil do delete(pixels)
			}
			texsuite.doc_destroy(&doc)
		}
	}
	testing.expectf(t, written == 20, "wrote %d surface visual artifacts, expected 20", written)
}

@(test)
surface_corrosion_starts_faint :: proc(t: ^testing.T) {
	doc := surface_base_doc(.Bricks, 7)
	defer texsuite.doc_destroy(&doc)
	clean := texsuite.render(&doc)
	defer delete(clean)
	rust := surface_add_corrosion(&doc)
	doc.layers[rust].corrosion_amount = 0.02
	faint := texsuite.render(&doc)
	defer delete(faint)
	biggest := 0
	for i in 0 ..< len(clean) do biggest = max(biggest, abs(int(clean[i]) - int(faint[i])))
	testing.expectf(t, biggest <= 12, "2%% rust changes a pixel by %d of 255", biggest)
}
