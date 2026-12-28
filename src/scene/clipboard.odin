// SPDX-License-Identifier: GPL-2.0-or-later
// Cut, copy, paste and duplicate for things. A copy is a small scene of its own: the copied things
// and everything inside them, each free-standing one at its place in the world, with its own
// meshes, so a paste never shares a mesh or a height grid with what it came from.
package scene

import "core:math/linalg"
import "core:slice"
import "core:strings"

// Where a thing is relative to a parent placed at `parent` in the world: the inverse of compose.
relative_to :: proc(parent, world: Transform) -> Transform {
	turn := linalg.quaternion_inverse(parent.rotation)
	scale := Vec3{1, 1, 1}
	for i in 0 ..< 3 do if parent.scale[i] != 0 do scale[i] = 1 / parent.scale[i]
	return {
		position = linalg.quaternion_mul_vector3(turn, world.position - parent.position) * scale,
		rotation = linalg.normalize(linalg.quaternion_mul_quaternion(turn, world.rotation)),
		scale    = world.scale * scale,
	}
}

// Copy things into a new clip scene (free it with destroy). Things inside another copied thing
// come along once, inside it; a jump pad or teleporter brings its arrival, as Delete takes it.
// An empty clip when none of the ids is a shown thing.
copy_nodes :: proc(s: ^Scene, ids: []Node_ID) -> (clip: Scene) {
	picked := make(map[Node_ID]bool, context.temp_allocator)
	for id in ids {
		n := find_node(s, id)
		if n == nil || n.hidden do continue
		picked[id] = true
		if t := link_target(n^); t != 0 && find_node(s, t) != nil && !find_node(s, t).hidden do picked[t] = true
	}
	inside_picked :: proc(s: ^Scene, picked: map[Node_ID]bool, n: ^Node) -> bool {
		p := find_node(s, n.parent)
		for k := 0; p != nil && k < len(s.nodes); k += 1 {
			if picked[p.id] do return true
			p = find_node(s, p.parent)
		}
		return false
	}
	old_ids := make([dynamic]Node_ID, context.temp_allocator)   // old_ids[k]: the id clip node k+1 had in s
	keep :: proc(s: ^Scene, clip: ^Scene, old_ids: ^[dynamic]Node_ID, n: ^Node, parent: Node_ID, world: Transform) {
		append(old_ids, n.id)
		kept := n^
		kept.id = Node_ID(len(clip.nodes) + 1)
		kept.parent = parent
		kept.name = strings.clone(n.name)
		kept.tag = strings.clone(n.tag if parent != 0 else "")
		if parent == 0 do kept.xform = world
		if hf, ok := as_heightfield(n^); ok {
			hf.samples = slice.clone(hf.samples)
			kept.kind = Shape(hf)
		} else if shape, is_shape := n.kind.(Shape); is_shape {
			if ref, is_mesh := shape.(Mesh_Ref); is_mesh {
				if m := find_mesh(s, ref.mesh); m != nil do kept.kind = Shape(Mesh_Ref{add_mesh(clip, mesh_clone(m^))})
			}
		}
		append(&clip.nodes, kept)
		for i in 0 ..< len(s.nodes) do if s.nodes[i].parent == n.id && !s.nodes[i].hidden {
			keep(s, clip, old_ids, &s.nodes[i], kept.id, {})
		}
	}
	for i in 0 ..< len(s.nodes) {
		n := &s.nodes[i]
		if !picked[n.id] || inside_picked(s, picked, n) do continue
		keep(s, &clip, &old_ids, n, 0, node_world_xform(s, n))
	}
	relink(&clip, old_ids[:])
	return
}

// A jump pad's or teleporter's arrival renumbered from the ids things had before into their new
// ones; one that did not come along becomes none.
@(private = "file")
relink :: proc(s: ^Scene, old_ids: []Node_ID) {
	for &n in s.nodes {
		old := link_target(n)
		if old == 0 do continue
		new_id := Node_ID(0)
		for id, k in old_ids do if id == old { new_id = s.nodes[k].id; break }
		#partial switch &k in n.kind {
		case Jump_Pad:   k.landing = new_id
		case Teleporter: k.destination = new_id
		}
	}
}

// Put a clip's things into the scene as one undo step, under `parent` (0 for none; a removed
// parent counts as none) and where they were in the world. Returns the new free-standing things,
// in the temp allocator; nothing for an empty clip.
paste_nodes :: proc(s: ^Scene, h: ^History, clip: ^Scene, parent: Node_ID) -> []Node_ID {
	if len(clip.nodes) == 0 do return nil
	parent := parent
	if p := find_node(s, parent); p == nil || p.hidden do parent = 0
	under := node_world_xform(s, find_node(s, parent)) if parent != 0 else IDENTITY
	from := h.at
	drop_undone(h)
	tops := make([dynamic]Node_ID, context.temp_allocator)
	new_ids := make([dynamic]Node_ID, context.temp_allocator)   // new_ids[k]: the id clip node k+1 got
	for c in clip.nodes {   // parents come before their children in a clip
		kind := c.kind
		if hf, ok := as_heightfield(c); ok {
			hf.samples = slice.clone(hf.samples)
			kind = Shape(hf)
		} else if shape, is_shape := c.kind.(Shape); is_shape {
			if ref, is_mesh := shape.(Mesh_Ref); is_mesh {
				if m := find_mesh(clip, ref.mesh); m != nil {
					copy := mesh_clone(m^)
					for &look in copy.group_look do if int(look) > len(s.materials) do look = 0   // a clip from another scene
					kind = Shape(Mesh_Ref{add_mesh(s, copy)})
				}
			}
		}
		material := c.material if int(c.material) < len(s.materials) else 0   // a clip from another scene
		id := add_node(s, c.name, kind, {}, material)
		append(&new_ids, id)
		n := find_node(s, id)
		n.tag = strings.clone(c.tag)
		n.reference, n.game_surface, n.detail = c.reference, c.game_surface, c.detail
		if c.parent == 0 {
			n.parent = parent
			n.xform = relative_to(under, c.xform) if parent != 0 else c.xform
			append(&tops, id)
		} else {
			n.parent = new_ids[int(c.parent) - 1]
			n.xform = c.xform
		}
		after := node_values(n)
		before := after
		before.hidden = true
		append(&h.edits, Edit{node = id, before = before, after = after})
		h.at += 1
	}
	// Links: renumbered by hand, since the new things are not numbered from 1.
	for id in new_ids {
		n := find_node(s, id)
		old := link_target(n^)
		if old == 0 do continue
		target := new_ids[int(old) - 1] if int(old) <= len(new_ids) else 0
		#partial switch &k in n.kind {
		case Jump_Pad:   k.landing = target
		case Teleporter: k.destination = target
		}
		h.edits[from + int(id - new_ids[0])].after = node_values(n)
	}
	one_action(h, from)
	return tops[:]
}

DUPLICATE_OFFSET :: Vec3{0.5, 0, 0.5}   // how far a duplicate sits from its original, so both show

// Copy things and paste the copy beside them, a little off, under the same parent as the first.
// One undo step.
duplicate_nodes :: proc(s: ^Scene, h: ^History, ids: []Node_ID) -> []Node_ID {
	clip := copy_nodes(s, ids)
	defer destroy(&clip)
	for &n in clip.nodes do if n.parent == 0 do n.xform.position += DUPLICATE_OFFSET
	parent := Node_ID(0)
	if len(ids) > 0 do if n := find_node(s, ids[0]); n != nil do parent = n.parent
	return paste_nodes(s, h, &clip, parent)
}

// Remove things as one undo step, as Delete does for each. False when none was there to remove.
remove_nodes :: proc(s: ^Scene, h: ^History, ids: []Node_ID) -> bool {
	from := h.at
	removed := false
	for id in ids {
		n := find_node(s, id)
		if n == nil || n.hidden do continue
		removed = remove_node(s, h, id) || removed
	}
	one_action(h, from)
	return removed
}
