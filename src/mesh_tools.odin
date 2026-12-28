// SPDX-License-Identifier: GPL-2.0-or-later
// The mesh tools as Edit shape's buttons and a --do script both use them: each is one undo step.
package main

import "core:fmt"
import "core:math/linalg"
import "src:maths"
import "src:scene"

// Extrude, Inset, Flip and Subdivide are Face_Action's (hand.odin), which Again repeats.
Mesh_Tool :: enum {
	Delete, Smooth, Flat, Duplicate, Separate,                          // picked faces
	Loop_Cut, Split, Bevel, Fill_Hole, Bridge, Dissolve, Extend,        // picked edges
	Connect, Join,                                                      // picked points
	Weld, Quads, Triangles, Mirror, Round,                              // the whole mesh
}

// Use a tool on the picked parts of a mesh thing. picks becomes what is picked afterwards: nothing, or what
// the tool made. amount is Bevel's width or Extend's length; below 0 they choose by the picked edges' size.
// ok is false when the tool can't work on these parts, and then nothing has changed. message is temp memory.
mesh_tool :: proc(s: ^scene.Scene, history: ^scene.History, id: scene.Node_ID, tool: Mesh_Tool, picks: ^[dynamic]int, amount: f32 = -1) -> (message: string, ok: bool) {
	n := scene.find_node(s, id)
	if n == nil do return "", false
	ref, is_mesh := mesh_ref_of(n)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	if m == nil do return "", false
	from := history.at
	before := scene.mesh_edit_begin(s, ref.mesh)
	changed, keep := false, false   // keep: the picks are still right
	made: []int
	part: scene.Mesh
	switch tool {
	case .Delete:
		changed = scene.mesh_delete_faces(m, picks[:])
	case .Smooth, .Flat:
		for f in picks do m.faces[f].smooth = tool == .Smooth
		m.version += 1
		changed, keep = true, true
	case .Duplicate:
		made, changed = scene.mesh_duplicate_faces(m, picks[:])   // the copies stay picked, ready to drag away
	case .Separate:
		part, changed = scene.mesh_separate(m, picks[:])
	case .Loop_Cut:
		// A ring of quads through the first picked edge, cut through the middle.
		changed = scene.mesh_loop_cut(m, picks[0])
		if !changed do message = "Loop cut needs an edge between four-sided faces"
	case .Split:
		changed = scene.mesh_split_edges(m, picks[:])
	case .Bevel:
		// By itself a tenth of the first picked edge's length: visible, and well clear of the neighbours.
		width := amount if amount >= 0 else 0.1 * mesh_edge_length(m, picks[0])
		changed = scene.mesh_bevel_edges(m, picks[:], width)
		if !changed do message = "Bevel works on edges between two four-sided faces"
	case .Fill_Hole:
		changed = scene.mesh_fill_hole(m, picks[0])
		if !changed do message = "Fill hole needs an edge on the rim of a hole (an edge with a face on one side only)"
	case .Bridge:
		changed = len(picks) == 2 && scene.mesh_bridge(m, picks[0], picks[1])
		if !changed do message = "Bridge needs one edge on each of two holes with the same number of points"
	case .Dissolve:
		changed = scene.mesh_dissolve_edges(m, picks[:])
		if !changed do message = "Dissolve needs edges with a different face on each side"
	case .Extend:
		// Outwards in the faces' own plane, by itself by half the edges' length; drag on from there.
		out, length := maths.Vec3{}, f32(0)
		for e in picks {
			fi, k := scene.mesh_corner_face(m^, e)
			if fi < 0 do continue
			f := m.faces[fi]
			a := m.positions[m.corners[int(f.first) + k].vertex]
			b := m.positions[m.corners[int(f.first) + (k + 1) % int(f.count)].vertex]
			middle := maths.Vec3{}
			for j in 0 ..< f.count do middle += m.positions[m.corners[f.first + j].vertex]
			out += (a + b) / 2 - middle / f32(f.count)
			length += linalg.length(b - a)
		}
		step := amount if amount >= 0 else 0.5 * length / f32(len(picks))
		changed = linalg.length(out) > 1e-6 && scene.mesh_extrude_edges(m, picks[:], linalg.normalize(out) * step)
		if !changed do message = "Extend works on open edges (a face on one side only)"
	case .Connect:
		changed, keep = len(picks) == 2 && scene.mesh_connect_points(m, u32(picks[0]), u32(picks[1])), true
		if !changed do message = "Connect needs two points across one face, not already joined by an edge"
	case .Join:
		points := make([]u32, len(picks), context.temp_allocator)
		for p, i in picks do points[i] = u32(p)
		if kept := scene.mesh_join_points(m, points); kept >= 0 {   // the joined point stays picked
			made = make([]int, 1, context.temp_allocator)
			made[0] = kept
		}
		changed = true
	case .Weld:
		// Points closer than a thousandth of the model's size become one: imported models are
		// often split at every texture seam, and edits tear them apart there.
		lo, hi := scene.mesh_bounds(m^)
		gone := scene.mesh_weld(m, 0.001 * max(linalg.length(hi - lo), 1e-6))
		changed, ok = gone > 0, true
		message = fmt.tprintf("Weld joined %d points", gone)
	case .Quads:
		pairs := scene.mesh_tris_to_quads(m, nil)
		changed, ok = pairs > 0, true
		message = fmt.tprintf("%d pairs of triangles became four-sided faces", pairs)
	case .Triangles:
		changed, ok = scene.mesh_triangulate(m, nil), true
	case .Mirror:
		// The other half, across the shape's own middle (x = 0), joined along it.
		changed = scene.mesh_mirror(m, 0)
	case .Round:
		// One round of Catmull-Clark smoothing over the whole shape: corners soften, faces x4.
		changed = scene.mesh_smooth(m)
		if changed do for &f in m.faces do f.smooth = true   // a rounded shape is meant to look round, not faceted
	}
	if !changed {
		scene.mesh_destroy(&before)
		return message, ok
	}
	scene.mesh_edit_commit(s, history, ref.mesh, before)
	if tool == .Separate {
		// A new shape where the old one is: same parent, placing and material; one undo step.
		orig := scene.find_node(s, id)^
		name := fmt.tprintf("%s part", orig.name)
		nid := scene.add_node_step(s, history, name, scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(s, part)}), orig.xform.position, orig.material)
		nn := scene.find_node(s, nid)
		nn.xform, nn.parent = orig.xform, orig.parent
		history.edits[history.at - 1].after = scene.node_values(nn)
		history.edits[history.at - 1].before = scene.node_values(nn)
		history.edits[history.at - 1].before.hidden = true
		scene.one_action(history, from)
		message = fmt.tprintf("Separated into %s", name)
	}
	if !keep {
		clear(picks)
		append(picks, ..made)
	}
	return message, true
}

@(private = "file")
mesh_edge_length :: proc(m: ^scene.Mesh, edge: int) -> f32 {
	points := make([dynamic]u32, context.temp_allocator)
	scene.mesh_element_points(m^, .Edge, edge, &points)
	return linalg.length(m.positions[points[1]] - m.positions[points[0]]) if len(points) == 2 else 0
}

// Every point, edge or face of a mesh. An edge shared by two faces is listed once, by its first corner.
mesh_pick_all :: proc(m: ^scene.Mesh, kind: scene.Mesh_Element, out: ^[dynamic]int) {
	if kind != .Edge {
		for i in 0 ..< scene.mesh_element_count(m^, kind) do append(out, i)
		return
	}
	seen := make(map[[2]u32]bool, context.temp_allocator)
	for f in m.faces do for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex
		b := m.corners[f.first + (k + 1) % f.count].vertex
		key := [2]u32{min(a, b), max(a, b)}
		if key in seen do continue
		seen[key] = true
		append(out, int(f.first + k))
	}
}
