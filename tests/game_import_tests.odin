// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures and models out of a game's files. Every game here is a tiny stand-in the test writes itself.
package tests

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import app "src:."
import "src:games"
import "src:games/gamecore"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:sound"
import "src:texture"

@(private = "file")
Pak_File :: struct { name: string, data: []u8 }

@(private = "file")
gi_write :: proc(t: ^testing.T, path: string, data: []u8) {
	_ = os.make_directory_all(filepath.dir(path))
	testing.expectf(t, os.write_entire_file(path, data) == nil, "wrote %s", path)
}

@(private = "file")
gi_pak :: proc(files: []Pak_File) -> []u8 {
	out := make([dynamic]u8, context.temp_allocator)
	append(&out, "PACK")
	at := 12
	for f in files do at += len(f.data)
	q2_put_u32(&out, u32(at))
	q2_put_u32(&out, u32(len(files) * 64))
	for f in files do append(&out, ..f.data)
	at = 12
	for f in files {
		name: [56]u8
		copy(name[:], f.name)
		append(&out, ..name[:])
		q2_put_u32(&out, u32(at))
		q2_put_u32(&out, u32(len(f.data)))
		at += len(f.data)
	}
	return out[:]
}

// Colour i is (i, 255 - i, 7).
@(private = "file")
gi_palette :: proc() -> []u8 {
	pal := make([]u8, 768, context.temp_allocator)
	for i in 0 ..< 256 do pal[i * 3], pal[i * 3 + 1], pal[i * 3 + 2] = u8(i), u8(255 - i), 7
	return pal
}

// An 8 x 4 .pcx, all of colour 20 but the first pixel, which is 255.
@(private = "file")
gi_pcx :: proc() -> []u8 {
	out := make([dynamic]u8, 128, context.temp_allocator)
	out[0], out[1], out[2], out[3] = 0x0A, 5, 1, 8
	out[8], out[10], out[65], out[66] = 7, 3, 1, 8
	append(&out, 0xC1, 255, 0xC7, 20)
	for _ in 0 ..< 3 do append(&out, 0xC8, 20)
	append(&out, 0x0C)
	append(&out, ..gi_palette())
	return out[:]
}

@(private = "file")
gi_box :: proc(image: string) -> scene.Mesh {
	m := scene.mesh_box({32, 32, 32})
	for len(m.groups) == 0 do append(&m.groups, strings.clone("body"))
	for g in m.group_images do delete(g)
	clear(&m.group_images)
	append(&m.group_images, strings.clone(image))
	return m
}

@(private = "file")
gi_model :: proc(t: ^testing.T, image: string, write: proc(m: scene.Mesh, name: string) -> ([]u8, bool, string)) -> []u8 {
	m := gi_box(image)
	defer scene.mesh_destroy(&m)
	bytes, ok, message := write(m, "box")
	defer delete(bytes)
	testing.expectf(t, ok, "stand-in model: %s", message)
	return slice.clone(bytes, context.temp_allocator)
}

@(private = "file")
gi_quake1 :: proc(t: ^testing.T, root: string) {
	pal: quake.Palette
	for i in 0 ..< 256 do pal[i] = {u8(i), u8(255 - i), 7}
	lvl: levels.Level
	defer delete(lvl.materials)
	append(&lvl.materials, levels.Material{color = {1, 0, 0}, glows = true})   // this palette's pure red is one of the bright entries
	wad := quake.build_wad(&lvl, pal)
	defer delete(wad)
	gi_write(t, fmt.tprintf("%s/id1/pak0.pak", root), gi_pak({
		{"gfx/palette.lmp", gi_palette()}, {"gfx/walls.wad", wad}, {"progs/box.mdl", gi_model(t, "", quake.write_mdl)},
	}))
}

@(private = "file")
gi_quake2 :: proc(t: ^testing.T, root: string) {
	pal: quake.Palette
	for i in 0 ..< 256 do pal[i] = {u8(i), u8(255 - i), 7}
	wal := quake2.build_wal("e1u1/box", {1, 0, 0}, pal)
	defer delete(wal)
	gi_write(t, fmt.tprintf("%s/baseq2/pak0.pak", root), gi_pak({
		{"pics/colormap.pcx", gi_pcx()}, {"textures/e1u1/box.wal", wal},
		{"models/box/tris.md2", gi_model(t, "", quake.write_md2)}, {"models/box/skin.pcx", gi_pcx()}, {"models/box/skin_i.pcx", gi_pcx()},
	}))
}

@(private = "file")
gi_quake3 :: proc(t: ^testing.T, root, sub: string) {
	red, green := quake3.build_solid_tga({1, 0, 0}, 8, 4), quake3.build_solid_tga({0, 1, 0}, 8, 4)
	defer delete(red)
	defer delete(green)
	shader := "models/box/leaf // cut out\n{\n\tcull none\n\t{\n\t\tmap $lightmap\n\t}\n\t{\n\t\tclampmap textures/red.tga\n\t\talphaFunc GE128\n\t}\n}\n"
	pk3 := quake3.build_pk3({
		{name = "textures/red.tga", data = red},
		{name = "models/box/plain.tga", data = green},
		{name = "models/box/plain.md3", data = gi_model(t, "models/box/plain.jpg", gi_md3)},
		{name = "models/box/leaf.md3", data = gi_model(t, "models/box/leaf", gi_md3)},
		{name = "scripts/box.shader", data = transmute([]u8)shader},
	})
	defer delete(pk3)
	gi_write(t, fmt.tprintf("%s/%s/pak0.pk3", root, sub), pk3)
}

// Both Unreal games: a package of the game's own, a texture package and, for UT2004, a mesh.
@(private = "file")
gi_unreal :: proc(t: ^testing.T, root: string, ue2: bool) {
	version := UP_UT2004 if ue2 else 69
	own := up_new(version)
	up_texture(&own, "Dot", 5 if ue2 else 0, {{4, 4}}, 200, 0 if ue2 else up_palette(&own))
	gi_write(t, fmt.tprintf("%s/System/%s.u", root, "xgame" if ue2 else "botpack"), up_bytes(&own))
	pics := up_new(version)
	up_texture(&pics, "Brick", 5 if ue2 else 0, {{16, 8}, {8, 4}}, 200, 0 if ue2 else up_palette(&pics))
	gi_write(t, fmt.tprintf("%s/Textures/Walls.utx", root), up_bytes(&pics))
	if !ue2 do return
	mesh := up_new(version)
	up_static_mesh(&mesh, "Slab", up_texture(&mesh, "Crate", 5, {{4, 4}}, 255))
	gi_write(t, fmt.tprintf("%s/StaticMeshes/Stuff.usx", root), up_bytes(&mesh))
}

@(private = "file")
gi_begin :: proc(t: ^testing.T, name: string) -> (root: string) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
	return test_temp_path(t, name)
}

@(private = "file")
gi_end :: proc() {
	for i in 0 ..< len(games.CORES) do games.set_folder(i, "")
	texture.texture_cache_clear()
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

// Set a game to its stand-in.
@(private = "file")
gi_set :: proc(t: ^testing.T, root, code: string) -> (at: int, folder: string) {
	folder = fmt.tprintf("%s/%s", root, code)
	switch code {
	case "q1": gi_quake1(t, folder)
	case "q2": gi_quake2(t, folder)
	case "q3": gi_quake3(t, folder, "baseq3")
	case "oa": gi_quake3(t, folder, "baseoa")
	case "ut99", "ut2004": gi_unreal(t, folder, code == "ut2004")
	}
	at = games.index_of(code)
	games.set_folder(at, folder)
	testing.expectf(t, games.trouble(at) == "", "%s: %s", code, games.trouble(at))
	return
}

@(private = "file")
gi_list :: proc(at: int, keep := "") -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for !games.list_ready(at, keep) do time.sleep(time.Millisecond)
	for step := 0; !games.list(at, step, proc(user: rawptr, a: gamecore.Asset) {
		append((^[dynamic]string)(user), fmt.tprintf("%v %s", a.kind, a.path))
	}, &out, keep); step += 1 {}
	slice.sort(out[:])
	return out[:]
}

@(test)
every_game_lists_and_reads_its_files :: proc(t: ^testing.T) {
	root := gi_begin(t, "games")
	defer gi_end()
	Want :: struct { code: string, listed: []string, picture: string, w, h: int, pixel: [4]u8, model, skin: string, cutoff: f32 }
	wants := []Want{
		{"q1", {"Model progs/box.mdl", "Picture gfx/walls.wad#mat0", "Picture gfx/walls.wad#sky"}, "gfx/walls.wad#mat0", 64, 64, {255, 0, 7, 255}, "progs/box.mdl", "progs/box.mdl#0", 0},
		{"q2", {"Model models/box/tris.md2", "Picture models/box/skin.pcx", "Picture models/box/skin_i.pcx", "Picture pics/colormap.pcx", "Picture textures/e1u1/box.wal"}, "models/box/skin.pcx", 8, 4, {255, 0, 7, 0}, "models/box/tris.md2", "models/box/skin.pcx", 0},
		{"q3", {"Model models/box/leaf.md3", "Model models/box/plain.md3", "Picture models/box/plain.tga", "Picture textures/red.tga"}, "textures/red.tga", 8, 4, {255, 0, 0, 255}, "models/box/leaf.md3", "textures/red.tga", 128.0 / 255.0},
		{"oa", {"Model models/box/leaf.md3", "Model models/box/plain.md3", "Picture models/box/plain.tga", "Picture textures/red.tga"}, "models/box/plain.tga", 8, 4, {0, 255, 0, 255}, "models/box/plain.md3", "models/box/plain.tga", 0},
		{"ut99", {"Picture System/botpack.u#Dot", "Picture Textures/Walls.utx#Brick"}, "Textures/Walls.utx#Brick", 16, 8, {200, 55, 7, 255}, "", "", 0},
		{"ut2004", {"Model StaticMeshes/Stuff.usx#Slab", "Picture StaticMeshes/Stuff.usx#Crate", "Picture System/xgame.u#Dot", "Picture Textures/Walls.utx#Brick"}, "Textures/Walls.utx#Brick", 16, 8, {200, 200, 200, 200}, "StaticMeshes/Stuff.usx#Slab", "StaticMeshes/Stuff.usx#Crate", 0},
	}
	for w in wants {
		at, _ := gi_set(t, root, w.code)
		listed := gi_list(at)
		testing.expectf(t, slice.equal(listed, w.listed), "%s lists %v", w.code, listed)
		testing.expectf(t, slice.equal(gi_list(at), w.listed), "%s lists the same again", w.code)
		name := games.ref(w.code, w.picture)
		defer delete(name)
		tex, ok, message := texture.texture_load(name)
		if testing.expectf(t, ok, "%s: %s", name, message) {
			testing.expectf(t, tex.width == w.w && tex.height == w.h, "%s is %d x %d", name, tex.width, tex.height)
			got := [4]u8{tex.pixels[0], tex.pixels[1], tex.pixels[2], tex.pixels[3]}
			testing.expectf(t, got == w.pixel, "%s starts with %v", name, got)
		}
		if w.model == "" do continue
		model := games.ref(w.code, w.model)
		defer delete(model)
		m, mok, why := meshio.load_mesh(model)
		defer scene.mesh_destroy(&m)
		if !testing.expectf(t, mok, "%s: %s", model, why) do continue
		testing.expectf(t, len(m.faces) > 0 && m.source == model && m.saved == m.version, "%s: %d faces, source %s", model, len(m.faces), m.source)
		skin := games.ref(w.code, w.skin)
		defer delete(skin)
		image := scene_mesh_image(&m)
		testing.expectf(t, image == skin, "%s wears %s", model, image)
		if w.cutoff > 0 do testing.expectf(t, abs(m.group_alpha_cutoff[0] - w.cutoff) < 1e-4, "%s is cut out", model)
	}
}

@(private = "file")
scene_mesh_image :: proc(m: ^scene.Mesh) -> string {
	if len(m.group_texture_paths) > 0 && m.group_texture_paths[0] != "" do return m.group_texture_paths[0]
	return m.group_images[0] if len(m.group_images) > 0 else ""
}

// A static mesh's face is seen from the side its normals point to, as in the game.
@(test)
a_static_mesh_faces_up :: proc(t: ^testing.T) {
	root := gi_begin(t, "facing")
	defer gi_end()
	gi_set(t, root, "ut2004")
	m, ok, why := meshio.load_mesh(texture.GAME_FILE + "ut2004,StaticMeshes/Stuff.usx#Slab")
	defer scene.mesh_destroy(&m)
	if !testing.expectf(t, ok, "%s", why) do return
	f := m.faces[0]
	p: [3]scene.Vec3
	for k in 0 ..< 3 do p[k] = m.positions[m.corners[int(f.first) + k].vertex]
	n := (p[1] - p[0]).zxy * (p[2] - p[0]).yzx - (p[1] - p[0]).yzx * (p[2] - p[0]).zxy
	testing.expectf(t, -n.y > 0, "normal %v", -n)   // that is b x a, so the face looks up
}

@(test)
a_folder_that_is_not_the_games_says_so :: proc(t: ^testing.T) {
	root := gi_begin(t, "wrong")
	defer gi_end()
	at := games.index_of("q3")
	testing.expect_value(t, games.trouble(at), "Quake III Arena's folder isn't set")
	games.set_folder(at, root)
	testing.expectf(t, strings.contains(games.trouble(at), "baseq3"), "%s", games.trouble(at))
	games.set_folder(at, root, guess = true)
	testing.expect_value(t, games.trouble(at), "Quake III Arena's folder isn't set")
	testing.expect(t, games.list(at, 0, nil, nil))
}

// As the Save button does it.
@(private = "file")
gi_save :: proc(path: string, s: ^scene.Scene) -> bool {
	return meshio.save_scene_meshes(s, path) && scenefile.save(path, s)
}

@(test)
a_saved_scene_names_the_game_and_its_file :: proc(t: ^testing.T) {
	root := gi_begin(t, "saved")
	defer gi_end()
	at, folder := gi_set(t, root, "q3")
	model := games.ref("q3", "models/box/leaf.md3")
	defer delete(model)
	picture := games.ref("q3", "textures/red.tga")
	defer delete(picture)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	node, message := app.import_model(&s, &h, model, "")
	defer delete(message)
	testing.expectf(t, node != 0, "%s", message)
	s.materials[0].pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(picture)}
	path := fmt.tprintf("%s/one.odinray", root)
	testing.expect(t, gi_save(path, &s))
	bytes, _ := os.read_entire_file(path, context.temp_allocator)
	text := string(bytes)
	testing.expect(t, strings.contains(text, model) && strings.contains(text, picture))
	infos, _ := os.read_all_directory_by_path(root, context.temp_allocator)
	for i in infos do testing.expectf(t, i.name == "q3" || i.name == "one.odinray", "nothing of the game's beside the scene: %s", i.name)

	back: scene.Scene
	ok, why := scenefile.load(path, &back)
	testing.expectf(t, ok && why == "", "%s", why)
	delete(why)
	faces := len(back.meshes[0].faces)
	scene.destroy(&back)

	// the game goes: the scene opens, says which file it misses, and saves with its name still in it
	games.set_folder(at, "")
	texture.texture_cache_clear()
	ok, why = scenefile.load(path, &back)
	defer scene.destroy(&back)
	testing.expectf(t, ok && strings.contains(why, "Quake III Arena's folder isn't set") && strings.contains(why, "leaf.md3"), "%s", why)
	delete(why)
	testing.expect_value(t, back.meshes[0].source, model)
	testing.expect(t, gi_save(path, &back))
	games.set_folder(at, folder)
	again: scene.Scene
	ok, why = scenefile.load(path, &again)
	defer scene.destroy(&again)
	defer delete(why)
	testing.expectf(t, ok && why == "" && len(again.meshes[0].faces) == faces, "back again: %s", why)
}

// A model of the game's that was edited is the scene's own from then on; its picture still isn't copied.
@(test)
an_edited_game_model_keeps_its_pictures_in_the_game :: proc(t: ^testing.T) {
	root := gi_begin(t, "edited")
	defer gi_end()
	gi_set(t, root, "q3")
	picture := games.ref("q3", "models/box/plain.tga")
	defer delete(picture)
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	node, message := app.import_model(&s, &h, texture.GAME_FILE + "q3,models/box/plain.md3", "")
	defer delete(message)
	testing.expect(t, node != 0)
	s.meshes[len(s.meshes) - 1].version += 1
	path := fmt.tprintf("%s/two.odinray", root)
	testing.expect(t, gi_save(path, &s))
	back: scene.Scene
	ok, why := scenefile.load(path, &back)
	defer scene.destroy(&back)
	defer delete(why)
	testing.expectf(t, ok && why == "", "%s", why)
	m := &back.meshes[len(back.meshes) - 1]
	testing.expect(t, !games.is_ref(m.source))
	testing.expectf(t, scene_mesh_image(m) == picture, "wears %s", scene_mesh_image(m))
}

@(test)
the_library_shows_a_set_game :: proc(t: ^testing.T) {
	root := gi_begin(t, "shelf")
	defer gi_end()
	gi_set(t, root, "q3")
	gi_set(t, root, "ut99")
	app.library_folder_lens, app.export_folder_lens = {}, {}
	app.library_open()
	defer app.library_close()
	for !app.library.listed do app.library_list()
	count :: proc(text: string) -> int {
		app.library.search_len = copy(app.library.search[:], text)
		return len(app.library_shown())
	}
	testing.expect_value(t, count("quake iii arena"), 4)
	testing.expect_value(t, count("quake iii arena models"), 2)
	testing.expect_value(t, count("ut99 pictures"), 2)
	testing.expect_value(t, count("walls.utx"), 1)
	testing.expect_value(t, count("leaf"), 1)
	app.library.search_len = 0
}

// The same game's texture is named; another game's picture is packed, and the note says whose it is.
@(test)
a_level_names_its_games_pictures_and_packs_others :: proc(t: ^testing.T) {
	root := gi_begin(t, "levels")
	defer gi_end()
	refs := [?][2]string{
		{"q1", "gfx/walls.wad#mat0"}, {"q2", "textures/e1u1/box.wal"}, {"q3", "textures/red.tga"}, {"ut99", "Textures/Walls.utx#Brick"}, {"ut2004", "Textures/Walls.utx#Brick"},
	}
	names := [?]string{"", "e1u1/box", "textures/red.tga", "Walls.Brick", "Walls.Brick"}   // a Quake level holds its textures
	for r in refs do gi_set(t, root, r[0])
	for r, i in refs do for game in ([]string{"q1", "q2", "q3", "oa", "ut99", "ut2004"}) {
		name := games.ref(r[0], r[1])
		defer delete(name)
		lvl: levels.Level
		defer delete(lvl.materials)
		append(&lvl.materials, levels.Material{color = {1, 1, 1}, pattern = {kind = .Picture, scale = 2, picture = scene.picture_intern(name)}})
		note := games.level_pictures(&lvl, game)
		m := lvl.materials[0]
		if game == r[0] && names[i] != "" {
			testing.expectf(t, m.own.name == names[i] && m.own.scale == 2 && m.pattern == {}, "%s names %s", game, m.own.name)
		} else {
			testing.expectf(t, m.own.name == "" && m.pattern.kind == .Picture, "%s is packed in a %s level", r[0], game)
		}
		want := "" if game == r[0] else fmt.tprintf("pictures from %s in the level: %s", games.CORES[games.index_of(r[0])].name, games.ref_name(name))
		testing.expect_value(t, note, want)
	}
	// packed as the other game needs it: Quake III's red picture is red in a Quake II texture
	red := games.ref("q3", "textures/red.tga")
	defer delete(red)
	lvl: levels.Level
	defer delete(lvl.materials)
	append(&lvl.materials, levels.Material{color = {1, 1, 1}, pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(red)}})
	games.level_pictures(&lvl, "q2")
	pal: quake.Palette
	for i in 0 ..< 256 do pal[i] = {u8(i), u8(255 - i), 7}
	wal := quake2.build_wal_material("mat0", lvl.materials[0], pal)
	defer delete(wal)
	header, ok := quake2.read_wal_header(wal)
	pixels, pok := quake2.read_wal_mip(wal, 0)
	testing.expect(t, ok && pok && header.width == 64 && header.height == 64)
	for p in pixels do if !testing.expectf(t, p == 255, "palette number %d", p) do break

	// the game is gone: the colour, and the note says which picture
	games.set_folder(games.index_of("q3"), "")
	texture.texture_cache_clear()
	testing.expect_value(t, games.level_pictures(&lvl, "q2"), "pictures that could not be read, left out: Quake III Arena: textures/red.tga")
	testing.expect(t, lvl.materials[0].pattern == {})
	// a picture of the user's own is left alone
	lvl.materials[0].pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern("mine.png")}
	testing.expect(t, games.level_pictures(&lvl, "q3") == "" && lvl.materials[0].pattern.kind == .Picture)
}

@(test)
levels_write_the_games_own_texture_names :: proc(t: ^testing.T) {
	own := levels.Material{color = {0, 0, 1}, own = {"e1u1/box", {128, 32}, 1}}
	lvl: levels.Level
	defer delete(lvl.materials)
	defer delete(lvl.solids)
	append(&lvl.materials, own)
	solid := levels.Solid{face_count = 6}
	for k in 0 ..< 6 {
		n: scene.Vec3
		n[k / 2] = 1 if k % 2 == 0 else -1
		solid.faces[k] = {normal = n, point = n}
	}
	append(&lvl.solids, solid)
	made := quake2.build_map(&lvl)
	defer delete(made.text)
	// a tile's 64 units over 128 and 32 texels, its middle at the world's
	testing.expectf(t, strings.contains(made.text, " e1u1/box 64 16 0 0.5 2 "), "%s", made.text)

	lvl.materials[0].own.name = "textures/red.tga"
	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	testing.expect(t, strings.contains(shader, "\t\tmap textures/red.tga\n"))
	testing.expect(t, !strings.contains(shader, "editorimage textures/red.tga"))
}

@(test)
each_game_folder_is_kept_in_the_settings :: proc(t: ^testing.T) {
	path := fmt.tprintf("%s/settings.txt", test_temp_path(t))
	gi_write(t, path, transmute([]u8)string("game_folder=/old\ngame_folder_q3=/games/q3 #1; a\ngame_folder_later=/x\n"))
	s := sound.load_settings(path)
	testing.expect_value(t, sound.settings_game_folder(&s), "/old")
	testing.expect_value(t, sound.settings_core_folder(&s, "q3"), "/games/q3 #1; a")
	testing.expect_value(t, sound.settings_core_folder(&s, "q2"), "")
	testing.expect(t, sound.set_settings_core_folder(&s, "q2", "/q2") && sound.set_settings_core_folder(&s, "q3", ""))
	testing.expect(t, sound.save_settings(path, s))
	s = sound.load_settings(path)
	testing.expect(t, sound.settings_core_folder(&s, "q2") == "/q2" && sound.settings_core_folder(&s, "q3") == "" && sound.settings_core_folder(&s, "later") == "/x")
	testing.expect(t, !sound.set_settings_core_folder(&s, "q2", strings.repeat("x", sound.PATH_CAP + 1, context.temp_allocator)))
}

// Names that are not files come back letter for letter, with a scene folder and without: the names
// here hold what cleaning a path would change.
@(test)
names_of_game_files_are_not_paths :: proc(t: ^testing.T) {
	root := gi_begin(t, "names")
	defer gi_end()
	PICTURES := [?]string{
		texture.GAME_FILE + "q3,textures//a/../red.tga",
		texture.PACKAGE_PICTURE + "/games/ut//Textures/../Walls.utx#Brick",
		"data:image/png;base64,AA//BB/../CC==",
	}
	MODEL :: texture.GAME_FILE + "q3,models//box/../leaf.md3"
	for base in ([]string{"", root}) do for picture in PICTURES {
		s := scene.default_scene()
		defer scene.destroy(&s)
		s.materials[0].pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(picture)}
		delete(s.sky.image)
		s.sky.image = strings.clone(picture)
		m, _, why := meshio.game_model_read(MODEL)   // the game isn't set: a box with the name
		testing.expect(t, why != "")
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = strings.clone("Leaf"), kind = scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, m)}), xform = scene.IDENTITY})
		text := scenefile.write(&s, base_dir = base)
		defer delete(text)
		testing.expectf(t, strings.contains(text, picture) && strings.contains(text, MODEL), "written in %q: %s", base, picture)
		back: scene.Scene
		ok, message := scenefile.read(text, &back, base_dir = base)
		defer scene.destroy(&back)
		defer delete(message)
		if !testing.expectf(t, ok, "%s", message) do continue
		testing.expect_value(t, scene.picture_name(back.materials[0].pattern.picture), picture)
		testing.expect_value(t, back.sky.image, picture)
		testing.expect_value(t, back.meshes[0].source, MODEL)
	}
}

// A game's model goes into a level as any model does. While its game is missing the box that stands
// in for it does not: the message says which model isn't there.
@(test)
a_stand_in_box_is_not_a_wall :: proc(t: ^testing.T) {
	gi_begin(t, "standin")
	defer gi_end()
	for changed in ([]bool{false, true}) {
		s := scene.default_scene()
		defer scene.destroy(&s)
		m, ok, _ := meshio.game_model_read(texture.GAME_FILE + "q3,models/box/leaf.md3")
		testing.expect(t, !ok)
		if changed do m.version += 1
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = strings.clone("Leaf"), kind = scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, m)}), xform = scene.IDENTITY})
		plain := scene.default_scene()
		defer scene.destroy(&plain)
		lvl, without := levels.describe_scene(&s), levels.describe_scene(&plain)
		defer levels.destroy_level(&lvl)
		defer levels.destroy_level(&without)
		if changed do testing.expect(t, len(lvl.solids) > len(without.solids), "changed by hand it is the scene's own model")
		else do testing.expectf(t, len(lvl.solids) == len(without.solids) && len(lvl.props) == 1 && len(lvl.props[0].mesh.faces) == 0 && strings.contains(lvl.skipped_message, "Leaf (its model is missing)"), "%s", lvl.skipped_message)
	}
}

// A game's list is kept: a package with the size and date it had isn't read again, only one that was
// added or changed. To see which are read, one package is spoiled without its date showing it.
@(test)
a_games_list_is_kept_until_its_files_change :: proc(t: ^testing.T) {
	root := gi_begin(t, "kept")
	defer gi_end()
	keep := fmt.tprintf("%s/lists", root)
	package_with :: proc(t: ^testing.T, path: string, names: []string) {
		p := up_new(69)
		for name in names do up_texture(&p, name, 0, {{4, 4}}, 200, up_palette(&p))
		gi_write(t, path, up_bytes(&p))
	}
	same :: proc(t: ^testing.T, got: []string, want: ..string, loc := #caller_location) {
		testing.expectf(t, slice.equal(got, want), "%v", got, loc = loc)
	}
	DOT, BRICK :: "Picture System/botpack.u#Dot", "Picture Textures/Walls.utx#Brick"
	at, folder := gi_set(t, root, "ut99")
	same(t, gi_list(at, keep), DOT, BRICK)

	walls, more := fmt.tprintf("%s/Textures/Walls.utx", folder), fmt.tprintf("%s/Textures/More.utx", folder)
	info, _ := os.stat(walls, context.temp_allocator)
	games.close_all()   // Windows does not let a file that is open be changed
	gi_write(t, walls, make([]u8, info.size, context.temp_allocator))
	testing.expect(t, os.change_times(walls, info.modification_time, info.modification_time) == nil)
	again :: proc(at: int, folder: string) {   // as when odinray starts
		games.set_folder(at, "")
		games.set_folder(at, folder)
	}
	again(at, folder)
	same(t, gi_list(at, keep), DOT, BRICK)
	package_with(t, more, {"Tile"})
	again(at, folder)
	same(t, gi_list(at, keep), DOT, "Picture Textures/More.utx#Tile", BRICK)
	games.close_all()
	package_with(t, more, {"Tile", "Wood"})
	again(at, folder)
	same(t, gi_list(at, keep), DOT, "Picture Textures/More.utx#Tile", "Picture Textures/More.utx#Wood", BRICK)
	games.close_all()
	testing.expect(t, os.remove(more) == nil)
	again(at, folder)
	same(t, gi_list(at, keep), DOT, BRICK)
	same(t, gi_list(at, keep), DOT, BRICK)

	// a kept file that was cut short is no list: everything is read, the spoiled package too
	kept, _ := os.read_entire_file(fmt.tprintf("%s/ut99.list", keep), context.temp_allocator)
	gi_write(t, fmt.tprintf("%s/ut99.list", keep), kept[:len(kept) - 6])
	again(at, folder)
	same(t, gi_list(at, keep), DOT)

	// a game that lists all its files as one is read again as a whole
	q2, q2_folder := gi_set(t, root, "q2")
	first := gi_list(q2, keep)
	again(q2, q2_folder)
	testing.expect(t, len(first) > 2 && slice.equal(gi_list(q2, keep), first))
	gi_write(t, fmt.tprintf("%s/baseq2/pak1.pak", q2_folder), gi_pak({{"pics/new.pcx", gi_pcx()}}))
	again(q2, q2_folder)
	testing.expect_value(t, len(gi_list(q2, keep)), len(first) + 1)
}

// A listing that is left keeps the files it has read; the next one reads only the rest.
@(test)
a_listing_left_halfway_goes_on_next_time :: proc(t: ^testing.T) {
	root := gi_begin(t, "halfway")
	defer gi_end()
	keep := fmt.tprintf("%s/lists", root)
	at, folder := gi_set(t, root, "ut99")   // opens it, before there is more in its folder
	for name in ([]string{"Ash", "Birch", "Cedar", "Zebra"}) {
		p := up_new(69)
		up_texture(&p, name, 0, {{4, 4}}, 200, up_palette(&p))
		gi_write(t, fmt.tprintf("%s/Textures/%s.utx", folder, name), up_bytes(&p))
	}
	stops := [2]proc(){games.list_stop, games.close_all}
	for stop, i in stops {
		for !games.list_ready(at, keep) do time.sleep(time.Millisecond)
		for step in 0 ..< 3 + i do testing.expect(t, !games.list(at, step, proc(_: rawptr, _: gamecore.Asset) {}, nil, keep))
		stop()
		// ash.utx is read by now, zebra.utx, the last, is not
		text, _ := os.read_entire_file(fmt.tprintf("%s/ut99.list", keep), context.temp_allocator)
		testing.expect(t, strings.contains(string(text), "#Ash") && !strings.contains(string(text), "ebra"))
	}
	whole := gi_list(at)
	testing.expect_value(t, len(whole), 6)
	ash := fmt.tprintf("%s/Textures/Ash.utx", folder)
	info, _ := os.stat(ash, context.temp_allocator)
	gi_write(t, ash, make([]u8, info.size, context.temp_allocator))
	testing.expect(t, os.change_times(ash, info.modification_time, info.modification_time) == nil)
	games.close_all()   // let go of the package as it was
	testing.expect_value(t, len(gi_list(at)), 5)   // read anew, the spoiled one is empty
	got := gi_list(at, keep)
	testing.expectf(t, slice.equal(got, whole), "%v", got)
}

// A small level of one square floor, 32 units a side, with a texture of its own: as Quake keeps the
// boxes of its health and ammo.
@(private = "file")
gi_box_level :: proc() -> []u8 {
	f32s :: proc(b: ^[dynamic]u8, values: ..f32) { for v in values do q2_put_u32(b, transmute(u32)v) }
	u16s :: proc(b: ^[dynamic]u8, values: ..int) { for v in values do append(b, u8(v), u8(v >> 8)) }
	context.allocator = context.temp_allocator
	lumps: [15][dynamic]u8
	append(&lumps[0], 0)
	q2_put_u32(&lumps[2], 1)
	q2_put_u32(&lumps[2], 8)
	name: [16]u8
	copy(name[:], "med25")
	append(&lumps[2], ..name[:])
	for v in ([]u32{16, 16, 40, 296, 360, 376}) do q2_put_u32(&lumps[2], v)
	for _ in 0 ..< 256 + 64 + 16 + 4 do append(&lumps[2], 20)
	f32s(&lumps[3], 0, 0, 0, 32, 0, 0, 32, 32, 0, 0, 32, 0)
	f32s(&lumps[6], 1, 0, 0, 0, 0, 1, 0, 0)
	q2_put_u32(&lumps[6], 0)
	q2_put_u32(&lumps[6], 0)
	u16s(&lumps[7], 0, 0, 0, 0, 4, 0)   // plane, side, first edge (4 bytes), edges, texinfo
	for _ in 0 ..< 8 do append(&lumps[7], 255)
	u16s(&lumps[12], 0, 1, 1, 2, 2, 3, 3, 0)
	for i in u32(0) ..< 4 do q2_put_u32(&lumps[13], i)
	for _ in 0 ..< 15 do q2_put_u32(&lumps[14], 0)
	q2_put_u32(&lumps[14], 1)
	out: [dynamic]u8
	q2_put_u32(&out, 29)
	at := 4 + 15 * 8
	for l in lumps {
		q2_put_u32(&out, u32(at))
		q2_put_u32(&out, u32(len(l)))
		at += len(l)
	}
	for l in lumps do append(&out, ..l[:])
	return out[:]
}

// Each game with one of its pickups' models, under the name the game gives it.
@(private = "file")
gi_item_games :: proc(t: ^testing.T, root: string) {
	gi_write(t, fmt.tprintf("%s/q1/id1/pak0.pak", root), gi_pak({
		{"gfx/palette.lmp", gi_palette()}, {"maps/b_bh25.bsp", gi_box_level()}, {"progs/g_nail.mdl", gi_model(t, "", quake.write_mdl)},
	}))
	gi_write(t, fmt.tprintf("%s/q2/baseq2/pak0.pak", root), gi_pak({
		{"pics/colormap.pcx", gi_pcx()}, {"models/weapons/g_shotg/tris.md2", gi_model(t, "", quake.write_md2)},
	}))
	for sub in ([][2]string{{"q3", "baseq3"}, {"oa", "baseoa"}}) {
		pk3 := quake3.build_pk3({{name = "models/weapons2/shotgun/shotgun.md3", data = gi_model(t, "", gi_md3)}})
		defer delete(pk3)
		gi_write(t, fmt.tprintf("%s/%s/%s/pak0.pk3", root, sub[0], sub[1]), pk3)
	}
	um_item_games(t, fmt.tprintf("%s/ut99", root), fmt.tprintf("%s/ut2004", root))
}

@(test)
an_item_brings_the_games_own_model :: proc(t: ^testing.T) {
	root := gi_begin(t, "itemmodels")
	defer gi_end()
	gi_item_games(t, root)
	Try :: struct { code: string, game: int, kind: scene.Item_Kind }
	for try in ([]Try{{"q1", app.GAME_Q1, .Health}, {"q1", app.GAME_Q1, .Machine_Gun}, {"q2", app.GAME_Q2, .Shotgun}, {"q3", app.GAME_Q3, .Shotgun}, {"oa", app.GAME_OA, .Shotgun}, {"ut99", app.GAME_UT99, .Shotgun}, {"ut2004", app.GAME_UT2004, .Shotgun}}) {
		games.set_folder(games.index_of(try.code), fmt.tprintf("%s/%s", root, try.code))
		s: scene.Scene
		defer scene.destroy(&s)
		h: scene.History
		defer scene.history_destroy(&h)
		item := app.Game_Item{try.kind, app.item_game_name(try.game, try.kind)}
		id, why := app.add_item_as(&s, &h, try.game, item, {3, 0.5, -2}, .Both)
		if !testing.expectf(t, why == "", "%s %s: %s", try.code, item.name, why) do continue
		both := scene.find_node(&s, id)
		_, is_group := both.kind.(scene.Group)
		testing.expectf(t, is_group && both.name == item.name, "%s: one thing named %s", try.code, both.name)
		pickup, model: ^scene.Node
		for &n in s.nodes do if n.parent == id {
			if _, is_item := n.kind.(scene.Item); is_item do pickup = &n
			else do model = &n
		}
		if !testing.expectf(t, pickup != nil && model != nil, "%s: the pickup and its model", try.code) do continue
		ref := model.kind.(scene.Shape).(scene.Mesh_Ref)
		m := scene.find_mesh(&s, ref.mesh)
		testing.expectf(t, games.is_ref(m.source) && !m.stand_in && m.library == "", "%s: kept by its name in the game: %s", try.code, m.source)

		// it stands on the floor under the pickup, and goes where the pickup goes
		scene.find_node(&s, id).xform.position += {10, 0, 0}
		lo, hi := scene.Vec3(1e9), scene.Vec3(-1e9)
		place := scene.node_world_xform(&s, model)
		for p in m.positions do for k in 0 ..< 3 {
			lo[k], hi[k] = min(lo[k], (place.position + p * place.scale)[k]), max(hi[k], (place.position + p * place.scale)[k])
		}
		at := scene.node_world_xform(&s, pickup).position
		testing.expectf(t, abs(at.x - 13) < 1e-3 && abs((lo.x + hi.x) / 2 - 13) < 1e-3 && abs((lo.z + hi.z) / 2 + 2) < 1e-3 && abs(lo.y) < 1e-3,
			"%s: pickup at %v, model from %v to %v", try.code, at, lo, hi)

		// the level has the pickup alone: the game draws its model
		lvl := levels.describe_scene(&s)
		defer levels.destroy_level(&lvl)
		testing.expectf(t, len(lvl.items) == 1 && len(lvl.props) == 0 && len(lvl.solids) == 0, "%s: %d items, %d models, %d solids", try.code, len(lvl.items), len(lvl.props), len(lvl.solids))

		testing.expect(t, scene.undo(&s, &h))
		for n in s.nodes do testing.expectf(t, n.hidden, "%s: one undo takes %s away", try.code, n.name)

		// the model by itself is a thing of the level
		alone, _ := app.add_item_as(&s, &h, try.game, item, {0, 0.5, 0}, .Model)
		shape, is_shape := scene.find_node(&s, alone).kind.(scene.Shape)
		_, is_mesh := shape.(scene.Mesh_Ref)
		testing.expectf(t, is_shape && is_mesh && scene.find_node(&s, alone).game_surface == .Solid, "%s: only the model", try.code)
	}
	// Quake's box has its own texture
	box, ok, why := meshio.game_model_read(texture.GAME_FILE + "q1,maps/b_bh25.bsp")
	defer scene.mesh_destroy(&box)
	testing.expectf(t, ok && len(box.group_images) == 1 && box.group_images[0] == texture.GAME_FILE + "q1,maps/b_bh25.bsp#med25", "%s %v", why, box.group_images)
	if ok {
		tex, read, wrong := texture.texture_load(box.group_images[0])
		testing.expectf(t, read && tex.width == 16, "%s", wrong)
	}
}

// Without the game's folder the pickup is added and it says why.
@(test)
an_item_without_its_model_is_the_pickup :: proc(t: ^testing.T) {
	gi_begin(t, "itemalone")
	defer gi_end()
	for as in ([]app.Item_As{.Model, .Both}) do for game in ([]int{app.GAME_Q3, app.GAME_UT99}) {
		s: scene.Scene
		defer scene.destroy(&s)
		h: scene.History
		defer scene.history_destroy(&h)
		id, why := app.add_item_as(&s, &h, game, {.Shotgun, "Gun"}, {1, 0.5, 1}, as)
		_, is_item := scene.find_node(&s, id).kind.(scene.Item)
		testing.expectf(t, is_item && len(s.nodes) == 1 && h.at == 1, "only the pickup, in one step")
		testing.expectf(t, strings.contains(why, "folder isn't set"), "it says why: %s", why)
	}
}

@(private = "file")
gi_md3 :: proc(m: scene.Mesh, name: string) -> ([]u8, bool, string) { return quake.write_md3(m, name) }

// Quake and Quake II read the highest pak first, whatever the case of its name.
@(test)
a_later_pak_replaces_files_of_an_earlier_one :: proc(t: ^testing.T) {
	root := gi_begin(t, "pak-order")
	defer gi_end()
	gi_write(t, fmt.tprintf("%s/pak0.pak", root), gi_pak({{"textures/a.wal", {1}}, {"textures/b.wal", {2}}}))
	gi_write(t, fmt.tprintf("%s/PAK1.PAK", root), gi_pak({{"textures/A.wal", {3}}}))
	paks: quake.Pak_Files
	defer quake.pak_files_destroy(&paks)
	testing.expect(t, quake.pak_files_add_dir(&paks, root))
	a, aok := quake.pak_files_find(&paks, "textures/a.wal")
	b, bok := quake.pak_files_find(&paks, "textures/b.wal")
	testing.expect(t, aok && bok && slice.equal(a, []u8{3}) && slice.equal(b, []u8{2}))
}

@(test)
first_valid_pak_copy_wins_in_the_library :: proc(t: ^testing.T) {
	root := gi_begin(t, "pak-copies")
	defer gi_end()
	data := gi_pak({{"a.wal", {1}}, {"A.WAL", {2}}, {"a.wal", {3}}})
	data[15 + 56] = 255 // First range starts beyond the file.
	path := fmt.tprintf("%s/pak0.pak", root)
	gi_write(t, path, data)
	f: gamecore.Files
	defer gamecore.files_destroy(&f)
	gamecore.files_add_dir(&f, root, ".pak", quake.pak_archive_open)
	got, ok := gamecore.files_read(&f, "a.wal")
	defer delete(got)
	testing.expect(t, ok && slice.equal(got, []u8{2}))
	entry, found := quake.pak_read_entry_file(path, "a.wal")
	defer delete(entry)
	testing.expect(t, found && slice.equal(entry, got))
}

@(test)
pk3_lookup_recovers_duplicates_and_missing_directory :: proc(t: ^testing.T) {
	root := gi_begin(t, "zip-recovery")
	defer gi_end()
	path := fmt.tprintf("%s/test.pk3", root)
	data := quake3.build_pk3({{"a", {1}}, {"A", {2}}})
	defer delete(data)
	gi_write(t, path, data[:32])
	first, ok := quake3.read_pk3_entry(path, "A")
	defer delete(first)
	testing.expect(t, ok && slice.equal(first, []u8{1}))
	data[28], data[29] = 255, 255 // First local payload extends beyond the directory.
	gi_write(t, path, data)
	second, found := quake3.read_pk3_entry(path, "a")
	defer delete(second)
	testing.expect(t, found && slice.equal(second, []u8{2}))
}

@(test)
pk3_lookup_keeps_a_readable_copy_with_a_stale_crc :: proc(t: ^testing.T) {
	root := gi_begin(t, "zip-stale-crc")
	defer gi_end()
	path := fmt.tprintf("%s/test.pk3", root)
	data := quake3.build_pk3({{"a", {1}}, {"A", {2}}})
	defer delete(data)
	data[31] = 3 // Both headers still describe the previous contents.
	gi_write(t, path, data)
	got, ok := quake3.read_pk3_entry(path, "a")
	defer delete(got)
	testing.expect(t, ok && slice.equal(got, []u8{3}))
}
