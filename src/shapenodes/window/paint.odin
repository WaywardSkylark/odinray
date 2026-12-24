// SPDX-License-Identifier: GPL-2.0-or-later
// The colours the program's look has no name for: wires, errors and the sheet the nodes lie on.
package shapewindow

import "core:math"
import "src:shapenodes"
import "src:ui"

Paint :: struct {
	canvas, dot, shadow, halo, rim: u32,   // rim: the thin ring round a port
	error_bg, error_border:         u32,
	error_text, error_on_panel:     u32,   // in a node's error box; on a panel
	good, bad:                      u32,   // while a wire is dragged: it fits there, or not
	port:                           [shapenodes.Type]u32,
	port_on_panel:                  [shapenodes.Type]u32,   // on a panel's background, for the list of wire colours
}

READABLE :: 4.5   // contrast for text and thin lines

look_paint :: proc(c: ui.Colors) -> (p: Paint) {
	p.canvas = c.bevel_dark
	p.dot = blend(p.canvas, 0xffffff, 0.22)
	p.shadow = blend(p.canvas, 0, 0.5)
	p.halo = blend(p.canvas, c.accent, 0.5)
	p.rim = c.border
	p.error_bg = blend(c.field, 0xe03030, 0.10)
	p.error_border = readable(0xe03030, p.error_bg, 3)
	p.error_text = readable(0xb01818, p.error_bg, READABLE)
	p.error_on_panel = readable(0xb01818, c.background, READABLE)
	p.good = readable(0x4ade80, p.canvas, READABLE)
	p.bad = readable(0xff6b5e, p.canvas, READABLE)
	hues := [shapenodes.Type]u32{.Number = 0x6ea0ff, .Boolean = 0xffb02e, .Shape = 0x4fe0a0, .Any = 0xc4c8d4}
	for hue, t in hues {
		p.port[t] = readable(hue, p.canvas, READABLE)
		p.port_on_panel[t] = readable(hue, c.background, 3)
	}
	return
}

// b over a: 0 is a, 1 is b.
blend :: proc(a, b: u32, t: f64) -> (out: u32) {
	for shift := uint(0); shift <= 16; shift += 8 {
		from, to := f64((a >> shift) & 0xff), f64((b >> shift) & 0xff)
		out |= u32(math.round(from + (to - from) * t)) << shift
	}
	return
}

// The colour, made lighter or darker only as far as it takes to stand out from what is under it.
readable :: proc(color, under: u32, ratio: f64) -> u32 {
	end := u32(0xffffff) if contrast(0xffffff, under) > contrast(0, under) else 0
	for step in 0 ..= 20 {
		out := blend(color, end, f64(step) / 20)
		if contrast(out, under) >= ratio do return out
	}
	return end
}

// The contrast ratio of the web's accessibility rules, 1 to 21.
contrast :: proc(a, b: u32) -> f64 {
	light :: proc(rgb: u32) -> f64 {
		linear :: proc(v: u32) -> f64 {
			s := f64(v & 0xff) / 255
			return s / 12.92 if s <= 0.04045 else math.pow((s + 0.055) / 1.055, 2.4)
		}
		return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
	}
	la, lb := light(a), light(b)
	return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}
