// SPDX-License-Identifier: GPL-2.0-or-later
// How big Render! makes the picture: the view's own size, a multiple of it, or a fixed size.
// A bigger picture is traced and saved whole; the window shows it shrunk to fit.
package main

Render_Size :: enum { View, View_2x, View_4x, HD, Full_HD, UHD }

// The list's rows, in the enum's order.
RENDER_SIZE_NAMES :: [len(Render_Size)]string{"Same as view", "2x the view", "4x the view", "1280 x 720", "1920 x 1080", "3840 x 2160"}

// The most pixels a render may have: a 3840 x 2160 picture. The tracer keeps about 60 bytes for
// each pixel, so this is near half a gigabyte.
RENDER_MAX_PIXELS :: 3840 * 2160

ID_RENDER_SIZE :: 615

render_size: Render_Size   // chosen in the Sky tab's tray; this session only

// The picture's size for a choice, in a w x h view. A multiple too big for RENDER_MAX_PIXELS
// falls back to the next smaller one.
render_size_pixels :: proc(choice: Render_Size, w, h: int) -> (rw, rh: int) {
	switch choice {
	case .HD:      return 1280, 720
	case .Full_HD: return 1920, 1080
	case .UHD:     return 3840, 2160
	case .View_4x: if w * 4 * h * 4 <= RENDER_MAX_PIXELS do return w * 4, h * 4
	               fallthrough
	case .View_2x: if w * 2 * h * 2 <= RENDER_MAX_PIXELS do return w * 2, h * 2
	case .View:
	}
	return w, h
}

// The largest sw:sh rectangle inside dw x dh, centred.
fit_rect :: proc(sw, sh, dw, dh: int) -> (x, y, w, h: int) {
	if sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 do return
	if sw * dh >= sh * dw {   // the picture is wider than the window: bars above and below
		w, h = dw, max(1, dw * sh / sw)
	} else {
		w, h = max(1, dh * sw / sh), dh
	}
	return (dw - w) / 2, (dh - h) / 2, w, h
}

// Draw the sw x sh picture into the dw x dh one, shrunk to fit with black bars around it.
// Each pixel is the average of the block it covers, so a big render looks smooth small.
fit_picture :: proc(src: []u32, sw, sh: int, dst: []u32, dw, dh: int) {
	if len(src) < sw * sh || len(dst) < dw * dh do return
	fx, fy, fw, fh := fit_rect(sw, sh, dw, dh)
	for &p in dst[:dw * dh] do p = 0
	for y in 0 ..< fh {
		y0 := y * sh / fh
		y1 := max((y + 1) * sh / fh, y0 + 1)
		for x in 0 ..< fw {
			x0 := x * sw / fw
			x1 := max((x + 1) * sw / fw, x0 + 1)
			r, g, b: u32
			for sy in y0 ..< y1 {
				for p in src[sy * sw + x0:sy * sw + x1] {
					r += (p >> 16) & 0xff
					g += (p >> 8) & 0xff
					b += p & 0xff
				}
			}
			n := u32((y1 - y0) * (x1 - x0))
			dst[(fy + y) * dw + fx + x] = (r / n) << 16 | (g / n) << 8 | (b / n)
		}
	}
}
