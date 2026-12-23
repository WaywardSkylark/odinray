// SPDX-License-Identifier: GPL-2.0-or-later
package ui

import "core:strings"

// Keep scene colours, paint swatches and material icons independent of the chrome.
Look :: struct {
	name, key: string,
	ink, muted, paper, wall, cap, bar, face, selected, hover, tint: u32,
	bevel, gap: int,
	motif: enum { Confetti, Grid, Stars, Stitch },
	finish: enum { Candy, Bands, Rim, Plain },
	title: enum { Banner, Label, Inset, Stamp },
}

LOOKS := [?]Look{
	{"Pop", "pop", 0x181038, 0x343051, 0xfff9db, 0x74ded5, 0x543193, 0x25336a, 0xffdc59, 0xff9960, 0xe8ff72, 0xff732d, 2, 3, .Confetti, .Candy, .Banner},
	{"Plotter", "plotter", 0x102b34, 0x27505a, 0xf1fffb, 0xbce5df, 0x164e61, 0x103444, 0xc8f6fc, 0xbef669, 0xf6ffa8, 0x24b5aa, 1, 2, .Grid, .Bands, .Label},
	{"Comet", "comet", 0x17102e, 0x3a285a, 0xf1efff, 0xb8b7fc, 0x42276e, 0x191638, 0xe8ceff, 0xff92c2, 0xffeeb4, 0xec5295, 2, 4, .Stars, .Rim, .Inset},
	{"Picnic", "picnic", 0x321c17, 0x59352a, 0xfff7e3, 0xffda9b, 0x88352b, 0x51332b, 0xffecbb, 0x85dfb2, 0xfff99b, 0xe85b32, 1, 5, .Stitch, .Plain, .Stamp},
}

look_names :: proc "contextless" (keys: bool) -> (names: [len(LOOKS)]string) {
	for l, i in LOOKS do names[i] = l.key if keys else l.name
	return
}
PALETTE_NAMES := look_names(false)
PALETTE_KEYS := look_names(true)

look_colors :: proc "contextless" (l: Look) -> Colors {
	return {
		background = l.wall, border = l.ink, text = l.ink, dim = l.muted, hover = l.hover,
		pressed = l.selected, accent = l.selected, bevel_light = 0xffffff, bevel_dark = l.bar,
		title = l.cap, title_left = l.cap, title_right = l.bar, title_text = l.paper,
		button = l.face, field = l.paper, key = l.ink, editing = 0xffffff,
	}
}

COLORS := look_colors(LOOKS[0])

palette_index :: proc(key: string) -> int {
	if strings.equal_fold(key, "sky") || strings.equal_fold(key, "mint") do return 0
	for l, i in LOOKS do if strings.equal_fold(l.key, key) do return i
	return -1
}

set_palette :: proc(index: int) {
	if index >= 0 && index < len(LOOKS) do COLORS = look_colors(LOOKS[index])
}

current_palette :: proc() -> int {
	for l, i in LOOKS do if COLORS == look_colors(l) do return i
	return 0
}

current_look :: proc() -> Look { return LOOKS[current_palette()] }

// A small repeating pattern only on exposed rails. No extra framebuffer or texture.
backdrop :: proc(c: ^Context, area: Rect) {
	l := current_look()
	r := intersect(viewport(c), area)
	fill_at(c, r, r.x, r.y, r.w, r.h, l.bar)
	for y := r.y; y < r.y+r.h; y += 8 {
		for x := r.x; x < r.x+r.w; x += 8 {
			switch l.motif {
			case .Confetti:
				if (x/8+3*y/8)%5 == 0 do fill_at(c,r,x,y,3,2,l.selected)
				if (x/8+2*y/8)%11 == 0 do fill_at(c,r,x+4,y+4,2,2,l.wall)
			case .Grid:
				fill_at(c,r,x,y,1,8,l.cap)
				fill_at(c,r,x,y,8,1,l.cap)
			case .Stars:
				if (3*x/8+5*y/8)%13 == 0 {
					fill_at(c,r,x,y+1,3,1,l.wall)
					fill_at(c,r,x+1,y,1,3,l.wall)
				}
			case .Stitch:
				fill_at(c,r,x,y,4,4,l.cap)
				fill_at(c,r,x+4,y+4,4,4,l.cap)
			}
		}
	}
}

face_finish :: proc(c: ^Context, clip, r: Rect, face: u32) {
	if r.h < 13 || r.w < 20 || (face != COLORS.button && face != COLORS.accent && face != COLORS.hover) do return
	l := current_look()
	switch l.finish {
	case .Candy:
		fill_at(c,clip,r.x+3,r.y+2,r.w-6,1,l.paper)
	case .Bands:
		for i in 0..<4 do fill_at(c,clip,r.x+r.w-4+i,r.y+i,4-i,1,l.ink)
	case .Rim:
		draw_border(c,clip,{r.x+2,r.y+2,r.w-4,r.h-4},l.paper)
		for i in 0..<3 {
			for y in ([2]int{r.y+i,r.y+r.h-i-1}) {
				fill_at(c,clip,r.x,y,3-i,1,l.ink)
				fill_at(c,clip,r.x+r.w-3+i,y,3-i,1,l.ink)
			}
		}
	case .Plain:
		fill_at(c,clip,r.x+1,r.y+r.h-2,r.w-2,1,l.wall)
	}
}

title_edge :: proc(c: ^Context, clip, r: Rect) {
	l := current_look()
	y := r.y+r.h-1
	switch l.title {
	case .Banner:
		for x := 0; x < r.w; x += 16 do fill_at(c,clip,r.x+x,y,min(16,r.w-x),1,l.face if x%32==0 else l.selected)
	case .Label:
		fill_at(c,clip,r.x,y,r.w,1,l.selected)
	case .Inset:
		draw_border(c,clip,r,l.wall)
	case .Stamp:
		for x := 0; x < r.w; x += 5 do fill_at(c,clip,r.x+x,y,min(3,r.w-x),1,l.paper)
	}
}
