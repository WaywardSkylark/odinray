// SPDX-License-Identifier: GPL-2.0-or-later
// The Level drawer's Things part: markers, and the chosen game's items under its own names.
package tests

import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:panellayout"
import "src:scene"
import "src:ui"

@(test)
each_game_lists_its_own_items_once :: proc(t: ^testing.T) {
	games := [?]int{app.GAME_Q1, app.GAME_Q2, app.GAME_Q3, app.GAME_OA, app.GAME_UT99, app.GAME_UT2004}
	for game in games {
		table := quake.item_table_for_game(app.item_game_for_index(game))
		classes := 0
		seen: [dynamic]string
		defer delete(seen)
		for k in scene.Item_Kind do if table[k] != "" {
			found := false
			for c in seen do if strings.equal_fold(c, table[k]) do found = true
			if !found do append(&seen, table[k])
		}
		buf: [len(scene.Item_Kind)]app.Game_Item
		for group in app.Item_Group {
			items := app.game_items(game, group, buf[:])
			for it, i in items {
				classes += 1
				testing.expectf(t, app.item_group(it.kind) == group && table[it.kind] != "", "%d %v: %s is in its group and is written", game, group, it.name)
				for other in items[i + 1:] do testing.expectf(t, other.name != it.name && !strings.equal_fold(table[other.kind], table[it.kind]), "%d: %s once", game, it.name)
				// it fits its list, the whole width less the arrow
				testing.expectf(t, ui.text_width(it.name) + 2 * ui.PAD + 14 <= panellayout.CONTENT_W, "%d: %s fits", game, it.name)
			}
			testing.expectf(t, len(items) * ui.ROW_H <= 720 / 2, "%d %v: the list is short", game, group)
		}
		testing.expectf(t, classes == len(seen), "game %d: every pickup it has is listed once (%d of %d)", game, classes, len(seen))
	}
	buf: [len(scene.Item_Kind)]app.Game_Item
	ut99 := app.game_items(app.GAME_UT99, .Weapons, buf[:])
	names: [dynamic]string
	defer delete(names)
	for it in ut99 do append(&names, it.name)
	joined := strings.join(names[:], ",", context.temp_allocator)
	testing.expectf(t, strings.contains(joined, "Flak Cannon") && !strings.contains(joined, "Shotgun"), "UT99 weapons by their own names: %s", joined)
	q1 := app.game_items(app.GAME_Q1, .Health, buf[:])
	testing.expectf(t, len(q1) == 1 && q1[0].name == "Health", "Quake has one health pickup: %v", q1)
	q3 := app.game_items(app.GAME_Q3, .Health, buf[:])
	testing.expectf(t, len(q3) == 4 && q3[0].name == "5 Health" && q3[3].name == "Mega Health", "Quake III's four, smallest first: %v", q3)
}

// One press and release on the Level drawer, with any open list drawn over it as the frame does.
@(private = "file")
level_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, x, y: int) -> scene.Node_ID {
	frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History) -> scene.Node_ID {
		c.modal = false   // as the main loop starts each frame
		sel := app.level_tab(c, s, h, 0, nil)
		ui.overlays(c)
		return sel
	}
	c.pointer = {x = x, y = y, down = true, pressed = true}
	a := frame(c, s, h)
	c.pointer = {x = x, y = y, released = true}
	b := frame(c, s, h)
	c.pointer = {x = -1, y = -1}
	last := frame(c, s, h)
	return a if a != 0 else b if b != 0 else last
}

@(test)
level_things_add_markers_and_the_games_items :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the drawer's part and item choice are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	part, group, item := app.level_part, app.level_item_group, app.level_item
	defer app.level_part, app.level_item_group, app.level_item = part, group, item
	app.level_part, app.level_item_group, app.level_item = .Things, .Health, 0

	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {3, 1, 5}, yaw = 0.4, pitch = 0.3, distance = 6, fov_y = 0.8}
	s.level.game = app.GAME_UT99
	h: scene.History
	defer scene.history_destroy(&h)
	W, H :: 1280, 720
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H, pointer = {x = -1, y = -1}}
	X := panellayout.content_x(c.w)
	mid :: panellayout.LEVEL_ROW_H / 2

	start := scene.find_node(&s, level_click(&c, &s, &h, X + 10, panellayout.LEVEL_START_Y + mid))
	is_start := false
	if start != nil do _, is_start = start.kind.(scene.Player_Start)
	testing.expect(t, is_start && start.xform.position == scene.Vec3{3, 0.75, 5}, "Player start, above the floor where the camera looks")
	room := scene.find_node(&s, level_click(&c, &s, &h, X + 10, panellayout.LEVEL_ROOM_Y + mid))
	testing.expect(t, room != nil && room.name == "Room", "Level room")
	pad := scene.find_node(&s, level_click(&c, &s, &h, X + 10, panellayout.LEVEL_LINKS_Y + mid))
	is_pad := false
	if pad != nil do _, is_pad = pad.kind.(scene.Jump_Pad)
	testing.expect(t, is_pad, "Jump pad")

	// Weapons, then UT99's Flak Cannon, then Add item: a Shotgun kind named as UT99 names it.
	level_click(&c, &s, &h, X + 10, panellayout.LEVEL_GROUP_Y + mid)   // open the group list
	testing.expect(t, c.open_id == app.LEVEL_GROUP_ID, "the group list opens")
	list := ui.dropdown_list_rect(&c, c.overlay)
	testing.expectf(t, list.y + list.h <= H - panellayout.TRAY_H, "the group list fits above the tray: %v", list)
	level_click(&c, &s, &h, list.x + 10, list.y + int(app.Item_Group.Weapons) * ui.ROW_H + ui.ROW_H / 2)
	testing.expect(t, app.level_item_group == .Weapons, "Weapons chosen")

	level_click(&c, &s, &h, X + 10, panellayout.LEVEL_ITEM_Y + mid)   // open the item list
	testing.expect(t, c.open_id == app.LEVEL_ITEM_ID, "the item list opens")
	list = ui.dropdown_list_rect(&c, c.overlay)
	testing.expectf(t, list.y + list.h <= H - panellayout.TRAY_H, "the item list fits above the tray: %v", list)
	// While it is open, resting on it over the rows below shows no hint from them.
	c.pointer = {x = list.x + 10, y = panellayout.LEVEL_ITEM_ADD_Y + mid}
	for i in 0 ..< 3 {
		c.time = f32(i) * 2
		c.modal = false
		app.level_tab(&c, &s, &h, 0, nil)
		ui.overlays(&c)
	}
	testing.expectf(t, c.tooltip_text == "" || !c.overlay.tip_active, "no hint covers the open list: %q", c.tooltip_text)
	buf: [len(scene.Item_Kind)]app.Game_Item
	items := app.game_items(app.GAME_UT99, .Weapons, buf[:])
	row := -1
	for it, i in items do if it.name == "Flak Cannon" do row = i
	level_click(&c, &s, &h, list.x + 10, list.y + row * ui.ROW_H + ui.ROW_H / 2)
	at := h.at
	added := scene.find_node(&s, level_click(&c, &s, &h, X + 10, panellayout.LEVEL_ITEM_ADD_Y + mid))
	kind: scene.Item
	is_item := false
	if added != nil do kind, is_item = added.kind.(scene.Item)
	testing.expectf(t, is_item && kind.kind == .Shotgun && added.name == "Flak Cannon", "Add item adds UT99's Flak Cannon: %v", added.name if added != nil else "")
	testing.expect(t, h.at == at + 1, "as one undo step")

	// Both parts fit their words at 1280x720, in both colour schemes.
	for palette in 0 ..< len(ui.LOOKS) {
		old := ui.current_palette()
		ui.set_palette(palette)
		defer ui.set_palette(old)
		for p in app.Level_Part {
			app.level_part = p
			d := ui.Context{framebuffer = fb, w = W, h = H, pointer = {x = -1, y = -1}}
			app.level_tab(&d, &s, &h, 0, nil)
			testing.expectf(t, d.labels_cut == 0, "%v: %q is cut", p, d.label_cut)
		}
	}
}
