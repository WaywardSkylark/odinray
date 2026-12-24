// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:math"

wrap_index :: proc(v, n: int) -> int {
	if n <= 0 do return 0
	r := v % n
	if r < 0 do r += n
	return r
}

@(private)
paint_ensure :: proc(layer: ^Layer, width, height: int) -> bool {
	if layer == nil || layer.kind != .Paint do return false
	if width <= 0 || height <= 0 do return false
	need := width * height * 4
	if len(layer.pixels) < need {
		if layer.pixels != nil {
			delete(layer.pixels)
		}
		layer.pixels = make([]u8, need)
	}
	return true
}

brush_stamp :: proc(layer: ^Layer, width, height, x, y, size: int, colour: [3]u8, erase := false) {
	if !paint_ensure(layer, width, height) do return
	s := clamp(size, 1, 32)
	half := s / 2
	value: [4]u8
	if erase {
		value = {0, 0, 0, 0}
	} else {
		value = {colour[0], colour[1], colour[2], 255}
	}
	for dy := -half; dy <= s - 1 - half; dy += 1 {
		py := wrap_index(y + dy, height)
		for dx := -half; dx <= s - 1 - half; dx += 1 {
			px := wrap_index(x + dx, width)
			i := (py * width + px) * 4
			layer.pixels[i] = value[0]
			layer.pixels[i + 1] = value[1]
			layer.pixels[i + 2] = value[2]
			layer.pixels[i + 3] = value[3]
		}
	}
}

brush_line :: proc(layer: ^Layer, width, height, x0, y0, x1, y1, size: int, colour: [3]u8, erase := false) {
	if layer == nil || layer.kind != .Paint do return
	if width <= 0 || height <= 0 do return
	raw_dx := wrap_index(x1 - x0, width)
	dx := raw_dx
	if dx > width / 2 do dx -= width
	raw_dy := wrap_index(y1 - y0, height)
	dy := raw_dy
	if dy > height / 2 do dy -= height
	steps := max(abs(dx), abs(dy))
	if steps == 0 {
		brush_stamp(layer, width, height, x0, y0, size, colour, erase)
		return
	}
	for step in 0 ..= steps {
		t := f32(step) / f32(steps)
		px := x0 + int(math.round(f32(dx) * t))
		py := y0 + int(math.round(f32(dy) * t))
		brush_stamp(layer, width, height, px, py, size, colour, erase)
	}
}

flood_fill :: proc(layer: ^Layer, width, height, x, y: int, colour: [3]u8) -> int {
	if !paint_ensure(layer, width, height) do return 0
	start_x := wrap_index(x, width)
	start_y := wrap_index(y, height)
	start := start_y * width + start_x
	start_i := start * 4
	was: [4]u8 = {
		layer.pixels[start_i],
		layer.pixels[start_i + 1],
		layer.pixels[start_i + 2],
		layer.pixels[start_i + 3],
	}
	want: [4]u8 = {colour[0], colour[1], colour[2], 255}
	if was == want do return 0
	seen := make([]bool, width * height)
	defer delete(seen)
	todo := make([dynamic]int, 0, width * height)
	defer delete(todo)
	seen[start] = true
	append(&todo, start)
	changed := 0
	for len(todo) > 0 {
		p := pop(&todo)
		px := p % width
		py := p / width
		i := p * 4
		layer.pixels[i] = want[0]
		layer.pixels[i + 1] = want[1]
		layer.pixels[i + 2] = want[2]
		layer.pixels[i + 3] = want[3]
		changed += 1
		for d in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			nx := wrap_index(px + d[0], width)
			ny := wrap_index(py + d[1], height)
			ni := ny * width + nx
			if seen[ni] do continue
			j := ni * 4
			here: [4]u8 = {
				layer.pixels[j],
				layer.pixels[j + 1],
				layer.pixels[j + 2],
				layer.pixels[j + 3],
			}
			if here != was do continue
			seen[ni] = true
			append(&todo, ni)
		}
	}
	return changed
}

pick_colour :: proc(pixels: []u8, width, height, x, y: int) -> (colour: [3]u8, ok: bool) {
	if width <= 0 || height <= 0 do return [3]u8{}, false
	if len(pixels) < width * height * 4 do return [3]u8{}, false
	px := wrap_index(x, width)
	py := wrap_index(y, height)
	i := (py * width + px) * 4
	return [3]u8{pixels[i], pixels[i + 1], pixels[i + 2]}, true
}
