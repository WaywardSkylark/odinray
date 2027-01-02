// SPDX-License-Identifier: GPL-2.0-or-later
// The program: a window on a scene you can orbit, and a key that raytraces it.
package main

import "core:fmt"
import "core:math/linalg"
import "core:math"
import "core:image"
import "core:image/png"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:slice"
import "core:strings"
import "core:time"
import "src:games"
import "src:platform"
import "src:pakcli"
import pak "src:lib/archive"
import "src:pakview"
import "src:raster"
import "src:maths"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:levels"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:trace"
import "src:ui"
import "src:panellayout"
import "src:sound"
import "src:focus"
import "src:snapping"
import "src:unsaved"
import "src:autosave"
import "src:paint"
import "src:texture"

FB_W :: 640
FB_H :: 360
SPLASH_SECONDS :: f32(1.5)

USAGE :: `usage: odinray [SCENE] [--import FILE] [--do SCRIPT [--json]] [--save SCENE] [--draft|--fine] [--shot FILE.png [--trace] [--size WxH]] [--sheet FILE.png] [--level GAME OUT.bsp [--bake]]
  pak [VERB ...]   work with PAK and PK3 files without a window. Run odinray pak for help.
  (no options)     open the window: drag to orbit, wheel to zoom, R raytraces, F12 saves a PNG, Ctrl+Q quits
  SCENE            open this scene file instead of the first scene
  --help, -h       print this help and exit
  --version        print the version and exit
  --save SCENE     write the scene to this file and exit (after --shot or --level, if given)
  --do SCRIPT      change, check and export the scene without a window: one command a line, - reads them from standard input (docs/files.md lists them)
  --json           with --do: list, check and fix answer in JSON, one document a line
  --import FILE    add a model, compiled level (.bsp), .map file, Unreal map (.t3d, .unr, .ut2), or archive.pak/pk3:maps/x.bsp or GAME:models/x.md3 or GAME:maps/x.bsp to the scene
  --draft          raytrace at half size: about four times faster, blockier
  --fine           raytrace longer with cleaner lamp light: about four times slower
  --panel          with --shot: draw the interface over the picture
  --shot FILE.png  draw the first scene to a PNG without opening a window, and exit
  --sheet FILE.png draw the front, the right side, the top and a slanted view in one picture, with measures, and exit
  --trace          with --shot: raytrace it instead of using the viewport
  --size WxH       the picture size (default 640x360, and 1280x720 for --sheet); the window opens at twice this
  --profile        draw SCENE along a fixed camera path, print how long each part took, and exit
  --trace-bench [SCENE...]  measure the raytracer on fixed scenes (or these), print a table and JSON, and exit
  --runs N         with --trace-bench: how many times each scene is measured (default 5)
  --seconds N      with --trace-bench: how long each time (default 30)
  --splash         with --shot: draw the startup splash
  --tab1           with --panel: show Surface's Material part
  --tab2           with --panel: show the Add tab
  --tab3           with --panel: show the Light tab
  --tab4           with --panel: show Surface's Paint part
  --tab5           with --panel: show the Rig tab
  --tab6           with --panel: show the Level tab
  --tab7           with --panel: show the Shape tab
  --tab8           with --panel: show Surface's Picture part
  --tab9           with --panel: show the Render tab
  --keys           with --panel: show the F1 keys help
  --palette NAME   panel look for this run: pop (default), plotter, comet or picnic
  --level q1|q2|q3|oa|boxer OUT.bsp  write a Quake 1, Quake II, Quake III Arena, OpenArena or Boxer level and compiled .bsp to OUT.bsp and exit
  --level ut99|ut2004 OUT.bsp  write an Unreal Tournament or UT2004 map as OUT.t3d (to import in UnrealEd), and OUT.unr or OUT.ut2 (ready to play), and exit
  --bake           with --level q3|oa|boxer: light the lightmaps with odinray's raytracer instead of q3map2; with --fine, four times the rays
  --quake DIR      the game folder (id1/ or baseq2/): Quake and Quake II colours, and textures for imported levels
  --game-dir DIR   same as --quake
`


list_scroll: int   // how far the Scene list is scrolled
show_help: bool    // F1: the keys, over the picture
help_scroll: int
panel_tab: int     // panellayout.TAB_ADD ..< len(panellayout.PANEL_TAB_NAMES)
combine_with: int  // which other object the Shape tab's Join, Cut and Overlap use
name_buf: [40]u8   // the Shape tab's Name field
name_len: int
name_for: scene.Node_ID   // whose name is in name_buf
name_editing: bool
NAME_FIELD :: 8
PATH_CAP :: sound.PATH_CAP
path_buf: [PATH_CAP]u8  // the file the scene saves to, chosen through Open/Save dialogs
path_len: int
safe_buf: [PATH_CAP]u8  // the file this scene was loaded from or last saved to: saving there needs no asking
safe_len: int
save_armed: bool   // the file exists and isn't ours; one more Save replaces it
want_file_action: File_Action   // the File menu pick, handled by the main loop
dialog_pending: Dialog_Request  // which native dialog result we are waiting for
pending_after_save: After_Save  // New/Open/Quit to continue once a prompted save succeeds
game_buf: [PATH_CAP]u8  // Level tab game folder chosen with a folder dialog; remembered in the settings file
game_len: int
engine_buf: [PATH_CAP]u8  // optional engine executable; remembered in the settings file
engine_len: int
export_job: Export_Job
want_export: bool         // the Export level button was pressed
export_replace: bool      // with want_export or want_play: the user agreed to replace a changed package
want_export_cancel: bool  // the Cancel button was pressed while exporting
want_play: bool           // the Play button was pressed
game_job: Export_Job      // Game!'s own compile, into a private temp folder, never beside the scene
game_view: Game_View
game_snap: scene.Scene    // the compiled level read back, shown instead of the scene while Game! is on
game_scene_number: u64    // counts New and Open, so a snapshot of another scene is never shown as current
game_temp_dir: string     // Game!'s private temp folder, made on first use and removed on quit
// What the compiled level is drawn with: its own baked lightmaps, as the game lights it.
GAME_VIEW_RENDER_MODE :: scene.Render_Mode.Game_Light
level_bake: bool          // --bake: Quake III/OpenArena lightmaps lit by odinray, as the scene's own choice does
level_play_status_buf: [256]u8
level_play_status: string
playing: bool        // the selected mesh's animation is playing
rig_frame: int       // the frame the Rig tab shows and keys at
play_at: time.Time   // when the last frame was shown
import_buf: [160]u8   // the last model or map chosen with Import...
import_len: int
quality := trace.Quality.Normal   // raytracing preset, chosen on the Render tab
FILE_MENU_LABELS :: [8]string{"File", "New  (Ctrl+N)", "Open...  (Ctrl+O)", "Save  (Ctrl+S)", "Save as...", "Import...", "Sounds: On", "Look: Pop"}

// The File menu's labels with the Sounds and Colours items showing the current settings.
file_menu_labels :: proc(labels: ^[8]string) {
	labels^ = FILE_MENU_LABELS
	labels[6] = "Sounds: On" if sound.is_enabled() else "Sounds: Off"
	labels[7] = fmt.tprintf("Look: %s", ui.PALETTE_NAMES[ui.current_palette()])
}

// Paint tab brush settings and the stroke currently being dragged in the viewport.
paint_color := maths.Vec3{0.85, 0.3, 0.25}
paint_size: f32 = 32
paint_softness: f32 = 0.5
paint_opacity: f32 = 1

Paint_Active :: struct {
	on:            bool,
	mesh:          scene.Mesh_ID,
	group:         int,
	tex:           ^texture.Texture,   // the colours, nil when only the finish is painted
	mask:          ^texture.Texture,   // the finish, or nil
	from:          int,                // h.at before the stroke
	finish:        bool,
	last_pointer:  [2]f32,
	last_uv:       [2]f32,
}
paint_active: Paint_Active

// Rig tab state. The selected bone is an index into the selected mesh's bones.
rig_selected_bone: int = -1
rig_add_armed: bool         // Add bone waits for a click on the model
rig_list_scroll: int
rig_name_buf: [40]u8        // the Rig tab's bone name field
rig_name_len: int
rig_name_for: scene.Node_ID
rig_name_bone: int = -1
rig_name_editing: bool
rig_node_for: scene.Node_ID // whose bones are selected, and which mesh they belong to
rig_mesh_for: scene.Mesh_ID
RIG_NAME_FIELD :: 9

// Rig weight brush settings and the stroke currently being dragged in the viewport.
rig_weights_on: bool
rig_xray: bool
rig_weight_mode: scene.Weight_Mode = .Add
rig_weight_size: f32 = 32
rig_weight_strength: f32 = 0.5
rig_weight_softness: f32 = 0.5
rig_weight_stroke: scene.Weight_Stroke
rig_weight_painting: bool
rig_weight_last: [2]f32
rig_weight_hits: [dynamic]scene.Weight_Hit
rig_weight_cache: raster.Weight_Brush_Cache   // rebuilt once per frame while painting weights

// Terrain sculpt settings and the stroke being dragged in the viewport.
sculpt_mode: bool
sculpt_brush: scene.Terrain_Brush = .Raise
sculpt_size: f32 = 64       // brush width in screen pixels, like Paint
sculpt_strength: f32 = 0.5
sculpt_softness: f32 = 0.5
sculpt_stroke: scene.Terrain_Stroke
sculpt_painting: bool
sculpt_last: [2]f32
sculpt_flatten: f32
sculpt_hits: [dynamic]scene.Terrain_Hit
sculpt_node_for: scene.Node_ID

// Ground planes and terrain: endless or open, so they take no part in booleans.
is_flat :: proc(n: scene.Node) -> bool {
	shape, ok := n.kind.(scene.Shape)
	if !ok do return false
	#partial switch _ in shape {
	case scene.Plane, scene.Heightfield: return true
	}
	return false
}

// Whether a top-level thing can take part in Join, Cut or Overlap: solid shapes only, not the
// ground, terrain, lamps, items or level markers (player start, jump pad, teleporter, arrival).
can_combine :: proc(n: ^scene.Node) -> bool {
	#partial switch _ in n.kind {
	case scene.Lamp, scene.Item: return false
	}
	return !is_flat(n^) && !scene.is_level_marker(n)
}

// Where the Level tab's Export level button writes: <scene name>.bsp beside the scene file, or
// in Games/<game>/Maps inside the odinray folder when one is set; level.bsp for a scene not saved yet.
level_output_path :: proc(s: ^scene.Scene) -> (path: string, ok: bool, message: string) {
	stem := "level"
	if scene_path := string(path_buf[:path_len]); scene_path != "" {
		stem = filepath.base(scene_path)
		if strings.has_suffix(strings.to_lower(stem, context.temp_allocator), ".odinray") do stem = stem[:len(stem) - len(".odinray")]
		if strings.has_suffix(strings.to_lower(stem, context.temp_allocator), ".bsp") do stem = stem[:len(stem) - len(".bsp")]
	}
	return export_path(.Level, strings.concatenate({stem, ".bsp"}, context.temp_allocator), game_display_name(game_code_for_index(s.level.game)))
}

// The scene's version as Game! sees it: which scene, and where its undo history stands.
game_key :: proc(history: ^scene.History) -> Game_Key {
	return Game_Key{scene_number = game_scene_number, serial = history.serial, at = history.at}
}

// Start Game!'s compile of the scene for the Level drawer's game into its private temp folder.
// Returns "" or a message saying why it could not start.
game_compile_start :: proc(s: ^scene.Scene) -> string {
	if game_is_unreal(s.level.game) do return "an Unreal map is built in UnrealEd, not here: choose a Quake game for Game!"
	if game_temp_dir == "" {
		dir, err := os.make_directory_temp("", "odinray-game-*", context.allocator)
		if err != nil do return "could not make a temp folder"
		game_temp_dir = dir
	}
	out, _ := filepath.join({game_temp_dir, "game.bsp"}, context.temp_allocator)
	if !export_job_start(&game_job, s, game_code_for_index(s.level.game), out, string(game_buf[:game_len]), s.level.bake) {
		return "could not start compiling"
	}
	return ""
}

// Read Game!'s compiled level into a scene of its own, with the scene's camera and Level choices.
// Quake's textures and palette come from the game folder; the others' textures were written
// beside the level. Returns "" or an owned message.
game_snapshot_load :: proc(out: ^scene.Scene, s: ^scene.Scene, bsp_path: string) -> string {
	snap := scene.default_scene()
	clear_starter_scene(&snap, nil)   // its sun and sky stay; the ground and ball are hidden
	dir := string(game_buf[:game_len]) if game_code_for_index(s.level.game) == "q1" else game_temp_dir
	if _, message := import_level_file(&snap, nil, bsp_path, dir); message != "" {
		scene.destroy(&snap)
		return message
	}
	snap.level = s.level
	snap.render_mode = GAME_VIEW_RENDER_MODE
	snap.camera = s.camera
	scene.destroy(out)
	out^ = snap
	return ""
}

// Export an already-described level as the named game. Runs on the main thread for --level and
// on the export worker for the Level tab. The caller owns message when not "".
export_level_description :: proc(lvl: ^levels.Level, game, out_path, game_dir: string, progress: quake.Progress_Proc = nil, baker: ^trace.Baker = nil) -> (ok: bool, message: string) {
	note := games.level_pictures(lvl, game)
	ok, message = write_level(lvl, game, out_path, game_dir, progress, baker)
	if ok && note != "" {
		both := combine_export_message(message, note, context.allocator)
		if message != "" do delete(message)
		message = strings.clone(note) if message == "" else both
	}
	return
}

@(private = "file")
write_level :: proc(lvl: ^levels.Level, game, out_path, game_dir: string, progress: quake.Progress_Proc, baker: ^trace.Baker) -> (ok: bool, message: string) {
	glue := Bake_Glue{baker = baker, progress = progress}
	lm := levels.Lightmap_Baker{bake = bake_glue, user = &glue, look = look_glue} if baker != nil else {}
	switch game {
	case "q1": return quake.export_level(lvl, out_path, game_dir, progress)
	case "q2": return quake2.export_level(lvl, out_path, game_dir, progress)
	case quake3.BOXER.code: return quake3.export_level(lvl, out_path, game_dir, .Boxer, progress, lm)
	case "q3": return quake3.export_level(lvl, out_path, game_dir, .Quake3, progress, lm)
	case "oa": return quake3.export_level(lvl, out_path, game_dir, .OpenArena, progress, lm)
	case "ut99": return unreal.export_level(lvl, out_path, .UT99)
	case "ut2004": return unreal.export_level(lvl, out_path, .UT2004, lm)
	}
	return false, fmt.aprintf("unknown level format %s (supported: q1, q2, q3, oa, boxer, ut99, ut2004)", game)
}

// Marker warnings --------------------------------------------------------------------------

// The first blocked marker's message, naming the selected marker `id` when it is blocked and
// otherwise the first blocked marker in node order. Writes into buf; returns "", false when no
// marker is blocked.
marker_place_notice :: proc(s: ^scene.Scene, id: scene.Node_ID, buf: []u8) -> (text: string, blocked: bool) {
	if s == nil do return "", false
	blocks := scene.marker_blocks(s)
	defer marker_blocks_free(blocks)
	if len(blocks) == 0 do return "", false
	chosen := blocks[0]
	for b in blocks {
		if b.id == id {
			chosen = b
			break
		}
	}
	first := scene.marker_first_text(chosen, context.temp_allocator)
	if len(buf) == 0 do return "", true
	return fmt.bprintf(buf, "%s", first), true
}

// All marker warnings as one message for an export, or "" when every marker is clear.
export_marker_note :: proc(s: ^scene.Scene, allocator := context.temp_allocator) -> string {
	if s == nil do return ""
	blocks := scene.marker_blocks(s)
	defer marker_blocks_free(blocks)
	if len(blocks) == 0 do return ""
	return scene.marker_block_message(blocks, allocator)
}

// Keep an export's own note and the marker warning together in one message.
combine_export_message :: proc(message, warning: string, allocator := context.temp_allocator) -> string {
	if warning == "" do return message
	if message == "" do return warning
	return strings.concatenate({message, "; ", warning}, allocator)
}

@(private = "file")
marker_blocks_free :: proc(blocks: []scene.Marker_Block) {
	for b in blocks {
		delete(b.name)
		delete(b.solid)
	}
	delete(blocks)
}

// Whether odinray's raytracer lights a level of this game: when asked for one with a light stage
// of its own, and always for UT2004, whose map has no other.
bakes_light :: proc(game: string, asked: bool) -> bool {
	return game == "ut2004" || (asked && (game == "q3" || game == "oa" || game == quake3.BOXER.code))
}

// Export the scene as a level of the named game. The caller owns message when not "".
// bake: Quake III and OpenArena lightmaps are lit by odinray's raytracer; a UT2004 map's always are.
export_scene_level :: proc(s: ^scene.Scene, game, out_path, game_dir: string, progress: quake.Progress_Proc = nil, bake := false, samples := trace.BAKE_SAMPLES) -> (ok: bool, message: string) {
	lvl := levels.describe_scene(s, {keep_roughness = game == game_code_for_index(GAME_BOXER)})
	defer levels.destroy_level(&lvl)
	baker: ^trace.Baker
	if bakes_light(game, bake) do baker = trace.bake_prepare(s, samples)
	defer trace.bake_free(baker)
	ok, message = export_level_description(&lvl, game, out_path, game_dir, progress, baker)
	if ok {
		warning := export_marker_note(s, context.allocator)
		rule: levels.Tile_Rule
		colours := ""
		for key, i in scene.LEVEL_GAME_KEYS do if key == game {
			rule = GAME_TEXTURES[i].tiles
			if hint, _ := game_folder_hint(i, game_dir); hint != "" do colours = fmt.tprintf("%s (--quake FOLDER): without its palette the colours are wrong in the game", hint)
		}
		for note in ([]string{colours, levels.picture_note(&lvl, rule, context.temp_allocator), levels.graph_note(&lvl, rule, context.temp_allocator)}) do if note != "" {
			both := combine_export_message(note, warning, context.temp_allocator)
			delete(warning)
			warning = strings.clone(both)
		}
		if warning != "" {
			if message == "" {
				message = warning
			} else {
				combined := combine_export_message(message, warning, context.allocator)
				delete(message)
				delete(warning)
				message = combined
			}
		}
	}
	return
}

// The tracer behind quake3's lightmap bake. Its progress becomes a percentage on the export's
// status line, and the export's progress hook can stop it.
Bake_Glue :: struct {
	baker:    ^trace.Baker,
	progress: quake.Progress_Proc,
}
bake_percent: int                        // the bake's progress, for the status line
bake_progress_hook: quake.Progress_Proc  // one export bakes at a time

bake_glue :: proc(user: rawptr, points, normals: []scene.Vec3, out: []scene.Vec3) -> bool {
	g := (^Bake_Glue)(user)
	bake_progress_hook = g.progress
	return trace.bake_points(g.baker, points, normals, out, bake_progress)
}

@(private = "file")
bake_progress :: proc(done, total: int) -> bool {
	bake_percent = done * 100 / max(total, 1)
	return bake_progress_hook == nil || bake_progress_hook(4, 4, "bake")
}

@(private = "file")
look_glue :: proc(user: rawptr, dirs: []scene.Vec3, light: []scene.Vec3, far: []f32) -> (eye: scene.Vec3, ok: bool) {
	g := (^Bake_Glue)(user)
	bake_progress_hook = g.progress
	eye = trace.bake_metal_eye(g.baker) or_return
	return eye, trace.bake_look(g.baker, eye, dirs, light, far, bake_progress)
}

// Save to the file in path_buf. A file that exists and isn't the one this scene came from is only
// replaced when asked a second time. Returns what to tell the user.
try_save :: proc(s: ^scene.Scene, buf: []u8) -> (ok: bool, message: string) {
	if path_len == 0 do path_len = copy(path_buf[:], "untitled.odinray")
	if !strings.has_suffix(string(path_buf[:path_len]), ".odinray") do path_len += copy(path_buf[path_len:], ".odinray")
	path := string(path_buf[:path_len])
	if path != string(safe_buf[:safe_len]) && os.exists(path) && !save_armed {
		save_armed = true
		return false, fmt.bprintf(buf, "%s exists: save again to replace it", path)
	}
	save_armed = false
	painted := paint.paint_save_scene(s, path)   // write painted pictures before the mesh files name them
	meshes_saved := meshio.save_scene_meshes(s, path)   // first, so the scene file can name their files
	kept := scene.without_removed(s)
	file_saved := scenefile.save(path, &kept)
	scene.destroy(&kept)
	saved := painted && meshes_saved && file_saved
	if saved do safe_len = copy(safe_buf[:], path)
	if saved && !suite_save_layers(s) do return true, fmt.bprintf(buf, "saved %s, but could not save a texture's layers", path)
	return saved, fmt.bprintf(buf, "%s %s", "saved" if saved else "COULD NOT SAVE", path)
}

// Whether a status line reports a failure, for the error sound.
notice_is_error :: proc(text: string) -> bool {
	low := strings.to_lower(text, context.temp_allocator)
	for needle in ([9]string{"could not", "failed", "error", "exists:", "needs ", "works on", "not available", "cannot", "can't"}) {
		if strings.contains(low, needle) do return true
	}
	return false
}

// Remember the selected marker across frames and warn when it is first selected or moves.
Marker_Watch :: struct {
	id:          scene.Node_ID,
	pos:         maths.Vec3,
	tracked:     bool,
	warning_on:  bool,
	warning:     [160]u8,
	warning_len: int,
}

marker_world_position :: proc(s: ^scene.Scene, id: scene.Node_ID) -> (pos: maths.Vec3, marker: bool) {
	n := scene.find_node(s, id)
	if n == nil || n.hidden || !scene.is_level_marker(n) do return {}, false
	return scene.node_world_xform(s, n).position, true
}

marker_watch_frame :: proc(s: ^scene.Scene, selected: scene.Node_ID, watch: ^Marker_Watch,
	notice: ^string, notice_buf: []u8, notice_until: ^time.Time, status_at: ^time.Time) -> bool {
	pos, is_marker := marker_world_position(s, selected)
	if !is_marker {
		watch.tracked = false
		if watch.warning_on {
			if notice^ == string(watch.warning[:watch.warning_len]) {
				notice^ = ""
				notice_until^ = {}
				status_at^ = {}
				watch.warning_on = false
				return true
			}
			watch.warning_on = false
		}
		return false
	}
	fresh := !watch.tracked || watch.id != selected
	moved := watch.tracked && watch.id == selected && watch.pos != pos
	watch.id = selected
	watch.pos = pos
	watch.tracked = true
	if !fresh && !moved do return false
	text, blocked := marker_place_notice(s, selected, notice_buf)
	if blocked && text != "" {
		notice^ = text
		notice_until^ = time.time_add(time.now(), 4 * time.Second)
		status_at^ = {}
		n := min(len(text), len(watch.warning) - 1)
		copy(watch.warning[:], text[:n])
		watch.warning_len = n
		watch.warning_on = true
		return true
	}
	if watch.warning_on {
		if notice^ == string(watch.warning[:watch.warning_len]) {
			notice^ = ""
			notice_until^ = {}
			status_at^ = {}
			watch.warning_on = false
			return true
		}
		watch.warning_on = false
	}
	return false
}

// Flip the Sounds setting and write it to path when given. Returns the new state and whether
// the settings file was saved. Tests pass a temp path so the real settings file is untouched.
toggle_sounds_setting :: proc(path: string) -> (enabled: bool, saved: bool) {
	enabled = !sound.is_enabled()
	settings, read_ok := sound.read_settings(path)
	settings.enabled = enabled
	sound.set_enabled(enabled)
	if path != "" && read_ok do saved = sound.save_settings(path, settings)
	return
}

// Keep the Level drawer's game folder and engine in the settings file, for next time.
save_level_paths_setting :: proc(folder, engine: string) -> bool {
	path := sound.settings_path()
	defer delete(path)
	if !save_level_paths_to(path, folder, engine) do return false
	settings := sound.load_settings(path)
	set_game_folders(&settings, folder)
	return true
}

// The same, to the settings file at path, leaving its other settings as they are.
save_level_paths_to :: proc(path, folder, engine: string) -> bool {
	if path == "" do return false
	settings, read_ok := sound.read_settings(path)
	if !read_ok do return false   // never write defaults over a file we could not read
	sound.set_settings_game_folder(&settings, folder)
	sound.set_settings_engine(&settings, engine)
	return sound.save_settings(path, settings)
}

// Tell the games where they are: each its own folder, else the Level drawer's if it is that game's.
set_game_folders :: proc(settings: ^sound.Settings, level_folder: string) {
	fallback := level_folder if level_folder != "" else sound.settings_game_folder(settings)
	changed := false
	for core, i in games.CORES {
		folder := sound.settings_core_folder(settings, core.code)
		if games.set_folder(i, folder if folder != "" else fallback, guess = folder == "") do changed = true
	}
	if changed && library.on do library_refresh()
	if changed && (library.on || settings_page.open) do find_games()
}

// Set one game's own folder ("" for none) and keep it. False when it could not be kept.
set_core_folder :: proc(at: int, folder: string) -> bool {
	settings, ok := sound.read_settings(folds_settings_path)
	ok = sound.set_settings_core_folder(&settings, games.CORES[at].code, folder) && ok
	set_game_folders(&settings, string(game_buf[:game_len]))
	return ok && folds_settings_path != "" && sound.save_settings(folds_settings_path, settings)
}

// Keep the palette name in the settings file at path, leaving its other settings as they are.
save_palette_setting :: proc(path, name: string) -> bool {
	if path == "" do return false
	settings, read_ok := sound.read_settings(path)
	if !read_ok do return false
	sound.set_settings_palette(&settings, name)
	return sound.save_settings(path, settings)
}

// Only the real window opens audio; --shot, --level, --save and tests never do.
session_opens_audio :: proc(shot, level_game, save_path: string) -> bool {
	return shot == "" && level_game == "" && save_path == ""
}

// The sound for an export job state change: finish sounds once when it becomes done or failed.
export_state_sound :: proc(state: Export_State) -> (name: sound.Sound_Name, play: bool) {
	switch state {
	case .Done:   return .Export_Done, true
	case .Failed: return .Error, true
	case .Idle, .Running, .Canceled:
	}
	return .Click, false
}

// Start the native dialog for a File or Level action. Only one dialog is active at a time, so
// the main loop remembers which request its result belongs to.
request_file_dialog :: proc(request: Dialog_Request, current_path: string) -> bool {
	started := false
	switch request {
	case .None:
		return false
	case .Open_Scene:
		started = platform.request_open_file("Open scene", []string{"odinray"})
	case .Save_Scene, .Save_As_Scene:
		default_buf: [256]u8
		name := save_dialog_default(current_path, default_buf[:])
		if len(name) < len(default_buf) do default_buf[len(name)] = 0
		title: cstring = "Save scene" if request == .Save_Scene else "Save scene as"
		started = platform.request_save_file(title, cstring(&default_buf[0]), []string{"odinray"})
	case .Import_Model:
		pats := FILE_IMPORT_PATTERNS
		started = platform.request_open_file("Import a model or level", pats[:])
	case .Game_File, .Core_File:
		started = platform.request_open_file("Choose a finished Boxer game", nil)
	case .Game_Folder:
		started = platform.request_folder("Choose game folder")
	case .Core_Folder:
		started = platform.request_folder("Choose the game's folder")
	case .Export_Folder:
		started = platform.request_folder("Choose the export folder")
	case .Library_Folder:
		started = platform.request_folder("Choose a library folder")
	case .Library_Source:
		started = platform.request_open_file("Where is the library file now?", []string{"obj", "gltf", "glb", "md3", "md2", "mdl", "odinray"})
	case .Engine_Path:
		started = platform.request_open_file("Choose engine executable")
	case .Tile_Sheet:
		started = platform.request_open_file("Choose a tile picture", []string{"png", "bmp", "tga", "jpg", "jpeg"})
	case .Find_Picture:
		started = platform.request_open_file("Where is this picture now?", []string{"png", "bmp", "tga", "jpg", "jpeg"})
	case .Material_Picture:
		started = platform.request_open_file("Choose a picture", []string{"png", "bmp", "tga", "jpg", "jpeg"})
	case .Sky_Picture:
		started = platform.request_open_file("Choose a picture for the sky", []string{"png", "bmp", "tga", "jpg", "jpeg"})
	}
	if started do dialog_pending = request
	return started
}

// The splash closes on a click, Esc while the window is not typing (raw.leave), or a text-cancel Esc.
splash_skipped :: proc(raw: platform.Input) -> bool {
	return raw.pressed || raw.leave || raw.escape
}

// Reset the scene and editing state for New. Keeps path/safe buffers in their usual globals.
perform_new_scene :: proc(s: ^scene.Scene, history: ^scene.History, mark: ^unsaved.Mark, selected: ^scene.Node_ID) {
	suite_forget_scene(s, history)
	nodes.at, nodes.next = 0, 0
	if edit.on do edit_leave()
	if paint_active.on do paint_active = {}
	if rig_weight_painting do scene.weight_stroke_cancel(s, &rig_weight_stroke)
	if sculpt_painting do scene.terrain_sculpt_cancel(s, &sculpt_stroke)
	clear(&rig_weight_hits)
	clear(&sculpt_hits)
	focus_anim.active = false
	playing = false
	sculpt_mode = false
	sculpt_node_for = 0
	rig_selected_bone = -1
	rig_add_armed = false
	rig_name_editing = false
	rig_name_for = 0
	rig_name_bone = -1
	rig_node_for = 0
	rig_mesh_for = 0
	shelf_look = {}
	scene.history_destroy(history)
	history^ = {}
	scene.destroy(s)
	s^ = scene.default_scene()
	selected^ = 0
	path_len = 0
	safe_len = 0
	path_buf[0] = 0
	_ = copy(path_buf[:min(len(path_buf), len("untitled.odinray"))], "untitled.odinray")
	safe_buf[0] = 0
	save_armed = false
	level_play_status = ""
	game_scene_number += 1
	unsaved.mark_clean(s, history, mark)
}

// Load a scene into an existing editor state, resetting undo, selection and live strokes. A damaged
// file opens with what is good in it; the message says what isn't, and saving over it asks first.
perform_open_scene :: proc(s: ^scene.Scene, history: ^scene.History, mark: ^unsaved.Mark, selected: ^scene.Node_ID, path: string) -> (ok: bool, message: string) {
	loaded: scene.Scene
	lok, lmsg := scenefile.load(path, &loaded, keep = true)
	if !lok do return false, lmsg
	suite_forget_scene(s, history)
	nodes.at, nodes.next = 0, 0
	if edit.on do edit_leave()
	if paint_active.on do paint_active = {}
	if rig_weight_painting do scene.weight_stroke_cancel(s, &rig_weight_stroke)
	if sculpt_painting do scene.terrain_sculpt_cancel(s, &sculpt_stroke)
	clear(&rig_weight_hits)
	clear(&sculpt_hits)
	focus_anim.active = false
	playing = false
	sculpt_mode = false
	sculpt_node_for = 0
	rig_selected_bone = -1
	rig_add_armed = false
	rig_name_editing = false
	rig_name_for = 0
	rig_name_bone = -1
	rig_node_for = 0
	rig_mesh_for = 0
	shelf_look = {}
	scene.history_destroy(history)
	history^ = {}
	scene.destroy(s)
	s^ = loaded
	selected^ = 0
	path_len = copy(path_buf[:len(path_buf) - 8], path)
	safe_len = copy(safe_buf[:], path_buf[:path_len]) if lmsg == "" else 0
	save_armed = false
	level_play_status = ""
	game_scene_number += 1
	unsaved.mark_clean(s, history, mark)
	pictures_close()
	pictures_check_opened(s)
	return true, lmsg
}

// Show the level of level_to_open in place of the scene, as a new scene without a file. One that can't be read
// leaves the scene as it is. Returns what to tell the user.
perform_open_level :: proc(s: ^scene.Scene, history: ^scene.History, mark: ^unsaved.Mark, selected: ^scene.Node_ID, buf: []u8) -> (ok: bool, message: string) {
	loaded := scene.default_scene()
	clear_starter_scene(&loaded, nil)
	name := filepath.base(level_to_open.path)
	packed := false
	if _, why := import_level_file(&loaded, nil, level_to_open.path, level_to_open.dir, level_to_open.packages, &packed); why != "" {
		defer delete(why)
		scene.destroy(&loaded)
		return false, fmt.bprintf(buf, "could not open %s: %s", name, why)
	}
	view_from_player_start(&loaded)
	// The next export is for the game it came from. A .pak can be of Quake or Quake II: that stays with the user.
	loaded.level.game = s.level.game
	if packed do loaded.level.game = GAME_BOXER
	else if strings.contains(strings.to_lower(level_to_open.path, context.temp_allocator), ".pk3:") && s.level.game != GAME_OA && s.level.game != GAME_BOXER do loaded.level.game = GAME_Q3
	perform_new_scene(s, history, mark, selected)
	scene.destroy(s)
	s^ = loaded
	unsaved.mark_clean(s, history, mark)
	if packed do return true, PACKED_MAP_NOTE
	return true, fmt.bprintf(buf, "opened %s as plain shapes: what it was made from is only in its .odinray file", name)
}

// Open a copy a crash left, as unsaved work on the scene it was made from.
perform_recover :: proc(s: ^scene.Scene, history: ^scene.History, mark: ^unsaved.Mark, selected: ^scene.Node_ID, st: ^autosave.State, left: ^autosave.Left) -> (ok: bool, message: string) {
	ok, message = perform_open_scene(s, history, mark, selected, left.path)
	if !ok do return
	autosave.take_over(st, left, s)
	unsaved.mark_unsaved(mark)
	path_len, safe_len = 0, 0
	if left.scene != "" && len(left.scene) < len(path_buf) - 8 {
		path_len = copy(path_buf[:], left.scene)
		if message == "" do safe_len = copy(safe_buf[:], left.scene)
	}
	return
}

// What to say of a scene that opened: its name, and what in it could not be read.
opened_notice :: proc(buf: []u8, path, message: string) -> string {
	if message == "" do return fmt.bprintf(buf, "opened %s", path)
	fmt.eprintf("odinray: %s: %s\n", path, message)   // the whole of it; the status line is short
	return fmt.bprintf(buf, "opened, but not all of it: %s", message)
}

mesh_ref_of :: proc(n: ^scene.Node) -> (scene.Mesh_Ref, bool) {
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return {}, false
	return shape.(scene.Mesh_Ref)
}

// Keep the Rig tab's selected bone tied to the selected mesh: a new selection or model
// clears it, and a shorter bone list drops an out-of-range index.
sync_rig_selection :: proc(s: ^scene.Scene, selected: scene.Node_ID) {
	n := scene.find_node(s, selected)
	mesh_id: scene.Mesh_ID
	if n != nil && !n.hidden {
		if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(s, ref.mesh) != nil {
			mesh_id = ref.mesh
		}
	}
	if selected != rig_node_for || mesh_id != rig_mesh_for {
		if rig_weight_painting {
			scene.weight_stroke_cancel(s, &rig_weight_stroke)
		}
		rig_node_for = selected
		rig_mesh_for = mesh_id
		rig_selected_bone = -1
		rig_add_armed = false
		rig_name_editing = false
		rig_name_for = 0
		rig_name_bone = -1
		rig_weight_mode = .Add
		rig_weight_painting = false
		rig_weight_last = {}
		clear(&rig_weight_hits)
	}
	if mesh_id != 0 {
		if m := scene.find_mesh(s, mesh_id); m != nil && rig_selected_bone >= len(m.bones) {
			rig_selected_bone = -1
		}
	}
}

// The selected node when it is a visible heightfield: the only thing the terrain brush works on.
visible_heightfield :: proc(s: ^scene.Scene, selected: scene.Node_ID) -> (n: ^scene.Node, ok: bool) {
	n = scene.find_node(s, selected)
	if n == nil || n.hidden do return nil, false
	_, is_hf := scene.as_heightfield(n^)
	return n, is_hf
}

// Keep sculpt mode tied to one selected visible heightfield. A new selection, a hidden node
// or anything that is not a terrain cancels the stroke and leaves sculpt mode.
sync_sculpt_selection :: proc(s: ^scene.Scene, selected: scene.Node_ID) {
	_, is_hf := visible_heightfield(s, selected)
	if selected != sculpt_node_for || !is_hf {
		if sculpt_painting {
			scene.terrain_sculpt_cancel(s, &sculpt_stroke)
		}
		sculpt_node_for = selected
		sculpt_painting = false
		sculpt_last = {}
		clear(&sculpt_hits)
		sculpt_mode = false
	}
}

// The mesh of n's parent, when that parent is a mesh with at least one tag to attach at.
parent_mesh_tags :: proc(s: ^scene.Scene, n: ^scene.Node) -> (m: ^scene.Mesh, ok: bool) {
	if n == nil || n.parent == 0 do return nil, false
	parent := scene.find_node(s, n.parent)
	if parent == nil do return nil, false
	ref, is_mesh := mesh_ref_of(parent)
	if !is_mesh do return nil, false
	m = scene.find_mesh(s, ref.mesh)
	if m == nil || len(m.tags) == 0 do return nil, false
	return m, true
}

PACKED_MAP_NOTE :: "For viewing and taking parts. Change arena pictures and materials in the package."

// The last colon separates the file and its member, even on a drive.
// A finished game has no required filename extension.
@(private)
split_archive_path :: proc(path: string) -> (archive, entry: string, packed, ok: bool) {
	i := strings.last_index_byte(path, ':')
	if i <= 0 || i+1 >= len(path) || i == 1 && (path[2] == '/' || path[2] == '\\') do return
	archive, entry = path[:i], path[i+1:]
	packed = pak.is_game(archive)
	ext := strings.to_lower(filepath.ext(archive), context.temp_allocator)
	ok = packed || ext == ".pak" || ext == ".zip" || ext == ".pk3"
	return
}

@(private)
import_level_data :: proc(s: ^scene.Scene, history: ^scene.History, data: []u8, game_dir: string, packages: []string = nil) -> (scene.Node_ID, string) {
	imp: levels.Imported_Level
	ok := false
	message := ""
	if len(data) >= 8 && string(data[:4]) == "IBSP" {
		version := int(quake.read_le32(data, 4))
		switch version {
		case quake2.BSP_VERSION:
			imp, ok, message = quake2.read_bsp_level(data, game_dir)
		case quake3.BSP_VERSION:
			imp, ok, message = quake3.read_bsp_level(data, game_dir, packages)
		case:
			return 0, fmt.aprintf("unsupported IBSP version %d", version)
		}
	} else {
		version, _, hok := quake.read_bsp_header(data)
		if hok && version == quake.BSP_VERSION {
			imp, ok, message = quake.read_bsp_level(data, game_dir)
		} else {
			return 0, fmt.aprintf("not a Quake BSP level")
		}
	}
	if !ok do return 0, message
	defer levels.destroy_imported_level(&imp)
	res, iok, imsg := levels.add_imported_level(s, history, &imp)
	defer levels.destroy_import_result(&res)
	if !iok {
		if imsg == "" do return 0, fmt.aprintf("could not import level")
		return 0, imsg
	}
	if len(res.nodes) > 0 do return res.nodes[0], ""
	if len(res.spawns) > 0 do return res.spawns[0], ""
	return 0, fmt.aprintf("level has no models or player starts")
}

// Open an Unreal Tournament (.unr) or UT2004 (.ut2) map. Returns the first added node and a
// plain note of what was left out, or 0 and an error; the message is owned by the caller.
import_unreal_map :: proc(s: ^scene.Scene, history: ^scene.History, path, game_dir: string) -> (scene.Node_ID, string) {
	imp, ok, message := unreal.load_map_level(path, game_dir)
	if !ok do return 0, message
	defer levels.destroy_imported_level(&imp)
	res, iok, imsg := levels.add_imported_level(s, history, &imp)
	defer levels.destroy_import_result(&res)
	if !iok {
		delete(message)
		return 0, imsg if imsg != "" else fmt.aprintf("could not import level")
	}
	// a terrain's picture comes out of the game's files: make it one the scene saves beside itself
	for mid in res.materials {
		p := &s.materials[mid].pattern
		if p.kind == .Picture do p.picture = texture.picture_adopt_embedded(p.picture)
	}
	if len(res.nodes) > 0 do return res.nodes[0], message
	if len(res.spawns) > 0 do return res.spawns[0], message
	delete(message)
	return 0, fmt.aprintf("this map has nothing odinray can show")
}

// Read a compiled level by its BSP header into plain level data, then add its mesh and player
// start nodes. An archive path (archive.pak:maps/x.bsp or archive.pk3:maps/x.bsp) reads the
// entry through the existing PAK/PK3 readers first. Returns the first added node, or 0 and an
// owned message.
import_level_file :: proc(s: ^scene.Scene, history: ^scene.History, path, game_dir: string, packages: []string = nil, from_game: ^bool = nil) -> (scene.Node_ID, string) {
	if archive, entry, packed, inside := split_archive_path(path); inside {
		if from_game != nil do from_game^ = packed
		data: []u8
		aok: bool
		if !packed && strings.equal_fold(filepath.ext(archive), ".pak") do data, aok = quake.pak_read_entry_file(archive, entry)
		else do data, aok = quake3.read_pk3_entry(archive, entry)
		if !aok do return 0, fmt.aprintf("could not read %s from archive %s", entry, archive)
		defer delete(data)
		if packed {
			node, why := import_level_data(s, history, data, archive, packages)
			if node != 0 do s.level.game = GAME_BOXER
			return node, why
		}
		return import_level_data(s, history, data, game_dir, packages)
	}
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil do return 0, fmt.aprintf("could not read %s", path)
	return import_level_data(s, history, data, game_dir, packages)
}

// Remove the starter scene's ground and ball when nothing has been done to them yet. With history,
// as undoable steps; returns whether anything was removed.
clear_starter_scene :: proc(s: ^scene.Scene, history: ^scene.History) -> bool {
	if history != nil && len(history.edits) > 0 do return false
	starter := scene.default_scene()
	defer scene.destroy(&starter)
	if len(s.nodes) != len(starter.nodes) do return false
	for n, i in s.nodes {
		m := starter.nodes[i]
		if n.name != m.name || n.hidden || n.xform != m.xform do return false
	}
	for i := len(s.nodes) - 1; i >= 0; i -= 1 {
		if history != nil {
			scene.remove_node(s, history, s.nodes[i].id)
		} else {
			s.nodes[i].hidden = true
		}
	}
	return true
}

// Put the camera where a player would stand: at the head of the scene's first player start,
// looking the way it faces. A level opened from a game is seen from inside this way; the
// starter camera would sit outside it or in a wall. No player start leaves the camera alone.
view_from_player_start :: proc(s: ^scene.Scene) {
	HEAD :: f32(0.6)   // above the start's middle
	LOOK :: f32(2)     // how far ahead the camera's target sits
	for &n in s.nodes {
		if n.hidden do continue
		if _, is_start := n.kind.(scene.Player_Start); !is_start do continue
		xf := scene.node_world_xform(s, &n)
		f := linalg.quaternion_mul_vector3(xf.rotation, scene.Vec3{1, 0, 0})
		eye := xf.position + scene.Vec3{0, HEAD, 0}
		s.camera.target = eye + f * LOOK
		s.camera.yaw = math.atan2(-f.x, -f.z)
		s.camera.pitch = 0
		s.camera.distance = LOOK
		return
	}
}

// Bring a model file into the scene as a new node standing on the ground at the camera's target.
// A .bsp or .map file ending opens a whole level instead; a .map success message is its plain
// import summary. With a history, adding it is an undo step. Returns the node, or an error message.
import_model :: proc(s: ^scene.Scene, history: ^scene.History, path: string, game_dir: string = "") -> (scene.Node_ID, string) {
	lower := strings.to_lower(path, context.temp_allocator)
	if games.is_ref(path) do lower = ""   // a model in a game's files, whatever its name ends in
	unreal_map := strings.has_suffix(lower, ".unr") || strings.has_suffix(lower, ".ut2")
	if strings.has_suffix(lower, ".map") || strings.has_suffix(lower, ".bsp") || strings.has_suffix(lower, ".t3d") || unreal_map {
		// A whole level replaces the untouched starter scene's ground and ball rather than
		// mixing with them (the ground would cut through the level's floors); one undo step.
		from := history.at if history != nil else 0
		cleared := clear_starter_scene(s, history)
		node: scene.Node_ID
		message: string
		if strings.has_suffix(lower, ".map") {
			ok: bool
			node, ok, message = quake.import_map_scene(s, history, path, game_dir)
			if !ok do node = 0
		} else if strings.has_suffix(lower, ".t3d") {
			ok: bool
			node, ok, message = unreal.import_t3d_scene(s, history, path)
			if !ok do node = 0
		} else if unreal_map {
			node, message = import_unreal_map(s, history, path, game_dir)
		} else {
			packed := false
			node, message = import_level_file(s, history, path, game_dir, from_game = &packed)
			if node != 0 && packed {
				message = strings.clone(PACKED_MAP_NOTE)
			}
		}
		if node != 0 do view_from_player_start(s)
		if history != nil && cleared {
			if node != 0 {
				scene.one_action(history, from)
			} else {
				for history.at > from do scene.undo(s, history)   // the import failed: the starter comes back
			}
		}
		return node, message
	}
	m: scene.Mesh
	ok: bool
	message: string
	if archive, entry, packed, inside := split_archive_path(path); inside && !games.is_ref(path) {
		if !packed && strings.equal_fold(filepath.ext(archive), ".pak") do return 0, "from a .pak come only levels (.bsp)"
		m, ok, message = quake3.read_pk3_model(archive, entry)
		if ok && packed do s.level.game = GAME_BOXER
	} else if strings.has_suffix(lower, ".glb") || strings.has_suffix(lower, ".gltf") {
		return import_gltf(s, history, path)
	} else if strings.has_suffix(lower, ".sculta") {
		return import_sculta(s, history, path)
	} else do m, ok, message = meshio.load_mesh(path)
	if !ok do return 0, message
	return add_read_model(s, history, m, games.ref_name(path) if games.is_ref(path) else filepath.short_stem(path)), message
}

// Put a model that was just read into the scene, which owns it then: on the floor under the view, one undo step.
add_read_model :: proc(s: ^scene.Scene, history: ^scene.History, m: scene.Mesh, name: string) -> scene.Node_ID {
	lo, _ := scene.mesh_bounds(m)
	grey := scene.Material{color = meshio.import_color(m), roughness = 0.7}
	id := scene.add_mesh(s, m)
	// Models in model units are scaled by the loader; odinray's unit is about a metre.
	size: f32 = m.import_scale if m.import_scale > 0 else 1
	at := maths.Vec3{s.camera.target.x, -lo.y * size, s.camera.target.z} if history != nil else {0, -lo.y * size, 0}
	kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id}))
	node := scene.add_node_with_look(s, history, name, kind, at, grey) if history != nil else scene.add_node(s, name, kind, at, scene.add_material(s, grey))
	scene.find_node(s, node).xform.scale = size
	return node
}

Focus_Anim :: struct {
	active:        bool,
	from_target, to_target: maths.Vec3,
	from_distance, to_distance: f32,
	started:       time.Time,
}
focus_anim: Focus_Anim

shape_local_bounds :: proc(s: ^scene.Scene, shape: scene.Shape) -> (lo, hi: maths.Vec3, ok: bool) {
	switch sh in shape {
	case scene.Sphere:
		r := sh.radius; return {-r, -r, -r}, {r, r, r}, true
	case scene.Box:
		h := sh.size * 0.5; return -h, h, true
	case scene.Cylinder:
		return {-sh.radius, -sh.height * 0.5, -sh.radius}, {sh.radius, sh.height * 0.5, sh.radius}, true
	case scene.Cone:
		return {-sh.radius, -sh.height * 0.5, -sh.radius}, {sh.radius, sh.height * 0.5, sh.radius}, true
	case scene.Torus:
		r := sh.major + sh.minor
		return {-r, -sh.minor, -r}, {r, sh.minor, r}, true
	case scene.Plane:
		// A plane is infinite; frame a small patch around its origin instead.
		return {-1, -0.01, -1}, {1, 0.01, 1}, true
	case scene.Heightfield:
		return {-sh.size.x * 0.5, 0, -sh.size.z * 0.5}, {sh.size.x * 0.5, sh.size.y, sh.size.z * 0.5}, true
	case scene.Mesh_Ref:
		m := scene.find_mesh(s, sh.mesh)
		if m == nil do return
		lo, hi = scene.mesh_bounds(m^)
		if len(m.positions) == 0 do return {}, {}, false
		return lo, hi, true
	}
	return
}

transform_bounds :: proc(xf: scene.Transform, lo, hi: maths.Vec3) -> (out_lo, out_hi: maths.Vec3, ok: bool) {
	corners: [8]maths.Vec3 = {
		{lo.x, lo.y, lo.z}, {hi.x, lo.y, lo.z}, {lo.x, hi.y, lo.z}, {hi.x, hi.y, lo.z},
		{lo.x, lo.y, hi.z}, {hi.x, lo.y, hi.z}, {lo.x, hi.y, hi.z}, {hi.x, hi.y, hi.z},
	}
	for c, i in corners {
		p := linalg.quaternion_mul_vector3(xf.rotation, c * xf.scale) + xf.position
		if i == 0 { out_lo, out_hi = p, p } else {
			out_lo = {math.min(out_lo.x, p.x), math.min(out_lo.y, p.y), math.min(out_lo.z, p.z)}
			out_hi = {math.max(out_hi.x, p.x), math.max(out_hi.y, p.y), math.max(out_hi.z, p.z)}
		}
	}
	return out_lo, out_hi, true
}

node_parent_xform :: proc(s: ^scene.Scene, n: ^scene.Node) -> scene.Transform {
	if n == nil || n.parent == 0 do return scene.IDENTITY
	p := scene.find_node(s, n.parent)
	if p == nil do return scene.IDENTITY
	return scene.node_world_xform(s, p)
}

node_bounds_at :: proc(s: ^scene.Scene, n: ^scene.Node, parent: scene.Transform) -> (lo, hi: maths.Vec3, ok: bool) {
	if n.hidden do return
	xf := scene.node_place(s, n, parent)
	if shape, is_shape := n.kind.(scene.Shape); is_shape {
		llo, lhi, lok := shape_local_bounds(s, shape)
		if !lok do return
		return transform_bounds(xf, llo, lhi)
	}
	if _, is_player := n.kind.(scene.Player_Start); is_player {
		p := xf.position
		return {p.x - 0.25, p.y - 0.75, p.z - 0.25}, {p.x + 0.35, p.y + 0.75, p.z + 0.25}, true
	}
	if _, is_item := n.kind.(scene.Item); is_item {
		p := xf.position
		return {p.x - 0.25, p.y - 0.5, p.z - 0.25}, {p.x + 0.25, p.y + 0.5, p.z + 0.25}, true
	}
	#partial switch k in n.kind {
	case scene.Jump_Pad:
		p := xf.position
		return {p.x - 1, p.y - 0.1, p.z - 1}, {p.x + 1, p.y + 0.3, p.z + 1}, true
	case scene.Teleporter:
		p := xf.position
		return {p.x - 0.75, p.y, p.z - 0.75}, {p.x + 0.75, p.y + 2, p.z + 0.75}, true
	case scene.Arrival:
		p := xf.position
		return {p.x - 0.4, p.y - 0.75, p.z - 0.4}, {p.x + 0.4, p.y + 0.6, p.z + 0.4}, true
	case scene.Lamp:
		p, r := xf.position, max(k.radius, 0.15)
		return p - {r, r, r}, p + {r, r, r}, true
	}
	if _, is_op := n.kind.(scene.CSG_Op); is_op {
		for &ch in s.nodes {
			if ch.hidden || ch.parent != n.id do continue
			clo, chi, cok := node_bounds_at(s, &ch, xf)
			if !cok do continue
			if !ok { lo, hi, ok = clo, chi, true } else {
				lo = {min(lo.x, clo.x), min(lo.y, clo.y), min(lo.z, clo.z)}
				hi = {max(hi.x, chi.x), max(hi.y, chi.y), max(hi.z, chi.z)}
			}
		}
		return
	}
	if _, is_group := n.kind.(scene.Group); is_group {
		for &ch in s.nodes {
			if ch.hidden || ch.parent != n.id do continue
			clo, chi, cok := node_bounds_at(s, &ch, xf)
			if !cok do continue
			if !ok { lo, hi, ok = clo, chi, true } else {
				lo = {min(lo.x, clo.x), min(lo.y, clo.y), min(lo.z, clo.z)}
				hi = {max(hi.x, chi.x), max(hi.y, chi.y), max(hi.z, chi.z)}
			}
		}
	}
	return
}

node_bounds :: proc(s: ^scene.Scene, id: scene.Node_ID) -> (lo, hi: maths.Vec3, ok: bool) {
	n := scene.find_node(s, id)
	if n == nil || n.hidden do return
	return node_bounds_at(s, n, node_parent_xform(s, n))
}

// The camera's lens for a w x h window: the part between the drawer and the shelf, under the
// title bar and over the tray.
view_lens :: proc(w, h: int) -> [4]f32 {
	v := view_area(w, h)
	return {f32(v.x) / f32(w), f32(v.y) / f32(h), f32(v.x + v.w) / f32(w), f32(v.y + v.h) / f32(h)}
}

request_focus :: proc(s: ^scene.Scene, selected: scene.Node_ID, w, h: int) {
	lo, hi: maths.Vec3
	ok := false
	if edit.on {
		lo, hi, ok = edit_focus_bounds(s)
	} else if selected != 0 {
		lo, hi, ok = node_bounds(s, selected)
	}
	if ok do focus_on_bounds(s, lo, hi, w, h)
}

// Whether the pointer did anything the panel must be drawn again for: moved, a button went down
// or up (the right one opens the shelf's menu), or the wheel turned.
pointer_changed :: proc(raw: platform.Input, last_x, last_y: f32) -> bool {
	return raw.mouse_x != last_x || raw.mouse_y != last_y || raw.pressed || raw.released ||
		raw.other_pressed != 0 || raw.other_released != 0 || raw.wheel != 0
}

// Turn the camera, in a short glide, to frame the box lo..hi.
focus_on_bounds :: proc(s: ^scene.Scene, lo, hi: maths.Vec3, w, h: int) {
	v := view_area(w, h)   // the camera's lens fills this part of the window
	target, distance := focus.frame_camera(s.camera, lo, hi, v.w, v.h)
	focus_anim = Focus_Anim{
		active = true,
		from_target = s.camera.target, to_target = target,
		from_distance = s.camera.distance, to_distance = distance,
		started = time.now(),
	}
}

// Join two top-level models: b's faces move into a's mesh where they are now, and b goes; one
// undo step. Refused (nothing changes) for one mesh shared by both, or unmatched animation frames.
attach_nodes :: proc(s: ^scene.Scene, history: ^scene.History, a, b: scene.Node_ID) -> bool {
	na, nb := scene.find_node(s, a), scene.find_node(s, b)
	if na == nil || nb == nil do return false
	ra, a_ok := mesh_ref_of(na)
	rb, b_ok := mesh_ref_of(nb)
	if !a_ok || !b_ok || ra.mesh == rb.mesh do return false
	ma, mb := scene.find_mesh(s, ra.mesh), scene.find_mesh(s, rb.mesh)
	if ma == nil || mb == nil do return false
	to_matrix :: proc(x: scene.Transform) -> maths.Mat4 { return linalg.matrix4_from_trs(x.position, x.rotation, x.scale) }
	xf := linalg.matrix_mul(linalg.inverse(to_matrix(na.xform)), to_matrix(nb.xform))   // b's space into a's
	from := history.at
	before := scene.mesh_edit_begin(s, ra.mesh)
	// b's faces keep the look they wear.
	looks := make([]u32, max(len(mb.groups), 1), context.temp_allocator)
	several := false
	for &look, g in looks do if id := scene.face_material(nb, mb, g); id != na.material do look, several = u32(id) + 1, true
	if !scene.mesh_attach(ma, mb^, xf, looks if several else nil) {
		scene.mesh_destroy(&before)
		return false
	}
	scene.mesh_edit_commit(s, history, ra.mesh, before)
	scene.remove_node(s, history, b)
	scene.one_action(history, from)
	return true
}

Quit_Choice :: enum { None, Save, Discard, Cancel }

// Which prompt is open: unsaved changes on closing, starting a new scene or opening one, or at the
// start the offer of a copy a crash left.
Confirm_Kind :: enum { None, Quit, New, Open, Level, Recover, Replace, Replace_Played }   // Replace: the package of an export, or the copy the game reads

confirm_title :: proc(kind: Confirm_Kind) -> string {
	switch kind {
	case .Quit: return "Save changes before closing?"
	case .New:  return "Save changes before starting a new scene?"
	case .Open: return "Save changes before opening another scene?"
	case .Level: return "Save changes before opening the level?"
	case .Recover, .Replace, .Replace_Played:
	case .None:
	}
	return "Save changes?"
}

// The small modal shown before throwing away unsaved changes (quit, new scene or open).
draw_unsaved_dialog :: proc(c: ^ui.Context, title: string) -> Quit_Choice {
	bw, bh := 320, 92
	x := (c.w - bw) / 2
	y := (c.h - bh) / 2
	ui.panel(c, x, y, bw, bh, title)
	ui.label(c, x + 12, y + 28, "Unsaved changes will be lost.", true)
	bw_button, gap, bh_button := 92, 2, 24
	bx := x + (bw - (3 * bw_button + 2 * gap)) / 2
	by := y + 56
	if ui.button(c, 160, bx, by, bw_button, bh_button, "Save") do return .Save
	if ui.button(c, 161, bx + bw_button + gap, by, bw_button, bh_button, "Don't save") do return .Discard
	if ui.button(c, 162, bx + 2 * (bw_button + gap), by, bw_button, bh_button, "Cancel") do return .Cancel
	return .None
}

// Shown before an export replaces a package that something else changed.
draw_replace_dialog :: proc(c: ^ui.Context, name: string, played: bool) -> Quit_Choice {
	bw, bh := 320, 104
	x := (c.w - bw) / 2
	y := (c.h - bh) / 2
	ui.panel(c, x, y, bw, bh, "Replace the package in the game's folder?" if played else "Replace the package?")
	ui.label(c, x + 12, y + 28, fmt.tprintf("%s isn't as %s left it.", middle_cut(name, bw - 24 - 36 * ui.GLYPH_W), "the last Play" if played else "the last export"), true)
	ui.label(c, x + 12, y + 42, fmt.tprintf("%s writes it anew: changes in it are lost.", "Play" if played else "Exporting"), true)
	if ui.button(c, 160, x + 67, y + 68, 92, 24, "Replace") do return .Discard
	if ui.button(c, 162, x + 161, y + 68, 92, 24, "Cancel") do return .Cancel
	return .None
}

Recover_Choice :: enum { None, Bring_Back, Delete, Later }

// Shown at the start when odinray last stopped without closing and left a copy of unsaved work.
draw_recover_dialog :: proc(c: ^ui.Context, left: ^autosave.Left, now: time.Time) -> Recover_Choice {
	bw, bh := 336, 104
	x := (c.w - bw) / 2
	y := (c.h - bh) / 2
	ui.panel(c, x, y, bw, bh, "Bring back your unsaved work?")
	name := filepath.base(left.scene) if left.scene != "" else "a scene with no file yet"
	ui.label(c, x + 12, y + 28, fmt.tprintf("odinray stopped without closing: %s", middle_cut(name, bw - 24 - 33 * ui.GLYPH_W)), true)
	minutes := int(time.duration_minutes(time.diff(left.written, now)))
	age := "less than a minute ago"
	switch {
	case minutes >= 48 * 60: age = fmt.tprintf("%d days ago", minutes / (24 * 60))
	case minutes >= 120:     age = fmt.tprintf("%d hours ago", minutes / 60)
	case minutes >= 2:       age = fmt.tprintf("%d minutes ago", minutes)
	case minutes == 1:       age = "a minute ago"
	}
	ui.label(c, x + 12, y + 42, fmt.tprintf("Its last autosave is from %s.", age), true)
	w, gap, h := 100, 2, 24
	bx := x + (bw - (3 * w + 2 * gap)) / 2
	by := y + 68
	if ui.button(c, 163, bx, by, w, h, "Bring it back") do return .Bring_Back
	if ui.button(c, 164, bx + w + gap, by, w, h, "Delete it") do return .Delete
	if ui.button(c, 165, bx + 2 * (w + gap), by, w, h, "Not now") do return .Later
	return .None
}

draw_quit_dialog :: proc(c: ^ui.Context) -> Quit_Choice {
	return draw_unsaved_dialog(c, "Save changes before closing?")
}

// The whole interface over the picture: the title bar, tool column, drawer, Things shelf and
// tray. `hint` is what the helper says. Returns the selection, which the shelf, the tools and
// the stamps can change.
// Where the keys box (F1) sits: at the top left of the picture.
keys_box_rect :: proc(w, h: int) -> ui.Rect {
	v := view_area(w, h)
	return {v.x + 8, v.y + 6, min(330, v.w - 16), min(327, v.h - 12)}
}

// The box open over the picture, the topmost when several are (the order they are drawn in);
// none is a zero rect.
open_box_rect :: proc(w, h: int) -> ui.Rect {
	if show_help do return keys_box_rect(w, h)
	if settings_page.open do return settings_page_rect(w, h)
	if check_box.open do return check_box_rect(w, h)
	if pictures_box.open do return pictures_box_rect(w, h)
	if flat_shown() do return flat_box(w, h)
	return {}
}

draw_panel :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, dirty: bool = false, hint: string = "", rendering: bool = false, game: Game_View_State = .Off) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y

	shown_node :: proc(s: ^scene.Scene, id: scene.Node_ID) -> ^scene.Node {
		n := scene.find_node(s, id)
		return nil if n != nil && n.hidden else n
	}
	n := shown_node(s, selected)
	editing := edit.on && edit.node == selected
	draw_top_bar(c, s, history, dirty, rendering, game, selected)
	modal_before := c.modal
	defer c.modal = modal_before
	if game == .Showing do c.modal = true   // editing waits while Game! shows the compiled level
	draw_tool_row(c, s, history, selected, editing)
	// The shelf and the tray can change the selection: the drawers below then show the new
	// thing, never the old one's values written onto it.
	selected = draw_shelf(c, s, history, selected)
	n = shown_node(s, selected)
	if drawer_open do draw_drawer(c)
	selected = draw_tray(c, s, history, selected, n, hint if hint != "" else tool_hint(s, n, editing), editing)
	n = shown_node(s, selected)
	if editing && drawer_open {
		if !edit_panel(c, s, history, X, W) do edit_leave()
		c.in_box = true
		if check_box.open do selected = draw_check_box(c, s, history, selected)   // Save OBJ can open it
		c.in_box = false
		panel_overlays(c)
		return selected
	}
	if lathe.on && panel_tab != panellayout.TAB_ADD do lathe_close()   // another tool leaves the lathe
	if build.on && panel_tab != build.tab do build_close()
	if library.on && panel_tab != library.tab do library_close()
	switch {
	case !drawer_open || editing:   // folded: the drawer's controls take no clicks and show no tips
	case library.on:
		selected = library_tab(c, s, history, selected)
	case build.on:
		selected = build_tab(c, s, history, selected)
	case panel_tab == panellayout.TAB_ADD && lathe.on:
		selected = lathe_tab(c, s, history, selected)
	case panel_tab == panellayout.TAB_ADD:
		selected = add_tab(c, s, history, selected, n)
	case panel_tab == panellayout.TAB_SHAPE && n != nil:
		selected = shape_tab(c, s, history, selected, n)
	case panel_tab == panellayout.TAB_SURFACE:
		selected = surface_tab(c, s, history, selected, look_node(s, selected))
	case panel_tab == panellayout.TAB_RIG:
		selected = rig_tab(c, s, history, selected, n)
	case panel_tab == panellayout.TAB_SKY:
		selected = sky_tab(c, s, history, selected, n)
	case panel_tab == panellayout.TAB_RENDER:
		selected = render_tab(c, s, history, selected, n)
	case panel_tab == panellayout.TAB_LEVEL:
		selected = level_tab(c, s, history, selected, n)
	case:
		ui.label(c, X, CY + 2, "Click a thing in the", true)
		ui.label(c, X, CY + 12, "picture or on the shelf", true)
	}
	// A box's own controls keep their tips while it is the topmost one (see open_box_rect).
	c.in_box = !show_help && !settings_page.open && !check_box.open && !pictures_box.open
	if flat_shown() do flat_editor(c, s, history, look_node(s, selected))   // elsewhere it waits, closed to the pointer
	c.in_box = !show_help && !settings_page.open && !check_box.open
	if pictures_box.open do draw_pictures_box(c, s, history)
	c.in_box = !show_help && !settings_page.open
	if check_box.open do selected = draw_check_box(c, s, history, selected)
	c.in_box = !show_help
	if settings_page.open do draw_settings_page(c)
	c.in_box = false
	if show_help {
		keys := [?]ui.Help_Pair{
			{"Tool", tool_hint(s, n, editing)},
			{"Drag", "empty space: turn the camera"},
			{"Wheel", "move in or out"},
			{"Click", "a shape: select it"},
			{"Drag", "a shape: slide it on the ground"},
			{"Shift+drag", "a shape: lift it up or down"},
			{"Right-drag", "anywhere in the view: turn the camera"},
			{"Middle-drag", "a shape: move it along one line"},
			{"Ctrl+drag", "a shape: move it in tidy steps"},
			{"Type a number", "while dragging: that exact distance"},
			{"R", "raytrace / back to viewport"},
			{"Tab", "a shape: edit its points, edges, faces"},
			{"F", "look at the selection"},
			{"Delete", "remove the selection"},
			{"Shift+click", "editing: add to the picks"},
			{"Shift+drag", "editing: pick all inside a box"},
			{"Double-click", "editing: pick an edge or face loop"},
			{"+ / =", "editing: grow the picks"},
			{"-", "editing: shrink the picks"},
			{"L", "editing: pick connected piece (Shift adds)"},
			{"X Y Z", "while moving parts: one axis only"},
			{"Ctrl+drag", "editing: move in tidy steps"},
			{"G", "editing: x-ray, see hidden parts"},
			{"Delete", "editing: remove the picks"},
			{"Ctrl+Z", "undo"},
			{"Ctrl+Y", "redo"},
			{"Ctrl+N", "new scene"},
			{"Ctrl+O", "open a scene"},
			{"Ctrl+S", "save the scene"},
			{"Ctrl+Shift+S", "save the scene as"},
			{"F12", "save a picture"},
			{"F3", "show how long the picture takes"},
			{"F1", "show or hide this help"},
			{"Esc", "close a list, leave editing, or deselect"},
			{"Ctrl+Q", "quit"},
		}
		v := view_area(c.w, c.h)
		k := keys_box_rect(c.w, c.h)
		c.in_box = true
		ui.help_panel(c, 95, k.x, k.y, k.w, k.h, "Help and keys", keys[:], &help_scroll)
		if ui.block_button(c, ID_HELP_CLOSE, {k.x+k.w-48,k.y+2,44,14}, "Close") do show_help = false
		c.in_box = false
	}
	// A text field that is no longer on show must not keep the keyboard.
	if !(panel_tab == panellayout.TAB_SHAPE && n != nil) {
		if c.focus_id == NAME_FIELD do c.focus_id = 0
		name_editing = false
	}
	if panel_tab != panellayout.TAB_RIG {
		if c.focus_id == RIG_NAME_FIELD do c.focus_id = 0
		rig_name_editing = false
	}
	// The edit panel's X/Y/Z fields (170-172) go when edit mode or its tab does; the Shape tab's own fields stay.
	if c.number_focus && c.focus_id >= 170 && c.focus_id <= 172 && (!edit.on || panel_tab != panellayout.TAB_SHAPE || n == nil) do ui.clear_number_focus(c)
	panel_overlays(c)   // open lists draw over everything else
	return selected
}

PALETTE :: [5]maths.Vec3{{0.85, 0.3, 0.25}, {0.25, 0.45, 0.85}, {0.9, 0.75, 0.2}, {0.3, 0.75, 0.4}, {0.7, 0.4, 0.8}}

// A small hollow square over a point in the scene: it marks the selected node.
draw_marker :: proc(screen: []u32, w, h: int, c: scene.Camera, at: maths.Vec3) {
	clip := scene.camera_proj(c, f32(w) / f32(h)) * scene.camera_view(c) * [4]f32{at.x, at.y, at.z, 1}
	if clip.w <= 0 do return   // behind the camera
	x := int((clip.x / clip.w * 0.5 + 0.5) * f32(w))
	y := int((0.5 - clip.y / clip.w * 0.5) * f32(h))
	R :: 5
	COLOR :: 0xFFE040
	ui.fill_rect(screen, w, h, x - R, y - R, 2 * R + 1, 1, COLOR)
	ui.fill_rect(screen, w, h, x - R, y + R, 2 * R + 1, 1, COLOR)
	ui.fill_rect(screen, w, h, x - R, y - R, 1, 2 * R + 1, COLOR)
	ui.fill_rect(screen, w, h, x + R, y - R, 1, 2 * R + 1, COLOR)
}

save_png :: proc(path: string, pixels: []u32, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 3, depth = 8}
	img.pixels = make([dynamic]byte, w * h * 3)
	defer delete(img.pixels)
	for p, i in pixels {
		img.pixels[i * 3 + 0] = u8(p >> 16)
		img.pixels[i * 3 + 1] = u8(p >> 8)
		img.pixels[i * 3 + 2] = u8(p)
	}
	return png.save_to_file(path, &img) == nil
}

main :: proc() {
	args := os.args[1:]
	if len(args) > 0 && args[0] == "pak" do os.exit(pakcli.run(args[1:]))

	shot, sheet, scene_path, save_path, import_path, script_path, level_game, level_out, game_dir: string
	use_trace := false
	with_json := false
	with_panel := false
	with_profile := false
	with_bench := false
	bench_runs, bench_seconds := 5, 30
	bench_scenes := make([dynamic]string, context.temp_allocator)
	shot_splash := false
	palette_given := false   // --palette wins over the settings file
	tab_asked := false       // a --tab choice opens the drawer even if it was folded
	w, h := FB_W, FB_H
	sheet_w, sheet_h := SHEET_W, SHEET_H
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--version":
			fmt.printf("odinray %s\n", ui.VERSION)
			return
		case "--help", "-h":
			fmt.print(USAGE)
			return
		case "--profile":
			with_profile = true
		case "--trace-bench":
			with_bench = true
		case "--runs", "--seconds":
			n, ok := strconv.parse_int(args[i + 1] if i + 1 < len(args) else "")
			if !ok || n < 1 || n > 1000 {
				fmt.eprintf("odinray: %s wants a number from 1 to 1000\n", args[i])
				os.exit(2)
			}
			if args[i] == "--runs" do bench_runs = n
			else do bench_seconds = n
			i += 1
		case "--trace":
			use_trace = true
		case "--draft":   // raytrace at half size: about four times faster, blockier
			quality = .Draft
		case "--fine":
			quality = .Fine
		case "--bake":
			level_bake = true
		case "--json":
			with_json = true
		case "--panel":
			with_panel = true
		case "--splash":   // with --shot: draw the startup splash
			shot_splash = true
		case "--palette":   // the panel look for this run
			if i + 1 >= len(args) || ui.palette_index(args[i + 1]) < 0 {
				fmt.eprintf("odinray: --palette needs a look name\n%s", USAGE)
				os.exit(2)
			}
			i += 1
			ui.set_palette(ui.palette_index(args[i]))
			palette_given = true
		case "--tab1":   // with --panel: show Surface's Material part
			panel_tab, surface_part, tab_asked = panellayout.TAB_SURFACE, .Material, true
		case "--tab3":   // with --panel: show the Light tab
			panel_tab, tab_asked = panellayout.TAB_SKY, true
		case "--keys":   // with --panel: show the F1 help
			show_help = true
		case "--tab2":   // with --panel: show the Add tab
			panel_tab, tab_asked = panellayout.TAB_ADD, true
		case "--tab4":   // with --panel: show Surface's Paint part
			panel_tab, surface_part, tab_asked = panellayout.TAB_SURFACE, .Paint, true
		case "--tab8":   // with --panel: show Surface's Picture part
			panel_tab, surface_part, tab_asked = panellayout.TAB_SURFACE, .Picture, true
		case "--tab9":   // with --panel: show the Render tab
			panel_tab, tab_asked = panellayout.TAB_RENDER, true
		case "--tab5":   // with --panel: show the Rig tab
			panel_tab, tab_asked = panellayout.TAB_RIG, true
		case "--tab6":   // with --panel: show the Level tab
			panel_tab, tab_asked = panellayout.TAB_LEVEL, true
		case "--tab7":   // with --panel: show the Shape tab
			panel_tab, tab_asked = panellayout.TAB_SHAPE, true
		case "--level":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a game name (q1, q2, q3, oa, boxer, ut99 or ut2004)\n%s", args[i], USAGE)
				os.exit(2)
			}
			level_game = args[i + 1]
			i += 1
			// OUT.bsp follows the game, so it is not taken for the scene when no scene is given.
			if next := i + 1; next < len(args) && !strings.has_prefix(args[next], "-") && !strings.has_suffix(strings.to_lower(args[next], context.temp_allocator), ".odinray") {
				level_out = args[next]
				i += 1
			}
		case "--quake", "--game-dir":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a folder\n%s", args[i], USAGE)
				os.exit(2)
			}
			game_dir = args[i + 1]
			if len(game_dir) >= len(game_buf) {
				fmt.eprintf("odinray: %s: path too long\n", game_dir)
				os.exit(2)
			}
			game_len = copy(game_buf[:], game_dir)
			i += 1
		case "--shot", "--sheet", "--size", "--save", "--import", "--do":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a value\n%s", args[i], USAGE)
				os.exit(2)
			}
			if args[i] == "--shot" {
				shot = args[i + 1]
			} else if args[i] == "--sheet" {
				sheet = args[i + 1]
			} else if args[i] == "--import" {
				import_path = args[i + 1]
			} else if args[i] == "--save" {
				save_path = args[i + 1]
			} else if args[i] == "--do" {
				script_path = args[i + 1]
			} else {
				parts := strings.split(args[i + 1], "x", context.temp_allocator)
				pw, okw := strconv.parse_int(parts[0])
				ph, okh := strconv.parse_int(parts[1] if len(parts) == 2 else "")
				if !okw || !okh || pw < 8 || ph < 8 || pw > 8192 || ph > 8192 {
					fmt.eprintf("odinray: --size wants WxH between 8 and 8192, e.g. 640x360\n")
					os.exit(2)
				}
				w, h = pw, ph
				sheet_w, sheet_h = pw, ph
			}
			i += 1
		case:
			if strings.has_prefix(args[i], "-") {
				fmt.eprintf("odinray: unknown option %s\n%s", args[i], USAGE)
				os.exit(2)
			}
			if with_bench {
				append(&bench_scenes, args[i])
			} else if scene_path == "" {
				scene_path = args[i]
			} else if level_game != "" && level_out == "" {
				level_out = args[i]
			} else {
				fmt.eprintf("odinray: too many arguments: %s\n%s", args[i], USAGE)
				os.exit(2)
			}
		}
	}

	if sheet != "" && (sheet_w < SHEET_MIN_W || sheet_h < SHEET_MIN_H) {
		fmt.eprintf("odinray: --sheet needs a --size of %dx%d or more\n", SHEET_MIN_W, SHEET_MIN_H)
		os.exit(2)
	}

	// where the games are, for the pictures and models a scene names in their files
	if path := sound.settings_path(); path != "" {
		settings := sound.load_settings(path)
		set_game_folders(&settings, string(game_buf[:game_len]))
		delete(path)
	} else do set_game_folders(&{}, string(game_buf[:game_len]))

	if with_bench do os.exit(0 if trace_bench(bench_scenes[:], w, h, quality, bench_runs, bench_seconds) else 1)

	s: scene.Scene
	start_notice: string   // what the scene file on the command line opened without
	start_notice_buf: [1024]u8
	if scene_path != "" {
		if len(scene_path) > len(path_buf) - len(".odinray") - 1 {
			fmt.eprintf("odinray: %s: path too long\n", scene_path)
			os.exit(2)
		}
		// The window opens what is good of a damaged file; a job run from a script stops at it.
		ok, message := scenefile.load(scene_path, &s, keep = shot == "" && sheet == "" && level_game == "" && save_path == "" && script_path == "")
		if !ok {
			fmt.eprintf("odinray: %s: %s\n", scene_path, message)
			os.exit(1)
		}
		if message != "" do start_notice = opened_notice(start_notice_buf[:], scene_path, message)
		path_len = copy(path_buf[:len(path_buf) - 8], scene_path)
		if message == "" do safe_len = copy(safe_buf[:], path_buf[:path_len])
		delete(message)
	} else {
		s = scene.default_scene()
	}
	defer scene.destroy(&s)
	if import_path != "" {
		import_len = copy(import_buf[:], import_path)   // the last import, as the Add tab shows it
		if scene_path == "" do clear_starter_scene(&s, nil)
		if node, message := import_model(&s, nil, import_path, game_dir); node == 0 {
			fmt.eprintf("odinray: %s: %s\n", import_path, message)
			os.exit(1)
		} else if message != "" {
			if with_json do fmt.eprintf("%s\n", message)
			else do fmt.printf("%s\n", message)
		}
	}
	looked_at: scene.Node_ID   // the thing its last view fits
	faulty := false   // what a script's check found decides the exit code, once everything is written
	if script_path != "" {
		done: bool
		if faulty, looked_at, done = do_script(&s, script_path, with_json, w, h); !done do os.exit(2)
	}
	if save_path != "" {
		saved_meshes := meshio.save_scene_meshes(&s, save_path)
		if !saved_meshes || !scenefile.save(save_path, &s) {
			fmt.eprintf("odinray: could not write %s\n", save_path)
			os.exit(1)
		}
	}
	if sheet != "" {
		pixels := make([]u32, sheet_w * sheet_h)
		defer delete(pixels)
		if !draw_sheet(&s, pixels, sheet_w, sheet_h, looked_at) {
			fmt.eprintf("odinray: --sheet: there is nothing to see\n")
			os.exit(1)
		}
		if !save_png(sheet, pixels, sheet_w, sheet_h) {
			fmt.eprintf("odinray: could not write %s\n", sheet)
			os.exit(1)
		}
	}
	if (save_path != "" || script_path != "" || sheet != "") && shot == "" && level_game == "" {
		if faulty do os.exit(1)
		return
	}
	defer if faulty do os.exit(1)
	if level_game != "" {
		keys := scene.LEVEL_GAME_KEYS
		if !slice.contains(keys[:], level_game) {
			fmt.eprintf("odinray: unknown level format %s (supported: q1, q2, q3, oa, boxer, ut99, ut2004)\n", level_game)
			os.exit(2)
		}
		if level_out == "" {
			fmt.eprintf("odinray: --level %s needs an output .bsp path\n%s", level_game, USAGE)
			os.exit(2)
		}
		ok, lmsg := export_scene_level(&s, level_game, level_out, game_dir, bake = level_bake || s.level.bake,
			samples = trace.BAKE_SAMPLES * 4 if level_bake && quality == .Fine else trace.BAKE_SAMPLES)
		if !ok {
			fmt.eprintf("odinray: level export: %s\n", lmsg)
			os.exit(1)
		}
		if lmsg != "" {
			fmt.printf("%s\n", lmsg)
			delete(lmsg)
		} else if level_game == "ut99" || level_game == "ut2004" {
			// an Unreal level is a .t3d and a .unr or .ut2 beside the name given, not a .bsp
			stem := unreal.level_base(level_out)
			fmt.printf("wrote %s.t3d and %s.%s\n", stem, stem, "unr" if level_game == "ut99" else "ut2")
		} else {
			fmt.printf("wrote %s\n", level_out)
		}
		return
	}
	view := raster.target_make(w, h)
	defer raster.target_destroy(&view)
	render := trace.make_renderer_quality(w, h, quality)
	render_quality := quality
	defer trace.destroy(&render)
	traced := make([]u32, w * h)
	defer delete(traced)

	if with_profile {
		fmt.print(profile_scene(&s, &view))
		return
	}
	if shot != "" {   // no window: the self-test and the examples use this
		if with_panel do s.camera.lens = view_lens(w, h)
		pixels := view.color
		if use_trace {
			for !trace.done(&render) {   // the workers do the tracing; this thread only waits
				if !trace.step(&render, &s) do time.sleep(time.Millisecond)
			}
			trace.resolve(&render, traced)
			pixels = traced
		} else {
			if s.render_mode == .Game do view.game_glass = game_glass_opacity(s.level.game)
			raster.draw(&view, &s)
		}
		if with_panel {   // the interface as it would look with the second node selected
			c := ui.Context{framebuffer = pixels, w = w, h = h, pointer = {x = -1, y = -1}}
			h: scene.History
			defer scene.history_destroy(&h)
			if !use_trace {
				raster.draw(&view, &s, 2)
				draw_name_tag(&c, &s, 2, &view)
			}
			draw_panel(&c, &s, &h, 2)
		}
		if shot_splash {
			c := ui.Context{framebuffer = pixels, w = w, h = h, pointer = {x = -1, y = -1}}
			ui.draw_splash(&c, 1, "Ready")
		}
		if !save_png(shot, pixels, w, h) {
			fmt.eprintf("odinray: could not write %s\n", shot)
			os.exit(1)
		}
		return
	}

	win, ok := platform.open("odinray", w * 2, h * 2, w, h)
	if !ok {
		fmt.eprintln("odinray: could not open a window")
		os.exit(1)
	}
	defer platform.close(&win)
	defer games.list_stop()   // keeps what a listing under way has found
	pictures_view = &view
	defer pictures_view = nil
	pictures_check_opened(&s)

	// The sounds setting and the audio device belong to the real window only, never to --shot
	// or the command-line paths above. A missing device fails quietly.
	audio_open := false
	if session_opens_audio(shot, level_game, save_path) {
		settings_path := sound.settings_path()
		if settings_path != "" {
			settings := sound.load_settings(settings_path)
			sound.set_enabled(settings.enabled)
			if !palette_given do ui.set_palette(ui.palette_index(sound.settings_palette(&settings)))
			// The game folder and engine chosen last time on this computer; --game-dir wins.
			if game_len == 0 {
				game_len = copy(game_buf[:len(game_buf) - 1], sound.settings_game_folder(&settings))
			}
			engine_len = copy(engine_buf[:len(engine_buf) - 1], sound.settings_engine(&settings))
			// The panels as they were folded last time (a --tab choice opens the drawer).
			drawer_open = !settings.drawer_folded || tab_asked
			tray_open, shelf_open = !settings.tray_folded, !settings.shelf_folded
			shelf_tree = settings.things_tree
			folds_settings_path = strings.clone(settings_path)
			look_for_games = true
			autosave_minutes = settings.autosave_minutes
			show_speed = settings.show_speed
			if quality == .Normal do quality = trace.Quality(settings.render_quality)   // --draft and --fine win
			render_size = Render_Size(settings.render_size)
			library_folder_bufs, library_folder_lens = settings.library_folders, settings.library_folder_lens
			for f in Export_Folder do export_folder_lens[f] = copy(export_folder_bufs[f][:], sound.settings_export_folder(&settings, int(f)))
		}
		delete(settings_path)
		audio_open = sound.open_device()
	}
	defer {
		if audio_open do sound.close_device()
	}

	rendering := false
	big: []u32          // a render bigger than the window, whole; traced holds it shrunk to fit
	defer delete(big)
	big_stale := false
	shots := 0
	drawn_edit: u64 = 0          // the edit_count the viewport picture was drawn from; 0 is "never"
	drawn_scene_number: u64 = game_scene_number
	status_at: time.Time         // zero, so the first frame writes the status
	status: string
	status_buf: [256]u8
	history: scene.History       // undo steps
	defer scene.history_destroy(&history)
	save_mark: unsaved.Mark
	defer unsaved.mark_destroy(&save_mark)
	unsaved.mark_clean(&s, &history, &save_mark)
	confirm_kind: Confirm_Kind = .None
	copies := autosave.start(strings.concatenate({filepath.dir(folds_settings_path), "/autosave"}, context.temp_allocator) if folds_settings_path != "" else "")
	copies.threaded = true
	defer autosave.destroy(&copies)
	defer autosave.forget(&copies)   // closed by the user, saved or let go: only a crash leaves a copy
	left: autosave.Left
	defer autosave.left_destroy(&left)
	if copies.dir != "" {
		found: bool
		if left, found = autosave.find_left(copies.dir); found do confirm_kind = .Recover
	}
	autosave_failed := false
	quit_after := false
	redraw_next := false
	quit_ctx := ui.Context{w = w, h = h}
	dialog_path_buf: [PATH_CAP + 1]u8   // one more than fits, so a longer path is seen and refused
	notice: string               // shown in the status line for a few seconds, e.g. after saving
	notice_buf: [1024]u8
	notice_until, logged_until: time.Time
	if start_notice != "" do notice, notice_until = start_notice, time.time_add(time.now(), 15 * time.Second)
	selected: scene.Node_ID      // 0 is nothing
	marker_watch: Marker_Watch   // the selected marker and where it was last checked
	panel := ui.Context{w = w, h = h}
	started := time.now()        // hover hints count from here
	panel_drag := false          // the current drag began on the panel
	last_x, last_y: f32          // where the pointer was last frame
	drawn_selected: scene.Node_ID   // the selection the viewport picture was drawn with
	drawn_hover: scene.Node_ID      // the thing ringed as under the pointer in that picture
	hover: scene.Node_ID            // what a click in the picture would pick now
	press_at: [2]f32                // where the last press in the picture was
	grabbing := false            // the left button went down on the selected node and is still down
	changed_glass := false       // the game look changed: the viewport is drawn again
	work_since: time.Time        // when the export or raytrace under way began; zero when idle
	grab_moved := false          // this grab has already made its undo step
	click_part: scene.Node_ID    // the part of the selected boolean that a click without a drag will select
	grab_y: f32                  // the height the node was grabbed at
	grab_offset: maths.Vec3            // from the grabbed point to the node's position
	hand: Hand_Drag              // the drag of a thing in the picture: its way, start and typed distance
	hand_on := false             // a thing is held with some mouse button; keys type its distance
	right_drag: Right_Drag       // a right-drag in the view turns the camera and never moves anything
	other_grab := 0              // the middle (2) button holds a thing
	other_moved := false         // that drag has made its undo step
	paint_press_consumed := false   // this drag began on the model in Paint mode: never orbit, select or grab
	rig_press_consumed := false     // this drag began on a joint, the model or armed Add bone
	sculpt_press_consumed := false  // this drag began on the terrain in sculpt mode: never orbit, select or grab
	rig_dragging := false           // a pose drag records changed bones sparsely from press to release
	rig_drag_bone := -1
	rig_drag_mesh: scene.Mesh_ID
	rig_pose_stroke: scene.Pose_Stroke
	rig_drag_moved := false
	rig_overlay_drawn := false
	far_drawn: u64   // the far version the view shows, by its number
	rig_bone_drawn := -1
	rig_weights_drawn := false
	rig_xray_drawn := false
	lathe_drawn := -1   // the lathe version whose preview is in the picture
	screen := make([]u32, w * h)
	defer delete(screen)
	defer suite_layers_clear()
	defer suite_close(&s, &history)
	defer nodes_close()
	defer pakdin_close()
	defer delete(rig_weight_hits)
	defer delete(sculpt_hits)
	defer raster.weight_brush_cache_destroy(&rig_weight_cache)
	defer edit_destroy()
	defer export_job_shutdown(&export_job)
	defer {
		export_job_shutdown(&game_job)
		scene.destroy(&game_snap)
		if game_temp_dir != "" {
			_ = os.remove_all(game_temp_dir)
			delete(game_temp_dir)
		}
	}
	game_drawn := false   // the picture shows the compiled level as it is now
	game_drawn_camera: scene.Camera
	// The splash, for a moment at start or until a click or Esc.
	splash_start := time.now()
	sound.play(.Splash)
	for {
		shown := f32(time.duration_seconds(time.since(splash_start)))
		if shown >= SPLASH_SECONDS do break
		raw := platform.poll(&win, typing = false)
		if raw.quit do return
		if splash_skipped(raw) do break
		sc := ui.Context{framebuffer = screen, w = w, h = h, pointer = {x = -1, y = -1}}
		ui.draw_splash(&sc, shown / SPLASH_SECONDS, "Starting")
		platform.present(&win, screen)
		platform.rest(16)
	}
	// The export worker finishes on its own thread, at any point in a frame: compare with the state
	// last handled, not with the start of this frame, or a quick failure goes unannounced.
	job_state_seen := export_job_current_state(&export_job)
	for {
		rig_weight_cache_ready := false   // each frame prepares the weight brush cache once
		export_job_poll(&export_job)
		export_job_poll(&game_job)
		poll_engine_process()
		raw := suite_poll(&win, &s, typing = panel.focus_id != 0 || hand_on || ui.color_picker_open(&panel))   // Esc shuts a colour picker
		if confirm_kind == .None && !raw.held && !raw.released && raw.other_held == 0 && raw.other_released == 0 && !hand_on {
			dirty := unsaved.is_dirty(&s, &history, &save_mark)
			switch autosave.tick(&copies, &s, &history, dirty, string(path_buf[:path_len]), autosave_minutes, time.now()) {
			case .Nothing:
			case .Written: autosave_failed = false
			case .Failed:
				if !autosave_failed {   // said once, not every few minutes
					notice = "could not keep a copy of your unsaved work: save it yourself"
					notice_until = time.time_add(time.now(), 15 * time.Second)
					status_at = {}
					sound.play(.Error)
				}
				autosave_failed = true
			}
		}
		force_changed := raw.exposed   // uncovered or resized: show the picture again
		quit_after = false
		prompt_canceled := false
		if raw.leave && panel.open_id != 0 {   // Esc closes an open list or menu and nothing more
			ui.menu_close(&panel)
			raw.leave = false
			force_changed = true
		}
		if confirm_kind != .None {
			if raw.leave || raw.escape {
				confirm_kind = .None
				force_changed = true
				prompt_canceled = true
				quit_ctx.active = 0
			}
		} else if raw.leave && tile_lay > 0 {
			tile_lay = 0   // Esc stops laying a tile flat
			force_changed = true
		} else if raw.quit {   // the window's close button or Ctrl+Q; Esc never quits
			if unsaved.is_dirty(&s, &history, &save_mark) {
				confirm_kind = .Quit
				force_changed = true
				panel.focus_id = 0
				name_editing = false
				quit_ctx.active = 0
			} else {
				break
			}
		}
		input := raw
		if want_render_toggle {   // the title bar's Render! button, as if R was pressed
			input.toggle_render = true
			want_render_toggle = false
		}
		if want_save_picture {   // the Render tab's Save picture, as F12
			input.save_png = true
			want_save_picture = false
		}
		if confirm_kind == .None {
			// Game!: R and Esc go back from the compiled level as Back does; Esc also stops a compile.
			if game_view.state == .Showing && (input.toggle_render || input.leave) {
				want_game_press = true
				input.toggle_render, input.leave = false, false
			} else if game_view.state == .Compiling && input.leave {
				want_game_press = true
				input.leave = false
			}
		}
		if game_view.state == .Showing {   // editing waits while the compiled level shows
			input.delete, input.undo, input.redo, input.edit_mode = false, false, false, false
			input.new_scene, input.open_scene, input.focus, input.xray = false, false, false, false
			input.rename, input.cut, input.copy, input.paste = false, false, false, false
			input.grow_pick, input.shrink_pick, input.connected_pick = false, false, false
		}
		if prompt_canceled {
			input.leave = false
			input.quit = false
			input.escape = false
		}
		if confirm_kind != .None {
			// Modal: the dialog owns the pointer; nothing behind it may act.
			input.quit = false
			input.leave = false
			input.edit_mode = false
			input.help = false
			input.delete = false
			input.undo = false
			input.redo = false
			input.new_scene = false
			input.open_scene = false
			input.save_scene = false
			input.save_scene_as = false
			input.save_png = false
			input.focus = false
			input.rename, input.cut, input.copy, input.paste = false, false, false, false
			input.xray = false
			input.grow_pick = false
			input.shrink_pick = false
			input.connected_pick = false
			input.toggle_render = false
			input.pressed = false
			input.double_click = false
			input.released = false
			input.held = false
			input.drag_x = 0
			input.drag_y = 0
			input.wheel = 0
			input.axis = 0
			input.shift = false
			input.ctrl = false
			input.text_len = 0
			input.backspace = false
			input.enter = false
			input.escape = false
		} else if input.leave && game_view.state == .Off {
			// Esc: leave editing, else close an open box, else let go of the selection
			switch {
			case check_box.open && !show_help && !settings_page.open: check_box = {}
			case pictures_box.open && !show_help && !settings_page.open: pictures_close()
			case edit.on:      edit_leave()
			case show_help:    show_help = false   // the topmost box first
			case settings_page.open: settings_page.open = false
			case flat_shown(): flat.open = false
			case selected != 0:
				selected = 0
				status_at = {}
			}
			force_changed = true
		}
		if input.edit_mode && !paint_active.on {
			if edit.on {
				edit_leave()
			} else if make_editable(&s, &history, selected) {
				edit_enter(&s, selected)
			}
		}
		if edit.on && edit.node != selected do edit_leave()   // another node was picked in the list
		// Animated models play at 10 frames a second. On the Rig tab a model with keys plays its
		// keys; its whole-mesh frames stay on the pose frame.
		if panel_tab == panellayout.TAB_RIG && playing {
			keyed: ^scene.Mesh
			if n := scene.find_node(&s, selected); n != nil && !edit.on && !rig_dragging {
				if ref, is_mesh := mesh_ref_of(n); is_mesh do keyed = scene.find_mesh(&s, ref.mesh)
			}
			if keyed == nil || scene.mesh_anim_frames(keyed^) <= 1 {
				playing = false
			} else if time.since(play_at) >= 100 * time.Millisecond {
				rig_frame = (rig_frame + 1) % scene.mesh_anim_frames(keyed^)
				scene.mesh_pose_at(keyed, f32(rig_frame))
				scene.touch(&s)
				play_at = time.now()
			}
		} else if n := scene.find_node(&s, selected); playing && panel_tab != panellayout.TAB_RIG && n != nil && !edit.on && time.since(play_at) >= 100 * time.Millisecond {
			if ref, is_mesh := mesh_ref_of(n); is_mesh {
				if m := scene.find_mesh(&s, ref.mesh); m != nil && len(m.frames) > 0 {
					scene.mesh_show_frame(&s, ref.mesh, (m.shown + 1) % (len(m.frames) + 1))
					play_at = time.now()
				}
			}
		} else if n == nil || edit.on || panel_tab == panellayout.TAB_RIG {
			playing = false
		}
		panel.text_input = {input.text[:input.text_len], input.backspace, input.enter, input.escape}
		changed := input.toggle_render || input.text_len > 0 || input.backspace || input.enter || input.escape || force_changed || redraw_next
		redraw_next = false
		if lens := view_lens(w, h); s.camera.lens != lens {   // a folded shelf or a new scene
			s.camera.lens = lens
			scene.touch(&s)
			changed = true
		}
		job_state_now := export_job_current_state(&export_job)
		if job_state_now != job_state_seen {
			job_state_seen = job_state_now
			changed = true
			redraw_next = true
			status_at = {}
			if job_state_now != .Running do pakdin_take_back()
			if sound_name, play := export_state_sound(job_state_now); play do sound.play(sound_name)
			// The drawer is too narrow for the reason: the status line shows it whole.
			if job_state_now == .Done {
				if message := export_job_message_copy(&export_job, notice_buf[:]); incomplete_level(message) {
					notice = message
					notice_until = time.time_add(time.now(), 12 * time.Second)
				}
			}
			if job_state_now == .Failed {
				notice = export_job_status_text(&export_job, notice_buf[:])
				notice_until = time.time_add(time.now(), 10 * time.Second)
			}
		}
		if export_job_running(&export_job) do changed = true
		if library_work(&s, busy = rendering || export_job_running(&export_job) || export_job_running(&game_job) || copies.job != nil) do changed = true

		if suite_frame(&s, &history, selected, free = confirm_kind == .None) do changed = true
		if made, did := nodes_frame(&s, &history, selected, free = confirm_kind == .None); did do selected, changed = made, true
		if raw.dropped && confirm_kind == .None {
			for path in win.dropped do if pakview.attached(path) && pakdin_show() {
				pakview.answer(&pakdin.view, .Open_Packages, {path})
			}
		}
		if made := pakdin_frame(&s, &history, free = confirm_kind == .None); made != 0 do selected, changed = made, true

		// Native dialog results are polled every frame; the borrowed path is copied out at once.
		dialog_kind, dialog_path, dialog_cancelled, dialog_ready := platform.poll_dialog_result()
		_ = dialog_kind
		if dialog_ready {
			dn := min(len(dialog_path), len(dialog_path_buf))
			for i in 0 ..< dn do dialog_path_buf[i] = dialog_path[i]
			req := dialog_pending
			dialog_pending = .None
			outcome_buf: [PATH_CAP]u8
			outcome := apply_file_dialog(req, string(dialog_path_buf[:dn]), dialog_cancelled, outcome_buf[:])
			if (outcome.kind == .Set_Game_Folder || outcome.kind == .Set_Core_Folder) && (req == .Game_File || req == .Core_File) && !pak.is_game(outcome.path) {
				outcome = {}
				changed, redraw_next = true, true
				notice = "Choose a finished Boxer game."
				notice_until = time.time_add(time.now(), 4 * time.Second)
			}
			switch outcome.kind {
			case .None, .Toggle_Sounds, .Next_Palette, .Open_Level:
			case .Path_Too_Long:
				pending_after_save = .None
				notice = fmt.bprintf(notice_buf[:], "path too long (over %d characters): pick a shorter one", PATH_CAP - len(".odinray") - 1)
				sound.play(.Error)
				notice_until = time.time_add(time.now(), 4 * time.Second)
				changed = true
				status_at = {}
			case .Cancelled:
				pending_after_save = .None
				notice = "canceled"
				if why := platform.dialog_failure(); why != "" {
					notice = fmt.bprintf(notice_buf[:], "could not open the file dialog: %s", why)
					sound.play(.Error)
				}
				notice_until = time.time_add(time.now(), 3 * time.Second)
				changed = true
				status_at = {}
			case .New_Scene:
				perform_new_scene(&s, &history, &save_mark, &selected)
				notice = "new scene"
				notice_until = time.time_add(time.now(), 3 * time.Second)
				changed = true
				redraw_next = true
				status_at = {}
			case .Load_Scene:
				if pakview.attached(outcome.path) {
					if pakdin_show() do pakview.answer(&pakdin.view, .Open_Packages, {outcome.path})
					break
				}
				ok, lmsg := perform_open_scene(&s, &history, &save_mark, &selected, outcome.path)
				if ok {
					notice = opened_notice(notice_buf[:], outcome.path, lmsg)
					if lmsg != "" do sound.play(.Error)
				} else {
					notice = fmt.bprintf(notice_buf[:], "could not open: %s", lmsg)
					sound.play(.Error)
				}
				notice_until = time.time_add(time.now(), (4 if ok && lmsg == "" else 15) * time.Second)
				if lmsg != "" do delete(lmsg)
				changed = true
				redraw_next = true
				status_at = {}
			case .Save_To:
				path_len = copy(path_buf[:len(path_buf) - 1], outcome.path)
				save_armed = false
				saved, message := try_save(&s, notice_buf[:])
				notice = message
				notice_until = time.time_add(time.now(), 4 * time.Second)
				if !saved do sound.play(.Error)
				if saved {
					unsaved.mark_clean(&s, &history, &save_mark)
					changed = true
					after := pending_after_save
					pending_after_save = .None
					switch after {
					case .None:
					case .Quit:
						quit_after = true
					case .New:
						perform_new_scene(&s, &history, &save_mark, &selected)
						notice = "new scene"
						redraw_next = true
					case .Level:
						opened: bool
						opened, notice = perform_open_level(&s, &history, &save_mark, &selected, notice_buf[:])
						if !opened do sound.play(.Error)
						redraw_next = true
					case .Open:
						if !request_file_dialog(.Open_Scene, "") {
							notice = fmt.bprintf(notice_buf[:], "could not open the file dialog")
							sound.play(.Error)
						}
					}
				}
				changed = true
				redraw_next = true
				status_at = {}
			case .Import_Model:
				import_len = min(len(outcome.path), len(import_buf))
				for i in 0 ..< import_len do import_buf[i] = outcome.path[i]
				ipath := string(import_buf[:import_len])
				if _, is_player := quake.player_files(ipath); is_player {
					node, message := quake.import_player(&s, &history, ipath)
					if node != 0 {
						selected = node
						sound.play(.Add)
						edit_message = fmt.bprintf(edit_message_buf[:], "imported whole player %s", ipath)
					} else {
						edit_message = fmt.bprintf(edit_message_buf[:], "could not import player %s: %s", ipath, message)
					}
				} else {
					node, message := import_model(&s, &history, ipath, string(game_buf[:game_len]))
					if node != 0 {
						selected = node
						sound.play(.Add)
						// Show any skipped items or missing previews.
						edit_message = fmt.bprintf(edit_message_buf[:], "%s", message) if message != "" else fmt.bprintf(edit_message_buf[:], "imported %s", ipath)
					} else {
						edit_message = fmt.bprintf(edit_message_buf[:], "could not import %s: %s", ipath, message)
					}
				}
				changed = true
				redraw_next = true
				status_at = {}
			case .Set_Game_Folder:
				game_len = min(len(outcome.path), len(game_buf) - 1)
				for i in 0 ..< game_len do game_buf[i] = outcome.path[i]
				if save_level_paths_setting(string(game_buf[:game_len]), string(engine_buf[:engine_len])) {
					notice = fmt.bprintf(notice_buf[:], "game folder: %s", outcome.path)
				} else {
					notice = fmt.bprintf(notice_buf[:], "game folder: %s (not remembered: could not save the settings file)", outcome.path)
				}
				notice_until = time.time_add(time.now(), 4 * time.Second)
				changed = true
				redraw_next = true
				status_at = {}
			case .Set_Core_Folder:
				kept := set_core_folder(core_asking, outcome.path)
				if why := games.trouble(core_asking); why != "" do notice = fmt.bprintf(notice_buf[:], "%s", why)
				else do notice = fmt.bprintf(notice_buf[:], "%s: %s%s", games.CORES[core_asking].name, outcome.path, "" if kept else " (not remembered: could not save the settings file)")
				notice_until = time.time_add(time.now(), 4 * time.Second)
				changed = true
				redraw_next = true
				status_at = {}
			case .Set_Export_Folder:
				if set_export_folder(export_folder_asking, outcome.path) {
					notice = fmt.bprintf(notice_buf[:], "exports go to %s", outcome.path)
				} else {
					notice = fmt.bprintf(notice_buf[:], "exports go to %s (not remembered: could not save the settings file)", outcome.path)
				}
				notice_until = time.time_add(time.now(), 4 * time.Second)
				changed = true
				redraw_next = true
				status_at = {}
			case .Add_Library_Folder:
				if ok, message := set_library_folder(outcome.path, library_asking); message == "" {
					edit_message = fmt.bprintf(edit_message_buf[:], "the library looks in %s too", outcome.path)
				} else {
					edit_message = fmt.bprintf(edit_message_buf[:], "%s", message)
					if !ok do sound.play(.Error)
				}
				changed = true
				redraw_next = true
			case .Set_Library_Source:
				library_relink(&s, outcome.path)
				changed = true
				redraw_next = true
			case .Set_Material_Picture:
				if n := look_node(&s, selected); n != nil {
					if ok, message := look_set_picture(&s, &history, n, outcome.path); ok {
						edit_message = fmt.bprintf(edit_message_buf[:], "%s shows %s now", n.name, outcome.path)
					} else {
						edit_message = fmt.bprintf(edit_message_buf[:], "could not use %s: %s", outcome.path, message)
					}
				}
				changed = true
				redraw_next = true
			case .Set_Sky_Picture:
				if ok, message := sky_set_picture(&s, &history, outcome.path); !ok {
					edit_message = fmt.bprintf(edit_message_buf[:], "could not use %s: %s", outcome.path, message)
				} else {
					edit_message = fmt.bprintf(edit_message_buf[:], "the sky shows %s now%s%s", filepath.base(outcome.path), "; " if message != "" else "", message)
				}
				changed = true
				redraw_next = true
			case .Set_Found_Picture:
				if found, message := pictures_find(&s, &history, pictures_box.pick, outcome.path); found > 0 {
					edit_message = fmt.bprintf(edit_message_buf[:], "%d picture%s found (Ctrl+Z puts it back)", found, "" if found == 1 else "s")
					pictures_pick(outcome.path)
				} else {
					edit_message = fmt.bprintf(edit_message_buf[:], "could not use %s: %s", outcome.path, message)
				}
				changed = true
				redraw_next = true
			case .Set_Tile_Sheet:
				mesh: scene.Mesh_ID
				if n := scene.find_node(&s, selected); n != nil {
					if ref, is_mesh := mesh_ref_of(n); is_mesh do mesh = ref.mesh
				}
				if ok, message := tiles_load_picture(&s, &history, mesh, outcome.path); ok {
					edit_message = fmt.bprintf(edit_message_buf[:], "tiles now come from %s", outcome.path)
				} else {
					edit_message = fmt.bprintf(edit_message_buf[:], "could not use %s: %s", outcome.path, message)
				}
				changed = true
				redraw_next = true
				status_at = {}
			case .Set_Engine_Path:
				engine_len = min(len(outcome.path), len(engine_buf) - 1)
				for i in 0 ..< engine_len do engine_buf[i] = outcome.path[i]
				if save_level_paths_setting(string(game_buf[:game_len]), string(engine_buf[:engine_len])) {
					level_play_status = fmt.bprintf(level_play_status_buf[:], "Engine: %s", outcome.path)
				} else {
					level_play_status = fmt.bprintf(level_play_status_buf[:], "Engine: %s (not remembered: could not save the settings file)", outcome.path)
				}
				changed = true
				redraw_next = true
				status_at = {}
			}
		}

		// File actions from the File menu or keyboard shortcuts (Ctrl+N/O/S/Shift+S).
		desired_action := want_file_action
		want_file_action = .None
		if desired_action == .None && confirm_kind == .None {
			if input.new_scene do desired_action = .New
			else if input.open_scene do desired_action = .Open
			else if input.save_scene do desired_action = .Save
			else if input.save_scene_as do desired_action = .Save_As
		}
		if desired_action == .Level do platform.raise(&win)   // it was asked for in the Pakdin window
		if desired_action != .None && confirm_kind == .None {
			plan_buf: [200]u8
			dirty_now := unsaved.is_dirty(&s, &history, &save_mark)
			plan := plan_file_action(desired_action, string(path_buf[:path_len]), dirty_now, plan_buf[:])
			if plan.needs_confirm {
				#partial switch desired_action {
				case .New:   confirm_kind = .New
				case .Level: confirm_kind = .Level
				case:        confirm_kind = .Open
				}
				panel.focus_id = 0
				name_editing = false
				quit_ctx.active = 0
				changed = true
			} else if plan.dialog != .None {
				if !request_file_dialog(plan.dialog, string(path_buf[:path_len])) {
					notice = "could not open the file dialog"
					notice_until = time.time_add(time.now(), 3 * time.Second)
					sound.play(.Error)
					changed = true
					status_at = {}
				}
			} else if plan.immediate.kind == .Open_Level {
				opened: bool
				opened, notice = perform_open_level(&s, &history, &save_mark, &selected, notice_buf[:])
				notice_until = time.time_add(time.now(), 8 * time.Second)
				if !opened do sound.play(.Error)
				changed = true
				redraw_next = true
				status_at = {}
			} else if plan.immediate.kind == .New_Scene {
				perform_new_scene(&s, &history, &save_mark, &selected)
				notice = "new scene"
				notice_until = time.time_add(time.now(), 3 * time.Second)
				changed = true
				redraw_next = true
				status_at = {}
			} else if plan.immediate.kind == .Save_To {
				saved, message := try_save(&s, notice_buf[:])
				notice = message
				notice_until = time.time_add(time.now(), 4 * time.Second)
				if !saved do sound.play(.Error)
				if saved {
					unsaved.mark_clean(&s, &history, &save_mark)
					changed = true
					after := pending_after_save
					pending_after_save = .None
					switch after {
					case .None:
					case .Quit:
						quit_after = true
					case .New:
						perform_new_scene(&s, &history, &save_mark, &selected)
						notice = "new scene"
						redraw_next = true
					case .Level:
						opened: bool
						opened, notice = perform_open_level(&s, &history, &save_mark, &selected, notice_buf[:])
						if !opened do sound.play(.Error)
						redraw_next = true
					case .Open:
						if !request_file_dialog(.Open_Scene, "") {
							notice = fmt.bprintf(notice_buf[:], "could not open the file dialog")
							sound.play(.Error)
						}
					}
				}
				changed = true
				status_at = {}
			} else if plan.immediate.kind == .Next_Palette {
				// The chosen look, kept in the settings file.
				pick := (ui.current_palette() + 1) % len(ui.PALETTE_KEYS)
				ui.set_palette(pick)
				settings_path := sound.settings_path()
				save_palette_setting(settings_path, ui.PALETTE_KEYS[pick])
				delete(settings_path)
				changed = true
				status_at = {}
			} else if plan.immediate.kind == .Toggle_Sounds {
				settings_path := sound.settings_path()
				enabled, _ := toggle_sounds_setting(settings_path)
				delete(settings_path)
				notice = "sounds on" if enabled else "sounds off"
				notice_until = time.time_add(time.now(), 3 * time.Second)
				changed = true
				status_at = {}
			}
		}

		if panel_tab == panellayout.TAB_RIG && !edit.on {
			if n := scene.find_node(&s, selected); n != nil && !n.hidden {
				if ref, is_mesh := mesh_ref_of(n); is_mesh {
					if m := scene.find_mesh(&s, ref.mesh); m != nil && m.shown != 0 {
						scene.mesh_show_frame(&s, ref.mesh, 0)
						changed = true
					}
				}
			}
		} else if panel_tab != panellayout.TAB_RIG {
			rig_add_armed = false
		}
		sync_rig_selection(&s, selected)
		sync_sculpt_selection(&s, selected)
		if input.toggle_render do rendering = !rendering
		if input.speed {
			set_show_speed(!show_speed)
			redraw_next = true
		}
		if input.help {
			show_help = !show_help
			changed = true
		}
		// Not mid-stroke: the stroke's before-values would no longer match what undo put back.
		stroking := sculpt_painting || rig_weight_painting || rig_dragging || paint_active.on || suite.step
		// Delete: as the drawer's Delete button (an item or pad takes its arrival along); in edit
		// mode the picks. Not mid-drag: the thing being moved must stay.
		if input.delete && !stroking && !input.held {
			if edit.on {
				edit_delete_picks(&s, &history)
			} else if selected != 0 {
				if scene.remove_node(&s, &history, selected) do sound.play(.Delete)
				selected = 0
			}
			ui.clear_number_focus(&panel)
			status_at = {}
		}
		// F2 and Ctrl+X/C/V: the shelf menu's Rename, Cut, Copy and Paste for the selection.
		if !edit.on && !stroking && !input.held && panel.focus_id == 0 {   // Ctrl+C in a name box is not a copy of things
			if input.rename do selected = thing_do(&panel, &s, &history, .Rename, selected)
			if input.cut do selected = thing_do(&panel, &s, &history, .Cut, selected)
			if input.copy do selected = thing_do(&panel, &s, &history, .Copy, selected)
			if input.paste do selected = thing_do(&panel, &s, &history, .Paste, selected)
			if input.rename || input.cut || input.copy || input.paste do changed = true
		}
		if input.undo && !stroking {
			if scene.undo(&s, &history) do sound.play(.Undo)
			ui.clear_number_focus(&panel)
			selected = scene.live_selection(&s, selected)
			status_at = {}
		}
		if want_export {
			replace := export_replace
			want_export, export_replace = false, false
			if export_job_running(&game_job) {
				notice = "Export waits for Game! to finish compiling"
				notice_until = time.time_add(time.now(), 3 * time.Second)
				sound.play(.Error)
			} else if !export_job_running(&export_job) {
				out_path, out_ok, out_why := level_output_path(&s)
				game := game_code_for_index(s.level.game)
				ask: bool
				if out_ok do ask, out_why = export_ready(out_path, game, replace)
				if !out_ok {
					notice = fmt.bprintf(notice_buf[:], "%s", out_why)
					notice_until = time.time_add(time.now(), 8 * time.Second)
					sound.play(.Error)
				} else if out_why != "" {
					notice = fmt.bprintf(notice_buf[:], "nothing is exported: %s", out_why)
					notice_until = time.time_add(time.now(), 8 * time.Second)
					sound.play(.Error)
				} else if ask {
					confirm_kind = .Replace
				} else if !export_job_start(&export_job, &s, game, out_path, string(game_buf[:game_len]), s.level.bake) {
					pakdin_take_back()
					notice = "an export is already running"
					notice_until = time.time_add(time.now(), 3 * time.Second)
					sound.play(.Error)
				} else {
					level_play_status = ""
					job_state_seen = .Running   // so a second quick failure is announced again
				}
				changed = true
				redraw_next = true
				status_at = {}
			}
		}
		if want_game_press && confirm_kind == .None {
			was := game_view.state
			if was == .Off && export_job_running(&export_job) {
				notice = "Game! waits for the export to finish"
				notice_until = time.time_add(time.now(), 3 * time.Second)
				sound.play(.Error)
			} else if game_view_press(&game_view, game_key(&history)) {
				rendering = false
				if edit.on do edit_leave()
				if message := game_compile_start(&s); message != "" {
					game_view_finish(&game_view, false, message, game_key(&history))
					notice = game_failure(message)
					notice_until = time.time_add(time.now(), 4 * time.Second)
					sound.play(.Error)
				}
			} else if was == .Compiling {
				export_job_request_cancel(&game_job)
			} else if game_view.state == .Showing {   // the snapshot still matched: shown at once
				rendering = false
				if edit.on do edit_leave()
			}
			game_drawn = false
			changed, redraw_next, status_at = true, true, {}
		}
		want_game_press = false   // a press under a dialog is dropped
		if game_view.state == .Compiling && export_job_current_state(&game_job) != .Running {
			state := export_job_current_state(&game_job)
			message_buf: [1024]u8
			path_buf: [PATH_CAP]u8
			message := export_job_message_copy(&game_job, message_buf[:])
			ok := state == .Done && !incomplete_level(message)
			if ok {
				if err := game_snapshot_load(&game_snap, &s, export_job_out_path_copy(&game_job, path_buf[:])); err != "" {
					ok = false
					message = fmt.bprintf(message_buf[:], "%s", err)
					delete(err)
				}
			}
			game_view_finish(&game_view, ok, message, game_key(&history))
			if game_view.state == .Showing do rendering = false
			if game_view.error_len > 0 {   // keep the full diagnostic in the log
				notice = game_failure(message)
				notice_until = time.time_add(time.now(), 4 * time.Second)
				sound.play(.Error)
			}
			game_drawn = false
			changed, redraw_next, status_at = true, true, {}
		}
		if game_view.state == .Showing {
			game_view_scene_changed(&game_view, game_key(&history))
			if game_view.state != .Showing do changed, redraw_next, status_at = true, true, {}
		}
		if game_view.state == .Compiling do changed = true   // the helper shows the compile's progress
		if want_export_cancel {
			want_export_cancel = false
			if export_job_running(&export_job) {
				export_job_request_cancel(&export_job)
				changed = true
				redraw_next = true
				status_at = {}
			}
		}
		if want_play {
			replace := export_replace
			want_play, export_replace = false, false
			if export_job_current_state(&export_job) == .Done {
				play_path_buf: [PATH_CAP]u8
				bsp_path := export_job_out_path_copy(&export_job, play_path_buf[:])
				if bsp_path != "" {
					game := game_code_for_index(s.level.game)
					custom := string(engine_buf[:engine_len])
					found := find_engine(game, custom)
					if found.source == .None {
						level_play_status = engine_missing_message(game, level_play_status_buf[:])
					} else {
						ok, msg, ask := launch_engine(&found, game, bsp_path, string(game_buf[:game_len]), level_play_status_buf[:], replace)
						if ask do confirm_kind = .Replace_Played
						level_play_status = msg
						notice = msg   // the status line is wide enough for the whole folder
						notice_until = time.time_add(time.now(), 8 * time.Second)
						if !ok && msg != "" do sound.play(.Error)
						if ok do changed = true
					}
				}
				status_at = {}
				redraw_next = true
				changed = true
			}
		}
		if input.redo && !stroking {
			if scene.redo(&s, &history) do sound.play(.Redo)
			ui.clear_number_focus(&panel)
			selected = scene.live_selection(&s, selected)
			status_at = {}
		}
		if input.focus do request_focus(&s, selected, w, h)
		if input.xray && edit.on {
			edit.xray = !edit.xray
			edit.changed = true
			status_at = {}
		}
		if input.grow_pick && edit.on {
			edit_grow(&s)
			status_at = {}
		}
		if input.shrink_pick && edit.on {
			edit_shrink(&s)
			status_at = {}
		}
		if input.connected_pick && edit.on {
			edit_connected(&s, int(input.mouse_x), int(input.mouse_y), w, h, input.shift || view_options.add)
			status_at = {}
		}
		if focus_anim.active {
			t := clamp(f32(time.duration_seconds(time.since(focus_anim.started))) / 0.3, 0, 1)
			ease := t * t * (3 - 2 * t)
			s.camera.target = focus_anim.from_target + (focus_anim.to_target - focus_anim.from_target) * ease
			s.camera.distance = focus_anim.from_distance + (focus_anim.to_distance - focus_anim.from_distance) * ease
			if t >= 1 do focus_anim.active = false
			scene.touch(&s)
			changed = true
		}

		// A press on a shape selects it and starts moving it; a press anywhere else orbits.
		over_panel := not_the_views(&panel, int(input.mouse_x), int(input.mouse_y), w, h)
		// Right-drag always turns the camera, in every mode and over any shape; it never selects or
		// moves anything. Do it before the ray so this frame's pick uses the new camera.
		if right_drag_step(&right_drag, &s, input, over_panel, confirm_kind != .None) do status_at = {}
		mouse_ray := scene.camera_ray(s.camera, input.mouse_x / f32(w), input.mouse_y / f32(h), f32(w) / f32(h))
		// While Game! shows, a press in the picture picks nothing; a drag still turns the camera.
		if game_view.state == .Showing && !over_panel do input.pressed, input.double_click = false, false
		paint_mode := paint_mode_on() || tiles_mode()   // a brush, or tiles
		rig_mode := panel_tab == panellayout.TAB_RIG && !edit.on
		sculpt_now := false
		if panel_tab == panellayout.TAB_SHAPE && !edit.on && sculpt_mode {
			_, sculpt_now = visible_heightfield(&s, selected)
		}
		if input.pressed && edit.on do edit_commit_number(&panel, &s, &history)
		if input.pressed && !over_panel && edit.on {
			edit_press(&s, int(input.mouse_x), int(input.mouse_y), w, h, input.shift || view_options.add, mouse_ray, input.double_click)
		} else if input.pressed && !over_panel && paint_mode {
			// Paint mode: a press on the selected model starts a stroke; a press anywhere else
			// orbits.  It never selects, grabs or edits a shape.
			grabbing = false
			click_part = 0
			if n := scene.find_node(&s, selected); n != nil && !n.hidden && tiles_mode() {
				// Tiles: a press on a face of the model puts the picked tile on it; while laying flat,
				// it is one of the three points instead.
				if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(&s, ref.mesh) != nil && tile_lay > 0 {
					if id, _, point := trace.pick_part(&s, mouse_ray, &render); id == n.id {
						paint_press_consumed = true
						tiles_lay_click(&s, &history, n, ref.mesh, point)
						status_at = {}
						changed = true
					}
				} else if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(&s, ref.mesh) != nil {
					if face := raster.pick_mesh_face(&s, n, int(input.mouse_x), int(input.mouse_y), w, h); face >= 0 {
						paint_press_consumed = true
						tile_sweeping = tiles_put(&s, &history, ref.mesh, face, merge = false)
						if tile_sweeping do sound.play(.Add)
						changed = true
					}
				}
			} else if n != nil && !n.hidden && paint_kind == .Colours {
				// Colours: a press on the model starts a stroke of the corner-colour brush.
				if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(&s, ref.mesh) != nil {
					if id, _, point := trace.pick_part(&s, mouse_ray, &render); id == n.id {
						paint_press_consumed = true
						colour_dab(&s, n, ref.mesh, point, colour_radius(&s, point, w, h))
						if !colour_stroke.on do colour_stroke = {on = true, mesh = ref.mesh, before = scene.mesh_edit_begin(&s, ref.mesh)}
						changed = true
					}
				}
			} else if n != nil && !n.hidden {
				if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(&s, ref.mesh) != nil {
					uv, group, hit := raster.pick_mesh_uv(&s, n, int(input.mouse_x), int(input.mouse_y), w, h)
					if hit {
						paint_press_consumed = true
						active, message := paint_press(&s, &history, n, ref.mesh, group)
						if !active.on {
							edit_message = fmt.bprintf(edit_message_buf[:], "%s", message)
						} else {
							// Preparing may have unwrapped the mesh: pick the texture position again.
							uv_now := uv
							radius := paint_fallback(active)
							if n2 := scene.find_node(&s, selected); n2 != nil {
								if uv2, _, hit2 := raster.pick_mesh_uv(&s, n2, int(input.mouse_x), int(input.mouse_y), w, h); hit2 do uv_now = uv2
								if uv_r, _, radius_r, hit_r := raster.pick_mesh_uv_radius(&s, n2, int(input.mouse_x), int(input.mouse_y), w, h, int(math.round(paint_size / 2)), radius); hit_r {
									uv_now = uv_r
									radius = radius_r
								}
							}
							paint_dab(active, uv_now, radius)
							paint_active = active
							paint_active.last_pointer = {input.mouse_x, input.mouse_y}
							paint_active.last_uv = uv_now
							status_at = {}
						}
					}
				}
			}
		} else if input.pressed && !over_panel && rig_mode {
			// Rig mode: Weights paints the selected bone's weights first; otherwise an armed
			// Add bone places a joint, a joint pick selects the bone, and a drag on the selected
			// model poses it. Shape selection and dragging are off.
			grabbing = false
			click_part = 0
			if n := scene.find_node(&s, selected); n != nil && !n.hidden {
				if ref, is_mesh := mesh_ref_of(n); is_mesh {
					if m := scene.find_mesh(&s, ref.mesh); m != nil {
						if rig_weights_on {
							if rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) {
								if !rig_weight_cache_ready {
									_ = raster.weight_brush_prepare(&rig_weight_cache, &s, n, w, h)
									rig_weight_cache_ready = true
								}
								clear(&rig_weight_hits)
								if raster.weight_brush_hits_cached(&rig_weight_cache, &s, n,
									int(input.mouse_x), int(input.mouse_y), w, h,
									rig_weight_size, rig_weight_softness, rig_xray, view.depth,
									&rig_weight_hits) && len(rig_weight_hits) > 0 {
									rig_press_consumed = true
									if stroke, ok := scene.weight_stroke_begin(&s, ref.mesh, rig_selected_bone); ok {
										rig_weight_stroke = stroke
										if scene.weight_stroke_stamp(&s, &rig_weight_stroke,
											rig_weight_mode, rig_weight_hits[:], rig_weight_strength) {
											changed = true
										}
										rig_weight_painting = true
										rig_weight_last = {input.mouse_x, input.mouse_y}
										status_at = {}
									}
								}
							}
						} else if rig_add_armed {
							rig_press_consumed = true
							if local, ok := raster.pick_mesh_inside(&s, n, int(input.mouse_x), int(input.mouse_y), w, h); ok {
								parent := -1
								if rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) do parent = rig_selected_bone
								if made := scene.mesh_add_bone(&s, &history, ref.mesh, parent, local); made >= 0 {
									rig_selected_bone = made
									rig_add_armed = false
								}
							}
							status_at = {}
						} else if hit := raster.pick_rig_joint(&s, n, int(input.mouse_x), int(input.mouse_y), w, h); hit >= 0 {
							rig_selected_bone = hit
							rig_press_consumed = true
							// A click on a dot selects it; dragging from the dot turns or moves it.
							if stroke, ok := scene.pose_stroke_begin(&s, ref.mesh); ok {
								rig_pose_stroke = stroke
								rig_dragging = true
								rig_drag_bone = hit
								rig_drag_mesh = ref.mesh
								rig_drag_moved = false
							}
							status_at = {}
						} else if rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) {
							if _, _, hit_model := raster.pick_mesh_uv(&s, n, int(input.mouse_x), int(input.mouse_y), w, h); hit_model {
								if stroke, ok := scene.pose_stroke_begin(&s, ref.mesh); ok {
									rig_pose_stroke = stroke
									rig_dragging = true
									rig_drag_bone = rig_selected_bone
									rig_drag_mesh = ref.mesh
									rig_drag_moved = false
								}
								rig_press_consumed = true
								status_at = {}
							}
						}
					}
				}
			}
		} else if input.pressed && !over_panel && sculpt_now {
			// Sculpt mode: a press on the terrain starts a stroke; a miss stays free so an empty
			// drag orbits. Shape selection, grabbing and moving are off while sculpting.
			grabbing = false
			click_part = 0
			if n, is_hf := visible_heightfield(&s, selected); is_hf {
				if _, height01, pick_ok := raster.terrain_pick(&s, n, int(input.mouse_x), int(input.mouse_y), w, h); pick_ok {
					clear(&sculpt_hits)
					if raster.terrain_brush_hits(&s, n, int(input.mouse_x), int(input.mouse_y), w, h,
						sculpt_size, sculpt_softness, &sculpt_hits) && len(sculpt_hits) > 0 {
						if stroke, begin_ok := scene.terrain_sculpt_begin(&s, selected); begin_ok {
							sculpt_stroke = stroke
							sculpt_flatten = height01
							// A press alone drags no distance; the first movement stamps the stroke.
							sculpt_painting = true
							sculpt_last = {input.mouse_x, input.mouse_y}
							sculpt_press_consumed = true
							status_at = {}
						}
					}
				}
			}
		} else if input.pressed && !over_panel && !sculpt_now {
			press_at = {input.mouse_x, input.mouse_y}
			id, part, point := trace.pick_part(&s, mouse_ray, &render)
			// A click (not a drag) on a boolean that is already selected goes on to the part under the pointer.
			click_part = part if id == selected && part != id else 0
			if id != selected {
				selected = id
				status_at = {}
			}
			grabbing = id != 0
			if grabbing {
				grab_y = point.y
				grab_offset = scene.find_node(&s, id).xform.position - point
				grab_moved = false
				way, _ := hand_way_for(.Left, input.shift)
				hand = Hand_Drag{way = way, start = scene.find_node(&s, id).xform.position, grab = point}
			}
		}
		// Paint, Rig and Sculpt keep a press on their own model; a press on anything else picks
		// it, so a different thing can be chosen without going to the shelf. Empty space keeps
		// the selection, since dragging there turns the view.
		if input.pressed && !over_panel && !edit.on && (paint_mode || rig_mode || sculpt_now) &&
		   !paint_press_consumed && !rig_press_consumed && !sculpt_press_consumed && !paint_active.on {
			if id, _, _ := trace.pick_part(&s, mouse_ray, &render); id != 0 && id != selected {
				selected = id
				status_at = {}
			}
		}
		if colour_stroke.on {
			// The colour brush: dabs along the drag; letting go makes the stroke one undo step.
			if !input.held || !paint_mode || tiles_mode() || paint_kind != .Colours {
				colour_stroke_end(&s, &history)
				changed = true
			} else if (input.drag_x != 0 || input.drag_y != 0) && !over_panel {
				if n := scene.find_node(&s, selected); n != nil {
					if ref, is_mesh := mesh_ref_of(n); is_mesh && ref.mesh == colour_stroke.mesh {
						if id, _, point := trace.pick_part(&s, mouse_ray, &render); id == n.id {
							if colour_dab(&s, n, ref.mesh, point, colour_radius(&s, point, w, h)) do changed = true
						}
					}
				}
			}
		}
		if tile_sweeping {
			// Still held after tiling a face: faces the pointer moves onto get the tile too, in the same step.
			if !input.held || !tiles_mode() {
				tile_sweeping = false
			} else if (input.drag_x != 0 || input.drag_y != 0) && !over_panel {
				if n := scene.find_node(&s, selected); n != nil {
					if ref, is_mesh := mesh_ref_of(n); is_mesh && ref.mesh == tile_last_mesh {
						face := raster.pick_mesh_face(&s, n, int(input.mouse_x), int(input.mouse_y), w, h)
						already := false
						for f in tile_last do if f == face do already = true
						if face >= 0 && !already && tiles_put(&s, &history, ref.mesh, face, merge = true) do changed = true
					}
				}
			}
		}
		if paint_active.on {
			if input.released || (!input.held && !input.pressed) {
				paint_release(&s, &history, paint_active)
				paint_active = {}
				status_at = {}
			} else if input.held && !over_panel {
				moved_pointer := input.mouse_x != paint_active.last_pointer.x || input.mouse_y != paint_active.last_pointer.y
				if moved_pointer {
					if n := scene.find_node(&s, selected); n != nil {
						if ref, is_mesh := mesh_ref_of(n); is_mesh && ref.mesh == paint_active.mesh {
							// Stamp every few pixels along the pointer's path, so a quick drag paints a line, not dots.
							from := paint_active.last_pointer
							to := [2]f32{input.mouse_x, input.mouse_y}
							steps := clamp(int(math.ceil(linalg.length(to - from) / 3)), 1, 64)
							fallback := paint_fallback(paint_active)
							for k in 1 ..= steps {
								at := from + (to - from) * (f32(k) / f32(steps))
								if uv, _, radius, hit := raster.pick_mesh_uv_radius(&s, n, int(at.x), int(at.y), w, h, int(math.round(paint_size / 2)), fallback); hit {
									paint_dab(paint_active, uv, radius)
									paint_active.last_uv = uv
								}
							}
						}
					}
					paint_active.last_pointer = {input.mouse_x, input.mouse_y}
				}
			}
		}
		if rig_weight_painting {
			if input.released || (!input.held && !input.pressed) || !rig_mode || !rig_weights_on {
				_ = scene.weight_stroke_end(&s, &history, &rig_weight_stroke)
				rig_weight_painting = false
				clear(&rig_weight_hits)
				changed = true
				status_at = {}
			} else if input.held && !over_panel {
				moved_pointer := input.mouse_x != rig_weight_last.x || input.mouse_y != rig_weight_last.y
				if moved_pointer {
					if n := scene.find_node(&s, selected); n != nil && !n.hidden {
						if ref, is_mesh := mesh_ref_of(n); is_mesh && ref.mesh == rig_mesh_for {
							if m := scene.find_mesh(&s, ref.mesh); m != nil &&
							   rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) {
								if !rig_weight_cache_ready {
									_ = raster.weight_brush_prepare(&rig_weight_cache, &s, n, w, h)
									rig_weight_cache_ready = true
								}
								// Stamp every few pixels along the pointer's path, so a quick drag paints a line.
								from := rig_weight_last
								to := [2]f32{input.mouse_x, input.mouse_y}
								steps := clamp(int(math.ceil(linalg.length(to - from) / 3)), 1, 64)
								for k in 1 ..= steps {
									at := from + (to - from) * (f32(k) / f32(steps))
									clear(&rig_weight_hits)
									if raster.weight_brush_hits_cached(&rig_weight_cache, &s, n,
										int(at.x), int(at.y), w, h,
										rig_weight_size, rig_weight_softness, rig_xray, view.depth,
										&rig_weight_hits) && len(rig_weight_hits) > 0 {
										if scene.weight_stroke_stamp(&s, &rig_weight_stroke,
											rig_weight_mode, rig_weight_hits[:], rig_weight_strength) {
											changed = true
										}
									}
								}
							}
						}
					}
					rig_weight_last = {input.mouse_x, input.mouse_y}
					changed = true
					status_at = {}
				}
			}
		}
		if sculpt_painting {
			if input.released || (!input.held && !input.pressed) || !sculpt_mode || panel_tab != panellayout.TAB_SHAPE || edit.on {
				_ = scene.terrain_sculpt_end(&s, &history, &sculpt_stroke)
				sculpt_painting = false
				sculpt_last = {}
				clear(&sculpt_hits)
				changed = true
				status_at = {}
			} else if input.held && !over_panel {
				moved_pointer := input.mouse_x != sculpt_last.x || input.mouse_y != sculpt_last.y
				if moved_pointer {
					if n, is_hf := visible_heightfield(&s, selected); is_hf {
						// Stamp every few pixels along the pointer's path, so a quick drag makes a line.
						from := sculpt_last
						to := [2]f32{input.mouse_x, input.mouse_y}
						travel := linalg.length(to - from)
						steps := clamp(int(math.ceil(travel / 3)), 1, 64)
						step_distance := travel / f32(steps)
						for k in 1 ..= steps {
							at := from + (to - from) * (f32(k) / f32(steps))
							clear(&sculpt_hits)
							if raster.terrain_brush_hits(&s, n, int(at.x), int(at.y), w, h,
								sculpt_size, sculpt_softness, &sculpt_hits) && len(sculpt_hits) > 0 {
								if scene.terrain_sculpt_stamp(&s, &sculpt_stroke, sculpt_brush,
									sculpt_hits[:], sculpt_strength, sculpt_flatten, step_distance) {
									changed = true
								}
							}
						}
						status_at = {}
					}
					sculpt_last = {input.mouse_x, input.mouse_y}
				}
			}
		}
		if input.pressed do panel_drag = over_panel   // a drag that starts on the panel stays the panel's
		if input.released && click_part != 0 && !paint_mode {
			if !grab_moved && !over_panel {
				selected = click_part
				status_at = {}
			}
			click_part = 0
		}
		if !input.held && edit.on && edit.grabbing && edit.moved && edit.kind == .Face {
			// A pull of faces straight after Extrude: Again will push that much further too.
			if n, m := edit_target(&s); m != nil do face_last_pulled(m, edit.selected[:], to_local_offset(n, edit.move))
		}
		if input.again && edit.on {
			if n, m := edit_target(&s); m != nil do edit_again(&s, &history, m, n)
		}
		if !input.held do grabbing, edit.grabbing = false, false
		if paint_mode || rig_mode || sculpt_now do grabbing = false
		if edit.boxing && !input.held && confirm_kind == .None do edit_box_finish(&s, &view)   // the depth it checks is the last viewport picture
		dragged := input.drag_x != 0 || input.drag_y != 0
		// The hand: while a thing is held, typed digits set the distance, Esc forgets them; middle
		// drags a thing along a line, Shift+left lifts it, and right-drag always turns the camera
		// (see hand.odin).
		hand_keys := false
		if hand_on && (input.text_len > 0 || input.backspace || input.escape) {
			if input.escape do hand.typed_len = 0
			else do hand_type(&hand, input.text[:input.text_len], input.backspace)
			hand_keys = true
		}
		hand_free := !over_panel && !edit.on && !paint_mode && !rig_mode && !sculpt_now && !rendering && game_view.state == .Off && confirm_kind == .None
		if input.other_pressed != 0 && other_grab == 0 && !grabbing && hand_free {
			way, way_ok := hand_way_for(.Middle, input.shift)
			if way_ok && input.other_pressed == 2 {
				if id, _, point := trace.pick_part(&s, mouse_ray, &render); id != 0 {
					if id != selected do status_at = {}
					selected = id
					other_grab = 2
					other_moved = false
					hand = Hand_Drag{way = way, start = scene.find_node(&s, id).xform.position, grab = point}
				}
			}
		}
		if other_grab != 0 {
			n := scene.find_node(&s, selected)
			if input.other_held != other_grab || n == nil || edit.on {
				other_grab = 0
			} else {
				// Every frame: a still pointer with a typed distance places it too. No change, no edit.
				_ = hand_move_node(&s, &history, selected, &hand, mouse_ray, hand_snap_step(&s, n) if input.ctrl || view_options.snap else 0, &other_moved)
			}
		}
		hand_was := hand_on
		hand_on = (grabbing && input.held) || other_grab != 0
		if hand_on != hand_was do status_at = {}
		if edit.grabbing && input.axis != 0 {   // X, Y or Z during a drag: along that axis only; again: free
			edit.axis = 0 if edit.axis == input.axis else input.axis
			status_at = {}
		}
		if edit.boxing && dragged {
			edit.box_b = {int(input.mouse_x), int(input.mouse_y)}
			edit.changed = true
		} else if edit.grabbing && dragged {
			edit_drag(&s, &history, mouse_ray, input.ctrl || view_options.snap)
		} else if rig_dragging && dragged && confirm_kind == .None {
			// Pose drag: record each changed bone's original pose for one sparse undo step.
			if m := scene.find_mesh(&s, rig_drag_mesh); m != nil && rig_drag_bone >= 0 && rig_drag_bone < len(m.bones) {
				if n := scene.find_node(&s, selected); n != nil {
					xf := scene.node_world_xform(&s, n)
					inv_q := quaternion(w = xf.rotation.w, x = -xf.rotation.x, y = -xf.rotation.y, z = -xf.rotation.z)
					inv_scale: maths.Vec3 = {1, 1, 1}
					if math.abs(xf.scale.x) > 1e-8 do inv_scale.x = 1 / xf.scale.x
					if math.abs(xf.scale.y) > 1e-8 do inv_scale.y = 1 / xf.scale.y
					if math.abs(xf.scale.z) > 1e-8 do inv_scale.z = 1 / xf.scale.z
					moved := false
					eye := scene.camera_eye(s.camera)
					view_dir := maths.normalize(s.camera.target - eye)
					if input.shift && m.bones[rig_drag_bone].parent < 0 {
						right := maths.normalize(maths.cross(view_dir, maths.Vec3{0, 1, 0}))
						up := maths.cross(right, view_dir)
						_, _, _, _, tan_half := scene.camera_basis(s.camera, f32(w) / f32(h))
						per_px := 2 * tan_half * s.camera.distance / f32(h)
						world_delta := right * (input.drag_x * per_px) - up * (input.drag_y * per_px)
						local_delta := linalg.quaternion_mul_vector3(inv_q, world_delta) * inv_scale
						_ = scene.pose_stroke_record(&s, &rig_pose_stroke, rig_drag_bone)
						if scene.pose_move_root(m, rig_drag_bone, local_delta) do moved = true
					} else if !input.shift && scene.bone_is_ik_end(m^, rig_drag_bone) && (input.drag_x != 0 || input.drag_y != 0) {
						// A hand or foot: pull it with the pointer; the two bones above it follow (IK).
						right := maths.normalize(maths.cross(view_dir, maths.Vec3{0, 1, 0}))
						up := maths.cross(right, view_dir)
						_, _, _, _, tan_half := scene.camera_basis(s.camera, f32(w) / f32(h))
						per_px := 2 * tan_half * s.camera.distance / f32(h)
						world_delta := right * (input.drag_x * per_px) - up * (input.drag_y * per_px)
						local_delta := linalg.quaternion_mul_vector3(inv_q, world_delta) * inv_scale
						mid := m.bones[rig_drag_bone].parent
						_ = scene.pose_stroke_record(&s, &rig_pose_stroke, mid)
						_ = scene.pose_stroke_record(&s, &rig_pose_stroke, m.bones[mid].parent)
						target := scene.bone_posed_world(m^)[rig_drag_bone][3].xyz + local_delta
						if scene.ik_two_bone(m, rig_drag_bone, target) do moved = true
					} else if input.drag_x != 0 || input.drag_y != 0 {
						axis_local := linalg.quaternion_mul_vector3(inv_q, view_dir)
						if al := maths.length(axis_local); al > 1e-8 do axis_local /= al
						_ = scene.pose_stroke_record(&s, &rig_pose_stroke, rig_drag_bone)
						if scene.pose_turn_bone(m, rig_drag_bone, axis_local, f32(input.drag_x - input.drag_y) * 0.01) do moved = true
					}
					if moved {
						scene.touch(&s)
						changed = true
						rig_drag_moved = true
						status_at = {}
					}
				}
			}
		} else if grabbing && (dragged || hand_keys) && !paint_mode && (grab_moved || hand.typed_len > 0 || linalg.length([2]f32{input.mouse_x, input.mouse_y} - press_at) >= GRAB_SLOP) {
			// The point that was grabbed stays under the pointer, sliding at the height it was grabbed.
			// A press that wobbles less than GRAB_SLOP pixels is a click: it selects and moves nothing.
			// Ctrl snaps the move; a typed number sets its length (see hand.odin).
			if n := scene.find_node(&s, selected); n != nil {
				_ = hand_move_node(&s, &history, selected, &hand, mouse_ray, hand_snap_step(&s, n) if input.ctrl || view_options.snap else 0, &grab_moved)
			}
		} else if dragged && !grabbing && !edit.grabbing && !edit.boxing && !panel_drag &&
			!paint_active.on && !paint_press_consumed && !rig_press_consumed && !rig_dragging &&
			!rig_weight_painting && !sculpt_press_consumed && !sculpt_painting {
			scene.orbit(&s, -input.drag_x * 0.016, input.drag_y * 0.016, 1)
		}
		if rig_dragging && (!rig_mode || input.released || !input.held) {
			if rig_drag_moved {
				_ = scene.pose_stroke_end(&s, &history, &rig_pose_stroke)
			} else {
				scene.pose_stroke_cancel(&s, &rig_pose_stroke)
			}
			rig_pose_stroke = {}
			rig_dragging = false
			rig_drag_moved = false
			rig_drag_bone = -1
			rig_drag_mesh = 0
			changed = true
			status_at = {}
		}
		if input.released {
			paint_press_consumed = false
			rig_press_consumed = false
			sculpt_press_consumed = false
		}
		if input.wheel != 0 && !over_panel do scene.orbit(&s, 0, 0, 1 - input.wheel * 0.1)
		if marker_watch_frame(&s, selected, &marker_watch, &notice, notice_buf[:], &notice_until, &status_at) do changed = true

		// New and Open replace the whole scene: drop the old renderer snapshot and viewport caches.
		if drawn_scene_number != game_scene_number {
			drawn_scene_number = game_scene_number
			trace.destroy(&render)
			render = trace.make_renderer_quality(w, h, quality)
			render_quality = quality
			raster.target_destroy(&view)
			view = raster.target_make(w, h)
			drawn_edit = 0
			drawn_selected = 0
			drawn_hover = 0
			changed_glass = true
			game_drawn = false
			changed = true
			redraw_next = true
		}

		// The thing under the pointer gets a thin ring, so you can see what a click would pick.
		hover = 0
		if carried, _ := look_carried(); carried && !over_panel && !rendering && game_view.state != .Showing {
			hover = drop_target(&s, &view, int(input.mouse_x), int(input.mouse_y))   // what would take a dragged material or picture
		} else if !rendering && game_view.state != .Showing && !edit.on && !input.held && confirm_kind == .None && !over_panel {
			hover = hover_target(&s, &view, int(input.mouse_x), int(input.mouse_y))
		}
		pixels := view.color
		// A new preset or picture size means a new renderer; the picture starts again. The big
		// buffers live only while a bigger render shows.
		want_w, want_h := w, h
		if rendering && game_view.state != .Showing do want_w, want_h = render_size_pixels(render_size, w, h)
		if render_quality != quality || render.out_w != want_w || render.out_h != want_h {
			trace.destroy(&render)
			render = trace.make_renderer_quality(want_w, want_h, quality)
			render_quality = quality
			delete(big)
			big = nil
			if want_w != w || want_h != h do big = make([]u32, want_w * want_h)
			big_stale = true
			changed = true
		}
		if game_view.state == .Showing {
			// The compiled level from the scene's camera, drawn again when the camera moves.
			game_snap.camera = s.camera
			if !game_drawn || game_drawn_camera != s.camera {
				view.game_glass = game_glass_opacity(game_snap.level.game) if game_snap.render_mode != .Artistic else nil   // glass as the game shows it too
				raster.draw(&view, &game_snap, 0, 0)
				game_drawn, game_drawn_camera = true, s.camera
				drawn_edit = 0   // the working scene is drawn again on Back
				changed = true
			}
		} else if rendering {
			render.clean = true
			stepped := trace.step(&render, &s)
			if stepped do changed = true
			if len(big) == 0 {
				trace.resolve(&render, traced)
			} else if stepped || big_stale {   // a big picture is resolved and shrunk only when it changed
				trace.resolve(&render, big)
				fit_picture(big, render.out_w, render.out_h, traced, w, h)
				big_stale = false
			}
			pixels = traced
		} else {
			game_drawn = false
			rig_now := panel_tab == panellayout.TAB_RIG && !edit.on
			weights_now := rig_now && rig_weights_on
			game_glass := game_glass_opacity(s.level.game) if s.render_mode == .Game else nil
			view.metal_hold = input.held || grabbing
			if game_glass != view.game_glass do view.game_glass, changed_glass = game_glass, true
			far_of, far := far_preview_shown(&s)
			if changed_glass || far_drawn != (far.version if far != nil else 0) || drawn_edit != s.edit_count || drawn_selected != selected || drawn_hover != hover || input.toggle_render ||
			   edit.changed || rig_now != rig_overlay_drawn ||
			   weights_now != rig_weights_drawn || (rig_now && rig_xray != rig_xray_drawn) ||
			   (rig_now && rig_selected_bone != rig_bone_drawn) || lathe.version != lathe_drawn || (view.metal_late && !view.metal_hold) {
				changed_glass = false
				start := time.now()
				if far != nil do far_of^, far^ = far^, far_of^   // only while it is drawn
				raster.draw(&view, &s, 0 if edit.on else selected, hover)   // in edit mode the wire shows the shape
				if far != nil do far_of^, far^ = far^, far_of^
				far_drawn = far.version if far != nil else 0
				raster.draw_ground_grid(&view, &s)
				if edit.on do edit_overlay(&view, &s)
				if lathe.on do lathe_overlay(&view, &s)
				lathe_drawn = lathe.version
				if rig_now {
					if n := scene.find_node(&s, selected); n != nil && !n.hidden {
						if rig_weights_on do raster.draw_rig_weights(&view, &s, n, rig_selected_bone)
						raster.draw_rig_overlay(&view, &s, n, rig_selected_bone)
					}
				}
				edit.changed = false
				drawn_selected = selected
				drawn_hover = hover
				drawn_edit = s.edit_count
				rig_overlay_drawn = rig_now
				rig_bone_drawn = rig_selected_bone
				rig_weights_drawn = weights_now
				rig_xray_drawn = rig_xray
				changed = true
			}
		}
		if input.save_png {
			name, name_ok, name_why := next_picture_path(&shots)
			saved, sw, sh := pixels, w, h
			if rendering && game_view.state != .Showing && len(big) > 0 do saved, sw, sh = big, render.out_w, render.out_h   // the whole picture, not the fitted one
			if !name_ok {
				notice = fmt.bprintf(notice_buf[:], "%s", name_why)
			} else if save_png(name, saved, sw, sh) {
				notice = fmt.bprintf(notice_buf[:], "Saved %s (%d x %d).", name, sw, sh)
			} else {
				fmt.eprintf("odinray: could not write %s\n", name)
				notice = fmt.bprintf(notice_buf[:], "error: could not save %s", name)
			}
			notice_until = time.time_add(time.now(), 4 * time.Second)
			status_at = {}
		}
		if notice == GAME_FAILED && panel_tab != feedback.game_tab {
			notice_until, notice, status_at = {}, "", {}
		}
		if time.since(status_at) > 500 * time.Millisecond || (edit.on && edit.grabbing) || hand_on || focus_anim.active || paint_active.on || rig_weight_painting || sculpt_painting {
			status_at = time.now()
			mode: string
			switch {
			case !rendering:           mode = ""   // the frame time is for developers, not the status line
			case trace.done(&render):  mode = fmt.tprintf("Render finished, %d x %d. F12 saves it.", render.out_w, render.out_h)
			case:                      mode = fmt.tprintf("Rendering %d x %d: %d%%.", render.out_w, render.out_h, int(trace.progress(&render) * 100))
			}
			game_job_buf, game_text_buf: [256]u8
			game_text := game_view_text(&game_view, game_key(&history), export_job_status_text(&game_job, game_job_buf[:]), game_text_buf[:])
			if time.diff(time.now(), notice_until) > 0 {
				status = notice
				if notice_until != logged_until && notice != GAME_FAILED {
					remember_message(&feedback, notice)
					logged_until = notice_until
				}
			} else if hand_on && (grab_moved || other_grab != 0 || hand.typed_len > 0) {
				status = hand_status(&hand, status_buf[:])
			} else if game_text != "" {
				status = fmt.bprintf(status_buf[:], "%s", game_text)
			} else if sculpt_now {
				if sculpt_painting {
					status = fmt.bprintf(status_buf[:], "%s   Sculpt: painting - release to finish the stroke", mode)
				} else {
					labels: [4]string = panellayout.SCULPT_BRUSH_LABELS
					brush := labels[int(sculpt_brush)]
					status = fmt.bprintf(status_buf[:], "%s   Sculpt %s: drag on terrain; Ctrl+Z undoes one stroke", mode, brush)
				}
			} else if paint_mode {
				n := scene.find_node(&s, selected)
				if paint_active.on {
					status = fmt.bprintf(status_buf[:], "%s   Painting: let go to finish the stroke.", mode)
				} else {
					status = fmt.bprintf(status_buf[:], "%s   %s", mode, tool_hint(&s, n, false))
				}
			} else if panel_tab == panellayout.TAB_RIG && !edit.on {
				if rig_weights_on {
					bone_ok := false
					if n := scene.find_node(&s, selected); n != nil && !n.hidden {
						if ref, is_mesh := mesh_ref_of(n); is_mesh {
							if m := scene.find_mesh(&s, ref.mesh); m != nil &&
							   rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) {
								bone_ok = true
							}
						}
					}
					if !bone_ok {
						status = fmt.bprintf(status_buf[:], "%s   Rig weights: select a bone", mode)
					} else if rig_weight_painting {
						status = fmt.bprintf(status_buf[:], "%s   Rig weights: painting - release to finish the stroke", mode)
					} else {
						status = fmt.bprintf(status_buf[:], "%s   Rig weights: drag on the model to paint; Add/Subtract/Smooth; X-ray %s; Ctrl+Z undoes one stroke", mode, "on" if rig_xray else "off")
					}
				} else if rig_add_armed {
					status = fmt.bprintf(status_buf[:], "%s   Rig: click the model where the new joint goes", mode)
				} else {
					status = fmt.bprintf(status_buf[:], "%s   Rig: drag a joint to bend it; Shift+drag the first joint to move the whole model", mode)
				}
			} else if n := scene.find_node(&s, selected); n != nil && edit.on {
				alongs := [4]string{"", "   along X", "   along Y", "   along Z"}
				along := alongs[edit.axis if edit.grabbing else 0]
				if edit.grabbing && edit.move != {} {
					label_buf: [128]u8
					status = fmt.bprintf(status_buf[:], "%s   %s%s", mode, snapping.format_move(label_buf[:], {edit.move.x, edit.move.y, edit.move.z}), along)
				} else {
					status = fmt.bprintf(status_buf[:], "%s   editing %s: %d picked%s   Tab or Esc: done   F: look at it", mode, n.name, len(edit.selected), along)
				}
			} else if n != nil {
				status = fmt.bprintf(status_buf[:], "%s   %s selected: drag to move, Tab edits its shape, F: look at it" if can_edit_shape(n) else "%s   %s selected: drag to move, F: look at it", mode, n.name)
			} else if len(s.nodes) == 0 {
				status = fmt.bprintf(status_buf[:], "%s   Empty scene: add a shape from the Add tab", mode)
			} else {
				status = fmt.bprintf(status_buf[:], "%s   Click a shape to select it; drag empty space to turn the view; F1 shows all keys", mode)
			}
			status = strings.trim_left_space(status)
			changed = true
		}
		// A hint appears after the pointer has rested on a control: that needs one more frame.
		if panel.tooltip_text != "" && !panel.overlay.tip_active && f32(time.duration_seconds(time.since(started))) - panel.tooltip_start >= ui.TOOLTIP_DELAY do changed = true
		if pointer_changed(raw, last_x, last_y) {
			last_x, last_y = raw.mouse_x, raw.mouse_y
			changed = true   // the panel and modal show hover and presses
		}
		working := export_job_running(&export_job) || export_job_running(&game_job) || (rendering && !trace.done(&render))
		if !working {
			work_since = {}
		} else if work_since == {} {
			work_since = time.now()
		}
		stroke_held := paint_active.on || paint_press_consumed || rig_press_consumed || rig_weight_painting ||
			sculpt_press_consumed || sculpt_painting || edit.boxing
		mx, my := int(input.mouse_x), int(input.mouse_y)
		object_mode := !edit.on && !paint_mode && !rig_mode && !sculpt_now && !rendering && game_view.state != .Showing   // view.ids is this picture
		platform.set_pointer(&win, platform.choose_pointer({
			over_panel     = over_panel || confirm_kind != .None,
			over_text      = panel.over_text,
			dragging       = grabbing || edit.grabbing || rig_dragging || (input.held && !panel_drag && !stroke_held) || (right_drag.in_view && input.other_held == 3),
			over_draggable = object_mode && mx >= 0 && my >= 0 && mx < w && my * w + mx < len(view.ids) && view.ids[my * w + mx] != 0,
			busy           = working && time.duration_seconds(time.since(work_since)) >= platform.BUSY_AFTER_SECONDS,
		}))
		if changed {   // the status line goes on a copy, so F12 saves the picture without it
			window_start := time.tick_now()
			copy(screen, pixels)
			// The viewport outlines the selected shape itself; the raytraced picture gets a marker.
			if n := scene.find_node(&s, selected); n != nil && rendering && game_view.state != .Showing && render.out_w * h == render.out_h * w do draw_marker(screen, w, h, s.camera, scene.node_world_xform(&s, n).position)
			if !rendering do draw_axes_marker(screen, w, h, s.camera)
			if !over_panel {
				if rig_mode && rig_weights_on {
					raster.draw_brush_mark(screen, w, h, int(input.mouse_x), int(input.mouse_y),
						int(math.round(rig_weight_size / 2)), 0x00FFFFFF)
				} else if paint_mode {
					// The brush at its real size, dark round white so it shows on any colour,
					// with a dot of the paint colour in the middle.
					r := int(math.round(paint_size / 2))
					mx, my := int(input.mouse_x), int(input.mouse_y)
					raster.draw_brush_mark(screen, w, h, mx, my, r + 1, ui.COLORS.border)
					raster.draw_brush_mark(screen, w, h, mx, my, r, 0x00FFFFFF)
					ui.fill_rect(screen, w, h, mx - 2, my - 2, 5, 5, ui.COLORS.border)
					ui.fill_rect(screen, w, h, mx - 1, my - 1, 3, 3, ui.linear_rgb_u32(paint_color))
				} else if sculpt_now {
					raster.draw_brush_mark(screen, w, h, int(input.mouse_x), int(input.mouse_y),
						int(math.round(sculpt_size / 2)), 0x00FFFFFF)
				}
			}
			panel.framebuffer = screen
			panel.time = f32(time.duration_seconds(time.since(started)))
			panel.pointer = {int(raw.mouse_x), int(raw.mouse_y), raw.held, raw.pressed, raw.released, int(raw.wheel), raw.ctrl, raw.other_held == 2, raw.other_pressed == 3}
			panel.modal = confirm_kind != .None
			panel.modal_all = confirm_kind != .None
			panel.tip_avoid = open_box_rect(w, h)
			panel.over_text = false   // draw_panel sets it again under the pointer
			was := selected
			tab_before := panel_tab
			weights_before, xray_before := rig_weights_on, rig_xray
			weight_mode_before, bone_before := rig_weight_mode, rig_selected_bone
			sculpt_before, sculpt_brush_before := sculpt_mode, sculpt_brush
			if !rendering && !edit.on && game_view.state != .Showing do draw_name_tag(&panel, &s, selected, &view)
			selected = draw_panel(&panel, &s, &history, selected, unsaved.is_dirty(&s, &history, &save_mark), status, rendering, game_view.state)
			draw_drop_name(&panel, &s, hover)
			selected = scene.live_selection(&s, selected)   // the panel's Undo and Redo buttons too
			if edit_message != "" {
				notice = edit_message
				edit_message = ""
				if notice_is_error(notice) do sound.play(.Error)
				notice_until = time.time_add(time.now(), 3 * time.Second)
				status_at = {}
			}
			if marker_watch_frame(&s, selected, &marker_watch, &notice, notice_buf[:], &notice_until, &status_at) do changed = true
			if selected != was || panel_tab != tab_before ||
			   rig_weights_on != weights_before || rig_xray != xray_before ||
			   rig_weight_mode != weight_mode_before || rig_selected_bone != bone_before ||
			   sculpt_mode != sculpt_before || sculpt_brush != sculpt_brush_before {
				status_at = {}
			}
			if confirm_kind != .None {
				quit_ctx.framebuffer = screen
				quit_ctx.w, quit_ctx.h = w, h
				quit_ctx.modal = false
				quit_ctx.pointer = {int(raw.mouse_x), int(raw.mouse_y), raw.held, raw.pressed, raw.released, int(raw.wheel), false, false, false}
				action_kind := confirm_kind
				if action_kind == .Recover {
					switch draw_recover_dialog(&quit_ctx, &left, time.now()) {
					case .Bring_Back:
						ok, lmsg := perform_recover(&s, &history, &save_mark, &selected, &copies, &left)
						if ok {
							notice = "your unsaved work is back: save it to keep it" if lmsg == "" else opened_notice(notice_buf[:], left.path, lmsg)
						} else {
							notice = fmt.bprintf(notice_buf[:], "could not open the autosave: %s", lmsg)
							sound.play(.Error)
						}
						if lmsg != "" do delete(lmsg)
						notice_until = time.time_add(time.now(), 15 * time.Second)
						confirm_kind = .None
					case .Delete:
						autosave.discard(&left)
						confirm_kind = .None
					case .Later:
						confirm_kind = .None
					case .None:
					}
					if confirm_kind == .None do redraw_next, status_at = true, {}
				} else if action_kind == .Replace || action_kind == .Replace_Played {
					played := action_kind == .Replace_Played
					out_path, _, _ := level_output_path(&s)
					played_buf: [PATH_CAP]u8
					if played do out_path = export_job_out_path_copy(&export_job, played_buf[:])
					choice := draw_replace_dialog(&quit_ctx, filepath.base(level_package(out_path)), played)
					if choice != .None {
						confirm_kind = .None
						export_replace = choice == .Discard
						want_export, want_play = export_replace && !played, export_replace && played
						redraw_next, status_at = true, {}
					}
				} else do switch draw_unsaved_dialog(&quit_ctx, confirm_title(action_kind)) {
				case .Save:
					after: After_Save = .None
					switch action_kind {
					case .Quit: after = .Quit
					case .New:  after = .New
					case .Open: after = .Open
					case .Level: after = .Level
					case .None, .Recover, .Replace, .Replace_Played:
					}
					if path_len == 0 {
						pending_after_save = after
						if request_file_dialog(.Save_Scene, string(path_buf[:path_len])) {
							confirm_kind = .None
						} else {
							notice = "could not open the save dialog"
							notice_until = time.time_add(time.now(), 3 * time.Second)
							sound.play(.Error)
							redraw_next = true
						}
					} else {
						saved, message := try_save(&s, notice_buf[:])
						notice = message
						notice_until = time.time_add(time.now(), 4 * time.Second)
						if !saved do sound.play(.Error)
						if saved {
							unsaved.mark_clean(&s, &history, &save_mark)
							confirm_kind = .None
							switch after {
							case .None:
							case .Quit:
								quit_after = true
							case .New:
								perform_new_scene(&s, &history, &save_mark, &selected)
								redraw_next = true
							case .Level:
								opened: bool
								opened, notice = perform_open_level(&s, &history, &save_mark, &selected, notice_buf[:])
								if !opened do sound.play(.Error)
							case .Open:
								if !request_file_dialog(.Open_Scene, "") {
									notice = "could not open the file dialog"
									sound.play(.Error)
								}
							}
						}
						status_at = {}
						redraw_next = true
					}
				case .Discard:
					confirm_kind = .None
					switch action_kind {
					case .Quit:
						quit_after = true
					case .New:
						perform_new_scene(&s, &history, &save_mark, &selected)
						redraw_next = true
						status_at = {}
					case .Level:
						opened: bool
						opened, notice = perform_open_level(&s, &history, &save_mark, &selected, notice_buf[:])
						notice_until = time.time_add(time.now(), 8 * time.Second)
						if !opened do sound.play(.Error)
						redraw_next = true
						status_at = {}
					case .Open:
						if !request_file_dialog(.Open_Scene, "") {
							notice = "could not open the file dialog"
							notice_until = time.time_add(time.now(), 3 * time.Second)
							sound.play(.Error)
						}
					case .None, .Recover, .Replace, .Replace_Played:
					}
				case .Cancel:
					confirm_kind = .None
					redraw_next = true
				case .None:
				}
			}
			if show_speed && !rendering do speed_box(&panel, view.profile)
			platform.present(&win, screen)
			window_ms = time.duration_milliseconds(time.tick_since(window_start))
			if quit_after do break
		} else {
			platform.rest(8)
		}
		free_all(context.temp_allocator)
	}
	if rig_dragging {
		scene.pose_stroke_cancel(&s, &rig_pose_stroke)
	}
	if sculpt_painting {
		scene.terrain_sculpt_cancel(&s, &sculpt_stroke)
	}
}
