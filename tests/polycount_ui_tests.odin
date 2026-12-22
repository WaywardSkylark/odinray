// SPDX-License-Identifier: GPL-2.0-or-later
// The title bar's triangle counts and budget field, their layout and colours, the field's
// commit/revert rules, and the helper's over-budget warning.
package tests

import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private = "file")
polycount_ui_clear :: proc(fb: []u32) {
	for i in 0 ..< len(fb) do fb[i] = 0
}

@(private = "file")
polycount_ui_count_colour :: proc(fb: []u32, w: int, r: ui.Rect, colour: u32) -> int {
	found := 0
	for y in max(r.y, 0) ..< min(r.y + r.h, len(fb) / w) {
		for x in max(r.x, 0) ..< min(r.x + r.w, w) {
			if fb[y * w + x] == colour do found += 1
		}
	}
	return found
}

@(test)
polycount_ui_title_bar_layout_fits :: proc(t: ^testing.T) {
	testing.expect_value(t, app.ID_BUDGET, 617)
	used := [?]int{app.ID_TOOL, app.ID_UNDO, app.ID_REDO, app.ID_RENDER, app.ID_KEYS, app.ID_GAME, app.ID_FILE, app.ID_FOLD}
	for id in used do testing.expectf(t, app.ID_BUDGET != id, "budget id %d collides with %d", app.ID_BUDGET, id)

	redo_end := panellayout.TOP_REDO_X + panellayout.TOP_REDO_W
	for w in ([3]int{panellayout.MIN_W, 1024, 1536}) {
		stats_x := panellayout.TOP_STATS_X
		stats_w := panellayout.top_stats_w(w)
		label_x := panellayout.top_budget_label_x(w)
		field_x := panellayout.top_budget_field_x(w)
		game_x := panellayout.top_game_x(w)
		testing.expectf(t, stats_w > 0, "width %d leaves the counts room, got %d", w, stats_w)
		testing.expectf(t, redo_end + ui.SHADOW <= stats_x, "width %d: counts clear Redo, %d..%d", w, redo_end + ui.SHADOW, stats_x)
		testing.expectf(t, stats_x + stats_w <= label_x, "width %d: counts clear the budget label, %d vs %d", w, stats_x + stats_w, label_x)
		testing.expectf(t, label_x + panellayout.TOP_BUDGET_LABEL_W <= field_x, "width %d: budget label clears field", w)
		testing.expectf(t, field_x + panellayout.TOP_BUDGET_FIELD_W + ui.SHADOW <= game_x,
			"width %d: budget field clears Game!, %d vs %d", w, field_x + panellayout.TOP_BUDGET_FIELD_W + ui.SHADOW, game_x)
		testing.expectf(t, redo_end + ui.SHADOW <= game_x, "width %d: Redo still clears Game!", w)
	}
	// At the smallest window the usual readout fits whole and the label and field fit the bar.
	testing.expectf(t, ui.text_width("Tris 1234  Sel 567") <= panellayout.top_stats_w(panellayout.MIN_W),
		"the example count fits the smallest title bar")
	testing.expectf(t, ui.text_width("Budget") <= panellayout.TOP_BUDGET_LABEL_W, "the Budget label fits")
	testing.expectf(t, panellayout.TOP_BUTTON_Y >= 0 &&
		panellayout.TOP_BUTTON_Y + panellayout.TOP_BUTTON_H + ui.SHADOW <= panellayout.TOP_H,
		"the budget field fits the title bar's height")
	testing.expectf(t, 6 + ui.GLYPH_H <= panellayout.TOP_H, "the counts and label fit the title bar's height")
}

@(test)
polycount_ui_warning_colour_rule :: proc(t: ^testing.T) {
	normal := ui.COLORS.title_text
	warn := u32(app.TRIANGLE_WARNING_COLOR)
	testing.expectf(t, warn != normal, "warning red %08x differs from the title text %08x", warn, normal)
	testing.expect_value(t, app.triangle_count_color(1000, 1000), normal)
	testing.expect_value(t, app.triangle_count_color(999, 1000), normal)
	testing.expect_value(t, app.triangle_count_color(1001, 1000), warn)
	testing.expect_value(t, app.triangle_count_color(500, 1000), normal)
	testing.expect_value(t, app.triangle_count_color(1500, 1000), warn)
	// Budget off (0 or negative) never warns; huge counts do not overflow the comparison.
	testing.expect_value(t, app.triangle_count_color(max(int), 0), normal)
	testing.expect_value(t, app.triangle_count_color(max(int), -5), normal)
	testing.expect_value(t, app.triangle_count_color(1, 1_000_000_000), normal)
	testing.expect_value(t, app.triangle_count_color(max(int), 1_000_000_000), warn)
}

@(test)
polycount_ui_budget_commit_parse_and_overflow :: proc(t: ^testing.T) {
	for text in ([5]string{"", "   ", "off", " Off ", "none"}) {
		value, ok := app.budget_edit_commit(text, 4321)
		testing.expectf(t, ok && value == 0, "%q turns the budget off, got %d ok %v", text, value, ok)
	}
	value, ok := app.budget_edit_commit("0", 4321)
	testing.expect(t, ok && value == 0, "0 turns the budget off")
	value, ok = app.budget_edit_commit(" 1234 ", 4321)
	testing.expectf(t, ok && value == 1234, "a number is read, got %d ok %v", value, ok)
	value, ok = app.budget_edit_commit("1000000000", 4321)
	testing.expectf(t, ok && value == scene.TRIANGLE_BUDGET_MAX, "the largest budget is read, got %d ok %v", value, ok)
	for text in ([7]string{"abc", "1.5", "-5", "+5", "12x", "1000000001", "999999999999999999999999999999"}) {
		value, ok = app.budget_edit_commit(text, 4321)
		testing.expectf(t, !ok && value == 4321, "%q is refused and stays at 4321, got %d ok %v", text, value, ok)
	}
}

@(private = "file")
polycount_ui_click_field :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID) {
	field_x := panellayout.top_budget_field_x(c.w)
	c.pointer = ui.Pointer{x = field_x + 8, y = panellayout.TOP_BUTTON_Y + panellayout.TOP_BUTTON_H / 2, down = true, pressed = true}
	app.draw_top_bar(c, s, h, false, false, .Off, selected)
	c.pointer = ui.Pointer{x = field_x + 8, y = panellayout.TOP_BUTTON_Y + panellayout.TOP_BUTTON_H / 2}
}

@(private = "file")
polycount_ui_type_and_submit :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID, text: string) {
	polycount_ui_click_field(c, s, h, selected)
	c.text_input.bytes = transmute([]u8)text
	app.draw_top_bar(c, s, h, false, false, .Off, selected)
	c.text_input.bytes = nil
	c.text_input.submit = true
	app.draw_top_bar(c, s, h, false, false, .Off, selected)
	c.text_input.submit = false
}

@(test)
polycount_ui_budget_field_commits_reverts_and_syncs :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.3, 0.2}, roughness = 0.5})
	box := scene.add_node(&s, "Box", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {0, 1, 0}, mat)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	stats := ui.Rect{panellayout.TOP_STATS_X, 5, panellayout.top_stats_w(c.w), 10}
	field_x := panellayout.top_budget_field_x(c.w)
	field := ui.Rect{field_x, panellayout.TOP_BUTTON_Y, panellayout.TOP_BUDGET_FIELD_W, panellayout.TOP_BUTTON_H}

	// While Game! shows, the budget field waits like the other title bar controls.
	c.pointer = ui.Pointer{x = field_x + 8, y = panellayout.TOP_BUTTON_Y + panellayout.TOP_BUTTON_H / 2, down = true, pressed = true}
	app.draw_top_bar(&c, &s, &h, false, false, .Showing, box)
	testing.expect_value(t, c.focus_id, 0)
	testing.expect_value(t, s.triangle_budget, 0)
	testing.expect_value(t, h.at, 0)

	// The budget is off: no warning pixels, a blank buffer with the dim "off" placeholder.
	c.pointer = {x = -1, y = -1}
	polycount_ui_clear(fb)
	app.draw_top_bar(&c, &s, &h, false, false, .Off, box)
	testing.expect_value(t, app.budget_len, 0)
	testing.expect_value(t, polycount_ui_count_colour(fb, 640, stats, app.TRIANGLE_WARNING_COLOR), 0)
	testing.expectf(t, polycount_ui_count_colour(fb, 640, field, ui.COLORS.dim) > 0, "off shows the dim placeholder")

	// Enter commits a typed budget as one undo step; the counts turn red past it.
	polycount_ui_type_and_submit(&c, &s, &h, box, "1")
	testing.expect_value(t, s.triangle_budget, 1)
	testing.expect_value(t, h.at, 1)
	testing.expect_value(t, len(h.edits), 1)
	testing.expect_value(t, c.focus_id, 0)
	testing.expect_value(t, string(app.budget_buf[:app.budget_len]), "1")
	for game in ([3]app.Game_View_State{app.Game_View_State.Off, app.Game_View_State.Compiling, app.Game_View_State.Showing}) {
		polycount_ui_clear(fb)
		app.draw_top_bar(&c, &s, &h, false, false, game, box)
		testing.expectf(t, polycount_ui_count_colour(fb, 640, stats, app.TRIANGLE_WARNING_COLOR) > 0,
			"over budget draws warning red with game %v", game)
	}

	// Undo returns the budget to off and refreshes the field buffer; redo brings the text back.
	testing.expect(t, scene.undo(&s, &h))
	c.focus_id = 0
	polycount_ui_clear(fb)
	app.draw_top_bar(&c, &s, &h, false, false, .Off, box)
	testing.expect_value(t, s.triangle_budget, 0)
	testing.expect_value(t, app.budget_len, 0)
	testing.expectf(t, polycount_ui_count_colour(fb, 640, field, ui.COLORS.dim) > 0, "undo brings back the off placeholder")
	testing.expect(t, scene.redo(&s, &h))
	app.draw_top_bar(&c, &s, &h, false, false, .Off, box)
	testing.expect_value(t, s.triangle_budget, 1)
	testing.expect_value(t, string(app.budget_buf[:app.budget_len]), "1")

	// Unreadable text reverts the field to the current budget and adds no step.
	polycount_ui_type_and_submit(&c, &s, &h, box, "abc")
	testing.expect_value(t, s.triangle_budget, 1)
	testing.expect_value(t, h.at, 1)
	testing.expect_value(t, string(app.budget_buf[:app.budget_len]), "1")

	// Clicking away commits the typed value too.
	polycount_ui_click_field(&c, &s, &h, box)
	c.text_input.bytes = transmute([]u8)string("2")
	app.draw_top_bar(&c, &s, &h, false, false, .Off, box)
	c.text_input.bytes = nil
	c.pointer = ui.Pointer{x = 300, y = 100, down = true, pressed = true}
	app.draw_top_bar(&c, &s, &h, false, false, .Off, box)
	c.pointer = {x = -1, y = -1}
	testing.expect_value(t, s.triangle_budget, 2)
	testing.expect_value(t, h.at, 2)
	testing.expect_value(t, string(app.budget_buf[:app.budget_len]), "2")

	// Typing "off" turns the budget off again and blanks the field.
	polycount_ui_type_and_submit(&c, &s, &h, box, "off")
	testing.expect_value(t, s.triangle_budget, 0)
	testing.expect_value(t, h.at, 3)
	testing.expect_value(t, app.budget_len, 0)
}

@(test)
polycount_ui_box_render_and_tray_warning :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide; always taken after TEXTURE_TEST_LOCK
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.3, 0.2}, roughness = 0.5})
	box := scene.add_node(&s, "Box", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {0, 1, 0}, mat)
	counts := scene.triangle_counts(&s, box)
	testing.expect_value(t, counts.total, 12)
	testing.expect_value(t, counts.selected, 12)

	fb := make([]u32, 640 * 360)
	defer delete(fb)
	baseline := make([]u32, len(fb))
	defer delete(baseline)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	old_tab, old_selected := app.panel_tab, app.panel_selected
	defer {
		app.panel_tab = old_tab
		app.panel_selected = old_selected
	}
	app.panel_tab = panellayout.TAB_ADD
	node := scene.find_node(&s, box)

	s.triangle_budget = 0
	polycount_ui_clear(fb)
	app.draw_tray(&c, &s, &h, box, node, "normal hint", false)
	copy(baseline, fb)

	s.triangle_budget = 1
	warning := scene.triangle_budget_warning(counts.total, counts.selected, s.triangle_budget)
	testing.expect(t, warning != "", "a box over budget 1 gets a warning")
	if warning == "" do return
	defer delete(warning)
	// The plain sentence fits the helper's four wrapped lines at the smallest window.
	bubble_x := panellayout.stamp_x(7) + 4
	inner_w := (640 - bubble_x - 4) - 28 - ui.SHADOW - 2 * ui.PAD
	lines: [4]string
	n := ui.wrap_text(warning, inner_w, lines[:])
	testing.expectf(t, n > 0 && n <= 4, "the budget sentence fits the helper bubble, got %d lines", n)

	polycount_ui_clear(fb)
	app.draw_tray(&c, &s, &h, box, node, "normal hint", false)
	diff := 0
	for y in panellayout.tray_y(360) ..< 360 {
		for x in 0 ..< 640 {
			if fb[y * 640 + x] != baseline[y * 640 + x] do diff += 1
		}
	}
	testing.expectf(t, diff > 0, "the helper shows the budget warning instead of the normal hint")
}
