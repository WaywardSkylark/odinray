// SPDX-License-Identifier: GPL-2.0-or-later
// The Library drawer, opened from Add: the models, pictures, materials, things and scenes in the
// odinray folder and in library folders of your own, each with a small picture. Opening it only
// lists files; a file is read when its picture is first needed, and the picture is then kept
// beside the settings file. What is added is a copy: nothing here ever writes to a file that is
// already in a library.
package main

import "core:fmt"
import "core:hash"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"
import "src:games"
import "src:games/gamecore"
import "src:focus"
import "src:maths"
import "src:meshio"
import "src:panellayout"
import "src:raster"
import "src:lib/savefile"
import "src:scene"
import "src:scenefile"
import "src:sound"
import "src:texture"
import "src:trace"
import "src:ui"

ID_LIBRARY :: 830   // 830..849: the Library drawer
LIBRARY_PIC_W :: 64
LIBRARY_PIC_H :: 48
LIBRARY_CELL_W :: 66
LIBRARY_CELL_H :: 62   // the picture and its name
LIBRARY_STEP_X :: LIBRARY_CELL_W + 4
LIBRARY_STEP_Y :: LIBRARY_CELL_H + 4
LIBRARY_GRID_Y :: panellayout.CONTENT_Y + 42
LIBRARY_FOLDERS :: 1 + sound.LIBRARY_FOLDERS_MAX   // the odinray folder first
LIBRARY_ITEMS_MAX :: 80_000      // shortcut: files past this are not listed, page the list if a library outgrows it
LIBRARY_DIRS_MAX :: 2000
LIBRARY_DRAW_MAX :: 32 << 20     // shortcut: a bigger file gets no picture, since drawing it would hold the window up; draw on a thread to lift it
LIBRARY_LIST_TIME :: 4 * time.Millisecond   // of listing in one frame

Library_Kind :: enum { Model, Picture, Scene, Material }
Library_State :: enum { New, Ready, None }   // of an item's small picture; None: it can't have one
Library_Picture :: [LIBRARY_PIC_W * LIBRARY_PIC_H]u32

Library_Item :: struct {
	path, name, category: string,
	key:     string,   // lower case: its name, then what else a search looks in
	kind:    Library_Kind,
	size:    i64,
	changed: i64,
	state:   Library_State,
	picture: ^Library_Picture,
	sky:     bool,     // a game's sky: it goes in the sky
}

Library_Dir :: struct { path, category: string }   // category "": a library folder itself

Library :: struct {
	on:          bool,
	tab:         int,    // the tool it was opened from: another one leaves it
	items:       [dynamic]Library_Item,
	categories:  [dynamic]string,   // "All" first
	timed, reading: int,            // the game being read, and the last one that was said to take long, from 1
	began:       time.Time,
	category:    int,
	dirs:        [dynamic]Library_Dir,   // every folder found, in the order they are listed
	dir_at:      int,
	game, game_step: int,                // of games.CORES, listed after the folders
	listing:     bool,                   // dirs[dir_at] is open in `it`
	file:        ^os.File,
	it:          os.Read_Directory_Iterator,
	listed:      bool,   // every folder has been read, and the items are in order
	search:      [64]u8,
	search_len:  int,
	scroll:      int,
	picked:      string,   // the path of the chosen item
	press:       [2]int,
	pressed:     bool,
	dragging:    bool,
	want:        string,   // the path of an item on show with no picture yet
	missing:     string,   // the first library file a model here came from that is gone
	missing_count: int,
	missing_for: u64,      // the scene `missing` was worked out for
}
library: Library
library_folder_bufs: [sound.LIBRARY_FOLDERS_MAX][PATH_CAP]u8
library_folder_lens: [sound.LIBRARY_FOLDERS_MAX]int

library_say :: proc(format: string, args: ..any) {
	edit_message = fmt.bprintf(edit_message_buf[:], format, ..args)
}

library_open :: proc() {
	library_close()
	library.on, library.tab = true, panel_tab
	library_refresh()
	find_games()
}

library_close :: proc() {
	library_forget()
	delete(library.items)
	delete(library.categories)
	delete(library.dirs)
	delete(library.picked)
	delete(library.missing)
	delete(library.want)
	library = {}
}

@(private = "file")
library_forget :: proc() {
	if library.listing {
		os.read_directory_iterator_destroy(&library.it)
		os.close(library.file)
	}
	games.list_stop()
	library.listing, library.listed, library.dir_at = false, false, 0
	library.game, library.game_step, library.timed, library.reading = 0, 0, 0, 0
	for i in library.items {
		delete(i.path)
		delete(i.name)
		delete(i.category)
		delete(i.key)
		free(i.picture)
	}
	clear(&library.items)
	for d in library.dirs {
		delete(d.path)
		delete(d.category)
	}
	clear(&library.dirs)
	for c in library.categories do delete(c)
	clear(&library.categories)
}

// The library folder in a place: 0 is the odinray folder, "" is a free one.
library_folder :: proc(i: int) -> string {
	if i == 0 do return export_folder(.Odinray)
	return string(library_folder_bufs[i - 1][:library_folder_lens[i - 1]])
}

// Add a folder, or with `at` 1 and up change or (with "") take out the one there; remembered in
// the settings file when there is one.
set_library_folder :: proc(path: string, at := 0) -> (ok: bool, message: string) {
	at := at
	if path != "" do for i in 0 ..< LIBRARY_FOLDERS do if i != at || at == 0 {
		if library_folder(i) == path do return false, "That folder is in the library already."
	}
	if at == 0 {
		for i := LIBRARY_FOLDERS - 1; i > 0; i -= 1 do if library_folder(i) == "" do at = i
		if at == 0 do return false, "The library is full: take a folder out first."
	}
	library_folder_lens[at - 1] = copy(library_folder_bufs[at - 1][:], path)
	if library.on do library_refresh()
	if folds_settings_path == "" do return true, ""   // set only for the real window, never in tests
	settings, read := sound.read_settings(folds_settings_path)
	if !read do return true, "not remembered: could not read the settings file"
	settings.library_folders, settings.library_folder_lens = library_folder_bufs, library_folder_lens
	if !sound.save_settings(folds_settings_path, settings) do return true, "not remembered: could not save the settings file"
	return true, ""
}

// Read the folders again from the start.
library_refresh :: proc() {
	library_forget()
	for i in 0 ..< LIBRARY_FOLDERS do if f := library_folder(i); f != "" do library_add_dir(f, "")
}

@(private = "file")
library_add_dir :: proc(path, category: string) {
	if len(library.dirs) >= LIBRARY_DIRS_MAX do return
	for d in library.dirs do if d.path == path do return   // a library folder inside another
	append(&library.dirs, Library_Dir{strings.clone(path), strings.clone(category)})
}

library_kind :: proc(name: string) -> (kind: Library_Kind, stem: string, ok: bool) {
	stem = filepath.short_stem(name)
	switch strings.to_lower(filepath.ext(name), context.temp_allocator) {
	case ".obj", ".gltf", ".glb", ".md3", ".md2", ".mdl": return .Model, stem, true
	case ".png", ".jpg", ".jpeg", ".tga", ".bmp":         return .Picture, stem, true
	case scenefile.MATERIAL_EXT:                           return .Material, stem, true
	case ".odinray":                                      return .Scene, stem, true
	}
	return
}

// List for a few milliseconds more; true when the drawer has something new to show.
library_list :: proc(budget := LIBRARY_LIST_TIME) -> bool {
	if library.listed do return false
	start := time.now()
	for library.dir_at < len(library.dirs) {
		dir := library.dirs[library.dir_at]
		if !library.listing {
			f, err := os.open(dir.path)
			if err != nil {   // gone, or not ours to read
				library.dir_at += 1
				continue
			}
			library.file, library.it, library.listing = f, os.read_directory_iterator_create(f), true
		}
		done := true
		for info in os.read_directory_iterator(&library.it) {
			library_found(dir, info)
			if time.since(start) > budget {
				done = false
				break
			}
		}
		if done {
			os.read_directory_iterator_destroy(&library.it)
			os.close(library.file)
			library.listing = false
			library.dir_at += 1
		}
		if time.since(start) > budget do return true
	}
	if library.timed != library.game + 1 do library.timed, library.began = library.game + 1, start
	else if library.reading != library.timed && library.game < len(games.CORES) && time.since(library.began) > 2 * time.Second {
		library.reading = library.timed
		library_say("Reading what %s has. The first time can take minutes on a slow disk; go on working meanwhile.", games.CORES[library.game].name)
	}
	if library.game == 0 && library.game_step == 0 && len(library.categories) == 0 do library_sort()   // the folders' own things can be narrowed already
	for library.game < len(games.CORES) {
		keep := "" if folds_settings_path == "" else fmt.tprintf("%s/lists", filepath.dir(folds_settings_path))
		if library.game_step == 0 && !games.list_ready(library.game, keep) do return false
		done := games.list(library.game, library.game_step, library_found_in_game, nil, keep)
		library.game_step += 1
		if done {
			if games.folder_of(library.game) != "" do library_sort()   // each game shows when it is read, not after the last one
			library.game, library.game_step = library.game + 1, 0
		}
		if time.since(start) > budget do return true
	}
	if library.reading != 0 do library_say("The games' models and pictures are all in the list now")
	library.reading = 0
	library.listed = true
	return true
}

@(private = "file")
library_found :: proc(dir: Library_Dir, info: os.File_Info) {
	if strings.has_prefix(info.name, ".") do return
	path, _ := filepath.join({dir.path, info.name}, context.temp_allocator)
	if info.type == .Directory {   // a link to a folder is not followed: it could lead back here
		library_add_dir(path, dir.category if dir.category != "" else info.name)
		return
	}
	kind, stem, known := library_kind(info.name)
	if !known || len(library.items) >= LIBRARY_ITEMS_MAX do return
	category := dir.category if dir.category != "" else filepath.base(dir.path)
	append(&library.items, Library_Item{
		path = strings.clone(path), name = strings.clone(stem), category = strings.clone(category),
		key = strings.to_lower(fmt.tprintf("%s\n%s", stem, category)),
		kind = kind, size = info.size, changed = time.to_unix_nanoseconds(info.modification_time),
	})
}

@(private = "file")
library_found_in_game :: proc(_: rawptr, a: gamecore.Asset) {
	if len(library.items) >= LIBRARY_ITEMS_MAX do return
	game := games.CORES[library.game]
	path := games.ref(game.code, a.path)
	name := games.ref_name(path)
	sky := false
	if a.kind == .Picture do if shown, is_sky := games.sky_name(a.path); is_sky do name, sky = shown, true
	category := fmt.aprintf("%s %s", game.name, "models" if a.kind == .Model else "skies" if sky else "pictures")
	append(&library.items, Library_Item{
		path = path, name = strings.clone(name), category = category,
		key = strings.to_lower(fmt.tprintf("%s\n%s\n%s", name, category, a.path)),
		kind = .Model if a.kind == .Model else .Picture,
		sky = sky,
		changed = i64(hash.fnv64a(transmute([]u8)games.folder_of(library.game))),   // another folder: another picture
	})
}

// A scene's own files (room-mesh2.glb, room-mesh2-group0.png, room-picture1.png) are part of it.
library_side_file :: proc(path: string, scenes: map[string]bool) -> bool {
	for i := strings.last_index_byte(path, '-'); i > 0; i = strings.last_index_byte(path[:i], '-') {
		if !scenes[path[:i]] do continue
		for part in ([2]string{"mesh", "picture"}) {
			rest := path[i + 1:]
			if strings.has_prefix(rest, part) && len(rest) > len(part) && rest[len(part)] >= '0' && rest[len(part)] <= '9' do return true
		}
	}
	return false
}

@(private = "file")
library_sort :: proc() {
	scenes := make(map[string]bool, context.temp_allocator)
	for i in library.items do if i.kind == .Scene || i.kind == .Material do scenes[i.path[:len(i.path) - len(filepath.ext(i.path))]] = true
	kept := 0
	for i in library.items {
		if i.kind in (bit_set[Library_Kind]{.Model, .Picture}) && library_side_file(i.path, scenes) {
			delete(i.path)
			delete(i.name)
			delete(i.category)
			delete(i.key)
			free(i.picture)
			continue
		}
		library.items[kept] = i
		kept += 1
	}
	resize(&library.items, kept)
	slice.sort_by(library.items[:], proc(a, b: Library_Item) -> bool {
		return a.key < b.key if a.key != b.key else a.path < b.path
	})
	chosen := ""
	if library.category > 0 && library.category < len(library.categories) do chosen = strings.clone(library.categories[library.category], context.temp_allocator)
	for c in library.categories do delete(c)
	clear(&library.categories)
	names := make(map[string]bool, context.temp_allocator)
	append(&library.categories, strings.clone("All"))
	for i in library.items do if !names[i.category] {
		names[i.category] = true
		append(&library.categories, strings.clone(i.category))
	}
	slice.sort(library.categories[1:])
	if chosen != "" {
		library.category = 0
		for c, i in library.categories do if c == chosen do library.category = i
	}
}

// The items to show, by index: those of the category whose name or folder has the searched text.
library_shown :: proc() -> []int {
	out := make([dynamic]int, context.temp_allocator)
	search := strings.to_lower(strings.trim_space(string(library.search[:library.search_len])), context.temp_allocator)
	category := library.categories[library.category] if library.category > 0 && library.category < len(library.categories) else ""
	for item, i in library.items {
		if category != "" && item.category != category do continue
		if search != "" && !strings.contains(item.key, search) do continue
		append(&out, i)
	}
	return out[:]
}

library_find :: proc(path: string) -> ^Library_Item {
	path := path
	if !strings.has_prefix(path, "data:") do path, _ = filepath.clean(path, context.temp_allocator)   // as the listing spells it, on Windows with \ too; a game's things keep their names
	for &i in library.items do if i.path == path do return &i
	return nil
}

// The small pictures. Each is a file named by its item's path, with the size and date the item
// had, so a changed item is drawn again and its old picture is written over.

Library_Picture_File :: struct {
	magic:   [8]u8,
	size:    i64,
	changed: i64,
	picture: Library_Picture,
}
LIBRARY_MAGIC :: [8]u8{'o', 'd', 'r', 'p', 'i', 'c', '0', '1'}

library_picture_path :: proc(item: Library_Item) -> string {
	if folds_settings_path == "" do return ""   // as in tests: nothing is kept
	return fmt.tprintf("%s/thumbs/%016x.thumb", filepath.dir(folds_settings_path), hash.fnv64a(transmute([]u8)item.path))
}

// The kept picture of an item, when it is still right.
library_picture_read :: proc(item: ^Library_Item) -> bool {
	path := library_picture_path(item^)
	if path == "" do return false
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil || len(data) != size_of(Library_Picture_File) do return false
	kept := new(Library_Picture_File, context.temp_allocator)
	mem.copy(kept, raw_data(data), len(data))
	if kept.magic != LIBRARY_MAGIC || kept.size != item.size || kept.changed != item.changed do return false
	item.picture = new_clone(kept.picture)
	item.state = .Ready
	return true
}

// Draw an item's picture and keep it.
library_picture_make :: proc(item: ^Library_Item) {
	item.state = .None
	if item.size > LIBRARY_DRAW_MAX do return
	texture.texture_borrow_begin()
	defer texture.texture_borrow_end()
	out := new(Library_Picture)
	ok := library_draw_picture(item.path, out) if item.kind == .Picture else library_draw_things(item^, out)
	if !ok {
		free(out)
		return
	}
	item.picture, item.state = out, .Ready
	path := library_picture_path(item^)
	if path == "" do return
	kept := new(Library_Picture_File, context.temp_allocator)
	kept^ = {LIBRARY_MAGIC, item.size, item.changed, out^}
	_ = os.make_directory_all(filepath.dir(path))
	_ = savefile.write(path, mem.ptr_to_bytes(kept))   // not kept: it is drawn again next time
}

// A picture shrunk to fit the middle, over the drawer's colour.
@(private = "file")
library_draw_picture :: proc(path: string, out: ^Library_Picture) -> bool {
	tex, ok, _ := texture.texture_load_view(path)
	if !ok || tex.width <= 0 || tex.height <= 0 do return false
	for &p in out do p = ui.COLORS.field
	w, h := LIBRARY_PIC_W, max(tex.height * LIBRARY_PIC_W / tex.width, 1)
	if h > LIBRARY_PIC_H do w, h = max(tex.width * LIBRARY_PIC_H / tex.height, 1), LIBRARY_PIC_H
	x0, y0 := (LIBRARY_PIC_W - w) / 2, (LIBRARY_PIC_H - h) / 2
	for y in 0 ..< h do for x in 0 ..< w {
		sum: [3]int
		N :: 4   // samples each way in one small pixel
		for j in 0 ..< N do for i in 0 ..< N {
			sx, sy := (x * N + i) * tex.width / (w * N), (y * N + j) * tex.height / (h * N)
			at := (sy * tex.width + sx) * 4
			for k in 0 ..< 3 do sum[k] += int(tex.pixels[at + k])
		}
		out[(y0 + y) * LIBRARY_PIC_W + x0 + x] = u32(sum[0] / (N * N)) << 16 | u32(sum[1] / (N * N)) << 8 | u32(sum[2] / (N * N))
	}
	return true
}

// A model, thing or scene as the viewport draws it, at twice the size and shrunk.
@(private = "file")
library_draw_things :: proc(item: Library_Item, out: ^Library_Picture) -> bool {
	s, _, ok := library_load(item)
	defer scene.destroy(&s)
	if !ok do return false
	if len(s.lights) == 0 {   // a model alone: the first scene's sun and sky, and a camera on it
		like := scene.default_scene()
		defer scene.destroy(&like)
		append(&s.lights, ..like.lights[:])
		s.sky, s.camera = like.sky, like.camera
		library_look_at(&s)
	}
	view := raster.target_make(LIBRARY_PIC_W * 2, LIBRARY_PIC_H * 2)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	for y in 0 ..< LIBRARY_PIC_H do for x in 0 ..< LIBRARY_PIC_W {
		sum: [3]u32
		for k in 0 ..< 4 {
			p := view.color[(y * 2 + k / 2) * view.w + x * 2 + k % 2]
			sum += {p >> 16 & 255, p >> 8 & 255, p & 255}
		}
		out[y * LIBRARY_PIC_W + x] = sum[0] / 4 << 16 | sum[1] / 4 << 8 | sum[2] / 4
	}
	return true
}

// The box round every free-standing thing in a scene.
@(private = "file")
library_bounds :: proc(s: ^scene.Scene) -> (lo, hi: maths.Vec3) {
	any_yet := false
	for &n in s.nodes {
		if n.parent != 0 || n.hidden do continue
		a, b, ok := node_bounds(s, n.id)
		if !ok do a, b = n.xform.position, n.xform.position
		if !any_yet do lo, hi = a, b
		for k in 0 ..< 3 do lo[k], hi[k] = min(lo[k], a[k]), max(hi[k], b[k])
		any_yet = true
	}
	return
}

@(private = "file")
library_look_at :: proc(s: ^scene.Scene) {
	lo, hi := library_bounds(s)
	s.camera.target, s.camera.distance = focus.frame_camera(s.camera, lo, hi, LIBRARY_PIC_W, LIBRARY_PIC_H, 0.97)
}

// The first scene's ball in a material, with the camera on it.
@(private = "file")
library_ball :: proc(m: scene.Material) -> scene.Scene {
	s := scene.default_scene()
	s.nodes[0].hidden = true   // the ground
	s.materials[s.nodes[1].material] = m
	library_look_at(&s)
	return s
}

// An item's file as a scene of its own; destroy it also when it failed.
library_load :: proc(item: Library_Item) -> (s: scene.Scene, message: string, ok: bool) {
	if item.kind == .Model {
		id, why := import_model(&s, nil, item.path)
		return s, why, id != 0
	}
	if item.kind == .Material {   // on a ball
		m, read, why := scenefile.load_material(item.path)
		s = library_ball(m)
		return s, why, read
	}
	read, why := scenefile.load(item.path, &s, keep = true)
	defer delete(why)
	return s, fmt.tprintf("%s", why), read && len(s.nodes) > 0
}

// Make a mesh the scene's own: it is saved with the scene, never to the file it came from.
library_own :: proc(m: ^scene.Mesh, from: string) {
	meshio.pin_pictures(m)
	delete(m.source)
	m.source = ""
	delete(m.library)
	m.library = strings.clone(from)
}

// Put the things of one scene into another, standing on `at` and as one group when there are
// several: one undo step. The ground is left out where there is one already.
library_put :: proc(s: ^scene.Scene, h: ^scene.History, from: ^scene.Scene, name: string, at: maths.Vec3) -> scene.Node_ID {
	is_ground :: proc(n: scene.Node) -> bool {
		shape, _ := n.kind.(scene.Shape)
		_, plane := shape.(scene.Plane)
		return plane && !n.hidden
	}
	grounded := false
	for n in s.nodes do if is_ground(n) do grounded = true
	ids := make([dynamic]scene.Node_ID, context.temp_allocator)
	for n in from.nodes do if n.parent == 0 && !n.hidden && !(grounded && is_ground(n)) do append(&ids, n.id)
	clip := scene.copy_nodes(from, ids[:])
	defer scene.destroy(&clip)
	if len(clip.nodes) == 0 do return 0
	step := h.at
	library_materials(s, h, from, &clip)
	lo, hi := library_bounds(&clip)
	shift := at - maths.Vec3{(lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2}
	for &n in clip.nodes do if n.parent == 0 do n.xform.position += shift
	tops := scene.paste_nodes(s, h, &clip, 0)
	id := tops[0]
	if len(tops) > 1 do if group := scene.group_nodes(s, h, tops); group != 0 {
		id = group
		n := scene.find_node(s, group)
		delete(n.name)
		n.name = strings.clone(name)
	}
	scene.one_action(h, step)
	return id
}

// Give a clip's things their materials in scene `s`: one just like it that is there, or a new one.
@(private = "file")
library_materials :: proc(s: ^scene.Scene, h: ^scene.History, from, clip: ^scene.Scene) {
	here :: proc(s: ^scene.Scene, h: ^scene.History, m: scene.Material) -> scene.Material_ID {
		for other, i in s.materials do if other == m do return scene.Material_ID(i)
		return scene.add_material_step(s, h, m)
	}
	for &n in clip.nodes do if int(n.material) < len(from.materials) do n.material = here(s, h, from.materials[n.material])
	for &m in clip.meshes do for &look in m.group_look do if look != 0 {
		look = u32(here(s, h, from.materials[look - 1])) + 1 if int(look - 1) < len(from.materials) else 0
	}
}

// Add an item: a model or things stand on `at`, a material or picture goes on the thing `on`.
// One undo step. Returns the thing to select.
library_add :: proc(s: ^scene.Scene, h: ^scene.History, item: Library_Item, at: maths.Vec3, on: scene.Node_ID) -> (id: scene.Node_ID, ok: bool) {
	n := scene.find_node(s, on)
	if n != nil && n.hidden do n = nil
	if item.sky do return on, library_to_sky(s, h, item)
	if (item.kind == .Material || item.kind == .Picture) && n == nil {
		library_say("Pick a thing first: %s goes on it.", item.name)
		return on, false
	}
	if item.kind == .Picture {
		if put, why := look_drop_picture(s, h, on, item.path); !put {
			library_say("could not use %s: %s", item.name, why)
			return on, false
		}
		return on, true
	}
	if item.kind == .Material {
		m, read, wrong := scenefile.load_material(item.path)
		if !read {
			library_say("could not use %s: %s", item.name, wrong)
			return on, false
		}
		from := h.at
		v := scene.node_values(n)
		v.material = scene.add_material_step(s, h, m)
		scene.set_node(s, h, on, v, false)
		scene.one_action(h, from)
		return on, true
	}
	from, why, loaded := library_load(item)
	defer scene.destroy(&from)
	if !loaded {
		library_say("could not add %s: %s", item.name, why if why != "" else "there is nothing in it")
		return on, false
	}
	if !games.is_ref(item.path) do for &m in from.meshes do library_own(&m, item.path)   // a game's stays in its files
	id = library_put(s, h, &from, item.name, at)
	if id == 0 {
		library_say("could not add %s: there is nothing in it", item.name)
		return on, false
	}
	if why != "" do library_say("added %s, but not all of it could be read: %s", item.name, why)
	else do library_say("added %s", item.name)
	return id, true
}

// Put a library picture in the sky (one undo step).
library_to_sky :: proc(s: ^scene.Scene, h: ^scene.History, item: Library_Item) -> bool {
	ok, why := sky_set_picture(s, h, item.path)
	if !ok do library_say("could not use %s: %s", item.name, why)
	else if why != "" do library_say("the sky shows %s now; %s", item.name, why)
	else do library_say("the sky shows %s now", item.name)
	return ok
}

// Keep a library material or picture in the scene without putting it on anything (one undo step):
// it is listed at the end of the Things tree. A picture is kept on a plain white material.
library_store :: proc(s: ^scene.Scene, h: ^scene.History, item: Library_Item) -> bool {
	m := scene.Material{color = {1, 1, 1}, roughness = 0.7}
	ok: bool
	why: string
	if item.kind == .Material do m, ok, why = scenefile.load_material(item.path)
	else {
		m.pattern = {kind = .Picture, scale = 1}
		m.pattern.picture, ok, why = look_picture_id(item.path)
	}
	if !ok {
		library_say("could not use %s: %s", item.name, why)
		return false
	}
	set_shelf_tree(true)   // where it shows
	for other in s.materials do if other == m {
		library_say("%s is in the scene already", item.name)
		return true
	}
	scene.add_material_step(s, h, m)
	library_say("%s is kept in the scene, at the end of the Things tree", item.name)
	return true
}

// Where new files go: the first folder there is, or "".
library_first_folder :: proc() -> string {
	for i in 0 ..< LIBRARY_FOLDERS do if f := library_folder(i); f != "" do return f
	return ""
}

// Save the thing, or only its material, as a new file in the first library folder. A file that
// is there already is never written over.
library_keep :: proc(s: ^scene.Scene, id: scene.Node_ID, material_only: bool) -> (path: string, ok: bool, message: string) {
	n := scene.find_node(s, id)
	if n == nil || n.hidden do return "", false, "pick a thing first"
	root := library_first_folder()
	if root == "" do return "", false, "choose a library folder first (Folders)"
	if !os.is_dir(root) do return "", false, fmt.tprintf("the library folder %s is missing", root)

	clip := scene.default_scene()
	defer scene.destroy(&clip)
	material := scene.Material{}
	if int(n.material) < len(s.materials) do material = s.materials[n.material]
	else if material_only do return "", false, "it has no material"
	if !material_only {
		empty: scene.History
		defer scene.history_destroy(&empty)
		clear(&clip.materials)
		for node in clip.nodes do delete(node.name)
		clear(&clip.nodes)
		part := scene.copy_nodes(s, {id})
		defer scene.destroy(&part)
		append(&part.materials, ..s.materials[:])
		for &m in part.meshes {
			library_own(&m, "")
		}
		if library_put(&clip, &empty, &part, n.name, {}) == 0 do return "", false, "there is nothing to save"
		library_look_at(&clip)
	}

	dir, _ := filepath.join({root, "Materials" if material_only else "Things"}, context.temp_allocator)
	if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) do return "", false, fmt.tprintf("could not make the folder %s", dir)
	stem := library_file_name(n.name)
	name := stem
	for k := 2; library_name_taken(dir, name); k += 1 do name = fmt.tprintf("%s %d", stem, k)
	base := fmt.tprintf("%s/%s", dir, name)
	if material_only {
		if !library_keep_pictures(&material, fmt.tprintf("%s-picture1", base)) do return "", false, fmt.tprintf("could not save its pictures in %s", dir)
		path = fmt.tprintf("%s%s", base, scenefile.MATERIAL_EXT)
		if !scenefile.save_material(path, material) do return "", false, fmt.tprintf("could not save %s", path)
		return path, true, ""
	}
	path = fmt.tprintf("%s.odinray", base)
	pictures := true
	for &m, i in clip.meshes do for &img, g in m.group_images {
		if !texture.texture_is_painted(img) do continue
		own := fmt.tprintf("%s-mesh%d-group%d.png", base, i + 1, g)
		if !library_keep_picture(img, own) {
			pictures = false
			continue
		}
		delete(img)
		img = strings.clone(own)
		if g < len(m.group_texture_paths) {
			delete(m.group_texture_paths[g])
			m.group_texture_paths[g] = strings.clone(own)
		}
	}
	for &m, i in clip.meshes do for &mask, g in m.group_mask {
		if !texture.texture_is_painted(mask) do continue
		own := fmt.tprintf("%s-mesh%d-group%d-mask.png", base, i + 1, g)
		if !library_keep_picture(mask, own) {
			pictures = false
			continue
		}
		delete(mask)
		mask = strings.clone(own)
	}
	for &m, i in clip.materials do if !library_keep_pictures(&m, fmt.tprintf("%s-picture%d", base, i + 1)) do pictures = false
	if !pictures do return "", false, fmt.tprintf("could not save its pictures in %s", dir)
	if !meshio.save_scene_meshes(&clip, path, copy_only = true) || !scenefile.save(path, &clip) do return "", false, fmt.tprintf("could not save %s", path)
	return path, true, ""
}

// A painted picture gets a file of its own, so painting on either copy leaves the other alone. Any
// other picture stays where it is.
@(private = "file")
library_keep_picture :: proc(name, path: string) -> bool {
	tex := texture.texture_lookup(name)
	if tex == nil do return false
	png := texture.texture_png(tex) or_return
	return savefile.write(path, png) == nil
}

// The same for each painted picture of a material: STEM.png, STEM-2.png and so on.
@(private = "file")
library_keep_pictures :: proc(m: ^scene.Material, stem: string) -> bool {
	for p, i in scene.material_pictures(m) {
		name := scene.picture_name(p.picture)
		if !texture.texture_is_painted(name) do continue
		own := fmt.tprintf("%s.png", stem) if i == 0 else fmt.tprintf("%s-%d.png", stem, i + 1)
		library_keep_picture(name, own) or_return
		p.picture = scene.picture_intern(own)
	}
	return true
}

// Whether a scene of this name, or side files of one, are in the folder.
@(private = "file")
library_name_taken :: proc(dir, name: string) -> bool {
	infos, err := os.read_directory_by_path(dir, -1, context.temp_allocator)
	if err != nil do return false
	for i in infos {
		if len(i.name) > len(name) && strings.equal_fold(i.name[:len(name)], name) && (i.name[len(name)] == '.' || i.name[len(name)] == '-') do return true
	}
	return false
}

// A thing's name as a file name every system takes.
library_file_name :: proc(name: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for ch in name {
		if strings.builder_len(b) >= 60 do break
		switch ch {
		case 0 ..< ' ', '/', '\\', ':', '*', '?', '"', '<', '>', '|', '.': strings.write_byte(&b, '_')
		case: strings.write_rune(&b, ch)
		}
	}
	out := strings.trim_space(strings.to_string(b))
	return out if out != "" else "Thing"
}

// The library files models here came from that are gone. The models themselves are whole.
library_find_missing :: proc(s: ^scene.Scene) {
	delete(library.missing)
	library.missing, library.missing_count, library.missing_for = "", 0, s.generation
	seen := make(map[string]bool, context.temp_allocator)
	for n in s.nodes {
		if n.hidden do continue
		shape, _ := n.kind.(scene.Shape)
		ref, is_mesh := shape.(scene.Mesh_Ref)
		m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
		if m == nil || m.library == "" || seen[m.library] do continue
		seen[m.library] = true
		if os.exists(m.library) do continue
		if library.missing_count == 0 do library.missing = strings.clone(m.library)
		library.missing_count += 1
	}
}

// The missing file was found (or chosen) somewhere else.
library_relink :: proc(s: ^scene.Scene, path: string) {
	for &m in s.meshes do if library.missing != "" && m.library == library.missing {
		delete(m.library)
		m.library = strings.clone(path)
	}
	scene.touch(s)
	library_find_missing(s)
}

// Called each frame: list more, and draw one picture that is wanted. Not while a render, an
// export or an autosave runs (`busy`): they read pictures the drawing lets go of.
library_work :: proc(s: ^scene.Scene, busy: bool) -> bool {
	news := games.find_news()   // the settings page shows it as well
	if !library.on do return news
	if library.missing_for != s.generation do library_find_missing(s)
	changed := library_list() || news
	if busy || library.want == "" do return changed
	if item := library_find(library.want); item != nil && item.state == .New do library_picture_make(item)
	delete(library.want)
	library.want = ""
	return true
}

library_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	Y :: panellayout.CONTENT_Y
	LEFT_W :: 90
	RIGHT_W :: W - LEFT_W - 2
	RIGHT_X := X + LEFT_W + 2
	ADD_W :: 68
	bottom := panellayout.tray_top(c.h, tray_open)
	row2 := bottom - 23
	row1 := row2 - 21

	if ui.button(c, ID_LIBRARY + 4, RIGHT_X, row2, RIGHT_W, 18, "Done") {
		library_close()
		return selected
	}
	ui.tooltip(c, RIGHT_X, row2, RIGHT_W, 18, "Close the library")

	// The search box and its hint.
	if ui.text_field(c, ID_LIBRARY, X, Y, W, 18, library.search[:], &library.search_len) do library.scroll = 0
	if library.search_len == 0 && c.focus_id != ID_LIBRARY do ui.label(c, X + 5, Y + 5, "Search", true)
	ui.tooltip(c, X, Y, W, 18, "Type part of a name or a folder's name")   // off the drawer's title
	if ui.button(c, ID_LIBRARY + 1, RIGHT_X, Y + 21, RIGHT_W, 18, "Folders") do settings_open_at(.Library)
	ui.tooltip(c, RIGHT_X, Y + 21, RIGHT_W, 18, "Choose which folders the library looks in (in the settings)")

	grid := ui.Rect{X, LIBRARY_GRID_Y, W, row1 - 4 - LIBRARY_GRID_Y}
	if library.missing_count > 0 {
		grid.h -= 21
		text := "1 source gone" if library.missing_count == 1 else fmt.tprintf("%d sources gone", library.missing_count)
		ui.label(c, X, row1 - 16, text)
		ui.tooltip(c, X, row1 - 20, LEFT_W, 16, fmt.tprintf("Added from %s, which is gone. The model here is a copy and is whole.", library.missing))
		if ui.button(c, ID_LIBRARY + 6, RIGHT_X, row1 - 21, RIGHT_W, 18, "Find...") do request_file_dialog(.Library_Source, "")
		ui.tooltip(c, RIGHT_X, row1 - 21, RIGHT_W, 18, "Choose where that file is now")
	}
	library_game_row(c, &grid)
	shown := library_shown()
	library_grid(c, grid, shown)

	item := library_find(library.picked)
	if ui.button(c, ID_LIBRARY + 2, X, row1, ADD_W, 18, "Add", enabled = item != nil) && item != nil {
		at := maths.Vec3{s.camera.target.x, 0, s.camera.target.z}
		if id, ok := library_add(s, history, item^, at, selected); ok {
			selected = id
			sound.play(.Add)
		} else do sound.play(.Error)
	}
	ui.tooltip(c, X, row1, ADD_W, 18, "Put a copy in the scene; a material or picture goes on the picked thing, a game's sky in the sky. Or drag it into the view.")
	n := scene.find_node(s, selected)
	can := n != nil && !n.hidden
	for k in 0 ..< 2 {
		at := [2][3]int{{X, row2, LEFT_W}, {X + ADD_W + 2, row1, W - ADD_W - 2}}[k]
		if ui.button(c, ID_LIBRARY + 3 + 2 * k, at[0], at[1], at[2], 18, "Add to library" if k == 0 else "Keep look", enabled = can) {
			if path, ok, why := library_keep(s, selected, material_only = k == 1); ok {
				library_say("%s is in the library now, under %s", filepath.base(path), filepath.base(filepath.dir(path)))
				library_refresh()
				sound.play(.Add)
			} else {
				library_say("could not add it to the library: %s", why)
				sound.play(.Error)
			}
		}
		ui.tooltip(c, at[0], at[1], at[2], 18, "Save the picked thing as a new file in the library" if k == 0 else "Save only the picked thing's material in the library")
	}

	selected = library_drag(c, s, history, selected)

	// Last, so its list opens over the things.
	if len(library.categories) > 0 {
		if now := ui.dropdown(c, ID_LIBRARY + 7, X, Y + 21, LEFT_W, 18, library.categories[:], library.category); now != library.category {
			library.category, library.scroll = now, 0
		}
		ui.tooltip(c, X, Y + 21, LEFT_W, 18, "Show one folder's things")
	}
	return selected
}

// Over the things: a game that was found and isn't set, to use with one press.
@(private = "file")
library_game_row :: proc(c: ^ui.Context, grid: ^ui.Rect) {
	@(static) passed: bit_set[0 ..< len(games.CORES)]   // the ones not wanted, until the program ends
	for core, at in games.CORES {
		folder := games.offer(at)
		if folder == "" || at in passed do continue
		NOT_W :: 18
		if ui.button(c, ID_LIBRARY + 8, grid.x, grid.y, grid.w - NOT_W - 2, 18, fmt.tprintf("Use %s", core.name)) {
			said, ok := take_found_game(at)
			library_say("%s", said)
			sound.play(.Add if ok else .Error)
		} else do ui.tooltip(c, grid.x, grid.y, grid.w - NOT_W - 2, 18, fmt.tprintf("%s was found in %s. Press to list its models and pictures here.", core.name, folder))
		if ui.button(c, ID_LIBRARY + 9, grid.x + grid.w - NOT_W, grid.y, NOT_W, 18, "x") do passed += {at}
		ui.tooltip(c, grid.x + grid.w - NOT_W, grid.y, NOT_W, 18, "Not now. It stays in the settings, under Games.")
		grid.y += 21
		grid.h -= 21
		return
	}
}

// The first thing in the list while a game isn't set: how to add one. Its height, 0 when all are.
@(private = "file")
library_missing_row :: proc(c: ^ui.Context, grid: ui.Rect, y: int) -> int {
	names := make([dynamic]string, context.temp_allocator)
	for core, at in games.CORES do if games.missing(at) do append(&names, core.name)
	if len(names) == 0 || library.search_len > 0 do return 0
	clip := grid
	if ui.button(c, ID_LIBRARY + 10, grid.x, y, grid.w - 6, 18, "Add a game...", &clip) do settings_open_at(.Games)
	if y >= grid.y do ui.tooltip(c, grid.x, y, grid.w - 6, 18, fmt.tprintf("No folder yet for: %s. Choose where each is, and its models and pictures show here.", strings.join(names[:], ", ", context.temp_allocator)))
	return 21
}

@(private = "file")
library_grid :: proc(c: ^ui.Context, grid: ui.Rect, shown: []int) {
	delete(library.want)
	library.want = ""
	if len(shown) == 0 {
		head := library_missing_row(c, grid, grid.y)
		none := true
		for i in 0 ..< LIBRARY_FOLDERS do if library_folder(i) != "" do none = false
		if len(library.items) > 0 do none = false
		lines := [2]string{"Nothing found", ""}
		if none do lines = {"Choose a folder with", "models: press Folders"}
		else if !library.listed do lines = {"Looking...", ""}
		else if len(library.items) == 0 do lines = {"No models or pictures", "in these folders yet"}
		for l, i in lines do ui.label(c, grid.x, grid.y + head + 6 + i * 10, l, true)
		return
	}
	head := library_missing_row(c, grid, grid.y - library.scroll)
	content := head + (len(shown) + 1) / 2 * LIBRARY_STEP_Y
	inside := !ui.pointer_held(c) && ui.inside(grid, c.pointer.x, c.pointer.y)
	if inside do library.scroll -= c.pointer.wheel * LIBRARY_STEP_Y / 2
	library.scroll = clamp(library.scroll, 0, max(content - grid.h, 0))
	if content > grid.h {   // where in the list this is
		bar := max(grid.h * grid.h / content, 8)
		ui.fill_at(c, grid, grid.x + grid.w - 3, grid.y, 3, grid.h, ui.COLORS.field)
		ui.fill_at(c, grid, grid.x + grid.w - 3, grid.y + (grid.h - bar) * library.scroll / (content - grid.h), 3, bar, ui.COLORS.dim)
	}
	first := max(library.scroll - head, 0) / LIBRARY_STEP_Y * 2
	for k in first ..< len(shown) {
		cell := ui.Rect{grid.x + k % 2 * LIBRARY_STEP_X, grid.y + head + k / 2 * LIBRARY_STEP_Y - library.scroll, LIBRARY_CELL_W, LIBRARY_CELL_H}
		if cell.y >= grid.y + grid.h do break
		item := &library.items[shown[k]]
		if item.state == .New && !library_picture_read(item) && library.want == "" do library.want = strings.clone(item.path)
		over := inside && ui.inside(cell, c.pointer.x, c.pointer.y)
		chosen := item.path == library.picked
		ui.fill_at(c, grid, cell.x, cell.y, cell.w, cell.h, ui.COLORS.accent if chosen else (ui.COLORS.hover if over else ui.COLORS.button))
		library_blit(c, grid, cell.x + 1, cell.y + 1, item^)
		ui.text_at(c, grid, cell.x + 2, cell.y + LIBRARY_PIC_H + 4, middle_cut(item.name, LIBRARY_PIC_W), ui.COLORS.text)
		if !over do continue
		c.over = true
		if c.pointer.pressed {
			delete(library.picked)
			library.picked = strings.clone(item.path)
			library.press, library.pressed = {c.pointer.x, c.pointer.y}, true
			c.changed = true
		}
		KINDS := [Library_Kind]string{.Model = "a model", .Picture = "a picture", .Scene = "a thing or scene", .Material = "a material"}
		top := max(cell.y, grid.y)
		ui.tooltip(c, cell.x, top, cell.w, min(cell.y + cell.h, grid.y + grid.h) - top, games.ref_text(item.path) if games.is_ref(item.path) else fmt.tprintf("%s: %s in %s", item.name, KINDS[item.kind], item.category))
	}
}

@(private = "file")
library_blit :: proc(c: ^ui.Context, clip: ui.Rect, x, y: int, item: Library_Item) {
	if item.picture == nil {
		ui.fill_at(c, clip, x, y, LIBRARY_PIC_W, LIBRARY_PIC_H, ui.COLORS.field)
		text := "..." if item.state == .New else "no picture"
		ui.text_at(c, clip, x + (LIBRARY_PIC_W - ui.text_width(text)) / 2, y + LIBRARY_PIC_H / 2 - 4, text, ui.COLORS.dim)
		return
	}
	for j in max(y, clip.y, 0) ..< min(y + LIBRARY_PIC_H, clip.y + clip.h, c.h) {
		for i in max(x, clip.x, 0) ..< min(x + LIBRARY_PIC_W, clip.x + clip.w, c.w) {
			c.framebuffer[j * c.w + i] = item.picture[(j - y) * LIBRARY_PIC_W + i - x]
		}
	}
}

// A thing dragged out of the drawer: its picture follows the pointer, and letting go over the
// view puts it on the ground there. A material or picture goes on the thing there, or on the thing
// whose row on the Things shelf it is let go over; on the shelf's empty space it is only kept. A picture
// let go on the sky goes in it, as a game's sky does from anywhere.
@(private = "file")
library_drag :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	if !library.pressed do return selected
	x, y := c.pointer.x, c.pointer.y
	if abs(x - library.press.x) + abs(y - library.press.y) > 4 do library.dragging = true
	item := library_find(library.picked)
	if c.pointer.down && !c.pointer.released && item != nil {
		if library.dragging do library_blit(c, ui.viewport(c), x - LIBRARY_PIC_W / 2, y - LIBRARY_PIC_H / 2, item^)
		return selected
	}
	dropped := library.dragging && c.pointer.released && item != nil && !ui.pointer_held(c)
	library.pressed, library.dragging = false, false
	look := item != nil && (item.kind == .Material || item.kind == .Picture)
	if !dropped || !(look && shelf_over.on) && ui_covers(x, y, c.w, c.h) do return selected
	if look {
		on, thing := look_drop_at(c, s, x, y)
		ok := false
		if item.sky || item.kind == .Picture && !shelf_over.on && on == 0 {
			sound.play(.Add if library_to_sky(s, history, item^) else .Error)
			return selected
		}
		if shelf_over.on && !thing do ok = library_store(s, history, item^)
		else if n := scene.find_node(s, on); takes_look(n) do on, ok = library_add(s, history, item^, {}, on)
		else do library_say("%s can't go there: let it go on a shape or a model", item.name)
		sound.play(.Add if ok else .Error)
		return on if ok && thing else selected
	}
	ray := scene.camera_ray(s.camera, f32(x) / f32(c.w), f32(y) / f32(c.h), f32(c.w) / f32(c.h))
	at, on_ground := scene.ray_at_height(ray, 0)
	if !on_ground do at = {s.camera.target.x, 0, s.camera.target.z}
	id, ok := library_add(s, history, item^, at, 0)
	sound.play(.Add if ok else .Error)
	return id if ok else selected
}
