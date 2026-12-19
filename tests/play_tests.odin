// SPDX-License-Identifier: GPL-2.0-or-later
// Play puts the exported level where the engine reads it. Only temp folders are written.
package tests

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import app "src:."
import "src:games/quake"

@(private = "file")
play_temp :: proc(t: ^testing.T, name: string) -> string {
	root := test_temp_path(t, strings.concatenate({"odinray-play-", name}, context.temp_allocator))
	_ = os.remove_all(root)
	testing.expect(t, os.make_directory_all(root) == nil)
	return root
}

@(private = "file")
put :: proc(dir, name: string) -> string {
	_ = os.make_directory_all(dir)
	p, _ := filepath.join({dir, name}, context.temp_allocator)
	_ = os.write_entire_file(p, transmute([]u8)string("an odinray level"))   // as an exported level carries the name
	return p
}

@(private = "file")
has :: proc(parts: ..string) -> bool {
	p, _ := filepath.join(parts, context.temp_allocator)
	return os.exists(p)
}

@(test)
play_q1_copies_bsp_into_maps_and_sets_basedir :: proc(t: ^testing.T) {
	root := play_temp(t, "q1")
	defer os.remove_all(root)
	out, _ := filepath.join({root, "scenes"}, context.temp_allocator)
	bsp := put(out, "room.bsp")
	game, _ := filepath.join({root, "Quake", "id1"}, context.temp_allocator)
	_ = os.make_directory_all(game)
	setup, ok, msg := quake.play_setup("q1", bsp, {game_dir = game})
	testing.expectf(t, ok, "play_setup failed: %s", msg)
	testing.expect(t, has(game, "maps", "room.bsp"))
	parent, _ := filepath.join({root, "Quake"}, context.temp_allocator)
	want := []string{"-basedir", parent, "+map", "room"}
	testing.expectf(t, slices_equal(setup.args, want), "args %v, want %v", setup.args, want)
	// The game's own folder, chosen instead of id1, finds id1 inside it.
	setup2, ok2, _ := quake.play_setup("q1", bsp, {game_dir = parent})
	testing.expect(t, ok2 && setup2.copied_to == setup.copied_to)
}

@(test)
play_q2_copies_bsp_and_wal_textures :: proc(t: ^testing.T) {
	root := play_temp(t, "q2")
	defer os.remove_all(root)
	out, _ := filepath.join({root, "scenes"}, context.temp_allocator)
	bsp := put(out, "room.bsp")
	tex, _ := filepath.join({out, "textures", "odinray_room"}, context.temp_allocator)   // the level's own folder
	put(tex, "mat0.wal")
	game, _ := filepath.join({root, "q2", "baseq2"}, context.temp_allocator)
	_ = os.make_directory_all(game)
	setup, ok, msg := quake.play_setup("q2", bsp, {game_dir = game})
	testing.expectf(t, ok, "play_setup failed: %s", msg)
	testing.expect(t, has(game, "maps", "room.bsp"))
	testing.expect(t, has(game, "textures", "odinray_room", "mat0.wal"))
	parent, _ := filepath.join({root, "q2"}, context.temp_allocator)
	want := []string{"+set", "basedir", parent, "+map", "room"}
	testing.expectf(t, slices_equal(setup.args, want), "args %v, want %v", setup.args, want)
}

@(test)
play_q3_and_oa_copy_pk3_into_the_engine_home :: proc(t: ^testing.T) {
	root := play_temp(t, "q3")
	defer os.remove_all(root)
	out, _ := filepath.join({root, "scenes"}, context.temp_allocator)
	bsp, _ := filepath.join({out, "room.bsp"}, context.temp_allocator)
	put(out, "room.pk3")
	home, _ := filepath.join({root, "home"}, context.temp_allocator)
	appdata, _ := filepath.join({root, "appdata"}, context.temp_allocator)

	setup, ok, msg := quake.play_setup("q3", bsp, {home = home})
	testing.expectf(t, ok, "q3: %s", msg)
	testing.expect(t, has(home, ".q3a", "baseq3", "room.pk3"))
	q3home, _ := filepath.join({home, ".q3a"}, context.temp_allocator)
	want := []string{"+set", "fs_homepath", q3home, "+set", "sv_pure", "0", "+devmap", "room"}
	testing.expectf(t, slices_equal(setup.args, want), "args %v, want %v", setup.args, want)

	_, ok, msg = quake.play_setup("oa", bsp, {home = home})
	testing.expectf(t, ok, "oa: %s", msg)
	testing.expect(t, has(home, ".openarena", "baseoa", "room.pk3"))

	_, ok, msg = quake.play_setup("oa", bsp, {home = home, flatpak = "ws.openarena.OpenArena"})
	testing.expectf(t, ok, "oa flatpak: %s", msg)
	testing.expect(t, has(home, ".var", "app", "ws.openarena.OpenArena", ".openarena", "baseoa", "room.pk3"))

	// A flatpak whose game files are in its data folder (ioquake3) gets the level there, and that
	// folder as its home, so the engine still finds pak0.pk3.
	pak_dir, _ := filepath.join({home, ".var", "app", "org.ioquake3.ioquake3", "data", "baseq3"}, context.temp_allocator)
	put(pak_dir, "pak0.pk3")
	setup, ok, msg = quake.play_setup("q3", bsp, {home = home, flatpak = "org.ioquake3.ioquake3"})
	testing.expectf(t, ok, "q3 flatpak: %s", msg)
	testing.expect(t, has(home, ".var", "app", "org.ioquake3.ioquake3", "data", "baseq3", "room.pk3"), "the level goes beside pak0.pk3")
	data_home, _ := filepath.join({home, ".var", "app", "org.ioquake3.ioquake3", "data"}, context.temp_allocator)
	testing.expectf(t, len(setup.args) > 2 && setup.args[2] == data_home, "home is the data folder: %v", setup.args)

	_, ok, msg = quake.play_setup("q3", bsp, {appdata = appdata, windows = true})
	testing.expectf(t, ok, "q3 windows: %s", msg)
	testing.expect(t, has(appdata, "Quake3", "baseq3", "room.pk3"))
	_, ok, msg = quake.play_setup("oa", bsp, {appdata = appdata, windows = true})
	testing.expect(t, ok && has(appdata, "OpenArena", "baseoa", "room.pk3"))
}

@(test)
play_says_what_is_missing :: proc(t: ^testing.T) {
	root := play_temp(t, "missing")
	defer os.remove_all(root)
	out, _ := filepath.join({root, "scenes"}, context.temp_allocator)
	bsp := put(out, "room.bsp")
	_, ok, msg := quake.play_setup("q1", bsp, {})
	testing.expect(t, !ok && strings.contains(msg, "game folder"))
	_, ok, msg = quake.play_setup("q3", bsp, {})   // no .pk3 exported
	testing.expect(t, !ok && strings.contains(msg, "Export the level first"))
	put(out, "room.pk3")
	_, ok, msg = quake.play_setup("q3", bsp, {})   // no HOME
	testing.expect(t, !ok && strings.contains(msg, "HOME"))
	_, ok, msg = quake.play_setup("q3", bsp, {windows = true})
	testing.expect(t, !ok && strings.contains(msg, "APPDATA"))
}

// A fake engine gets the arguments Play builds, and finds the level where they point.
@(test)
play_fake_engine_reads_the_copied_level :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows do return
	root := play_temp(t, "engine")
	defer os.remove_all(root)
	out, _ := filepath.join({root, "scenes"}, context.temp_allocator)
	bsp := put(out, "room.bsp")
	game, _ := filepath.join({root, "Quake", "id1"}, context.temp_allocator)
	_ = os.make_directory_all(game)
	setup, ok, _ := quake.play_setup("q1", bsp, {game_dir = game})
	testing.expect(t, ok)
	// Like Quakespasm: read <basedir>/id1/maps/<map>.bsp.
	engine := put(root, "fake-engine")
	_ = os.write_entire_file(engine, transmute([]u8)string("#!/bin/sh\n[ \"$1\" = -basedir ] && [ \"$3\" = +map ] && cat \"$2/id1/maps/$4.bsp\"\n"))
	_ = os.chmod(engine, {.Read_User, .Write_User, .Execute_User})
	cmd := make([dynamic]string, context.temp_allocator)
	append(&cmd, engine)
	append(&cmd, ..setup.args)
	state, stdout, _, err := os.process_exec({command = cmd[:]}, context.temp_allocator)
	testing.expectf(t, err == nil && state.exit_code == 0, "fake engine: %v, exit %d", err, state.exit_code)
	testing.expectf(t, string(stdout) == "an odinray level", "fake engine read %q", string(stdout))
}

@(private = "file")
slices_equal :: proc(a, b: []string) -> bool {
	if len(a) != len(b) do return false
	for x, i in a do if x != b[i] do return false
	return true
}

// Play twice: the first game's handle is kept along with the second's, and each is reaped (its
// handle closed) when that game exits, instead of the first being forgotten.
@(test)
every_played_game_is_reaped :: proc(t: ^testing.T) {
	start :: proc() -> (os.Process, bool) {
		when ODIN_OS == .Windows {
			cmd := []string{"C:\\Windows\\System32\\cmd.exe", "/c", "exit"}
		} else {
			cmd := []string{"/bin/sh", "-c", "exit 0"}
		}
		p, err := os.process_start(os.Process_Desc{command = cmd})
		return p, err == nil
	}
	for _ in 0 ..< 2 {
		p, ok := start()
		testing.expect(t, ok, "a stand-in game starts")
		if !ok do return
		app.track_engine_process(p)
	}
	testing.expect(t, app.engine_is_running(), "both are tracked")
	since := time.tick_now()
	for app.engine_is_running() && time.tick_since(since) < 5 * time.Second {
		app.poll_engine_process()
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, !app.engine_is_running(), "both are reaped once they exit")
}
