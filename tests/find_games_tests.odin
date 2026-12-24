// SPDX-License-Identifier: GPL-2.0-or-later
// Finding the games: folders with only the one file each game is known by, and the presses that set them.
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games"
import "src:panellayout"
import "src:scene"
import "src:sound"
import "src:ui"

@(private = "file")
fg_touch :: proc(path: string) {
	_ = os.make_directory_all(path[:strings.last_index_byte(path, '/')])
	_ = os.write_entire_file(path, []u8{0})
}

@(private = "file")
fg_begin :: proc(t: ^testing.T, name: string) -> (root: string) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	root = test_temp_path(t, name)
	app.folds_settings_path = ""
	return
}
@(private = "file")
fg_end :: proc() {
	games.find_end()
	for i in 0 ..< len(games.CORES) do games.set_folder(i, "")
	app.settings_page = {}
	app.library_close()
	app.folds_settings_path = ""
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

@(test)
games_are_found_and_only_offered :: proc(t: ^testing.T) {
	root := fg_begin(t, "findgames")
	defer fg_end()
	want := [?]string{"one/Quake", "one/Quake 2", "one/Quake 3 Arena", "two/openarena", "two/UnrealTournament", "two/UT2004"}
	for mark, i in ([?]string{"Id1/PAK0.PAK", "baseq2/pak0.pak", "baseq3/pak0.pk3", "baseoa/pak0.pk3", "System/Botpack.u", "system/xgame.u"}) do fg_touch(fmt.tprintf("%s/%s/%s", root, want[i], mark))
	fg_touch(fmt.tprintf("%s/two/Unreal/System/Core.u", root))   // another game with the same folders
	places := []string{fmt.tprintf("%s/none", root), fmt.tprintf("%s/one", root), fmt.tprintf("%s/two", root)}
	testing.expect(t, !games.missing(0) && games.offer(0) == "", "nothing is said before a search")
	games.find_in(places)
	for w, i in want {
		testing.expectf(t, strings.has_suffix(games.offer(i), w) && games.missing(i), "%s: %q", games.CORES[i].name, games.offer(i))
		testing.expectf(t, games.folder_of(i) == "", "%s is not set by itself", games.CORES[i].name)
	}
	// set, to the folder the packages are in or to the game's: no longer missing, and nothing to offer
	games.set_folder(0, strings.concatenate({root, "/one/Quake/Id1"}, context.temp_allocator))
	games.set_folder(1, strings.concatenate({root, "/one/Quake 2"}, context.temp_allocator))
	testing.expect(t, games.offer(1) == "" && !games.missing(1), "right after it is set")
	games.find_in(places)
	testing.expect(t, games.offer(0) == "" && !games.missing(0) && games.offer(1) == "" && !games.missing(1) && games.offer(2) != "", "and after the next search")
	games.set_folder(1, "/gone")
	games.find_in(places)
	testing.expect(t, games.offer(1) != "", "a folder that isn't there any more")

	// where Linux engines keep a player's own files, also inside a Flatpak
	home := strings.concatenate({root, "/home"}, context.temp_allocator)
	theirs := [?]string{".quakespasm", ".var/app/org.two.Two/.yq2", ".var/app/org.three.three/data/q3a", ".openarena"}
	for mark, i in ([?]string{"id1/pak0.pak", "baseq2/pak0.pak", "baseq3/pak0.pk3", "baseoa/pak0.pk3"}) do fg_touch(fmt.tprintf("%s/%s/%s", home, theirs[i], mark))
	for i in 0 ..< len(games.CORES) do games.set_folder(i, "")
	games.find_in({}, home)
	for w, i in theirs do testing.expectf(t, strings.has_suffix(games.offer(i), w), "%s: %q", games.CORES[i].name, games.offer(i))

	steam := games.steam_libraries("\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"C:\\\\Program Files (x86)\\\\Steam\"\n\t\t\"label\"\t\t\"\"\n\t\t\"totalsize\"\t\t\"0\"\n\t}\n\t\"1\"\t\t\"/mnt/games\"\n\t\"apps\"\t\t\"a/b\"\n}\n")
	testing.expectf(t, len(steam) == 2 && steam[0] == "C:/Program Files (x86)/Steam" && steam[1] == "/mnt/games", "Steam's libraries, in its new list and its old one: %v", steam)
}

@(test)
found_game_is_set_with_one_press :: proc(t: ^testing.T) {
	root := fg_begin(t, "findpress")
	defer fg_end()
	fg_touch(fmt.tprintf("%s/games/UnrealTournament/System/Botpack.u", root))
	fg_touch(fmt.tprintf("%s/games/quake/id1/pak0.pak", root))
	at := games.index_of("ut99")
	app.library_open()
	defer app.library_close()
	games.find_in({fmt.tprintf("%s/games", root)})
	app.folds_settings_path = fmt.tprintf("%s/settings.txt", root)
	defer app.folds_settings_path = ""

	W, H :: 640, 360
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H}
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	old_tab := app.panel_tab
	defer app.panel_tab = old_tab
	app.panel_tab = panellayout.TAB_ADD
	app.library.tab = app.panel_tab
	press :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, x, y: int) {
		for k in 0 ..< 3 {
			c.pointer = {x = x, y = y, down = k == 0, pressed = k == 0, released = k == 1}
			app.draw_panel(c, s, h, 0)
		}
	}
	x := panellayout.content_x(W)
	row := app.LIBRARY_GRID_Y + 9
	press(&c, &s, &h, 2, 2)
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
	press(&c, &s, &h, x + panellayout.CONTENT_W - 9, row)   // not Quake
	testing.expect(t, games.folder_of(0) == "", "passed over")
	press(&c, &s, &h, x + 20, row)
	testing.expectf(t, strings.has_suffix(games.own_folder(at), "UnrealTournament"), "the next one is used: %q", games.own_folder(at))
	testing.expectf(t, strings.contains(string(app.edit_message), "UT99"), "and it says so: %s", app.edit_message)
	kept, _ := sound.read_settings(app.folds_settings_path)
	testing.expect(t, sound.settings_core_folder(&kept, "ut99") == games.own_folder(at) && sound.settings_core_folder(&kept, "q1") == "", "it is remembered, and nothing else is")
	games.find_in({fmt.tprintf("%s/games", root)})

	// With none left to offer, the first thing in the list leads to the settings.
	press(&c, &s, &h, x + 20, row)
	testing.expect(t, app.settings_page.open && app.settings_page.group == int(app.Setting_Group.Games) + 1, "Add a game... opens the games' settings")

	// There Quake's row still has its button.
	r := app.settings_page_rect(W, H)
	app.settings_page.search_len = copy(app.settings_page.search[:], "quake")   // its row comes first
	for k in 0 ..< 3 {
		c.pointer = {x = r.x + r.w - 12 - app.SETTINGS_DEFAULT_W - 4 - app.SETTINGS_CONTROL_W + 10, y = r.y + app.SETTINGS_HEAD_H + app.SETTINGS_GROUP_H + 10, down = k == 0, pressed = k == 0, released = k == 1}
		app.draw_settings_page(&c)
	}
	testing.expectf(t, strings.has_suffix(games.own_folder(0), "games/quake"), "Use it, in the settings: %q", games.own_folder(0))
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
}
