// SPDX-License-Identifier: GPL-2.0-or-later
// The settings page: every setting is on it, can be changed, found by a search and put back to its
// default, all of it kept in the file, where lines of a newer odinray stay as they are.
package tests

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games"
import "src:sound"
import "src:trace"
import "src:ui"

@(test)
settings_file_keeps_lines_it_does_not_know :: proc(t: ^testing.T) {
	path := test_temp_path(t, "unknown-settings.txt")
	old := "# mine\nenabled=true\nwheel_backwards=yes # later\ngame_folder_q2=/games/q2;1\nrender_quality=fine\nrender_size=4k\n"
	_ = os.make_directory_all(filepath.dir(path))
	testing.expect(t, os.write_entire_file(path, transmute([]u8)old) == nil, "written")
	settings, ok := sound.read_settings(path)
	testing.expect(t, ok && settings.render_quality == int(trace.Quality.Fine) && settings.render_size == int(app.Render_Size.UHD), "quality and size are read")
	settings.render_quality, settings.render_size, settings.show_speed = 1, 0, true
	for _ in 0 ..< 2 do testing.expect(t, sound.save_settings(path, settings), "saved")
	now, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(now), "enabled=true\ngame_folder_q2=/games/q2;1\nshow_speed=true\n# mine\nwheel_backwards=yes # later\n")
	testing.expect(t, len(sound.RENDER_QUALITY_KEYS) == len(trace.Quality) && len(sound.RENDER_SIZE_KEYS) == len(app.Render_Size), "a word for each")
}

@(test)
settings_page_changes_finds_and_resets :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the settings are program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	path := test_temp_path(t, "page-settings.txt")
	_ = os.make_directory_all(filepath.dir(path))
	old_path := app.folds_settings_path
	app.folds_settings_path = path
	sounds := sound.is_enabled()
	defer {
		for s in app.SETTINGS do for at in 0 ..< max(s.places, 1) do app.setting_reset(s, at)
		sound.set_enabled(sounds)
		app.folds_settings_path = old_path
		app.settings_page = {}
	}
	for s in app.SETTINGS do for at in 0 ..< max(s.places, 1) do app.setting_reset(s, at)

	// Everything the program remembers is on the page: changed away from its default there, each
	// leaves a line in the file, and Default takes the line away again.
	plain, _ := sound.read_settings(path)
	for s in app.SETTINGS {
		testing.expectf(t, !app.setting_changed(s), "%s starts at its default", s.name)
		if s.set == nil do continue
		s.set(1 if s.standard == 0 else 0)
		testing.expectf(t, app.setting_changed(s), "%s changes", s.name)
		changed, _ := sound.read_settings(path)
		testing.expectf(t, changed != plain, "%s is remembered", s.name)
		app.setting_reset(s)
		back, _ := sound.read_settings(path)
		same := back
		same.palette, same.palette_len = plain.palette, plain.palette_len   // the default colours may be named
		testing.expectf(t, !app.setting_changed(s) && same == plain, "%s goes back", s.name)
	}
	folder := test_temp_path(t, "")
	app.set_export_folder(.Pictures, folder)
	app.set_export_folder(.Odinray, folder)
	app.set_library_folder("/somewhere", 2)
	app.game_len, app.engine_len = copy(app.game_buf[:], "/games/q1"), copy(app.engine_buf[:], "/bin/engine")
	app.save_level_paths_to(path, "/games/q1", "/bin/engine")
	testing.expect(t, app.set_core_folder(2, folder), "a game's own folder is kept")
	paths := 0
	for s in app.SETTINGS do if s.clear != nil do for at in 0 ..< max(s.places, 1) do if app.setting_changed(s, at) {
		paths += 1
		app.setting_reset(s, at)
		testing.expectf(t, s.path(at) == "", "%s is cleared", s.name)
	}
	testing.expectf(t, paths == 6, "both export folders, a library folder, the game folder, a game's own and the engine: %d", paths)
	cleared, _ := sound.read_settings(path)
	testing.expect(t, sound.settings_game_folder(&cleared) == "" && sound.settings_engine(&cleared) == "" && cleared.library_folder_lens == {} && cleared.core_folders == {}, "in the file too")

	// Search: names, help and groups, all the words, in any case.
	look :: proc(text: string) -> int {
		app.settings_page.search_len = copy(app.settings_page.search[:], text)
		return len(app.settings_rows())
	}
	app.settings_open()
	all := look("")
	testing.expectf(t, all == len(app.SETTINGS) + sound.LIBRARY_FOLDERS_MAX - 1 + len(games.CORES) - 1, "all, and a row for each library folder and game: %d", all)
	testing.expect(t, look("AUTOSAVE") == 1 && look("crash") == 1 && look("render size") == 1 && look("zzz") == 0 && look("ut2004") == 1, "found by name and by what it is for")
	look("")
	app.settings_open_at(.Files)
	testing.expect(t, len(app.settings_rows()) == 2, "one group")
}

@(test)
settings_page_fits_and_clicks :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old_path := app.folds_settings_path
	app.folds_settings_path = ""
	defer {
		app.folds_settings_path = old_path
		app.set_autosave_choice(2)
		app.set_show_speed(false)
		app.settings_page = {}
	}
	for size in ([2][2]int{{640, 360}, {768, 432}}) {
		fb := make([]u32, size.x * size.y)
		defer delete(fb)
		c := ui.Context{framebuffer = fb, w = size.x, h = size.y}
		r := app.settings_page_rect(size.x, size.y)
		for s in app.SETTINGS {
			testing.expectf(t, ui.text_width(s.help) <= r.w - 12 - 6 - 4, "%s: the help fits at %v", s.name, size)
			for name in s.choices do testing.expectf(t, ui.text_width(name) <= app.SETTINGS_CONTROL_W - 20, "%s: %s fits", s.name, name)
			names := r.w - 12 - 6 - app.SETTINGS_DEFAULT_W - app.SETTINGS_CONTROL_W - 8
			for at in 0 ..< max(s.places, 1) do testing.expectf(t, ui.text_width(app.setting_name(s, at)) <= names, "%s fits beside its control", app.setting_name(s, at))
		}
		app.settings_open()
		for _ in 0 ..< 40 {   // down the whole list
			app.draw_settings_page(&c)
			c.pointer = {x = r.x + 20, y = r.y + 100, wheel = -1}
		}
		testing.expectf(t, c.labels_cut == 0, "%v: %q is cut", size, c.label_cut)
		testing.expect(t, app.settings_page.scroll > 0, "the wheel goes down the list")

		// Plotter lies over the next row's own list button: the click picks it and does nothing else.
		press :: proc(c: ^ui.Context, x, y: int) {
			for k in 0 ..< 3 {
				c.pointer = {x = x, y = y, down = k == 0, pressed = k == 0, released = k == 1}
				app.draw_settings_page(c)
				ui.overlays(c)
			}
		}
		app.settings_open()
		app.set_palette_choice(0)
		row := r.y + app.SETTINGS_HEAD_H + app.SETTINGS_GROUP_H + 10
		list_x := r.x + r.w - 12 - app.SETTINGS_DEFAULT_W - 60
		press(&c, list_x, row)
		press(&c, list_x, row + 9 + ui.ROW_H + ui.ROW_H / 2)
		testing.expect(t, ui.current_palette() == 1 && c.open_id == 0, "Plotter is picked, and no other list opens")
		app.set_palette_choice(0)
		// Place Autosave at the bottom without clicking through other rows. Changing
		// the fold switches while searching for a list would move the page itself.
		rows := app.settings_rows()
		y_offset := app.SETTINGS_HEAD_H
		for entry, i in rows {
			setting := app.SETTINGS[entry.setting]
			if i == 0 || setting.group != app.SETTINGS[rows[i-1].setting].group do y_offset += app.SETTINGS_GROUP_H
			if setting.group == .Autosave do break
			y_offset += app.SETTINGS_ROW_H
			if setting.path != nil do y_offset += app.SETTINGS_PATH_H
		}
		app.settings_page.scroll = y_offset - (r.h - 28)
		press(&c, list_x, r.y + r.h - 18)
		testing.expect(t, c.open_id != 0, "a list near the bottom was opened")
		o := c.overlay
		testing.expectf(t, o.rect.y + o.rect.h + o.count * ui.ROW_H <= o.clip.y + o.clip.h, "the whole list shows: %v in %v", o.rect, o.clip)
		ui.menu_close(&c)

		// The Speed box's switch and its Default, clicked where they are drawn.
		app.settings_open_at(.Speed)
		click :: proc(c: ^ui.Context, x, y: int) {
			for k in 0 ..< 2 {
				c.pointer = {x = x, y = y, down = k == 0, pressed = k == 0, released = k == 1}
				app.draw_settings_page(c)
			}
		}
		y := r.y + app.SETTINGS_HEAD_H + app.SETTINGS_GROUP_H + 10
		right := r.x + r.w - 12
		click(&c, right - app.SETTINGS_DEFAULT_W - 30, y)
		testing.expect(t, app.show_speed, "On")
		click(&c, right - 20, y)
		testing.expect(t, !app.show_speed, "Default puts it back")
		app.draw_settings_page(&c)
		click(&c, right - 20, r.y + 10)
		testing.expect(t, !app.settings_page.open, "Close")
	}
}
