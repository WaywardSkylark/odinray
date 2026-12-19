// SPDX-License-Identifier: GPL-2.0-or-later
// The cartoon outline: a dark line wherever the thing under a pixel changes. The working view
// and the raytracer both call this on their finished picture, so their lines follow one rule.
package scene

OUTLINE_COLOR :: u32(0x00181818)

// The line's width in a picture h pixels high: one pixel in the 360-high view, wider in a
// bigger render so it looks the same when that is shrunk to fit.
outline_width :: proc(h: int) -> int { return max(1, (h + 180) / 360) }

// Darken the pixels of the w x h picture that sit just left of or above a change of id. ids is
// an iw x ih picture of node ids (0 for sky), stretched over the colour picture when smaller.
draw_outline :: proc(color: []u32, w, h: int, ids: []u32, iw, ih: int) {
	if w <= 0 || h <= 0 || iw <= 0 || ih <= 0 || len(color) < w * h || len(ids) < iw * ih do return
	t := outline_width(h)
	for y in 0 ..< h {
		row := (y * ih / h) * iw
		below := (min(y + t, h - 1) * ih / h) * iw
		for x in 0 ..< w {
			ix := x * iw / w
			id := ids[row + ix]
			if ids[row + min(x + t, w - 1) * iw / w] != id || ids[below + ix] != id do color[y * w + x] = OUTLINE_COLOR
		}
	}
}
