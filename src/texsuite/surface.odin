// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:math"

@(private)
SURFACE_TAU :: f32(6.2831853071795864769)

@(private)
surface_f32 :: proc(v, lo, hi, fallback: f32) -> f32 {
	if math.is_nan(v) || math.is_inf(v, 0) do return fallback
	if v < lo do return lo
	if v > hi do return hi
	return v
}

@(private)
surface_scale_ratio :: proc(base_w, base_h, w, h: int) -> f32 {
	if base_w <= 0 || base_h <= 0 || w <= 0 || h <= 0 do return 1
	sx := f32(w) / f32(base_w)
	sy := f32(h) / f32(base_h)
	r := max(sx, sy)
	if math.is_nan(r) || math.is_inf(r, 0) || r <= 0 do return 1
	return clamp(r, f32(0.01), f32(64))
}

@(private)
detail_rand :: proc(seed: u64, index, salt: int) -> f32 {
	return hash_cell(index, salt, seed)
}

@(private)
detail_size_px :: proc(layer: Layer, ratio: f32, w, h: int) -> f32 {
	raw := surface_f32(layer.detail_size, 0, 4096, 4)
	px := raw * ratio
	if math.is_nan(px) || math.is_inf(px, 0) do return 0
	max_dim := f32(max(w, h))
	if max_dim < 1 do max_dim = 1
	return clamp(px, 0, max_dim)
}

@(private)
detail_spacing_px :: proc(layer: Layer, ratio: f32, w, h: int) -> f32 {
	raw := layer.detail_spacing
	if math.is_nan(raw) || math.is_inf(raw, 0) do raw = 16
	if raw < 1 do raw = 1
	if raw > 4096 do raw = 4096
	px := raw * ratio
	if math.is_nan(px) || math.is_inf(px, 0) do px = 1
	if px < 1 do px = 1
	min_dim := f32(max(w, h))
	if min_dim < 1 do min_dim = 1
	if px > min_dim * 2 do px = min_dim * 2
	return px
}

@(private)
detail_count_sane :: proc(count: int) -> int {
	if count < 0 do return 0
	if count > 128 do return 128
	return count
}

@(private)
detail_thickness_px :: proc(ratio: f32, w, h: int) -> f32 {
	t := ratio * f32(0.75)
	if math.is_nan(t) || math.is_inf(t, 0) || t < 1 do t = 1
	max_t := f32(min(w, h))
	if max_t < 1 do max_t = 1
	if t > max_t do t = max_t
	return t
}

@(private)
stamp_disc_dome :: proc(mask, dome: []f32, w, h: int, cx, cy, r: f32) {
	if len(mask) < w * h || w <= 0 || h <= 0 || r <= 0 do return
	if math.is_nan(cx) || math.is_nan(cy) || math.is_nan(r) do return
	if math.is_inf(cx, 0) || math.is_inf(cy, 0) || math.is_inf(r, 0) do return
	has_dome := dome != nil && len(dome) >= w * h
	half_diag := f32(0.5) * math.sqrt(f32(w) * f32(w) + f32(h) * f32(h))
	if r >= half_diag + 1 {
		for i in 0 ..< w * h {
			if mask[i] < 1 do mask[i] = 1
		}
		return
	}
	ccx := cx - f32(w) * math.floor(cx / f32(w))
	ccy := cy - f32(h) * math.floor(cy / f32(h))
	outer := r + 0.5
	outer2 := outer * outer
	count_x := int(math.ceil(2 * outer)) + 2
	if count_x > w do count_x = w
	if count_x < 1 do count_x = 1
	count_y := int(math.ceil(2 * outer)) + 2
	if count_y > h do count_y = h
	if count_y < 1 do count_y = 1
	start_x := wrap_index(int(math.floor(ccx - outer)), w)
	start_y := wrap_index(int(math.floor(ccy - outer)), h)
	half_w := f32(w) * 0.5
	half_h := f32(h) * 0.5
	for iy in 0 ..< count_y {
		yy := start_y + iy
		if yy >= h do yy -= h
		dy := f32(yy) + 0.5 - ccy
		if dy > half_h {
			dy -= f32(h)
		} else if dy < -half_h {
			dy += f32(h)
		}
		dy2 := dy * dy
		if dy2 > outer2 do continue
		row := yy * w
		for ix in 0 ..< count_x {
			xx := start_x + ix
			if xx >= w do xx -= w
			dx := f32(xx) + 0.5 - ccx
			if dx > half_w {
				dx -= f32(w)
			} else if dx < -half_w {
				dx += f32(w)
			}
			d2 := dx * dx + dy2
			if d2 > outer2 do continue
			dist := math.sqrt(d2)
			val := smoothstep01(r + 0.5, r - 0.5, dist)
			if val > 0 {
				idx := row + xx
				if val > mask[idx] {
					mask[idx] = val
					if has_dome {
						nx := dx / r
						ny := dy / r
						r2 := clamp(nx * nx + ny * ny, 0, 1)
						nz := math.sqrt(1 - r2)
						diff := nx * f32(-0.57735027) + ny * f32(-0.57735027) +
							nz * f32(0.57735027)
						dome[idx] = clamp((diff - f32(0.57735027)) * f32(1.8), -1, 1)
					}
				}
			}
		}
	}
}

@(private)
stamp_disc :: proc(mask: []f32, w, h: int, cx, cy, r: f32) {
	stamp_disc_dome(mask, nil, w, h, cx, cy, r)
}

@(private)
stamp_line :: proc(mask: []f32, w, h: int, x0, y0, x1, y1, half_w: f32) {
	if len(mask) < w * h || w <= 0 || h <= 0 || half_w <= 0 do return
	if math.is_nan(x0) || math.is_nan(y0) || math.is_nan(x1) || math.is_nan(y1) do return
	if math.is_nan(half_w) || math.is_inf(half_w, 0) do return
	dx := x1 - x0
	dy := y1 - y0
	length := math.sqrt(dx * dx + dy * dy)
	if length <= 0 {
		stamp_disc(mask, w, h, x0, y0, half_w)
		return
	}
	if half_w > f32(0.5) {
		step := max(f32(0.5), half_w * 0.5)
		min_step := length / 512
		if min_step > step do step = min_step
		steps := int(math.ceil(length / step))
		if steps < 1 do steps = 1
		if steps > 512 do steps = 512
		for s in 0 ..= steps {
			t := f32(s) / f32(steps)
			stamp_disc(mask, w, h, x0 + dx * t, y0 + dy * t, half_w)
		}
	}
	core_steps := int(math.ceil(max(abs(dx), abs(dy))))
	if core_steps < 1 do core_steps = 1
	if core_steps > 2048 do core_steps = 2048
	for s in 0 ..= core_steps {
		t := f32(s) / f32(core_steps)
		cx := wrap_index(int(math.floor(x0 + dx * t)), w)
		cy := wrap_index(int(math.floor(y0 + dy * t)), h)
		idx := cy * w + cx
		if mask[idx] < 1 do mask[idx] = 1
	}
}

@(private)
box_blur_h_wrapped :: proc(src, dst: []f32, w, h, r: int) {
	if w <= 0 || h <= 0 || len(src) < w * h || len(dst) < w * h do return
	if r <= 0 {
		copy(dst[:w*h], src[:w*h])
		return
	}
	inv := f32(1) / f32(2 * r + 1)
	for y in 0 ..< h {
		row := y * w
		sum := f32(0)
		for k in -r ..= r {
			sum += src[row + wrap_index(k, w)]
		}
		dst[row] = sum * inv
		for x in 1 ..< w {
			sum += src[row + wrap_index(x + r, w)] - src[row + wrap_index(x - r - 1, w)]
			if sum < 0 do sum = 0
			dst[row + x] = sum * inv
		}
	}
}

@(private)
box_blur_v_wrapped :: proc(src, dst: []f32, w, h, r: int) {
	if w <= 0 || h <= 0 || len(src) < w * h || len(dst) < w * h do return
	if r <= 0 {
		copy(dst[:w*h], src[:w*h])
		return
	}
	inv := f32(1) / f32(2 * r + 1)
	for x in 0 ..< w {
		sum := f32(0)
		for k in -r ..= r {
			sum += src[wrap_index(k, h) * w + x]
		}
		dst[x] = sum * inv
		for y in 1 ..< h {
			sum += src[wrap_index(y + r, h) * w + x] - src[wrap_index(y - r - 1, h) * w + x]
			if sum < 0 do sum = 0
			dst[y * w + x] = sum * inv
		}
	}
}

@(private)
build_corrosion_maps :: proc(
	layer: Layer,
	below: []u8,
	w, h: int,
	ratio: f32,
	seed_base: u64
) -> (mask: []f32, tone: []f32) {
	if w <= 0 || h <= 0 || len(below) < w * h * 4 do return nil, nil
	need := w * h
	amount := surface_f32(layer.corrosion_amount, 0, 1, 0)
	if amount <= 0 do return nil, nil
	size := surface_f32(layer.corrosion_size, 1, 16, 4)
	rough := surface_f32(layer.corrosion_roughness, 0, 1, 0.5)
	streaks := surface_f32(layer.corrosion_streaks, 0, 1, 0.4)
	mask = make([]f32, need)
	tone = make([]f32, need)
	if mask == nil || tone == nil {
		if mask != nil do delete(mask)
		if tone != nil do delete(tone)
		return nil, nil
	}
	blur_a := make([]f32, need)
	blur_b := make([]f32, need)
	if blur_a == nil || blur_b == nil {
		if mask != nil do delete(mask)
		if tone != nil do delete(tone)
		if blur_a != nil do delete(blur_a)
		if blur_b != nil do delete(blur_b)
		return nil, nil
	}
	cells_x := int(clamp(math.round(16.0 / size), 1, 64))
	cyf := math.round((16.0 / size) * f32(h) / f32(w))
	cells_y := 1
	if !math.is_nan(cyf) && !math.is_inf(cyf, 0) {
		cells_y = int(clamp(cyf, 1, 256))
	}
	octaves := clamp(1 + int(math.round(rough * 3)), 1, 4)
	seed_patch := seed_base ~ u64(0x434f5252)
	seed_ragged := seed_base + u64(0x9e3779b97f4a7c15)
	seed_tone := seed_base ~ u64(0x544f4e45)
	seed_cols := seed_base + u64(0x53545245)
	seed_cols_b := seed_base ~ u64(0x53545246)
	seed_streak_y := seed_base + u64(0x44524950)
	threshold := f32(1) - f32(0.45) * amount
	soft := f32(0.06)
	inv255 := f32(1.0 / 255.0)
	for y in 0 ..< h {
		for x in 0 ..< w {
			idx := y * w + x
			pi := idx * 4
			xp := wrap_index(x + 1, w)
			xm := wrap_index(x - 1, w)
			yp := wrap_index(y + 1, h)
			ym := wrap_index(y - 1, h)
			xbp := (y * w + xp) * 4
			xbm := (y * w + xm) * 4
			yb_p := (yp * w + x) * 4
			yb_m := (ym * w + x) * 4
			edge := f32(0)
			for c in 0 ..< 3 {
				cur := f32(below[pi + c])
				d := abs(cur - f32(below[xbp + c])) * inv255
				if d > edge do edge = d
				d = abs(cur - f32(below[xbm + c])) * inv255
				if d > edge do edge = d
				d = abs(cur - f32(below[yb_p + c])) * inv255
				if d > edge do edge = d
				d = abs(cur - f32(below[yb_m + c])) * inv255
				if d > edge do edge = d
			}
			mask[idx] = smoothstep01(0.035, 0.22, edge)
		}
	}
	blur_r := max(1, int(math.round(ratio)))
	max_edge := max(w, h)
	if blur_r > max_edge do blur_r = max_edge
	if blur_r < 1 do blur_r = 1
	box_blur_h_wrapped(mask, blur_a, w, h, blur_r)
	box_blur_v_wrapped(blur_a, blur_b, w, h, blur_r)
	box_blur_h_wrapped(blur_b, blur_a, w, h, blur_r)
	box_blur_v_wrapped(blur_a, blur_b, w, h, blur_r)
	band_gain := f32(2 * blur_r + 1) * f32(0.5)
	for y in 0 ..< h {
		for x in 0 ..< w {
			idx := y * w + x
			macro := fractal_noise(x, y, w, h, cells_x, cells_y, octaves, seed_patch)
			ragged := value_noise_periodic(
				x, y, w, h,
				max(1, cells_x * 4), max(1, cells_y * 4),
				seed_ragged
			)
			patch := clamp(macro + (ragged - f32(0.5)) * (f32(0.22) + f32(0.5) * rough), 0, 1)
			noise_mask := smoothstep01(threshold - soft, threshold + soft, patch)
			raw_band := clamp(blur_b[idx] * band_gain, 0, 1)
			edge_band := smoothstep01(f32(0.20), f32(0.85), raw_band)
			edge_gate := f32(0.35) + f32(0.65) * smoothstep01(threshold - f32(0.13), threshold + f32(0.01), macro)
			edge_drive := edge_band * edge_gate * min(amount * 2, 1)   // little rust at a small amount
			m := noise_mask
			if edge_drive > m do m = edge_drive
			mask[idx] = m
			tone_n := value_noise_periodic(
				x, y, w, h,
				max(1, cells_x * 2), max(1, cells_y * 2),
				seed_tone
			)
			tn := clamp(
				f32(0.45) +
				(patch - f32(0.5)) * (f32(0.8) + f32(0.4) * rough) +
				(ragged - f32(0.5)) * (f32(0.45) + f32(0.35) * rough) +
				(tone_n - f32(0.5)) * f32(0.35),
				0, 1
			)
			tone[idx] = tn
		}
	}
	if blur_a != nil do delete(blur_a)
	if blur_b != nil do delete(blur_b)
	if streaks > 0 {
		st := make([]f32, need)
		gates := make([]f32, w)
		if st != nil && gates != nil {
			copy(st, mask)
			for x in 0 ..< w {
				g1 := value_noise_periodic(x, 0, w, 1, 37, 1, seed_cols)
				g2 := value_noise_periodic(x, 0, w, 1, 15, 1, seed_cols_b)
				thin := smoothstep01(0.60, 0.74, g1)
				regions := f32(0.35) + f32(0.65) * smoothstep01(0.32, 0.62, g2)
				gates[x] = thin * regions
			}
			decay := math.pow(f32(0.94), f32(1) / max(ratio, f32(0.1)))
			if math.is_nan(decay) || math.is_inf(decay, 0) do decay = 0.94
			decay = clamp(decay, f32(0.5), f32(0.995))
			for _ in 0 ..< 2 {
				for y in 0 ..< h {
					above_y := wrap_index(y - 1, h)
					row := y * w
					up_row := above_y * w
					for x in 0 ..< w {
						idx := row + x
						carry := st[up_row + x] * decay
						v := mask[idx]
						if carry > v do v = carry
						st[idx] = v
					}
				}
			}
			for y in 0 ..< h {
				row := y * w
				for x in 0 ..< w {
					col_gate := gates[x]
					if col_gate <= 0 do continue
					idx := row + x
					drip := st[idx] - mask[idx]
					if drip <= 0 do continue
					yv := value_noise_periodic(x, y, w, h, 37, 9, seed_streak_y)
					gate := col_gate * (f32(0.55) + f32(0.45) * yv)
					s := clamp(gate * streaks * drip * f32(1.2), 0, 1)
					if s > mask[idx] do mask[idx] = s
					if s > 0 {
						tone[idx] = clamp(tone[idx] + f32(0.45) * s + f32(0.08) * streaks, 0, 1)
					}
				}
			}
		}
		if st != nil do delete(st)
		if gates != nil do delete(gates)
	}
	return mask, tone
}

@(private)
build_details_mask :: proc(
	layer: Layer,
	w, h: int,
	ratio: f32,
	seed_base: u64
) -> (mask: []f32, dome: []f32) {
	if w <= 0 || h <= 0 do return nil, nil
	need := w * h
	mask = make([]f32, need)
	if mask == nil do return nil, nil
	for i in 0 ..< need do mask[i] = 0
	ratio_safe := surface_f32(ratio, 0.01, 64, 1)
	size_px := detail_size_px(layer, ratio_safe, w, h)
	seed_det := seed_base ~ u64(0x44455441)
	switch layer.detail_kind {
	case .Rivets:
		dome = make([]f32, need)
		if dome == nil {
			delete(mask)
			return nil, nil
		}
		for i in 0 ..< need do dome[i] = 0
		radius_base := size_px * 0.5
		if radius_base <= 0 do return mask, dome
		spacing_px := detail_spacing_px(layer, ratio_safe, w, h)
		nx := int(math.round(f32(w) / spacing_px))
		ny := int(math.round(f32(h) / spacing_px))
		if nx < 1 do nx = 1
		if ny < 1 do ny = 1
		if nx > w do nx = w
		if ny > h do ny = h
		if nx < 1 do nx = 1
		if ny < 1 do ny = 1
		cell_w := f32(w) / f32(nx)
		cell_h := f32(h) / f32(ny)
		half_diag := f32(0.5) * math.sqrt(f32(w) * f32(w) + f32(h) * f32(h))
		if radius_base * 0.82 >= half_diag + 1 {
			for i in 0 ..< need do mask[i] = 1
			return mask, dome
		}
		seed_rivets := seed_det ~ u64(0x52495645)
		for j in 0 ..< ny {
			for i in 0 ..< nx {
				cell_index := j * nx + i
				rx := detail_rand(seed_rivets, cell_index, 1)
				ry := detail_rand(seed_rivets, cell_index, 2)
				rs := detail_rand(seed_rivets, cell_index, 3)
				jx := (rx - f32(0.5)) * cell_w * f32(0.16)
				jy := (ry - f32(0.5)) * cell_h * f32(0.16)
				cx := (f32(i) + f32(0.5)) * cell_w + jx
				cy := (f32(j) + f32(0.5)) * cell_h + jy
				if j % 2 != 0 do cx += cell_w * f32(0.5)
				rr := radius_base * (f32(0.82) + f32(0.36) * rs)
				if rr > 0 do stamp_disc_dome(mask, dome, w, h, cx, cy, rr)
			}
		}
	case .Scratches:
		count := detail_count_sane(layer.detail_count)
		if size_px <= 0 || count <= 0 do return mask, dome
		half_w := detail_thickness_px(ratio_safe, w, h) * 0.5
		for i in 0 ..< count {
			x0 := detail_rand(seed_det, i, 101) * f32(w)
			y0 := detail_rand(seed_det, i, 102) * f32(h)
			ang := detail_rand(seed_det, i, 103) * SURFACE_TAU
			length := size_px * (0.75 + 0.5 * detail_rand(seed_det, i, 104))
			bend := (detail_rand(seed_det, i, 105) - 0.5) * length * 0.35
			dx := math.cos(ang) * length
			dy := math.sin(ang) * length
			px := -math.sin(ang) * bend
			py := math.cos(ang) * bend
			xm := x0 + dx * 0.5 + px
			ym := y0 + dy * 0.5 + py
			x1 := x0 + dx
			y1 := y0 + dy
			stamp_line(mask, w, h, x0, y0, xm, ym, half_w)
			stamp_line(mask, w, h, xm, ym, x1, y1, half_w)
		}
	case .Cracks:
		count := detail_count_sane(layer.detail_count)
		if size_px <= 0 || count <= 0 do return mask, dome
		half_w := detail_thickness_px(ratio_safe, w, h) * 0.5
		for i in 0 ..< count {
			x := detail_rand(seed_det, i, 201) * f32(w)
			y := detail_rand(seed_det, i, 202) * f32(h)
			ang := detail_rand(seed_det, i, 203) * SURFACE_TAU
			length := size_px * (0.78 + 0.44 * detail_rand(seed_det, i, 204))
			nseg_f := math.round(length / max(f32(1.5), 2.5 * ratio_safe))
			nseg := int(clamp(nseg_f, 2, 8))
			seg_len := length / f32(nseg)
			curx := x
			cury := y
			branch_done := false
			for s in 0 ..< nseg {
				kink := (detail_rand(seed_det, i * 16 + s, 205) - 0.5) * 1.4
				ang += kink
				nextx := curx + math.cos(ang) * seg_len
				nexty := cury + math.sin(ang) * seg_len
				stamp_line(mask, w, h, curx, cury, nextx, nexty, half_w)
				if !branch_done && s == nseg / 2 && nseg >= 2 {
					if detail_rand(seed_det, i, 206) > 0.35 {
						branch_done = true
						b_ang := ang
						sign := f32(1)
						if detail_rand(seed_det, i, 208) < 0.5 do sign = -1
						b_ang += sign * (0.65 + 0.6 * detail_rand(seed_det, i, 207))
						b_len := length * (0.3 + 0.3 * detail_rand(seed_det, i, 209))
						bx := nextx
						by := nexty
						b_segs := 2
						for b in 0 ..< b_segs {
							b_ang += (detail_rand(seed_det, i * 32 + s * 4 + b, 210) - 0.5) * 1.2
							ex := bx + math.cos(b_ang) * (b_len / f32(b_segs))
							ey := by + math.sin(b_ang) * (b_len / f32(b_segs))
							stamp_line(mask, w, h, bx, by, ex, ey, half_w)
							bx = ex
							by = ey
						}
					}
				}
				curx = nextx
				cury = nexty
			}
		}
	case .Panel_Lines:
		if size_px <= 0 do return mask, dome
		spacing_px := detail_spacing_px(layer, ratio_safe, w, h)
		nx := int(math.round(f32(w) / spacing_px))
		ny := int(math.round(f32(h) / spacing_px))
		if nx < 1 do nx = 1
		if ny < 1 do ny = 1
		if nx > w do nx = w
		if ny > h do ny = h
		if nx < 1 do nx = 1
		if ny < 1 do ny = 1
		cell_w := f32(w) / f32(nx)
		cell_h := f32(h) / f32(ny)
		line_w := size_px
		max_lw := min(cell_w, cell_h) * 0.9
		if line_w > max_lw do line_w = max_lw
		if line_w <= 0 do return mask, dome
		half_w := line_w * 0.5
		phase_x := detail_rand(seed_det, 1, 301)
		phase_y := detail_rand(seed_det, 2, 302)
		for y in 0 ..< h {
			gy := (f32(y) + 0.5) / f32(h) * f32(ny) - phase_y
			qy := math.floor(gy + 0.5)
			dy := abs(gy - qy) * cell_h
			my := smoothstep01(half_w + 0.5, half_w - 0.5, dy)
			row := y * w
			for x in 0 ..< w {
				gx := (f32(x) + 0.5) / f32(w) * f32(nx) - phase_x
				qx := math.floor(gx + 0.5)
				dx := abs(gx - qx) * cell_w
				mx := smoothstep01(half_w + 0.5, half_w - 0.5, dx)
				m := my
				if mx > m do m = mx
				if m > 0 do mask[row + x] = m
			}
		}
	}
	return mask, dome
}
