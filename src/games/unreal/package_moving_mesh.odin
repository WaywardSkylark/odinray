// SPDX-License-Identifier: GPL-2.0-or-later
// The meshes of things that move: weapons, pickups, decorations, creatures and players. UT99 and
// UT2004's vertex meshes keep every point for every frame; skeletal meshes keep the rest pose, with
// bones that are not read here. UT2004's static meshes are in package_mesh.odin.
package unreal

import "core:fmt"
import "src:scene"

POLY_INVISIBLE :: u32(0x1)
POLY_MASKED :: u32(0x2)      // the picture's first colour is see-through
POLY_TRANSLUCENT :: u32(0x4)

Moving_Face :: struct {
	wedge: [3]int,
	flags: u32,
	slot:  int,   // in textures
}

Moving_Wedge :: struct { point: int, uv: [2]f32 }

// In the temp allocator.
Moving_Mesh :: struct {
	points:       [][3]f32,   // as stored, frame after frame
	frame_points: int,        // how many of them make one frame
	wedges:       []Moving_Wedge,
	faces:        []Moving_Face,
	textures:     []int,      // object references; 0: whoever uses the mesh gives that one
	scale:        [3]f32,
	origin:       [3]f32,
	rotation:     [3]int,
	names:        []string,   // one per frame, or none
}

is_moving_mesh :: proc(p: ^Package, e: ^Export) -> bool {
	switch export_class(p, e) {
	case "Mesh", "LodMesh":    return !is_ue2(p)
	case "VertMesh":           return is_ue2(p)
	case "SkeletalMesh":       return true
	}
	return false
}

read_moving_mesh :: proc(p: ^Package, e: ^Export) -> (m: Moving_Mesh, ok: bool) {
	_, r := export_props(p, e)
	r_take(&r, 25 + 16)   // bounding box and sphere
	class := export_class(p, e)
	if is_ue2(p) do ue2_mesh(&r, &m, class == "SkeletalMesh")
	else do ue1_mesh(p, &r, &m, class)
	if r.bad || m.frame_points <= 0 || len(m.points) < m.frame_points || len(m.faces) == 0 do return {}, false
	for w in m.wedges do if w.point < 0 || w.point >= m.frame_points do return {}, false
	for f in m.faces do for w in f.wedge do if w >= len(m.wedges) do return {}, false
	for v in m.points do for x in v do if !(abs(x) < 1e6) do return {}, false
	return m, true
}

// Pass over a list of things of `size` bytes.
@(private = "file")
skip_list :: proc(r: ^Reader, size: int) { r_take(r, read_count(r, size) * size) }

// The same for a list with the place where it ends written before it.
@(private = "file")
skip_lazy :: proc(r: ^Reader, size: int) {
	r_u32(r)
	skip_list(r, size)
}

// Points packed in 32 bits: 11 for x, 11 for y, 10 for z, each signed.
@(private = "file")
packed_points :: proc(r: ^Reader) -> [][3]f32 {
	out := make([][3]f32, read_count(r, 4), context.temp_allocator)
	for &v in out {
		n := r_u32(r)
		v = {f32(i32(n << 21) >> 21), f32(i32(n << 10) >> 21), f32(i32(n) >> 22)}
	}
	return out
}

@(private = "file")
Mesh_Material :: struct { flags: u32, slot: int }

@(private = "file")
mesh_materials :: proc(r: ^Reader) -> []Mesh_Material {
	out := make([]Mesh_Material, read_count(r, 8), context.temp_allocator)
	for &m in out do m = {r_u32(r), r_i32(r)}
	return out
}

@(private = "file")
mesh_faces :: proc(r: ^Reader) -> []Moving_Face {
	out := make([]Moving_Face, read_count(r, 8), context.temp_allocator)
	for &f in out do f = {wedge = {int(r_u16(r)), int(r_u16(r)), int(r_u16(r))}, slot = int(r_u16(r))}   // a material, until face_materials
	return out
}

@(private = "file")
face_materials :: proc(faces: []Moving_Face, materials: []Mesh_Material) {
	for &f in faces {
		if f.slot < len(materials) do f.flags, f.slot = materials[f.slot].flags, materials[f.slot].slot
		else do f.slot = 0
	}
}

@(private = "file")
mesh_textures :: proc(r: ^Reader) -> []int {
	out := make([]int, read_count(r, 1), context.temp_allocator)
	for &t in out do t = r_index(r)
	return out
}

@(private = "file")
mesh_placing :: proc(r: ^Reader, m: ^Moving_Mesh) {
	m.scale, m.origin = r_vec(r), r_vec(r)
	m.rotation = {r_i32(r), r_i32(r), r_i32(r)}
}

@(private = "file")
ue1_mesh :: proc(p: ^Package, r: ^Reader, m: ^Moving_Mesh, class: string) {
	r_u32(r)   // where the list ends
	m.points = packed_points(r)
	r_u32(r)
	triangles := read_count(r, 20)
	m.faces = make([]Moving_Face, triangles, context.temp_allocator)
	m.wedges = make([]Moving_Wedge, triangles * 3, context.temp_allocator)
	for &f, i in m.faces {
		for k in 0 ..< 3 do f.wedge[k], m.wedges[i * 3 + k].point = i * 3 + k, int(r_u16(r))
		for k in 0 ..< 3 do m.wedges[i * 3 + k].uv = byte_uv(r)
		f.flags, f.slot = r_u32(r), r_i32(r)
	}
	Move :: struct { name: string, first, count: int }
	moves := make([]Move, read_count(r, 15), context.temp_allocator)
	for &move in moves {
		move.name = pkg_name(p, r_index(r))
		r_index(r)   // its group
		move.first, move.count = r_i32(r), r_i32(r)
		events := read_count(r, 5)
		for _ in 0 ..< events {   // what the game does at a moment of it
			r_f32(r)
			r_index(r)
		}
		r_f32(r)   // frames a second
	}
	skip_lazy(r, 8)
	r_take(r, 25 + 16)
	skip_lazy(r, 4)
	m.textures = mesh_textures(r)
	skip_list(r, 25)   // each frame's box and sphere
	skip_list(r, 16)
	m.frame_points = r_i32(r)
	frames := r_i32(r)
	r_take(r, 8)   // flags of all its faces
	mesh_placing(r, m)
	r_take(r, 8)
	skip_list(r, 4)
	if r.bad do return
	if class != "Mesh" {
		skip_list(r, 2)
		skip_list(r, 2)
		m.faces = mesh_faces(r)
		skip_list(r, 2)
		m.wedges = make([]Moving_Wedge, read_count(r, 4), context.temp_allocator)
		for &w in m.wedges do w = {int(r_u16(r)), byte_uv(r)}
		face_materials(m.faces, mesh_materials(r))
		skip_list(r, 8)   // the triangle that shows where a weapon is held
		r_i32(r)
		special := r_i32(r)   // its points come before the mesh's own
		for &w in m.wedges do w.point += special
		r_take(r, 24)
		skip_list(r, 2)
		r_i32(r)
	}
	if class == "SkeletalMesh" {
		finer := make([]Moving_Wedge, read_count(r, 12), context.temp_allocator)   // none: those above are right
		for &w in finer {
			w.point = int(r_u16(r))
			r_u16(r)
			w.uv = {r_f32(r), r_f32(r)}
		}
		if len(finer) > 0 do m.wedges = finer
		m.points = read_vectors(r)
		m.frame_points = len(m.points)
		for &f in m.faces do f.wedge.yz = f.wedge.zy   // these go the other way about
		return
	}
	if frames <= 0 || frames > 1 << 16 || m.frame_points <= 0 || frames * m.frame_points > len(m.points) {
		r.bad = true
		return
	}
	m.points = m.points[:frames * m.frame_points]
	m.names = make([]string, frames, context.temp_allocator)
	for move, i in moves do if i > 0 || len(moves) == 1 {   // the first is all of them
		for f in max(move.first, 0) ..< min(move.first + move.count, frames) do if m.names[f] == "" do m.names[f] = fmt.tprintf("%s %d", move.name, f - move.first + 1)
	}
}

@(private = "file")
byte_uv :: proc(r: ^Reader) -> [2]f32 { return {f32(r_u8(r)) / 256, f32(r_u8(r)) / 256} }

@(private = "file")
float_wedges :: proc(r: ^Reader) -> []Moving_Wedge {
	out := make([]Moving_Wedge, read_count(r, 10), context.temp_allocator)
	for &w in out do w = {int(r_u16(r)), {r_f32(r), r_f32(r)}}
	return out
}

@(private = "file")
ue2_mesh :: proc(r: ^Reader, m: ^Moving_Mesh, skeletal: bool) {
	version := r_i32(r)
	m.frame_points = r_i32(r)
	m.points = packed_points(r)
	m.textures = mesh_textures(r)
	mesh_placing(r, m)
	skip_list(r, 2)
	m.faces = mesh_faces(r)
	skip_list(r, 2)
	m.wedges = float_wedges(r)
	materials := mesh_materials(r)
	face_materials(m.faces, materials)
	if !skeletal {   // what follows is how it moves and its frames' names
		if m.frame_points > 0 do m.points = m.points[:len(m.points) / m.frame_points * m.frame_points]
		return
	}
	r_take(r, 24)   // when to draw fewer triangles
	if version >= 3 {   // the flat picture for far away
		r_u32(r)
		r_index(r)
		r_take(r, 52)
	}
	if version >= 4 do r_f32(r)
	if version >= 5 do r_u32(r)

	skip_list(r, 12)
	bones := read_count(r, 57)   // a count goes in a name first: a loop works its end out again each time round
	for _ in 0 ..< bones {
		r_index(r)
		r_take(r, 56)
	}
	r_index(r)
	r_u32(r)
	weights := read_count(r, 5)
	for _ in 0 ..< weights {
		skip_list(r, 2)
		r_u32(r)
	}
	skip_list(r, 4)
	for _ in 0 ..< 2 {   // where things are held
		names := read_count(r, 1)
		for _ in 0 ..< names do r_index(r)
	}
	skip_list(r, 48)
	levels := read_count(r, 75)
	for _ in 0 ..< levels {   // ready to draw, at fewer and fewer triangles
		skip_list(r, 4)
		skip_list(r, 16)
		r_u32(r)
		skip_list(r, 18)
		skip_list(r, 18)
		for _ in 0 ..< 2 {
			skip_list(r, 2)
			r_u32(r)
		}
		r_take(r, 12)
		skip_list(r, 32)
		skip_lazy(r, 8)
		skip_lazy(r, 10)
		skip_lazy(r, 8)
		skip_lazy(r, 12)
		r_take(r, 24)
		if r.bad do return
	}
	r_index(r)
	// the mesh as it was made
	r_u32(r)
	m.points = read_vectors(r)
	m.frame_points = len(m.points)
	r_u32(r)
	m.wedges = float_wedges(r)
	r_u32(r)
	m.faces = make([]Moving_Face, read_count(r, 12), context.temp_allocator)
	for &f in m.faces {
		f.wedge = {int(r_u16(r)), int(r_u16(r)), int(r_u16(r))}
		f.wedge.yz = f.wedge.zy   // these go the other way about
		f.slot = int(r_u8(r))
		r_take(r, 5)
	}
	face_materials(m.faces, materials)
}

// The mesh as odinray keeps one, its groups in the order of `slots`: the texture each shows, and
// the flags of its first face.
moving_mesh_scene :: proc(src: Moving_Mesh, ue2: bool, size: f32) -> (m: scene.Mesh, slots: [][2]int) {
	Place :: struct { origin: [3]f32, axes: [3]scene.Vec3 }   // worked out once: a player has a quarter of a million points
	place :: proc(to: Place, v: [3]f32) -> scene.Vec3 {
		p := v - to.origin
		return to.axes.x * p.x + to.axes.y * p.y + to.axes.z * p.z
	}
	to := Place{origin = src.origin}
	for &axis, k in to.axes {
		v: [3]f32
		v[k] = src.scale[k] * size
		axis = from_unreal(rotate(v, src.rotation), .UT2004 if ue2 else .UT99)
	}
	n := src.frame_points
	frames := len(src.points) / n
	reserve(&m.positions, n)
	for v in src.points[:n] do append(&m.positions, place(to, v))
	for f in 1 ..< frames {
		points := make([dynamic]scene.Vec3, 0, n)
		for v in src.points[f * n:][:n] do append(&points, place(to, v))
		append(&m.frames, points)
	}
	if len(src.names) == frames && frames > 1 do for name in src.names do append(&m.frame_names, fmt.aprintf("%s", name))

	mirrored := src.scale.x * src.scale.y * src.scale.z < 0
	groups := make([dynamic][2]int, context.temp_allocator)
	for f in src.faces {
		if f.flags & POLY_INVISIBLE != 0 do continue
		group := -1
		for g, i in groups do if g[0] == f.slot do group = i
		if group < 0 {
			group = len(groups)
			append(&groups, [2]int{f.slot, int(f.flags)})
			append(&m.groups, fmt.aprintf("part %d", group + 1))
		}
		a, b, c := src.wedges[f.wedge[0]], src.wedges[f.wedge[1]], src.wedges[f.wedge[2]]
		if !mirrored do b, c = c, b   // swapping y and z turns the order about
		scene.mesh_add_face(&m, {u32(a.point), u32(b.point), u32(c.point)}, {a.uv, b.uv, c.uv}, u16(group))
	}
	return m, groups[:]
}

