// SPDX-License-Identifier: GPL-2.0-or-later
// The mouse pointers: which one fits what the pointer is over, and their pictures. No SDL here.
package platform

// The pointer's shape says what a click or drag will do here.
Pointer :: enum { Arrow, Crosshair, Open_Hand, Closed_Hand, Text, Busy }

// What the main loop knows about the pointer this frame.
Pointer_State :: struct {
	over_panel:      bool,   // the panel, its buttons, the keys box or a dialog
	over_text:       bool,   // a text or number field that takes typing
	dragging:        bool,   // a drag of the view, a shape, a joint or a handle is under way (not a brush stroke)
	over_draggable:  bool,   // a press here would pick up a shape
	busy:            bool,   // work has run long enough to say so
}

// One place decides the pointer: a drag in hand wins, then long work, then what is under it.
choose_pointer :: proc(p: Pointer_State) -> Pointer {
	switch {
	case p.dragging:       return .Closed_Hand
	case p.busy:           return .Busy
	case p.over_text:      return .Text
	case p.over_panel:     return .Arrow
	case p.over_draggable: return .Open_Hand
	}
	return .Crosshair   // the view: brushes, picking and turning it
}

// Work counts as long once it has run this many seconds.
BUSY_AFTER_SECONDS :: 2.0

// Each pointer is a grid of palette keys, row by row, and its hot spot (column, row).
POINTER_KEYS :: ".Xo*s"   // transparent, outline, fill, accent, shade (light falls from the top left)
POINTER_PALETTE :: [len(POINTER_KEYS)]u32{0x00000000, 0xFF101018, 0xFFFFFFFF, 0xFFF0A020, 0xFFA8B8D8}   // 0xAARRGGBB

Pointer_Image :: struct {
	rows:         []string,
	hot_x, hot_y: int,
}

POINTER_IMAGES := [Pointer]Pointer_Image{
	.Arrow = {hot_x = 0, hot_y = 0, rows = {
		"X..........",
		"XX.........",
		"X*X........",
		"XooX.......",
		"XoooX......",
		"XooooX.....",
		"XoooooX....",
		"XooooooX...",
		"XoooooooX..",
		"XooooooosX.",
		"XoooooXXXX.",
		"XooXoosX...",
		"XoX.XoosX..",
		"XX..XoosX..",
		".....XosX..",
		".....XXX...",
	}},
	.Crosshair = {hot_x = 7, hot_y = 7, rows = {
		"......XXX......",
		"......XoX......",
		"......XoX......",
		"......XoX......",
		"......XsX......",
		"......XXX......",
		"XXXXXX...XXXXXX",
		"XoooosX*XsooooX",
		"XXXXXX...XXXXXX",
		"......XXX......",
		"......XsX......",
		"......XoX......",
		"......XoX......",
		"......XoX......",
		"......XXX......",
	}},
	.Open_Hand = {hot_x = 8, hot_y = 8, rows = {
		".......XX.......",
		"...XX..XoX......",
		"..XooX.XoX.XX...",
		"..XooX.XoX.XoX..",
		"...XoX.XoX.XoX..",
		"...XooXXoXXoX.XX",
		"....XoXooXooXXoX",
		"XX..XoooooooXooX",
		"XoX.XooooooooooX",
		"XooXXoooooooosX.",
		".XooooooooooosX.",
		"..XooooooooossX.",
		"...XoooooooosX..",
		"....XooooooosX..",
		".....XoooooosX..",
		".....XXXXXXXX...",
	}},
	.Closed_Hand = {hot_x = 8, hot_y = 8, rows = {
		"................",
		"................",
		"................",
		"...XX.XX.XX.XX..",
		"..XooXooXooXooX.",
		"..XooXooXooXooX.",
		"..XsoXsoXsoXsoX.",
		".XXoooooooooooX.",
		"XooooooooooooosX",
		"XoooooooooooosX.",
		".XooooooooooosX.",
		"..XooooooooossX.",
		"...XoooooooosX..",
		"....XooooooosX..",
		"....XXXXXXXXX...",
		"................",
	}},
	.Text = {hot_x = 3, hot_y = 8, rows = {
		"XXX.XXX",
		"XooXooX",
		"XXXoXXX",
		"..XoX..",
		"..XoX..",
		"..XoX..",
		"..XoX..",
		".XXoXX.",
		".X*o*X.",
		".XXoXX.",
		"..XoX..",
		"..XoX..",
		"..XsX..",
		"XXXsXXX",
		"XooXooX",
		"XXX.XXX",
	}},
	.Busy = {hot_x = 5, hot_y = 7, rows = {
		"XXXXXXXXXXX",
		"XoooooooosX",
		".XXXXXXXXX.",
		".Xo*****sX.",
		"..Xo***sX..",
		"...Xo*sX...",
		"....X*X....",
		".....X.....",
		"....XoX....",
		"...Xo.sX...",
		"..Xo.*.sX..",
		".Xo*****sX.",
		".XXXXXXXXX.",
		"XoooooooosX",
		"XXXXXXXXXXX",
	}},
}

// The colour of one grid key; ok is false for a key that is not in the palette.
pointer_color :: proc(key: u8) -> (argb: u32, ok: bool) {
	palette := POINTER_PALETTE
	for k, i in transmute([]u8)string(POINTER_KEYS) do if k == key do return palette[i], true
	return 0, false
}

// The picture blown up by a whole number, scale, into out (w*scale by h*scale, 0xAARRGGBB).
pointer_pixels :: proc(img: Pointer_Image, scale: int, out: []u32) {
	w := len(img.rows[0]) * scale
	for row, y in img.rows do for x in 0 ..< len(row) {
		argb, _ := pointer_color(row[x])
		for dy in 0 ..< scale do for dx in 0 ..< scale do out[(y * scale + dy) * w + x * scale + dx] = argb
	}
}
