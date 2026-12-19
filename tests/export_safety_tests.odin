// SPDX-License-Identifier: GPL-2.0-or-later
// Export and Play never replace a file odinray did not write; a compiler that hangs is killed
// when its job is stopped; the boolean row only offers solid shapes. Only temp folders are written.
package tests

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import "src:games/quake"
import "src:levels"
import "src:scene"
import app "src:."

@(private = "file")
safety_temp :: proc(t: ^testing.T, name: string) -> string {
	root := test_temp_path(t, strings.concatenate({"odinray-safety-", name}, context.temp_allocator))
	_ = os.remove_all(root)
	testing.expect(t, os.make_directory_all(root) == nil)
	return root
}

@(private = "file")
write_text :: proc(dir, name, text: string) -> string {
	p, _ := filepath.join({dir, name}, context.temp_allocator)
	_ = os.write_entire_file(p, transmute([]u8)text)
	return p
}

@(private = "file")
read_text :: proc(path: string) -> string {
	data, _ := os.read_entire_file(path, context.temp_allocator)
	return string(data)
}

@(test)
export_keeps_files_odinray_did_not_write :: proc(t: ^testing.T) {
	root := safety_temp(t, "export")
	defer os.remove_all(root)
	outputs := []string{".bsp", ".wad"}
	// Nothing there yet: export may write.
	ok, msg := quake.level_files_ours(root, "new", outputs)
	testing.expect(t, ok && msg == "")
	// Someone's own castle.map, or a lone e1m1.bsp or .wad: refused, with the file named.
	write_text(root, "castle.map", "{\n\"classname\" \"worldspawn\"\n}\n")
	ok, msg = quake.level_files_ours(root, "castle", outputs)
	testing.expectf(t, !ok && strings.contains(msg, "castle.map"), "a foreign .map is refused: %s", msg)
	delete(msg)
	write_text(root, "e1m1.bsp", "BSP")
	ok, msg = quake.level_files_ours(root, "e1m1", outputs)
	testing.expectf(t, !ok && strings.contains(msg, "e1m1.bsp"), "a .bsp with no .map is refused: %s", msg)
	delete(msg)
	write_text(root, "start.wad", "WAD2")
	ok, msg = quake.level_files_ours(root, "start", outputs)
	testing.expect(t, !ok)
	delete(msg)
	// odinray's own .map, and so its .bsp beside it: export may replace them.
	write_text(root, "mine.map", strings.concatenate({quake.MAP_MARK, "{\n}\n"}, context.temp_allocator))
	write_text(root, "mine.bsp", "BSP")
	ok, msg = quake.level_files_ours(root, "mine", outputs)
	testing.expect(t, ok && msg == "")
	// odinray 1.0 wrote no mark: its maps are known by their own texture names (as 1.0 wrote them).
	write_text(root, "old3.map", "{\n\"classname\" \"worldspawn\"\n{\n( -153.6 162.56 84.8 ) ( -121.6 162.56 84.8 ) ( -153.6 162.56 116.8 ) odinray/mat2 0 0 0 1 1 0 0 0\n")
	write_text(root, "old3.bsp", "IBSP")
	ok, msg = quake.level_files_ours(root, "old3", outputs)
	testing.expectf(t, ok, "a 1.0 Quake II/III level is replaced: %s", msg)
	write_text(root, "old1.map", "{\n\"classname\" \"worldspawn\"\n\"wad\" \"old1.wad\"\n\"_sunlight\" \"200\"\n{\n( -216.2 144.3 84.8 ) ( -222.4 112.9 84.8 ) ( -216.2 144.3 116.8 ) mat1 0 0 0 1 1\n")
	ok, msg = quake.level_files_ours(root, "old1", outputs)
	testing.expectf(t, ok, "a 1.0 Quake level is replaced: %s", msg)
	write_text(root, "theirs.map", "{\n\"classname\" \"worldspawn\"\n\"wad\" \"gfx.wad\"\n{\n( 0 0 0 ) ( 1 0 0 ) ( 0 1 0 ) mat1 0 0 0 1 1\n")
	ok, msg = quake.level_files_ours(root, "theirs", outputs)
	testing.expect(t, !ok, "a map naming another wad is still someone else's")
	delete(msg)

	// The real export stops before writing anything over the foreign .map.
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	castle, _ := filepath.join({root, "castle.bsp"}, context.temp_allocator)
	exported, why := quake.export_level(&lvl, castle)
	testing.expect(t, !exported)
	delete(why)
	testing.expect(t, strings.has_prefix(read_text(strings.concatenate({root, "/castle.map"}, context.temp_allocator)), "{"), "castle.map is untouched")
}

@(test)
written_map_starts_with_the_mark :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	res := quake.build_map(&lvl, "x.wad")
	defer delete(res.text)
	testing.expect(t, strings.has_prefix(res.text, quake.MAP_MARK))
	testing.expect(t, strings.contains(res.text, "\"_generator\" \"odinray\""), "the .bsp carries the name too")
}

@(test)
play_keeps_game_files_it_did_not_copy :: proc(t: ^testing.T) {
	root := safety_temp(t, "play")
	defer os.remove_all(root)
	out, _ := filepath.join({root, "scenes"}, context.temp_allocator)
	_ = os.make_directory_all(out)
	bsp := write_text(out, "pak0.bsp", "an odinray level")
	game, _ := filepath.join({root, "Quake", "id1"}, context.temp_allocator)
	maps, _ := filepath.join({game, "maps"}, context.temp_allocator)
	_ = os.make_directory_all(maps)
	theirs := write_text(maps, "pak0.bsp", "id's own map")
	_, ok, msg := quake.play_setup("q1", bsp, {game_dir = game})
	testing.expectf(t, !ok && strings.contains(msg, "not an odinray level"), "a game's map is kept: %s", msg)
	testing.expect(t, read_text(theirs) == "id's own map")
	// One odinray copied before is replaced.
	_ = os.write_entire_file(theirs, transmute([]u8)string("an older odinray level"))
	_, ok, _ = quake.play_setup("q1", bsp, {game_dir = game})
	testing.expect(t, ok && read_text(theirs) == "an odinray level")

	// Quake III: the home folder's pak0.pk3 is kept.
	pk3 := write_text(out, "pak0.pk3", "textures/odinray_pak0/mat0.tga")
	home, _ := filepath.join({root, "home"}, context.temp_allocator)
	base, _ := filepath.join({home, ".q3a", "baseq3"}, context.temp_allocator)
	_ = os.make_directory_all(base)
	their_pk3 := write_text(base, "pak0.pk3", "PK id's data")
	_, ok, msg = quake.play_setup("q3", strings.concatenate({out, "/pak0.bsp"}, context.temp_allocator), {home = home})
	testing.expectf(t, !ok && strings.contains(msg, "not an odinray level"), "the home pak0.pk3 is kept: %s", msg)
	testing.expect(t, read_text(their_pk3) == "PK id's data")
	_ = pk3
}

@(private = "file")
stop_now :: proc() -> bool { return true }

// A compiler that hangs is killed once its job is asked to stop, instead of blocking the worker
// (and with it Cancel and quitting).
@(test)
hung_tool_is_killed_on_stop :: proc(t: ^testing.T) {
	quake.tool_stop = stop_now
	defer quake.tool_stop = nil
	start := time.now()
	when ODIN_OS == .Windows {
		ok, msg := quake.run_tool("C:\\Windows\\System32\\ping.exe", "ping", {"-n", "30", "127.0.0.1"}, "")
	} else {
		ok, msg := quake.run_tool("/bin/sleep", "sleep", {"30"}, "")
	}
	testing.expectf(t, !ok && msg == "export canceled", "stopped: %s", msg)
	delete(msg)
	testing.expect(t, time.since(start) < 5 * time.Second, "killed, not waited for")
	// Without a stop the tool runs to the end, and its output still names the error.
	quake.tool_stop = nil
	// (On Windows the tool writes to the log only if the log's handle is inheritable.)
	when ODIN_OS == .Windows {
		ok, msg = quake.run_tool("C:\\Windows\\System32\\cmd.exe", "cmd", {"/c", "echo *** ERROR: bad brush & exit 1"}, "")
	} else {
		ok, msg = quake.run_tool("/bin/sh", "sh", {"-c", "echo '*** ERROR: bad brush'; exit 1"}, "")
	}
	testing.expectf(t, !ok && strings.contains(msg, "bad brush"), "the error line is read: %s", msg)
	delete(msg)
}

// ericw-tools print a banner line and the message below it: the message is what is shown.
@(test)
error_banner_gives_the_line_below :: proc(t: ^testing.T) {
	text := "---- LoadMapFile ----\r\n************ ERROR ************\r\nparse_plane_def: broken.map[line 5]: Invalid brush plane format\r\n"
	testing.expect_value(t, quake.find_error_line(text), "parse_plane_def: broken.map[line 5]: Invalid brush plane format")
}

@(test)
boolean_row_takes_solid_shapes_only :: proc(t: ^testing.T) {
	kinds := []scene.Node_Kind{scene.Jump_Pad{}, scene.Teleporter{}, scene.Arrival{}, scene.Player_Start{}, scene.Lamp{}, scene.Item{}}
	for k in kinds {
		n := scene.Node{kind = k}
		testing.expectf(t, !app.can_combine(&n), "%v is not offered", k)
	}
	box := scene.Node{kind = scene.Shape(scene.Box{size = {1, 1, 1}})}
	testing.expect(t, app.can_combine(&box), "a box is")
}
