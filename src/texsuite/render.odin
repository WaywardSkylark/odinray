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
