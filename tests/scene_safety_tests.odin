// SPDX-License-Identifier: GPL-2.0-or-later
// Work that can't be lost: autosaves and bringing them back, damaged files, older versions.
package tests

import "base:runtime"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import app "src:."
import "src:autosave"
import "src:games/unreal"
import "src:levels"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:sound"
import "src:texture"
import "src:ui"
import "src:unsaved"

@(private = "file")
nobody_runs :: proc(pid: int) -> bool { return false }

// A scene with one of each thing that has a file of its own: an edited model with a painted
// picture on it, a material's painted picture and a sculpted terrain.
@(private = "file")
rich_scene :: proc(t: ^testing.T, name: string) -> scene.Scene {
	s := scene.default_scene()
	m: scene.Mesh
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	_ = scene.mesh_add_face(&m, {0, 1, 2}, [][2]f32{{0, 0}, {1, 0}, {0, 1}}, 0)
	append(&m.groups, strings.clone("part"))
	paint := strings.concatenate({"paint:", name, "-part"}, context.temp_allocator)
	append(&m.group_images, strings.clone(paint))
	_ = texture.texture_register_painted(paint, 2, 2, painted({255, 0, 0, 255}))
	id := scene.add_mesh(&s, m)
	picture := strings.concatenate({"paint:", name, "-wall"}, context.temp_allocator)
	_ = texture.texture_register_painted(picture, 2, 2, painted({0, 255, 0, 255}))
	wall := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1, pattern = {kind = .Picture, picture = scene.picture_intern(picture), scale = 1}})
	scene.add_node(&s, "Model", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, 0)
	scene.add_node(&s, "Wall", scene.Shape(scene.Box{size = {1, 2, 3}}), {4, 1, 0}, wall)
	hf := scene.Heightfield{res = {3, 3}, size = {8, 2, 8}, seed = 7, roughness = 0.5, sculpted = true, samples = make([]f32, 9)}
	hf.samples[4] = 0.75
	scene.add_node(&s, "Hill", scene.Shape(hf), {0, 0, 9}, 0)
	return s
}

@(private = "file")
painted :: proc(c: [4]u8) -> []u8 {
	px := make([]u8, 16)
	for i in 0 ..< 16 do px[i] = c[i % 4]
	return px
}

// Whether s holds what rich_scene made, reading its pictures from their files.
@(private = "file")
expect_rich :: proc(t: ^testing.T, s: ^scene.Scene, when_: string) {
	if !testing.expectf(t, len(s.nodes) == 5 && len(s.meshes) == 1, "%s: all five things are there: %d", when_, len(s.nodes)) do return
	testing.expectf(t, len(s.meshes[0].positions) == 3, "%s: the model is there", when_)
	tex, ok, message := texture.load_mesh_group(&s.meshes[0], 0)
	testing.expectf(t, ok && tex.pixels[0] == 255 && tex.pixels[1] == 0, "%s: with its painted picture: %s", when_, message)
	wall := scene.picture_name(s.materials[int(s.nodes[3].material)].pattern.picture)
	tex, ok, message = texture.texture_load(wall)
	testing.expectf(t, ok && tex.pixels[0] == 0 && tex.pixels[1] == 255, "%s: the wall's picture reads: %s", when_, message)
	hf, _ := scene.as_heightfield(s.nodes[4])
	testing.expectf(t, len(hf.samples) == 9 && hf.samples[4] == 0.75, "%s: the hill is as it was sculpted", when_)
}

@(private = "file")
count_files :: proc(dir: string) -> int {
	files, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	n := 0
	for f in files do if f.type == .Regular do n += 1
	return n
}

@(private = "file")
fresh_folder :: proc(t: ^testing.T, name: string) -> string {
	path := test_temp_path(t, name)
	_ = os.remove_all(path)
	testing.expect(t, os.make_directory_all(path) == nil, "a folder to work in")
	return path
}

@(private = "file")
same_file_dir :: proc(file, dir: string) -> bool {
	full, _ := filepath.abs(dir, context.temp_allocator)
	return filepath.dir(file) == full
}

// The whole way: a scene with a file is edited and copied, odinray dies, the next one finds the
// copy and brings it back, it is saved, and every file of the copy is gone while the scene still
// has all it had.
@(test)
a_killed_scene_comes_back_from_its_autosave :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	home, folder := fresh_folder(t, "safety-home"), fresh_folder(t, "safety-room")
	room, _ := filepath.join({folder, "room.odinray"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(room, transmute([]u8)string("the old file")) == nil, "the scene has a file")

	s := rich_scene(t, "killed")
	defer scene.destroy(&s)
	model_version, model_saved := s.meshes[0].version, s.meshes[0].saved
	h: scene.History
	st := autosave.start(home)
	start := time.unix(1_000_000, 0)
	testing.expect(t, autosave.tick(&st, &s, &h, true, room, 5, start) == .Nothing, "not at the first change")
	testing.expect(t, autosave.tick(&st, &s, &h, true, room, 0, time.time_add(start, time.Hour)) == .Nothing, "never when it is off")
	testing.expect(t, autosave.tick(&st, &s, &h, true, room, 5, time.time_add(start, 4 * time.Minute)) == .Nothing, "not yet")
	testing.expect(t, autosave.tick(&st, &s, &h, true, room, 5, time.time_add(start, 5 * time.Minute)) == .Written, "after five minutes")
	testing.expect(t, autosave.tick(&st, &s, &h, true, room, 5, time.time_add(start, time.Hour)) == .Nothing, "and not again without a change")

	old, _ := os.read_entire_file(room, context.temp_allocator)
	testing.expect(t, string(old) == "the old file", "the scene's own file is left alone")
	testing.expect(t, s.meshes[0].source == "" && s.meshes[0].version == model_version && s.meshes[0].saved == model_saved, "the open model still has no file")
	testing.expect(t, texture.texture_lookup(s.meshes[0].group_images[0]).paint_dirty, "and its paint is still to be saved")

	// It dies here: nothing is taken away. The next odinray starts with no pictures in memory.
	autosave.destroy(&st)
	texture.texture_cache_clear()
	left, found := autosave.find_left(home, nobody_runs)
	defer autosave.left_destroy(&left)
	if !testing.expect(t, found && left.scene == room, "the next start finds the copy") do return

	next := autosave.start(home)
	defer autosave.destroy(&next)
	back: scene.Scene
	ok, message := scenefile.load(left.path, &back, keep = true)
	defer scene.destroy(&back)
	if !testing.expectf(t, ok && message == "", "the copy opens: %s", message) do return
	autosave.take_over(&next, &left, &back)
	expect_rich(t, &back, "brought back")

	// Saved as try_save does, then all is saved: the copy goes.
	testing.expect(t, meshio.save_scene_meshes(&back, room) && scenefile.save(room, &back), "it saves")
	testing.expect(t, autosave.tick(&next, &back, &h, false, room, 5, start) == .Nothing, "the copy goes")
	testing.expectf(t, count_files(home) == 0, "with its note: %d files", count_files(home))
	files, _ := os.read_all_directory_by_path(folder, context.temp_allocator)
	for f in files do testing.expectf(t, !strings.contains(f.name, "autosave"), "and its side files: %s", f.name)
	texture.texture_cache_clear()
	again: scene.Scene
	ok, message = scenefile.load(room, &again)
	defer scene.destroy(&again)
	if testing.expectf(t, ok && message == "", "the scene opens: %s", message) do expect_rich(t, &again, "saved")
	_, found = autosave.find_left(home, nobody_runs)
	testing.expect(t, !found, "nothing is offered the next time")
}

// An imported Unreal map only names its pictures in the game's packages: its autosave, written on
// a thread, has them at full size, so the map comes back whole even with the game gone.
@(test)
an_imported_unreal_map_comes_back_from_its_autosave :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()   // the copy is made on another thread, which can't use the test's
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	home, game := fresh_folder(t, "safety-ut-home"), fresh_folder(t, "safety-ut-game")
	in_game :: proc(game, name: string) -> string { return strings.concatenate({game, name}, context.temp_allocator) }
	_ = os.make_directory_all(in_game(game, "/Maps"))
	_ = os.make_directory_all(in_game(game, "/Textures"))
	map_bytes, _ := up_map_with_outside_texture(UP_UT2004, false)
	tp := up_new(UP_UT2004)
	up_texture(&tp, "Wall", 5, {{1024, 512}, {512, 256}, {256, 128}}, 200)
	utx := in_game(game, "/Textures/Ancient.utx")
	testing.expect(t, os.write_entire_file(utx, up_bytes(&tp)) == nil && os.write_entire_file(in_game(game, "/Maps/DM-Test.ut2"), map_bytes) == nil, "a game")

	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	imp, iok, note := unreal.load_map_level(in_game(game, "/Maps/DM-Test.ut2"))
	defer levels.destroy_imported_level(&imp)
	defer delete(note)
	if !testing.expectf(t, iok && note == "", "the map opens: %s", note) do return
	res, aok, why := levels.add_imported_level(&s, &h, &imp)
	defer levels.destroy_import_result(&res)
	defer delete(why)
	if !testing.expectf(t, aok && len(s.meshes) == 1, "and is in the scene: %s", why) do return
	uri := texture.resolve_mesh_group_image(&s.meshes[0], 0)
	testing.expect(t, strings.has_prefix(uri, texture.PACKAGE_PICTURE), "which only names its picture")

	st := autosave.start(home)
	st.threaded = true
	start := time.unix(1_000_000, 0)
	_ = autosave.tick(&st, &s, &h, true, "", 5, start)
	outcome := autosave.tick(&st, &s, &h, true, "", 5, time.time_add(start, 5 * time.Minute))
	for n := 0; outcome == .Nothing && n < 2000; n += 1 {
		time.sleep(5 * time.Millisecond)
		outcome = autosave.tick(&st, &s, &h, true, "", 5, time.time_add(start, 5 * time.Minute))
	}
	testing.expectf(t, outcome == .Written, "the copy is written: %v", outcome)
	testing.expect(t, s.meshes[0].source == "" && texture.resolve_mesh_group_image(&s.meshes[0], 0) == uri, "the open map is as it was")
	testing.expect(t, texture.texture_lookup(uri) == nil, "and its full pictures are not kept in memory")

	// it dies here, and the game is taken away too
	autosave.destroy(&st)
	texture.texture_cache_clear()
	testing.expect(t, os.remove(utx) == nil, "the game is gone")
	left, found := autosave.find_left(home, nobody_runs)
	defer autosave.left_destroy(&left)
	if !testing.expect(t, found, "the next start finds the copy") do return
	back: scene.Scene
	defer scene.destroy(&back)
	ok, message := scenefile.load(left.path, &back, keep = true)
	if !testing.expectf(t, ok && message == "" && len(back.meshes) == 1, "it opens: %s", message) do return
	testing.expect_value(t, len(back.meshes[0].faces), 2)   // its square as triangles
	tex, tok, tmsg := texture.load_mesh_group(&back.meshes[0], 0)
	if testing.expectf(t, tok, "its picture reads: %s", tmsg) {
		testing.expect_value(t, [2]int{tex.width, tex.height}, [2]int{1024, 512})
		testing.expect_value(t, tex.pixels[0], u8(200))
	}
}

// A scene with no file is copied in odinray's folder; a file in the way of a copy is left alone;
// a running odinray's copy is not offered.
@(test)
autosaves_keep_to_their_own_files :: proc(t: ^testing.T) {
	home, folder := fresh_folder(t, "safety-home2"), fresh_folder(t, "safety-room2")
	s := scene.default_scene()
	defer scene.destroy(&s)
	st := autosave.start(home)
	defer autosave.destroy(&st)
	testing.expectf(t, autosave.write(&st, &s, "") && same_file_dir(st.path, home), "in odinray's folder: %s, not %s", st.path, home)
	autosave.forget(&st)
	testing.expect(t, count_files(home) == 0, "and gone when let go")

	room, _ := filepath.join({folder, "room.odinray"}, context.temp_allocator)
	theirs, _ := filepath.join({folder, "room.autosave.odinray"}, context.temp_allocator)
	side, _ := filepath.join({folder, "room.autosave-notes.txt"}, context.temp_allocator)
	for p in ([2]string{theirs, side}) do testing.expect(t, os.write_entire_file(p, transmute([]u8)string("mine")) == nil, "a file of the user's")
	testing.expect(t, autosave.write(&st, &s, room) && st.path != theirs, "another name")
	testing.expectf(t, autosave.write(&st, &s, room) && count_files(folder) == 3, "one copy, written over: %d files, %s", count_files(folder), st.path)
	autosave.forget(&st)
	testing.expect(t, count_files(folder) == 2, "the user's files stay")

	// A model is written again only when it has changed since the last copy.
	m: scene.Mesh
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	_ = scene.mesh_add_face(&m, {0, 1, 2}, [][2]f32{{0, 0}, {1, 0}, {0, 1}}, 0)
	append(&m.groups, strings.clone("part"))
	scene.add_node(&s, "Model", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, m)}), {0, 0, 0}, 0)
	side_model, _ := filepath.join({folder, "room.autosave2-mesh1.obj"}, context.temp_allocator)
	testing.expect(t, autosave.write(&st, &s, room) && os.write_entire_file(side_model, transmute([]u8)string("as it was")) == nil, "a copy with a model")
	testing.expect(t, autosave.write(&st, &s, room), "another")
	data, _ := os.read_entire_file(side_model, context.temp_allocator)
	testing.expect(t, string(data) == "as it was", "leaves an unchanged model's file")
	s.meshes[0].version += 1
	testing.expect(t, autosave.write(&st, &s, room), "and one more")
	data, _ = os.read_entire_file(side_model, context.temp_allocator)
	testing.expect(t, strings.contains(string(data), "\nf "), "writes a changed one")
	autosave.forget(&st)
	testing.expect(t, count_files(folder) == 2, "and all of it goes")

	note, _ := filepath.join({home, "1-5.txt"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(note, transmute([]u8)strings.concatenate({"autosave=", theirs, "\nscene=\n"}, context.temp_allocator)) == nil, "a note")
	left, found := autosave.find_left(home, proc(pid: int) -> bool { return pid == 1 })
	testing.expect(t, !found, "not one of an odinray that runs")
	left, found = autosave.find_left(home, nobody_runs)
	testing.expect(t, found && left.path == theirs && left.scene == "", "but of one that stopped")
	autosave.left_destroy(&left)
	_ = os.remove(theirs)
	_, found = autosave.find_left(home, nobody_runs)
	testing.expect(t, !found && !os.exists(note), "a note with no copy is cleared away")
}

@(test)
a_damaged_scene_opens_with_what_is_good_in_it :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 1 0 yaw 0.6 pitch oops distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
material color 1 0 x roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0 1 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "First" box size 1 1 1
  position 1 2 3
  material 1
node "Broken" sphere radius -4
  position 9 9 9
nxde "Mangled" box size 1 1 1
  position 8 8 8
node "Gone" mesh "no-such-model.obj"
node "Child" box size 2 2 2
  parent 1
  position 4 5 z
  material 1
node "Orphan" box size 3 3 3
  parent 2
node "Pad" jump_pad
  target 8
node "Landing" arrival
  material 7
`
	strict: scene.Scene
	ok, message := scenefile.read(text, &strict)
	testing.expect(t, !ok && strings.contains(message, "line 2:"), "a script is told of the first bad line")
	delete(message)

	s: scene.Scene
	defer scene.destroy(&s)
	ok, message = scenefile.read(text, &s, keep = true)
	defer delete(message)
	if !testing.expect(t, ok && len(s.nodes) == 5, "the five good things are read") do return
	for name, i in ([5]string{"First", "Child", "Orphan", "Pad", "Landing"}) do testing.expectf(t, s.nodes[i].name == name && int(s.nodes[i].id) == i + 1, "%s is number %d", name, i + 1)
	testing.expect(t, s.nodes[0].xform.position == {1, 2, 3} && s.nodes[0].material == 1 && s.materials[1].color == {0, 1, 0}, "First has its own place and colour")
	testing.expect(t, s.nodes[1].parent == 1 && s.nodes[1].material == 1 && s.nodes[1].xform.position == {}, "Child is still First's, without the bad position")
	testing.expect(t, s.nodes[2].parent == 0, "Orphan's lost parent is none")
	testing.expect(t, scene.link_target(s.nodes[3]) == 5, "the pad still leads to its landing")
	testing.expect(t, s.nodes[4].material == 0 && s.camera.distance > 0, "what is missing has a default")
	for line in ([]string{"line 2:", "line 4:", "line 9:", "line 13:", "line 16:", "line 23:", "skipped 1 unknown line (11)"}) {
		testing.expectf(t, strings.contains(message, line), "%q is named in: %s", line, message)
	}
}

// Cut or overwritten anywhere, a file opens or is refused, and what opens can be saved again.
@(test)
any_damage_reads_or_is_refused :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	text := scenefile.write(&a)
	defer delete(text)
	for i := 0; i < len(text); i += 3 do for cut in ([2]bool{true, false}) {
		bytes := transmute([]u8)strings.clone(text[:i] if cut else text, context.temp_allocator)
		if !cut do for k in i ..< min(i + 7, len(bytes)) do bytes[k] = 0
		s: scene.Scene
		ok, message := scenefile.read(string(bytes), &s, keep = true)
		delete(message)
		if ok {
			out := scenefile.write(&s)
			back: scene.Scene
			again, why := scenefile.read(out, &back)
			testing.expectf(t, again && len(back.nodes) == len(s.nodes), "damaged at %d (cut %v), it saves to a good file: %s", i, cut, why)
			delete(why)
			delete(out)
			scene.destroy(&back)
		}
		scene.destroy(&s)
	}
	s: scene.Scene
	ok, message := scenefile.read("a letter to my aunt\n\nDear aunt,\n", &s, keep = true)
	testing.expect(t, !ok, "a file of another kind is no scene")
	delete(message)
}

@(test)
older_versions_are_brought_up_to_date :: proc(t: ^testing.T) {
	// Steps run in order from the file's version to the newest, and keep every line's number.
	steps := []scenefile.Migration{
		proc(lines: []string) { for &l in lines do l, _ = strings.replace_all(l, "ball", "globe", context.temp_allocator) },
		proc(lines: []string) { for &l in lines do l, _ = strings.replace_all(l, "globe", "sphere", context.temp_allocator) },
	}
	lines := []string{"ball", "globe", ""}
	scenefile.migrate(lines, 1, steps)
	testing.expect(t, lines[0] == "sphere" && lines[1] == "sphere", "from the first version, both steps")
	lines[0], lines[1] = "ball", "globe"
	scenefile.migrate(lines, 2, steps)
	testing.expect(t, lines[0] == "ball" && lines[1] == "sphere", "from the second, only the last")
	lines[0] = "ball"
	scenefile.migrate(lines, 3, steps)
	testing.expect(t, lines[0] == "ball", "from the newest, none")

	// A scene as version 1 writes it: this must open in every odinray after it.
	s: scene.Scene
	defer scene.destroy(&s)
	ok, message := scenefile.read(`odinray scene 1
camera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45
sky top 0.35 0.55 0.9 horizon 0.8 0.87 0.95
light sun dir 0.5 0.8 0.3 color 1 0.97 0.9
material color 0.55 0.6 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
pattern 0 checker color 0.3 0.3 0.3 scale 1
node "Ground" plane
  position 0 0 0
  rotation 0 0 0 1
  scale 1 1 1
  material 0
node "Set" group
node "Ball" sphere radius 1
  parent 2
  position 0 1 0
`, &s)
	testing.expectf(t, ok && message == "" && len(s.nodes) == 3 && s.nodes[2].parent == 2 && s.materials[0].pattern.kind == .Checker, "a version 1 file opens whole: %s", message)
	delete(message)
	newer: scene.Scene
	ok, message = scenefile.read("odinray scene 999\n", &newer, keep = true)
	testing.expect(t, !ok && strings.contains(message, "newer"), "a file from the future is refused, damaged or not")
	delete(message)
}

@(test)
the_autosave_setting_is_kept :: proc(t: ^testing.T) {
	path := test_temp_path(t, "autosave-settings.txt")
	settings := sound.load_settings(path)
	testing.expect(t, settings.autosave_minutes == 5, "every five minutes unless told otherwise")
	for m in sound.AUTOSAVE_MINUTES {
		settings.autosave_minutes = m
		testing.expect(t, sound.save_settings(path, settings) && sound.load_settings(path).autosave_minutes == m, "each choice comes back")
	}
	testing.expect(t, os.write_entire_file(path, transmute([]u8)string("autosave_minutes=-3\n")) == nil && sound.load_settings(path).autosave_minutes == 5, "a wrong one is the default")
}

@(test)
the_recovery_box_fits_and_answers :: proc(t: ^testing.T) {
	fb := make([]u32, 480 * 270)
	defer delete(fb)
	now := time.unix(1_000_000, 0)
	left := autosave.Left{scene = "/a/very/long/way/to/somewhere/a-scene-with-a-name-that-goes-on-and-on-for-longer-than-the-box.odinray", written = time.time_add(now, -12 * time.Minute)}
	x := (480 - 336) / 2 + (336 - 304) / 2
	for want, i in ([3]app.Recover_Choice{.Bring_Back, .Delete, .Later}) {
		c := ui.Context{framebuffer = fb, w = 480, h = 270}
		got := app.Recover_Choice.None
		for step in 0 ..< 3 {
			c.pointer = {x = x + 102 * i + 40, y = (270 - 104) / 2 + 80, down = step == 1, pressed = step == 1, released = step == 2}
			if choice := app.draw_recover_dialog(&c, &left, now); choice != .None do got = choice
		}
		testing.expectf(t, got == want, "button %d is %v: %v", i, want, got)
		testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
	}
	mark: unsaved.Mark
	h: scene.History
	s: scene.Scene
	unsaved.mark_unsaved(&mark)
	testing.expect(t, unsaved.is_dirty(&s, &h, &mark), "a scene brought back is unsaved")
}
