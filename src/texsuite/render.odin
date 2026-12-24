// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:math"

@(private)
OCTAVE_SEED_STEP :: 0x9e3779b97f4a7c15

@(private)
smoothstep01 :: proc(edge0, edge1, x: f32) -> f32 {
	if edge0 == edge1 {
		if x < edge0 do return 0
		return 1
	}
	t := clamp((x - edge0) / (edge1 - edge0), 0, 1)
	return t * t * (3 - 2 * t)
}

@(private)
byte_of_unit :: proc(v: f32) -> u8 {
	x := clamp(v, 0, 1)
	if math.is_nan(x) do return 0
	return u8(clamp(int(math.round(x * 255)), 0, 255))
}

@(private)
mix32 :: proc(x: u32) -> u32 {
	h := x
	h ~= h >> 16
	h *= u32(0x7feb352d)
	h ~= h >> 15
	h *= u32(0x846ca68b)
	h ~= h >> 16
	return h
}

@(private)
hash_cell :: proc(ix, iy: int, seed: u64) -> f32 {
	h := u32(seed) ~ u32(seed >> 32) ~ u32(0x9e3779b9)
	h = mix32(h ~ (u32(ix) * u32(0x85ebca6b)))
	h = mix32(h ~ (u32(iy) * u32(0xc2b2ae35)))
	return f32(h >> 8) / 16777216.0
}

@(private)
value_noise_periodic :: proc(x, y, width, height, cells_x, cells_y: int, seed: u64) -> f32 {
	if width <= 0 || height <= 0 || cells_x < 1 || cells_y < 1 do return 0
	u := (f32(x) + 0.5) / f32(width) * f32(cells_x)
	v := (f32(y) + 0.5) / f32(height) * f32(cells_y)
	uf := math.floor(u)
	vf := math.floor(v)
	tx := u - uf
	ty := v - vf
	sx := tx * tx * (3 - 2 * tx)
	sy := ty * ty * (3 - 2 * ty)
	ix0 := wrap_index(int(uf), cells_x)
	iy0 := wrap_index(int(vf), cells_y)
	ix1 := (ix0 + 1) % cells_x
	iy1 := (iy0 + 1) % cells_y
	n00 := hash_cell(ix0, iy0, seed)
	n10 := hash_cell(ix1, iy0, seed)
	n01 := hash_cell(ix0, iy1, seed)
	n11 := hash_cell(ix1, iy1, seed)
	a := n00 + (n10 - n00) * sx
	b := n01 + (n11 - n01) * sx
	return a + (b - a) * sy
}

@(private)
fractal_noise :: proc(x, y, width, height, base_cells_x, base_cells_y, octaves: int, seed: u64) -> f32 {
	sum := f32(0)
	amp := f32(1)
	total := f32(0)
	freq := 1
	for octave in 0 ..< octaves {
		cx := base_cells_x * freq
		cy := base_cells_y * freq
		octave_seed := seed + u64(octave + 1) * u64(OCTAVE_SEED_STEP)
		n := value_noise_periodic(x, y, width, height, cx, cy, octave_seed)
		sum += n * amp
		total += amp
		amp *= 0.5
		freq *= 2
	}
	if total <= 0 do return 0.5
	return sum / total
}

@(private)
noise_cells_for :: proc(scale: f32, width, height: int) -> (cx, cy: int) {
	if width <= 0 || height <= 0 do return 1, 1
	if math.is_nan(scale) do return 1, 1
	s := math.round(scale)
	cx = int(clamp(s, 1, 64))
	cyf := math.round(scale * f32(height) / f32(width))
	if math.is_nan(cyf) || cyf < 1 {
		cy = 1
	} else if cyf > 1000000 {
		cy = 1000000
	} else {
		cy = int(cyf)
	}
	return
}

@(private)
noise_octaves_for :: proc(detail: f32) -> int {
	if math.is_nan(detail) do return 1
	d := clamp(detail, -1, 2)
	return clamp(1 + int(math.round(d * 4)), 1, 5)
}

@(private)
nearest_resample_index :: proc(x, src_len, dst_len: int) -> int {
	if src_len <= 0 || dst_len <= 0 do return 0
	return int((i64(x) * 2 + 1) * i64(src_len) / (2 * i64(dst_len))) % src_len
}

@(private)
Paint_Axis_Sample :: struct {
	index:  int,
	weight: f32,
}

@(private)
build_paint_axis :: proc(src_len, dst_len: int) -> (entries: [dynamic]Paint_Axis_Sample, starts: []int, counts: []int) {
	if src_len <= 0 || dst_len <= 0 do return
	starts = make([]int, dst_len)
	counts = make([]int, dst_len)
	if dst_len >= src_len {
		entries = make([dynamic]Paint_Axis_Sample, 0, dst_len)
		for x in 0 ..< dst_len {
			starts[x] = len(entries)
			counts[x] = 1
			sx := nearest_resample_index(x, src_len, dst_len)
			append(&entries, Paint_Axis_Sample{index = sx, weight = 1})
		}
		return
	}
	entries = make([dynamic]Paint_Axis_Sample)
	for x in 0 ..< dst_len {
		starts[x] = len(entries)
		start_num := x * src_len
		end_num := (x + 1) * src_len
		i := start_num / dst_len
		count := 0
		for i * dst_len < end_num {
			lo := max(start_num, i * dst_len)
			hi := min(end_num, (i + 1) * dst_len)
			if hi > lo {
				sx := wrap_index(i, src_len)
				weight := f32(hi - lo) / f32(dst_len)
				append(&entries, Paint_Axis_Sample{index = sx, weight = weight})
				count += 1
			}
			i += 1
		}
		counts[x] = count
	}
	return
}

@(private)
resample_paint_pixels :: proc(src: []u8, sw, sh, dw, dh: int) -> []u8 {
	if sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 do return nil
	need := dw * dh * 4
	out := make([]u8, need)
	if len(src) < sw * sh * 4 do return out
	if dw == sw && dh == sh {
		copy(out, src[:need])
		return out
	}
	if dw >= sw && dh >= sh {
		for y in 0 ..< dh {
			sy := nearest_resample_index(y, sh, dh)
			for x in 0 ..< dw {
				sx := nearest_resample_index(x, sw, dw)
				dst := (y * dw + x) * 4
				si := (sy * sw + sx) * 4
				out[dst] = src[si]
				out[dst + 1] = src[si + 1]
				out[dst + 2] = src[si + 2]
				out[dst + 3] = src[si + 3]
			}
		}
		return out
	}
	x_entries, x_starts, x_counts := build_paint_axis(sw, dw)
	defer {
		delete(x_entries)
		delete(x_starts)
		delete(x_counts)
	}
	y_entries, y_starts, y_counts := build_paint_axis(sh, dh)
	defer {
		delete(y_entries)
		delete(y_starts)
		delete(y_counts)
	}
	for y in 0 ..< dh {
		y_base := y * dw * 4
		ys_start := y_starts[y]
		ys_count := y_counts[y]
		for x in 0 ..< dw {
			xs_start := x_starts[x]
			xs_count := x_counts[x]
			sum_r := f32(0)
			sum_g := f32(0)
			sum_b := f32(0)
			sum_a := f32(0)
			total := f32(0)
			for yi in 0 ..< ys_count {
				ys := y_entries[ys_start + yi]
				for xi in 0 ..< xs_count {
					xs := x_entries[xs_start + xi]
					w := xs.weight * ys.weight
					si := (ys.index * sw + xs.index) * 4
					a := f32(src[si + 3]) / 255
					sum_r += (f32(src[si]) / 255) * a * w
					sum_g += (f32(src[si + 1]) / 255) * a * w
					sum_b += (f32(src[si + 2]) / 255) * a * w
					sum_a += a * w
					total += w
				}
			}
			di := y_base + x * 4
			if total > 0 {
				out_a := sum_a / total
				out[di + 3] = byte_of_unit(out_a)
				if out_a > 0 {
					out[di] = byte_of_unit((sum_r / total) / out_a)
					out[di + 1] = byte_of_unit((sum_g / total) / out_a)
					out[di + 2] = byte_of_unit((sum_b / total) / out_a)
				} else {
					out[di] = 0
					out[di + 1] = 0
					out[di + 2] = 0
				}
			} else {
				out[di] = 0
				out[di + 1] = 0
				out[di + 2] = 0
				out[di + 3] = 0
			}
		}
	}
	return out
}

@(private)
render_size_into :: proc(doc: ^Document, w, h: int, out: []u8) {
	if doc == nil do return
	if w < 1 || h < 1 do return
	need := w * h * 4
	if len(out) < need do return
	count := w * h
	for i in 0 ..< count {
		j := i * 4
		out[j] = 0
		out[j + 1] = 0
		out[j + 2] = 0
		out[j + 3] = 255
	}
	base_w, base_h := doc.width, doc.height
	for layer in doc.layers {
		if !layer.on || layer.strength <= 0 do continue
		if math.is_nan(layer.strength) do continue
		strength := clamp(layer.strength, 0, 1)
		kind := layer.kind
		seed_base := doc.seed + u64(layer.seed_offset)
		noise_cx, noise_cy := 1, 1
		octaves := 1
		if kind == .Noise || kind == .Grime {
			noise_cx, noise_cy = noise_cells_for(layer.scale, w, h)
			octaves = noise_octaves_for(layer.detail)
		}
		grime_threshold := f32(0)
		grime_high := f32(0)
		if kind == .Grime {
			coverage := clamp(layer.detail, 0, 1)
			if coverage <= 0 do continue
			grime_threshold = 1 - 0.85 * coverage
			grime_high = min(grime_threshold + 0.18, 1)
		}
		brick_cx, brick_cy := 1, 1
		mortar := f32(0)
		variation := f32(0)
		cell_w_px := f32(1)
		cell_h_px := f32(1)
		mortar_half := f32(0)
		if kind == .Bricks || kind == .Tiles {
			brick_cx = max(1, layer.cells_x)
			brick_cy = max(1, layer.cells_y)
			mortar = clamp(layer.mortar, 0, 0.45)
			variation = clamp(layer.variation, 0, 1)
			cell_w_px = f32(w) / f32(brick_cx)
			cell_h_px = f32(h) / f32(brick_cy)
			if mortar > 0 {
				gap_px := max(f32(1.0), mortar * min(cell_w_px, cell_h_px))
				mortar_half = gap_px * 0.5
			}
		}
		edge_r := 1
		edge_roughness := f32(0)
		edge_cells_y := 1
		if kind == .Edge_Wear {
			scale_ratio := f32(1)
			if base_w > 0 && base_h > 0 {
				scale_ratio = max(f32(w) / f32(base_w), f32(h) / f32(base_h))
			}
			scaled_r := layer.scale * scale_ratio
			if math.is_nan(scaled_r) do scaled_r = 1
			edge_r = max(1, int(math.round(scaled_r)))
			edge_roughness = clamp(layer.detail, 0, 1)
			edge_cells_y = max(1, int(math.round(5.0 * f32(h) / f32(w))))
		}
		corrosion_active := false
		if kind == .Corrosion {
			amount := surface_f32(layer.corrosion_amount, 0, 1, 0)
			if amount <= 0 do continue
			corrosion_active = true
		}
		scale_ratio := surface_scale_ratio(base_w, base_h, w, h)
		detail_depth_scaled := f32(0)
		detail_step := 0
		detail_emboss := f32(0)
		if kind == .Details {
			raw_depth := surface_f32(layer.detail_depth, 0, 4096, 0)
			detail_depth_scaled = surface_f32(
				raw_depth * scale_ratio,
				0,
				f32(max(w, h)),
				0
			)
			if detail_depth_scaled > 0 {
				step := int(math.round(detail_depth_scaled * f32(0.5)))
				if step < 1 do step = 1
				max_step := min(max(w, h), 32)
				if max_step < 1 do max_step = 1
				if step > max_step do step = max_step
				detail_step = step
				detail_emboss = clamp(detail_depth_scaled / 2, 0, 1) * f32(0.7)
			}
		}
		paint_source: []u8
		paint_owned: []u8
		if kind == .Paint {
			if base_w < 1 || base_h < 1 do continue
			src_need := base_w * base_h * 4
			if len(layer.pixels) < src_need do continue
			if w == base_w && h == base_h {
				paint_source = layer.pixels[:need]
			} else {
				paint_owned = resample_paint_pixels(layer.pixels[:src_need], base_w, base_h, w, h)
				paint_source = paint_owned
			}
		}
		below: []u8
		if kind == .Edge_Wear || (kind == .Corrosion && corrosion_active) {
			below = make([]u8, need)
			copy(below, out[:need])
		}
		rust_mask: []f32
		rust_tone: []f32
		if kind == .Corrosion && corrosion_active {
			rust_mask, rust_tone = build_corrosion_maps(layer, below, w, h, scale_ratio, seed_base)
			if rust_mask == nil || rust_tone == nil {
				if rust_mask != nil do delete(rust_mask)
				if rust_tone != nil do delete(rust_tone)
				if below != nil do delete(below)
				continue
			}
		}
		detail_mask: []f32
		detail_dome: []f32
		if kind == .Details {
			detail_mask, detail_dome = build_details_mask(layer, w, h, scale_ratio, seed_base)
			if detail_mask == nil {
				if detail_dome != nil do delete(detail_dome)
				continue
			}
		}
		for y in 0 ..< h {
			for x in 0 ..< w {
				src := [3]f32{0, 0, 0}
				alpha := f32(0)
				switch kind {
				case .Flat:
					src[0] = clamp(layer.color_a[0], 0, 1)
					src[1] = clamp(layer.color_a[1], 0, 1)
					src[2] = clamp(layer.color_a[2], 0, 1)
					alpha = 1
				case .Noise:
					n_val := fractal_noise(x, y, w, h, noise_cx, noise_cy, octaves, seed_base)
					for c in 0 ..< 3 {
						a := clamp(layer.color_a[c], 0, 1)
						b := clamp(layer.color_b[c], 0, 1)
						src[c] = a + (b - a) * n_val
					}
					alpha = 1
				case .Bricks, .Tiles:
					px := f32(x) + 0.5
					py := f32(y) + 0.5
					row_raw := math.floor(py / cell_h_px)
					local_y := py - row_raw * cell_h_px
					dy := min(local_y, cell_h_px - local_y)
					row := wrap_index(int(row_raw), brick_cy)
					gx := px / cell_w_px
					if kind == .Bricks && (row % 2 != 0) {
						gx += 0.5
					}
					col_raw := math.floor(gx)
					local_x := (gx - col_raw) * cell_w_px
					dx := min(local_x, cell_w_px - local_x)
					col := wrap_index(int(col_raw), brick_cx)
					hit_mortar := false
					if mortar > 0 && (dx <= mortar_half + 1e-3 || dy <= mortar_half + 1e-3) {
						hit_mortar = true
					}
					if hit_mortar {
						src[0] = clamp(layer.color_b[0], 0, 1)
						src[1] = clamp(layer.color_b[1], 0, 1)
						src[2] = clamp(layer.color_b[2], 0, 1)
					} else {
						hval := hash_cell(col, row, seed_base)
						factor := 1 + (hval - 0.5) * variation * 0.6
						src[0] = clamp(layer.color_a[0] * factor, 0, 1)
						src[1] = clamp(layer.color_a[1] * factor, 0, 1)
						src[2] = clamp(layer.color_a[2] * factor, 0, 1)
					}
					alpha = 1
				case .Grime:
					grime_n := fractal_noise(x, y, w, h, noise_cx, noise_cy, octaves, seed_base)
					alpha = smoothstep01(grime_threshold, grime_high, grime_n)
					src[0] = clamp(layer.color_a[0], 0, 1)
					src[1] = clamp(layer.color_a[1], 0, 1)
					src[2] = clamp(layer.color_a[2], 0, 1)
				case .Edge_Wear:
					edge := f32(0)
					for c in 0 ..< 3 {
						xp := wrap_index(x + edge_r, w)
						xm := wrap_index(x - edge_r, w)
						yp := wrap_index(y + edge_r, h)
						ym := wrap_index(y - edge_r, h)
						d1 := abs(f32(below[(y * w + xp) * 4 + c]) - f32(below[(y * w + xm) * 4 + c])) / 255.0
						d2 := abs(f32(below[(yp * w + x) * 4 + c]) - f32(below[(ym * w + x) * 4 + c])) / 255.0
						if d1 > edge do edge = d1
						if d2 > edge do edge = d2
					}
					base_mask := smoothstep01(0.04, 0.25, edge)
					wear_n := value_noise_periodic(x, y, w, h, 5, edge_cells_y, seed_base + u64(0x45444745))
					factor := (1 - edge_roughness) + edge_roughness * wear_n
					alpha = clamp(base_mask * factor, 0, 1)
					src[0] = clamp(layer.color_a[0], 0, 1)
					src[1] = clamp(layer.color_a[1], 0, 1)
					src[2] = clamp(layer.color_a[2], 0, 1)
				case .Corrosion:
					idx := y * w + x
					alpha = rust_mask[idx]
					tn := rust_tone[idx]
					for c in 0 ..< 3 {
						a := clamp(layer.color_a[c], 0, 1)
						b := clamp(layer.color_b[c], 0, 1)
						src[c] = a + (b - a) * tn
					}
				case .Details:
					idx := y * w + x
					m := detail_mask[idx]
					if layer.detail_kind == .Rivets {
						alpha = m
						if m > 0 {
							shade := f32(0)
							if detail_dome != nil do shade = detail_dome[idx]
							for c in 0 ..< 3 {
								base := clamp(layer.color_a[c], 0, 1)
								v := base
								if detail_emboss > 0 && shade != 0 {
									amt := abs(shade) * detail_emboss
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
					} else if detail_emboss > 0 && detail_step > 0 {
						shadow_amt := f32(0)
						light_amt := f32(0)
						inv_step := f32(1) / f32(detail_step)
						for d in 1 ..= detail_step {
							weight := f32(1) - f32(d - 1) * inv_step
							se_idx := wrap_index(y + d, h) * w + wrap_index(x + d, w)
							v := detail_mask[se_idx] * weight
							if v > shadow_amt do shadow_amt = v
							nw_idx := wrap_index(y - d, h) * w + wrap_index(x - d, w)
							v = detail_mask[nw_idx] * weight
							if v > light_amt do light_amt = v
						}
						if shadow_amt > 0 || light_amt > 0 {
							side_scale := f32(0.55)
							if layer.detail_kind == .Scratches do side_scale = f32(0.25)
							if shadow_amt >= light_amt {
								src[0] = 0
								src[1] = 0
								src[2] = 0
								alpha = clamp(shadow_amt * detail_emboss * side_scale, 0, 1)
							} else {
								src[0] = 1
								src[1] = 1
								src[2] = 1
								alpha = clamp(light_amt * detail_emboss * side_scale, 0, 1)
							}
						}
					}
				case .Paint:
					si := (y * w + x) * 4
					src[0] = f32(paint_source[si]) / 255
					src[1] = f32(paint_source[si + 1]) / 255
					src[2] = f32(paint_source[si + 2]) / 255
					alpha = f32(paint_source[si + 3]) / 255
				}
				if alpha <= 0 do continue
				k := alpha * strength
				if k <= 0 do continue
				base := (y * w + x) * 4
				for c in 0 ..< 3 {
					d := f32(out[base + c]) / 255
					s := clamp(src[c], 0, 1)
					blended := s
					switch layer.blend {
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
					v := d * (1 - k) + blended * k
					out[base + c] = byte_of_unit(v)
				}
				out[base + 3] = 255
			}
		}
		if rust_mask != nil {
			delete(rust_mask)
		}
		if rust_tone != nil {
			delete(rust_tone)
		}
		if detail_dome != nil {
			delete(detail_dome)
		}
		if detail_mask != nil {
			delete(detail_mask)
		}
		if paint_owned != nil {
			delete(paint_owned)
		}
		if below != nil {
			delete(below)
		}
	}
	if doc.use_palette && len(doc.palette) > 0 {
		_ = reduce_pixels(out[:need], doc.palette[:])
	}
}

render_into :: proc(doc: ^Document, out: []u8) {
	if doc == nil do return
	render_size_into(doc, doc.width, doc.height, out)
}

render :: proc(doc: ^Document) -> []u8 {
	if doc == nil do return nil
	if doc.width < 1 || doc.height < 1 do return nil
	out := make([]u8, doc.width * doc.height * 4)
	render_into(doc, out)
	return out
}

resample_nearest :: proc(pixels: []u8, sw, sh, dw, dh: int) -> (out: []u8, ok: bool) {
	if sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 do return nil, false
	if len(pixels) < sw * sh * 4 do return nil, false
	out = make([]u8, dw * dh * 4)
	for y in 0 ..< dh {
		sy := nearest_resample_index(y, sh, dh)
		for x in 0 ..< dw {
			sx := nearest_resample_index(x, sw, dw)
			dst := (y * dw + x) * 4
			src := (sy * sw + sx) * 4
			out[dst] = pixels[src]
			out[dst + 1] = pixels[src + 1]
			out[dst + 2] = pixels[src + 2]
			out[dst + 3] = pixels[src + 3]
		}
	}
	return out, true
}

render_at :: proc(doc: ^Document, width, height: int) -> (out: []u8, ok: bool) {
	if doc == nil do return nil, false
	if width < 1 || height < 1 || width > 2048 || height > 2048 do return nil, false
	if doc.width < 1 || doc.height < 1 do return nil, false
	if width == doc.width && height == doc.height {
		out = render(doc)
		if out == nil do return nil, false
		return out, true
	}
	out = make([]u8, width * height * 4)
	render_size_into(doc, width, height, out)
	return out, true
}
