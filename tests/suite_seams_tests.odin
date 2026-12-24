// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:slice"
import "core:testing"
import "src:texsuite"

@(private = "file")
Seam_Stats :: struct {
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
pixel_at :: proc(pixels: []u8, w, x, y: int) -> [4]u8 {
	i := (y * w + x) * 4
	return {pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]}
}

@(private = "file")
seam_stats :: proc(pixels: []u8, w, h: int) -> Seam_Stats {
	s: Seam_Stats
	if w < 2 || h < 2 do return s
	h_sum, h_max, hi_sum, hi_max := 0, 0, 0, 0
	v_sum, v_max, vi_sum, vi_max := 0, 0, 0, 0

	// Left/right wrap seam, against horizontal neighbours inside the picture.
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

	// Top/bottom wrap seam, against vertical neighbours inside the picture.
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
all_pixels_opaque :: proc(pixels: []u8) -> bool {
	for i := 3; i < len(pixels); i += 4 {
		if pixels[i] != 255 do return false
	}
	return true
}

@(private = "file")
seams_byte :: proc(v: f32) -> u8 {
	x := clamp(v, 0, 1)
	if math.is_nan(x) do return 0
	return u8(clamp(int(math.round(x * 255)), 0, 255))
}

@(private = "file")
edge_wear_row_width :: proc(with_pixels, without_pixels: []u8, size, boundary, half_window, x: int) -> int {
	rows := 0
	y0 := max(0, boundary - half_window)
	y1 := min(size - 1, boundary + half_window)
	for y in y0 ..= y1 {
		a := pixel_at(with_pixels, size, x, y)
		b := pixel_at(without_pixels, size, x, y)
		if a[0] != b[0] || a[1] != b[1] || a[2] != b[2] do rows += 1
	}
	return rows
}

@(private = "file")
expect_seam_reasonable :: proc(t: ^testing.T, label: string, s: Seam_Stats) {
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
make_doc_with :: proc(kind: texsuite.Layer_Kind, seed: u64, w := 64, h := 64) -> texsuite.Document {
	doc := texsuite.doc_init(w, h, seed)
	_ = texsuite.doc_add_layer(&doc, kind)
	return doc
}

@(test)
noise_is_seamless_for_two_seeds :: proc(t: ^testing.T) {
	for seed in ([2]u64{12345, 987654321}) {
		doc := make_doc_with(.Noise, seed)
		defer texsuite.doc_destroy(&doc)
		pixels := texsuite.render(&doc)
		defer delete(pixels)
		if !testing.expect(t, len(pixels) == 64 * 64 * 4) do continue
		testing.expect(t, all_pixels_opaque(pixels), "rendered pixels are opaque")
		s := seam_stats(pixels, 64, 64)
		expect_seam_reasonable(t, "Noise", s)
	}
}

@(test)
grime_is_seamless_over_a_flat_base :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(64, 64, 12345)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[0].color_a = {0.92, 0.88, 0.82}
	_ = texsuite.doc_add_layer(&doc, .Grime)
	pixels := texsuite.render(&doc)
	defer delete(pixels)
	if !testing.expect(t, len(pixels) == 64 * 64 * 4) do return
	s := seam_stats(pixels, 64, 64)
	expect_seam_reasonable(t, "Grime", s)
}

@(test)
tiles_and_bricks_wrap_at_their_mortar_edges :: proc(t: ^testing.T) {
	// Tiles: every boundary pixel is mortar because mortar covers the wrap.
	tiles_doc := make_doc_with(.Tiles, 7)
	defer texsuite.doc_destroy(&tiles_doc)
	tiles_layer := &tiles_doc.layers[0]
	tiles_layer.color_a = {128.0 / 255.0, 160.0 / 255.0, 192.0 / 255.0}
	tiles_layer.color_b = {32.0 / 255.0, 64.0 / 255.0, 96.0 / 255.0}
	tiles_layer.cells_x = 4
	tiles_layer.cells_y = 4
	tiles_layer.mortar = 0.08
	tiles_layer.variation = 0.2
	tiles_layer.strength = 1
	tiles := texsuite.render(&tiles_doc)
	defer delete(tiles)
	mortar := [4]u8{32, 64, 96, 255}
	if testing.expect(t, len(tiles) == 64 * 64 * 4) {
		for y in 0 ..< 64 {
			testing.expectf(t, pixel_at(tiles, 64, 0, y) == mortar, "Tiles left edge y=%d", y)
			testing.expectf(t, pixel_at(tiles, 64, 63, y) == mortar, "Tiles right edge y=%d", y)
		}
		for x in 0 ..< 64 {
			testing.expectf(t, pixel_at(tiles, 64, x, 0) == mortar, "Tiles top edge x=%d", x)
			testing.expectf(t, pixel_at(tiles, 64, x, 63) == mortar, "Tiles bottom edge x=%d", x)
		}
		// Interior grid mortar lines repeat at the same pitch and are not the only colour.
		for k in 1 ..< 4 {
			x0 := k * 16 - 1
			x1 := k * 16
			for y in 0 ..< 64 {
				testing.expectf(t, pixel_at(tiles, 64, x0, y) == mortar, "Tiles interior line left x=%d y=%d", x0, y)
				testing.expectf(t, pixel_at(tiles, 64, x1, y) == mortar, "Tiles interior line right x=%d y=%d", x1, y)
			}
		}
		testing.expect(t, pixel_at(tiles, 64, 8, 8) != mortar, "Tiles have face pixels inside the cells")
		ts := seam_stats(tiles, 64, 64)
		testing.expectf(t, ts.h_mean == 0 && ts.v_mean == 0, "Tiles seams are mortar on both sides")
	}

	// Bricks default layout: the grid's horizontal wrap puts both sides in the same column.
	bricks_doc := make_doc_with(.Bricks, 7)
	defer texsuite.doc_destroy(&bricks_doc)
	bricks := texsuite.render(&bricks_doc)
	defer delete(bricks)
	if testing.expect(t, len(bricks) == 64 * 64 * 4) {
		for y in 0 ..< 64 {
			left := pixel_at(bricks, 64, 0, y)
			right := pixel_at(bricks, 64, 63, y)
			testing.expectf(t, left == right, "Bricks left/right wrap at y=%d: %v vs %v", y, left, right)
		}
		bs := seam_stats(bricks, 64, 64)
		testing.expectf(t, bs.h_mean == 0 && bs.h_max == 0, "Bricks horizontal seam wraps exactly")
	}

	// Bricks 4x4 with wide mortar: top/bottom rows are mortar; even rows are mortar at the
	// left/right seam, odd (offset) rows share the same wrapped brick column on both sides.
	brick4_doc := make_doc_with(.Bricks, 7)
	defer texsuite.doc_destroy(&brick4_doc)
	b4 := &brick4_doc.layers[0]
	b4.color_a = {200.0 / 255.0, 120.0 / 255.0, 80.0 / 255.0}
	b4.color_b = {30.0 / 255.0, 50.0 / 255.0, 70.0 / 255.0}
	b4.cells_x = 4
	b4.cells_y = 4
	b4.mortar = 0.2
	b4.variation = 0.25
	b4.strength = 1
	bricks4 := texsuite.render(&brick4_doc)
	defer delete(bricks4)
	b4_mortar := [4]u8{30, 50, 70, 255}
	if testing.expect(t, len(bricks4) == 64 * 64 * 4) {
		for x in 0 ..< 64 {
			testing.expectf(t, pixel_at(bricks4, 64, x, 0) == b4_mortar, "Bricks4 top edge x=%d", x)
			testing.expectf(t, pixel_at(bricks4, 64, x, 63) == b4_mortar, "Bricks4 bottom edge x=%d", x)
		}
		for y in 0 ..< 64 {
			left := pixel_at(bricks4, 64, 0, y)
			right := pixel_at(bricks4, 64, 63, y)
			row := ((2 * y + 1) * 4) / (2 * 64)
			if row % 2 == 0 {
				testing.expectf(t, left == b4_mortar && right == b4_mortar, "Bricks4 even row mortar y=%d", y)
			} else {
				testing.expectf(t, left == right, "Bricks4 odd row wrapped column y=%d", y)
			}
		}
		// Odd rows have brick interior pixels away from their horizontal mortar bands, and
		// those still match across the left/right wrap.
		saw_odd_brick := false
		for y in 0 ..< 64 {
			row := ((2 * y + 1) * 4) / (2 * 64)
			if row % 2 == 0 do continue
			left := pixel_at(bricks4, 64, 0, y)
			if left != b4_mortar {
				saw_odd_brick = true
				testing.expectf(t, left == pixel_at(bricks4, 64, 63, y), "Bricks4 odd brick row wraps y=%d", y)
			}
		}
		testing.expect(t, saw_odd_brick, "Bricks4 odd rows have visible brick pixels")
		b4s := seam_stats(bricks4, 64, 64)
		testing.expectf(t, b4s.h_mean == 0 && b4s.v_mean == 0, "Bricks4 seams wrap exactly")
	}
}

@(test)
edge_wear_over_bricks_is_seamless :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(64, 64, 12345)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[0].cells_x = 4
	doc.layers[0].cells_y = 1
	doc.layers[0].mortar = 0.2
	doc.layers[0].variation = 0.25
	doc.layers[0].strength = 1
	_ = texsuite.doc_add_layer(&doc, .Edge_Wear)
	doc.layers[1].scale = 2
	doc.layers[1].detail = 0.4
	doc.layers[1].strength = 0.8
	pixels := texsuite.render(&doc)
	defer delete(pixels)
	if !testing.expect(t, len(pixels) == 64 * 64 * 4) do return
	s := seam_stats(pixels, 64, 64)
	// Edge wear's wrapped neighbour lookups make both seams fall on the same periodic phase.
	testing.expectf(t, s.h_mean <= s.h_inner_mean * 0.25 + 2.0,
		"Edge_Wear over bricks: horizontal seam mean %.3f vs interior %.3f", s.h_mean, s.h_inner_mean)
	testing.expectf(t, s.h_max <= 16.0, "Edge_Wear over bricks: horizontal seam max %.0f", s.h_max)
	testing.expectf(t, s.v_mean <= 1.0 && s.v_max <= 8.0,
		"Edge_Wear over bricks: vertical seam mean %.3f max %.0f", s.v_mean, s.v_max)
}

@(test)
edge_wear_reads_wrapped_composite_neighbours :: proc(t: ^testing.T) {
	// Horizontal seam: left half of the paint is bright, right half dark, so the only
	// discontinuity near column 0 is the one between column w-1 and column 0.
	doc := texsuite.doc_init(16, 16, 99)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[0].color_a = {0.10, 0.10, 0.10}
	_ = texsuite.doc_add_layer(&doc, .Paint)
	paint := &doc.layers[1]
	for y in 0 ..< 16 {
		for x in 0 ..< 8 {
			texsuite.brush_stamp(paint, 16, 16, x, y, 1, {220, 60, 40})
		}
	}
	_ = texsuite.doc_add_layer(&doc, .Edge_Wear)
	doc.layers[2].scale = 2
	doc.layers[2].detail = 0.4
	doc.layers[2].strength = 1
	doc.layers[2].color_a = {0.95, 0.92, 0.80}
	doc.layers[2].blend = .Normal
	doc.layers[2].on = false
	below_px := texsuite.render(&doc)
	defer delete(below_px)
	doc.layers[2].on = true
	with_wear := texsuite.render(&doc)
	defer delete(with_wear)

	for y in ([4]int{2, 5, 8, 13}) {
		// x=1 looks left across the wrap to x=w-1; x=w-1 looks right across the wrap to x=1.
		testing.expectf(t, pixel_at(with_wear, 16, 1, y) != pixel_at(below_px, 16, 1, y),
			"wear at x=1, y=%d should see the wrapped dark neighbour", y)
		testing.expectf(t, pixel_at(with_wear, 16, 15, y) != pixel_at(below_px, 16, 15, y),
			"wear at x=w-1, y=%d should see the wrapped bright neighbour", y)
		// Far from the seam the composite is flat, so no wear there.
		testing.expectf(t, pixel_at(with_wear, 16, 10, y) == pixel_at(below_px, 16, 10, y),
			"no wear in the flat interior at y=%d", y)
	}

	// Vertical seam: top half bright, bottom half dark.
	vdoc := texsuite.doc_init(16, 16, 99)
	defer texsuite.doc_destroy(&vdoc)
	_ = texsuite.doc_add_layer(&vdoc, .Flat)
	vdoc.layers[0].color_a = {0.10, 0.10, 0.10}
	_ = texsuite.doc_add_layer(&vdoc, .Paint)
	vpaint := &vdoc.layers[1]
	for y in 0 ..< 8 {
		for x in 0 ..< 16 {
			texsuite.brush_stamp(vpaint, 16, 16, x, y, 1, {220, 60, 40})
		}
	}
	_ = texsuite.doc_add_layer(&vdoc, .Edge_Wear)
	vdoc.layers[2].scale = 2
	vdoc.layers[2].detail = 0.4
	vdoc.layers[2].strength = 1
	vdoc.layers[2].color_a = {0.95, 0.92, 0.80}
	vdoc.layers[2].blend = .Normal
	vdoc.layers[2].on = false
	vbelow := texsuite.render(&vdoc)
	defer delete(vbelow)
	vdoc.layers[2].on = true
	vwear := texsuite.render(&vdoc)
	defer delete(vwear)
	for x in ([4]int{2, 5, 10, 13}) {
		testing.expectf(t, pixel_at(vwear, 16, x, 1) != pixel_at(vbelow, 16, x, 1),
			"wear at y=1, x=%d should see the wrapped dark neighbour", x)
		testing.expectf(t, pixel_at(vwear, 16, x, 15) != pixel_at(vbelow, 16, x, 15),
			"wear at y=h-1, x=%d should see the wrapped bright neighbour", x)
		testing.expectf(t, pixel_at(vwear, 16, x, 10) == pixel_at(vbelow, 16, x, 10),
			"no wear in the flat interior at x=%d", x)
	}
}

@(test)
combined_procedural_layers_are_seamless :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(64, 64, 12345)
	defer texsuite.doc_destroy(&doc)

	_ = texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[0].color_a = {0.50, 0.45, 0.40}

	_ = texsuite.doc_add_layer(&doc, .Noise)
	doc.layers[1].scale = 4
	doc.layers[1].detail = 0.5
	doc.layers[1].strength = 0.6
	doc.layers[1].blend = .Overlay

	_ = texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[2].cells_x = 4
	doc.layers[2].cells_y = 4
	doc.layers[2].mortar = 0.2
	doc.layers[2].variation = 0.25
	doc.layers[2].strength = 0.35
	doc.layers[2].blend = .Normal

	_ = texsuite.doc_add_layer(&doc, .Tiles)
	doc.layers[3].cells_x = 4
	doc.layers[3].cells_y = 4
	doc.layers[3].mortar = 0.2
	doc.layers[3].variation = 0.2
	doc.layers[3].strength = 0.25
	doc.layers[3].blend = .Screen

	_ = texsuite.doc_add_layer(&doc, .Grime)
	doc.layers[4].scale = 3
	doc.layers[4].detail = 0.5
	doc.layers[4].strength = 0.5
	doc.layers[4].blend = .Multiply

	_ = texsuite.doc_add_layer(&doc, .Edge_Wear)
	doc.layers[5].scale = 2
	doc.layers[5].detail = 0.4
	doc.layers[5].strength = 0.5
	doc.layers[5].blend = .Normal

	pixels := texsuite.render(&doc)
	defer delete(pixels)
	if !testing.expect(t, len(pixels) == 64 * 64 * 4) do return
	s := seam_stats(pixels, 64, 64)
	expect_seam_reasonable(t, "combined procedural layers", s)
}

@(test)
paint_operations_wrap_across_the_edges :: proc(t: ^testing.T) {
	red := [4]u8{200, 10, 20, 255}

	// brush_stamp at x=-1 lands on column width-1, and at x=-1,y=-1 on the far corner.
	doc := make_doc_with(.Paint, 1, 16, 16)
	defer texsuite.doc_destroy(&doc)
	paint := &doc.layers[0]
	texsuite.brush_stamp(paint, 16, 16, -1, 5, 1, {200, 10, 20})
	testing.expectf(t, pixel_at(paint.pixels, 16, 15, 5) == red, "brush_stamp x=-1 wraps to width-1")
	texsuite.brush_stamp(paint, 16, 16, 16, 0, 1, {200, 10, 20})
	testing.expectf(t, pixel_at(paint.pixels, 16, 0, 0) == red, "brush_stamp x=width wraps to 0")
	texsuite.brush_stamp(paint, 16, 16, -1, -1, 1, {200, 10, 20})
	testing.expectf(t, pixel_at(paint.pixels, 16, 15, 15) == red, "brush_stamp negative corner wraps")
	// The wrapped stamp with size 3 also covers the seam.
	texsuite.brush_stamp(paint, 16, 16, 0, 0, 3, {1, 2, 3})
	for p in ([9][2]int{{15, 15}, {0, 15}, {1, 15}, {15, 0}, {0, 0}, {1, 0}, {15, 1}, {0, 1}, {1, 1}}) {
		got := pixel_at(paint.pixels, 16, p[0], p[1])
		testing.expectf(t, got == [4]u8{1, 2, 3, 255}, "size-3 wrapped stamp at %v got %v", p, got)
	}

	// brush_line across the seam paints both sides.
	ldoc := make_doc_with(.Paint, 1, 16, 16)
	defer texsuite.doc_destroy(&ldoc)
	line := &ldoc.layers[0]
	green := [4]u8{10, 200, 30, 255}
	texsuite.brush_line(line, 16, 16, 15, 7, 2, 7, 1, {10, 200, 30})
	for p in ([4][2]int{{15, 7}, {0, 7}, {1, 7}, {2, 7}}) {
		testing.expectf(t, pixel_at(line.pixels, 16, p[0], p[1]) == green, "wrapped line paints %v", p)
	}
	for p in ([2][2]int{{14, 7}, {3, 7}}) {
		testing.expectf(t, pixel_at(line.pixels, 16, p[0], p[1]) == [4]u8{0, 0, 0, 0},
			"wrapped line leaves %v alone", p)
	}
	picked, pick_ok := texsuite.pick_colour(line.pixels, 16, 16, -1, 7)
	testing.expectf(t, pick_ok && picked == [3]u8{10, 200, 30}, "pick_colour wraps too")
	_, pick_bad := texsuite.pick_colour(line.pixels, 0, 16, 0, 0)
	testing.expect(t, !pick_bad, "pick_colour rejects an empty size")

	// Flood fill: a full-height opaque wall at x=width/2 splits the non-wrapping grid into
	// left and right halves. Wrapping connects x=width-1 to x=0, so the fill crosses the
	// seam and fills every transparent pixel on both sides.
	fdoc := make_doc_with(.Paint, 1, 16, 16)
	defer texsuite.doc_destroy(&fdoc)
	fill_layer := &fdoc.layers[0]
	wall := [4]u8{10, 20, 30, 255}
	for y in 0 ..< 16 {
		texsuite.brush_stamp(fill_layer, 16, 16, 8, y, 1, {10, 20, 30})
	}
	target := [4]u8{200, 100, 50, 255}
	changed := texsuite.flood_fill(fill_layer, 16, 16, 9, 0, {200, 100, 50})
	testing.expectf(t, changed == 16 * 16 - 16, "wrapped fill changed %d pixels", changed)
	for y in 0 ..< 16 {
		for x in 0 ..< 16 {
			got := pixel_at(fill_layer.pixels, 16, x, y)
			if x == 8 {
				testing.expectf(t, got == wall, "wall pixel %d,%d unchanged", x, y)
			} else {
				testing.expectf(t, got == target, "transparent pixel %d,%d filled across the seam", x, y)
			}
		}
	}
	testing.expectf(t, texsuite.flood_fill(fill_layer, 16, 16, 9, 0, {200, 100, 50}) == 0,
		"filling with the colour already there changes nothing")

	// Filling a fully transparent layer fills every pixel.
	sdoc := make_doc_with(.Paint, 1, 8, 8)
	defer texsuite.doc_destroy(&sdoc)
	slayer := &sdoc.layers[0]
	all_changed := texsuite.flood_fill(slayer, 8, 8, -1, -1, {7, 8, 9})
	testing.expectf(t, all_changed == 8 * 8, "solid fill changed %d pixels", all_changed)
	testing.expectf(t, pixel_at(slayer.pixels, 8, 0, 0) == [4]u8{7, 8, 9, 255},
		"negative fill coordinate wraps")
}

@(test)
render_at_larger_sizes_renders_noise_at_target_resolution_and_stays_seamless :: proc(t: ^testing.T) {
	doc := make_doc_with(.Noise, 12345)
	defer texsuite.doc_destroy(&doc)
	base := texsuite.render(&doc)
	defer delete(base)
	if !testing.expect(t, len(base) == 64 * 64 * 4) do return

	for size in ([2]int{128, 256}) {
		big, ok := texsuite.render_at(&doc, size, size)
		defer delete(big)
		nearest, nearest_ok := texsuite.resample_nearest(base, 64, 64, size, size)
		defer delete(nearest)
		if !testing.expect(t, ok && nearest_ok && len(big) == size * size * 4) do continue
		testing.expectf(t, !slice.equal(big, nearest),
			"render_at %d should render Noise at target resolution, not nearest-upscale", size)
		testing.expect(t, all_pixels_opaque(big), "target-size Noise pixels are opaque")

		// Nearest upscaling makes every 2x2 block uniform; target-size Noise has detail
		// inside those blocks.
		nonuniform := 0
		for by in 0 ..< size / 2 {
			for bx in 0 ..< size / 2 {
				p0 := pixel_at(big, size, bx * 2, by * 2)
				p1 := pixel_at(big, size, bx * 2 + 1, by * 2)
				p2 := pixel_at(big, size, bx * 2, by * 2 + 1)
				p3 := pixel_at(big, size, bx * 2 + 1, by * 2 + 1)
				if !(p0 == p1 && p0 == p2 && p0 == p3) do nonuniform += 1
			}
		}
		testing.expectf(t, nonuniform > 0, "Noise at %d size is blocky: no non-uniform 2x2 block", size)

		s := seam_stats(big, size, size)
		expect_seam_reasonable(t, "target-size Noise", s)
	}

	same, same_ok := texsuite.render_at(&doc, 64, 64)
	defer delete(same)
	testing.expect(t, same_ok && slice.equal(same, base), "render_at at the document size matches render")

	_, bad_ok := texsuite.render_at(&doc, 0, 64)
	testing.expect(t, !bad_ok, "render_at rejects zero width")
	_, bad_ok2 := texsuite.render_at(&doc, 2049, 64)
	testing.expect(t, !bad_ok2, "render_at rejects oversized output")
	for sz in ([2]int{32, 64}) {
		small, small_ok := texsuite.render_at(&doc, sz, sz)
		if small_ok {
			delete(small)
		}
		testing.expect(t, small_ok, "render_at accepts a normal size")
	}

	// Direct nearest resampling still follows the centred periodic mapping.
	src := [16]u8{
		1, 2, 3, 255,   4, 5, 6, 255,
		7, 8, 9, 255,   10, 11, 12, 255,
	}
	up, up_ok := texsuite.resample_nearest(src[:], 2, 2, 4, 4)
	defer delete(up)
	if testing.expect(t, up_ok && len(up) == 4 * 4 * 4) {
		expected := [16]u8{
			1, 2, 3, 255,   1, 2, 3, 255,   4, 5, 6, 255,   4, 5, 6, 255,
		}
		testing.expect(t, slice.equal(up[0:16], expected[:]), "nearest resample maps first row in 2x2 blocks")
	}
	_, resample_bad := texsuite.resample_nearest(nil, 0, 8, 8, 8)
	testing.expect(t, !resample_bad, "resample_nearest rejects an empty source")
	_, short_ok := texsuite.resample_nearest(base[:16], 64, 64, 8, 8)
	testing.expect(t, !short_ok, "resample_nearest rejects too few bytes")
}

@(test)
default_bricks_and_tiles_have_full_mortar_rows_and_columns :: proc(t: ^testing.T) {
	// Default Bricks: cells_x=4, cells_y=8 on 64x64, mortar 0.08 gives a 1 px gap.
	bricks_doc := make_doc_with(.Bricks, 7)
	defer texsuite.doc_destroy(&bricks_doc)
	bricks_layer := &bricks_doc.layers[0]
	bricks_mortar := [4]u8{
		seams_byte(bricks_layer.color_b[0]),
		seams_byte(bricks_layer.color_b[1]),
		seams_byte(bricks_layer.color_b[2]),
		255,
	}
	bricks := texsuite.render(&bricks_doc)
	defer delete(bricks)
	if testing.expect(t, len(bricks) == 64 * 64 * 4) {
		brick_mortar_rows := [16]int{0, 7, 8, 15, 16, 23, 24, 31, 32, 39, 40, 47, 48, 55, 56, 63}
		for y in brick_mortar_rows {
			for x in 0 ..< 64 {
				testing.expectf(t, pixel_at(bricks, 64, x, y) == bricks_mortar,
					"Bricks horizontal mortar row y=%d x=%d", y, x)
			}
		}
		even_mortar_cols := [8]int{0, 15, 16, 31, 32, 47, 48, 63}
		odd_mortar_cols := [8]int{7, 8, 23, 24, 39, 40, 55, 56}
		for y in 0 ..< 64 {
			row := y / 8
			if row % 2 == 0 {
				for x in even_mortar_cols {
					testing.expectf(t, pixel_at(bricks, 64, x, y) == bricks_mortar,
						"Bricks even-row mortar column x=%d y=%d", x, y)
				}
			} else {
				for x in odd_mortar_cols {
					testing.expectf(t, pixel_at(bricks, 64, x, y) == bricks_mortar,
						"Bricks odd-row mortar column x=%d y=%d", x, y)
				}
			}
		}
		testing.expect(t, pixel_at(bricks, 64, 8, 3) != bricks_mortar, "Bricks even row face at x=8")
		testing.expect(t, pixel_at(bricks, 64, 8, 11) == bricks_mortar, "Bricks odd row mortar shifted to x=8")
		testing.expect(t, pixel_at(bricks, 64, 0, 11) != bricks_mortar, "Bricks odd row face at x=0")
	}

	// Default Tiles: cells_x=4, cells_y=4 on 64x64, mortar 0.08 gives a 1.28 px gap.
	tiles_doc := make_doc_with(.Tiles, 7)
	defer texsuite.doc_destroy(&tiles_doc)
	tiles_layer := &tiles_doc.layers[0]
	tiles_mortar := [4]u8{
		seams_byte(tiles_layer.color_b[0]),
		seams_byte(tiles_layer.color_b[1]),
		seams_byte(tiles_layer.color_b[2]),
		255,
	}
	tiles := texsuite.render(&tiles_doc)
	defer delete(tiles)
	if testing.expect(t, len(tiles) == 64 * 64 * 4) {
		tile_mortar_lines := [8]int{0, 15, 16, 31, 32, 47, 48, 63}
		for y in tile_mortar_lines {
			for x in 0 ..< 64 {
				testing.expectf(t, pixel_at(tiles, 64, x, y) == tiles_mortar,
					"Tiles horizontal mortar row y=%d x=%d", y, x)
			}
		}
		for x in tile_mortar_lines {
			for y in 0 ..< 64 {
				testing.expectf(t, pixel_at(tiles, 64, x, y) == tiles_mortar,
					"Tiles vertical mortar column x=%d y=%d", x, y)
			}
		}
		testing.expect(t, pixel_at(tiles, 64, 8, 8) != tiles_mortar, "Tiles face pixel inside a cell")
	}
}

@(test)
tiny_mortar_cells_keep_a_gap_and_zero_mortar_has_no_mortar_pixels :: proc(t: ^testing.T) {
	face := [4]u8{200, 150, 100, 255}
	mortar := [4]u8{20, 30, 40, 255}
	mortar_color := [3]f32{20.0 / 255.0, 30.0 / 255.0, 40.0 / 255.0}
	face_color := [3]f32{200.0 / 255.0, 150.0 / 255.0, 100.0 / 255.0}

	// Tiny cells (4 px) with a tiny mortar fraction still keep the minimum 1 px gap.
	tiles_doc := make_doc_with(.Tiles, 31)
	defer texsuite.doc_destroy(&tiles_doc)
	tiles_layer := &tiles_doc.layers[0]
	tiles_layer.color_a = face_color
	tiles_layer.color_b = mortar_color
	tiles_layer.cells_x = 16
	tiles_layer.cells_y = 16
	tiles_layer.mortar = 0.001
	tiles_layer.variation = 0
	tiles := texsuite.render(&tiles_doc)
	defer delete(tiles)
	if testing.expect(t, len(tiles) == 64 * 64 * 4) {
		testing.expect(t, pixel_at(tiles, 64, 0, 1) == mortar, "tiny Tiles mortar at x=0 survives")
		testing.expect(t, pixel_at(tiles, 64, 3, 1) == mortar, "tiny Tiles mortar at x=3 survives")
		testing.expect(t, pixel_at(tiles, 64, 4, 1) == mortar, "tiny Tiles mortar at x=4 survives")
		testing.expect(t, pixel_at(tiles, 64, 1, 1) == face, "tiny Tiles still has face pixels at x=1")
		testing.expect(t, pixel_at(tiles, 64, 2, 1) == face, "tiny Tiles still has face pixels at x=2")
	}

	bricks_doc := make_doc_with(.Bricks, 31)
	defer texsuite.doc_destroy(&bricks_doc)
	bricks_layer := &bricks_doc.layers[0]
	bricks_layer.color_a = face_color
	bricks_layer.color_b = mortar_color
	bricks_layer.cells_x = 16
	bricks_layer.cells_y = 16
	bricks_layer.mortar = 0.001
	bricks_layer.variation = 0
	bricks := texsuite.render(&bricks_doc)
	defer delete(bricks)
	if testing.expect(t, len(bricks) == 64 * 64 * 4) {
		testing.expect(t, pixel_at(bricks, 64, 0, 0) == mortar, "tiny Bricks mortar at the corner survives")
		testing.expect(t, pixel_at(bricks, 64, 3, 1) == mortar, "tiny Bricks even-row mortar column survives")
		testing.expect(t, pixel_at(bricks, 64, 1, 1) == face, "tiny Bricks even-row face survives")
		testing.expect(t, pixel_at(bricks, 64, 1, 5) == mortar, "tiny Bricks staggered odd-row mortar survives")
		testing.expect(t, pixel_at(bricks, 64, 0, 5) == face, "tiny Bricks odd-row face survives")
	}

	// Mortar 0 means every pixel is a face pixel for both grid kinds.
	for kind in ([2]texsuite.Layer_Kind{.Tiles, .Bricks}) {
		doc := make_doc_with(kind, 31)
		defer texsuite.doc_destroy(&doc)
		layer := &doc.layers[0]
		layer.color_a = face_color
		layer.color_b = mortar_color
		layer.cells_x = 8
		layer.cells_y = 8
		layer.mortar = 0
		layer.variation = 0
		pixels := texsuite.render(&doc)
		defer delete(pixels)
		not_face := 0
		for p in 0 ..< 64 * 64 {
			if pixel_at(pixels, 64, p % 64, p / 64) != face do not_face += 1
		}
		testing.expectf(t, not_face == 0, "mortar 0 %v had %d non-face pixels", kind, not_face)
	}
}

@(test)
render_at_at_own_size_matches_render_for_rich_and_procedural_docs :: proc(t: ^testing.T) {
	rich := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&rich)
	rich_px := texsuite.render(&rich)
	defer delete(rich_px)
	rich_at, rich_ok := texsuite.render_at(&rich, rich.width, rich.height)
	defer delete(rich_at)
	testing.expect(t, rich_ok && slice.equal(rich_at, rich_px), "rich render_at at own size matches render")

	noise_doc := make_doc_with(.Noise, 321)
	defer texsuite.doc_destroy(&noise_doc)
	noise_px := texsuite.render(&noise_doc)
	defer delete(noise_px)
	noise_at, noise_ok := texsuite.render_at(&noise_doc, 64, 64)
	defer delete(noise_at)
	testing.expect(t, noise_ok && slice.equal(noise_at, noise_px), "Noise render_at at own size matches render")

	bricks_doc := make_doc_with(.Bricks, 321)
	defer texsuite.doc_destroy(&bricks_doc)
	bricks_px := texsuite.render(&bricks_doc)
	defer delete(bricks_px)
	bricks_at, bricks_ok := texsuite.render_at(&bricks_doc, 64, 64)
	defer delete(bricks_at)
	testing.expect(t, bricks_ok && slice.equal(bricks_at, bricks_px), "Bricks render_at at own size matches render")
}

@(test)
flat_render_at_other_sizes_matches_flat_colour_and_nearest_resample :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(16, 16, 77)
	defer texsuite.doc_destroy(&doc)
	flat := texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[flat].color_a = {0.2, 0.4, 0.6}
	doc.layers[flat].strength = 1
	base := texsuite.render(&doc)
	defer delete(base)
	expected := [4]u8{seams_byte(0.2), seams_byte(0.4), seams_byte(0.6), 255}

	scaled, ok := texsuite.render_at(&doc, 40, 24)
	defer delete(scaled)
	if !testing.expect(t, ok && len(scaled) == 40 * 24 * 4) do return
	bad := 0
	for y in 0 ..< 24 {
		for x in 0 ..< 40 {
			if pixel_at(scaled, 40, x, y) != expected do bad += 1
		}
	}
	testing.expectf(t, bad == 0, "Flat render_at has %d pixels not equal to the flat colour", bad)
	nearest, nok := texsuite.resample_nearest(base, 16, 16, 40, 24)
	defer delete(nearest)
	testing.expect(t, nok && slice.equal(scaled, nearest), "Flat render_at equals nearest resample of the base render")
}

@(test)
bricks_tiles_and_grime_render_at_128_are_target_rendered_and_seamless :: proc(t: ^testing.T) {
	// Bricks at 128x128: default grid, gap 1.28 px half-gap 0.64 px.
	bricks_doc := make_doc_with(.Bricks, 7)
	defer texsuite.doc_destroy(&bricks_doc)
	bricks_base := texsuite.render(&bricks_doc)
	defer delete(bricks_base)
	bricks_nearest, bnk := texsuite.resample_nearest(bricks_base, 64, 64, 128, 128)
	defer delete(bricks_nearest)
	bricks128, bok := texsuite.render_at(&bricks_doc, 128, 128)
	defer delete(bricks128)
	if testing.expect(t, bok && bnk && len(bricks128) == 128 * 128 * 4) {
		testing.expect(t, !slice.equal(bricks128, bricks_nearest), "Bricks render_at 128 is not nearest-upscaled")
		bl := &bricks_doc.layers[0]
		bm := [4]u8{seams_byte(bl.color_b[0]), seams_byte(bl.color_b[1]), seams_byte(bl.color_b[2]), 255}
		b_rows := [16]int{0, 15, 16, 31, 32, 47, 48, 63, 64, 79, 80, 95, 96, 111, 112, 127}
		for y in b_rows {
			for x in 0 ..< 128 {
				testing.expectf(t, pixel_at(bricks128, 128, x, y) == bm,
					"Bricks128 mortar row y=%d x=%d", y, x)
			}
		}
		even_cols := [8]int{0, 31, 32, 63, 64, 95, 96, 127}
		odd_cols := [8]int{15, 16, 47, 48, 79, 80, 111, 112}
		for y in 0 ..< 128 {
			row := ((2 * y + 1) * 8) / (2 * 128)
			if row % 2 == 0 {
				for x in even_cols {
					testing.expectf(t, pixel_at(bricks128, 128, x, y) == bm,
						"Bricks128 even-row mortar x=%d y=%d", x, y)
				}
			} else {
				for x in odd_cols {
					testing.expectf(t, pixel_at(bricks128, 128, x, y) == bm,
						"Bricks128 odd-row mortar x=%d y=%d", x, y)
				}
			}
		}
		testing.expect(t, pixel_at(bricks128, 128, 8, 1) != bm, "Bricks128 has face pixels")
		bs := seam_stats(bricks128, 128, 128)
		testing.expectf(t, bs.h_mean == 0 && bs.v_mean == 0, "Bricks128 seams wrap as mortar")
	}

	// Tiles at 128x128: default grid, gap 2.56 px half-gap 1.28 px.
	tiles_doc := make_doc_with(.Tiles, 7)
	defer texsuite.doc_destroy(&tiles_doc)
	tiles_base := texsuite.render(&tiles_doc)
	defer delete(tiles_base)
	tiles_nearest, tnk := texsuite.resample_nearest(tiles_base, 64, 64, 128, 128)
	defer delete(tiles_nearest)
	tiles128, tok := texsuite.render_at(&tiles_doc, 128, 128)
	defer delete(tiles128)
	if testing.expect(t, tok && tnk && len(tiles128) == 128 * 128 * 4) {
		testing.expect(t, !slice.equal(tiles128, tiles_nearest), "Tiles render_at 128 is not nearest-upscaled")
		tl := &tiles_doc.layers[0]
		tm := [4]u8{seams_byte(tl.color_b[0]), seams_byte(tl.color_b[1]), seams_byte(tl.color_b[2]), 255}
		t_lines := [8]int{0, 31, 32, 63, 64, 95, 96, 127}
		for y in t_lines {
			for x in 0 ..< 128 {
				testing.expectf(t, pixel_at(tiles128, 128, x, y) == tm,
					"Tiles128 mortar row y=%d x=%d", y, x)
			}
		}
		for x in t_lines {
			for y in 0 ..< 128 {
				testing.expectf(t, pixel_at(tiles128, 128, x, y) == tm,
					"Tiles128 mortar column x=%d y=%d", x, y)
			}
		}
		testing.expect(t, pixel_at(tiles128, 128, 16, 16) != tm, "Tiles128 has face pixels")
		ts := seam_stats(tiles128, 128, 128)
		testing.expectf(t, ts.h_mean == 0 && ts.v_mean == 0, "Tiles128 seams wrap as mortar")
	}

	// Grime over a flat base at 128x128: target-rendered noise and seamless.
	grime_doc := texsuite.doc_init(64, 64, 12345)
	defer texsuite.doc_destroy(&grime_doc)
	_ = texsuite.doc_add_layer(&grime_doc, .Flat)
	grime_doc.layers[0].color_a = {0.92, 0.88, 0.82}
	_ = texsuite.doc_add_layer(&grime_doc, .Grime)
	grime_base := texsuite.render(&grime_doc)
	defer delete(grime_base)
	grime_nearest, gnk := texsuite.resample_nearest(grime_base, 64, 64, 128, 128)
	defer delete(grime_nearest)
	grime128, gok := texsuite.render_at(&grime_doc, 128, 128)
	defer delete(grime128)
	if testing.expect(t, gok && gnk && len(grime128) == 128 * 128 * 4) {
		testing.expect(t, !slice.equal(grime128, grime_nearest), "Grime render_at 128 is not nearest-upscaled")
		gs := seam_stats(grime128, 128, 128)
		expect_seam_reasonable(t, "Grime at 128", gs)
	}
}

@(test)
edge_wear_radius_scales_with_output_size :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(64, 64, 12345)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[0].cells_x = 1
	doc.layers[0].cells_y = 4
	doc.layers[0].mortar = 0.2
	doc.layers[0].variation = 0.8
	doc.layers[0].strength = 1
	_ = texsuite.doc_add_layer(&doc, .Edge_Wear)
	doc.layers[1].scale = 2
	doc.layers[1].detail = 0
	doc.layers[1].strength = 1

	sizes := [2]int{64, 128}
	widths: [2]int
	for size, index in sizes {
		doc.layers[1].on = true
		with_pixels, wok := texsuite.render_at(&doc, size, size)
		doc.layers[1].on = false
		without_pixels, bok := texsuite.render_at(&doc, size, size)
		doc.layers[1].on = true
		if testing.expect(t, wok && bok && len(with_pixels) == size * size * 4) {
			boundary := size / 2
			half_window := size / 8
			column := size / 4
			widths[index] = edge_wear_row_width(with_pixels, without_pixels, size, boundary, half_window, column)
		}
		delete(with_pixels)
		delete(without_pixels)
	}
	testing.expectf(t, widths[0] > 0 && widths[1] > 0, "edge wear highlighted widths %d and %d", widths[0], widths[1])
	testing.expectf(t, widths[1] >= widths[0] * 3 / 2 && widths[1] <= widths[0] * 5 / 2,
		"edge wear width should scale about 2x: %d at 64, %d at 128", widths[0], widths[1])
}

@(test)
paint_upscaling_uses_nearest_and_draws_the_underlay_at_target_size :: proc(t: ^testing.T) {
	doc := texsuite.doc_init(4, 4, 4242)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Noise)
	paint_idx := texsuite.doc_add_layer(&doc, .Paint)
	paint := &doc.layers[paint_idx]
	opaque_count, transparent_count := 0, 0
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			i := (y * 4 + x) * 4
			if (x == 1 && y == 1) || (x == 2 && y == 2) || (x == 3 && y == 0) {
				paint.pixels[i] = 0
				paint.pixels[i + 1] = 0
				paint.pixels[i + 2] = 0
				paint.pixels[i + 3] = 0
				transparent_count += 1
			} else {
				paint.pixels[i] = u8(30 + 40 * x)
				paint.pixels[i + 1] = u8(40 + 50 * y)
				paint.pixels[i + 2] = u8(200 - 15 * (x + y))
				paint.pixels[i + 3] = 255
				opaque_count += 1
			}
		}
	}
	testing.expect(t, opaque_count > 0 && transparent_count > 0, "paint pattern has opaque and transparent cells")

	doc.layers[paint_idx].on = false
	base_below := texsuite.render(&doc)
	defer delete(base_below)

	for size in ([2]int{8, 16}) {
		doc.layers[paint_idx].on = false
		below, bok := texsuite.render_at(&doc, size, size)
		doc.layers[paint_idx].on = true
		with_paint, wok := texsuite.render_at(&doc, size, size)
		nearest_below, nbk := texsuite.resample_nearest(base_below, 4, 4, size, size)
		if !testing.expect(t, bok && wok && nbk && len(with_paint) == size * size * 4) {
			delete(below)
			delete(with_paint)
			delete(nearest_below)
			continue
		}
		testing.expectf(t, !slice.equal(below, nearest_below),
			"procedural underlay at %d should be rendered at target size", size)
		bad_opaque, bad_transparent := 0, 0
		for y in 0 ..< size {
			sy := ((y * 2 + 1) * 4) / (2 * size) % 4
			for x in 0 ..< size {
				sx := ((x * 2 + 1) * 4) / (2 * size) % 4
				src_i := (sy * 4 + sx) * 4
				got := pixel_at(with_paint, size, x, y)
				if paint.pixels[src_i + 3] == 255 {
					want := [4]u8{paint.pixels[src_i], paint.pixels[src_i + 1], paint.pixels[src_i + 2], 255}
					if got != want do bad_opaque += 1
				} else {
					if got != pixel_at(below, size, x, y) do bad_transparent += 1
				}
			}
		}
		testing.expectf(t, bad_opaque == 0, "paint upscale at %d had %d opaque mismatches", size, bad_opaque)
		testing.expectf(t, bad_transparent == 0, "paint upscale at %d had %d transparent mismatches", size, bad_transparent)
		delete(below)
		delete(with_paint)
		delete(nearest_below)
	}
}

@(test)
paint_downscaling_averages_premultiplied_and_scales_a_rich_document :: proc(t: ^testing.T) {
	// 2x2 distinct opaque colours at 1x1 average to the rounded midpoint.
	doc := texsuite.doc_init(2, 2, 11)
	defer texsuite.doc_destroy(&doc)
	_ = texsuite.doc_add_layer(&doc, .Paint)
	layer := &doc.layers[0]
	pixels := [4][4]u8{
		{255, 0, 0, 255},
		{0, 0, 255, 255},
		{0, 0, 255, 255},
		{255, 0, 0, 255},
	}
	for p, i in pixels {
		j := i * 4
		layer.pixels[j] = p[0]
		layer.pixels[j + 1] = p[1]
		layer.pixels[j + 2] = p[2]
		layer.pixels[j + 3] = p[3]
	}
	one, ok := texsuite.render_at(&doc, 1, 1)
	defer delete(one)
	if testing.expect(t, ok && len(one) == 4) {
		testing.expectf(t, pixel_at(one, 1, 0, 0) == [4]u8{128, 0, 128, 255},
			"2x2 paint average is %v, expected 128,0,128,255", pixel_at(one, 1, 0, 0))
	}

	// 4x4 checker down to 2x2 averages every 2x2 block.
	checker := texsuite.doc_init(4, 4, 12)
	defer texsuite.doc_destroy(&checker)
	_ = texsuite.doc_add_layer(&checker, .Paint)
	clayer := &checker.layers[0]
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			i := (y * 4 + x) * 4
			if (x + y) % 2 == 0 {
				clayer.pixels[i] = 255
				clayer.pixels[i + 1] = 0
				clayer.pixels[i + 2] = 0
				clayer.pixels[i + 3] = 255
			} else {
				clayer.pixels[i] = 0
				clayer.pixels[i + 1] = 0
				clayer.pixels[i + 2] = 255
				clayer.pixels[i + 3] = 255
			}
		}
	}
	two, two_ok := texsuite.render_at(&checker, 2, 2)
	defer delete(two)
	if testing.expect(t, two_ok && len(two) == 16) {
		for y in 0 ..< 2 {
			for x in 0 ..< 2 {
				testing.expectf(t, pixel_at(two, 2, x, y) == [4]u8{128, 0, 128, 255},
					"checker average at %d,%d is %v", x, y, pixel_at(two, 2, x, y))
			}
		}
	}

	// Partially transparent averaging keeps premultiplied colour: opaque red averaged with
	// transparent pixels stays red with alpha 64, so over white it is {255,191,191,255}.
	pdoc := texsuite.doc_init(2, 2, 13)
	defer texsuite.doc_destroy(&pdoc)
	_ = texsuite.doc_add_layer(&pdoc, .Flat)
	pdoc.layers[0].color_a = {1, 1, 1}
	pdoc.layers[0].strength = 1
	_ = texsuite.doc_add_layer(&pdoc, .Paint)
	player := &pdoc.layers[1]
	ppix := [4][4]u8{
		{255, 0, 0, 255},
		{0, 0, 255, 0},
		{10, 20, 30, 0},
		{0, 0, 0, 0},
	}
	for p, i in ppix {
		j := i * 4
		player.pixels[j] = p[0]
		player.pixels[j + 1] = p[1]
		player.pixels[j + 2] = p[2]
		player.pixels[j + 3] = p[3]
	}
	partial, pok := texsuite.render_at(&pdoc, 1, 1)
	defer delete(partial)
	if testing.expect(t, pok && len(partial) == 4) {
		got := pixel_at(partial, 1, 0, 0)
		testing.expectf(t, got == [4]u8{255, 191, 191, 255},
			"partially transparent average over white is %v, expected 255,191,191,255", got)
	}

	// Rich 64x64 document at 32x32 runs, paint contributes and it is not a whole-image
	// nearest downscale.
	rich := suite_build_rich_doc(false)
	defer texsuite.doc_destroy(&rich)
	canvas := texsuite.render(&rich)
	defer delete(canvas)
	scaled, sok := texsuite.render_at(&rich, 32, 32)
	defer delete(scaled)
	if !testing.expect(t, sok && len(scaled) == 32 * 32 * 4) do return
	testing.expect(t, all_pixels_opaque(scaled), "rich 32x32 render is opaque")
	nearest, nbk := texsuite.resample_nearest(canvas, 64, 64, 32, 32)
	defer delete(nearest)
	testing.expect(t, nbk && !slice.equal(scaled, nearest), "rich 32x32 is target-rendered, not nearest-downscaled")

	paint_idx := texsuite.doc_find_paint(&rich)
	if testing.expect(t, paint_idx >= 0) {
		rich.layers[paint_idx].on = false
		without, wok := texsuite.render_at(&rich, 32, 32)
		rich.layers[paint_idx].on = true
		if testing.expect(t, wok && len(without) == 32 * 32 * 4) {
			testing.expect(t, !slice.equal(scaled, without), "paint layer contributes to the rich 32x32 render")
		}
		if without != nil {
			delete(without)
		}
	}
}
