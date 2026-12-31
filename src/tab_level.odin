// SPDX-License-Identifier: GPL-2.0-or-later
// The Level tab: pick a game; under it, Things (player starts, rooms, jump pads, teleporters, the
// game's items and a shape's surface) or Export (choose its palette folder, export off the UI
// thread and play the result with an installed or chosen engine).
package main

import "core:fmt"
import "core:path/filepath"
import "src:maths"
import "src:games/quake3"
import "src:scene"
import "src:sound"
import "src:ui"

import "src:panellayout"


Level_Part :: enum { Things, Export }
level_part: Level_Part              // which part of the Level drawer shows under Game
level_item_group: Item_Group        // the Game items group chosen
level_item_as: Item_As               // what Add item adds
level_item: int                     // the item chosen in that group, an index into game_items
LEVEL_PART_IDS := [Level_Part]int{.Things = 219, .Export = 69}
LEVEL_GROUP_ID :: 60
LEVEL_ITEM_ID :: 58
LEVEL_ITEM_AS_ID :: 850

// Whether the selected node is a plain shape that can carry a game surface: any Shape other
// than an imported mesh model.
level_surface_shape :: proc(n: ^scene.Node) -> bool {
	if n == nil do return false
	_, is_shape := n.kind.(scene.Shape)
	return is_shape
}

level_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y

	ui.label(c, X, panellayout.LEVEL_GAME_LABEL_Y, "Game")
	// The game, Light with odinray and Pattern per shape are saved with the scene; changing them is one undo step.
	level := s.level
	GAME_X :: panellayout.LEVEL_GAME_LABEL_W
	GAME_TIP := "Which game this level is for: it picks the game items below and what Export writes. UT99 is Unreal Tournament; UT99 gives a .unr map to play and UT2004 a .ut2, each with a .t3d for UnrealEd"

	if level.game == GAME_BOXER {
		t := quake3.BOXER
		GAME_TIP = fmt.tprintf("%s: %d points and %d triangles per model part, pictures up to %d pixels a side", t.name, t.limits.points, t.limits.triangles, t.tiles.max)
	}

	// Things or Export, two halves of one row under the game.
	half_part := (W - 2) / 2
	for part in Level_Part {
		px := X + int(part) * (half_part + 2)
		pw := half_part if part == .Things else W - half_part - 2
		face := ui.COLORS.accent if level_part == part else ui.COLORS.button
		if ui.block_button(c, LEVEL_PART_IDS[part], {px, panellayout.LEVEL_PART_Y, pw, panellayout.LEVEL_PART_H}, "Things" if part == .Things else "Export", face) do level_part = part
		ui.tooltip(c, px, panellayout.LEVEL_PART_Y, pw, panellayout.LEVEL_PART_H,
			"Player starts, rooms, jump pads, teleporters and this game's items" if part == .Things else "Export the level, its game folder, and play it")
	}
	if level_part == .Things {
		selected = level_things(c, s, history, selected, n, level.game)
		level.game = ui.dropdown(c, 210, X + GAME_X, panellayout.LEVEL_GAME_Y, W - GAME_X, 18, GAME_NAMES[:], level.game)   // last: its list opens over the rest
		ui.tooltip(c, X + GAME_X, panellayout.LEVEL_GAME_Y, W - GAME_X, 18, GAME_TIP)
		scene.set_level_settings(s, history, level)
		return selected
	}
	// Under the game: preview glass as that game shows it, or with the full look.
	// Under it, Game light: an imported level in its own baked light. One of the two at a time.
	mode := s.render_mode
	if game_look := ui.toggle(c, 217, X, panellayout.LEVEL_LOOK_Y, W, panellayout.LEVEL_SWITCH_H, "Game look", mode == .Game); game_look != (mode == .Game) {
		mode = .Game if game_look else .Artistic
	}
	ui.tooltip(c, X, panellayout.LEVEL_LOOK_Y, W, panellayout.LEVEL_SWITCH_H, "Show glass as this game can (flat see-through, or solid in Quake); off: real bending glass")
	if game_light := ui.toggle(c, 218, X, panellayout.LEVEL_LIGHT_Y, W, panellayout.LEVEL_SWITCH_H, "Game light", mode == .Game_Light); game_light != (mode == .Game_Light) {
		mode = .Game_Light if game_light else .Artistic
	}
	ui.tooltip(c, X, panellayout.LEVEL_LIGHT_Y, W, panellayout.LEVEL_SWITCH_H, "Show imported levels in the light baked into them, as the game draws it (no sun or lamps); others as usual")
	scene.set_render_mode(s, history, mode)
	level.shape_patterns = ui.toggle(c, 116, X, panellayout.LEVEL_PATTERN_Y, W, panellayout.LEVEL_SWITCH_H, "Pattern per shape", level.shape_patterns)
	ui.tooltip(c, X, panellayout.LEVEL_PATTERN_Y, W, panellayout.LEVEL_SWITCH_H, "In the exported level, start patterns and pictures at each shape's own middle; off: they go on from one wall to the next")
	// Drawn after Game look, so its list opens over it.
	level.game = ui.dropdown(c, 210, X + GAME_X, panellayout.LEVEL_GAME_Y, W - GAME_X, 18, GAME_NAMES[:], level.game)
	ui.tooltip(c, X + GAME_X, panellayout.LEVEL_GAME_Y, W - GAME_X, 18, GAME_TIP)

	// The game folder: the button, and beside it the folder chosen.
	folder_w := panellayout.LEVEL_FOLDER_BTN_W
	if ui.button(c, 211, X, panellayout.LEVEL_FOLDER_Y, folder_w, 18, "Folder...") {
		request_file_dialog(.Game_Folder, "")
	}
	ui.tooltip(c, X, panellayout.LEVEL_FOLDER_Y, folder_w, 18, "Choose the game folder (Quake id1, Quake II baseq2); Q3/OA need none")
	folder_path := ""
	if game_len > 0 {
		folder_path = string(game_buf[:game_len])
	} else {
		folder_path = "(no folder)"
	}
	if level.game == GAME_BOXER {
		if ui.button(c, 1208, X + folder_w + 2, panellayout.LEVEL_FOLDER_Y, 54, 18, "File...") do request_file_dialog(.Game_File, "")
		folder_w += 56
	}
	path_x := X + folder_w + 4
	path_w := W - folder_w - 4
	path_clip := ui.Rect{path_x, panellayout.LEVEL_FOLDER_PATH_Y, path_w, ui.GLYPH_H}
	ui.label(c, path_x, panellayout.LEVEL_FOLDER_PATH_Y, ui.path_end(folder_path, path_w), game_len == 0, &path_clip)

	// Quake III Arena and OpenArena can have their lightmaps lit by odinray's own raytracer.
	q3_family := level.game == GAME_BOXER || level.game == GAME_Q3 || level.game == GAME_OA
	if q3_family {
		level.bake = ui.toggle(c, 216, X, panellayout.LEVEL_BAKE_Y, W, panellayout.LEVEL_BAKE_H, "Light with odinray", level.bake)
		ui.tooltip(c, X, panellayout.LEVEL_BAKE_Y, W, panellayout.LEVEL_BAKE_H, "Light the level with odinray's raytracer (sun, sky, glow, bounce) instead of q3map2; slower")
	}

	scene.set_level_settings(s, history, level)

	// Export or Cancel: one button in the same row so the window never freezes.
	if export_job_running(&export_job) {
		if ui.button(c, 213, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Cancel") {
			want_export_cancel = true
		}
		ui.tooltip(c, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Stop after the current tool finishes")
	} else {
		if ui.button(c, 212, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, "Export level") {
			want_export = true
		}
		tip := "Write this scene as a .t3d map beside the scene file (open it in UnrealEd with File > Import), and as a .unr or .ut2 map to play" if game_is_unreal(level.game) else "Compile this scene to a game level beside the scene file"
		ui.tooltip(c, X, panellayout.LEVEL_EXPORT_Y, W, panellayout.LEVEL_EXPORT_H, tip)
	}
	export_folder_line(c, .Level, X, panellayout.EXPORT_FOLDER_Y, W, game_display_name(game_code_for_index(level.game)))

	status_buf: [256]u8
	status := export_job_status_text(&export_job, status_buf[:])
	status_clip := ui.Rect{X, panellayout.LEVEL_STATUS_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_STATUS_Y, status, true, &status_clip)
	detail := ""
	job_state := export_job_current_state(&export_job)
	detail_buf: [256]u8
	if job_state == .Done {
		detail = export_job_message_copy(&export_job, detail_buf[:])
		if detail == "" do detail = ui.path_end(filepath.dir(export_job_out_path_copy(&export_job, detail_buf[:])), W)
	} else if job_state == .Failed {
		detail = "(see the line below)"
	}
	hint_full := detail if job_state == .Done && incomplete_level(detail) else ""
	if detail == "" && job_state != .Running do detail, hint_full = level_folder_hint(level.game, string(game_buf[:game_len]))
	detail_clip := ui.Rect{X, panellayout.LEVEL_DETAIL_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_DETAIL_Y, detail, true, &detail_clip)
	if hint_full != "" do ui.tooltip(c, X, panellayout.LEVEL_DETAIL_Y, W, ui.GLYPH_H, hint_full)

	play_w, pakdin_w :: 36, 44
	can_play := job_state == .Done && !game_is_unreal(level.game)
	if ui.button(c, 214, X, panellayout.LEVEL_PLAY_Y, play_w, panellayout.LEVEL_PLAY_H, "Play", nil, can_play) {
		want_play = true
	}
	play_tip := "An Unreal map is built and played from UnrealEd" if game_is_unreal(level.game) else "Start an installed engine on the exported level"
	ui.tooltip(c, X, panellayout.LEVEL_PLAY_Y, play_w, panellayout.LEVEL_PLAY_H, play_tip)
	pakdin_x := X + play_w + 2
	if ui.button(c, 209, pakdin_x, panellayout.LEVEL_PLAY_Y, pakdin_w, panellayout.LEVEL_PLAY_H, "Pakdin", nil, job_state == .Done && q3_family) {
		pakdin_show_level(export_job_out_path_copy(&export_job, detail_buf[:]), game_code_for_index(level.game))
	}
	pakdin_tip := "Look into the exported package, and see what is missing in it" if q3_family else "Only Boxer, Quake III and OpenArena levels are exported as a package"
	ui.tooltip(c, pakdin_x, panellayout.LEVEL_PLAY_Y, pakdin_w, panellayout.LEVEL_PLAY_H, pakdin_tip)
	engine_x := pakdin_x + pakdin_w + 2
	engine_w := X + W - engine_x
	if ui.button(c, 215, engine_x, panellayout.LEVEL_PLAY_Y, engine_w, panellayout.LEVEL_PLAY_H, "Engine...") {
		request_file_dialog(.Engine_Path, "")
	}
	ui.tooltip(c, engine_x, panellayout.LEVEL_PLAY_Y, engine_w, panellayout.LEVEL_PLAY_H, "Choose the engine executable to play with (remembered on this computer)")

	engine_label := "(found automatically)"
	if engine_len > 0 do engine_label = string(engine_buf[:engine_len])
	engine_clip := ui.Rect{X, panellayout.LEVEL_ENGINE_PATH_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_ENGINE_PATH_Y, ui.path_end(engine_label, W), engine_len == 0, &engine_clip)

	play_clip := ui.Rect{X, panellayout.LEVEL_PLAY_MESSAGE_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.LEVEL_PLAY_MESSAGE_Y, level_play_status, true, &play_clip)

	return selected
}

// The Things part: player start, level room, jump pad and teleporter, the selected shape's game
// surface, and the chosen game's items by group. While one of its lists is open, the rows under
// it take no clicks and show no hints.
level_things :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node, game: int) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	H :: panellayout.LEVEL_ROW_H
	game_name := game_display_name(game_code_for_index(game))

	if ui.button(c, 63, X, panellayout.LEVEL_START_Y, W, H, "Player start") {
		// A player start origin sits 0.75 odinray units above the floor.
		at := maths.Vec3{s.camera.target.x, 0.75, s.camera.target.z}
		selected = scene.add_node_step(s, history, "Player start", scene.Node_Kind(scene.Player_Start{}), at, marker_material(s))
		sound.play(.Add)
	}
	ui.tooltip(c, X, panellayout.LEVEL_START_Y, W, H, "Where the player starts, at the floor where the camera looks")
	if ui.button(c, 64, X, panellayout.LEVEL_ROOM_Y, W, H, "Level room") {
		// A sealed starter room with its own light and player start, placed under the camera target,
		// with its own plain wall material so it never picks up a glass or mirror look.
		from := history.at
		material := scene.add_material_step(s, history, scene.Material{color = {0.62, 0.6, 0.56}, roughness = 0.85})
		selected = scene.add_room_node(s, history, {s.camera.target.x, 0, s.camera.target.z}, material)
		scene.one_action(history, from)
		sound.play(.Add)
		edit_message = fmt.bprintf(edit_message_buf[:], "added Level room")
	}
	ui.tooltip(c, X, panellayout.LEVEL_ROOM_Y, W, H, "A sealed room with a light and a player start")
	// A jump pad or teleporter on the floor where the camera looks, its arrival a little further on.
	half := (W - 2) / 2
	for teleporter, i in ([2]bool{false, true}) {
		bx := X + i * (half + 2)
		bw := half if i == 0 else W - half - 2
		if ui.button(c, 56 + i, bx, panellayout.LEVEL_LINKS_Y, bw, H, "Teleporter" if teleporter else "Jump pad") {
			forward := s.camera.target - scene.camera_eye(s.camera)
			forward.y = 0
			forward = maths.normalize(forward) if maths.length(forward) > 1e-4 else maths.Vec3{1, 0, 0}
			selected = scene.add_link_pair(s, history, teleporter, s.camera.target, forward, marker_material(s))
			sound.play(.Add)
		}
		ui.tooltip(c, bx, panellayout.LEVEL_LINKS_Y, bw, H,
			"A teleporter, and where it sends the player" if teleporter else "A jump pad, and where it lands the player")
	}

	// Game items: a group, then that game's pickups in it under the game's own names.
	ui.label(c, X, panellayout.LEVEL_ITEMS_LABEL_Y, "Game items", true)
	buf: [len(scene.Item_Kind)]Game_Item
	items := game_items(game, level_item_group, buf[:])
	level_item = clamp(level_item, 0, max(len(items) - 1, 0))
	names: [len(scene.Item_Kind)]string
	for it, i in items do names[i] = it.name
	if ui.button(c, 65, X, panellayout.LEVEL_ITEM_ADD_Y, half, H, "Add item", nil, len(items) > 0) {
		it := items[level_item]
		why: string
		selected, why = add_item_as(s, history, game, it, {s.camera.target.x, ITEM_HEIGHT, s.camera.target.z}, level_item_as)
		if why != "" do edit_message = fmt.bprintf(edit_message_buf[:], "added only the pickup: %s", why)
		sound.play(.Add)
	}
	ui.tooltip(c, X, panellayout.LEVEL_ITEM_ADD_Y, half, H, fmt.tprintf("Add the chosen %s pickup where the camera looks", game_name))
	if len(items) == 0 {
		clip := ui.Rect{X, panellayout.LEVEL_ITEM_Y + 5, W, ui.GLYPH_H}
		ui.label(c, X, panellayout.LEVEL_ITEM_Y + 5, fmt.tprintf("%s has none of these", game_name), true, &clip)
	}

	// The selected shape's game surface, under the items so their lists open over it.
	if level_surface_shape(n) {
		ui.label(c, X, panellayout.LEVEL_SURFACE_LABEL_Y, panellayout.LEVEL_SURFACE_LABEL)
		surface_x := X + panellayout.LEVEL_SURFACE_LABEL_W
		surface_w := W - panellayout.LEVEL_SURFACE_LABEL_W
		current := int(n.game_surface)
		choice := ui.dropdown(c, 254, surface_x, panellayout.LEVEL_SURFACE_Y, surface_w,
			panellayout.LEVEL_SURFACE_H, scene.GAME_SURFACE_NAMES[:], current)
		if choice != current {
			scene.set_game_surface(s, history, selected, scene.Game_Surface(choice))
		}
		ui.tooltip(c, X, panellayout.LEVEL_SURFACE_Y, W, panellayout.LEVEL_SURFACE_H,
			"What this is in exported levels: solid, no collision (seen, but walked through), ladder, water, slick, or left out. Each game exports what it has.")
	} else {
		surface_clip := ui.Rect{X, panellayout.LEVEL_SURFACE_LABEL_Y, W, ui.GLYPH_H}
		ui.label(c, X, panellayout.LEVEL_SURFACE_LABEL_Y, "Surface: select a shape", true, &surface_clip)
	}

	// The lists last, from the lowest up, so each opens over those under it.
	as_names: [len(Item_As)]string
	for name, as in ITEM_AS_NAMES do as_names[int(as)] = name
	level_item_as = Item_As(ui.dropdown(c, LEVEL_ITEM_AS_ID, X + half + 2, panellayout.LEVEL_ITEM_ADD_Y, W - half - 2, H, as_names[:], int(level_item_as)))
	ui.tooltip(c, X + half + 2, panellayout.LEVEL_ITEM_ADD_Y, W - half - 2, H, "Add the pickup, the game's own model of it from its folder, or both. With both, the model is left out of the exported level: the game draws its own")
	if len(items) > 0 {
		level_item = ui.dropdown(c, LEVEL_ITEM_ID, X, panellayout.LEVEL_ITEM_Y, W, H, names[:len(items)], level_item)
		ui.tooltip(c, X, panellayout.LEVEL_ITEM_Y, W, H, fmt.tprintf("Which %s pickup Add item puts in", game_name))
	}
	group_names: [len(Item_Group)]string
	for name, g in ITEM_GROUP_NAMES do group_names[int(g)] = name
	group := ui.dropdown(c, LEVEL_GROUP_ID, X, panellayout.LEVEL_GROUP_Y, W, H, group_names[:], int(level_item_group))
	if group != int(level_item_group) {
		level_item_group = Item_Group(group)
		level_item = 0
	}
	ui.tooltip(c, X, panellayout.LEVEL_GROUP_Y, W, H, "Which kind of pickup: health, armour, weapons, ammo or power-ups")
	return selected
}

// The material a new marker uses: the scene's first, or a plain grey for an empty scene.
marker_material :: proc(s: ^scene.Scene) -> scene.Material_ID {
	if len(s.materials) > 0 do return 0
	return scene.add_material(s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
}

// game_folder_hint, worked out again only when the game or the folder changes.
@(private = "file")
level_folder_hint :: proc(game: int, folder: string) -> (short, full: string) {
	@(static) seen_game := -1
	@(static) seen_folder: [PATH_CAP]u8
	@(static) seen_len := 0
	@(static) hint, hint_full := "", ""
	if game != seen_game || folder != string(seen_folder[:seen_len]) {
		seen_game = game
		seen_len = copy(seen_folder[:], folder)
		hint, hint_full = game_folder_hint(game, folder)
	}
	return hint, hint_full
}
