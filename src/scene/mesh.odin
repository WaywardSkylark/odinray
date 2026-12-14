// SPDX-License-Identifier: MIT
// Polygon meshes: points, and faces of three or more corners. Faces keep their corner count
// (quads stay quads) because editing works on faces; renderers ask for triangles.
package scene

import "core:math/linalg"
import "core:strings"

Mesh_ID :: distinct u32   // 1-based place in Scene.meshes; 0 is "no mesh"

// One corner of one face: which point, and where it sits on a texture. Texture positions live
// on corners, not points, so two faces can meet at a point with different texture positions.
Mesh_Corner :: struct { vertex: u32, uv: [2]f32 }

// A face is `count` corners starting at `first` in Mesh.corners, counter-clockwise seen from outside.
Mesh_Face :: struct {
	first, count: u32,
	group:        u16,    // place in Mesh.groups: a named part (an OBJ group, a Quake model surface)
	smooth:       bool,   // shade as part of a curved surface, not as a flat facet
}

Mesh :: struct {
	source:    string,   // the file it was read from, as given; the scene file refers to it
	positions: [dynamic]Vec3,
	corners:   [dynamic]Mesh_Corner,
	faces:     [dynamic]Mesh_Face,
	groups:    [dynamic]string,
	version:   u64,      // bumped on every change, so renderers know when to rebuild what they cache
	saved:     u64,      // the version that is in the file; different means there are unsaved changes
}

mesh_destroy :: proc(m: ^Mesh) {
	delete(m.source)
	delete(m.positions)
	delete(m.corners)
	delete(m.faces)
	for g in m.groups do delete(g)
	delete(m.groups)
	m^ = {}
}

mesh_clone :: proc(m: Mesh) -> Mesh {
	out := Mesh{source = strings.clone(m.source), version = m.version, saved = m.saved}
	append(&out.positions, ..m.positions[:])
	append(&out.corners, ..m.corners[:])
	append(&out.faces, ..m.faces[:])
	for g in m.groups do append(&out.groups, strings.clone(g))
	return out
}

// Add a face through existing points. Fewer than three points, or a point that does not exist,
// adds nothing: a mesh never holds a face it cannot draw.
mesh_add_face :: proc(m: ^Mesh, vertices: []u32, uvs: [][2]f32 = nil, group: u16 = 0, smooth := false) -> bool {
	if len(vertices) < 3 do return false
	for v in vertices do if int(v) >= len(m.positions) do return false
	first := u32(len(m.corners))
	for v, i in vertices {
		uv: [2]f32
		if i < len(uvs) do uv = uvs[i]
		append(&m.corners, Mesh_Corner{v, uv})
	}
	append(&m.faces, Mesh_Face{first, u32(len(vertices)), group, smooth})
	m.version += 1
	return true
}

// Every face as triangles: three places in Mesh.corners per triangle, fanned from the face's
// first corner (right for convex faces, which is what modelers and game formats produce).
mesh_triangles :: proc(m: Mesh, allocator := context.allocator) -> []u32 {
	n := 0
	for f in m.faces do n += int(f.count) - 2
	out := make([]u32, n * 3, allocator)
	at := 0
	for f in m.faces {
		for i in 1 ..< f.count - 1 {
			out[at], out[at + 1], out[at + 2] = f.first, f.first + i, f.first + i + 1
			at += 3
		}
	}
	return out
}

mesh_bounds :: proc(m: Mesh) -> (lo, hi: Vec3) {
	if len(m.positions) == 0 do return
	lo, hi = m.positions[0], m.positions[0]
	for p in m.positions {
		for i in 0 ..< 3 {
			lo[i] = min(lo[i], p[i])
			hi[i] = max(hi[i], p[i])
		}
	}
	return
}

// The scene takes the mesh over (destroy frees it).
add_mesh :: proc(s: ^Scene, m: Mesh) -> Mesh_ID {
	append(&s.meshes, m)
	touch(s)
	return Mesh_ID(len(s.meshes))
}

find_mesh :: proc(s: ^Scene, id: Mesh_ID) -> ^Mesh {
	i := int(id) - 1
	if i < 0 || i >= len(s.meshes) do return nil
	return &s.meshes[i]
}

// A box of six quads, centred on its own origin: the simplest mesh to start editing from.
mesh_box :: proc(size: Vec3) -> Mesh {
	m: Mesh
	h := size * 0.5
	for i in 0 ..< 8 do append(&m.positions, Vec3{h.x if i & 1 != 0 else -h.x, h.y if i & 2 != 0 else -h.y, h.z if i & 4 != 0 else -h.z})
	append(&m.groups, strings.clone("box"))
	quads := [6][4]u32{{0, 2, 3, 1}, {4, 5, 7, 6}, {0, 1, 5, 4}, {2, 6, 7, 3}, {0, 4, 6, 2}, {1, 3, 7, 5}}
	uvs := [4][2]f32{{0, 0}, {1, 0}, {1, 1}, {0, 1}}
	for q in quads {
		q := q
		mesh_add_face(&m, q[:], uvs[:])
	}
	return m
}

// The direction a face looks, from its first three corners (unit length; zero for a sliver).
mesh_face_normal :: proc(m: Mesh, face: int) -> Vec3 {
	f := m.faces[face]
	a := m.positions[m.corners[f.first].vertex]
	b := m.positions[m.corners[f.first + 1].vertex]
	c := m.positions[m.corners[f.first + 2].vertex]
	n := linalg.cross(b - a, c - a)
	l := linalg.length(n)
	return n / l if l > 1e-12 else Vec3{}
}

// Push a face out along its normal, leaving a wall of quads around it: the basic way to grow a
// shape. The face keeps its place in the list; the walls are added after the last face.
// Change a mesh this way only between mesh_edit_begin and mesh_edit_commit, so it can be undone.
mesh_extrude_face :: proc(m: ^Mesh, face: int, distance: f32) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	n := mesh_face_normal(m^, face)
	if n == {} do return false
	old := make([]u32, f.count, context.temp_allocator)
	base := u32(len(m.positions))
	for i in 0 ..< f.count {
		old[i] = m.corners[f.first + i].vertex
		append(&m.positions, m.positions[old[i]] + n * distance)
		m.corners[f.first + i].vertex = base + i
	}
	for i in 0 ..< f.count {
		j := (i + 1) % f.count
		mesh_add_face(m, {old[i], old[j], base + j, base + i}, nil, f.group, false)
	}
	m.version += 1
	return true
}

// Shrink a face towards its middle, leaving a ring of quads around it: with extrude, the usual
// way to raise a panel or cut a window. amount 0 keeps the face, 1 shrinks it to a point.
mesh_inset_face :: proc(m: ^Mesh, face: int, amount: f32) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	middle: Vec3
	for i in 0 ..< f.count do middle += m.positions[m.corners[f.first + i].vertex]
	middle /= f32(f.count)
	old := make([]u32, f.count, context.temp_allocator)
	base := u32(len(m.positions))
	for i in 0 ..< f.count {
		old[i] = m.corners[f.first + i].vertex
		p := m.positions[old[i]]
		append(&m.positions, p + (middle - p) * clamp(amount, 0, 1))
		m.corners[f.first + i].vertex = base + i
	}
	for i in 0 ..< f.count {
		j := (i + 1) % f.count
		mesh_add_face(m, {old[i], old[j], base + j, base + i}, nil, f.group, false)
	}
	m.version += 1
	return true
}

// Remove a face, leaving a hole. Its points stay (other faces may use them).
mesh_delete_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	ordered_remove(&m.faces, face)   // its corners stay in the list unused; saving leaves them out
	m.version += 1
	return true
}

// What edit mode can select in a mesh. An edge is named by the corner it starts at.
Mesh_Element :: enum { Point, Edge, Face }

// Add the points an element moves with to `out`, each once.
mesh_element_points :: proc(m: Mesh, kind: Mesh_Element, index: int, out: ^[dynamic]u32) {
	add :: proc(out: ^[dynamic]u32, p: u32) {
		for q in out do if q == p do return
		append(out, p)
	}
	switch kind {
	case .Point:
		if index >= 0 && index < len(m.positions) do add(out, u32(index))
	case .Edge:
		for f in m.faces {
			if index < int(f.first) || index >= int(f.first + f.count) do continue
			next := int(f.first) + (index - int(f.first) + 1) % int(f.count)
			add(out, m.corners[index].vertex)
			add(out, m.corners[next].vertex)
			return
		}
	case .Face:
		if index < 0 || index >= len(m.faces) do return
		f := m.faces[index]
		for i in f.first ..< f.first + f.count do add(out, m.corners[i].vertex)
	}
}

// How many elements of a kind there are: indices at or past this are stale (after an undo).
mesh_element_count :: proc(m: Mesh, kind: Mesh_Element) -> int {
	switch kind {
	case .Point: return len(m.positions)
	case .Edge:  return len(m.corners)
	case .Face:  return len(m.faces)
	}
	return 0
}
