// SPDX-License-Identifier: GPL-2.0-or-later
// --do SCRIPT: the window's tools from a text file, one command a line (docs/files.md, "Scripts").
// It changes the scene in memory only. Exports are kept ready and written by script_write once the
// whole script has run, so a mistake in it leaves every file as it was.
package main

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "src:focus"
import "src:games/quake3"
import "src:maths"
import "src:lib/savefile"
import "src:scene"
import "src:texture"

Script :: struct {
	s:       ^scene.Scene,
	h:       ^scene.History,
	w, h_px: int,                 // the picture's size, which `view` fits things into
	json:    bool,
	words:   [dynamic]string,     // the line's words, and the next one to read
	at:      int,
	why:     string,              // what is wrong with the line
	picked:  scene.Node_ID,       // the thing `pick` picked parts of
	kind:    scene.Mesh_Element,
	picks:   [dynamic]int,
	exports: [dynamic]Script_Export,
	viewed:  scene.Node_ID,       // the thing the last `view` fits, 0 for everything
	imported: scene.Node_ID,      // what the last `import` brought in
	changed: scene.Node_ID,       // the thing the last lines changed, which hasn't had its line yet
	told:    scene.Node_ID,       // whose line was the last one said
	unwarned: [dynamic]scene.Node_ID,   // changed things and groups whose warnings wait for the end
	warned:  map[string]bool,
	allowance: int,               // how much the lines and their warnings may look at, in steps; 0 is the usual
	spent:   int,                 // of it
	spent_said: bool,
	out:     strings.Builder,     // what the script says
	faults:  int,                 // problems `check` found
}

// A model as it was when the script exported it.
Script_Export :: struct {
	path:   string,
	files:  [dynamic]quake3.Zip_Entry,   // .md3: every file, by its name in a package
	mesh:   scene.Mesh,                  // the others
	look:   scene.Material,
	looks:  []scene.Material,            // each group's, when it has several
	placed: scene.Transform,
	note:   string,                      // what the export says of itself
}

script_destroy :: proc(sc: ^Script) {
	delete(sc.words)
	delete(sc.picks)
	for &e in sc.exports {
		delete(e.path)
		quake3.player_entries_free(&e.files)
		scene.mesh_destroy(&e.mesh)
		delete(e.looks)
		delete(e.note)
	}
	delete(sc.exports)
	delete(sc.unwarned)
	for said in sc.warned do delete(said)
	delete(sc.warned)
	strings.builder_destroy(&sc.out)
}

// Run a script's text. Stops at the first line that is wrong: message (temp memory) names it.
script_run :: proc(sc: ^Script, name, text: string) -> (message: string, ok: bool) {
	rest := text
	number := 0
	for line in strings.split_lines_iterator(&rest) {
		number += 1
		sc.why, sc.at = "", 0
		good := script_words(sc, line)
		if good && len(sc.words) > 0 {
			if sc.words[0] == "check" || sc.words[0] == "list" do script_report(sc, later = true)   // what was done comes before what it led to
			good = script_line(sc)
			if good && sc.at < len(sc.words) do good = script_fail(sc, "too much: %s", sc.words[sc.at])
			if good do script_changed(sc)
		}
		if !good do return fmt.tprintf("%s:%d: %s", name, number, sc.why), false
	}
	script_report(sc)
	for id in sc.unwarned do script_warn(sc, id)   // now that all the parts of a group are where they stay
	clear(&sc.unwarned)
	return "", true
}

// Write what the script exported.
script_write :: proc(sc: ^Script) -> (message: string, ok: bool) {
	for &e in sc.exports {
		note := e.note
		switch strings.to_lower(filepath.ext(e.path), context.temp_allocator) {
		case ".md3":
			dir := filepath.dir(e.path)
			for f in e.files {
				folder := dir
				if strings.has_prefix(f.name, "scripts/") {
					// The script belongs under the same game root as models/.
					plain, _ := strings.replace_all(e.path, "\\", "/", context.temp_allocator)
					if at := strings.last_index(fmt.tprintf("/%s", plain), "/models/"); at >= 0 do folder = plain[:at]
					folder, _ = filepath.join({folder, "scripts"}, context.temp_allocator)
					if os.make_directory_all(folder) != nil && !os.is_dir(folder) do return fmt.tprintf("could not make %s", folder), false
				}
				path, _ := filepath.join({folder, filepath.base(f.name)}, context.temp_allocator)
				if savefile.write(path, f.data) != nil do return fmt.tprintf("could not write %s", path), false
			}
		case ".glb":
			if ok, note = write_mesh_gltf(e.path, e.mesh, e.look, e.placed, e.looks); !ok do return fmt.tprintf("could not write %s: %s", e.path, note), false
		case:
			written, pictures := write_mesh_obj(e.path, e.mesh, e.looks)
			if !written || !pictures do return fmt.tprintf("could not write %s", e.path), false
		}
		if !sc.json do fmt.sbprintf(&sc.out, "wrote %s%s%s\n", e.path, ": " if note != "" else "", note)
	}
	return "", true
}

@(private = "file")
script_fail :: proc(sc: ^Script, format: string, args: ..any) -> bool {
	sc.why = fmt.tprintf(format, ..args)
	return false
}

// A line's words: "a name in quotes" is one, and # starts a comment.
@(private = "file")
script_words :: proc(sc: ^Script, line: string) -> bool {
	clear(&sc.words)
	rest := line
	for {
		rest = strings.trim_left_space(rest)
		if rest == "" || rest[0] == '#' do return true
		end: int
		if rest[0] == '"' {
			end = strings.index_byte(rest[1:], '"')
			if end < 0 do return script_fail(sc, "a quote is not closed")
			append(&sc.words, rest[1:][:end])
			end += 2
			if end < len(rest) && !strings.is_space(rune(rest[end])) do return script_fail(sc, "a space is missing after a quote")
		} else {
			end = strings.index_any(rest, " \t\r")
			if end < 0 do end = len(rest)
			append(&sc.words, rest[:end])
		}
		rest = rest[end:]
	}
}

@(private = "file")
script_word :: proc(sc: ^Script, what: string) -> (word: string, ok: bool) {
	if sc.at >= len(sc.words) do return "", script_fail(sc, "%s: %s is missing", sc.words[0], what)
	sc.at += 1
	return sc.words[sc.at - 1], true
}

// Whether the next word is this one; then it is read.
@(private = "file")
script_is :: proc(sc: ^Script, word: string) -> bool {
	if sc.at >= len(sc.words) || sc.words[sc.at] != word do return false
	sc.at += 1
	return true
}

@(private = "file")
script_more :: proc(sc: ^Script) -> bool { return sc.at < len(sc.words) }

FAR :: f32(100_000)       // no place or size is further out than this
SMALL :: f32(1e-4)        // no size is smaller

@(private = "file")
script_number :: proc(sc: ^Script, what: string, low := -FAR, high := FAR) -> (v: f32, ok: bool) {
	word := script_word(sc, what) or_return
	v, ok = strconv.parse_f32(word)
	if !ok || math.is_nan(v) do return 0, script_fail(sc, "%s: %s is no number: %s", sc.words[0], what, word)
	if v < low || v > high do return 0, script_fail(sc, "%s: %s goes from %v to %v, not %s", sc.words[0], what, low, high, word)
	return v, true
}

@(private = "file")
script_whole :: proc(sc: ^Script, what: string, low, high: int) -> (v: int, ok: bool) {
	word := script_word(sc, what) or_return
	v, ok = strconv.parse_int(word, 10)
	if !ok || v < low || v > high do return 0, script_fail(sc, "%s: %s is a whole number from %d to %d, not %s", sc.words[0], what, low, high, word)
	return v, true
}

@(private = "file")
script_vec :: proc(sc: ^Script, what: string, low := -FAR, high := FAR) -> (v: maths.Vec3, ok: bool) {
	for axis, i in ([3]string{"X", "Y", "Z"}) do v[i] = script_number(sc, fmt.tprintf("%s %s", what, axis), low, high) or_return
	return v, true
}

// A colour, 0 to 1 each.
@(private = "file")
script_colour :: proc(sc: ^Script, high: f32 = 1) -> (v: maths.Vec3, ok: bool) {
	for part, i in ([3]string{"red", "green", "blue"}) do v[i] = script_number(sc, part, 0, high) or_return
	return v, true
}

// The one thing with the next word's name.
@(private = "file")
script_thing :: proc(sc: ^Script) -> (id: scene.Node_ID, ok: bool) {
	name := script_word(sc, "a thing's name") or_return
	count: int
	id, count = script_find(sc, name)
	if count == 0 do return 0, script_fail(sc, "there is no %s; there is %s", name, script_names(sc))
	if count > 1 do return 0, script_fail(sc, "%d things are called %s: rename them in the window first", count, name)
	return id, true
}

// The names of what there is, for whoever can't see the scene.
@(private = "file")
script_names :: proc(sc: ^Script) -> string {
	MOST :: 30
	names := make([dynamic]string, context.temp_allocator)
	for n in sc.s.nodes do if !n.hidden do append(&names, n.name)
	if len(names) == 0 do return "nothing in the scene"
	list := strings.join(names[:min(len(names), MOST)], ", ", context.temp_allocator)
	return list if len(names) <= MOST else fmt.tprintf("%s and %d more", list, len(names) - MOST)
}

@(private = "file")
script_find :: proc(sc: ^Script, name: string) -> (id: scene.Node_ID, count: int) {
	for n in sc.s.nodes do if !n.hidden && n.name == name {
		id = n.id
		count += 1
	}
	return
}

@(private = "file")
script_new_name :: proc(sc: ^Script) -> (name: string, ok: bool) {
	name = script_word(sc, "a name") or_return
	if name == "" do return "", script_fail(sc, "%s: a name can't be empty", sc.words[0])
	if _, count := script_find(sc, name); count > 0 do return "", script_fail(sc, "there is a %s already", name)
	return name, true
}

// A thing that is a mesh, or becomes one as when its shape is edited in the window.
@(private = "file")
script_mesh :: proc(sc: ^Script) -> (id: scene.Node_ID, m: ^scene.Mesh, ok: bool) {
	id = script_thing(sc) or_return
	if !make_editable(sc.s, sc.h, id) do return 0, nil, script_fail(sc, "%s has no faces to edit", sc.words[sc.at - 1])
	ref, _ := mesh_ref_of(scene.find_node(sc.s, id))
	m = scene.find_mesh(sc.s, ref.mesh)
	if m == nil do return 0, nil, script_fail(sc, "%s has lost its mesh", sc.words[sc.at - 1])
	return id, m, true
}

@(private = "file")
script_set :: proc(sc: ^Script, id: scene.Node_ID, v: scene.Node_Values) -> bool {
	return scene.set_node(sc.s, sc.h, id, v)
}

// Turn, Tilt and roll in degrees, as the Shape tab's Turn and Tilt; the last two may be left out.
@(private = "file")
script_turn :: proc(sc: ^Script) -> (q: quaternion128, ok: bool) {
	angles: [3]f32
	names := [3]string{"turn", "tilt", "roll"}
	for &a, i in angles {
		if i > 0 && (!script_more(sc) || script_is_option(sc)) do break
		a = math.to_radians(script_number(sc, names[i], -720, 720) or_return)
	}
	return linalg.quaternion_from_euler_angle_y_f32(angles[0]) * linalg.quaternion_from_euler_angle_x_f32(angles[1]) * linalg.quaternion_from_euler_angle_z_f32(angles[2]), true
}

@(private = "file")
script_is_option :: proc(sc: ^Script) -> bool {
	switch sc.words[sc.at] {
	case "at", "turn", "sides", "wear": return true
	}
	return false
}

@(private = "file")
script_line :: proc(sc: ^Script) -> bool {
	s, h := sc.s, sc.h
	command := script_word(sc, "a command") or_return
	switch command {
	// Look
	case "game":
		code := script_word(sc, "a game code") or_return
		for key, i in scene.LEVEL_GAME_KEYS do if key == code {
			level := s.level
			level.game = i
			scene.set_level_settings(s, h, level)
			return true
		}
		return script_fail(sc, "unknown game %s", code)
	case "list":  return script_list(sc)
	case "check": return script_check(sc)
	case "view":
		s.camera.yaw = math.to_radians(script_number(sc, "yaw", -720, 720) or_return)
		s.camera.pitch = math.to_radians(script_number(sc, "pitch", -89, 89) or_return)
		only := script_thing(sc) or_return if script_more(sc) else 0
		lo, hi, seen := picture_bounds(s, only)
		if !seen do return script_fail(sc, "view: there is nothing to see")
		sc.viewed = only
		s.camera.target, s.camera.distance = focus.frame_camera(s.camera, lo, hi, sc.w, sc.h_px)

	// Make
	case "new":
		for i in 0 ..< len(s.nodes) do if !s.nodes[i].hidden do scene.remove_node(s, h, s.nodes[i].id)
		script_unpick(sc)
	case "add", "lathe": return script_add(sc)
	case "import": return script_import(sc)

	// Things
	case "move":
		id := script_thing(sc) or_return
		v := scene.node_values(scene.find_node(s, id))
		by := script_is(sc, "by")
		to := script_vec(sc, "place") or_return
		v.xform.position = v.xform.position + to if by else to
		return script_set(sc, id, v)
	case "turn":
		id := script_thing(sc) or_return
		v := scene.node_values(scene.find_node(s, id))
		v.xform.rotation = script_turn(sc) or_return
		return script_set(sc, id, v)
	case "scale":
		id := script_thing(sc) or_return
		v := scene.node_values(scene.find_node(s, id))
		v.xform.scale = script_number(sc, "scale", SMALL) or_return
		if script_more(sc) {
			sc.at -= 1
			v.xform.scale = script_vec(sc, "scale", SMALL) or_return
		}
		return script_set(sc, id, v)
	case "sides":
		id := script_thing(sc) or_return
		return script_sides(sc, id)
	case "rename":
		id := script_thing(sc) or_return
		scene.rename_step(s, h, id, script_new_name(sc) or_return)
	case "copy":
		id := script_thing(sc) or_return
		name := script_new_name(sc) or_return
		made := scene.duplicate_nodes(s, h, {id})
		if len(made) == 0 do return script_fail(sc, "%s can't be copied", sc.words[1])
		v := scene.node_values(scene.find_node(s, made[0]))
		v.xform.position = scene.find_node(s, id).xform.position   // not beside it, as in the window: move it from here
		script_set(sc, made[0], v)
		scene.rename_step(s, h, made[0], name)
	case "remove":
		scene.remove_node(s, h, script_thing(sc) or_return)
		script_unpick(sc)
	case "join":
		id, _ := script_mesh(sc) or_return
		if !script_more(sc) do return script_fail(sc, "join: the thing to join into %s is missing", sc.words[1])
		for script_more(sc) {
			other, _ := script_mesh(sc) or_return
			free := scene.find_node(s, id).parent == 0 && scene.find_node(s, other).parent == 0
			if !free || !attach_nodes(s, h, id, other) do return script_fail(sc, "%s can't join into %s: both have to stand free, not in a group, and not be one", sc.words[sc.at - 1], sc.words[1])
		}
		script_unpick(sc)

	// Looks
	case "look":
		id := script_faces(sc) or_return
		return script_look(sc, id)
	case "wear":
		id := script_faces(sc) or_return
		return script_wear(sc, id)

	// Finish
	case "fix":
		id, m := script_mesh(sc) or_return
		ref, _ := mesh_ref_of(scene.find_node(s, id))
		fix := CHECK_FIX
		fixable: scene.Mesh_Problems
		had, left := 0, 0
		for list, p in scene.mesh_check(m) do if len(list) > 0 && fix[p] != "" {
			fixable += {p}
			had += len(list)
		}
		if fixable != {} {
			_, left = mesh_fix_step(s, h, ref.mesh, fixable)
			script_unpick(sc)
		}
		fixed := max(had - left, 0)   // a repair can bring out a fault that was hidden
		if sc.json do return script_json(sc, struct { fix: string, fixed, left: int }{sc.words[1], fixed, left})
		script_say(sc, "%s: %d fixed, %d left", sc.words[1], fixed, left)
	case "unwrap":
		id, _ := script_mesh(sc) or_return
		ref, _ := mesh_ref_of(scene.find_node(s, id))
		if !scene.mesh_unwrap_step(s, h, ref.mesh) do return script_fail(sc, "%s can't be unwrapped", sc.words[1])
	case "optimize":
		id, _ := script_mesh(sc) or_return
		ref, _ := mesh_ref_of(scene.find_node(s, id))
		check_left_for(ref.mesh, add = true).optimize = true
	case "far":
		id, _ := script_mesh(sc) or_return
		ref, _ := mesh_ref_of(scene.find_node(s, id))
		check_left_for(ref.mesh, add = true).far = true
	case "simplify":
		id, m := script_mesh(sc) or_return
		share := script_number(sc, "share", 0.01, 1) or_return
		ref, _ := mesh_ref_of(scene.find_node(s, id))
		old := scene.mesh_edit_begin(s, ref.mesh)
		before, after := scene.mesh_simplify(m, share)
		scene.mesh_edit_commit(s, h, ref.mesh, old)
		script_unpick(sc)
		script_say(sc, "%s has %d of its %d triangles", sc.words[1], after, before)
	case "export": return script_export(sc)

	// Mesh
	case "pick": return script_pick(sc)
	case "grow", "shrink":
		m := script_picked(sc) or_return
		found: [dynamic]int
		defer delete(found)
		ok := scene.mesh_grow_selection(m, sc.kind, sc.picks[:], &found) if command == "grow" else scene.mesh_shrink_selection(m, sc.kind, sc.picks[:], &found)
		if !ok || len(found) == 0 do return script_fail(sc, "%s: nothing would be picked", command)
		clear(&sc.picks)
		append(&sc.picks, ..found[:])
	case "shift":
		m := script_picked(sc) or_return
		by := script_vec(sc, "way") or_return
		n := scene.find_node(s, sc.picked)^
		n.xform = scene.node_world_xform(s, &n)
		ref, _ := mesh_ref_of(&n)
		local := to_local_offset(&n, by)
		points := make([dynamic]u32, context.temp_allocator)
		seen := make([]bool, len(m.positions), context.temp_allocator)
		each := make([dynamic]u32, context.temp_allocator)
		for i in sc.picks {
			clear(&each)
			scene.mesh_element_points(m^, sc.kind, i, &each)
			for p in each do if !seen[p] {
				seen[p] = true
				append(&points, p)
			}
		}
		to := make([]maths.Vec3, len(points), context.temp_allocator)
		for p, i in points do to[i] = m.positions[p] + local
		scene.move_mesh_points(s, h, ref.mesh, points[:], to)
	case "extrude", "inset", "flip", "subdivide":
		m := script_picked(sc, .Face) or_return
		action := Face_Action.Extrude
		switch command {
		case "inset":     action = .Inset
		case "flip":      action = .Flip
		case "subdivide": action = .Subdivide
		}
		amount := script_number(sc, "length", 0) or_return if action == .Extrude && script_more(sc) else -1
		ref, _ := mesh_ref_of(scene.find_node(s, sc.picked))
		before := scene.mesh_edit_begin(s, ref.mesh)
		face_action_apply(m, sc.picks[:], action, amount)
		scene.mesh_edit_commit(s, h, ref.mesh, before)
		if action == .Subdivide do clear(&sc.picks)   // the faces are new ones
	case:
		for t in SCRIPT_TOOLS do if t.name == command {
			amount := f32(-1)
			new_name := ""
			if t.whole {
				id, _ := script_mesh(sc) or_return
				if id != sc.picked do script_unpick(sc)
				sc.picked = id
				clear(&sc.picks)
			} else do _ = script_picked(sc, t.kind) or_return
			if t.tool == .Separate do new_name = script_new_name(sc) or_return
			if t.amount && script_more(sc) do amount = script_number(sc, "length", 0) or_return
			said, ok := mesh_tool(s, h, sc.picked, t.tool, &sc.picks, amount)
			if !ok do return script_fail(sc, "%s: %s", command, said if said != "" else "it can't be done with these parts")
			if t.tool == .Separate do scene.rename_step(s, h, s.nodes[len(s.nodes) - 1].id, new_name)
			else if said != "" do script_say(sc, "%s", said)
			return true
		}
		return script_fail(sc, "there is no command %s", command)
	}
	return true
}

@(private = "file")
Script_Tool :: struct { name: string, tool: Mesh_Tool, kind: scene.Mesh_Element, amount, whole: bool }
@(private = "file", rodata)
SCRIPT_TOOLS := [?]Script_Tool{
	{name = "delete", tool = .Delete, kind = .Face}, {name = "smooth", tool = .Smooth, kind = .Face}, {name = "flat", tool = .Flat, kind = .Face},
	{name = "duplicate", tool = .Duplicate, kind = .Face}, {name = "separate", tool = .Separate, kind = .Face},
	{name = "loopcut", tool = .Loop_Cut, kind = .Edge}, {name = "split", tool = .Split, kind = .Edge}, {name = "bevel", tool = .Bevel, kind = .Edge, amount = true},
	{name = "fill", tool = .Fill_Hole, kind = .Edge}, {name = "bridge", tool = .Bridge, kind = .Edge}, {name = "dissolve", tool = .Dissolve, kind = .Edge},
	{name = "extend", tool = .Extend, kind = .Edge, amount = true}, {name = "connect", tool = .Connect, kind = .Point}, {name = "merge", tool = .Join, kind = .Point},
	{name = "weld", tool = .Weld, whole = true}, {name = "quads", tool = .Quads, whole = true}, {name = "triangles", tool = .Triangles, whole = true},
	{name = "mirror", tool = .Mirror, whole = true}, {name = "round", tool = .Round, whole = true},
}

@(private)
script_say :: proc(sc: ^Script, format: string, args: ..any) {
	if sc.json do return
	fmt.sbprintf(&sc.out, format, ..args)
	strings.write_byte(&sc.out, '\n')
}

@(private = "file")
script_unpick :: proc(sc: ^Script) {
	sc.picked = 0
	clear(&sc.picks)
}

// The mesh with picked parts, of this kind if the command wants one.
@(private = "file")
script_picked :: proc(sc: ^Script, want: Maybe(scene.Mesh_Element) = nil) -> (m: ^scene.Mesh, ok: bool) {
	names := [scene.Mesh_Element]string{.Point = "points", .Edge = "edges", .Face = "faces"}
	kind, any_kind := want.?
	n := scene.find_node(sc.s, sc.picked)
	if n == nil || n.hidden || len(sc.picks) == 0 || any_kind && kind != sc.kind {
		return nil, script_fail(sc, "%s: pick %s first", sc.words[0], names[kind] if any_kind else "something")
	}
	ref, _ := mesh_ref_of(n)
	m = scene.find_mesh(sc.s, ref.mesh)
	return m, m != nil
}

@(private = "file")
script_sides :: proc(sc: ^Script, id: scene.Node_ID) -> bool {
	shape, _ := scene.find_node(sc.s, id).kind.(scene.Shape)
	if !scene.shape_detail_applies(shape) do return script_fail(sc, "sides: only a sphere, cylinder, cone or torus that is no mesh yet has them")
	return scene.set_shape_segments(sc.s, sc.h, id, script_whole(sc, "sides", scene.SHAPE_DETAIL_MIN_SEGMENTS, scene.SHAPE_DETAIL_MAX_SEGMENTS) or_return)
}

// A thing, or 0 for the word faces: the picked ones.
@(private = "file")
script_faces :: proc(sc: ^Script) -> (id: scene.Node_ID, ok: bool) {
	if !script_is(sc, "faces") do return script_thing(sc)
	_ = script_picked(sc, .Face) or_return
	return 0, true
}

@(private = "file")
script_wear :: proc(sc: ^Script, id: scene.Node_ID) -> bool {
	other := script_thing(sc) or_return
	if id == 0 {
		scene.look_faces_step(sc.s, sc.h, sc.picked, sc.picks[:], scene.find_node(sc.s, other).material)
		return true
	}
	v := scene.node_values(scene.find_node(sc.s, id))
	v.material = scene.find_node(sc.s, other).material
	return script_set(sc, id, v)
}

// A look of the thing's own, or of the picked faces' when id is 0.
@(private = "file")
script_look :: proc(sc: ^Script, id: scene.Node_ID) -> bool {
	look := scene.Material{color = script_colour(sc) or_return, roughness = 0.6}
	for script_more(sc) {
		switch {
		case script_is(sc, "rough"): look.roughness = script_number(sc, "rough", 0, 1) or_return
		case script_is(sc, "metal"): look.metal = script_number(sc, "metal", 0, 1) or_return
		case script_is(sc, "glow"):  look.emission = script_colour(sc, 1000) or_return
		case script_is(sc, "picture"):
			file := script_word(sc, "a picture file") or_return
			path, err := filepath.abs(file, context.temp_allocator)
			if err != nil do path = file
			if _, ok, why := texture.texture_load(path); !ok do return script_fail(sc, "%s: %s", file, why)
			look.pattern = {kind = .Picture, picture = scene.picture_intern(path), scale = script_number(sc, "picture size", SMALL) or_return}
		case: return script_fail(sc, "look: rough, metal, glow or picture, not %s", sc.words[sc.at])
		}
	}
	from := sc.h.at
	material := scene.add_material_step(sc.s, sc.h, look)
	if id == 0 do scene.look_faces_step(sc.s, sc.h, sc.picked, sc.picks[:], material)
	else {
		v := scene.node_values(scene.find_node(sc.s, id))
		v.material = material
		script_set(sc, id, v)
	}
	scene.one_action(sc.h, from)
	return true
}

@(private = "file")
script_add :: proc(sc: ^Script) -> bool {
	kind: scene.Node_Kind
	name: string
	lathed: scene.Mesh
	defer scene.mesh_destroy(&lathed)
	if sc.words[0] == "lathe" {
		name = script_new_name(sc) or_return
		sides := script_whole(sc, "sides", scene.SHAPE_DETAIL_MIN_SEGMENTS, scene.SHAPE_DETAIL_MAX_SEGMENTS) or_return
		outline := make([dynamic][2]f32, context.temp_allocator)
		for script_more(sc) && !script_is_option(sc) {
			word := script_word(sc, "a point") or_return
			comma := strings.index_byte(word, ',')
			r, ok_r := strconv.parse_f32(word[:max(comma, 0)])
			y, ok_y := strconv.parse_f32(word[comma + 1:])
			if comma < 0 || !ok_r || !ok_y || !(r >= 0 && r <= FAR && abs(y) <= FAR) do return script_fail(sc, "lathe: a point is RADIUS,HEIGHT, not %s", word)
			append(&outline, [2]f32{r, y})
		}
		ok: bool
		if lathed, ok = scene.mesh_lathe(outline[:], sides); !ok do return script_fail(sc, "lathe: the outline needs two points or more, not all on the axis")
	} else {
		what := script_word(sc, "a shape") or_return
		name = script_new_name(sc) or_return
		size :: proc(sc: ^Script, what: string) -> (f32, bool) { return script_number(sc, what, SMALL) }
		switch what {
		case "box":      kind = scene.Shape(scene.Box{size = script_vec(sc, "size", SMALL) or_return})
		case "sphere":   kind = scene.Shape(scene.Sphere{radius = size(sc, "radius") or_return})
		case "cylinder": kind = scene.Shape(scene.Cylinder{radius = size(sc, "radius") or_return, height = size(sc, "height") or_return})
		case "cone":     kind = scene.Shape(scene.Cone{radius = size(sc, "radius") or_return, height = size(sc, "height") or_return})
		case "torus":    kind = scene.Shape(scene.Torus{major = size(sc, "radius") or_return, minor = size(sc, "thickness") or_return})
		case: return script_fail(sc, "add: box, sphere, cylinder, cone or torus, not %s", what)
		}
	}
	from := sc.h.at
	if kind == nil {
		kind = scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(sc.s, lathed)})
		lathed = {}
	}
	id := scene.add_node_with_look(sc.s, sc.h, name, kind, {}, {color = {0.78, 0.74, 0.68}, roughness = 0.6})
	for script_more(sc) {
		v := scene.node_values(scene.find_node(sc.s, id))
		switch {
		case script_is(sc, "at"):
			v.xform.position = script_vec(sc, "place") or_return
			script_set(sc, id, v)
		case script_is(sc, "turn"):
			v.xform.rotation = script_turn(sc) or_return
			script_set(sc, id, v)
		case script_is(sc, "sides"): script_sides(sc, id) or_return
		case script_is(sc, "wear"):  script_wear(sc, id) or_return
		case: return script_fail(sc, "%s: at, turn, sides or wear, not %s", sc.words[0], sc.words[sc.at])
		}
	}
	scene.one_action(sc.h, from)
	return true
}

// A model from a file. Without a place it stands on the ground in the middle, as with --import.
@(private = "file")
script_import :: proc(sc: ^Script) -> bool {
	path := script_word(sc, "a file") or_return
	name := ""
	if script_more(sc) && !script_is_option(sc) do name = script_new_name(sc) or_return
	switch strings.to_lower(filepath.ext(path), context.temp_allocator) {
	case ".map", ".bsp", ".t3d", ".unr", ".ut2": return script_fail(sc, "import: a model, not the level %s", path)
	}
	from := sc.h.at
	id, message := import_model(sc.s, sc.h, path)
	if id == 0 do return script_fail(sc, "import: %s: %s", path, message)
	n := scene.find_node(sc.s, id)
	if _, count := script_find(sc, n.name); name == "" && count > 1 do name = free_thing_name(sc.s, n.name)
	if name != "" do scene.rename_step(sc.s, sc.h, id, name)
	v := scene.node_values(scene.find_node(sc.s, id))
	v.xform.position.xz = 0
	for script_more(sc) {
		switch {
		case script_is(sc, "at"):   v.xform.position = script_vec(sc, "place") or_return
		case script_is(sc, "turn"): v.xform.rotation = script_turn(sc) or_return
		case: return script_fail(sc, "import: at or turn, not %s", sc.words[sc.at])
		}
	}
	script_set(sc, id, v)
	scene.one_action(sc.h, from)
	sc.imported = id
	if message != "" && !sc.json do script_say(sc, "%s: %s", scene.find_node(sc.s, id).name, message)
	return true
}

@(private = "file")
script_pick :: proc(sc: ^Script) -> bool {
	id, m := script_mesh(sc) or_return
	kind: scene.Mesh_Element
	switch script_word(sc, "faces, edges or points") or_return {
	case "faces":  kind = .Face
	case "edges":  kind = .Edge
	case "points": kind = .Point
	case: return script_fail(sc, "pick: faces, edges or points, not %s", sc.words[sc.at - 1])
	}
	n := scene.find_node(sc.s, id)^
	n.xform = scene.node_world_xform(sc.s, &n)
	every := make([dynamic]int, context.temp_allocator)
	mesh_pick_all(m, kind, &every)
	found := make([dynamic]int, context.temp_allocator)
	how := script_word(sc, "which ones") or_return
	switch how {
	case "all": append(&found, ..every[:])
	case "facing":
		if kind != .Face do return script_fail(sc, "pick: only faces are facing a way")
		way := script_vec(sc, "way") or_return
		if linalg.length(way) < 1e-6 do return script_fail(sc, "pick: 0 0 0 is no way to face")
		within := math.cos(math.to_radians((script_number(sc, "degrees", 0, 180) or_return) if script_more(sc) else 45)) - 1e-5
		for f in every do if linalg.dot(script_facing(&n, m, f), linalg.normalize(way)) >= within do append(&found, f)
	case "within":
		lo := script_vec(sc, "corner") or_return
		hi := script_vec(sc, "other corner") or_return
		lo, hi = linalg.min(lo, hi) - 1e-4, linalg.max(lo, hi) + 1e-4
		points := make([dynamic]u32, context.temp_allocator)
		next: for i in every {
			clear(&points)
			scene.mesh_element_points(m^, kind, i, &points)
			for p in points {
				at := to_world(&n, m.positions[p])
				for v, axis in at do if v < lo[axis] || v > hi[axis] do continue next
			}
			append(&found, i)
		}
	case "open", "sharp":
		if kind != .Edge do return script_fail(sc, "pick: only edges are %s", how)
		// Up to two faces beside each edge, by its two points.
		beside := make(map[[2]u32][3]int, context.temp_allocator)   // the count, then the faces
		key :: proc(m: ^scene.Mesh, corner: int, first, count: u32) -> [2]u32 {
			a, b := m.corners[corner].vertex, m.corners[first + (u32(corner) - first + 1) % count].vertex
			return {min(a, b), max(a, b)}
		}
		for f, fi in m.faces do for k in 0 ..< u32(f.count) {
			e := key(m, int(u32(f.first) + k), u32(f.first), u32(f.count))
			b := beside[e]
			if b[0] < 2 do b[1 + b[0]] = fi
			b[0] += 1
			beside[e] = b
		}
		over := math.cos(math.to_radians(script_number(sc, "degrees", 0, 180) or_return)) if how == "sharp" else 0
		for i in every {
			fi, _ := scene.mesh_corner_face(m^, i)
			b := beside[key(m, i, u32(m.faces[fi].first), u32(m.faces[fi].count))]
			if how == "open" && b[0] == 1 do append(&found, i)
			if how == "sharp" && b[0] == 2 && linalg.dot(script_facing(&n, m, b[1]), script_facing(&n, m, b[2])) < over - 1e-5 do append(&found, i)
		}
	case: return script_fail(sc, "pick: all, facing, within, open or sharp, not %s", how)
	}
	if len(found) == 0 {
		lo, hi, _ := node_bounds(sc.s, id)
		return script_fail(sc, "pick: none of the %d %s of %s; it reaches from %.3f %.3f %.3f to %.3f %.3f %.3f", len(every), sc.words[2], n.name, lo.x, lo.y, lo.z, hi.x, hi.y, hi.z)
	}
	sc.picked, sc.kind = id, kind
	clear(&sc.picks)
	append(&sc.picks, ..found[:])
	return true
}

// Which way a face of a placed thing looks in the scene.
@(private = "file")
script_facing :: proc(n: ^scene.Node, m: ^scene.Mesh, face: int) -> maths.Vec3 {
	way := linalg.quaternion_mul_vector3(n.xform.rotation, scene.mesh_face_normal(m^, face) / n.xform.scale)
	return linalg.normalize0(way)
}

// What a scene's lengths are in; an .md3 holds 32 for each.
@(private = "file")
SCRIPT_UNIT :: "scene units"

@(private = "file")
Script_Thing :: struct {
	name, kind:       string,
	place, low, high: maths.Vec3,
	triangles:        int,
	color:            maths.Vec3,
	rough, metal:     f32,
	picture:          string `json:"picture,omitempty"`,
	looks:            int,   // the above is the first
}

@(private = "file")
script_list :: proc(sc: ^Script) -> bool {
	only := script_thing(sc) or_return if script_more(sc) else 0
	things := make([dynamic]Script_Thing, context.temp_allocator)
	for &n in sc.s.nodes {
		if n.hidden || only != 0 && n.id != only do continue
		t := Script_Thing{name = n.name, place = scene.node_world_xform(sc.s, &n).position, triangles = scene.node_triangle_count(sc.s, n.id)}
		t.kind = "marker"
		#partial switch k in n.kind {
		case scene.Shape:
			switch _ in k {
			case scene.Sphere:      t.kind = "sphere"
			case scene.Box:         t.kind = "box"
			case scene.Cylinder:    t.kind = "cylinder"
			case scene.Cone:        t.kind = "cone"
			case scene.Torus:       t.kind = "torus"
			case scene.Plane:       t.kind = "plane"
			case scene.Heightfield: t.kind = "terrain"
			case scene.Mesh_Ref:    t.kind = "mesh"
			}
		case scene.CSG_Op: t.kind = "boolean"
		case scene.Group:  t.kind = "group"
		case scene.Lamp:   t.kind = "lamp"
		}
		if lo, hi, ok := node_bounds(sc.s, n.id); ok do t.low, t.high = lo, hi
		if i := int(n.material); i >= 0 && i < len(sc.s.materials) {
			m := sc.s.materials[i]
			t.color, t.rough, t.metal = m.color, m.roughness, m.metal
			if m.pattern.kind == .Picture do t.picture = scene.picture_name(m.pattern.picture)
		}
		t.looks = len(scene.node_looks(sc.s, &n))
		append(&things, t)
	}
	if sc.json do return script_json(sc, struct { unit: string, things: []Script_Thing }{SCRIPT_UNIT, things[:]})
	for t in things {
		size := t.high - t.low
		script_say(sc, "%s: %s at %v %v %v, %.3f x %.3f x %.3f %s, %d triangles, look %.2f %.2f %.2f rough %.2f metal %.2f%s%s%s", t.name, t.kind, t.place.x, t.place.y, t.place.z,
			size.x, size.y, size.z, SCRIPT_UNIT, t.triangles, t.color.r, t.color.g, t.color.b, t.rough, t.metal, " picture " if t.picture != "" else "", t.picture, fmt.tprintf(" and %d more", t.looks - 1) if t.looks > 1 else "")
	}
	return true
}

@(private)
Script_Fault :: struct { count: int, what, why: string, harmless: bool }   // harmless: an export doesn't wait for it
@(private = "file")
Script_Check :: struct { name: string, triangles: int, faults: []Script_Fault }

// What the Check box lists for a thing, and what Quake III would refuse of it.
@(private = "file")
script_faults :: proc(sc: ^Script, n: ^scene.Node, m: ^scene.Mesh, row: Export_Row, look_for: scene.Mesh_Problems) -> []Script_Fault {
	faults := make([dynamic]Script_Fault, context.temp_allocator)
	one, many, why := CHECK_ONE, CHECK_MANY, CHECK_WHY
	for list, p in scene.mesh_check(m) do if len(list) > 0 && p in look_for {
		append(&faults, Script_Fault{len(list), one[p] if len(list) == 1 else many[p], why[p], p not_in CHECK_EXPORT})
	}
	ref, is_mesh := mesh_ref_of(n)
	if over := check_over(sc.s, n, m, ref.mesh, row); over.count > 0 && (is_mesh || !over.splits) {   // a plain shape is split by itself
		what, about := check_over_text(over, false, model_game(sc.s.level.game))
		append(&faults, Script_Fault{over.count, strings.trim_left(what, "0123456789 "), about, false})
	}
	return faults[:]
}

@(private = "file")
script_check :: proc(sc: ^Script) -> bool {
	ids := make([dynamic]scene.Node_ID, context.temp_allocator)
	named := script_more(sc)
	for script_more(sc) {
		id := script_thing(sc) or_return
		if _, is_group := scene.find_node(sc.s, id).kind.(scene.Group); is_group {
			parts := group_parts(sc.s, id)
			if len(parts) == 0 do return script_fail(sc, "check: %s has nothing in it with faces", sc.words[sc.at - 1])
			append(&ids, ..parts)
		} else do append(&ids, id)
	}
	if !named do for &n in sc.s.nodes do if !n.hidden && can_edit_shape(&n) do append(&ids, n.id)
	checks := make([dynamic]Script_Check, context.temp_allocator)
	loose := script_pieces_faults(sc, ids[:])
	for id, i in ids {
		n := scene.find_node(sc.s, id)
		m, owned := export_mesh_of(sc.s, n)
		if m == nil do return script_fail(sc, "check: %s has no faces to check", n.name)
		faults := script_faults(sc, n, m, .Package, ~{})
		if owned do scene.mesh_destroy(m)
		for f in faults do if !f.harmless do sc.faults += 1
		if len(loose[i]) > 0 do faults = slice.concatenate([][]Script_Fault{faults, loose[i][:]}, context.temp_allocator)
		append(&checks, Script_Check{n.name, scene.node_triangle_count(sc.s, id), faults})
	}
	if sc.json do return script_json(sc, struct { checks: []Script_Check }{checks[:]})
	for c in checks {
		script_say(sc, "%s: %d triangles%s", c.name, c.triangles, ", nothing wrong with it" if len(c.faults) == 0 else ":")
		for f in c.faults do script_say_fault(sc, f)
	}
	return true
}

// One JSON document a line.
@(private = "file")
script_json :: proc(sc: ^Script, v: any) -> bool {
	data, err := json.marshal(v, allocator = context.temp_allocator)
	if err != nil do return script_fail(sc, "%s: it can't be written as JSON", sc.words[0])
	strings.write_bytes(&sc.out, data)
	strings.write_byte(&sc.out, '\n')
	return true
}

@(private = "file")
script_export :: proc(sc: ^Script) -> bool {
	id := script_thing(sc) or_return
	path := script_word(sc, "a file") or_return
	anyway := script_is(sc, "anyway")
	ext := strings.to_lower(filepath.ext(path), context.temp_allocator)
	if ext != ".md3" && ext != ".glb" && ext != ".obj" do return script_fail(sc, "export: a file ending in .md3, .glb or .obj, not %s", path)
	if dir := filepath.dir(path); dir != "" && !os.is_dir(dir) do return script_fail(sc, "export: there is no folder %s", dir)
	n := scene.find_node(sc.s, id)
	row := Export_Row.Package if ext == ".md3" else .Model_GLTF
	// as the window asks before an export
	sound :: proc(sc: ^Script, n: ^scene.Node, m: ^scene.Mesh, row: Export_Row, look_for: scene.Mesh_Problems) -> bool {
		faults := script_faults(sc, n, m, row, look_for)
		if len(faults) == 0 do return true
		return script_fail(sc, "export: %s has %d %s. Mend it, or say anyway after the file", n.name, faults[0].count, faults[0].what)
	}
	m, owned := export_mesh_of(sc.s, n)
	joined: scene.Mesh
	defer scene.mesh_destroy(&joined)
	_, is_group := n.kind.(scene.Group)
	if is_group {
		why: string
		if joined, why = group_mesh(sc.s, n); why != "" do return script_fail(sc, "export: %s", why)
		m = &joined
		// Each part for itself: two that touch are not one surface with a fault.
		if !anyway do for id in group_parts(sc.s, n.id) {
			part := scene.find_node(sc.s, id)
			pm, part_owned := export_mesh_of(sc.s, part)
			defer if part_owned do scene.mesh_destroy(pm)
			sound(sc, part, pm, .Model_GLTF, CHECK_EXPORT) or_return
		}
	}
	if m == nil do return script_fail(sc, "export: %s can't be a model", n.name)
	defer if owned do scene.mesh_destroy(m)
	if !anyway do sound(sc, n, m, row, {} if is_group else CHECK_EXPORT) or_return
	e: Script_Export
	if ext == ".md3" {
		// Its pictures are named from the package's top folder, which holds models/.
		stem, _ := strings.replace_all(path[:len(path) - len(ext)], "\\", "/", context.temp_allocator)
		if at := strings.last_index(fmt.tprintf("/%s", stem), "/models/"); at >= 0 do stem = stem[at:]
		else do stem = filepath.base(stem)
		ok: bool
		why: string
		if e.files, ok, why = model_files(sc.s, n, m, stem); !ok do return script_fail(sc, "export: %s", why)
		if why != "" && sc.json do fmt.eprintf("%s\n", why)
		e.note = strings.clone(why)
	} else {
		e.mesh, e.look, e.placed = scene.mesh_clone(m^), mesh_look(sc.s, n, m^), scene.node_world_xform(sc.s, n)
		e.looks = slice.clone(mesh_looks(sc.s, n, m))
	}
	e.path = strings.clone(path)
	append(&sc.exports, e)
	return true
}

// --do from the command line: run the file (- is standard input), write its exports and say what it said.
do_script :: proc(s: ^scene.Scene, path: string, as_json: bool, w, h: int) -> (faulty: bool, viewed: scene.Node_ID, ok: bool) {
	text: []u8
	err: os.Error
	if path == "-" do text, err = os.read_entire_file(os.stdin, context.allocator)
	else do text, err = os.read_entire_file(path, context.allocator)
	defer delete(text)
	if err != nil {
		fmt.eprintf("odinray: could not read %s\n", path)
		return
	}
	history: scene.History
	defer scene.history_destroy(&history)
	sc := Script{s = s, h = &history, json = as_json, w = w, h_px = h}
	defer script_destroy(&sc)
	message: string
	message, ok = script_run(&sc, path if path != "-" else "standard input", string(text))
	if ok do message, ok = script_write(&sc)
	fmt.print(strings.to_string(sc.out))
	if !ok do fmt.eprintf("odinray: %s\n", message)
	return sc.faults > 0, sc.viewed, ok
}
