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
import "core:strings"
import "core:time"
import "src:platform"
import "src:raster"
import "src:maths"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:levels"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:trace"
import "src:ui"
import "src:panellayout"
import "src:focus"
import "src:snapping"
import "src:unsaved"
import "src:paint"
import "src:texture"

FB_W :: 640
FB_H :: 360

USAGE :: `usage: odinray [SCENE] [--import FILE] [--save SCENE] [--draft|--fine] [--shot FILE.png [--trace] [--size WxH]]
  (no options)     open the window: drag to orbit, wheel to zoom, R raytraces, F12 saves a PNG, Esc quits
  SCENE            open this scene file instead of the first scene
  --save SCENE     write the scene to this file and exit
  --import FILE    add a model, compiled level (.bsp) or .map file to the scene
  --draft          raytrace at half size: about four times faster, blockier
  --fine           raytrace longer with cleaner lamp light: about four times slower
  --panel          with --shot: draw the interface over the picture
  --shot FILE.png  draw the first scene to a PNG without opening a window, and exit
  --trace          with --shot: raytrace it instead of using the viewport
  --size WxH       with --shot: the picture size (default 640x360)
  --level q1|q2|q3|oa OUT.bsp  write a Quake 1, Quake II, Quake III Arena or OpenArena level and compiled .bsp to OUT.bsp and exit
  --quake DIR      Quake/Quake II palette folder (id1/ or baseq2/ pak0.pak); may be unused for Q3/OA (optional)
  --game-dir DIR   same as --quake
`

PANEL_W :: 150
PANEL_X :: 4   // left edge of the panel's rows

list_scroll: int   // how far the Scene list is scrolled
show_help: bool    // F1: the keys, over the picture
help_scroll: int
panel_tab: int     // 0 Shape, 1 Look, 2 Add, 3 Sky, 4 Paint, 5 Rig
combine_with: int  // which other object the Shape tab's Join, Cut and Overlap use
name_buf: [40]u8   // the Shape tab's Name field
name_len: int
name_for: scene.Node_ID   // whose name is in name_buf
name_editing: bool
NAME_FIELD :: 8
path_buf: [160]u8  // the file the scene saves to: the Sky tab's File field
path_len: int
safe_buf: [160]u8  // the file this scene was loaded from or last saved to: saving there needs no asking
safe_len: int
save_armed: bool   // the file exists and isn't ours; one more Save replaces it
want_save: bool    // the Save button was pressed
want_export: bool  // the Export level button was pressed
GAME_Q1 :: 0
GAME_Q2 :: 1
GAME_Q3 :: 2
GAME_OA :: 3
export_game: int   // the Sky tab's game picker: 0 Quake, 1 Quake II, 2 Quake III Arena, 3 OpenArena
GAME_TABS :: 84    // the Sky tab's game picker dropdown
GAME_FIELD :: 83
game_buf: [160]u8  // the Sky tab's game folder field
game_len: int
PATH_FIELD :: 77
playing: bool        // the selected mesh's animation is playing
play_at: time.Time   // when the last frame was shown
IMPORT_FIELD :: 79
import_buf: [160]u8   // the Add tab's Model file field
import_len: int
quality := trace.Quality.Normal   // raytracing preset, chosen on the Sky tab

// Paint tab brush settings and the stroke currently being dragged in the viewport.
paint_color := maths.Vec3{0.85, 0.3, 0.25}
paint_size: f32 = 32
paint_softness: f32 = 0.5
paint_opacity: f32 = 1

Paint_Active :: struct {
	on:            bool,
	mesh:          scene.Mesh_ID,
	group:         int,
	tex:           ^texture.Texture,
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

is_player_start :: proc(n: scene.Node) -> bool {
	_, ok := n.kind.(scene.Player_Start)
	return ok
}

// Where the Sky tab's Export level button writes: beside the scene file named in path_buf.
level_output_path :: proc() -> string {
	path := string(path_buf[:path_len])
	if path == "" do return strings.concatenate({"level.bsp"}, context.temp_allocator)
	lower := strings.to_lower(path, context.temp_allocator)
	if strings.has_suffix(lower, ".odinray") do path = path[:len(path) - len(".odinray")]
	if strings.has_suffix(strings.to_lower(path, context.temp_allocator), ".bsp") do return path
	return strings.concatenate({path, ".bsp"}, context.temp_allocator)
}

// Export the scene as a level of the named game. The caller owns message when not "".
export_scene_level :: proc(s: ^scene.Scene, game, out_path, game_dir: string) -> (ok: bool, message: string) {
	lvl := levels.describe_scene(s)
	defer levels.destroy_level(&lvl)
	switch game {
	case "q1": return quake.export_level(&lvl, out_path, game_dir)
	case "q2": return quake2.export_level(&lvl, out_path, game_dir)
	case "q3": return quake3.export_level(&lvl, out_path, game_dir, .Quake3)
	case "oa": return quake3.export_level(&lvl, out_path, game_dir, .OpenArena)
	}
	return false, fmt.aprintf("unknown level format %s (supported: q1, q2, q3, oa)", game)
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
	return saved, fmt.bprintf(buf, "%s %s", "saved" if saved else "COULD NOT SAVE", path)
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

// Read a compiled level by its BSP header into plain level data, then add its mesh and player
// start nodes. Returns the first added node, or 0 and an owned message.
import_level_file :: proc(s: ^scene.Scene, history: ^scene.History, path, game_dir: string) -> (scene.Node_ID, string) {
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil do return 0, fmt.aprintf("could not read %s", path)
	imp: levels.Imported_Level
	ok := false
	message := ""
	if len(data) >= 8 && string(data[:4]) == "IBSP" {
		version := int(quake.read_le32(data, 4))
		switch version {
		case quake2.BSP_VERSION:
			imp, ok, message = quake2.read_bsp_level(data, game_dir)
		case quake3.BSP_VERSION:
			imp, ok, message = quake3.read_bsp_level(data, game_dir)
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

// Bring a model file into the scene as a new node standing on the ground at the camera's target.
// A .bsp or .map file ending opens a whole level instead; a .map success message is its plain
// import summary. With a history, adding it is an undo step. Returns the node, or an error message.
import_model :: proc(s: ^scene.Scene, history: ^scene.History, path: string, game_dir: string = "") -> (scene.Node_ID, string) {
	lower := strings.to_lower(path, context.temp_allocator)
	if strings.has_suffix(lower, ".map") {
		node, ok, message := quake.import_map_scene(s, history, path, game_dir)
		if !ok do return 0, message
		return node, message
	}
	if strings.has_suffix(lower, ".bsp") {
		return import_level_file(s, history, path, game_dir)
	}
	m, ok, message := meshio.load_mesh(path)
	if !ok do return 0, message
	lo, _ := scene.mesh_bounds(m)
	grey := scene.add_material(s, scene.Material{color = meshio.import_color(m), roughness = 0.7})
	id := scene.add_mesh(s, m)
	name := filepath.short_stem(path)
	// Models in model units are scaled by the loader; odinray's unit is about a metre.
	size: f32 = m.import_scale if m.import_scale > 0 else 1
	at := maths.Vec3{s.camera.target.x, -lo.y * size, s.camera.target.z} if history != nil else {0, -lo.y * size, 0}
	kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id}))
	node := scene.add_node_step(s, history, name, kind, at, grey) if history != nil else scene.add_node(s, name, kind, at, grey)
	scene.find_node(s, node).xform.scale = size
	return node, ""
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

request_focus :: proc(s: ^scene.Scene, selected: scene.Node_ID, w, h: int) {
	lo, hi: maths.Vec3
	ok := false
	if edit.on {
		lo, hi, ok = edit_focus_bounds(s)
	} else if selected != 0 {
		lo, hi, ok = node_bounds(s, selected)
	}
	if !ok do return
	target, distance := focus.frame_camera(s.camera, lo, hi, w, h, PANEL_W)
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
	if !scene.mesh_attach(ma, mb^, xf) {
		scene.mesh_destroy(&before)
		return false
	}
	scene.mesh_edit_commit(s, history, ra.mesh, before)
	scene.remove_node(s, history, b)
	scene.one_action(history, from)
	return true
}

Quit_Choice :: enum { None, Save, Discard, Cancel }

// The small modal shown before throwing away unsaved changes.
draw_quit_dialog :: proc(c: ^ui.Context) -> Quit_Choice {
	bw, bh := 320, 92
	x := (c.w - bw) / 2
	y := (c.h - bh) / 2
	ui.panel(c, x, y, bw, bh, "Save changes before closing?")
	ui.label(c, x + 12, y + 28, "Unsaved changes will be lost.", true)
	bw_button, gap, bh_button := 92, 2, 24
	bx := x + (bw - (3 * bw_button + 2 * gap)) / 2
	by := y + 56
	if ui.button(c, 160, bx, by, bw_button, bh_button, "Save") do return .Save
	if ui.button(c, 161, bx + bw_button + gap, by, bw_button, bh_button, "Don't save") do return .Discard
	if ui.button(c, 162, bx + 2 * (bw_button + gap), by, bw_button, bh_button, "Cancel") do return .Cancel
	return .None
}

// Undo/Redo sit in the title bar in every mode, greyed when there is nothing to do.
draw_history_buttons :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History) {
	can_undo := history.at > 0
	can_redo := history.at < len(history.edits)
	x, w, y, h := panellayout.UNDO_X, panellayout.BUTTON_W, panellayout.BUTTON_Y, panellayout.BUTTON_H
	if ui.button(c, 150, x, y, w, h, "Undo", nil, can_undo) do scene.undo(s, history)
	ui.tooltip(c, x, y, w, h, "Undo (Ctrl+Z)")
	if ui.button(c, 151, panellayout.REDO_X, y, w, h, "Redo", nil, can_redo) do scene.redo(s, history)
	ui.tooltip(c, panellayout.REDO_X, y, w, h, "Redo (Ctrl+Y)")
}

// The left panel: the list of nodes, the selected node's position, and add and delete.
// Returns the selection, which a click in the list or on Add or Delete changes.
draw_panel :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, dirty: bool = false) -> scene.Node_ID {
	selected := selected
	X :: PANEL_X
	W :: PANEL_W - 2 * X
	ui.panel(c, 0, 0, PANEL_W, c.h - ui.GLYPH_H - 5, "Scene *" if dirty else "Scene")
	draw_history_buttons(c, s, history)

	// Removed nodes are hidden ones, so the list leaves them out.
	names := make([dynamic]string, context.temp_allocator)
	ids := make([dynamic]scene.Node_ID, context.temp_allocator)
	row := -1
	for n in s.nodes {
		if n.hidden do continue
		if n.id == selected do row = len(names)
		append(&names, n.name)
		append(&ids, n.id)
	}
	if clicked := ui.list(c, 1, X, 18, W, 90, names[:], row, &list_scroll); clicked >= 0 do selected = ids[clicked]

	n := scene.find_node(s, selected)
	if n != nil && n.hidden do n = nil
	if edit.on && edit.node == selected {
		if !edit_panel(c, s, history, X, W) do edit_leave()
		ui.overlays(c)
		return selected
	}
	panel_tab = ui.tabs_fit_2rows(c, 2, X, ui.TABS2_Y, W, {"Shape", "Look", "Add", "Sky", "Paint", "Rig"}, panel_tab)
	switch {
	case panel_tab == 0 && n != nil:
		selected = shape_tab(c, s, history, selected, n)
	case panel_tab == 1 && n != nil && int(n.material) < len(s.materials):
		selected = look_tab(c, s, history, selected, n)
	case panel_tab == 3:
		selected = sky_tab(c, s, history, selected, n)
	case panel_tab == 2:
		selected = add_tab(c, s, history, selected, n)
	case panel_tab == 4:
		selected = paint_tab(c, s, history, selected, n)
	case panel_tab == 5:
		selected = rig_tab(c, s, history, selected, n)
	case:
		ui.label(c, X, 140, "Click a shape", true)
	}
	if show_help {
		keys := [?]ui.Help_Pair{
			{"Drag", "empty space: turn the camera"},
			{"Wheel", "move in or out"},
			{"Click", "a shape: select it"},
			{"Drag", "a shape: slide it on the ground"},
			{"R", "raytrace / back to viewport"},
			{"Tab", "a shape: edit its points, edges, faces"},
			{"F", "look at the selection"},
			{"Shift+click", "editing: add to the picks"},
			{"Shift+drag", "editing: pick all inside a box"},
			{"Double-click", "editing: pick an edge or face loop"},
			{"+ / =", "editing: grow the picks"},
			{"-", "editing: shrink the picks"},
			{"L", "editing: pick connected piece (Shift adds)"},
			{"X Y Z", "while moving parts: one axis only"},
			{"Ctrl+drag", "editing: move in tidy steps"},
			{"G", "editing: x-ray, see hidden parts"},
			{"Ctrl+Z", "undo"},
			{"Ctrl+Y", "redo"},
			{"Ctrl+S", "save the scene"},
			{"F12", "save a picture"},
			{"F1", "show or hide this help"},
			{"Esc", "leave editing, or quit"},
		}
		ui.help_panel(c, 95, PANEL_W + 20, 20, min(330, c.w - PANEL_W - 40), min(327, c.h - 32), "Keys", keys[:], &help_scroll)
	}
	// A text field that is no longer on show must not keep the keyboard.
	if !(panel_tab == 0 && n != nil) {
		if c.focus_id == NAME_FIELD do c.focus_id = 0
		name_editing = false
	}
	if panel_tab != 3 {
		if c.focus_id == PATH_FIELD || c.focus_id == GAME_FIELD do c.focus_id = 0
	}
	if panel_tab != 5 {
		if c.focus_id == RIG_NAME_FIELD do c.focus_id = 0
		rig_name_editing = false
	}
	// The edit panel's X/Y/Z fields (170-172) go when edit mode or its tab does; the Shape tab's own fields stay.
	if c.number_focus && c.focus_id >= 170 && c.focus_id <= 172 && (!edit.on || panel_tab != 0 || n == nil) do ui.clear_number_focus(c)
	ui.overlays(c)   // open lists draw over everything else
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
	shot, scene_path, save_path, import_path, level_game, level_out, game_dir: string
	use_trace := false
	with_panel := false
	w, h := FB_W, FB_H
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--trace":
			use_trace = true
		case "--draft":   // raytrace at half size: about four times faster, blockier
			quality = .Draft
		case "--fine":
			quality = .Fine
		case "--panel":
			with_panel = true
		case "--tab1":   // with --panel: show the Look tab
			panel_tab = 1
		case "--tab3":   // with --panel: show the Sky tab
			panel_tab = 3
		case "--keys":   // with --panel: show the F1 help
			show_help = true
		case "--tab2":   // with --panel: show the Add tab
			panel_tab = 2
		case "--tab4":   // with --panel: show the Paint tab
			panel_tab = 4
		case "--tab5":   // with --panel: show the Rig tab
			panel_tab = 5
		case "--level":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a game name (q1, q2, q3 or oa)\n%s", args[i], USAGE)
				os.exit(2)
			}
			level_game = args[i + 1]
			i += 1
		case "--quake", "--game-dir":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a folder\n%s", args[i], USAGE)
				os.exit(2)
			}
			game_dir = args[i + 1]
			game_len = copy(game_buf[:], game_dir)
			i += 1
		case "--shot", "--size", "--save", "--import":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a value\n%s", args[i], USAGE)
				os.exit(2)
			}
			if args[i] == "--shot" {
				shot = args[i + 1]
			} else if args[i] == "--import" {
				import_path = args[i + 1]
			} else if args[i] == "--save" {
				save_path = args[i + 1]
			} else {
				parts := strings.split(args[i + 1], "x", context.temp_allocator)
				pw, okw := strconv.parse_int(parts[0])
				ph, okh := strconv.parse_int(parts[1] if len(parts) == 2 else "")
				if !okw || !okh || pw < 8 || ph < 8 || pw > 8192 || ph > 8192 {
					fmt.eprintf("odinray: --size wants WxH between 8 and 8192, e.g. 640x360\n")
					os.exit(2)
				}
				w, h = pw, ph
			}
			i += 1
		case:
			if strings.has_prefix(args[i], "-") {
				fmt.eprintf("odinray: unknown option %s\n%s", args[i], USAGE)
				os.exit(2)
			}
			if scene_path == "" {
				scene_path = args[i]
			} else if level_game != "" && level_out == "" {
				level_out = args[i]
			} else {
				fmt.eprintf("odinray: too many arguments: %s\n%s", args[i], USAGE)
				os.exit(2)
			}
		}
	}

	s: scene.Scene
	if scene_path != "" {
		ok, message := scenefile.load(scene_path, &s)
		if !ok {
			fmt.eprintf("odinray: %s: %s\n", scene_path, message)
			os.exit(1)
		}
		if message != "" do fmt.eprintf("odinray: %s: %s\n", scene_path, message)
		path_len = copy(path_buf[:len(path_buf) - 8], scene_path)
		safe_len = copy(safe_buf[:], path_buf[:path_len])
		delete(message)
	} else {
		s = scene.default_scene()
	}
	defer scene.destroy(&s)
	if import_path != "" {
		if node, message := import_model(&s, nil, import_path, game_dir); node == 0 {
			fmt.eprintf("odinray: %s: %s\n", import_path, message)
			os.exit(1)
		} else if message != "" {
			fmt.printf("%s\n", message)
		}
	}
	if save_path != "" {
		saved_meshes := meshio.save_scene_meshes(&s, save_path)
		if !saved_meshes || !scenefile.save(save_path, &s) {
			fmt.eprintf("odinray: could not write %s\n", save_path)
			os.exit(1)
		}
		if shot == "" && level_game == "" do return
	}
	if level_game != "" {
		if level_game != "q1" && level_game != "q2" && level_game != "q3" && level_game != "oa" {
			fmt.eprintf("odinray: unknown level format %s (supported: q1, q2, q3, oa)\n", level_game)
			os.exit(2)
		}
		if level_out == "" {
			fmt.eprintf("odinray: --level %s needs an output .bsp path\n%s", level_game, USAGE)
			os.exit(2)
		}
		ok, lmsg := export_scene_level(&s, level_game, level_out, game_dir)
		if !ok {
			fmt.eprintf("odinray: level export: %s\n", lmsg)
			os.exit(1)
		}
		if lmsg != "" {
			fmt.printf("%s\n", lmsg)
			delete(lmsg)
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

	if shot != "" {   // no window: the self-test and the examples use this
		pixels := view.color
		if use_trace {
			for !trace.done(&render) {   // the workers do the tracing; this thread only waits
				if !trace.step(&render, &s) do time.sleep(time.Millisecond)
			}
			trace.resolve(&render, traced)
			pixels = traced
		} else {
			raster.draw(&view, &s)
		}
		if with_panel {   // the interface as it would look with the second node selected
			c := ui.Context{framebuffer = pixels, w = w, h = h, pointer = {x = -1, y = -1}}
			h: scene.History
			defer scene.history_destroy(&h)
			if !use_trace do raster.draw(&view, &s, 2)
			draw_panel(&c, &s, &h, 2)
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

	rendering := false
	shots := 0
	drawn_edit: u64 = 0          // the edit_count the viewport picture was drawn from; 0 is "never"
	status_at: time.Time         // zero, so the first frame writes the status
	status: string
	status_buf: [256]u8
	history: scene.History       // undo steps
	defer scene.history_destroy(&history)
	save_mark: unsaved.Mark
	defer unsaved.mark_destroy(&save_mark)
	unsaved.mark_clean(&s, &history, &save_mark)
	quit_prompt := false
	quit_after := false
	redraw_next := false
	quit_ctx := ui.Context{w = w, h = h}
	notice: string               // shown in the status line for a few seconds, e.g. after saving
	notice_buf: [160]u8
	notice_until: time.Time
	selected: scene.Node_ID      // 0 is nothing
	panel := ui.Context{w = w, h = h}
	started := time.now()        // hover hints count from here
	panel_drag := false          // the current drag began on the panel
	last_x, last_y: f32          // where the pointer was last frame
	drawn_selected: scene.Node_ID   // the selection the viewport picture was drawn with
	grabbing := false            // the left button went down on the selected node and is still down
	grab_moved := false          // this grab has already made its undo step
	click_part: scene.Node_ID    // the part of the selected boolean that a click without a drag will select
	grab_y: f32                  // the height the node was grabbed at
	grab_offset: maths.Vec3            // from the grabbed point to the node's position
	paint_press_consumed := false   // this drag began on the model in Paint mode: never orbit, select or grab
	rig_press_consumed := false     // this drag began on a joint, the model or armed Add bone
	sculpt_press_consumed := false  // this drag began on the terrain in sculpt mode: never orbit, select or grab
	rig_dragging := false           // a pose drag records changed bones sparsely from press to release
	rig_drag_bone := -1
	rig_drag_mesh: scene.Mesh_ID
	rig_pose_stroke: scene.Pose_Stroke
	rig_drag_moved := false
	rig_overlay_drawn := false
	rig_bone_drawn := -1
	rig_weights_drawn := false
	rig_xray_drawn := false
	screen := make([]u32, w * h)
	defer delete(screen)
	defer delete(rig_weight_hits)
	defer delete(sculpt_hits)
	defer raster.weight_brush_cache_destroy(&rig_weight_cache)
	defer edit_destroy()
	for {
		rig_weight_cache_ready := false   // each frame prepares the weight brush cache once
		raw := platform.poll(&win, typing = panel.focus_id != 0)
		force_changed := false
		quit_after = false
		prompt_canceled := false
		if quit_prompt {
			if raw.leave || raw.escape {
				quit_prompt = false
				force_changed = true
				prompt_canceled = true
				quit_ctx.active = 0
			}
		} else if raw.quit || (raw.leave && !edit.on) {
			if unsaved.is_dirty(&s, &history, &save_mark) {
				quit_prompt = true
				force_changed = true
				panel.focus_id = 0
				name_editing = false
				quit_ctx.active = 0
			} else {
				break
			}
		}
		input := raw
		if prompt_canceled {
			input.leave = false
			input.quit = false
			input.escape = false
		}
		if quit_prompt {
			// Modal: the dialog owns the pointer; nothing behind it may act.
			input.quit = false
			input.leave = false
			input.edit_mode = false
			input.help = false
			input.undo = false
			input.redo = false
			input.save_scene = false
			input.save_png = false
			input.focus = false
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
		} else if input.leave {
			if edit.on do edit_leave()
		}
		if input.edit_mode && !paint_active.on {
			if edit.on {
				edit_leave()
			} else if make_editable(&s, &history, selected) {
				edit_enter(&s, selected)
			}
		}
		if edit.on && edit.node != selected do edit_leave()   // another node was picked in the list
		// Animated models play at 10 frames a second. The Rig tab
		// stops playback and shows the pose frame.
		if panel_tab == 5 do playing = false
		if n := scene.find_node(&s, selected); playing && panel_tab != 5 && n != nil && !edit.on && time.since(play_at) >= 100 * time.Millisecond {
			if ref, is_mesh := mesh_ref_of(n); is_mesh {
				if m := scene.find_mesh(&s, ref.mesh); m != nil && len(m.frames) > 0 {
					scene.mesh_show_frame(&s, ref.mesh, (m.shown + 1) % (len(m.frames) + 1))
					play_at = time.now()
				}
			}
		} else if n == nil || edit.on || panel_tab == 5 {
			playing = false
		}
		panel.text_input = {input.text[:input.text_len], input.backspace, input.enter, input.escape}
		changed := input.toggle_render || input.text_len > 0 || input.backspace || input.enter || input.escape || force_changed || redraw_next
		redraw_next = false
		if panel_tab == 5 && !edit.on {
			if n := scene.find_node(&s, selected); n != nil && !n.hidden {
				if ref, is_mesh := mesh_ref_of(n); is_mesh {
					if m := scene.find_mesh(&s, ref.mesh); m != nil && m.shown != 0 {
						scene.mesh_show_frame(&s, ref.mesh, 0)
						changed = true
					}
				}
			}
		} else if panel_tab != 5 {
			rig_add_armed = false
		}
		sync_rig_selection(&s, selected)
		sync_sculpt_selection(&s, selected)
		if input.toggle_render do rendering = !rendering
		if input.help {
			show_help = !show_help
			changed = true
		}
		// Not mid-stroke: the stroke's before-values would no longer match what undo put back.
		stroking := sculpt_painting || rig_weight_painting || rig_dragging || paint_active.on
		if input.undo && !stroking {
			scene.undo(&s, &history)
			ui.clear_number_focus(&panel)
		}
		if input.save_scene || want_save {
			want_save = false
			saved, message := try_save(&s, notice_buf[:])
			notice = message
			notice_until = time.time_add(time.now(), 3 * time.Second)
			if saved {
				unsaved.mark_clean(&s, &history, &save_mark)
				changed = true
			}
			status_at = {}
		}
		if want_export {
			want_export = false
			out_path := level_output_path()
			game := "q1"
			switch export_game {
			case GAME_Q2: game = "q2"
			case GAME_Q3: game = "q3"
			case GAME_OA: game = "oa"
			}
			ok, lmsg := export_scene_level(&s, game, out_path, string(game_buf[:game_len]))
			if ok {
				if lmsg != "" {
					n := copy(notice_buf[:], lmsg)
					notice = string(notice_buf[:n])
				} else {
					notice = fmt.bprintf(notice_buf[:], "wrote %s", out_path)
				}
			} else {
				notice = fmt.bprintf(notice_buf[:], "level export failed: %s", lmsg)
			}
			delete(lmsg)
			notice_until = time.time_add(time.now(), 8 * time.Second)
			status_at = {}
			changed = true
			redraw_next = true
		}
		if input.redo && !stroking {
			scene.redo(&s, &history)
			ui.clear_number_focus(&panel)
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
			edit_connected(&s, int(input.mouse_x), int(input.mouse_y), w, h, input.shift)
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
		mouse_ray := scene.camera_ray(s.camera, input.mouse_x / f32(w), input.mouse_y / f32(h), f32(w) / f32(h))
		over_panel := int(input.mouse_x) < PANEL_W
		if show_help {   // the keys box is part of the interface too: a drag on it must not turn the camera
			hx, hy := int(input.mouse_x) - (PANEL_W + 20), int(input.mouse_y) - 20
			if hx >= 0 && hy >= 0 && hx < min(330, w - PANEL_W - 40) && hy < min(190, h - 40) do over_panel = true
		}
		paint_mode := panel_tab == 4 && !edit.on
		rig_mode := panel_tab == 5 && !edit.on
		sculpt_now := false
		if panel_tab == 0 && !edit.on && sculpt_mode {
			_, sculpt_now = visible_heightfield(&s, selected)
		}
		if input.pressed && edit.on do edit_commit_number(&panel, &s, &history)
		if input.pressed && !over_panel && edit.on {
			edit_press(&s, int(input.mouse_x), int(input.mouse_y), w, h, input.shift, mouse_ray, input.double_click)
		} else if input.pressed && !over_panel && paint_mode {
			// Paint mode: a press on the selected model starts a stroke; a press anywhere else
			// orbits.  It never selects, grabs or edits a shape.
			grabbing = false
			click_part = 0
			if n := scene.find_node(&s, selected); n != nil && !n.hidden {
				if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(&s, ref.mesh) != nil {
					uv, group, hit := raster.pick_mesh_uv(&s, n, int(input.mouse_x), int(input.mouse_y), w, h)
					if hit {
						paint_press_consumed = true
						tex, ok, message := paint.paint_prepare(&s, &history, ref.mesh, group)
						if !ok || tex == nil {
							if message == "" do message = "painting is not available yet"
							edit_message = fmt.bprintf(edit_message_buf[:], "%s", message)
						} else {
							if paint.paint_stroke_begin(&s, &history, ref.mesh, group) {
								// Preparing may have unwrapped the mesh: pick the texture position again.
								uv_now := uv
								if n2 := scene.find_node(&s, selected); n2 != nil {
									if uv2, _, hit2 := raster.pick_mesh_uv(&s, n2, int(input.mouse_x), int(input.mouse_y), w, h); hit2 do uv_now = uv2
								}
								if tex.width > 0 && tex.height > 0 {
									fallback := paint_size / 2 / f32(min(tex.width, tex.height))   // Size is the brush width in screen pixels
									radius := fallback
									if n2 := scene.find_node(&s, selected); n2 != nil {
										if uv_r, _, radius_r, hit_r := raster.pick_mesh_uv_radius(&s, n2, int(input.mouse_x), int(input.mouse_y), w, h, int(math.round(paint_size / 2)), fallback); hit_r {
											uv_now = uv_r
											radius = radius_r
										}
									}
									paint.paint_stamp(tex, uv_now, radius, paint_color, 1 - paint_softness, paint_opacity)
								}
								paint_active = Paint_Active{
									on = true,
									mesh = ref.mesh,
									group = group,
									tex = tex,
									last_pointer = {input.mouse_x, input.mouse_y},
									last_uv = uv_now,
								}
								status_at = {}
							} else {
								edit_message = fmt.bprintf(edit_message_buf[:], "%s", "could not start painting stroke")
							}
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
			}
		}
		if paint_active.on {
			if input.released || (!input.held && !input.pressed) {
				_ = paint.paint_stroke_end(&s, &history, paint_active.mesh, paint_active.group)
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
							tex := paint_active.tex
							have_tex := tex != nil && tex.width > 0 && tex.height > 0
							fallback: f32
							if have_tex do fallback = paint_size / 2 / f32(min(tex.width, tex.height))
							for k in 1 ..= steps {
								at := from + (to - from) * (f32(k) / f32(steps))
								if uv, _, radius, hit := raster.pick_mesh_uv_radius(&s, n, int(at.x), int(at.y), w, h, int(math.round(paint_size / 2)), fallback); hit {
									if have_tex {
										paint.paint_stamp(tex, uv, radius, paint_color, 1 - paint_softness, paint_opacity)
									}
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
			if input.released || (!input.held && !input.pressed) || !sculpt_mode || panel_tab != 0 || edit.on {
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
		if !input.held do grabbing, edit.grabbing = false, false
		if paint_mode || rig_mode || sculpt_now do grabbing = false
		if edit.boxing && !input.held && !quit_prompt do edit_box_finish(&s, &view)   // the depth it checks is the last viewport picture
		dragged := input.drag_x != 0 || input.drag_y != 0
		if edit.grabbing && input.axis != 0 {   // X, Y or Z during a drag: along that axis only; again: free
			edit.axis = 0 if edit.axis == input.axis else input.axis
			status_at = {}
		}
		if edit.boxing && dragged {
			edit.box_b = {int(input.mouse_x), int(input.mouse_y)}
			edit.changed = true
		} else if edit.grabbing && dragged {
			edit_drag(&s, &history, mouse_ray, input.ctrl)
		} else if rig_dragging && dragged && !quit_prompt {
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
						per_px := 2 * math.tan(s.camera.fov_y * 0.5) * s.camera.distance / f32(h)
						world_delta := right * (input.drag_x * per_px) - up * (input.drag_y * per_px)
						local_delta := linalg.quaternion_mul_vector3(inv_q, world_delta) * inv_scale
						_ = scene.pose_stroke_record(&s, &rig_pose_stroke, rig_drag_bone)
						if scene.pose_move_root(m, rig_drag_bone, local_delta) do moved = true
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
		} else if grabbing && dragged && !paint_mode {
			// The point that was grabbed stays under the pointer, sliding at the height it was grabbed.
			if p, ok := scene.ray_at_height(mouse_ray, grab_y); ok {
				v := scene.node_values(scene.find_node(&s, selected))
				v.xform.position = p + grab_offset
				scene.set_node(&s, &history, selected, v, dragging = grab_moved)
				grab_moved = true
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

		pixels := view.color
		if render_quality != quality {   // a new preset means a new renderer; the picture starts again
			trace.destroy(&render)
			render = trace.make_renderer_quality(w, h, quality)
			render_quality = quality
			changed = true
		}
		if rendering {
			if trace.step(&render, &s) do changed = true
			trace.resolve(&render, traced)
			pixels = traced
		} else {
			rig_now := panel_tab == 5 && !edit.on
			weights_now := rig_now && rig_weights_on
			if drawn_edit != s.edit_count || drawn_selected != selected || input.toggle_render ||
			   edit.changed || rig_now != rig_overlay_drawn ||
			   weights_now != rig_weights_drawn || (rig_now && rig_xray != rig_xray_drawn) ||
			   (rig_now && rig_selected_bone != rig_bone_drawn) {
				start := time.now()
				raster.draw(&view, &s, 0 if edit.on else selected)   // in edit mode the wire shows the shape
				raster.draw_ground_grid(&view, &s)
				if edit.on do edit_overlay(&view, &s)
				if rig_now {
					if n := scene.find_node(&s, selected); n != nil && !n.hidden {
						if rig_weights_on do raster.draw_rig_weights(&view, &s, n, rig_selected_bone)
						raster.draw_rig_overlay(&view, &s, n, rig_selected_bone)
					}
				}
				edit.changed = false
				drawn_selected = selected
				drawn_edit = s.edit_count
				rig_overlay_drawn = rig_now
				rig_bone_drawn = rig_selected_bone
				rig_weights_drawn = weights_now
				rig_xray_drawn = rig_xray
				changed = true
			}
		}
		if input.save_png {
			shots += 1
			name := fmt.tprintf("odinray-%03d.png", shots)
			if !save_png(name, pixels, w, h) do fmt.eprintf("odinray: could not write %s\n", name)
		}
		if time.since(status_at) > 500 * time.Millisecond || (edit.on && edit.grabbing) || focus_anim.active || paint_active.on || rig_weight_painting || sculpt_painting {
			status_at = time.now()
			mode: string
			switch {
			case !rendering:           mode = ""   // the frame time is for developers, not the status line
			case trace.done(&render):  mode = "Render finished."
			case:                      mode = fmt.tprintf("Rendering %d%%.", int(trace.progress(&render) * 100))
			}
			if time.diff(time.now(), notice_until) > 0 {
				status = notice
			} else if sculpt_now {
				if sculpt_painting {
					status = fmt.bprintf(status_buf[:], "%s   Sculpt: painting - release to finish the stroke", mode)
				} else {
					labels: [4]string = panellayout.SCULPT_BRUSH_LABELS
					brush := labels[int(sculpt_brush)]
					status = fmt.bprintf(status_buf[:], "%s   Sculpt %s: drag on terrain; Ctrl+Z undoes one stroke", mode, brush)
				}
			} else if paint_mode {
				paint_target := false
				if n := scene.find_node(&s, selected); n != nil && !n.hidden {
					if ref, is_mesh := mesh_ref_of(n); is_mesh && scene.find_mesh(&s, ref.mesh) != nil do paint_target = true
				}
				if !paint_target {
					status = fmt.bprintf(status_buf[:], "%s   Paint: select a model in the Scene list", mode)
				} else if paint_active.on {
					status = fmt.bprintf(status_buf[:], "%s   Paint: painting - release to finish the stroke", mode)
				} else {
					status = fmt.bprintf(status_buf[:], "%s   Paint: drag on the model to brush; Ctrl+Z undoes one stroke", mode)
				}
			} else if panel_tab == 5 && !edit.on {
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
		if raw.mouse_x != last_x || raw.mouse_y != last_y || raw.pressed || raw.released || raw.wheel != 0 {
			last_x, last_y = raw.mouse_x, raw.mouse_y
			changed = true   // the panel and modal show hover and presses
		}
		// The pointer shows the tool: a crosshair for brushes over the view, a move cross while
		// dragging a shape, the arrow everywhere else.
		pointer := platform.Pointer.Arrow
		if !over_panel {
			if (rig_mode && rig_weights_on) || paint_mode || sculpt_now {
				pointer = .Crosshair
			} else if grabbing {
				pointer = .Move
			}
		}
		platform.set_pointer(&win, pointer)
		if changed {   // the status line goes on a copy, so F12 saves the picture without it
			copy(screen, pixels)
			// The viewport outlines the selected shape itself; the raytraced picture gets a marker.
			if n := scene.find_node(&s, selected); n != nil && rendering do draw_marker(screen, w, h, s.camera, scene.node_world_xform(&s, n).position)
			if !rendering do draw_axes_marker(screen, w, h, s.camera)
			if !over_panel {
				if rig_mode && rig_weights_on {
					raster.draw_brush_mark(screen, w, h, int(input.mouse_x), int(input.mouse_y),
						int(math.round(rig_weight_size / 2)), 0x00FFFFFF)
				} else if paint_mode {
					raster.draw_brush_mark(screen, w, h, int(input.mouse_x), int(input.mouse_y),
						int(math.round(paint_size / 2)), 0x00FFFFFF)
				} else if sculpt_now {
					raster.draw_brush_mark(screen, w, h, int(input.mouse_x), int(input.mouse_y),
						int(math.round(sculpt_size / 2)), 0x00FFFFFF)
				}
			}
			// The status line in the panel's colours: a cream strip with a dark edge on top.
			bar_y := h - ui.GLYPH_H - 4
			ui.fill_rect(screen, w, h, 0, bar_y, ui.text_width(status) + 8, ui.GLYPH_H + 4, ui.COLORS.field)
			ui.fill_rect(screen, w, h, 0, bar_y, ui.text_width(status) + 8, 1, ui.COLORS.border)
			ui.draw_text(screen, w, h, 4, h - ui.GLYPH_H - 1, status, ui.COLORS.text)
			panel.framebuffer = screen
			panel.time = f32(time.duration_seconds(time.since(started)))
			panel.pointer = {int(raw.mouse_x), int(raw.mouse_y), raw.held, raw.pressed, raw.released, int(raw.wheel)}
			panel.modal = quit_prompt
			panel.modal_all = quit_prompt
			was := selected
			tab_before := panel_tab
			weights_before, xray_before := rig_weights_on, rig_xray
			weight_mode_before, bone_before := rig_weight_mode, rig_selected_bone
			sculpt_before, sculpt_brush_before := sculpt_mode, sculpt_brush
			selected = draw_panel(&panel, &s, &history, selected, unsaved.is_dirty(&s, &history, &save_mark))
			if edit_message != "" {
				notice = edit_message
				edit_message = ""
				notice_until = time.time_add(time.now(), 3 * time.Second)
				status_at = {}
			}
			if selected != was || panel_tab != tab_before ||
			   rig_weights_on != weights_before || rig_xray != xray_before ||
			   rig_weight_mode != weight_mode_before || rig_selected_bone != bone_before ||
			   sculpt_mode != sculpt_before || sculpt_brush != sculpt_brush_before {
				status_at = {}
			}
			if quit_prompt {
				quit_ctx.framebuffer = screen
				quit_ctx.w, quit_ctx.h = w, h
				quit_ctx.modal = false
				quit_ctx.pointer = {int(raw.mouse_x), int(raw.mouse_y), raw.held, raw.pressed, raw.released, int(raw.wheel)}
				switch draw_quit_dialog(&quit_ctx) {
				case .Save:
					saved, message := try_save(&s, notice_buf[:])
					notice = message
					notice_until = time.time_add(time.now(), 3 * time.Second)
					if saved {
						unsaved.mark_clean(&s, &history, &save_mark)
						quit_prompt = false
						quit_after = true
					} else {
						notice_until = time.time_add(time.now(), 3 * time.Second)
						status_at = {}
						redraw_next = true
					}
				case .Discard:
					quit_prompt = false
					quit_after = true
				case .Cancel:
					quit_prompt = false
					redraw_next = true
				case .None:
				}
			}
			platform.present(&win, screen)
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
