// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:math"
import "core:slice"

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

// The blurs work on whole numbers from 0 to EDGE_STEPS, which a f32 adds up exactly: a change then
// reaches no further than the blur does, where rounding would carry on along the picture.
@(private)
EDGE_STEPS :: 4096

@(private)
whole_part :: #force_inline proc "contextless" (v: f32) -> f32 {
	return f32(i32(v + 0.5))
}

// A box blur along the rows marked in rows. Marks the columns where the result came out different.
@(private)
box_blur_rows :: proc(src, dst: []f32, w, h, r: int, rows, columns: []bool) {
	inv := f32(1) / f32(2 * r + 1)
	for y in 0 ..< h {
		if !rows[y] do continue
		from, to := src[y * w:][:w], dst[y * w:][:w]
		sum := f32(0)
		for k in -r ..= r do sum += from[wrap_index(k, w)]
		add, drop := wrap_index(r, w), wrap_index(-r - 1, w)
		for x in 0 ..< w {
			if x > 0 do sum += from[add] - from[drop]
			if v := whole_part(sum * inv); v != to[x] do to[x], columns[x] = v, true
			add = add + 1 if add + 1 < w else 0
			drop = drop + 1 if drop + 1 < w else 0
		}
	}
}

// The same down the columns, from the first marked one to the last, side by side. Marks the rows.
@(private)
box_blur_columns :: proc(src, dst: []f32, w, h, r: int, columns, rows: []bool) -> (first, last: int) {
	first, last = w, -1
	for c, x in columns do if c do first, last = min(first, x), x
	if last < 0 do return
	n := last - first + 1
	inv := f32(1) / f32(2 * r + 1)
	sums := make([]f32, n)
	defer delete(sums)
	for k in -r ..= r {
		row := src[wrap_index(k, h) * w + first:][:n]
		for v, x in row do sums[x] += v
	}
	for y in 0 ..< h {
		to := dst[y * w + first:][:n]
		if y > 0 {
			add, drop := src[wrap_index(y + r, h) * w + first:][:n], src[wrap_index(y - r - 1, h) * w + first:][:n]
			#no_bounds_check for x in 0 ..< n do sums[x] += add[x] - drop[x]
		}
		differs := false
		#no_bounds_check for x in 0 ..< n {
			v := whole_part(sums[x] * inv)
			differs |= v != to[x]
			to[x] = v
		}
		if differs do rows[y] = true
	}
	return
}

// Rust where noise puts it, and along the edges in the picture under it, with streaks running down.
// noise, gate and tone_start only come from the settings; the rest follows the picture.
@(private)
Rust_Maps :: struct {
	noise, gate, tone_start: []f32,
	streak:                  []f32, // noise along the streaks, -1 where it is not made yet
	edge, start:             []f32, // start: the rust before the streaks
	blurs:                   [4][]f32, // the edges after each of the four blurs
	mask, tone:              []f32, // what the layer draws with
	column_gate:             []f32,
	rows:                    int,   // rows of the first three made so far
	made, stale:             bool,  // stale: the picture under it changed
}

@(private)
rust_destroy :: proc(m: ^Rust_Maps) {
	for a in ([]([]f32){m.noise, m.gate, m.tone_start, m.streak, m.edge, m.start, m.mask, m.tone, m.column_gate}) do delete(a)
	for a in m.blurs do delete(a)
	m^ = {}
}

@(private)
rust_prepare :: proc(r: ^Renderer, l: ^Layer_Cache, below: []u8, stop: Deadline) -> bool {
	w, h, need := r.w, r.h, r.w * r.h
	m, layer, ratio, seed_base := &l.rust, &l.key, l.draw.ratio, l.draw.seed
	if m.noise == nil {
		for a in ([]^[]f32{&m.noise, &m.gate, &m.tone_start, &m.streak, &m.edge, &m.start, &m.mask, &m.tone}) do a^ = make([]f32, need)
		for &a in m.blurs do a = make([]f32, need)
		slice.fill(m.streak, -1)
		m.column_gate = make([]f32, w)
	}
	amount := surface_f32(layer.corrosion_amount, 0, 1, 0)
	size := surface_f32(layer.corrosion_size, 1, 16, 4)
	rough := surface_f32(layer.corrosion_roughness, 0, 1, 0.5)
	streaks := surface_f32(layer.corrosion_streaks, 0, 1, 0.4)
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
	for ; m.rows < h; m.rows += 1 {
		if late(stop) do return false
		y := m.rows
		for x in 0 ..< w {
			idx := y * w + x
			macro := fractal_noise(x, y, w, h, cells_x, cells_y, octaves, seed_patch)
			ragged := value_noise_periodic(
				x, y, w, h,
				max(1, cells_x * 4), max(1, cells_y * 4),
				seed_ragged
			)
			patch := clamp(macro + (ragged - f32(0.5)) * (f32(0.22) + f32(0.5) * rough), 0, 1)
			m.noise[idx] = smoothstep01(threshold - soft, threshold + soft, patch)
			m.gate[idx] = f32(0.35) + f32(0.65) * smoothstep01(threshold - f32(0.13), threshold + f32(0.01), macro)
			tone_n := value_noise_periodic(
				x, y, w, h,
				max(1, cells_x * 2), max(1, cells_y * 2),
				seed_tone
			)
			m.tone_start[idx] = clamp(
				f32(0.45) +
				(patch - f32(0.5)) * (f32(0.8) + f32(0.4) * rough) +
				(ragged - f32(0.5)) * (f32(0.45) + f32(0.35) * rough) +
				(tone_n - f32(0.5)) * f32(0.35),
				0, 1
			)
		}
	}
	if m.made && !m.stale do return true
	if !m.made && streaks > 0 {
		for x in 0 ..< w {
			g1 := value_noise_periodic(x, 0, w, 1, 37, 1, seed_cols)
			g2 := value_noise_periodic(x, 0, w, 1, 15, 1, seed_cols_b)
			thin := smoothstep01(0.60, 0.74, g1)
			regions := f32(0.35) + f32(0.65) * smoothstep01(0.32, 0.62, g2)
			m.column_gate[x] = thin * regions
		}
	}

	// Edges of the picture under it, where that changed and a pixel around it, and what they blur to.
	rows, columns: [3][]bool
	for i in 0 ..< 3 do rows[i], columns[i] = make([]bool, h), make([]bool, w)
	defer for i in 0 ..< 3 {
		delete(rows[i])
		delete(columns[i])
	}
	for dirty, tile in l.dirty {
		if !dirty do continue
		x0, y0, x1, y1 := tile_rect(tile, w, h)
		for yy in y0 - 1 ..= y1 do for xx in x0 - 1 ..= x1 {
			x, y := wrap_index(xx, w), wrap_index(yy, h)
			edge := rust_edge(below, w, h, x, y)
			if edge != m.edge[y * w + x] do m.edge[y * w + x], rows[0][y] = edge, true
		}
	}
	blur_r := clamp(int(math.round(ratio)), 1, max(w, h))
	box_blur_rows(m.edge, m.blurs[0], w, h, blur_r, rows[0], columns[0])
	box_blur_columns(m.blurs[0], m.blurs[1], w, h, blur_r, columns[0], rows[1])
	box_blur_rows(m.blurs[1], m.blurs[2], w, h, blur_r, rows[1], columns[1])
	first, last := box_blur_columns(m.blurs[2], m.blurs[3], w, h, blur_r, columns[1], rows[2])
	if !m.made do first, last = 0, w - 1
	blurred := m.blurs[3]
	band_gain := f32(2 * blur_r + 1) * f32(0.5) / EDGE_STEPS

	streaked := columns[2]   // the columns whose streaks have to run again
	for y in 0 ..< h {
		if m.made && !rows[2][y] do continue
		for x in first ..= last {
			idx := y * w + x
			raw_band := clamp(blurred[idx] * band_gain, 0, 1)
			edge_band := smoothstep01(f32(0.20), f32(0.85), raw_band)
			edge_drive := edge_band * m.gate[idx] * min(amount * 2, 1)   // little rust at a small amount
			v := max(m.noise[idx], edge_drive)
			if m.made && v == m.start[idx] do continue
			m.start[idx] = v
			if m.column_gate[x] > 0 {
				streaked[x] = true
				continue
			}
			m.mask[idx], m.tone[idx] = v, m.tone_start[idx]
			mark(l.dirty, &l.dirty_count, y / TILE * r.across + x / TILE)
		}
	}

	decay := math.pow(f32(0.94), f32(1) / max(ratio, f32(0.1)))
	if math.is_nan(decay) || math.is_inf(decay, 0) do decay = 0.94
	decay = clamp(decay, f32(0.5), f32(0.995))
	// Down the picture twice, so that a streak goes on across the seam; the second time counts.
	Streak :: struct {
		x:   int,
		run: f32,
	}
	running := make([dynamic]Streak, 0, w)
	defer delete(running)
	for on, x in streaked do if on do append(&running, Streak{x, m.start[(h - 1) * w + x]})
	for pass in 0 ..< 2 do for y in 0 ..< h do for &streak in running {
		x := streak.x
		idx := y * w + x
		mask, tone := m.start[idx], m.tone_start[idx]
		streak.run = max(mask, streak.run * decay)
		if pass == 0 do continue
		if drip := streak.run - mask; drip > 0 {
			if m.streak[idx] < 0 do m.streak[idx] = value_noise_periodic(x, y, w, h, 37, 9, seed_streak_y)
			gate := m.column_gate[x] * (f32(0.55) + f32(0.45) * m.streak[idx])
			s := clamp(gate * streaks * drip * f32(1.2), 0, 1)
			if s > mask do mask = s
			if s > 0 do tone = clamp(tone + f32(0.45) * s + f32(0.08) * streaks, 0, 1)
		}
		if m.made && mask == m.mask[idx] && tone == m.tone[idx] do continue
		m.mask[idx], m.tone[idx] = mask, tone
		mark(l.dirty, &l.dirty_count, y / TILE * r.across + x / TILE)
	}
	m.made, m.stale = true, false
	return true
}

@(private)
rust_edge :: proc(below: []u8, w, h, x, y: int) -> f32 {
	if below == nil do return 0
	at := below[(y * w + x) * 4:][:3]
	edge := f32(0)
	for n in ([4][2]int{{x + 1, y}, {x - 1, y}, {x, y + 1}, {x, y - 1}}) {
		by := below[(wrap_index(n[1], h) * w + wrap_index(n[0], w)) * 4:][:3]
		for c in 0 ..< 3 do edge = max(edge, abs(f32(at[c]) - f32(by[c])) * f32(1.0 / 255.0))
	}
	return whole_part(smoothstep01(0.035, 0.22, edge) * EDGE_STEPS)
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
