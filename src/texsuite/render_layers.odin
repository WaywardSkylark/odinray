// SPDX-License-Identifier: GPL-2.0-or-later
// Draws a document's layers into a picture, and again only where something changed.
//
// A Renderer keeps the picture as it is after each layer, in tiles. A changed layer marks its tiles,
// and each tile that comes out different marks the tiles of the next layer that look at it, so a
// partly redrawn picture is the same, byte for byte, as one drawn whole.
package texsuite

import "core:math"
import "core:mem"
import "core:slice"
import "core:time"

TILE :: 16

// What a layer's settings come to at the size it is drawn at.
@(private)
Layer_Draw :: struct {
	on:                          bool, // false: the layer changes nothing
	strength:                    f32,
	seed:                        u64,
	ratio:                       f32,
	noise_cx, noise_cy, octaves: int,
	grime_threshold, grime_high: f32,
	brick_cx, brick_cy:          int,
	mortar, variation:           f32,
	cell_w, cell_h, mortar_half: f32,
	edge_r, edge_cells_y:        int,
	edge_roughness:              f32,
	detail_step:                 int,
	detail_emboss:               f32,
}

@(private)
Layer_Cache :: struct {
	key:                      Layer, // the settings drawn with; no pixels
	draw:                     Layer_Draw,
	out:                      []u8,  // the picture after this layer
	paint:                    []u8,  // the painted pixels drawn with, at the size drawn at
	rust:                     Rust_Maps,
	detail_mask, detail_dome: []f32,
	ready:                    bool,  // the maps above are made
	dirty:                    []bool,
	dirty_count:              int,
}

Renderer :: struct {
	w, h, across, down: int,    // the size, in pixels and in tiles
	layers:             [dynamic]Layer_Cache,
	palette:            [dynamic][3]u8,
	use_palette:        bool,
	see_through:        bool,
	out:                []u8,   // the finished picture, RGBA
	dirty:              []bool,
	dirty_count:        int,
	changed:            bool,   // out changed since the caller last set this to false
	once:               bool,   // drawn a single time: what is no longer needed is freed on the way
}

// When to stop for now.
@(private)
Deadline :: struct {
	set:   bool,
	start: time.Tick,
	limit: time.Duration,
}

@(private)
late :: proc(d: Deadline) -> bool {
	return d.set && time.tick_since(d.start) >= d.limit
}

@(private)
layer_draw_for :: proc(doc: ^Document, layer: Layer, w, h: int) -> (d: Layer_Draw) {
	base_w, base_h := doc.width, doc.height
	if !layer.on || layer.strength <= 0 || math.is_nan(layer.strength) do return
	d.strength = clamp(layer.strength, 0, 1)
	d.seed = doc.seed + u64(layer.seed_offset)
	d.ratio = surface_scale_ratio(base_w, base_h, w, h)
	switch layer.kind {
	case .Flat:
	case .Noise, .Grime:
		d.noise_cx, d.noise_cy = noise_cells_for(layer.scale, w, h)
		d.octaves = noise_octaves_for(layer.detail)
		if layer.kind == .Grime {
			coverage := clamp(layer.detail, 0, 1)
			if coverage <= 0 do return
			d.grime_threshold = 1 - 0.85 * coverage
			d.grime_high = min(d.grime_threshold + 0.18, 1)
		}
	case .Bricks, .Tiles:
		d.brick_cx = max(1, layer.cells_x)
		d.brick_cy = max(1, layer.cells_y)
		d.mortar = clamp(layer.mortar, 0, 0.45)
		d.variation = clamp(layer.variation, 0, 1)
		d.cell_w = f32(w) / f32(d.brick_cx)
		d.cell_h = f32(h) / f32(d.brick_cy)
		if d.mortar > 0 {
			gap_px := max(f32(1.0), d.mortar * min(d.cell_w, d.cell_h))
			d.mortar_half = gap_px * 0.5
		}
	case .Edge_Wear:
		scale_ratio := f32(1)
		if base_w > 0 && base_h > 0 {
			scale_ratio = max(f32(w) / f32(base_w), f32(h) / f32(base_h))
		}
		scaled_r := layer.scale * scale_ratio
		if math.is_nan(scaled_r) do scaled_r = 1
		d.edge_r = max(1, int(math.round(scaled_r)))
		d.edge_roughness = clamp(layer.detail, 0, 1)
		d.edge_cells_y = max(1, int(math.round(5.0 * f32(h) / f32(w))))
	case .Corrosion:
		if surface_f32(layer.corrosion_amount, 0, 1, 0) <= 0 do return
	case .Details:
		raw_depth := surface_f32(layer.detail_depth, 0, 4096, 0)
		depth := surface_f32(raw_depth * d.ratio, 0, f32(max(w, h)), 0)
		if depth > 0 {
			step := int(math.round(depth * f32(0.5)))
			d.detail_step = clamp(step, 1, clamp(max(w, h), 1, 32))
			d.detail_emboss = clamp(depth / 2, 0, 1) * f32(0.7)
		}
	case .Paint:
		if base_w < 1 || base_h < 1 || len(layer.pixels) < base_w * base_h * 4 do return
	}
	d.on = true
	return
}

@(private)
layer_maps_destroy :: proc(l: ^Layer_Cache) {
	rust_destroy(&l.rust)
	delete(l.detail_mask)
	delete(l.detail_dome)
	l.detail_mask, l.detail_dome, l.ready = nil, nil, false
}

@(private)
layer_cache_destroy :: proc(l: ^Layer_Cache) {
	layer_maps_destroy(l)
	delete(l.out)
	delete(l.paint)
	delete(l.dirty)
	l^ = {}
}

renderer_destroy :: proc(r: ^Renderer) {
	for &l in r.layers do layer_cache_destroy(&l)
	delete(r.layers)
	delete(r.palette)
	delete(r.out)
	delete(r.dirty)
	r^ = {}
}

@(private)
mark_all :: proc(dirty: []bool, count: ^int) {
	slice.fill(dirty, true)
	count^ = len(dirty)
}

@(private)
mark :: proc(dirty: []bool, count: ^int, tile: int) {
	if !dirty[tile] do dirty[tile], count^ = true, count^ + 1
}

@(private)
tile_rect :: proc(tile, w, h: int) -> (x0, y0, x1, y1: int) {
	across := (w + TILE - 1) / TILE
	x0, y0 = tile % across * TILE, tile / across * TILE
	return x0, y0, min(x0 + TILE, w), min(y0 + TILE, h)
}

// Marks what a layer has to draw again when a tile of the picture under it changed.
@(private)
mark_layer :: proc(r: ^Renderer, l: ^Layer_Cache, tile: int) {
	reach := 0
	if l.draw.on && l.key.kind == .Edge_Wear do reach = min(l.draw.edge_r, max(r.w, r.h))
	if l.key.kind == .Corrosion do l.rust.stale = true
	if reach == 0 {
		mark(l.dirty, &l.dirty_count, tile)
		return
	}
	x0, y0, x1, y1 := tile_rect(tile, r.w, r.h)
	// The tiles from one pixel to another, across the seam; next steps to where the next tile starts.
	next :: proc(at, size: int) -> (tile, after: int) {
		px := wrap_index(at, size)
		tile = px / TILE
		return tile, at + min((tile + 1) * TILE, size) - px
	}
	y_end := min(y1 + reach, y0 - reach + r.h)
	x_end := min(x1 + reach, x0 - reach + r.w)
	for y := y0 - reach; y < y_end; {
		ty, y_next := next(y, r.h)
		for x := x0 - reach; x < x_end; {
			tx, x_next := next(x, r.w)
			mark(l.dirty, &l.dirty_count, ty * r.across + tx)
			x = x_next
		}
		y = y_next
	}
}

@(private)
same_settings :: proc(a, b: ^Layer) -> bool {
	return mem.compare_ptrs(a, b, size_of(Layer)) == 0
}

// The settings without those a layer's maps do not depend on.
@(private)
maps_settings :: proc(l: Layer) -> Layer {
	out := l
	out.on, out.strength, out.blend, out.color_a, out.color_b = false, 0, .Normal, {}, {}
	return out
}

// Finds what changed in the document since the last call, and marks it.
@(private)
renderer_compare :: proc(r: ^Renderer, doc: ^Document, w, h: int) {
	if r.w != w || r.h != h {
		once := r.once
		renderer_destroy(r)
		r.once = once
		r.w, r.h = w, h
		r.across, r.down = (w + TILE - 1) / TILE, (h + TILE - 1) / TILE
		r.out = make([]u8, w * h * 4)
		r.dirty = make([]bool, r.across * r.down)
		mark_all(r.dirty, &r.dirty_count)
		r.changed = true
	}
	if len(r.layers) != len(doc.layers) do mark_all(r.dirty, &r.dirty_count)
	for len(r.layers) > len(doc.layers) {
		layer_cache_destroy(&r.layers[len(r.layers) - 1])
		pop(&r.layers)
	}
	if r.see_through != doc.see_through {
		r.see_through = doc.see_through
		mark_all(r.dirty, &r.dirty_count)
		for &l in r.layers do mark_all(l.dirty, &l.dirty_count)
	}
	if r.use_palette != doc.use_palette || !slice.equal(r.palette[:], doc.palette[:]) {
		if r.use_palette || doc.use_palette do mark_all(r.dirty, &r.dirty_count)
		r.use_palette = doc.use_palette
		clear(&r.palette)
		append(&r.palette, ..doc.palette[:])
	}
	same_size := w == doc.width && h == doc.height
	for layer, i in doc.layers {
		if i == len(r.layers) {
			append(&r.layers, Layer_Cache{dirty = make([]bool, r.across * r.down)})
			r.layers[i].key.on = !layer.on
		}
		l := &r.layers[i]
		key := layer
		key.pixels = nil
		draw := layer_draw_for(doc, layer, w, h)
		if !same_settings(&key, &l.key) || draw.seed != l.draw.seed || draw.on != l.draw.on {
			maps, maps_were := maps_settings(key), maps_settings(l.key)
			if !same_settings(&maps, &maps_were) || draw.seed != l.draw.seed do layer_maps_destroy(l)
			mark_all(l.dirty, &l.dirty_count)
			if layer.kind != .Paint {
				delete(l.paint)
				l.paint = nil
			}
		}
		l.key, l.draw = key, draw
		if layer.kind != .Paint || !draw.on do continue
		if !same_size {
			delete(l.paint)
			l.paint = resample_paint_pixels(layer.pixels[:doc.width * doc.height * 4], doc.width, doc.height, w, h)
			mark_all(l.dirty, &l.dirty_count)
		} else if l.paint == nil {
			l.paint = slice.clone(layer.pixels[:w * h * 4])
			mark_all(l.dirty, &l.dirty_count)
		} else {
			for tile in 0 ..< len(l.dirty) {
				if tile_copy(l.paint, layer.pixels, w, h, tile) do mark(l.dirty, &l.dirty_count, tile)
			}
		}
	}
}

// Copies one tile of a picture; says whether it differed.
@(private)
tile_copy :: proc(dst, src: []u8, w, h, tile: int) -> (differed: bool) {
	x0, y0, x1, y1 := tile_rect(tile, w, h)
	for y in y0 ..< y1 {
		a, b := dst[(y * w + x0) * 4:][:(x1 - x0) * 4], src[(y * w + x0) * 4:][:(x1 - x0) * 4]
		if slice.equal(a, b) do continue
		copy(a, b)
		differed = true
	}
	return
}

// Brings r.out up to date with the document. With a budget it stops after about that long and says
// false: call it again, with the document as it is then, to go on.
render_update :: proc(r: ^Renderer, doc: ^Document, w, h: int, budget := time.Duration(0)) -> (done: bool) {
	if doc == nil || w < 1 || h < 1 do return true
	stop := Deadline{budget > 0, time.tick_now(), budget}
	renderer_compare(r, doc, w, h)
	for &l, i in r.layers {
		if l.dirty_count == 0 do continue
		input := r.layers[i - 1].out if i > 0 else nil
		if l.out == nil do l.out = make([]u8, w * h * 4)
		if !layer_prepare(r, &l, input, stop) do return false
		for tile in 0 ..< len(l.dirty) {
			if !l.dirty[tile] do continue
			if late(stop) do return false
			l.dirty[tile] = false
			l.dirty_count -= 1
			if !draw_tile(r, &l, input, tile) do continue
			if i + 1 < len(r.layers) {
				mark_layer(r, &r.layers[i + 1], tile)
			} else {
				mark(r.dirty, &r.dirty_count, tile)
			}
		}
		if r.once {
			layer_maps_destroy(&l)
			if i > 0 {
				delete(r.layers[i - 1].out)
				r.layers[i - 1].out = nil
			}
		}
	}
	if r.dirty_count == 0 do return true
	last := r.layers[len(r.layers) - 1].out if len(r.layers) > 0 else nil
	for tile in 0 ..< len(r.dirty) {
		if !r.dirty[tile] do continue
		if late(stop) do return false
		r.dirty[tile] = false
		r.dirty_count -= 1
		buf: [TILE * TILE * 4]u8
		tile_input(r, last, tile, buf[:])
		if r.use_palette && len(r.palette) > 0 do reduce_pixels(buf[:], r.palette[:])
		if tile_store(r, r.out, tile, buf[:]) do r.changed = true
	}
	return true
}

// The maps a layer draws from, where it has any.
@(private)
layer_prepare :: proc(r: ^Renderer, l: ^Layer_Cache, input: []u8, stop: Deadline) -> bool {
	if !l.draw.on do return true
	#partial switch l.key.kind {
	case .Details:
		if !l.ready do l.detail_mask, l.detail_dome = build_details_mask(l.key, r.w, r.h, l.draw.ratio, l.draw.seed)
	case .Corrosion:
		return rust_prepare(r, l, input, stop)
	}
	l.ready = true
	return true
}

// A tile of the picture under a layer, row after row, TILE pixels to a row.
@(private)
tile_input :: proc(r: ^Renderer, input: []u8, tile: int, buf: []u8) {
	x0, y0, x1, y1 := tile_rect(tile, r.w, r.h)
	for y in y0 ..< y1 {
		row := buf[(y - y0) * TILE * 4:]
		if input != nil {
			copy(row, input[(y * r.w + x0) * 4:][:(x1 - x0) * 4])
		} else if !r.see_through {
			for x in 0 ..< x1 - x0 do row[x * 4 + 3] = 255
		}
	}
}

@(private)
tile_store :: proc(r: ^Renderer, out: []u8, tile: int, buf: []u8) -> (differed: bool) {
	x0, y0, x1, y1 := tile_rect(tile, r.w, r.h)
	for y in y0 ..< y1 {
		a, b := out[(y * r.w + x0) * 4:][:(x1 - x0) * 4], buf[(y - y0) * TILE * 4:][:(x1 - x0) * 4]
		if slice.equal(a, b) do continue
		copy(a, b)
		differed = true
	}
	return
}

@(private)
blend_channel :: #force_inline proc(mode: Blend_Mode, d, s: f32) -> f32 {
	switch mode {
	case .Normal:   return s
	case .Multiply: return d * s
	case .Screen:   return 1 - (1 - d) * (1 - s)
	case .Overlay:  return 2 * d * s if d < 0.5 else 1 - 2 * (1 - d) * (1 - s)
	case .Add:      return clamp(d + s, 0, 1)
	}
	return s
}

// Draws one tile of a layer over the picture under it; says whether the result changed.
@(private)
draw_tile :: proc(r: ^Renderer, l: ^Layer_Cache, input: []u8, tile: int) -> bool {
	buf: [TILE * TILE * 4]u8
	tile_input(r, input, tile, buf[:])
	if !l.draw.on do return tile_store(r, l.out, tile, buf[:])
	d, layer := &l.draw, &l.key
	kind := layer.kind
	w, h := r.w, r.h
	x0, y0, x1, y1 := tile_rect(tile, w, h)
	for y in y0 ..< y1 {
		for x in x0 ..< x1 {
			here := buf[((y - y0) * TILE + x - x0) * 4:][:4]
			src := [3]f32{0, 0, 0}
			alpha := f32(0)
			switch kind {
			case .Flat:
				src[0] = clamp(layer.color_a[0], 0, 1)
				src[1] = clamp(layer.color_a[1], 0, 1)
				src[2] = clamp(layer.color_a[2], 0, 1)
				alpha = 1
			case .Noise:
				n_val := fractal_noise(x, y, w, h, d.noise_cx, d.noise_cy, d.octaves, d.seed)
				for c in 0 ..< 3 {
					a := clamp(layer.color_a[c], 0, 1)
					b := clamp(layer.color_b[c], 0, 1)
					src[c] = a + (b - a) * n_val
				}
				alpha = 1
			case .Bricks, .Tiles:
				px := f32(x) + 0.5
				py := f32(y) + 0.5
				row_raw := math.floor(py / d.cell_h)
				local_y := py - row_raw * d.cell_h
				dy := min(local_y, d.cell_h - local_y)
				row := wrap_index(int(row_raw), d.brick_cy)
				gx := px / d.cell_w
				if kind == .Bricks && (row % 2 != 0) {
					gx += 0.5
				}
				col_raw := math.floor(gx)
				local_x := (gx - col_raw) * d.cell_w
				dx := min(local_x, d.cell_w - local_x)
				col := wrap_index(int(col_raw), d.brick_cx)
				hit_mortar := false
				if d.mortar > 0 && (dx <= d.mortar_half + 1e-3 || dy <= d.mortar_half + 1e-3) {
					hit_mortar = true
				}
				if hit_mortar {
					src[0] = clamp(layer.color_b[0], 0, 1)
					src[1] = clamp(layer.color_b[1], 0, 1)
					src[2] = clamp(layer.color_b[2], 0, 1)
				} else {
					hval := hash_cell(col, row, d.seed)
					factor := 1 + (hval - 0.5) * d.variation * 0.6
					src[0] = clamp(layer.color_a[0] * factor, 0, 1)
					src[1] = clamp(layer.color_a[1] * factor, 0, 1)
					src[2] = clamp(layer.color_a[2] * factor, 0, 1)
				}
				alpha = 1
			case .Grime:
				grime_n := fractal_noise(x, y, w, h, d.noise_cx, d.noise_cy, d.octaves, d.seed)
				alpha = smoothstep01(d.grime_threshold, d.grime_high, grime_n)
				src[0] = clamp(layer.color_a[0], 0, 1)
				src[1] = clamp(layer.color_a[1], 0, 1)
				src[2] = clamp(layer.color_a[2], 0, 1)
			case .Edge_Wear:
				edge := f32(0)
				if input != nil do for c in 0 ..< 3 {
					xp := wrap_index(x + d.edge_r, w)
					xm := wrap_index(x - d.edge_r, w)
					yp := wrap_index(y + d.edge_r, h)
					ym := wrap_index(y - d.edge_r, h)
					d1 := abs(f32(input[(y * w + xp) * 4 + c]) - f32(input[(y * w + xm) * 4 + c])) / 255.0
					d2 := abs(f32(input[(yp * w + x) * 4 + c]) - f32(input[(ym * w + x) * 4 + c])) / 255.0
					if d1 > edge do edge = d1
					if d2 > edge do edge = d2
				}
				base_mask := smoothstep01(0.04, 0.25, edge)
				wear_n := value_noise_periodic(x, y, w, h, 5, d.edge_cells_y, d.seed + u64(0x45444745))
				factor := (1 - d.edge_roughness) + d.edge_roughness * wear_n
				alpha = clamp(base_mask * factor, 0, 1)
				src[0] = clamp(layer.color_a[0], 0, 1)
				src[1] = clamp(layer.color_a[1], 0, 1)
				src[2] = clamp(layer.color_a[2], 0, 1)
			case .Corrosion:
				idx := y * w + x
				alpha = l.rust.mask[idx]
				tn := l.rust.tone[idx]
				for c in 0 ..< 3 {
					a := clamp(layer.color_a[c], 0, 1)
					b := clamp(layer.color_b[c], 0, 1)
					src[c] = a + (b - a) * tn
				}
			case .Details:
				idx := y * w + x
				m := l.detail_mask[idx]
				if layer.detail_kind == .Rivets {
					alpha = m
					if m > 0 {
						shade := f32(0)
						if l.detail_dome != nil do shade = l.detail_dome[idx]
						for c in 0 ..< 3 {
							base := clamp(layer.color_a[c], 0, 1)
							v := base
							if d.detail_emboss > 0 && shade != 0 {
								amt := abs(shade) * d.detail_emboss
								if shade > 0 {
									v = base + (1 - base) * amt
								} else {
									v = base * (1 - amt)
								}
							}
							src[c] = clamp(v, 0, 1)
						}
					}
				} else if m > 0 {
					alpha = clamp(m, 0, 1)
					for c in 0 ..< 3 {
						src[c] = clamp(layer.color_a[c], 0, 1)
					}
				} else if d.detail_emboss > 0 && d.detail_step > 0 {
					shadow_amt := f32(0)
					light_amt := f32(0)
					inv_step := f32(1) / f32(d.detail_step)
					for d in 1 ..= d.detail_step {
						weight := f32(1) - f32(d - 1) * inv_step
						se_idx := wrap_index(y + d, h) * w + wrap_index(x + d, w)
						v := l.detail_mask[se_idx] * weight
						if v > shadow_amt do shadow_amt = v
						nw_idx := wrap_index(y - d, h) * w + wrap_index(x - d, w)
						v = l.detail_mask[nw_idx] * weight
						if v > light_amt do light_amt = v
					}
					if shadow_amt > 0 || light_amt > 0 {
						side_scale := f32(0.55)
						if layer.detail_kind == .Scratches do side_scale = f32(0.25)
						if shadow_amt >= light_amt {
							src[0] = 0
							src[1] = 0
							src[2] = 0
							alpha = clamp(shadow_amt * d.detail_emboss * side_scale, 0, 1)
						} else {
							src[0] = 1
							src[1] = 1
							src[2] = 1
							alpha = clamp(light_amt * d.detail_emboss * side_scale, 0, 1)
						}
					}
				}
			case .Paint:
				p := l.paint[(y * w + x) * 4:][:4]
				src = {f32(p[0]) / 255, f32(p[1]) / 255, f32(p[2]) / 255}
				alpha = f32(p[3]) / 255
				// A pixel nobody sees keeps its colour too.
				if p[3] == 0 && r.see_through && here[0] == 0 && here[1] == 0 && here[2] == 0 && here[3] == 0 do copy(here[:3], p[:3])
			}
			if alpha <= 0 do continue
			k := alpha * d.strength
			if k <= 0 do continue
			under := f32(here[3]) / 255
			for c in 0 ..< 3 {
				dst := f32(here[c]) / 255
				s := clamp(src[c], 0, 1)
				if here[3] == 255 {
					blended := blend_channel(layer.blend, dst, s)
					here[c] = byte_of_unit(dst * (1 - k) + blended * k)
				} else if here[3] == 0 {
					here[c] = byte_of_unit(s)
				} else {
					mixed := (1 - under) * s + under * blend_channel(layer.blend, dst, s)
					here[c] = byte_of_unit((k * mixed + under * (1 - k) * dst) / (k + under * (1 - k)))
				}
			}
			if here[3] != 255 do here[3] = byte_of_unit(k + under * (1 - k))
		}
	}
	return tile_store(r, l.out, tile, buf[:])
}

@(private)
render_size_into :: proc(doc: ^Document, w, h: int, out: []u8) {
	if doc == nil || w < 1 || h < 1 || len(out) < w * h * 4 do return
	r := Renderer{once = true}
	defer renderer_destroy(&r)
	render_update(&r, doc, w, h)
	copy(out, r.out)
}
