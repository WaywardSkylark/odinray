// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the mouse pointers: which one is chosen, and that their pictures are sound.
// No cursor is made here.
package tests

import "core:testing"
import "src:platform"

@(test)
pointer_fits_the_situation :: proc(t: ^testing.T) {
	Case :: struct { state: platform.Pointer_State, want: platform.Pointer }
	cases := []Case{
		{{}, .Crosshair},                                           // the view
		{{over_panel = true}, .Arrow},                              // panel and buttons
		{{over_panel = true, over_text = true}, .Text},             // a text or number field
		{{over_draggable = true}, .Open_Hand},                      // a shape that can be picked up
		{{dragging = true}, .Closed_Hand},                          // turning the view or moving a shape
		{{dragging = true, over_draggable = true}, .Closed_Hand},
		{{dragging = true, over_panel = true}, .Closed_Hand},       // a view drag that crosses the panel
		{{busy = true}, .Busy},                                     // long work, over the view
		{{busy = true, over_panel = true, over_text = true}, .Busy},
		{{busy = true, dragging = true}, .Closed_Hand},             // the drag in hand still shows
	}
	for c in cases {
		got := platform.choose_pointer(c.state)
		testing.expectf(t, got == c.want, "%v: got %v, want %v", c.state, got, c.want)
	}
}

@(test)
pointer_images_are_sound :: proc(t: ^testing.T) {
	for img, p in platform.POINTER_IMAGES {
		testing.expectf(t, len(img.rows) > 0 && len(img.rows[0]) > 0, "%v: empty picture", p)
		if len(img.rows) == 0 do continue
		w := len(img.rows[0])
		hot_inside := img.hot_x >= 0 && img.hot_x < w && img.hot_y >= 0 && img.hot_y < len(img.rows)
		testing.expectf(t, hot_inside, "%v: hot spot %d,%d outside %dx%d", p, img.hot_x, img.hot_y, w, len(img.rows))
		for row, y in img.rows {
			testing.expectf(t, len(row) == w, "%v: row %d is %d wide, not %d", p, y, len(row), w)
			for x in 0 ..< len(row) {
				_, ok := platform.pointer_color(row[x])
				testing.expectf(t, ok, "%v: %q at %d,%d is not in the palette", p, row[x], x, y)
			}
		}
		// The hot spot is on something drawn, so the click lands where the picture says.
		if !hot_inside || img.hot_x >= len(img.rows[img.hot_y]) do continue
		hot, _ := platform.pointer_color(img.rows[img.hot_y][img.hot_x])
		testing.expectf(t, hot >> 24 != 0, "%v: the hot spot is on a clear pixel", p)
	}
}

@(test)
pointer_pixels_scale_up :: proc(t: ^testing.T) {
	img := platform.POINTER_IMAGES[.Arrow]
	w, h := len(img.rows[0]), len(img.rows)
	out := make([]u32, w * h * 4)
	defer delete(out)
	platform.pointer_pixels(img, 2, out)
	outline, _ := platform.pointer_color('X')
	clear_px, _ := platform.pointer_color('.')
	testing.expect_value(t, out[0], outline)          // the tip, as a 2x2 block
	testing.expect_value(t, out[1], outline)
	testing.expect_value(t, out[2 * w], outline)
	testing.expect_value(t, out[2 * w + 1], outline)
	testing.expect_value(t, out[2], clear_px)          // the next pixel along the first row
}
