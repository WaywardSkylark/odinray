// SPDX-License-Identifier: GPL-2.0-or-later
// Which look (a material of the scene) each face of a thing wears. A thing has one of its own; a
// group of its mesh can wear another (Mesh.group_look). A face gets a look by being in such a group.
package scene

import "core:fmt"
import "core:strings"

// The look of a mesh thing's faces in one group. Whatever draws or writes a mesh asks here.
face_material :: proc(n: ^Node, m: ^Mesh, group: int) -> Material_ID {
	if v := group_look(m^, group); v != 0 do return Material_ID(v - 1)
	return n.material
}

// Mesh.group_look, which may be shorter than the groups: 0 for the thing's own look, else a material's number + 1.
group_look :: proc(m: Mesh, group: int) -> u32 {
	return m.group_look[group] if group >= 0 && group < len(m.group_look) else 0
}

// The mesh of a thing that is one.
mesh_of :: proc(n: ^Node) -> (id: Mesh_ID, ok: bool) {
	shape, _ := n.kind.(Shape)
	ref: Mesh_Ref
	ref, ok = shape.(Mesh_Ref)
	return ref.mesh, ok
}

// Every look a thing shows, each once. Temp memory.
node_looks :: proc(s: ^Scene, n: ^Node) -> []Material_ID {
	out := make([dynamic]Material_ID, context.temp_allocator)
	if ref, is_mesh := mesh_of(n); is_mesh {
		if m := find_mesh(s, ref); m != nil && len(m.group_look) > 0 {
			last := -1
			next: for f in m.faces {
				if int(f.group) == last do continue
				last = int(f.group)
				id := face_material(n, m, last)
				for had in out do if had == id do continue next
				append(&out, id)
			}
		}
	}
	if len(out) == 0 do append(&out, n.material)
	return out[:]
}

// Whether a look is the thing's own, or on some of its faces, those of a model that can't be read too.
node_wears :: proc(s: ^Scene, n: ^Node, id: Material_ID) -> bool {
	if n.material == id do return true
	if ref, is_mesh := mesh_of(n); is_mesh {
		if m := find_mesh(s, ref); m != nil && mesh_waits(m) do for look in m.group_look do if look == u32(id) + 1 do return true
	}
	for look in node_looks(s, n) do if look == id do return true
	return false
}

// Whether two groups differ in nothing but their look.
@(private = "file")
groups_alike :: proc(m: Mesh, a, b: int) -> bool {
	at :: proc(list: [dynamic]$T, i: int) -> T { return list[i] if i < len(list) else {} }
	return (m.groups[a] == TILES_GROUP) == (m.groups[b] == TILES_GROUP) && at(m.group_shaders, a) == at(m.group_shaders, b) &&
		at(m.group_images, a) == at(m.group_images, b) &&
		at(m.group_texture_paths, a) == at(m.group_texture_paths, b) && at(m.group_alpha_cutoff, a) == at(m.group_alpha_cutoff, b) &&
		at(m.group_alpha_invert, a) == at(m.group_alpha_invert, b) && at(m.group_emission, a) == at(m.group_emission, b) &&
		at(m.group_opacity, a) == at(m.group_opacity, b) && group_mask(m, a) == group_mask(m, b) && at(m.group_fullbright, a) == at(m.group_fullbright, b)
}

// A name no group of the mesh has: "look", "look 2" and on. Temp memory.
group_free_name :: proc(m: Mesh, want: string) -> string {
	name := want
	next: for k := 2; ; k += 1 {
		for g in m.groups do if g == name {
			name = fmt.tprintf("%s %d", want, k)
			continue next
		}
		return name
	}
}

@(private = "file")
group_look_put :: proc(m: ^Mesh, group: int, look: u32) {
	for len(m.group_look) <= group do append(&m.group_look, 0)
	m.group_look[group] = look
}

// A new group like `from` in everything but its look and name.
@(private = "file")
group_with_look :: proc(m: ^Mesh, from: int, look: u32) -> int {
	same :: proc(list: ^[dynamic]$T, from, to: int) {
		if from >= len(list) || list[from] == {} do return
		for len(list) <= to do append(list, T{})
		list[to] = list[from]
	}
	same_text :: proc(list: ^[dynamic]string, from, to: int) {
		if from >= len(list) || list[from] == "" do return
		for len(list) <= to do append(list, strings.clone(""))
		delete(list[to])
		list[to] = strings.clone(list[from])
	}
	g := len(m.groups)
	append(&m.groups, strings.clone(group_free_name(m^, "look")))
	same_text(&m.group_shaders, from, g)
	same_text(&m.group_images, from, g)
	same_text(&m.group_texture_paths, from, g)
	same_text(&m.group_fullbright, from, g)
	same_text(&m.group_mask, from, g)
	same(&m.group_alpha_cutoff, from, g)
	same(&m.group_alpha_invert, from, g)
	same(&m.group_emission, from, g)
	same(&m.group_opacity, from, g)
	group_look_put(m, g, look)
	return g
}

// Give faces a look: they move into the group that has it, a new one if there is none. `own` is the
// thing's own look. False when they wear it already or a face isn't there. No history.
mesh_look_faces :: proc(m: ^Mesh, own: Material_ID, faces: []int, id: Material_ID) -> bool {
	for f in faces do if f < 0 || f >= len(m.faces) do return false
	want := u32(id) + 1 if id != own else 0
	if len(m.groups) == 0 do append(&m.groups, strings.clone("plain"))   // a mesh with no groups has every face in group 0
	to := make(map[u16]u16, context.temp_allocator)
	changed := false
	for fi in faces {
		f := &m.faces[fi]
		if int(f.group) >= len(m.groups) || group_look(m^, int(f.group)) == want do continue
		put, known := to[f.group]
		if !known {
			found := -1
			for _, g in m.groups do if found < 0 && group_look(m^, g) == want && groups_alike(m^, g, int(f.group)) do found = g
			if found < 0 && len(m.groups) > int(max(u16)) do return changed
			put = u16(found if found >= 0 else group_with_look(m, int(f.group), want))
			to[f.group] = put
		}
		f.group = put
		changed = true
	}
	if changed do m.version += 1
	return changed
}

// The same as one undo step on a mesh thing.
look_faces_step :: proc(s: ^Scene, h: ^History, node: Node_ID, faces: []int, id: Material_ID) -> bool {
	n := find_node(s, node)
	if n == nil do return false
	ref, is_mesh := mesh_of(n)
	m := find_mesh(s, ref) if is_mesh else nil
	if m == nil do return false
	before := mesh_edit_begin(s, ref)
	if !mesh_look_faces(m, n.material, faces, id) {
		mesh_destroy(&before)
		return false
	}
	mesh_edit_commit(s, h, ref, before)
	return true
}

// The faces of a thing that wear one look of their own wear another, as one undo step.
look_swap_step :: proc(s: ^Scene, h: ^History, n: ^Node, old, new: Material_ID) {
	ref, _ := mesh_of(n)
	m := find_mesh(s, ref)
	if m == nil do return
	before := mesh_edit_begin(s, ref)
	for &look in m.group_look do if look == u32(old) + 1 do look = u32(new) + 1
	m.version += 1
	mesh_edit_commit(s, h, ref, before)
}

// Whether a mesh is still the box in place of a model that can't be read. The looks it holds are the
// model's: no face wears them, and they are written again.
mesh_waits :: proc(m: ^Mesh) -> bool {
	return m.stand_in && m.version == m.saved
}

// Forget the looks of groups no face is in any more.
mesh_looks_trim :: proc(m: ^Mesh) {
	if len(m.group_look) == 0 || mesh_waits(m) do return
	used := make([]bool, len(m.group_look), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(used) do used[f.group] = true
	for &look, g in m.group_look do if !used[g] do look = 0
	for len(m.group_look) > 0 && m.group_look[len(m.group_look) - 1] == 0 do pop(&m.group_look)
}

// The materials got other numbers: to[old] is the new one. A look past the end becomes the thing's own.
mesh_looks_renumber :: proc(m: ^Mesh, to: []Material_ID) {
	for &look in m.group_look do if look != 0 do look = u32(to[look - 1]) + 1 if int(look - 1) < len(to) else 0
}

// The middle of the faces that wear a look, in the mesh's own space: where its glow comes from.
mesh_look_middle :: proc(n: ^Node, m: ^Mesh, id: Material_ID) -> Vec3 {
	sum: Vec3
	count := 0
	for f in m.faces do if face_material(n, m, int(f.group)) == id do for c in m.corners[f.first:][:f.count] {
		sum += m.positions[c.vertex]
		count += 1
	}
	return sum / f32(max(count, 1))
}
