// SPDX-License-Identifier: GPL-2.0-or-later
// The Pictures box over the view: every picture in the scene, what each takes in memory, the ones a
// game or this machine can't take, and the ones that can't be found, with Find... to point at them.
package main

import "core:fmt"
import "core:path/filepath"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/info"
import "core:time"
import "src:games"
import "src:levels"
import "src:raster"
import "src:scene"
import "src:texture"
import "src:ui"

PICTURES_BOX_ID :: 780   // 780 Close, 781 the list, 782 Find; 783 the drawer's button
PICTURES_BOX_W :: 400
PICTURES_BOX_H :: 220

Pictures_Box :: struct {
	open:   bool,
	pick:   string,   // the picture picked, by name; owned
	scroll: int,
	list:   []texture.Scene_Picture,   // what was counted, names owned; again after an edit, or in a while
	at:     Game_Key,
	generation: u64,
	when_:  time.Tick,
}
pictures_box: Pictures_Box
pictures_view: ^raster.Target   // the view, whose copies count too; the main loop sets it

pictures_box_rect :: proc(w, h: int) -> ui.Rect {
	v := view_area(w, h)
	return {v.x + 8, v.y + 6, min(PICTURES_BOX_W, v.w - 16), min(PICTURES_BOX_H, v.h - 12)}
}

pictures_close :: proc() {
	delete(pictures_box.pick)
	pictures_drop()
	pictures_box = {}
}

@(private = "file")
pictures_drop :: proc() {
	for p in pictures_box.list do delete(p.name)
	delete(pictures_box.list)
	pictures_box.list = nil
}

PICTURES_EVERY :: 2 * time.Second   // files can come back, and renders read full sizes, without an edit

@(private = "file")
pictures_counted :: proc(s: ^scene.Scene, history: ^scene.History) -> []texture.Scene_Picture {
	b := &pictures_box
	key, generation := game_key(history), texture.texture_cache_generation()
	if b.when_ != {} && b.at == key && b.generation == generation && time.tick_since(b.when_) < PICTURES_EVERY do return b.list
	pictures_drop()
	b.list = slice.clone(texture.scene_pictures(s))
	for &p in b.list do p.name = strings.clone(p.name)
	b.at, b.generation, b.when_ = key, texture.texture_cache_generation(), time.tick_now()
	return b.list
}

pictures_pick :: proc(name: string) {
	pick := strings.clone(name)
	delete(pictures_box.pick)
	pictures_box.pick = pick
}

megabytes :: proc(bytes: int) -> string {
	return fmt.tprintf("%.1f MB", f64(bytes) / (1 << 20)) if bytes >= 1 << 20 else fmt.tprintf("%d KB", (bytes + 1023) / 1024)
}

// A picture's name in few letters: a file's own, or the texture's in its game package.
picture_short_name :: proc(name: string) -> string {
	if strings.has_prefix(name, texture.PACKAGE_PICTURE) {
		parts := strings.split_n(name[len(texture.PACKAGE_PICTURE):], ",", 4, context.temp_allocator)
		if len(parts) == 4 do return fmt.tprintf("%s, no. %s", filepath.base(parts[3]), parts[0])
	}
	if games.is_ref(name) do return games.ref_name(name)
	if strings.has_prefix(name, "data:") do return "(in the model's file)"
	return name[strings.last_index_any(name, "/\\") + 1:]
}

// What the level's game does with it, or "" when it takes it as it is.
picture_warning :: proc(p: texture.Scene_Picture, game: int) -> string {
	if p.tex == nil && games.is_ref(p.name) {
		at, _, known := games.ref_parts(p.name)
		if !known do return "It is in a game this odinray doesn't know"
		if why := games.trouble(at); why != "" do return why
		return "It is not in the game's files here"
	}
	if p.tex == nil do return "It can't be read: the file is gone, moved or damaged"
	if game < 0 || game >= len(GAME_TEXTURES) do return ""
	name := GAME_TEXTURES[game].name
	if p.material {
		least := levels.picture_tile_size(p.w, p.h, GAME_TEXTURES[game].tiles, p.scales[0])
		size := levels.picture_tile_size(p.w, p.h, GAME_TEXTURES[game].tiles, p.scales[1])
		if p.w > least.x || p.h > least.y do return fmt.tprintf("Scaled down to %s%d x %d for %s", "" if least == size else "at most ", size.x, size.y, name)
	}
	if game == GAME_Q2 && max(p.w, p.h) > 256 do return "Quake II shows no more than 256 a side"
	return ""
}

// Whether pictures take more than half of this machine's memory.
pictures_too_much :: proc(bytes: int) -> bool {
	total, _, _, _, ok := info.ram_stats()
	return ok && total > 0 && i64(bytes) > total / 2
}

draw_pictures_box :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History) {
	r := pictures_box_rect(c.w, c.h)
	clip := ui.viewport(c)
	if ui.inside(r, c.pointer.x, c.pointer.y) do c.over = true
	ui.draw_bevel(c, clip, r, ui.COLORS.background, true)
	pictures := pictures_counted(s, history)
	held := texture.texture_held_bytes()
	if pictures_view != nil do held += raster.view_copy_bytes(pictures_view)
	used, missing := 0, 0
	picked := -1
	rows := make([]string, len(pictures), context.temp_allocator)
	for p, i in pictures {
		bytes := p.bytes
		if p.tex == nil do missing += 1
		else if pictures_view != nil do bytes += raster.view_copy_bytes(pictures_view, p.tex)
		used += bytes
		if p.name == pictures_box.pick do picked = i
		what := fmt.tprintf("%s  %d x %d", megabytes(bytes), p.w, p.h) if p.tex != nil else "MISSING"
		mark := "! " if picture_warning(p, s.level.game) != "" else ""
		rows[i] = fmt.tprintf("%s%s  %s  on %d", mark, what, picture_short_name(p.name), p.uses)
	}
	title := fmt.tprintf("PICTURES: %d, %s", len(pictures), megabytes(used))
	if missing > 0 do title = fmt.tprintf("%s, %d missing", title, missing)
	title_clip := ui.Rect{r.x + 6, r.y + 5, r.w - 56, ui.GLYPH_H}
	ui.label(c, r.x + 6, r.y + 5, title, false, &title_clip)
	if ui.button(c, PICTURES_BOX_ID, r.x + r.w - 44, r.y + 3, 40, 14, "Close") {
		pictures_close()
		return
	}
	ui.tooltip(c, r.x + r.w - 44, r.y + 3, 40, 14, "Close this box")

	foot := r.y + r.h - 46
	if len(pictures) == 0 do ui.label(c, r.x + 6, r.y + 24, "Nothing in the scene has a picture.", true)
	else if hit := ui.list(c, PICTURES_BOX_ID + 1, r.x + 6, r.y + 20, r.w - 12, foot - r.y - 24, rows, picked, &pictures_box.scroll); hit >= 0 {
		picked = hit
		pictures_pick(pictures[hit].name)
	}
	line := ui.Rect{r.x + 6, foot, r.w - 12, ui.GLYPH_H}
	if picked >= 0 {
		p := pictures[picked]
		ui.label(c, line.x, line.y, ui.path_end(games.ref_text(p.name) if games.is_ref(p.name) || !strings.has_prefix(p.name, "data:") else picture_short_name(p.name), line.w), true, &line)
		line.y += 11
		warning := picture_warning(p, s.level.game)
		ui.label(c, line.x, line.y, warning if warning != "" else "Any size is fine here", warning == "", &line)
	} else {
		ui.label(c, line.x, line.y, "Click one to see where it is", true, &line)
		line.y += 11
	}
	line.y += 13
	line.w -= 66
	if pictures_too_much(held) do ui.label(c, line.x, line.y, fmt.tprintf("! %s in all: over half this machine's memory", megabytes(held)), false, &line)
	else do ui.label(c, line.x, line.y, fmt.tprintf("%s held, with undo and scenes before", megabytes(held)), true, &line)
	x := r.x + r.w - 66
	can_find := picked >= 0 && !strings.has_prefix(pictures[picked].name, "data:")
	if ui.button(c, PICTURES_BOX_ID + 2, x, line.y - 4, 60, 16, "Find...", nil, can_find) do request_file_dialog(.Find_Picture, "")
	ui.tooltip(c, x, line.y - 4, 60, 16, "Choose where this picture is now; others missing are looked for in the same folder")
}

// Show the file at `path` wherever the scene names the picture `old`, and take the other missing
// pictures from the same folder where they are there too. One undo step; how many were found.
pictures_find :: proc(s: ^scene.Scene, history: ^scene.History, old, path: string) -> (found: int, message: string) {
	if _, ok, why := texture.texture_load(path); !ok do return 0, why
	full, err := filepath.abs(path, context.temp_allocator)
	if err != nil do full = path
	moved := make(map[string]string, context.temp_allocator)
	moved[strings.clone(old, context.temp_allocator)] = full
	folder := filepath.dir(full)
	for p in texture.scene_pictures(s) {
		if p.tex != nil || p.name in moved || strings.has_prefix(p.name, "data:") do continue
		near, jerr := filepath.join({folder, picture_short_name(p.name)}, context.temp_allocator)
		if jerr != nil || !os.exists(near) do continue
		if _, ok, _ := texture.texture_load(near); ok do moved[strings.clone(p.name, context.temp_allocator)] = near
	}
	from := history.at
	for i in 0 ..< len(s.materials) {
		m := s.materials[i]
		for p in scene.material_pictures(&m) do if to, has := moved[scene.picture_name(p.picture)]; has do p.picture = scene.picture_intern(to)
		scene.set_material(s, history, scene.Material_ID(i), m)   // no step when nothing changed
	}
	for &mesh, i in s.meshes {
		any := false
		for g in 0 ..< len(mesh.groups) do any |= mesh_picture_name(&mesh, g) in moved
		for name in mesh.group_mask do any |= name in moved
		if !any do continue
		id := scene.Mesh_ID(i + 1)
		before := scene.mesh_edit_begin(s, id)
		m := scene.find_mesh(s, id)
		for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
		for len(m.group_texture_paths) < len(m.groups) do append(&m.group_texture_paths, strings.clone(""))
		for g in 0 ..< len(m.groups) {
			to, has := moved[mesh_picture_name(m, g)]
			if !has do continue
			delete(m.group_images[g])
			delete(m.group_texture_paths[g])
			m.group_images[g], m.group_texture_paths[g] = strings.clone(to), strings.clone(to)
		}
		for g in 0 ..< len(m.group_mask) do if to, has := moved[m.group_mask[g]]; has do scene.group_mask_put(m, g, to)
		m.version += 1
		scene.mesh_edit_commit(s, history, id, before)
	}
	for name in texture.sky_files(s.sky) do if to, has := moved[name]; has {   // a box's other sides are looked for beside it
		sky := s.sky
		sky.image = to
		scene.set_sky(s, history, sky)
		break
	}
	scene.one_action(history, from)
	return len(moved), ""
}

// The name scene_pictures lists a model group's picture under.
@(private = "file")
mesh_picture_name :: proc(m: ^scene.Mesh, g: int) -> string {
	if path := texture.resolve_mesh_group_image(m, g); path != "" do return path
	return m.group_images[g] if g < len(m.group_images) else ""
}

// After a scene is opened: with pictures missing, open the box on the first of them.
pictures_check_opened :: proc(s: ^scene.Scene) -> (missing: int) {
	pictures := texture.scene_pictures(s)
	for p in pictures do if p.tex == nil do missing += 1
	if missing > 0 {
		pictures_box.open = true
		pictures_box.scroll = 0
		pictures_pick(pictures[0].name)
	}
	return
}
