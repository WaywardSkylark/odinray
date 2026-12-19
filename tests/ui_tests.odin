// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the bitmap text: ./build.sh test
package tests

import "core:math"
import "core:testing"
import "src:ui"

@(private = "file") GUARD      :: 0xDEADBEEF   // not a valid 0x00RRGGBB pixel, so a stray write of any colour shows
@(private = "file") GUARD_ROWS :: 32

// A w by h canvas with guard rows before and after it in the same allocation.
@(private = "file")
canvas_make :: proc(w, h: int) -> (all: []u32, canvas: []u32) {
	all = make([]u32, w * (h + 2 * GUARD_ROWS))
	for &p in all do p = GUARD
	canvas = all[w * GUARD_ROWS:][:w * h]
	for &p in canvas do p = 0
	return
}

@(private = "file")
guards_intact :: proc(all: []u32, w, h: int) -> bool {
	for p in all[:w * GUARD_ROWS] do if p != GUARD do return false
	for p in all[w * (GUARD_ROWS + h):] do if p != GUARD do return false
	return true
}

// One character's cell as drawn, to compare glyphs without reaching into the font table.
@(private = "file")
glyph :: proc(c: u8) -> (cell: [ui.GLYPH_W * ui.GLYPH_H]u32, lit: int) {
	s := [1]u8{c}
	ui.draw_text(cell[:], ui.GLYPH_W, ui.GLYPH_H, 0, 0, string(s[:]), 1)
	for p in cell do lit += int(p)
	return
}

@(test)
text_inside_stays_in_its_rectangle :: proc(t: ^testing.T) {
	W :: 64
	H :: 32
	X :: 7
	Y :: 5
	all, c := canvas_make(W, H)
	defer delete(all)
	ui.draw_text(c, W, H, X, Y, "Fps: 60", 0xFFFFFF)
	tw := ui.text_width("Fps: 60")
	lit, stray := 0, 0
	for p, i in c {
		if p == 0 do continue
		px, py := i % W, i / W
		if px >= X && px < X + tw && py >= Y && py < Y + ui.GLYPH_H {
			lit += 1
		} else {
			stray += 1
		}
	}
	testing.expect(t, lit > 0, "text draws something")
	testing.expect(t, stray == 0, "text draws nothing outside its rectangle")
	testing.expect(t, guards_intact(all, W, H), "guard rows untouched")
}

@(test)
text_off_the_edges_is_clipped :: proc(t: ^testing.T) {
	W :: 40
	H :: 20
	all, c := canvas_make(W, H)
	defer delete(all)
	at := [?][3]int{   // x, y, scale
		{-9, -5, 1}, {-1000, -1000, 1}, {W - 4, 3, 1}, {W + 50, 3, 1}, {3, H - 3, 1}, {3, H + 50, 1},
		{-7, -11, 3}, {W - 10, H - 10, 3}, {W - 1, -20, 3}, {-17, H - 1, 3}, {0, 0, 40},
	}
	for a in at {
		ui.draw_text(c, W, H, a.x, a.y, "Clipped text, wider than the buffer!", 0xFFFFFF, a.z)
		ui.fill_rect(c, W, H, a.x, a.y, 500, 500, 0x102030)
		ui.fill_rect(c, W, H, a.x - 600, a.y - 600, 601, 601, 0x102030)
	}
	testing.expect(t, guards_intact(all, W, H), "nothing is written outside the buffer")
}

@(test)
text_width_counts_cells :: proc(t: ^testing.T) {
	testing.expect(t, ui.text_width("abc", 2) == 3 * ui.GLYPH_W * 2)
	testing.expect(t, ui.text_width("") == 0)
}

@(test)
every_character_is_drawn_and_none_are_twins :: proc(t: ^testing.T) {
	for c in u8(33) ..= 126 {
		_, lit := glyph(c)
		testing.expectf(t, lit > 0, "%c draws at least one pixel", c)
	}
	// Digits and capitals are what a readout is made of; O and 0 sharing a shape would be a bug.
	set := "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
	for i in 0 ..< len(set) {
		a, _ := glyph(set[i])
		for j in i + 1 ..< len(set) {
			b, _ := glyph(set[j])
			testing.expectf(t, a != b, "%c and %c look different", set[i], set[j])
		}
	}
	box, _ := glyph(1)
	testing.expect(t, box[0] == 1 && box[ui.GLYPH_W + 1] == 0, "an unknown character is a hollow box")
}

@(private = "file")
press_at :: proc(c: ^ui.Context, x, y: int) {
	c.pointer = {x = x, y = y, down = true, pressed = true}
}

@(private = "file")
release_at :: proc(c: ^ui.Context, x, y: int) {
	c.pointer = {x = x, y = y, down = false, released = true}
}

@(test)
button_fires_once_per_click_inside :: proc(t: ^testing.T) {
	all, c := canvas_make(80, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 80, h = 40}
	press_at(&ctx, 12, 12)
	testing.expect(t, !ui.button(&ctx, 1, 10, 10, 30, 16, "Go"), "a press alone does not fire")
	release_at(&ctx, 12, 12)
	testing.expect(t, ui.button(&ctx, 1, 10, 10, 30, 16, "Go"), "release inside fires once")
	release_at(&ctx, 12, 12)
	testing.expect(t, !ui.button(&ctx, 1, 10, 10, 30, 16, "Go"), "the same release cannot fire twice")
	testing.expect(t, guards_intact(all, 80, 40), "the button stays in the buffer")
}

@(test)
button_does_not_fire_when_press_began_outside :: proc(t: ^testing.T) {
	all, c := canvas_make(80, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 80, h = 40}
	press_at(&ctx, 70, 30)
	testing.expect(t, !ui.button(&ctx, 1, 10, 10, 30, 16, "Go"), "outside press")
	release_at(&ctx, 12, 12)
	testing.expect(t, !ui.button(&ctx, 1, 10, 10, 30, 16, "Go"), "releasing inside does not fire")
}

@(test)
list_clicks_scrolls_and_clips :: proc(t: ^testing.T) {
	all, c := canvas_make(100, 60)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 100, h = 60}
	rows := []string{"One", "Two", "Three", "Four", "Five", "Six"}
	scroll := 0
	press_at(&ctx, 20, 15)
	_ = ui.list(&ctx, 3, 10, 10, 70, 34, rows, 0, &scroll)
	release_at(&ctx, 20, 15)
	testing.expect(t, ui.list(&ctx, 3, 10, 10, 70, 34, rows, 0, &scroll) == 0, "first visible row")
	// Wheel inside scrolls the taller list.
	ctx.pointer = {x = 20, y = 15, wheel = -2}
	_ = ui.list(&ctx, 3, 10, 10, 70, 34, rows, 0, &scroll)
	testing.expect(t, scroll > 0, "the wheel scrolls")
	testing.expect(t, guards_intact(all, 100, 60), "the list cannot write outside the buffer")
	for y in 0 ..< 60 {
		for x in 0 ..< 100 {
			if x < 10 || x >= 80 || y < 10 || y >= 44 {
				testing.expectf(t, c[y * 100 + x] == 0, "list drawing is clipped at %d,%d", x, y)
			}
		}
	}
}

@(test)
number_field_respects_min_and_max :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 40}
	value: f32 = 0
	for _ in 0 ..< 100 {
		press_at(&ctx, 110, 12)
		_ = ui.number_field(&ctx, 5, 5, 5, 120, 22, "X", value, -1, 1, 0.5)
		release_at(&ctx, 110, 12)
		value = ui.number_field(&ctx, 5, 5, 5, 120, 22, "X", value, -1, 1, 0.5)
	}
	testing.expect(t, value == 1, "the value stops at max")
	for _ in 0 ..< 100 {
		press_at(&ctx, 50, 12)
		_ = ui.number_field(&ctx, 5, 5, 5, 120, 22, "X", value, -1, 1, 0.5)
		release_at(&ctx, 50, 12)
		value = ui.number_field(&ctx, 5, 5, 5, 120, 22, "X", value, -1, 1, 0.5)
	}
	testing.expect(t, value == -1, "the value stops at min")
}

@(test)
over_flag_is_only_over_a_widget :: proc(t: ^testing.T) {
	all, c := canvas_make(80, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 80, h = 40, pointer = {x = 70, y = 30}}
	_ = ui.button(&ctx, 1, 10, 10, 30, 16, "Go")
	testing.expect(t, !ctx.over, "outside a widget is not over the interface")
	ctx.pointer = {x = 12, y = 12}
	_ = ui.button(&ctx, 1, 10, 10, 30, 16, "Go")
	testing.expect(t, ctx.over, "inside a widget is over the interface")
}

@(test)
demo_draws_and_stays_in_the_buffer :: proc(t: ^testing.T) {
	all, c := canvas_make(320, 180)
	defer delete(all)
	ui.demo(c, 320, 180)
	testing.expect(t, guards_intact(all, 320, 180), "the demo writes only inside the framebuffer")
	lit := 0
	for p in c do if p != 0 do lit += 1
	testing.expect(t, lit > 1000, "the demo draws a real interface")
}

@(test)
clipped_text_can_be_black_and_stays_inside :: proc(t: ^testing.T) {
	all, c := canvas_make(40, 20)
	defer delete(all)
	for &p in c do p = 0x00808080
	clip := ui.Rect{5, 4, 20, 9}
	ui.draw_text_clipped(c, 40, 20, 4, 3, "Black", 0x000000, clip)
	inside, outside := 0, 0
	for p, i in c {
		x, y := i % 40, i / 40
		in_clip := x >= 5 && x < 25 && y >= 4 && y < 13
		if p == 0 && in_clip do inside += 1
		if p == 0 && !in_clip do outside += 1
	}
	testing.expect(t, inside > 0, "black glyph pixels are written")
	testing.expect(t, outside == 0, "clipped text never leaves its clip")
	testing.expect(t, guards_intact(all, 40, 20), "text stays in the framebuffer")
}

@(test)
drag_number_uses_distance_from_press :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 40}
	value: f32
	press_at(&ctx, 10, 12)
	value = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", value, -100, 100, 0.5)
	ctx.pointer = {x = 20, y = 12, down = true}
	value = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", value, -100, 100, 0.5)
	testing.expect(t, value == 5, "ten pixels right is ten times per-pixel")
	release_at(&ctx, 20, 12)
	value = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", value, -100, 100, 0.5)
	ctx.pointer = {x = 30, y = 12, down = true}
	value = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", value, -100, 100, 0.5)
	testing.expect(t, value == 5, "release ends the drag")
}

@(test)
long_labels_are_cut_at_the_widget :: proc(t: ^testing.T) {
	all, c := canvas_make(100, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 100, h = 40}
	name := "ABCDEFGHIJKLMNOPQRSTUVWXYZABCDEFGHIJKLMN"
	scroll := 0
	rows := []string{name}
	_ = ui.list(&ctx, 9, 10, 5, 60, 20, rows, 0, &scroll)
	for y in 0 ..< 40 {
		for x in 0 ..< 100 {
			if x < 10 || x >= 70 || y < 5 || y >= 25 {
				testing.expectf(t, c[y * 100 + x] == 0, "list text stays in the list at %d,%d", x, y)
			}
		}
	}
	for &p in c do p = 0
	_ = ui.button(&ctx, 10, 10, 28, 60, 10, name)
	for y in 0 ..< 40 {
		for x in 0 ..< 100 {
			if x < 10 || x >= 70 || y < 28 || y >= 38 {
				testing.expectf(t, c[y * 100 + x] == 0, "button text stays in the button at %d,%d", x, y)
			}
		}
	}
	testing.expect(t, guards_intact(all, 100, 40), "long labels stay in the buffer")
}

@(test)
two_lists_keep_their_own_scroll :: proc(t: ^testing.T) {
	all, c := canvas_make(100, 70)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 100, h = 70}
	rows := []string{"a", "b", "c", "d", "e", "f"}
	a, b := 0, 0
	ctx.pointer = {x = 20, y = 15, wheel = -1}
	_ = ui.list(&ctx, 1, 10, 10, 70, 20, rows, 0, &a)
	_ = ui.list(&ctx, 2, 10, 40, 70, 20, rows, 0, &b)
	testing.expect(t, a > 0 && b == 0, "each list has its own scroll offset")
}

@(test)
drag_number_ignores_a_press_that_began_elsewhere :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 40}
	press_at(&ctx, 2, 2)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", 3, -100, 100, 0.5)
	ctx.pointer = {x = 20, y = 12, down = true}
	v := ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", 3, -100, 100, 0.5)
	testing.expect(t, v == 3, "an outside press does not start the drag")
	release_at(&ctx, 20, 12)
}

@(test)
slider_sets_by_absolute_position :: proc(t: ^testing.T) {
	all, c := canvas_make(150, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 150, h = 40}
	tx := 5 + ui.SLIDER_NAME_W
	tw := 140 - ui.SLIDER_NAME_W - ui.SLIDER_VALUE_W
	press_at(&ctx, tx + tw / 2, 12)
	v := ui.slider(&ctx, 1, 5, 5, 140, 20, "X", 0, -10, 10)
	testing.expect(t, math.abs(v) < 0.2, "the middle of the track is the middle value")
	ctx.pointer = {x = tx + tw + 40, y = 12, down = true}
	v = ui.slider(&ctx, 1, 5, 5, 140, 20, "X", v, -10, 10)
	testing.expect(t, v == 10, "dragging past the right end clamps to max")
	release_at(&ctx, tx + tw + 40, 12)
	_ = ui.slider(&ctx, 1, 5, 5, 140, 20, "X", v, -10, 10)
	ctx.pointer = {x = tx + tw - 4, y = 12, down = true}
	press_at(&ctx, 5, 2)
	v = ui.slider(&ctx, 1, 5, 5, 140, 20, "X", 0, -10, 10)
	testing.expect(t, v == 0, "a press outside the track does not move the value")
}

@(test)
slider_long_label_does_not_overlap_track :: proc(t: ^testing.T) {
	all, c := canvas_make(150, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 150, h = 40}
	x, y, w, h := 5, 5, 140, 20
	testing.expect(t, ui.slider_name_width("X") == ui.SLIDER_NAME_W, "short labels keep the old layout")
	testing.expect(t, ui.slider_name_width("Opacity") == ui.text_width("Opacity"), "long labels get their text width")
	_ = ui.slider(&ctx, 1, x, y, w, h, "Opacity", 0, 0, 1)
	tx := x + ui.text_width("Opacity") + ui.PAD
	testing.expect(t, tx > x + ui.text_width("Opacity"), "the track starts after the label")
	// The track's left border sits at the widened track start, clear of the label glyphs.
	ty := y + h / 2
	testing.expectf(t, c[ty * 150 + tx] == ui.COLORS.border,
		"track starts at x=%d, clear of the Opacity label (pixel %08x)", tx, c[ty * 150 + tx])
	drawn_label := false
	for row in 0 ..< h do for col in 0 ..< ui.text_width("Opacity") {
		if c[(y + row) * 150 + x + col] == ui.COLORS.dim do drawn_label = true
	}
	testing.expect(t, drawn_label, "the label still draws its dim glyphs")
}

@(test)
color_field_changes_vividness_and_shows_srgb :: proc(t: ^testing.T) {
	all, c := canvas_make(160, 110)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 160, h = 110}
	color := [3]f32{0.2, 0.2, 0.8}
	before := color
	tx := 5 + ui.SLIDER_NAME_W
	tw := 150 - ui.SLIDER_NAME_W - ui.SLIDER_VALUE_W
	y := 5 + ui.COLOR_ROW_Y + ui.COLOR_ROW_H
	press_at(&ctx, tx + tw / 2, y + 5)
	color = ui.color_field(&ctx, 10, 5, 5, 150, "Colour", color)
	release_at(&ctx, tx + tw / 2, y + 5)
	color = ui.color_field(&ctx, 10, 5, 5, 150, "Colour", color)
	// The middle row is Vivid: the colour changes, its hue and brightness stay.
	hb, ha := ui.hsv_from_linear(before), ui.hsv_from_linear(color)
	testing.expect(t, color != before, "the colour moves")
	testing.expectf(t, abs(ha[0] - hb[0]) < 0.5 && abs(ha[2] - hb[2]) < 0.01, "hue and brightness stay: %v -> %v", hb, ha)
	testing.expect(t, ha[1] != hb[1], "how vivid it is changes")
	swatch_x := 5 + 150 - 40
	want := ui.linear_rgb_u32(color)
	testing.expect(t, c[(5 + 7) * 160 + swatch_x + 10] == want, "the swatch matches the converted linear colour")
}

@(test)
tabs_return_the_clicked_index :: proc(t: ^testing.T) {
	all, c := canvas_make(180, 30)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 180, h = 30}
	names := []string{"One", "Two", "Three"}
	press_at(&ctx, 5 + 170 / 3, 10)
	_ = ui.tabs(&ctx, 20, 5, 5, 170, names, 0)
	release_at(&ctx, 5 + 170 / 3, 10)
	testing.expect(t, ui.tabs(&ctx, 20, 5, 5, 170, names, 0) == 1, "the clicked tab is returned")
}

@(test)
dropdown_opens_and_chooses_a_row :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 100)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 100}
	names := []string{"One", "Two", "Three"}
	press_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	release_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	ui.dropdown_overlay(&ctx)
	testing.expect(t, ctx.open_id == 7, "the closed control opens")
	press_at(&ctx, 20, 23 + ui.ROW_H + 2)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	ui.dropdown_overlay(&ctx)
	release_at(&ctx, 20, 23 + ui.ROW_H + 2)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	ui.dropdown_overlay(&ctx)
	testing.expect(t, ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0) == 1, "the chosen row is returned")
	testing.expect(t, ctx.open_id == 0, "choosing closes the list")
}

@(test)
dropdown_closes_on_an_inside_control_press :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 100)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 100}
	names := []string{"One", "Two"}
	press_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 9, 5, 5, 120, 18, names, 0)
	release_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 9, 5, 5, 120, 18, names, 0)
	ui.dropdown_overlay(&ctx)
	press_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 9, 5, 5, 120, 18, names, 0)
	ui.dropdown_overlay(&ctx)
	testing.expect(t, ctx.open_id == 0, "pressing the control closes the list")
}

@(test)
open_dropdown_blocks_a_widget_declared_after_it :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 100)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 100}
	names := []string{"One", "Two"}
	press_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	release_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	ui.dropdown_overlay(&ctx)
	press_at(&ctx, 20, 23 + 2)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	clicked := ui.button(&ctx, 20, 5, 23, 120, 11, "Under")
	ui.dropdown_overlay(&ctx)
	release_at(&ctx, 20, 23 + 2)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0)
	clicked = clicked || ui.button(&ctx, 20, 5, 23, 120, 11, "Under")
	ui.dropdown_overlay(&ctx)
	testing.expect(t, !clicked, "the dropdown takes the click")
	testing.expect(t, ui.dropdown(&ctx, 7, 5, 5, 120, 18, names, 0) == 0, "the dropdown row is chosen")
}


@(test)
confirm_reports_yes_or_no :: proc(t: ^testing.T) {
	all, c := canvas_make(160, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 160, h = 40}
	press_at(&ctx, 20, 12)
	_ = ui.confirm(&ctx, 10, 5, 5, 150, 22, "Yes", "No")
	release_at(&ctx, 20, 12)
	testing.expect(t, ui.confirm(&ctx, 10, 5, 5, 150, 22, "Yes", "No"), "Yes returns true")
	press_at(&ctx, 120, 12)
	_ = ui.confirm(&ctx, 10, 5, 5, 150, 22, "Yes", "No")
	release_at(&ctx, 120, 12)
	testing.expect(t, !ui.confirm(&ctx, 10, 5, 5, 150, 22, "Yes", "No"), "No returns false")
}

@(test)
text_field_types_commits_and_cancels :: proc(t: ^testing.T) {
	all, c := canvas_make(180, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 180, h = 40}
	buf: [64]u8
	n := 0
	press_at(&ctx, 20, 12)
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	ctx.pointer = {x = 20, y = 12}
	ctx.text_input.bytes = []u8{'a', 'b'}
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	testing.expect(t, n == 2 && buf[0] == 'a' && buf[1] == 'b', "typed bytes are appended")
	ctx.text_input.bytes = nil
	ctx.text_input.backspace = true
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	testing.expect(t, n == 1, "Backspace removes one byte")
	ctx.text_input.backspace = false
	ctx.text_input.submit = true
	testing.expect(t, ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n), "Enter commits")
	ctx.text_input.submit = false
	// Refocus, type, then Escape restores the text from the focus point.
	press_at(&ctx, 20, 12)
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	ctx.pointer = {x = 20, y = 12}
	ctx.text_input.bytes = []u8{'z'}
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	ctx.text_input.bytes = nil
	ctx.text_input.cancel = true
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	testing.expect(t, n == 1 && buf[0] == 'a', "Escape restores the focus-start text")
}

@(test)
modal_blocks_slider_tabs_number_and_color :: proc(t: ^testing.T) {
	all, c := canvas_make(180, 90)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 180, h = 90, modal = true}
	press_at(&ctx, 55, 12)
	testing.expect(t, ui.slider(&ctx, 1, 5, 5, 150, 18, "X", 0, 0, 1) == 0, "modal blocks a slider")
	press_at(&ctx, 80, 40)
	testing.expect(t, ui.tabs(&ctx, 10, 5, 35, 150, []string{"A", "B"}, 0) == 0, "modal blocks tabs")
	press_at(&ctx, 150, 60)
	testing.expect(t, ui.number_field(&ctx, 20, 5, 55, 150, 22, "N", 0, 0, 9, 1) == 0, "modal blocks a number field")
	color := ui.color_field(&ctx, 30, 5, 55, 150, "C", {0.2, 0.3, 0.4})
	testing.expect(t, color == [3]f32{0.2, 0.3, 0.4}, "modal blocks a colour field")
}

@(test)
progress_bar_fills_and_labels :: proc(t: ^testing.T) {
	all, c := canvas_make(120, 20)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 120, h = 20}
	ui.progress_bar(&ctx, 0, 0, 100, 20, 0.5, "")
	testing.expect(t, c[10 * 120 + 10] == ui.COLORS.accent, "the filled half is accent")
	testing.expect(t, c[10 * 120 + 80] == ui.COLORS.background, "the empty half is background")
}

@(test)
tooltip_appears_after_the_delay_and_clears :: proc(t: ^testing.T) {
	all, c := canvas_make(200, 100)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 200, h = 100, time = 0, pointer = {x = 20, y = 20, down = true}}
	ui.tooltip(&ctx, 10, 10, 80, 20, "Hint")
	testing.expect(t, !ctx.overlay.tip_active, "the tooltip waits")
	ctx.time = 0.7
	ui.tooltip(&ctx, 10, 10, 80, 20, "Hint")
	testing.expect(t, ctx.overlay.tip_active, "the tooltip appears after 0.6 s")
	ui.overlays(&ctx)
	ctx.pointer = {x = 180, y = 90}
	ui.overlays(&ctx)
	testing.expect(t, !ctx.overlay.tip_active, "leaving the widget clears the tooltip")
}

@(test)
help_panel_scrolls_when_the_list_is_taller :: proc(t: ^testing.T) {
	all, c := canvas_make(240, 80)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 240, h = 80}
	pairs := []ui.Help_Pair{
		{"R", "raytrace"},
		{"F12", "save"},
		{"Esc", "quit"},
		{"Drag", "orbit"},
	}
	scroll := 0
	ctx.pointer = {x = 20, y = 40, wheel = -1}
	ui.help_panel(&ctx, 3, 5, 5, 220, 70, "Keys", pairs, &scroll)
	testing.expect(t, scroll > 0, "the help list scrolls")
}

@(test)
tooltip_goes_when_its_control_is_no_longer_drawn :: proc(t: ^testing.T) {
	all, c := canvas_make(200, 100)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 200, h = 100, time = 0, pointer = {x = 20, y = 20}}
	ui.tooltip(&ctx, 10, 10, 80, 20, "Hint")
	ui.overlays(&ctx)
	ctx.time = 0.7
	ui.tooltip(&ctx, 10, 10, 80, 20, "Hint")
	ui.overlays(&ctx)
	testing.expect(t, ctx.overlay.tip_active, "the tooltip is showing")
	ui.overlays(&ctx)   // a frame in which the control was not drawn, pointer still there
	testing.expect(t, !ctx.overlay.tip_active && ctx.tooltip_text == "", "it goes with its control")
}

@(test)
text_field_full_buffer_empty_submit_and_escape :: proc(t: ^testing.T) {
	all, c := canvas_make(180, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 180, h = 40}
	buf: [4]u8 = {'a', 'b', 'c', 'd'}
	n := 4
	press_at(&ctx, 20, 12)
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	ctx.pointer = {x = 20, y = 12}
	ctx.text_fresh = false   // typing has begun: keys now add to the text rather than replace it
	ctx.text_input.bytes = []u8{'z'}
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	testing.expect(t, n == 4 && buf[3] == 'd', "a full buffer ignores extra bytes")
	ctx.text_input.bytes = nil
	ctx.text_input.submit = true
	testing.expect(t, ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n), "submitting a full buffer commits")
	ctx.text_input.submit = false
	// Empty submit.
	n = 0
	press_at(&ctx, 20, 12)
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	ctx.pointer = {x = 20, y = 12}
	ctx.text_input.submit = true
	testing.expect(t, ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n), "an empty buffer can submit")
	ctx.text_input.submit = false
	// Escape restores the buffer from focus, including the full length.
	n = 4
	press_at(&ctx, 20, 12)
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	ctx.pointer = {x = 20, y = 12}
	n = 1
	ctx.text_input.bytes = nil
	ctx.text_input.cancel = true
	_ = ui.text_field(&ctx, 5, 5, 5, 150, 22, buf[:], &n)
	testing.expect(t, n == 4 && buf[0] == 'a' && buf[3] == 'd', "Escape restores a full buffer")
}

@(test)
palette_text_has_readable_contrast :: proc(t: ^testing.T) {
	lin :: proc(v: f32) -> f32 {
		return v / 12.92 if v <= 0.04045 else math.pow((v + 0.055) / 1.055, 2.4)
	}
	luma :: proc(p: u32) -> f32 {
		return 0.2126 * lin(f32((p >> 16) & 0xff) / 255) + 0.7152 * lin(f32((p >> 8) & 0xff) / 255) + 0.0722 * lin(f32(p & 0xff) / 255)
	}
	ratio :: proc(a, b: u32) -> f32 {
		hi := max(luma(a), luma(b)); lo := min(luma(a), luma(b))
		return (hi + 0.05) / (lo + 0.05)
	}
	c := ui.COLORS
	testing.expect(t, ratio(c.text, c.background) >= 4.5, "body text contrasts with the background")
	testing.expect(t, ratio(c.text, c.hover) >= 4.5, "body text contrasts with hover")
	testing.expect(t, ratio(c.text, c.pressed) >= 4.5, "body text contrasts with pressed")
	testing.expect(t, ratio(c.dim, c.background) >= 4.5, "dim text still reaches 4.5:1")
	testing.expect(t, ratio(c.title_text, c.title_left) >= 4.5, "title text contrasts with the title bar")
	testing.expect(t, ratio(c.title_text, c.title_right) >= 4.5, "title text contrasts with the title gradient")
	testing.expect(t, ratio(c.key, c.background) >= 4.5, "help keys contrast with the panel")
}

@(test)
a_disabled_button_ignores_clicks :: proc(t: ^testing.T) {
	all, c := canvas_make(120, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 120, h = 40}
	press_at(&ctx, 20, 12)
	testing.expect(t, !ui.button(&ctx, 7, 5, 5, 60, 22, "Undo", nil, false), "a disabled press does not fire")
	release_at(&ctx, 20, 12)
	testing.expect(t, !ui.button(&ctx, 7, 5, 5, 60, 22, "Undo", nil, false), "a disabled release does not fire")
	press_at(&ctx, 20, 12)
	_ = ui.button(&ctx, 7, 5, 5, 60, 22, "Undo", nil, true)
	release_at(&ctx, 20, 12)
	testing.expect(t, ui.button(&ctx, 7, 5, 5, 60, 22, "Undo", nil, true), "an enabled button fires")
}

@(test)
toggle_reports_the_new_state_both_ways :: proc(t: ^testing.T) {
	all, c := canvas_make(120, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 120, h = 40}
	press_at(&ctx, 20, 12)
	_ = ui.toggle(&ctx, 5, 5, 5, 60, 22, "X-ray", true)
	release_at(&ctx, 20, 12)
	testing.expect(t, !ui.toggle(&ctx, 5, 5, 5, 60, 22, "X-ray", true), "clicking an on toggle returns false")
	press_at(&ctx, 20, 12)
	_ = ui.toggle(&ctx, 5, 5, 5, 60, 22, "X-ray", false)
	release_at(&ctx, 20, 12)
	testing.expect(t, ui.toggle(&ctx, 5, 5, 5, 60, 22, "X-ray", false), "clicking an off toggle returns true")
}

@(test)
external_modal_blocks_a_dropdown_and_its_overlay :: proc(t: ^testing.T) {
	all, c := canvas_make(200, 90)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 200, h = 90, modal = true, modal_all = true}
	names := [2]string{"One", "Two"}
	press_at(&ctx, 20, 12)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names[:], 0)
	testing.expect(t, ctx.open_id == 0, "an external modal does not open a dropdown")
	ctx.open_id = 7
	ctx.overlay = ui.Overlay{active = true, id = 7, rect = {5, 5, 120, 18}, count = 2}
	ctx.overlay.names[0] = names[0]
	ctx.overlay.names[1] = names[1]
	press_at(&ctx, 20, 30)
	_ = ui.dropdown(&ctx, 7, 5, 5, 120, 18, names[:], 0)
	ui.dropdown_overlay(&ctx)
	ctx.pointer.released = true
	ctx.pointer.pressed = false
	ui.dropdown_overlay(&ctx)
	testing.expect(t, ctx.pending_id == 0 && ctx.overlay.active, "an external modal does not act on the open list")
}

@(test)
drag_number_types_a_value_and_commits_on_submit :: proc(t: ^testing.T) {
	all, c := canvas_make(140, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 140, h = 40}
	// The value area is the right part of the field; label dragging stays on the left.
	press_at(&ctx, 80, 12)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", 0, -100, 100, 0.5)
	release_at(&ctx, 80, 12)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", 0, -100, 100, 0.5)
	testing.expect(t, ctx.focus_id == 7 && ctx.number_focus, "clicking the value focuses the field")
	ctx.text_input.bytes = []u8{'2', '.', '5'}
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", 0, -100, 100, 0.5)
	ctx.text_input.bytes = nil
	ctx.text_input.submit = true
	v := ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", 0, -100, 100, 0.5)
	testing.expectf(t, abs(v - 2.5) < 1e-5, "typed 2.5 commits, got %v", v)
	testing.expect(t, ctx.focus_id == 0 && !ctx.number_focus, "submit ends editing")
	ctx.text_input.submit = false

	// Clicking away commits the typed value too.
	press_at(&ctx, 80, 12)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	release_at(&ctx, 80, 12)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	ctx.text_input.bytes = []u8{'3'}
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	ctx.text_input.bytes = nil
	press_at(&ctx, 2, 2)   // outside the field
	v = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	testing.expectf(t, abs(v - 3) < 1e-5 && ctx.focus_id == 0 && !ctx.number_focus, "click-away commits 3, got %v", v)

	// Escape restores the original value, not the typed one.
	press_at(&ctx, 80, 12)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	release_at(&ctx, 80, 12)
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	ctx.text_input.bytes = []u8{'9'}
	_ = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	ctx.text_input.bytes = nil
	ctx.text_input.cancel = true
	got := ui.drag_number(&ctx, 7, 5, 5, 120, 22, "X", v, -100, 100, 0.5)
	ctx.text_input.cancel = false
	testing.expectf(t, abs(got - v) < 1e-5 && ctx.focus_id == 0 && !ctx.number_focus, "Escape keeps %v, got %v", v, got)
}

@(test)
tabs_fit_fits_five_panel_tabs_and_clicks_each :: proc(t: ^testing.T) {
	all, c := canvas_make(150, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 150, h = 40}
	names := []string{"Shape", "Look", "Add", "Sky", "Paint"}
	x, y, w := 4, 5, 142
	// The first four tabs use text_width + 4; the last fills the remainder.
	widths: [5]int
	used := 0
	for name, i in names {
		if i == len(names) - 1 {
			widths[i] = w - used
		} else {
			widths[i] = ui.text_width(name) + 4
		}
		used += widths[i]
	}
	testing.expectf(t, used == w, "the five fitted tabs fill 142 px exactly (got %d)", used)
	start := x
	for name, i in names {
		cx := start + widths[i] / 2
		press_at(&ctx, cx, y + 5)
		_ = ui.tabs_fit(&ctx, 30, x, y, w, names, 0)
		release_at(&ctx, cx, y + 5)
		got := ui.tabs_fit(&ctx, 30, x, y, w, names, 0)
		testing.expectf(t, got == i, "clicking the middle of %s selects tab %d (got %d)", name, i, got)
		start += widths[i]
	}
	testing.expect(t, guards_intact(all, 150, 40), "the fitted tabs stay in the buffer")
}

@(test)
tabs_fit_keeps_tab_selected_and_hover_looks :: proc(t: ^testing.T) {
	all, c := canvas_make(150, 40)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 150, h = 40, pointer = {x = -1, y = -1}}
	names := []string{"Shape", "Look", "Add", "Sky", "Paint"}
	_ = ui.tabs_fit(&ctx, 30, 4, 5, 142, names, 0)
	// Away from the text, inside the first tab's face: selected uses accent.
	testing.expect(t, c[(5 + 4) * 150 + 4 + 4] == ui.COLORS.accent, "the selected tab is accent")
	look_x := 4 + ui.text_width("Shape") + 4
	ctx.pointer = {x = look_x + 4, y = 5 + 4}
	_ = ui.tabs_fit(&ctx, 30, 4, 5, 142, names, 0)
	testing.expect(t, c[(5 + 4) * 150 + look_x + 4] == ui.COLORS.hover, "hovering another tab shows hover")
	testing.expect(t, ctx.over, "the pointer over a fitted tab counts as over the interface")
}

@(test)
swatch_button_clicks_and_draws_states_without_a_modal :: proc(t: ^testing.T) {
	all, c := canvas_make(100, 60)
	defer delete(all)
	ctx := ui.Context{framebuffer = c, w = 100, h = 60, pointer = {x = -1, y = -1}}
	color := [3]f32{0.85, 0.3, 0.25}
	want_fill := ui.linear_rgb_u32(color)
	_ = ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color)
	testing.expect(t, c[10 * 100 + 10] == ui.COLORS.border, "an idle swatch has the normal border")
	testing.expect(t, c[18 * 100 + 20] == want_fill, "the swatch fill is the linear colour in sRGB")

	_ = ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color, true)
	testing.expect(t, c[10 * 100 + 10] == ui.COLORS.accent, "a selected swatch has the accent border")

	ctx.pointer = {x = 15, y = 15}
	_ = ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color)
	testing.expect(t, c[10 * 100 + 10] == ui.COLORS.hover, "hovering shows the hover border")
	testing.expect(t, ctx.over, "hovering a swatch counts as over the interface")

	press_at(&ctx, 15, 15)
	testing.expect(t, !ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color), "a press does not fire yet")
	testing.expect(t, ctx.active == 11 && c[10 * 100 + 10] == ui.COLORS.pressed, "pressing sets active and the pressed border")
	release_at(&ctx, 15, 15)
	testing.expect(t, ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color), "releasing inside fires once")
	testing.expect(t, !ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color), "the same release cannot fire twice")

	press_at(&ctx, 15, 15)
	_ = ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color)
	release_at(&ctx, 90, 50)
	testing.expect(t, !ui.swatch_button(&ctx, 11, 10, 10, 20, 16, color), "a release outside does not fire")

	modal := ui.Context{framebuffer = c, w = 100, h = 60, modal = true}
	press_at(&modal, 15, 15)
	testing.expect(t, !ui.swatch_button(&modal, 12, 10, 10, 20, 16, color), "modal blocks the press")
	testing.expect(t, !modal.over && modal.active == 0, "modal blocks hover and activation")
	release_at(&modal, 15, 15)
	testing.expect(t, !ui.swatch_button(&modal, 12, 10, 10, 20, 16, color), "modal blocks the release")
	testing.expect(t, guards_intact(all, 100, 60), "swatches stay in the buffer")
}

@(test)
color_field_hsv_round_trips :: proc(t: ^testing.T) {
	for c in ([4][3]f32{{0.8, 0.1, 0.05}, {0.05, 0.6, 0.2}, {0.3, 0.3, 0.9}, {0.5, 0.5, 0.5}}) {
		back := ui.linear_from_hsv(ui.hsv_from_linear(c))
		for i in 0 ..< 3 do testing.expectf(t, abs(back[i] - c[i]) < 1e-4, "%v comes back as %v", c, back)
	}
}

// A click into a text field selects its text: the first key typed replaces it, like a number
// field; once typing has started, keys add to it.
@(test)
ui_text_field_click_selects_all :: proc(t: ^testing.T) {
	fb := make([]u32, 200 * 60)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 60, pointer = {x = -1, y = -1}}
	buf: [32]u8
	n := copy(buf[:], "Sphere")
	c.pointer = ui.Pointer{x = 20, y = 15, down = true, pressed = true}
	_ = ui.text_field(&c, 7, 10, 10, 120, 16, buf[:], &n)
	c.pointer = ui.Pointer{x = 20, y = 15, released = true}
	c.text_input.bytes = transmute([]u8)string("Ro")
	_ = ui.text_field(&c, 7, 10, 10, 120, 16, buf[:], &n)
	c.text_input.bytes = transmute([]u8)string("ck")
	_ = ui.text_field(&c, 7, 10, 10, 120, 16, buf[:], &n)
	testing.expectf(t, string(buf[:n]) == "Rock", "typing replaces the name, got %q", string(buf[:n]))
	// Backspace first clears it all.
	c.focus_id = 0
	c.pointer = ui.Pointer{x = 20, y = 15, down = true, pressed = true}
	c.text_input.bytes = nil
	_ = ui.text_field(&c, 7, 10, 10, 120, 16, buf[:], &n)
	c.pointer = {x = -1, y = -1}
	c.text_input.backspace = true
	_ = ui.text_field(&c, 7, 10, 10, 120, 16, buf[:], &n)
	testing.expectf(t, n == 0, "backspace clears the selected name, %d left", n)
}
