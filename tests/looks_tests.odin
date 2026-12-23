// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:testing"
import app "src:."
import "src:ui"

@(test)
look_contrast :: proc(t: ^testing.T) {
	luminance :: proc(rgb: u32) -> f64 {
		channel :: proc(x: u32) -> f64 {
			v := f64(x & 255)/255
			if v <= 0.04045 do return v/12.92
			return math.pow((v+0.055)/1.055,2.4)
		}
		return 0.2126*channel(rgb>>16) + 0.7152*channel(rgb>>8) + 0.0722*channel(rgb)
	}
	check :: proc(t: ^testing.T, name: string, fg,bg: u32) {
		a,b := luminance(fg), luminance(bg)
		ratio := (max(a,b)+0.05)/(min(a,b)+0.05)
		testing.expectf(t,ratio >= 4.5,"%s: %x on %x has contrast %v",name,fg,bg,ratio)
	}
	for l,i in ui.LOOKS {
		c := ui.look_colors(l)
		testing.expect_value(t,ui.palette_index(l.key),i)
		testing.expect_value(t,ui.PALETTE_NAMES[i],l.name)
		// Menu items, disabled rows, hover, pressed, warning bubble and edit fields.
		for bg in ([7]u32{c.field,c.background,c.button,c.editing,c.hover,c.accent,c.pressed}) {
			check(t,l.name,c.text,bg)
			check(t,l.name,c.dim,bg)
		}
		check(t,l.name,c.key,c.background)
		for bg in ([2]u32{c.title_left,c.title_right}) {
			check(t,l.name,c.title_text,bg)
			check(t,l.name,c.hover,bg)
			check(t,l.name,app.TRIANGLE_WARNING_COLOR,bg)
		}
	}
}
