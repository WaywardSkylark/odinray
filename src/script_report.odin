// SPDX-License-Identifier: GPL-2.0-or-later
// What a script says by itself: a line for each thing it changed, and a warning for pieces that hang loose or run into
// each other. Whoever writes the script may not see the picture.
package main

import "core:fmt"
import "core:math/linalg"
import "core:strings"
import "src:scene"

// Note which thing the line changed. Going on to another one brings the last one's line.
@(private)
script_changed :: proc(sc: ^Script) {
	note :: proc(sc: ^Script, id: scene.Node_ID) {
		if id == sc.changed do return
		script_report(sc)
		sc.changed = id
	}
	named :: proc(sc: ^Script, word: int) -> scene.Node_ID {
		for n in sc.s.nodes do if !n.hidden && n.name == sc.words[word] do return n.id
		return 0
	}
	switch sc.words[0] {
	case "game", "list", "check", "view", "new", "remove", "pick", "grow", "shrink", "export", "optimize", "far":
	case "add", "copy", "rename": note(sc, named(sc, 2))
	case "import": note(sc, sc.imported)
	case "look", "wear": note(sc, named(sc, 1) if sc.words[1] != "faces" else sc.picked)
	case "shift", "extrude", "inset", "flip", "subdivide", "delete", "smooth", "flat", "duplicate",
		"loopcut", "split", "bevel", "fill", "bridge", "dissolve", "extend", "connect", "merge": note(sc, sc.picked)
	case "separate":
		note(sc, sc.picked)
		note(sc, named(sc, 1))
	case: note(sc, named(sc, 1))
	}
}

// The line of the thing that was changed last, and the warnings about it. later: those come after what the next command says.
@(private)
script_report :: proc(sc: ^Script, later := false) {
	id := sc.changed
	sc.changed = 0
	n := scene.find_node(sc.s, id)
	if n == nil || n.hidden || sc.json do return
	lo, hi, _ := node_bounds(sc.s, id)
	size := hi - lo
	pieces := make([dynamic]scene.Piece, context.temp_allocator)
	things := script_things(sc, id)
	if count := script_triangles(sc, things); count > REPORT_MOST {
		script_say(sc, "%s: %s x %s x %s, %d triangles, too many to look at its pieces", n.name, sheet_length(size.x), sheet_length(size.y), sheet_length(size.z), count)
		return
	}
	if !script_afford(sc, things) {
		if count := script_triangles(sc, things); count > 0 {
			script_say(sc, "%s: %s x %s x %s, %d triangles", n.name, sheet_length(size.x), sheet_length(size.y), sheet_length(size.z), count)
		}
		script_say_spent(sc)
		return
	}
	for part, i in things do script_pieces(sc, &pieces, part, i)
	if len(pieces) == 0 do return   // a lamp, or terrain: there is nothing to measure
	closed, volume := true, f32(0)
	for p in pieces {
		closed &= p.closed
		volume += p.volume
	}
	script_say(sc, "%s: %s x %s x %s, %d triangles, %s", n.name, sheet_length(size.x), sheet_length(size.y), sheet_length(size.z), scene.node_triangle_count(sc.s, id),
		fmt.tprintf("closed, volume %s", script_volume(volume)) if closed else "open")
	sc.told = id
	top := script_top(sc, id)
	_, is_group := scene.find_node(sc.s, top).kind.(scene.Group)
	if !later && !is_group {
		script_warn(sc, id, pieces[:])
		return
	}
	for had in sc.unwarned do if had == top do return
	append(&sc.unwarned, top)
}

// Three digits that count, however small it is.
@(private = "file")
script_volume :: proc(v: f32) -> string {
	return sheet_length(v) if v >= 0.1 || v == 0 else fmt.tprintf("%.3g", v)
}

// The warnings about a thing's pieces, or a group's, each once in a script.
@(private)
script_warn :: proc(sc: ^Script, id: scene.Node_ID, pieces: []scene.Piece = nil) {
	n := scene.find_node(sc.s, id)
	if n == nil || n.hidden || sc.json do return
	if pieces == nil && !script_afford(sc, script_things(sc, id)) {
		script_say_spent(sc)
		return
	}
	for f in script_compare(sc, id, pieces, in_report = true) {
		if !script_once(sc, f.key) do continue
		if sc.told != id do script_say(sc, "%s:", n.name)   // other things have been spoken of since
		sc.told = id
		script_say_fault(sc, f.fault)
	}
	if sc.spent >= script_allowance(sc) do script_say_spent(sc)
}

// What the lines of one script and their warnings may look at together, in steps of pieces_compare: about two seconds.
// Counted, not timed, so that a script says the same each time. `check` was asked for and has its own.
@(private = "file")
REPORT_STEPS :: 60_000_000
@(private = "file")
TRIANGLE_STEPS :: 100   // finding the pieces takes this for a triangle

@(private = "file")
script_allowance :: proc(sc: ^Script) -> int {
	return sc.allowance if sc.allowance > 0 else REPORT_STEPS
}

// Take what finding the things' pieces costs. False when there isn't enough: then it is all spent.
@(private = "file")
script_afford :: proc(sc: ^Script, things: []scene.Node_ID) -> bool {
	count := script_triangles(sc, things)
	if count > REPORT_MOST do return true   // nobody looks at those
	sc.spent += count * TRIANGLE_STEPS
	if sc.spent < script_allowance(sc) do return true
	sc.spent = script_allowance(sc)
	return false
}

@(private = "file")
script_say_spent :: proc(sc: ^Script) {
	if sc.spent_said do return
	sc.spent_said = true
	script_say(sc, "That is as much as a script's lines look at: from here on they give size and triangles only, and no warnings. `check` looks closer.")
}

@(private = "file")
script_once :: proc(sc: ^Script, key: string) -> bool {
	if key in sc.warned do return false
	sc.warned[strings.clone(key)] = true
	return true
}

@(private)
script_say_fault :: proc(sc: ^Script, f: Script_Fault) {
	script_say(sc, "  %d %s%s. %s", f.count, f.what, " (harmless)" if f.harmless else "", f.why)
}

// For `check`: each thing's warnings, in the order of ids. What lies between two things of a group stands by one of them.
@(private)
script_pieces_faults :: proc(sc: ^Script, ids: []scene.Node_ID) -> [][dynamic]Script_Fault {
	sc.told = 0
	out := make([][dynamic]Script_Fault, len(ids), context.temp_allocator)
	for &list in out do list.allocator = context.temp_allocator
	tops := make(map[scene.Node_ID]bool, context.temp_allocator)
	for id in ids {
		top := script_top(sc, id)
		if tops[top] do continue
		tops[top] = true
		compared: for f in script_compare(sc, top) {
			script_once(sc, f.key)
			for whose in f.things do for want, i in ids do if want == whose {
				append(&out[i], f.fault)
				continue compared
			}
		}
	}
	return out
}

// The outermost group a thing is in, or itself.
@(private = "file")
script_top :: proc(sc: ^Script, id: scene.Node_ID) -> scene.Node_ID {
	id := id
	for {
		parent := scene.find_node(sc.s, scene.find_node(sc.s, id).parent)
		if parent == nil do return id
		if _, is_group := parent.kind.(scene.Group); !is_group do return id
		id = parent.id
	}
}

@(private = "file")
script_things :: proc(sc: ^Script, id: scene.Node_ID) -> []scene.Node_ID {
	if _, is_group := scene.find_node(sc.s, id).kind.(scene.Group); is_group do return group_parts(sc.s, id)
	one := make([]scene.Node_ID, 1, context.temp_allocator)
	one[0] = id
	return one
}

@(private = "file")
script_pieces :: proc(sc: ^Script, out: ^[dynamic]scene.Piece, id: scene.Node_ID, number: int) {
	n := scene.find_node(sc.s, id)
	m: ^scene.Mesh
	made: scene.Mesh
	defer scene.mesh_destroy(&made)
	if ref, is_mesh := mesh_ref_of(n); is_mesh do m = scene.find_mesh(sc.s, ref.mesh)
	else if shape, is_shape := n.kind.(scene.Shape); is_shape {
		ok: bool
		if made, ok = scene.mesh_from_shape(shape, n.detail); ok do m = &made
	}
	if m == nil do return
	x := scene.node_world_xform(sc.s, n)
	scene.mesh_pieces(out, m, linalg.matrix4_from_trs(x.position, x.rotation, x.scale), number)
}

// How many triangles a thing's pieces are looked for in: about three seconds' worth.
@(private = "file")
REPORT_MOST :: 300_000

@(private = "file")
script_triangles :: proc(sc: ^Script, things: []scene.Node_ID) -> (count: int) {
	for id in things do count += scene.node_triangle_count(sc.s, id)
	return
}

@(private = "file")
Script_Warning :: struct { key: string, things: [2]scene.Node_ID, fault: Script_Fault }

// What the pieces of a thing, or of the things in a group, do to each other. known: its pieces, when they are at hand.
// in_report: out of the script's allowance. Temp memory.
@(private = "file")
script_compare :: proc(sc: ^Script, id: scene.Node_ID, known: []scene.Piece = nil, in_report := false) -> []Script_Warning {
	things := script_things(sc, id)
	out := make([dynamic]Script_Warning, context.temp_allocator)
	if len(things) == 0 do return nil
	faults: [dynamic]scene.Piece_Fault
	gave_up := script_triangles(sc, things) > REPORT_MOST
	if !gave_up {
		pieces := known
		if pieces == nil {
			found := make([dynamic]scene.Piece, context.temp_allocator)
			for part, i in things do script_pieces(sc, &found, part, i)
			pieces = found[:]
		}
		if in_report {
			left := script_allowance(sc) - sc.spent
			faults, gave_up = scene.pieces_compare(pieces, left, &left)
			sc.spent = script_allowance(sc) - left
			gave_up = false   // then all is spent, which is said
		} else do faults, gave_up = scene.pieces_compare(pieces)
	}
	for f in faults {
		a := scene.find_node(sc.s, things[f.a])
		w := Script_Warning{things = {a.id, a.id}}
		what: string
		if f.into {
			b := scene.find_node(sc.s, things[f.b])
			w.things[1] = b.id
			deep := fmt.tprintf("%s%s deep", "up to " if f.count > 1 else "", script_small(f.size))
			if a == b {
				names := script_group_names(sc, a, f.groups)
				what = fmt.tprintf("%s of %s that run into each other%s, %s", "pair of pieces" if f.count == 1 else "pairs of pieces", a.name, names, deep)
			} else do what = fmt.tprintf("%s %s %s, %s", fmt.tprintf("piece of %s", a.name) if f.count == 1 else fmt.tprintf("pieces of %s", a.name), "runs into" if f.count == 1 else "run into", b.name, deep)
			w.key = fmt.tprintf("into %d %d", min(int(a.id), int(b.id)), max(int(a.id), int(b.id)))
			w.fault = {f.count, what, "Fine when it is meant: what is inside is never seen.", true}
		} else {
			what = fmt.tprintf("%s of %s", "loose piece" if f.count == 1 else "loose pieces", a.name)
			if f.b >= 0 {
				b := scene.find_node(sc.s, things[f.b])
				what = fmt.tprintf("%s, %s%s from %s", what, "the nearest " if f.count > 1 else "", script_small(f.size), b.name if a != b else "the rest")
			} else do what = fmt.tprintf("%s, far from the rest", what)
			w.key = fmt.tprintf("loose %d", int(a.id))
			w.fault = {f.count, what, "Nothing holds it.", true}
		}
		append(&out, w)
	}
	if gave_up do append(&out, Script_Warning{fmt.tprintf("many %d", int(id)), {things[0], things[0]},
		{1, fmt.tprintf("thing too large to compare all its pieces: %s", scene.find_node(sc.s, id).name), "Some that hang loose or run into each other may not be named.", true}})
	return out[:]
}

@(private = "file")
script_small :: proc(v: f32) -> string {
	return sheet_length(v) if v >= 0.01 else fmt.tprintf("%.2g", v)
}

// " (rim and tyre)" when the two are of different groups with names, else "".
@(private = "file")
script_group_names :: proc(sc: ^Script, n: ^scene.Node, groups: [2]int) -> string {
	ref, _ := scene.mesh_of(n)
	m := scene.find_mesh(sc.s, ref)
	if m == nil || groups[0] == groups[1] || max(groups[0], groups[1]) >= len(m.groups) do return ""
	return fmt.tprintf(" (%s and %s)", m.groups[groups[0]], m.groups[groups[1]])
}
