// SPDX-License-Identifier: GPL-2.0-or-later
// Polygon meshes: points, and faces of three or more corners. Faces keep their corner count
// (quads stay quads) because editing works on faces; renderers ask for triangles.
package scene

import "core:math"
import "core:math/linalg"
import "core:slice"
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

// A named attachment point of an animated model (a Quake 3 "tag_weapon"): where it is and which
// way it faces, in every frame.
Mesh_Tag :: struct {
	name:   string,
	frames: [dynamic]Mesh_Tag_Frame,
}
Mesh_Tag_Frame :: struct { origin: Vec3, axis: [3]Vec3 }

Mesh :: struct {
	source:    string,   // the file it was read from, as given; the scene file refers to it
	positions: [dynamic]Vec3,
	corners:   [dynamic]Mesh_Corner,
	faces:     [dynamic]Mesh_Face,
	groups:    [dynamic]string,
	version:   u64,      // bumped on every change, so renderers know when to rebuild what they cache
	saved:     u64,      // the version that is in the file; different means there are unsaved changes
	// Animation, kept whole from the model files that have it. `positions` is frame 0, the one
	// shown and edited; `frames` holds frames 1 and on, each as long as `positions`.
	frames:       [dynamic][dynamic]Vec3,
	frame_names:  [dynamic]string,   // one per frame, frame 0 first; may be empty
	group_images: [dynamic]string,   // per group: its texture or shader path, "" for none
	group_alpha_cutoff: [dynamic]f32,   // per group: alpha below this is invisible; 0 means opaque
	group_alpha_invert: [dynamic]bool,  // per group: cut alpha at or above the cutoff instead
	import_color:   Vec3,   // material colour from the model file (glTF baseColorFactor)
	has_import_color: bool,
	tags:         [dynamic]Mesh_Tag,
	shown:        int,               // the frame the renderers draw; 0 is `positions`, and editing uses 0
	bones:        [dynamic]Mesh_Bone,  // see rig.odin
	skin:         [dynamic]Mesh_Skin,  // one per point when rigged; a point past the end follows no bone
	posed:        [dynamic]Vec3,       // `positions` in the current pose; empty when unposed
}

// The points of the frame on show.
mesh_points :: proc(m: Mesh) -> []Vec3 {
	if m.shown > 0 && m.shown <= len(m.frames) && len(m.frames[m.shown - 1]) == len(m.positions) do return m.frames[m.shown - 1][:]
	if m.shown == 0 && len(m.posed) == len(m.positions) && len(m.posed) > 0 do return m.posed[:]
	return m.positions[:]
}

// Show another animation frame. Not an undo step: looking at a frame changes nothing in the model.
mesh_show_frame :: proc(s: ^Scene, id: Mesh_ID, frame: int) {
	m := find_mesh(s, id)
	if m == nil do return
	f := clamp(frame, 0, len(m.frames))
	if f == m.shown do return
	m.shown = f
	m.version += 1   // the renderers redraw the mesh
	touch(s)
}

mesh_destroy :: proc(m: ^Mesh) {
	delete(m.source)
	delete(m.positions)
	delete(m.corners)
	delete(m.faces)
	for g in m.groups do delete(g)
	delete(m.groups)
	for f in m.frames do delete(f)
	delete(m.frames)
	for n in m.frame_names do delete(n)
	delete(m.frame_names)
	for g in m.group_images do delete(g)
	delete(m.group_images)
	delete(m.group_alpha_cutoff)
	delete(m.group_alpha_invert)
	for t in m.tags {
		delete(t.name)
		delete(t.frames)
	}
	delete(m.tags)
	for b in m.bones do delete(b.name)
	delete(m.bones)
	delete(m.skin)
	delete(m.posed)
	m^ = {}
}

// Every frame's points, frame 0 (`positions`) first: tools that add or move points change all of
// them alike, so an animated model stays one model. Temp memory.
mesh_all_frames :: proc(m: ^Mesh) -> []^[dynamic]Vec3 {
	out := make([]^[dynamic]Vec3, 1 + len(m.frames), context.temp_allocator)
	out[0] = &m.positions
	for &f, i in m.frames do out[i + 1] = &f
	return out
}

// Keep one skin per point whenever the mesh is rigged. A missing or extra entry is padded with
// an unweighted skin or trimmed; tools that add points append their own entries.
@(private)
mesh_skin_ensure_len :: proc(m: ^Mesh, n: int) {
	if len(m.skin) == 0 do return
	if len(m.skin) < n {
		old := len(m.skin)
		resize(&m.skin, n)
		for i in old ..< n do m.skin[i] = {}
	} else if len(m.skin) > n {
		resize(&m.skin, n)
	}
}

// A valid skin: positive weights on real bones, adding up to 1, or all zero for an unweighted point.
@(private)
mesh_skin_valid :: proc(m: ^Mesh, s: Mesh_Skin) -> Mesh_Skin {
	out: Mesh_Skin
	total: f32
	for k in 0 ..< 4 {
		w := s.weight[k]
		if !(w > 0) || int(s.bone[k]) >= len(m.bones) do continue
		out.bone[k] = s.bone[k]
		out.weight[k] = w
		total += w
	}
	if !(total > 0) do return {}
	for k in 0 ..< 4 do if out.weight[k] > 0 do out.weight[k] /= total
	return out
}

@(private)
mesh_skin_from_point :: proc(m: ^Mesh, idx: int) -> Mesh_Skin {
	if idx < 0 || idx >= len(m.skin) do return {}
	return mesh_skin_valid(m, m.skin[idx])
}

@(private)
Skin_Total :: struct { bone: u16, weight: f32 }

@(private)
mesh_skin_accum :: proc(acc: ^[dynamic]Skin_Total, m: ^Mesh, s: Mesh_Skin) {
	for k in 0 ..< 4 {
		w := s.weight[k]
		if !(w > 0) || int(s.bone[k]) >= len(m.bones) do continue
		found := false
		for &e in acc {
			if e.bone == s.bone[k] {
				e.weight += w
				found = true
				break
			}
		}
		if !found do append(acc, Skin_Total{s.bone[k], w})
	}
}

// Turn an accumulated bone weight list into a skin: the four strongest bones, normalized.
@(private)
mesh_skin_finish :: proc(acc: ^[dynamic]Skin_Total, m: ^Mesh) -> Mesh_Skin {
	slice.sort_by(acc[:], proc(a, b: Skin_Total) -> bool {
		if a.weight != b.weight do return a.weight > b.weight
		return a.bone < b.bone
	})
	out: Mesh_Skin
	total: f32
	n := 0
	for e in acc {
		if n >= 4 || !(e.weight > 0) do break
		if int(e.bone) >= len(m.bones) do continue
		out.bone[n] = e.bone
		out.weight[n] = e.weight
		total += e.weight
		n += 1
	}
	if !(total > 0) do return {}
	for k in 0 ..< n do out.weight[k] /= total
	return out
}

@(private)
mesh_skin_average_points :: proc(m: ^Mesh, points: []u32) -> Mesh_Skin {
	acc: [dynamic]Skin_Total
	acc.allocator = context.temp_allocator
	for p in points {
		i := int(p)
		if i >= 0 && i < len(m.skin) do mesh_skin_accum(&acc, m, m.skin[i])
	}
	return mesh_skin_finish(&acc, m)
}

@(private)
mesh_skin_average_face :: proc(m: ^Mesh, f: Mesh_Face) -> Mesh_Skin {
	acc: [dynamic]Skin_Total
	acc.allocator = context.temp_allocator
	for k in 0 ..< f.count {
		i := int(m.corners[f.first + k].vertex)
		if i >= 0 && i < len(m.skin) do mesh_skin_accum(&acc, m, m.skin[i])
	}
	return mesh_skin_finish(&acc, m)
}

@(private)
mesh_skin_push_copy :: proc(m: ^Mesh, src: int) {
	if len(m.skin) == 0 do return
	append(&m.skin, mesh_skin_from_point(m, src))
}

mesh_clone :: proc(m: Mesh) -> Mesh {
	out := Mesh{source = strings.clone(m.source), version = m.version, saved = m.saved, import_color = m.import_color, has_import_color = m.has_import_color, shown = m.shown}
	append(&out.positions, ..m.positions[:])
	append(&out.corners, ..m.corners[:])
	append(&out.faces, ..m.faces[:])
	for g in m.groups do append(&out.groups, strings.clone(g))
	for f in m.frames {
		c: [dynamic]Vec3
		append(&c, ..f[:])
		append(&out.frames, c)
	}
	for n in m.frame_names do append(&out.frame_names, strings.clone(n))
	for g in m.group_images do append(&out.group_images, strings.clone(g))
	append(&out.group_alpha_cutoff, ..m.group_alpha_cutoff[:])
	append(&out.group_alpha_invert, ..m.group_alpha_invert[:])
	for t in m.tags {
		c := Mesh_Tag{name = strings.clone(t.name)}
		append(&c.frames, ..t.frames[:])
		append(&out.tags, c)
	}
	for b in m.bones {
		c := b
		c.name = strings.clone(b.name)
		append(&out.bones, c)
	}
	append(&out.skin, ..m.skin[:])
	append(&out.posed, ..m.posed[:])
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

// One face as triangles, written as global Mesh.corners indices (three per triangle) into `out`.
// Convex faces take a fan from the first corner; concave or degenerate faces are ear-clipped in
// a Newell-normal projection, with a fan fallback that drops repeated-point triangles. Returns
// the number of triangles written; `out` must have room for (f.count - 2) * 3 entries.
mesh_face_triangles :: proc(m: Mesh, pos: []Vec3, f: Mesh_Face, out: []u32) -> int #no_bounds_check {
	n := int(f.count)
	if n < 3 do return 0
	if n == 3 {
		if len(out) < 3 do return 0
		c0, c1, c2 := m.corners[f.first], m.corners[f.first + 1], m.corners[f.first + 2]
		if c0.vertex == c1.vertex || c1.vertex == c2.vertex || c0.vertex == c2.vertex do return 0
		out[0], out[1], out[2] = f.first, f.first + 1, f.first + 2
		return 1
	}
	// The common quad gets a direct two-triangle test without loop overhead.
	if n == 4 {
		c0 := m.corners[f.first]; c1 := m.corners[f.first + 1]; c2 := m.corners[f.first + 2]; c3 := m.corners[f.first + 3]
		if len(out) >= 6 && c0.vertex != c1.vertex && c1.vertex != c2.vertex && c2.vertex != c3.vertex && c3.vertex != c0.vertex {
			p0 := pos[c0.vertex]; p1 := pos[c1.vertex]; p2 := pos[c2.vertex]; p3 := pos[c3.vertex]
			na := linalg.cross(p1 - p0, p2 - p0)
			nb := linalg.cross(p2 - p0, p3 - p0)
			if na.x * na.x + na.y * na.y + na.z * na.z >= 1e-24 && linalg.dot(na, nb) >= 0 {
				out[0], out[1], out[2] = f.first, f.first + 1, f.first + 2
				out[3], out[4], out[5] = f.first, f.first + 2, f.first + 3
				return 2
			}
		}
	}
	// Cheap convex test: all fan triangles from corner 0 must turn the same way. Only a
	// concave/degenerate face pays for the Newell projection and ear clipping.
	p0 := pos[m.corners[f.first].vertex]
	base_cross := Vec3{}
	have_cross := false
	convex := true
	for i in 1 ..< n - 1 {
		a := pos[m.corners[f.first + u32(i)].vertex]
		b := pos[m.corners[f.first + u32(i + 1)].vertex]
		cr := linalg.cross(a - p0, b - p0)
		if cr.x * cr.x + cr.y * cr.y + cr.z * cr.z < 1e-24 do continue
		if !have_cross {
			base_cross = cr
			have_cross = true
		} else if linalg.dot(cr, base_cross) < 0 {
			convex = false
			break
		}
	}
	if !have_cross do convex = false
	if convex {
		written := 0
		c0 := m.corners[f.first].vertex
		for i in 1 ..< n - 1 {
			c1 := m.corners[f.first + u32(i)].vertex
			c2 := m.corners[f.first + u32(i + 1)].vertex
			if c0 == c1 || c1 == c2 || c0 == c2 do continue
			if len(out) < (written + 1) * 3 do return written
			out[written * 3], out[written * 3 + 1], out[written * 3 + 2] = f.first, f.first + u32(i), f.first + u32(i + 1)
			written += 1
		}
		return written
	}
	nrm: Vec3
	for k in 0 ..< n {
		a := pos[m.corners[f.first + u32(k)].vertex]
		b := pos[m.corners[f.first + u32((k + 1) % n)].vertex]
		nrm.x += (a.y - b.y) * (a.z + b.z)
		nrm.y += (a.z - b.z) * (a.x + b.x)
		nrm.z += (a.x - b.x) * (a.y + b.y)
	}
	proj :: proc(p: Vec3, drop: int) -> [2]f32 {
		if drop == 0 do return {p.y, p.z}
		if drop == 1 do return {p.x, p.z}
		return {p.x, p.y}
	}
	drop := 0
	if abs(nrm.y) > abs(nrm.x) && abs(nrm.y) >= abs(nrm.z) do drop = 1
	if abs(nrm.z) > abs(nrm.x) && abs(nrm.z) > abs(nrm.y) do drop = 2
	poly := make([]int, n, context.temp_allocator)
	for k in 0 ..< n do poly[k] = int(f.first) + k
	area := f32(0)
	for k in 0 ..< n {
		a := proj(pos[m.corners[poly[k]].vertex], drop)
		b := proj(pos[m.corners[poly[(k + 1) % n]].vertex], drop)
		area += a.x * b.y - b.x * a.y
	}
	sign := f32(1) if area > 0 else f32(-1)
	written := 0
	for len(poly) > 3 && abs(area) >= 1e-12 {
		found := -1
		for i in 0 ..< len(poly) {
			pi := (i + len(poly) - 1) % len(poly)
			ni := (i + 1) % len(poly)
			a := proj(pos[m.corners[poly[pi]].vertex], drop)
			b := proj(pos[m.corners[poly[i]].vertex], drop)
			c := proj(pos[m.corners[poly[ni]].vertex], drop)
			if tri_cross2(a, b, c) * sign <= 1e-9 do continue
			inside := false
			for j in 0 ..< len(poly) {
				if j == pi || j == i || j == ni do continue
				p := proj(pos[m.corners[poly[j]].vertex], drop)
				if tri_point_in(p, a, b, c) {
					inside = true
					break
				}
			}
			if inside do continue
			if len(out) < (written + 1) * 3 do return written
			out[written * 3], out[written * 3 + 1], out[written * 3 + 2] = u32(poly[pi]), u32(poly[i]), u32(poly[ni])
			written += 1
			for j := i; j < len(poly) - 1; j += 1 do poly[j] = poly[j + 1]
			poly = poly[:len(poly) - 1]
			found = i
			break
		}
		if found < 0 do break
	}
	// The last triangle, or a fan of what ear clipping could not handle.
	for k in 1 ..< len(poly) - 1 {
		i0, i1, i2 := poly[0], poly[k], poly[k + 1]
		v0, v1, v2 := m.corners[u32(i0)].vertex, m.corners[u32(i1)].vertex, m.corners[u32(i2)].vertex
		if v0 == v1 || v1 == v2 || v0 == v2 do continue
		if len(out) < (written + 1) * 3 do return written
		out[written * 3], out[written * 3 + 1], out[written * 3 + 2] = u32(i0), u32(i1), u32(i2)
		written += 1
	}
	return written
}

// Every face as triangles: three places in Mesh.corners per triangle. Convex faces use a fast
// fan; concave faces use the shared ear-clipping path.
mesh_triangles :: proc(m: Mesh, allocator := context.allocator) -> []u32 {
	n := 0
	for f in m.faces do if f.count >= 3 do n += int(f.count) - 2
	out := make([]u32, n * 3, allocator)
	at := 0
	for f in m.faces {
		if f.count < 3 do continue
		t := mesh_face_triangles(m, m.positions[:], f, out[at:])
		at += t * 3
	}
	return out[:at]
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
	return face_normal_in(m, m.positions[:], face)
}

@(private)
face_normal_in :: proc(m: Mesh, pos: []Vec3, face: int) -> Vec3 {
	return mesh_face_direction(m, pos, m.faces[face])
}

// The direction a face looks, from all its corners (Newell's sum), so a face whose first three
// corners lie on one line (a point added in the middle of an edge) still has one. Unit length;
// zero only for a face with no area.
mesh_face_direction :: proc(m: Mesh, pos: []Vec3, f: Mesh_Face) -> Vec3 {
	n: Vec3
	for k in 0 ..< f.count {
		a := pos[m.corners[f.first + k].vertex]
		b := pos[m.corners[f.first + (k + 1) % f.count].vertex]
		n += linalg.cross(a, b)
	}
	l := linalg.length(n)
	return n / l if l > 1e-12 else Vec3{}
}

// Push a face out along its normal, leaving a wall of quads around it: the basic way to grow a
// shape. The face keeps its place in the list; the walls are added after the last face.
// Change a mesh this way only between mesh_edit_begin and mesh_edit_commit, so it can be undone.
mesh_extrude_face :: proc(m: ^Mesh, face: int, distance: f32) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	if mesh_face_normal(m^, face) == {} do return false
	old := make([]u32, f.count, context.temp_allocator)
	base := u32(len(m.positions))
	mesh_skin_ensure_len(m, int(base))
	for i in 0 ..< f.count do old[i] = m.corners[f.first + i].vertex
	for pos in mesh_all_frames(m) {   // each frame pushes the face out along its own normal
		n := face_normal_in(m^, pos[:], face)
		for v in old do append(pos, pos[v] + n * distance)
	}
	for v in old do mesh_skin_push_copy(m, int(v))
	for i in 0 ..< f.count do m.corners[f.first + i].vertex = base + i
	for i in 0 ..< f.count {
		j := (i + 1) % f.count
		mesh_add_face(m, {old[i], old[j], base + j, base + i}, nil, f.group, false)
	}
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Shrink a face towards its middle, leaving a ring of quads around it: with extrude, the usual
// way to raise a panel or cut a window. amount 0 keeps the face, 1 shrinks it to a point.
mesh_inset_face :: proc(m: ^Mesh, face: int, amount: f32) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	old := make([]u32, f.count, context.temp_allocator)
	base := u32(len(m.positions))
	mesh_skin_ensure_len(m, int(base))
	for i in 0 ..< f.count do old[i] = m.corners[f.first + i].vertex
	for pos in mesh_all_frames(m) {
		middle: Vec3
		for v in old do middle += pos[v]
		middle /= f32(f.count)
		for v in old do append(pos, pos[v] + (middle - pos[v]) * clamp(amount, 0, 1))
	}
	for v in old do mesh_skin_push_copy(m, int(v))
	for i in 0 ..< f.count do m.corners[f.first + i].vertex = base + i
	for i in 0 ..< f.count {
		j := (i + 1) % f.count
		mesh_add_face(m, {old[i], old[j], base + j, base + i}, nil, f.group, false)
	}
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Remove a face, leaving a hole. Its points stay while other faces use them.
mesh_delete_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	// Its corners go too, and later faces move down: no corner is ever left over that names a
	// point the clean-up below has dropped.
	f := m.faces[face]
	remove_range(&m.corners, int(f.first), int(f.first + f.count))
	ordered_remove(&m.faces, face)
	for &g in m.faces do if g.first > f.first do g.first -= f.count
	m.version += 1
	mesh_drop_unused(m)              // a face on its own leaves no stray points behind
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
		fi, k := mesh_corner_face(m, index)
		if fi < 0 do return
		f := m.faces[fi]
		add(out, m.corners[index].vertex)
		add(out, m.corners[int(f.first) + (k + 1) % int(f.count)].vertex)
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

// Turn a profile in (distance from the y axis, height) round the y axis, `segments` times, into
// faces that look outwards. The profile runs upwards on its outer side; a point on the axis
// becomes one point. `closed` joins the last profile point back to the first (a torus).
@(private)
mesh_revolve :: proc(m: ^Mesh, profile: [][2]f32, segments: int, closed, cap_bottom, cap_top, smooth: bool) {
	first := make([]u32, len(profile), context.temp_allocator)   // each profile point's first index
	for p, j in profile {
		first[j] = u32(len(m.positions))
		if p.x < 1e-6 {
			append(&m.positions, Vec3{0, p.y, 0})
			continue
		}
		for i in 0 ..< segments {
			a := 2 * math.PI * f32(i) / f32(segments)
			append(&m.positions, Vec3{p.x * math.cos(a), p.y, p.x * math.sin(a)})
		}
	}
	at :: proc(first: []u32, profile: [][2]f32, j, i, segments: int) -> u32 {
		return first[j] if profile[j].x < 1e-6 else first[j] + u32(i % segments)
	}
	rows := len(profile) if closed else len(profile) - 1
	for j in 0 ..< rows {
		k := (j + 1) % len(profile)
		for i in 0 ..< segments {
			quad := [4]u32{at(first, profile, j, i, segments), at(first, profile, k, i, segments), at(first, profile, k, i + 1, segments), at(first, profile, j, i + 1, segments)}
			face: [4]u32
			n := 0
			for q in quad do if n == 0 || (q != face[n - 1] && q != face[0]) {
				face[n] = q
				n += 1
			}
			if n >= 3 do mesh_add_face(m, face[:n], nil, 0, smooth)
		}
	}
	ring := make([]u32, segments, context.temp_allocator)
	if cap_bottom && profile[0].x >= 1e-6 {
		for i in 0 ..< segments do ring[i] = first[0] + u32(i)
		mesh_add_face(m, ring, nil, 0, false)
	}
	last := len(profile) - 1
	if cap_top && profile[last].x >= 1e-6 {
		for i in 0 ..< segments do ring[i] = first[last] + u32(segments - 1 - i)
		mesh_add_face(m, ring, nil, 0, false)
	}
}

// The same shape as a plain one, made of faces that can be edited. False for shapes with no
// mesh form (planes, terrain, meshes already).
mesh_from_shape :: proc(shape: Shape) -> (m: Mesh, ok: bool) {
	SEGMENTS :: 24
	profile: [dynamic][2]f32
	profile.allocator = context.temp_allocator
	#partial switch sh in shape {
	case Box:
		return mesh_box(sh.size), true
	case Sphere:
		RINGS :: 12
		for j in 0 ..= RINGS {
			a := math.PI * (f32(j) / RINGS - 0.5)
			append(&profile, [2]f32{sh.radius * math.cos(a) if 0 < j && j < RINGS else 0, sh.radius * math.sin(a)})
		}
		mesh_revolve(&m, profile[:], SEGMENTS, false, false, false, true)
	case Cylinder:
		append(&profile, [2]f32{sh.radius, -sh.height / 2}, [2]f32{sh.radius, sh.height / 2})
		mesh_revolve(&m, profile[:], SEGMENTS, false, true, true, true)
	case Cone:
		append(&profile, [2]f32{sh.radius, -sh.height / 2}, [2]f32{0, sh.height / 2})
		mesh_revolve(&m, profile[:], SEGMENTS, false, true, false, true)
	case Torus:
		for j in 0 ..< 12 {
			a := 2 * math.PI * f32(j) / 12
			append(&profile, [2]f32{sh.major + sh.minor * math.cos(a), sh.minor * math.sin(a)})
		}
		mesh_revolve(&m, profile[:], SEGMENTS, true, false, false, true)
	case:
		return {}, false
	}
	append(&m.groups, strings.clone("shape"))
	return m, true
}

// Put a new point in the middle of an edge (named by its first corner), in every face that has
// that edge, so the faces stay joined. Returns the new point, or -1.
mesh_split_edge :: proc(m: ^Mesh, corner: int) -> int {
	pts: [dynamic]u32
	defer delete(pts)
	mesh_element_points(m^, .Edge, corner, &pts)
	if len(pts) != 2 do return -1
	a, b := pts[0], pts[1]
	mesh_skin_ensure_len(m, len(m.positions))
	mid := u32(len(m.positions))
	for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
	mesh_skin_push_copy(m, int(a))
	corners: [dynamic]Mesh_Corner
	for &f in m.faces {
		first := u32(len(corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			next := m.corners[f.first + (k + 1) % f.count]
			append(&corners, c)
			if (c.vertex == a && next.vertex == b) || (c.vertex == b && next.vertex == a) {
				append(&corners, Mesh_Corner{mid, (c.uv + next.uv) * 0.5})
			}
		}
		f.first, f.count = first, u32(len(corners)) - first
	}
	delete(m.corners)
	m.corners = corners
	m.version += 1
	mesh_pose_refresh(m)
	return int(mid)
}

// Split every picked edge in one pass, adding one midpoint per distinct edge and inserting it
// into every face that uses the edge. Refuses atomically if a corner is not on a face.
mesh_split_edges :: proc(m: ^Mesh, corners: []int) -> bool {
	if len(corners) == 0 do return false
	Pair :: struct { a, b: u32 }
	pairs: [dynamic]Pair
	defer delete(pairs)
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		face, edge := mesh_corner_face(m^, c)
		if face < 0 do return false
		f := m.faces[face]
		a := m.corners[f.first + u32(edge)].vertex
		b := m.corners[f.first + u32((edge + 1) % int(f.count))].vertex
		key := mesh_edge_key(a, b)
		if key in seen do continue
		seen[key] = true
		append(&pairs, Pair{a, b})
	}
	if len(pairs) == 0 do return false
	mesh_skin_ensure_len(m, len(m.positions))
	mid_of := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	for p in pairs {
		key := mesh_edge_key(p.a, p.b)
		idx := u32(len(m.positions))
		mid_of[key] = idx
		for pos in mesh_all_frames(m) do append(pos, (pos[p.a] + pos[p.b]) * 0.5)
		mesh_skin_push_copy(m, int(p.a))
	}
	corners_out: [dynamic]Mesh_Corner
	for &f in m.faces {
		first := u32(len(corners_out))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			next := m.corners[f.first + (k + 1) % f.count]
			append(&corners_out, c)
			if mid, has := mid_of[mesh_edge_key(c.vertex, next.vertex)]; has {
				append(&corners_out, Mesh_Corner{mid, (c.uv + next.uv) * 0.5})
			}
		}
		f.first, f.count = first, u32(len(corners_out)) - first
	}
	delete(m.corners)
	m.corners = corners_out
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Make several points one, at their middle. Faces lose the corners that land on the same point
// twice in a row; a face left with fewer than three goes. Points no face uses any more are
// dropped, so others may get new numbers: the joined point's is returned (-1 if nothing joined).
mesh_join_points :: proc(m: ^Mesh, points: []u32) -> int {
	if len(points) < 2 do return -1
	for p in points do if int(p) >= len(m.positions) do return -1
	keep := points[0]
	mesh_skin_ensure_len(m, len(m.positions))
	if len(m.skin) > 0 do m.skin[keep] = mesh_skin_average_points(m, points)
	for pos in mesh_all_frames(m) {
		middle: Vec3
		for p in points do middle += pos[p]
		pos[keep] = middle / f32(len(points))
	}
	joined := make([]bool, len(m.positions), context.temp_allocator)
	for p in points do joined[p] = true
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	for f in m.faces {
		first := len(corners)
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			if joined[c.vertex] do c.vertex = keep
			if len(corners) > first && corners[len(corners) - 1].vertex == c.vertex do continue
			append(&corners, c)
		}
		for len(corners) - first > 1 && corners[len(corners) - 1].vertex == corners[first].vertex do pop(&corners)
		seen_count := 0
		for i in first ..< len(corners) {
			seen := false
			for j in first ..< i do if corners[j].vertex == corners[i].vertex do seen = true
			if !seen do seen_count += 1
		}
		if len(corners) - first < 3 || seen_count < 3 {
			resize(&corners, first)
			continue
		}
		g := f
		g.first, g.count = u32(first), u32(len(corners) - first)
		append(&faces, g)
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	m.version += 1
	remap := mesh_drop_unused(m)
	new_keep := remap[keep]
	mesh_pose_refresh(m)
	return new_keep
}

// Remove points that no face uses and renumber the rest. Returns each old point's new number,
// -1 for a dropped one (temp memory).
mesh_drop_unused :: proc(m: ^Mesh) -> []int {
	remap := make([]int, len(m.positions), context.temp_allocator)
	mesh_skin_ensure_len(m, len(m.positions))
	for &r in remap do r = -1
	for f in m.faces do for k in f.first ..< f.first + f.count do remap[m.corners[k].vertex] = 0
	next := 0
	for &r in remap {
		if r < 0 do continue
		r = next
		next += 1
	}
	if next == len(m.positions) {
		mesh_pose_refresh(m)
		return remap
	}
	for pos in mesh_all_frames(m) {
		for r, i in remap do if r >= 0 do pos[r] = pos[i]
		resize(pos, next)
	}
	if len(m.skin) > 0 {
		for r, i in remap do if r >= 0 do m.skin[r] = mesh_skin_valid(m, m.skin[i])
		resize(&m.skin, next)
	}
	for &c in m.corners do c.vertex = u32(remap[c.vertex])
	m.version += 1
	mesh_pose_refresh(m)
	return remap
}

// Turn a face round so it looks the other way (its corners in the opposite order).
mesh_flip_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	c := m.corners[f.first:f.first + f.count]
	for i in 0 ..< len(c) / 2 do c[i], c[len(c) - 1 - i] = c[len(c) - 1 - i], c[i]
	m.version += 1
	return true
}

// The face and local edge index containing a corner, or -1.
mesh_corner_face :: proc(m: Mesh, corner: int) -> (face: int, edge: int) {
	// Faces keep their corners in order, so search by `first`; the scan below is the fallback.
	lo, hi := 0, len(m.faces) - 1
	for lo <= hi {
		mid := (lo + hi) / 2
		f := m.faces[mid]
		if corner < int(f.first) {
			hi = mid - 1
		} else if corner >= int(f.first + f.count) {
			lo = mid + 1
		} else {
			return mid, corner - int(f.first)
		}
	}
	for f, fi in m.faces {
		if corner >= int(f.first) && corner < int(f.first + f.count) {
			return fi, corner - int(f.first)
		}
	}
	return -1, -1
}

@(private)
Mesh_Edge_Key :: struct { a, b: u32 }

@(private)
mesh_edge_key :: proc(a, b: u32) -> Mesh_Edge_Key {
	return Mesh_Edge_Key{min(a, b), max(a, b)}
}

// Walk a strip of quads from the edge starting at `corner`, cutting every quad through the
// midpoints of that edge and its opposite edge. Stops at a non-quad, a missing neighbour, or
// when the strip closes. Frames move with the new points, and shared edges get the midpoint in
// the neighbouring face so the mesh does not tear.
mesh_loop_cut :: proc(m: ^Mesh, corner: int) -> bool {
	face, edge := mesh_corner_face(m^, corner)
	if face < 0 || m.faces[face].count != 4 do return false
	Step :: struct { face, edge: int }
	steps: [dynamic]Step
	defer delete(steps)
	visited := make([]bool, len(m.faces), context.temp_allocator)
	// Edge -> up to two faces, built once so the ring walk does not rescan every face per step.
	Edge_Faces :: struct { f0, f1: int }
	edge_faces := make(map[Mesh_Edge_Key]Edge_Faces, context.temp_allocator)
	for g, gi in m.faces {
		for k in 0 ..< int(g.count) {
			a := m.corners[g.first + u32(k)].vertex
			b := m.corners[g.first + u32((k + 1) % int(g.count))].vertex
			key := mesh_edge_key(a, b)
			ef, has := edge_faces[key]
			if !has {
				edge_faces[key] = Edge_Faces{gi, -1}
			} else if ef.f1 < 0 && ef.f0 != gi {
				ef.f1 = gi
				edge_faces[key] = ef
			}
		}
	}
	across :: proc(m: ^Mesh, edge_faces: map[Mesh_Edge_Key]Edge_Faces, from, edge: int, visited: []bool) -> (int, int) {
		f := m.faces[from]
		a := m.corners[f.first + u32(edge)].vertex
		b := m.corners[f.first + u32((edge + 1) % int(f.count))].vertex
		ef, has := edge_faces[mesh_edge_key(a, b)]
		if !has do return -1, -1
		other := ef.f1 if ef.f0 == from else ef.f0
		if other < 0 || visited[other] do return -1, -1
		g := m.faces[other]
		for k in 0 ..< int(g.count) {
			p := m.corners[g.first + u32(k)].vertex
			q := m.corners[g.first + u32((k + 1) % int(g.count))].vertex
			if (p == a && q == b) || (p == b && q == a) do return other, k
		}
		return -1, -1
	}
	// Walk both ways from the picked edge: on through the opposite edge, then back across the
	// picked edge itself, so an open strip is cut from end to end wherever it is picked.
	visited[face] = true
	append(&steps, Step{face, edge})
	for direction in 0 ..< 2 {
		cur_face := face
		cur_edge := (edge + 2) % 4 if direction == 0 else edge   // the edge to cross next
		for {
			next_face, next_edge := across(m, edge_faces, cur_face, cur_edge, visited)
			if next_face < 0 || m.faces[next_face].count != 4 do break
			visited[next_face] = true
			append(&steps, Step{next_face, next_edge})
			cur_face, cur_edge = next_face, (next_edge + 2) % 4
		}
	}
	if len(steps) == 0 do return false

	// One new point per cut edge, in every animation frame.
	mesh_skin_ensure_len(m, len(m.positions))
	point_of := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	for st in steps {
		f := m.faces[st.face]
		for which in 0 ..< 2 {
			e := (st.edge + which * 2) % 4
			a := m.corners[f.first + u32(e)].vertex
			b := m.corners[f.first + u32((e + 1) % 4)].vertex
			key := mesh_edge_key(a, b)
			if key in point_of do continue
			idx := u32(len(m.positions))
			for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
			mesh_skin_push_copy(m, int(a))
			point_of[key] = idx
		}
	}
	if len(point_of) == 0 do return false

	// Rebuild corner/face lists: visited quads become two quads; other faces that share a cut
	// edge get its midpoint inserted.
	step_of := make([]int, len(m.faces), context.temp_allocator)
	for &x in step_of do x = -1
	for st, si in steps do step_of[st.face] = si
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	for f, fi in m.faces {
		si := step_of[fi]
		step, is_step := Step{}, si >= 0
		if is_step do step = steps[si]
		if is_step {
			old: [4]u32
			uv: [4][2]f32
			for k in 0 ..< 4 {
				old[k] = m.corners[f.first + u32(k)].vertex
				uv[k] = m.corners[f.first + u32(k)].uv
			}
			e := step.edge
			i0, i1 := e, (e + 1) % 4
			i2, i3 := (e + 2) % 4, (e + 3) % 4
			k0 := mesh_edge_key(old[i0], old[i1]); k2 := mesh_edge_key(old[i2], old[i3])
			m0, m2 := point_of[k0], point_of[k2]
			q0 := [4]u32{old[i0], m0, m2, old[i3]}
			q1 := [4]u32{m0, old[i1], old[i2], m2}
			uv0 := [4][2]f32{uv[i0], (uv[i0] + uv[i1]) * 0.5, (uv[i2] + uv[i3]) * 0.5, uv[i3]}
			uv1 := [4][2]f32{(uv[i0] + uv[i1]) * 0.5, uv[i1], uv[i2], (uv[i2] + uv[i3]) * 0.5}
			first := u32(len(corners))
			for k in 0 ..< 4 do append(&corners, Mesh_Corner{q0[k], uv0[k]})
			append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
			first = u32(len(corners))
			for k in 0 ..< 4 do append(&corners, Mesh_Corner{q1[k], uv1[k]})
			append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
		} else {
			first := u32(len(corners))
			for k in 0 ..< f.count {
				c := m.corners[f.first + k]
				append(&corners, c)
				next := m.corners[f.first + (k + 1) % f.count]
				key := mesh_edge_key(c.vertex, next.vertex)
				if p, found := point_of[key]; found {
					append(&corners, Mesh_Corner{p, (c.uv + next.uv) * 0.5})
				}
			}
			append(&faces, Mesh_Face{first, u32(len(corners)) - first, f.group, f.smooth})
		}
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners = nil
	faces = nil
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Add a point in the middle of a face and one on every edge, turn the face into one quad per
// corner, and insert each edge point into the neighbouring face so the surface stays closed.
mesh_subdivide_face :: proc(m: ^Mesh, face: int) -> bool {
	if face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	if f.count < 3 do return false
	base := u32(len(m.positions))
	mesh_skin_ensure_len(m, int(base))
	// Edge points, one per edge, plus the middle.
	keys := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	edge_idx := make([]u32, f.count, context.temp_allocator)
	for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex
		b := m.corners[f.first + (k + 1) % f.count].vertex
		key := mesh_edge_key(a, b)
		if p, found := keys[key]; found {
			edge_idx[k] = p
		} else {
			p := u32(len(m.positions))
			for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
			mesh_skin_push_copy(m, int(a))
			keys[key] = p
			edge_idx[k] = p
		}
	}
	center := u32(len(m.positions))
	for pos in mesh_all_frames(m) {
		c: Vec3
		for k in 0 ..< f.count do c += pos[m.corners[f.first + k].vertex]
		append(pos, c / f32(f.count))
	}
	if len(m.skin) > 0 do append(&m.skin, mesh_skin_average_face(m, f))
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	for g, gi in m.faces {
		if gi == face do continue
		first := u32(len(corners))
		for k in 0 ..< g.count {
			c := m.corners[g.first + k]
			append(&corners, c)
			next := m.corners[g.first + (k + 1) % g.count]
			if p, found := keys[mesh_edge_key(c.vertex, next.vertex)]; found {
				append(&corners, Mesh_Corner{p, (c.uv + next.uv) * 0.5})
			}
		}
		append(&faces, Mesh_Face{first, u32(len(corners)) - first, g.group, g.smooth})
	}
	// One quad per original corner.
	center_uv: [2]f32
	for k in 0 ..< f.count do center_uv += m.corners[f.first + k].uv
	center_uv /= f32(f.count)
	for k in 0 ..< f.count {
		prev := (k + f.count - 1) % f.count
		first := u32(len(corners))
		q := [4]u32{m.corners[f.first + k].vertex, edge_idx[k], center, edge_idx[prev]}
		uv0 := m.corners[f.first + k].uv
		uvn := m.corners[f.first + (k + 1) % f.count].uv
		uvp := m.corners[f.first + prev].uv
		uv := [4][2]f32{uv0, (uv0 + uvn) * 0.5, center_uv, (uvp + uv0) * 0.5}
		for j in 0 ..< 4 do append(&corners, Mesh_Corner{q[j], uv[j]})
		append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners = nil
	faces = nil
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Join points that are closer than `distance` in every animation frame. Corners keep their own
// texture positions; faces that collapse below three seen_count points are removed. Returns the
// number of points that went away.
mesh_weld :: proc(m: ^Mesh, distance: f32) -> int {
	n := len(m.positions)
	if n < 2 || distance <= 0 do return 0
	parent := make([]int, n, context.temp_allocator)
	for i in 0 ..< n do parent[i] = i
	find :: proc(parent: []int, i: int) -> int {
		x := i
		for parent[x] != x do x = parent[x]
		y := i
		for parent[y] != y {
			next := parent[y]
			parent[y] = x
			y = next
		}
		return x
	}
	frames := mesh_all_frames(m)
	d2 := distance * distance
	// Only points in the same or a neighbouring grid cell (cells `distance` wide, by frame 0)
	// can be close, so each point is checked against a few others, not all of them.
	Cell :: [3]i32
	cell_of :: proc(p: Vec3, size: f32) -> Cell { return {i32(math.floor(p.x / size)), i32(math.floor(p.y / size)), i32(math.floor(p.z / size))} }
	// Points sorted by cell, and each cell's range in that order: one sort, no list per cell.
	Placed :: struct { cell: Cell, i: int }
	order := make([]Placed, n, context.temp_allocator)
	for p, i in m.positions do order[i] = {cell_of(p, distance), i}
	slice.sort_by(order, proc(a, b: Placed) -> bool {
		if a.cell.x != b.cell.x do return a.cell.x < b.cell.x
		if a.cell.y != b.cell.y do return a.cell.y < b.cell.y
		return a.cell.z < b.cell.z
	})
	span := make(map[Cell][2]int, n, context.temp_allocator)   // a cell's first place in order, and its end
	for k := 0; k < n; {
		e := k + 1
		for e < n && order[e].cell == order[k].cell do e += 1
		span[order[k].cell] = {k, e}
		k = e
	}
	for i in 0 ..< n {
		home := cell_of(m.positions[i], distance)
		for dx in i32(-1) ..= 1 do for dy in i32(-1) ..= 1 do for dz in i32(-1) ..= 1 {
		r, found := span[home + {dx, dy, dz}]
		if !found do continue
		for o in order[r[0]:r[1]] {
			j := o.i
			if j <= i do continue
			close := true
			for pos in frames {
				d := pos[i] - pos[j]
				if d.x * d.x + d.y * d.y + d.z * d.z > d2 {
					close = false
					break
				}
			}
			if !close do continue
			a, b := find(parent, i), find(parent, j)
			if a != b do parent[b] = a
		}
		}
	}
	roots := 0
	new_index := make([]int, n, context.temp_allocator)
	for &x in new_index do x = -1
	for i in 0 ..< n {
		r := find(parent, i)
		if new_index[r] < 0 {
			new_index[r] = roots
			roots += 1
		}
		new_index[i] = new_index[r]
	}
	if roots == n do return 0
	cluster_count := make([]int, roots, context.temp_allocator)
	for i in 0 ..< n do cluster_count[new_index[i]] += 1
	mesh_skin_ensure_len(m, n)
	new_skin: [dynamic]Mesh_Skin
	if len(m.skin) > 0 {
		sums := make([][dynamic]Skin_Total, roots, context.temp_allocator)
		for &sum in sums do sum.allocator = context.temp_allocator
		for i in 0 ..< n do mesh_skin_accum(&sums[new_index[i]], m, m.skin[i])
		resize(&new_skin, roots)
		for k in 0 ..< roots do new_skin[k] = mesh_skin_finish(&sums[k], m)
	}

	positions: [dynamic]Vec3
	extra: [dynamic][dynamic]Vec3
	for pos, f in frames {
		out: [dynamic]Vec3
		resize(&out, roots)
		for i in 0 ..< n do out[new_index[i]] += pos[i]
		for k in 0 ..< roots do out[k] /= f32(cluster_count[k])
		if f == 0 {
			positions = out
		} else {
			append(&extra, out)
		}
	}
	// Replace the old points and frames only after every new frame is built.
	delete(m.positions)
	m.positions = positions
	if len(m.skin) > 0 {
		delete(m.skin)
		m.skin = new_skin
	}
	for &f in m.frames do delete(f)
	delete(m.frames)
	m.frames = nil
	for f in extra do append(&m.frames, f)
	delete(extra)

	// Corners keep their UVs; a merged corner disappears only when the face collapses.
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	for f in m.faces {
		first := len(corners)
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			c.vertex = u32(new_index[find(parent, int(c.vertex))])
			if len(corners) > first && corners[len(corners) - 1].vertex == c.vertex do continue
			append(&corners, c)
		}
		for len(corners) - first > 1 && corners[first].vertex == corners[len(corners) - 1].vertex do pop(&corners)
		seen_count := 0
		for i in first ..< len(corners) {
			seen := false
			for j in first ..< i do if corners[j].vertex == corners[i].vertex do seen = true
			if !seen do seen_count += 1
		}
		if seen_count < 3 {
			resize(&corners, first)
			continue
		}
		g := f
		g.first, g.count = u32(first), u32(len(corners) - first)
		append(&faces, g)
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return n - len(m.positions)
}

@(private)
mesh_edges_closed :: proc(m: ^Mesh) -> bool {
	uses := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			uses[mesh_edge_key(a, b)] += 1
		}
	}
	for _, n in uses do if n != 2 do return false
	return true
}

// Bevel each picked edge (named by a corner). Every edge must lie between two quads and no two
// picked edges may share a point; otherwise nothing is changed and false is returned. The width
// is in the mesh's own units.
mesh_bevel_edges :: proc(m: ^Mesh, corners: []int, width: f32) -> bool {
	if len(corners) == 0 || width <= 0 do return false
	pairs: [dynamic][2]u32
	defer delete(pairs)
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		pts: [dynamic]u32
		mesh_element_points(m^, .Edge, c, &pts)
		defer delete(pts)
		if len(pts) != 2 do return false
		key := mesh_edge_key(pts[0], pts[1])
		if key in seen do continue
		seen[key] = true
		append(&pairs, [2]u32{pts[0], pts[1]})
	}
	was_closed := mesh_edges_closed(m)
	trial := mesh_clone(m^)
	defer mesh_destroy(&trial)
	if !mesh_bevel_touching(&trial, pairs[:], width) do return false
	if was_closed && !mesh_edges_closed(&trial) do return false
	mesh_destroy(m)
	m^ = mesh_clone(trial)
	return true
}

// Mirror every face across one mesh-space plane and reverse its winding. Points lying on the
// plane (within a tiny distance in every frame) are shared, so a half mesh closes into one solid.
// Texture positions are copied with their corners. All animation frames are mirrored together.
mesh_mirror :: proc(m: ^Mesh, axis: int) -> bool {
	if axis < 0 || axis > 2 || len(m.faces) == 0 do return false
	eps := f32(1e-5)
	frames := mesh_all_frames(m)
	n := len(m.positions)
	mesh_skin_ensure_len(m, n)
	on_plane := make([]bool, n, context.temp_allocator)
	for i in 0 ..< n {
		on_plane[i] = true
		for pos in frames {
			if abs(pos[i][axis]) > eps {
				on_plane[i] = false
				break
			}
		}
	}
	remap := make([]int, n, context.temp_allocator)
	for i in 0 ..< n {
		if on_plane[i] {
			remap[i] = i
			continue
		}
		remap[i] = len(m.positions)
		for pos in frames {
			p := pos[i]
			p[axis] = -p[axis]
			append(pos, p)
		}
		mesh_skin_push_copy(m, i)
	}
	// A face lying wholly on the plane (the cut side of a closed half) would end up inside the
	// whole, twice: it goes instead.
	flat_on_plane :: proc(m: ^Mesh, f: Mesh_Face, on_plane: []bool) -> bool {
		for k in f.first ..< f.first + f.count do if !on_plane[m.corners[k].vertex] do return false
		return true
	}
	for fi := len(m.faces) - 1; fi >= 0; fi -= 1 {
		if flat_on_plane(m, m.faces[fi], on_plane) do ordered_remove(&m.faces, fi)   // its corners are dropped below
	}
	// Copy faces last, in reverse corner order so the mirrored side looks outwards.
	face_count := len(m.faces)
	for fi in 0 ..< face_count {
		f := m.faces[fi]
		first := u32(len(m.corners))
		for k := int(f.count) - 1; k >= 0; k -= 1 {
			c := m.corners[f.first + u32(k)]
			c.vertex = u32(remap[c.vertex])
			append(&m.corners, c)
		}
		append(&m.faces, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	// Leave no corners of removed faces behind, and no points only they used.
	corners: [dynamic]Mesh_Corner
	for &f in m.faces {
		first := u32(len(corners))
		append(&corners, ..m.corners[f.first:f.first + f.count])
		f.first = first
	}
	delete(m.corners)
	m.corners = corners
	mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Subdivide many faces with one rebuild. Selected faces are subdivided together; an edge shared
// by two selected faces gets one midpoint. This is the batch form of mesh_subdivide_face.
mesh_subdivide_faces :: proc(m: ^Mesh, faces: []int) -> bool {
	if len(faces) == 0 do return false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	any := false
	for fi in faces {
		if fi >= 0 && fi < len(m.faces) && !selected[fi] {
			selected[fi] = true
			any = true
		}
	}
	if !any do return false
	mesh_skin_ensure_len(m, len(m.positions))
	point_of := make(map[Mesh_Edge_Key]u32, context.temp_allocator)
	edges := make([][dynamic]u32, len(m.faces), context.temp_allocator)
	centers := make([]u32, len(m.faces), context.temp_allocator)
	order: [dynamic]int
	defer delete(order)
	for fi in 0 ..< len(m.faces) do if selected[fi] do append(&order, fi)
	slice.sort(order[:])
	for oi := len(order) - 1; oi >= 0; oi -= 1 {
		fi := order[oi]
		f := m.faces[fi]
		edges[fi] = make([dynamic]u32, f.count, context.temp_allocator)
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			key := mesh_edge_key(a, b)
			if p, found := point_of[key]; found {
				edges[fi][k] = p
			} else {
				p := u32(len(m.positions))
				for pos in mesh_all_frames(m) do append(pos, (pos[a] + pos[b]) * 0.5)
				mesh_skin_push_copy(m, int(a))
				point_of[key] = p
				edges[fi][k] = p
			}
		}
		centers[fi] = u32(len(m.positions))
		for pos in mesh_all_frames(m) {
			c: Vec3
			for k in 0 ..< f.count do c += pos[m.corners[f.first + k].vertex]
			append(pos, c / f32(f.count))
		}
		if len(m.skin) > 0 do append(&m.skin, mesh_skin_average_face(m, f))
	}
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces_out)
	// Unselected faces keep their order and receive edge points from the selection.
	for f, fi in m.faces {
		if selected[fi] do continue
		first := u32(len(corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			append(&corners, c)
			a := c.vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			if p, found := point_of[mesh_edge_key(a, b)]; found {
				next_uv := m.corners[f.first + (k + 1) % f.count].uv
				append(&corners, Mesh_Corner{p, (c.uv + next_uv) * 0.5})
			}
		}
		append(&faces_out, Mesh_Face{first, u32(len(corners)) - first, f.group, f.smooth})
	}
	// Selected quads are appended in the same descending order the single calls would use.
	for oi := len(order) - 1; oi >= 0; oi -= 1 {
		fi := order[oi]
		f := m.faces[fi]
		center := centers[fi]
		center_uv: [2]f32
		for k in 0 ..< f.count do center_uv += m.corners[f.first + k].uv
		center_uv /= f32(f.count)
		for k in 0 ..< f.count {
			prev := (k + f.count - 1) % f.count
			first := u32(len(corners))
			uv0 := m.corners[f.first + k].uv
			uvn := m.corners[f.first + (k + 1) % f.count].uv
			uvp := m.corners[f.first + prev].uv
			q := [4]u32{m.corners[f.first + k].vertex, edges[fi][k], center, edges[fi][prev]}
			uv := [4][2]f32{uv0, (uv0 + uvn) * 0.5, center_uv, (uvp + uv0) * 0.5}
			for j in 0 ..< 4 do append(&corners, Mesh_Corner{q[j], uv[j]})
			append(&faces_out, Mesh_Face{first, 4, f.group, f.smooth})
		}
	}

	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	corners, faces_out = nil, nil
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Delete many faces with one rebuild. Face numbers are original indices; out-of-range and
// duplicate entries are ignored.
mesh_delete_faces :: proc(m: ^Mesh, faces: []int) -> bool {
	if len(faces) == 0 do return false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	any := false
	for fi in faces {
		if fi >= 0 && fi < len(m.faces) && !selected[fi] {
			selected[fi] = true
			any = true
		}
	}
	if !any do return false
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces_out)
	for f, fi in m.faces {
		if selected[fi] do continue
		first := u32(len(corners))
		for k in 0 ..< f.count do append(&corners, m.corners[f.first + k])
		append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	corners, faces_out = nil, nil
	_ = mesh_drop_unused(m)
	m.version += 1
	return true
}

// One Catmull-Clark step over the whole mesh. Interior points follow the face/edge average
// rule, boundary points use their two boundary neighbours, and every original polygon becomes
// one quad per corner. All animation frames and corner texture positions are interpolated.
mesh_smooth :: proc(m: ^Mesh) -> bool {
	if len(m.faces) == 0 || len(m.positions) == 0 do return false
	n := len(m.positions)
	fc := len(m.faces)
	Edge_Info :: struct { a, b: u32, f0, f1, count: int }
	edge_map := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	edges: [dynamic]Edge_Info
	defer delete(edges)
	v_faces_count := make([]int, n, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			key := mesh_edge_key(a, b)
			ei, has := edge_map[key]
			if !has {
				ei = len(edges)
				edge_map[key] = ei
				append(&edges, Edge_Info{a, b, -1, -1, 0})
			}
			if edges[ei].count == 0 do edges[ei].f0 = int(f.first) // overwritten by face number below
			edges[ei].count += 1
			v_faces_count[a] += 1
		}
	}
	// Rebuild face indices on edges now that every edge exists (the first pass only counted).
	for ei in 0 ..< len(edges) do edges[ei].count = 0
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			ei := edge_map[mesh_edge_key(a, b)]
			if edges[ei].count == 0 do edges[ei].f0 = fi
			else if edges[ei].count == 1 do edges[ei].f1 = fi
			edges[ei].count += 1
		}
	}
	// Flat vertex -> faces and vertex -> edges adjacency, built once.
	v_face_off := make([]int, n + 1, context.temp_allocator)
	for i in 0 ..< n do v_face_off[i + 1] = v_face_off[i] + v_faces_count[i]
	v_faces := make([]int, v_face_off[n], context.temp_allocator)
	v_cursor := make([]int, n, context.temp_allocator)
	copy(v_cursor, v_face_off[:n])
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			v_faces[v_cursor[v]] = fi
			v_cursor[v] += 1
		}
	}
	v_edge_count := make([]int, n, context.temp_allocator)
	for e in edges {
		v_edge_count[e.a] += 1
		v_edge_count[e.b] += 1
	}
	v_edge_off := make([]int, n + 1, context.temp_allocator)
	for i in 0 ..< n do v_edge_off[i + 1] = v_edge_off[i] + v_edge_count[i]
	v_edges := make([]int, v_edge_off[n], context.temp_allocator)
	copy(v_cursor, v_edge_off[:n])
	for e, ei in edges {
		v_edges[v_cursor[e.a]] = ei
		v_cursor[e.a] += 1
		v_edges[v_cursor[e.b]] = ei
		v_cursor[e.b] += 1
	}
	total := n + len(edges) + fc
	new_frames: [dynamic][dynamic]Vec3
	for pos in mesh_all_frames(m) {
		face_pos := make([]Vec3, fc, context.temp_allocator)
		for f, fi in m.faces {
			c: Vec3
			for k in 0 ..< f.count do c += pos[m.corners[f.first + k].vertex]
			face_pos[fi] = c / f32(f.count)
		}
		edge_pos := make([]Vec3, len(edges), context.temp_allocator)
		for e, ei in edges {
			mid := (pos[e.a] + pos[e.b]) * 0.5
			if e.count >= 2 do mid = (pos[e.a] + pos[e.b] + face_pos[e.f0] + face_pos[e.f1]) * 0.25
			edge_pos[ei] = mid
		}
		out: [dynamic]Vec3
		resize(&out, total)
		for v in 0 ..< n {
			boundary: [2]u32
			bcount := 0
			valence := v_edge_off[v + 1] - v_edge_off[v]
			for ei in v_edges[v_edge_off[v]:v_edge_off[v + 1]] {
				e := edges[ei]
				if e.count == 1 {
					other := e.b if e.a == u32(v) else e.a
					if bcount < 2 do boundary[bcount] = other
					bcount += 1
				}
			}
			if bcount == 2 {
				n1 := pos[boundary[0]] - pos[v]
				n2 := pos[boundary[1]] - pos[v]
				if linalg.length(linalg.cross(n1, n2)) > 1e-8 * (1 + linalg.length(n1) * linalg.length(n2)) {
					out[v] = pos[v]
				} else {
					out[v] = (pos[boundary[0]] + pos[v] * 6 + pos[boundary[1]]) / 8
				}
			} else if bcount > 0 {
				out[v] = pos[v]
			} else {
				fsum: Vec3
				last_fi := -1
				fcount := 0
				for fi in v_faces[v_face_off[v]:v_face_off[v + 1]] {
					if fi == last_fi do continue
					last_fi = fi
					fsum += face_pos[fi]
					fcount += 1
				}
				favg := fsum / f32(max(fcount, 1))
				rsum: Vec3
				for ei in v_edges[v_edge_off[v]:v_edge_off[v + 1]] {
					e := edges[ei]
					rsum += (pos[e.a] + pos[e.b]) * 0.5
				}
				ravg := rsum / f32(max(valence, 1))
				out[v] = (favg + ravg * 2 + pos[v] * f32(max(valence - 3, 0))) / f32(max(valence, 1))
			}
		}
		for e, ei in edges do out[n + ei] = edge_pos[ei]
		for f, fi in m.faces do out[n + len(edges) + fi] = face_pos[fi]
		append(&new_frames, out)
	}
	// Build the quads and their per-corner texture positions.
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	for f, fi in m.faces {
		face_uv: [2]f32
		for k in 0 ..< f.count do face_uv += m.corners[f.first + k].uv
		face_uv /= f32(f.count)
		for k in 0 ..< f.count {
			prev := (k + f.count - 1) % f.count
			a := m.corners[f.first + k].vertex
			next := m.corners[f.first + (k + 1) % f.count].vertex
			before := m.corners[f.first + prev].vertex
			uv0 := m.corners[f.first + k].uv
			uvn := m.corners[f.first + (k + 1) % f.count].uv
			uvp := m.corners[f.first + prev].uv
			first := u32(len(corners))
			q := [4]u32{a, u32(n + edge_map[mesh_edge_key(a, next)]), u32(n + len(edges) + fi), u32(n + edge_map[mesh_edge_key(before, a)])}
			uv := [4][2]f32{uv0, (uv0 + uvn) * 0.5, face_uv, (uvp + uv0) * 0.5}
			for j in 0 ..< 4 do append(&corners, Mesh_Corner{q[j], uv[j]})
			append(&faces, Mesh_Face{first, 4, f.group, f.smooth})
		}
	}
	new_skin: [dynamic]Mesh_Skin
	if len(m.skin) > 0 {
		mesh_skin_ensure_len(m, n)
		resize(&new_skin, total)
		for v in 0 ..< n do new_skin[v] = mesh_skin_valid(m, m.skin[v])
		for e, ei in edges {
			pair := [2]u32{e.a, e.b}
			new_skin[n + ei] = mesh_skin_average_points(m, pair[:])
		}
		for f, fi in m.faces do new_skin[n + len(edges) + fi] = mesh_skin_average_face(m, f)
	}
	delete(m.positions)
	m.positions = new_frames[0]
	if len(m.skin) > 0 {
		delete(m.skin)
		m.skin = new_skin
	}
	for &f in m.frames do delete(f)
	delete(m.frames)
	m.frames = nil
	for f in new_frames[1:] do append(&m.frames, f)
	delete(new_frames)
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners, faces = nil, nil
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Split one face along the chord between two of its points when they are not already adjacent.
// Both halves keep the face's group, smoothing and corner texture positions, and each half keeps
// the original winding. False when no single face holds both points as a diagonal.
mesh_connect_points :: proc(m: ^Mesh, a, b: u32) -> bool {
	if a == b || int(a) >= len(m.positions) || int(b) >= len(m.positions) do return false
	for f, fi in m.faces {
		pa, pb := -1, -1
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			if v == a && pa < 0 do pa = int(k)
			if v == b && pb < 0 do pb = int(k)
		}
		if pa < 0 || pb < 0 do continue
		if (pa + 1) % int(f.count) == pb || (pb + 1) % int(f.count) == pa do continue   // an edge here; another face may still have them across it
		// The two chains from a to b, both in the face's own winding.
		half1: [dynamic]Mesh_Corner
		half2: [dynamic]Mesh_Corner
		defer delete(half1)
		defer delete(half2)
		k := pa
		for {
			append(&half1, m.corners[f.first + u32(k)])
			if k == pb do break
			k = (k + 1) % int(f.count)
		}
		k = pb
		for {
			append(&half2, m.corners[f.first + u32(k)])
			if k == pa do break
			k = (k + 1) % int(f.count)
		}
		if len(half1) < 3 || len(half2) < 3 do return false
		for half in ([2][dynamic]Mesh_Corner{half1, half2}) {
			seen := 0
			for i in 0 ..< len(half) {
				dup := false
				for j in 0 ..< i do if half[j].vertex == half[i].vertex do dup = true
				if !dup do seen += 1
			}
			if seen < 3 do return false
		}
		corners: [dynamic]Mesh_Corner
		faces: [dynamic]Mesh_Face
		defer delete(corners)
		defer delete(faces)
		for g, gi in m.faces {
			if gi != fi {
				first := u32(len(corners))
				for k2 in 0 ..< g.count do append(&corners, m.corners[g.first + k2])
				append(&faces, Mesh_Face{first, g.count, g.group, g.smooth})
				continue
			}
			first := u32(len(corners))
			for c in half1 do append(&corners, c)
			append(&faces, Mesh_Face{first, u32(len(half1)), g.group, g.smooth})
			first = u32(len(corners))
			for c in half2 do append(&corners, c)
			append(&faces, Mesh_Face{first, u32(len(half2)), g.group, g.smooth})
		}
		delete(m.corners)
		delete(m.faces)
		m.corners, m.faces = corners, faces
		corners, faces = nil, nil
		m.version += 1
		return true
	}
	return false
}

@(private)
Boundary_Loop :: struct {
	verts: [dynamic]u32,
	uvs:   [dynamic][2]f32,
	group: u16,
	smooth: bool,
}

// Boundary edges are directed as their one face walks them; the loop runs the same way.
@(private)
mesh_boundary_loop :: proc(m: ^Mesh, corner: int) -> (loop: Boundary_Loop, ok: bool) {
	face, edge := mesh_corner_face(m^, corner)
	if face < 0 do return loop, false
	EI :: struct { count: int, from, to: u32, uv: [2]f32, face: int }
	uses := make(map[Mesh_Edge_Key]EI, context.temp_allocator)
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			n := m.corners[f.first + (k + 1) % f.count]
			key := mesh_edge_key(c.vertex, n.vertex)
			u := uses[key]
			u.count += 1
			if u.count == 1 {
				u.from, u.to, u.uv, u.face = c.vertex, n.vertex, c.uv, fi
			}
			uses[key] = u
		}
	}
	a0 := m.corners[m.faces[face].first + u32(edge)].vertex
	b0 := m.corners[m.faces[face].first + u32((edge + 1) % int(m.faces[face].count))].vertex
	key0 := mesh_edge_key(a0, b0)
	u0, found := uses[key0]
	if !found || u0.count != 1 || u0.from != a0 || u0.to != b0 do return loop, false
	out := make(map[u32]EI, context.temp_allocator)
	// In face order, the first open edge out of a point wins: map order changes from run to run.
	for f in m.faces do for k in 0 ..< f.count {
		u := uses[mesh_edge_key(m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex)]
		if u.count == 1 && !(u.from in out) do out[u.from] = u
	}
	append(&loop.verts, a0)
	append(&loop.uvs, u0.uv)
	loop.group, loop.smooth = m.faces[u0.face].group, m.faces[u0.face].smooth
	cur := a0
	next := b0
	for _ in 0 ..< len(m.corners) {   // a loop has at most one step per corner
		if next == a0 do return loop, len(loop.verts) >= 3
		append(&loop.verts, next)
		e, has := out[next]
		if !has do return loop, false
		append(&loop.uvs, e.uv)
		cur, next = next, e.to
	}
	return loop, false
}

// Close an open boundary loop with one face, wound opposite the faces it joins.
mesh_fill_hole :: proc(m: ^Mesh, corner: int) -> bool {
	loop, ok := mesh_boundary_loop(m, corner)
	defer delete(loop.verts)
	defer delete(loop.uvs)
	if !ok do return false
	n := len(loop.verts)
	vs := make([]u32, n, context.temp_allocator)
	uvs := make([][2]f32, n, context.temp_allocator)
	for i in 0 ..< n {
		j := n - 1 - i
		vs[i] = loop.verts[j]
		uvs[i] = loop.uvs[j]
	}
	if !mesh_add_face(m, vs, uvs, loop.group, loop.smooth) do return false
	m.version += 1
	return true
}

// Join two boundary loops with the same number of points using quads. The loops are aligned by
// the rotation that puts corresponding points closest together, keeping the winding opposite on
// both sides.
mesh_bridge :: proc(m: ^Mesh, edge_a, edge_b: int) -> bool {
	a, aok := mesh_boundary_loop(m, edge_a)
	defer delete(a.verts); defer delete(a.uvs)
	if !aok do return false
	b, bok := mesh_boundary_loop(m, edge_b)
	defer delete(b.verts); defer delete(b.uvs)
	if !bok do return false
	n := len(a.verts)
	if n != len(b.verts) || n < 3 do return false
	for v in b.verts do if v == a.verts[0] do return false   // both edges on one loop
	// Reverse A so the bridge edge runs opposite the faces on A; B stays forward, and the
	// quad edge on B runs opposite its faces too.
	ar := make([]u32, n, context.temp_allocator)
	aruv := make([][2]f32, n, context.temp_allocator)
	for i in 0 ..< n {
		ar[i] = a.verts[n - 1 - i]
		aruv[i] = a.uvs[n - 1 - i]
	}
	// Pick the B rotation closest to A's reversed order in the first frame.
	best_shift, best_cost := 0, f32(1e30)
	for s in 0 ..< n {
		cost := f32(0)
		for i in 0 ..< n {
			d := m.positions[ar[i]] - m.positions[b.verts[(i + s) % n]]
			cost += d.x * d.x + d.y * d.y + d.z * d.z
		}
		if cost < best_cost do best_cost, best_shift = cost, s
	}
	for i in 0 ..< n {
		j := (i + 1) % n
		bi := (i + best_shift) % n
		bj := (j + best_shift) % n
		q := [4]u32{ar[i], ar[j], b.verts[bj], b.verts[bi]}
		uv := [4][2]f32{aruv[i], aruv[j], b.uvs[bj], b.uvs[bi]}
		if !mesh_add_face(m, q[:], uv[:], a.group, a.smooth) do return false
	}
	m.version += 1
	return true
}

@(private)
mesh_bevel_touching :: proc(m: ^Mesh, pairs: [][2]u32, width: f32) -> bool {
	selected := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for p in pairs do selected[mesh_edge_key(p[0], p[1])] = true
	// The first two faces on each edge, found once so nothing below rescans every face.
	edge_faces := make(map[Mesh_Edge_Key][2]int, context.temp_allocator)
	for f, fi in m.faces {
		for k in 0 ..< int(f.count) {
			key := mesh_edge_key(m.corners[f.first + u32(k)].vertex, m.corners[f.first + u32((k + 1) % int(f.count))].vertex)
			ef, has := edge_faces[key]
			if !has do ef = {-1, -1}
			if ef[0] < 0 do ef[0] = fi
			else if ef[1] < 0 && ef[0] != fi do ef[1] = fi
			edge_faces[key] = ef
		}
	}
	faces_of_edge :: proc(edge_faces: map[Mesh_Edge_Key][2]int, a, b: u32) -> (int, int) {
		ef, has := edge_faces[mesh_edge_key(a, b)]
		return has ? ef[0] : -1, has ? ef[1] : -1
	}
	// Every picked edge must lie between two quads.
	for p in pairs {
		f0, f1 := faces_of_edge(edge_faces, p[0], p[1])
		if f0 < 0 || f1 < 0 || m.faces[f0].count != 4 || m.faces[f1].count != 4 do return false
	}
	// Each face corner that touches a picked edge moves inward by width along its face.
	FV :: struct { face: int, vertex: u32 }
	offset := make(map[FV]u32, context.temp_allocator)
	offset_uv := make(map[FV][2]f32, context.temp_allocator)
	moved_to := make(map[u32][dynamic]u32, context.temp_allocator)   // new points made for each old one
	touched := make(map[u32]int, context.temp_allocator)             // old point -> a face that moved it
	mesh_skin_ensure_len(m, len(m.positions))
	for f, fi in m.faces {
		for k in 0 ..< int(f.count) {
			c := m.corners[f.first + u32(k)]
			v := c.vertex
			prev := m.corners[f.first + u32((k + int(f.count) - 1) % int(f.count))]
			next := m.corners[f.first + u32((k + 1) % int(f.count))]
			sel_prev := mesh_edge_key(prev.vertex, v) in selected
			sel_next := mesh_edge_key(v, next.vertex) in selected
			if !sel_prev && !sel_next do continue
			target: [dynamic]Vec3
			defer delete(target)
			for pos in mesh_all_frames(m) {
				// Slide `width` along each side whose far edge is not picked; with both picked
				// that is width along both, where the two moved edge lines cross.
				along :: proc(from, to: Vec3) -> Vec3 {
					d := to - from
					l := linalg.length(d)
					return l > 1e-8 ? d / l : {}
				}
				dir := Vec3{}
				if sel_prev do dir += along(pos[v], pos[next.vertex])
				if sel_next do dir += along(pos[v], pos[prev.vertex])
				append(&target, pos[v] + dir * width)
			}
			// Two faces meeting along an untouched edge can move a corner to the same place;
			// share that point instead of leaving two coincident points.
			idx := u32(0)
			reuse := false
			for ex_idx in moved_to[v] {
				same := true
				for pos, f in mesh_all_frames(m) {
					if linalg.length(pos[ex_idx] - target[f]) > 1e-6 do same = false
				}
				if same { idx = ex_idx; reuse = true; break }
			}
			if !reuse {
				idx = u32(len(m.positions))
				for pos, f in mesh_all_frames(m) do append(pos, target[f])
				mesh_skin_push_copy(m, int(v))
				list := moved_to[v]
				if list == nil do list = make([dynamic]u32, context.temp_allocator)
				append(&list, idx)
				moved_to[v] = list
			}
			touched[v] = fi
			offset[FV{fi, v}] = idx
			offset_uv[FV{fi, v}] = c.uv
		}
	}
	// Rebuild the original faces with their corners moved onto the new side edges.
	corners: [dynamic]Mesh_Corner
	faces: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces)
	// The point the face across edge (v, w) moved v to, if it did. It lies on that edge.
	across :: proc(m: ^Mesh, edge_faces: map[Mesh_Edge_Key][2]int, offset: map[FV]u32, fi: int, v, w: u32) -> (u32, bool) {
		e0, e1 := faces_of_edge(edge_faces, v, w)
		other := e0 == fi ? e1 : e0
		if other < 0 do return 0, false
		return offset[FV{other, v}]
	}
	// A face that keeps a touched point takes in its neighbours' moved points on either side; with
	// both sides moved the old point is gone (the end of a picked chain at a box corner).
	keeps_point :: proc(m: ^Mesh, edge_faces: map[Mesh_Edge_Key][2]int, offset: map[FV]u32, fi, k: int) -> (before: u32, had_before: bool, after: u32, had_after: bool) {
		f := m.faces[fi]
		v := m.corners[int(f.first) + k].vertex
		prev := m.corners[int(f.first) + (k + int(f.count) - 1) % int(f.count)].vertex
		next := m.corners[int(f.first) + (k + 1) % int(f.count)].vertex
		before, had_before = across(m, edge_faces, offset, fi, v, prev)
		after, had_after = across(m, edge_faces, offset, fi, v, next)
		return
	}
	for f, fi in m.faces {
		first := u32(len(corners))
		for k in 0 ..< int(f.count) {
			c := m.corners[f.first + u32(k)]
			if idx, has := offset[FV{fi, c.vertex}]; has {
				c.vertex = idx
				append(&corners, c)
			} else if c.vertex in touched {
				// shortcut: the points taken in reuse this corner's texture position; interpolate
				// along the edge if beveled textured models show smears.
				b, hb, a, ha := keeps_point(m, edge_faces, offset, fi, k)
				if hb do append(&corners, Mesh_Corner{b, c.uv})
				if !(hb && ha) do append(&corners, c)
				if ha do append(&corners, Mesh_Corner{a, c.uv})
			} else {
				append(&corners, c)
			}
		}
		append(&faces, Mesh_Face{first, u32(len(corners)) - first, f.group, f.smooth})
	}
	// One narrow face per picked edge.
	for p in pairs {
		a, b := p[0], p[1]
		f0, f1 := faces_of_edge(edge_faces, a, b)
		// F contains a -> b in its winding; G contains b -> a.
		dir_ab := false
		{
			f := m.faces[f0]
			for k in 0 ..< 4 {
				if m.corners[f.first + u32(k)].vertex == a && m.corners[f.first + u32((k + 1) % 4)].vertex == b do dir_ab = true
			}
		}
		ff, gg := f0, f1
		if !dir_ab do ff, gg = f1, f0
		fa := offset[FV{ff, a}]; fb := offset[FV{ff, b}]
		ga := offset[FV{gg, a}]; gb := offset[FV{gg, b}]
		first := u32(len(corners))
		append(&corners, Mesh_Corner{fb, offset_uv[FV{ff, b}]}, Mesh_Corner{fa, offset_uv[FV{ff, a}]},
			Mesh_Corner{ga, offset_uv[FV{gg, a}]}, Mesh_Corner{gb, offset_uv[FV{gg, b}]})
		append(&faces, Mesh_Face{first, 4, m.faces[ff].group, m.faces[ff].smooth})
	}
	// Close each touched vertex with a patch through its moved face corners.
	// Patches in point order, so the result does not depend on map order (which varies per run).
	touched_points := make([dynamic]u32, 0, len(touched), context.temp_allocator)
	for v in touched do append(&touched_points, v)
	slice.sort(touched_points[:])
	for v in touched_points {
		start := touched[v]
		// Walk the faces around v through shared edges, starting at a face that moved it.
		cycle: [dynamic]int
		defer delete(cycle)
		fi := start
		for !slice.contains(cycle[:], fi) {   // the faces round one point are few
			append(&cycle, fi)
			f := m.faces[fi]
			next_v: u32
			for k in 0 ..< int(f.count) {
				if m.corners[f.first + u32(k)].vertex == v {
					next_v = m.corners[f.first + u32((k + 1) % int(f.count))].vertex
					break
				}
			}
			e0, e1 := faces_of_edge(edge_faces, v, next_v)
			next_f := e0 == fi ? e1 : e0
			if next_f < 0 do break
			fi = next_f
		}
		patch: [dynamic]u32
		patch_uv: [dynamic][2]f32
		defer delete(patch)
		defer delete(patch_uv)
		for fi2 in cycle {
			idx, has := offset[FV{fi2, v}]
			uv := offset_uv[FV{fi2, v}]
			if !has {   // an unmoved face: v stays in the patch only if the face kept it
				k := 0
				for kk in 0 ..< int(m.faces[fi2].count) do if m.corners[int(m.faces[fi2].first) + kk].vertex == v do k = kk
				_, hb, _, ha := keeps_point(m, edge_faces, offset, fi2, k)
				if hb && ha do continue
				idx = v
				uv = m.corners[int(m.faces[fi2].first) + k].uv
			}
			if slice.contains(patch[:], idx) do continue
			append(&patch, idx)
			append(&patch_uv, uv)
		}
		if len(patch) < 3 do continue
		// Orient the patch outwards using the average direction of the faces around v.
		pos := m.positions[:]
		normal := Vec3{}
		for fi2 in cycle {
			if fi2 < len(m.faces) && m.faces[fi2].count >= 3 do normal += face_normal_in(m^, pos, fi2)
		}
		nrm: Vec3
		for i in 0 ..< len(patch) {
			p := m.positions[patch[i]]
			q := m.positions[patch[(i + 1) % len(patch)]]
			nrm.x += (p.y - q.y) * (p.z + q.z)
			nrm.y += (p.z - q.z) * (p.x + q.x)
			nrm.z += (p.x - q.x) * (p.y + q.y)
		}
		first := u32(len(corners))
		if linalg.dot(nrm, normal) < 0 {
			for i := len(patch) - 1; i >= 0; i -= 1 do append(&corners, Mesh_Corner{patch[i], patch_uv[i]})
		} else {
			for i in 0 ..< len(patch) do append(&corners, Mesh_Corner{patch[i], patch_uv[i]})
		}
		append(&faces, Mesh_Face{first, u32(len(patch)), m.faces[cycle[0]].group, m.faces[cycle[0]].smooth})
	}
	for f in faces {
		seen := 0
		for i in 0 ..< f.count {
			dup := false
			for j in 0 ..< i do if corners[f.first + i].vertex == corners[f.first + j].vertex do dup = true
			if !dup do seen += 1
		}
		if seen < 3 do return false
	}

	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces
	corners, faces = nil, nil
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

@(private)
mesh_dissolve_internal :: proc(m: ^Mesh, corners: []int) -> bool {
	WF :: struct { c: [dynamic]Mesh_Corner, group: u16, smooth: bool }
	work: [dynamic]WF
	defer {
		for &w in work do delete(w.c)
		delete(work)
	}
	for f in m.faces {
		w := WF{group = f.group, smooth = f.smooth}
		for k in 0 ..< f.count do append(&w.c, m.corners[f.first + k])
		append(&work, w)
	}
	// Each edge's faces, found once; a merged face is followed to the face it became.
	edge_faces := make(map[Mesh_Edge_Key][3]int, context.temp_allocator)   // two faces and a count
	for f, fi in m.faces {
		for k in 0 ..< f.count {
			key := mesh_edge_key(m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex)
			e := edge_faces[key]
			if e[2] < 2 do e[e[2]] = fi
			e[2] += 1
			edge_faces[key] = e
		}
	}
	became := make([]int, len(m.faces), context.temp_allocator)
	for &b, i in became do b = i
	owner :: proc(became: []int, f: int) -> int {
		f := f
		for became[f] != f do f = became[f]
		return f
	}
	find_edge :: proc(c: []Mesh_Corner, u, v: u32) -> int {
		for k in 0 ..< len(c) {
			a, b := c[k].vertex, c[(k + 1) % len(c)].vertex
			if (a == u && b == v) || (a == v && b == u) do return k
		}
		return -1
	}
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		pts: [dynamic]u32
		mesh_element_points(m^, .Edge, c, &pts)
		defer delete(pts)
		if len(pts) != 2 do return false
		key := mesh_edge_key(pts[0], pts[1])
		if key in seen do continue
		seen[key] = true
		u, v := pts[0], pts[1]
		// Exactly two faces on the edge, and not (any longer) the same face.
		e := edge_faces[key]
		if e[2] != 2 do return false
		fi, gi := owner(became, e[0]), owner(became, e[1])
		if fi == gi do return false
		ui, vi := find_edge(work[fi].c[:], u, v), find_edge(work[gi].c[:], u, v)
		if ui < 0 || vi < 0 do return false
		// One face must run u -> v and the other v -> u; same direction means bad winding.
		f := work[fi]
		g := work[gi]
		fu := f.c[ui].vertex
		fv := f.c[(ui + 1) % len(f.c)].vertex
		gu := g.c[vi].vertex
		gv := g.c[(vi + 1) % len(g.c)].vertex
		if fu == gu && fv == gv do return false
		// Chain F from fv round to fu, and chain G from fu round to fv, skipping the shared ends.
		merged: [dynamic]Mesh_Corner
		for k in 0 ..< len(f.c) do append(&merged, f.c[(ui + 1 + k) % len(f.c)])
		for k in 1 ..< len(g.c) - 1 do append(&merged, g.c[(vi + 1 + k) % len(g.c)])
		delete(work[fi].c)
		work[fi].c = merged
		delete(work[gi].c)
		work[gi].c = nil
		became[gi] = fi
	}
	corners_out: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners_out)
	defer delete(faces_out)
	for w, wi in work {
		if became[wi] != wi do continue
		first := u32(len(corners_out))
		for c in w.c do append(&corners_out, c)
		append(&faces_out, Mesh_Face{first, u32(len(w.c)), w.group, w.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners_out, faces_out
	corners_out, faces_out = nil, nil
	m.version += 1
	return true
}

// Dissolve selected edges, merging the two different faces on each side. Points are left in
// place (the simple form: no straight-line point removal). Refuses the whole set on a bad edge.
mesh_dissolve_edges :: proc(m: ^Mesh, corners: []int) -> bool {
	if len(corners) == 0 do return false
	trial := mesh_clone(m^)
	defer mesh_destroy(&trial)
	if !mesh_dissolve_internal(&trial, corners) do return false
	mesh_destroy(m)
	m^ = mesh_clone(trial)
	return true
}

@(private)
mesh_extrude_edges_internal :: proc(m: ^Mesh, corners: []int, offset: Vec3) -> bool {
	Edge :: struct { a, b: u32, uv_a, uv_b: [2]f32, group: u16, smooth: bool }
	edges: [dynamic]Edge
	defer delete(edges)
	uses := make(map[Mesh_Edge_Key]int, context.temp_allocator)   // faces on each edge, counted once
	for g in m.faces do for k in 0 ..< g.count {
		uses[mesh_edge_key(m.corners[g.first + k].vertex, m.corners[g.first + (k + 1) % g.count].vertex)] += 1
	}
	seen := make(map[Mesh_Edge_Key]bool, context.temp_allocator)
	for c in corners {
		face, edge := mesh_corner_face(m^, c)
		if face < 0 do return false
		f := m.faces[face]
		a := m.corners[f.first + u32(edge)].vertex
		b := m.corners[f.first + u32((edge + 1) % int(f.count))].vertex
		key := mesh_edge_key(a, b)
		if key in seen do continue
		seen[key] = true
		if uses[key] != 1 do return false
		append(&edges, Edge{a, b,
			m.corners[f.first + u32(edge)].uv,
			m.corners[f.first + u32((edge + 1) % int(f.count))].uv,
			f.group, f.smooth})
	}
	if len(edges) == 0 do return false
	// One new point per picked endpoint, shared where picked edges meet.
	mesh_skin_ensure_len(m, len(m.positions))
	new_of := make(map[u32]u32, context.temp_allocator)
	for e in edges {
		for v in ([2]u32{e.a, e.b}) {
			if v in new_of do continue
			idx := u32(len(m.positions))
			for pos in mesh_all_frames(m) do append(pos, pos[v] + offset)
			mesh_skin_push_copy(m, int(v))
			new_of[v] = idx
		}
	}
	for e in edges {
		na := new_of[e.a]
		nb := new_of[e.b]
		// Face beside runs a -> b; the new quad uses b -> a to match it.
		q := [4]u32{e.b, e.a, na, nb}
		uv := [4][2]f32{e.uv_b, e.uv_a, e.uv_a, e.uv_b}
		if !mesh_add_face(m, q[:], uv[:], e.group, e.smooth) do return false
	}
	m.version += 1
	mesh_pose_refresh(m)
	return true
}

// Extrude selected open (boundary) edges as quads joining the old edge to an offset copy. New
// points are shared between picked edges that meet. Refuses the whole set unless every picked
// edge is a boundary edge.
mesh_extrude_edges :: proc(m: ^Mesh, corners: []int, offset: Vec3) -> bool {
	if len(corners) == 0 do return false
	trial := mesh_clone(m^)
	defer mesh_destroy(&trial)
	if !mesh_extrude_edges_internal(&trial, corners, offset) do return false
	mesh_destroy(m)
	m^ = mesh_clone(trial)
	return true
}

// Copy the picked faces with their own points, shared between the copies. All animation frames
// are copied, UVs/group/smoothing stay on each face, and the new face numbers are returned
// (temp memory, in original face order). Refuses the whole call on any bad face index.
mesh_duplicate_faces :: proc(m: ^Mesh, faces: []int) -> (new_faces: []int, ok: bool) {
	if len(faces) == 0 do return nil, false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	count := 0
	for fi in faces {
		if fi < 0 || fi >= len(m.faces) do return nil, false
		if !selected[fi] {
			selected[fi] = true
			count += 1
		}
	}
	if count == 0 do return nil, false
	remap := make([]int, len(m.positions), context.temp_allocator)
	mesh_skin_ensure_len(m, len(m.positions))
	for &r in remap do r = -1
	// New points first, shared by every copied face that uses the old point.
	for f, fi in m.faces {
		if !selected[fi] do continue
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			if remap[v] >= 0 do continue
			idx := len(m.positions)
			remap[v] = idx
			for pos in mesh_all_frames(m) do append(pos, pos[v])
			mesh_skin_push_copy(m, int(v))
		}
	}
	out: [dynamic]int
	out.allocator = context.temp_allocator
	face_count := len(m.faces)
	for fi in 0 ..< face_count {
		f := m.faces[fi]
		if !selected[fi] do continue
		first := u32(len(m.corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			c.vertex = u32(remap[c.vertex])
			append(&m.corners, c)
		}
		append(&out, len(m.faces))
		append(&m.faces, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	m.version += 1
	mesh_pose_refresh(m)
	return out[:], true
}

// Move picked faces into a new Mesh (points, frames, groups, images, names and tags included),
// leaving them out of m and dropping m's now unused points. Refuses without changing either
// mesh on a bad face index or empty selection.
mesh_separate :: proc(m: ^Mesh, faces: []int) -> (part: Mesh, ok: bool) {
	if len(faces) == 0 do return {}, false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	count := 0
	for fi in faces {
		if fi < 0 || fi >= len(m.faces) do return {}, false
		if !selected[fi] {
			selected[fi] = true
			count += 1
		}
	}
	if count == 0 do return {}, false
	part.version = 1   // no `source`: it is a new model, saved to a file of its own (never over m's)
	for b in m.bones {
		c := b
		c.name = strings.clone(b.name)
		append(&part.bones, c)
	}
	mesh_skin_ensure_len(m, len(m.positions))
	remap := make([]int, len(m.positions), context.temp_allocator)
	for &r in remap do r = -1
	// Collect only the points the picked faces use.
	for f, fi in m.faces {
		if !selected[fi] do continue
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			if remap[v] >= 0 do continue
			remap[v] = len(part.positions)
			append(&part.positions, m.positions[v])
			if len(m.skin) > 0 do append(&part.skin, mesh_skin_valid(&part, m.skin[v]))
		}
	}
	for old_frame in m.frames {
		nf: [dynamic]Vec3
		resize(&nf, len(part.positions))
		for new, old in remap do if new >= 0 do nf[new] = old_frame[old]
		append(&part.frames, nf)
	}
	for f, fi in m.faces {
		if !selected[fi] do continue
		first := u32(len(part.corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			c.vertex = u32(remap[c.vertex])
			append(&part.corners, c)
		}
		append(&part.faces, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	for g in m.groups do append(&part.groups, strings.clone(g))
	for n in m.frame_names do append(&part.frame_names, strings.clone(n))
	for g in m.group_images do append(&part.group_images, strings.clone(g))
	append(&part.group_alpha_cutoff, ..m.group_alpha_cutoff[:])
	append(&part.group_alpha_invert, ..m.group_alpha_invert[:])
	part.import_color = m.import_color
	part.has_import_color = m.has_import_color
	for t in m.tags {
		c := Mesh_Tag{name = strings.clone(t.name)}
		append(&c.frames, ..t.frames[:])
		append(&part.tags, c)
	}
	// Remove the moved faces from m and drop points only they used.
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	for f, fi in m.faces {
		if selected[fi] do continue
		first := u32(len(corners))
		for k in 0 ..< f.count do append(&corners, m.corners[f.first + k])
		append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_pose_refresh(m)
	mesh_pose_refresh(&part)
	return part, true
}

@(private)
mesh_attach_group :: proc(dst: ^Mesh, src: Mesh, src_groups: []int) {
	// Keep group_images and the cut-out settings parallel to groups on dst first.
	for len(dst.group_images) < len(dst.groups) do append(&dst.group_images, strings.clone(""))
	for len(dst.group_alpha_cutoff) < len(dst.groups) do append(&dst.group_alpha_cutoff, 0)
	for len(dst.group_alpha_invert) < len(dst.groups) do append(&dst.group_alpha_invert, false)
	for g, gi in src.groups {
		idx := -1
		for d, di in dst.groups {
			if d == g {
				idx = di
				break
			}
		}
		src_cutoff := src.group_alpha_cutoff[gi] if gi < len(src.group_alpha_cutoff) else 0
		src_invert := gi < len(src.group_alpha_invert) && src.group_alpha_invert[gi]
		if idx < 0 {
			idx = len(dst.groups)
			append(&dst.groups, strings.clone(g))
			img := ""
			if gi < len(src.group_images) do img = src.group_images[gi]
			append(&dst.group_images, strings.clone(img))
			append(&dst.group_alpha_cutoff, src_cutoff)
			append(&dst.group_alpha_invert, src_invert)
		} else {
			if idx < len(dst.group_images) && dst.group_images[idx] == "" {
				img := ""
				if gi < len(src.group_images) do img = src.group_images[gi]
				if img != "" do dst.group_images[idx] = strings.clone(img)
			}
			if idx < len(dst.group_alpha_cutoff) && dst.group_alpha_cutoff[idx] == 0 && src_cutoff > 0 {
				dst.group_alpha_cutoff[idx] = src_cutoff
				dst.group_alpha_invert[idx] = src_invert
			}
		}
		src_groups[gi] = idx
	}
	for len(dst.group_images) < len(dst.groups) do append(&dst.group_images, strings.clone(""))
	for len(dst.group_alpha_cutoff) < len(dst.groups) do append(&dst.group_alpha_cutoff, 0)
	for len(dst.group_alpha_invert) < len(dst.groups) do append(&dst.group_alpha_invert, false)
}

// Append src's points (transformed by xf, which takes src local space into dst local space),
// faces, corners/UVs and groups into dst. Equal frame counts append frame by frame; a source
// with no animation frames copies its base points into every dst frame; any other mismatch is
// refused before anything changes. A negative determinant mirrors faces and reverses winding.
mesh_attach :: proc(dst: ^Mesh, src: Mesh, xf: Mat4) -> bool {
	if len(src.frames) > 0 && len(src.frames) != len(dst.frames) do return false
	// Atomic: all validation is here before the first write to dst.
	m00, m01, m02 := xf[0][0], xf[0][1], xf[0][2]
	m10, m11, m12 := xf[1][0], xf[1][1], xf[1][2]
	m20, m21, m22 := xf[2][0], xf[2][1], xf[2][2]
	det := m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20)
	flip := det < 0
	transform :: proc(xf: Mat4, p: Vec3) -> Vec3 {
		v := linalg.matrix_mul_vector(xf, [4]f32{p.x, p.y, p.z, 1})
		if abs(v[3]) > 1e-9 && abs(v[3] - 1) > 1e-6 do return Vec3{v.x / v[3], v.y / v[3], v.z / v[3]}
		return Vec3{v.x, v.y, v.z}
	}
	// Groups first (no failure below this point, so dst is changed only as a whole).
	src_group_map := make([]int, len(src.groups), context.temp_allocator)
	for &m in src_group_map do m = 0
	mesh_attach_group(dst, src, src_group_map)
	old_n := len(dst.positions)
	base := u32(len(dst.positions))
	for p in src.positions do append(&dst.positions, transform(xf, p))
	if len(src.frames) > 0 {
		for frame, fi in src.frames {
			for p in frame do append(&dst.frames[fi], transform(xf, p))
		}
	} else {
		for &frame in dst.frames {
			for p in src.positions do append(&frame, transform(xf, p))
		}
	}
	// Keep dst's skin long enough for forward appended points. A source with a skin contributes
	// its weights where its bones exist in dst; otherwise its bones come along and are remapped.
	if len(src.skin) > 0 || len(dst.skin) > 0 {
		if len(dst.skin) > 0 {
			mesh_skin_ensure_len(dst, old_n)
		} else if len(src.skin) > 0 {
			for _ in 0 ..< old_n do append(&dst.skin, {})
		}
		merge_bones := false
		if len(src.skin) > 0 {
			for s in src.skin {
				for k in 0 ..< 4 {
					w := s.weight[k]
					if !(w > 0) do continue
					b := int(s.bone[k])
					if b < 0 || b >= len(src.bones) do continue
					if b >= len(dst.bones) do merge_bones = true
				}
			}
		}
		bone_offset := 0
		if merge_bones {
			bone_offset = len(dst.bones)
			for b in src.bones {
				c := b
				c.name = strings.clone(b.name)
				c.rest = xf * b.rest
				c.turn = 1
				c.move = {}
				if c.parent >= 0 do c.parent += bone_offset
				append(&dst.bones, c)
			}
		}
		for i in 0 ..< len(src.positions) {
			out: Mesh_Skin
			if i < len(src.skin) {
				s := src.skin[i]
				for k in 0 ..< 4 {
					w := s.weight[k]
					if !(w > 0) do continue
					b := int(s.bone[k])
					if b < 0 || b >= len(src.bones) do continue
					if merge_bones do b += bone_offset
					if b >= len(dst.bones) do continue
					out.bone[k] = u16(b)
					out.weight[k] = w
				}
			}
			append(&dst.skin, mesh_skin_valid(dst, out))
		}
	}
	for f in src.faces {
		first := u32(len(dst.corners))
		group := u16(0)
		if int(f.group) < len(src_group_map) do group = u16(src_group_map[f.group])
		if flip {
			for k := int(f.count) - 1; k >= 0; k -= 1 {
				c := src.corners[f.first + u32(k)]
				c.vertex = base + c.vertex
				append(&dst.corners, c)
			}
		} else {
			for k in 0 ..< f.count {
				c := src.corners[f.first + k]
				c.vertex = base + c.vertex
				append(&dst.corners, c)
			}
		}
		append(&dst.faces, Mesh_Face{first, f.count, group, f.smooth})
	}
	dst.version += 1
	mesh_pose_refresh(dst)
	return true
}

// Join picked triangles in pairs sharing an edge into flat, convex quads. Pairs are tried
// flattest first, then squarest, with face numbers breaking ties. Points, frames, UVs, groups
// and smoothing are kept. Empty `faces` means every face. Returns how many quads were made.
mesh_tris_to_quads :: proc(m: ^Mesh, faces: []int) -> int {
	if len(m.faces) == 0 do return 0
	selected := make([]bool, len(m.faces), context.temp_allocator)
	if len(faces) == 0 {
		for fi in 0 ..< len(m.faces) do selected[fi] = true
	} else {
		for fi in faces {
			if fi < 0 || fi >= len(m.faces) do return 0
			selected[fi] = true
		}
	}
	// Edge -> up to two triangle faces. Built once in face order.
	Pair_Info :: struct { count, a, b: int }
	edge_map := make(map[Mesh_Edge_Key]Pair_Info, context.temp_allocator)
	for f, fi in m.faces {
		if !selected[fi] || f.count != 3 do continue
		for k in 0 ..< 3 {
			a := m.corners[f.first + u32(k)].vertex
			b := m.corners[f.first + u32((k + 1) % 3)].vertex
			key := mesh_edge_key(a, b)
			pi := edge_map[key]
			if pi.count == 0 {
				pi.a = fi
			} else if pi.count == 1 {
				pi.b = fi
			}
			pi.count += 1
			edge_map[key] = pi
		}
	}
	Candidate :: struct {
		f1, f2: int,
		quad:   [4]u32,
		uv:     [4][2]f32,
		flat:   f32,
		square: f32,
	}
	flat_cos := f32(math.cos(math.PI * 10 / 180))
	cands: [dynamic]Candidate
	defer delete(cands)
	dir_edge :: proc(m: ^Mesh, fi: int, a, b: u32) -> (i: int, forward: bool) {
		f := m.faces[fi]
		for k in 0 ..< 3 {
			p := m.corners[f.first + u32(k)].vertex
			q := m.corners[f.first + u32((k + 1) % 3)].vertex
			if p == a && q == b do return k, true
			if p == b && q == a do return k, false
		}
		return -1, false
	}
	for f, fi in m.faces {
		if !selected[fi] || f.count != 3 do continue
		for k in 0 ..< 3 {
			a := m.corners[f.first + u32(k)].vertex
			b := m.corners[f.first + u32((k + 1) % 3)].vertex
			pi := edge_map[mesh_edge_key(a, b)]
			if pi.count != 2 do continue
			other := pi.b if pi.a == fi else pi.a
			if fi >= other do continue
			F, G := m.faces[fi], m.faces[other]
			if F.group != G.group || F.smooth != G.smooth do continue
			iF, fwdF := dir_edge(m, fi, a, b)
			iG, fwdG := dir_edge(m, other, a, b)
			if iF < 0 || iG < 0 || fwdF == fwdG do continue
			// F runs a -> b; G runs b -> a.
			ff, gg := fi, other
			if !fwdF {
				ff, gg = other, fi
				F, G = G, F
			}
			fF, fG := m.faces[ff], m.faces[gg]
			// F cyclic a,b,c and G cyclic b,a,d; merged quad is b,c,a,d.
			// Re-find a and b corners in F/G directly from the directed edge.
			i_fa, _ := dir_edge(m, ff, a, b)   // a -> b
			i_ga, _ := dir_edge(m, gg, b, a)   // b -> a
			cF := m.corners[fF.first + u32((i_fa + 2) % 3)]
			cG := m.corners[fG.first + u32((i_ga + 2) % 3)]
			corner_a := m.corners[fF.first + u32(i_fa)]
			corner_b := m.corners[fF.first + u32((i_fa + 1) % 3)]
			quad := [4]u32{corner_b.vertex, cF.vertex, corner_a.vertex, cG.vertex}
			uv := [4][2]f32{corner_b.uv, cF.uv, corner_a.uv, cG.uv}
			// Flatness and convexity from the merged outline.
			p0, p1, p2, p3 := m.positions[quad[0]], m.positions[quad[1]], m.positions[quad[2]], m.positions[quad[3]]
			nF := linalg.cross(p1 - p0, p2 - p0)
			nG := linalg.cross(p3 - p2, p0 - p2)
			lF, lG := linalg.length(nF), linalg.length(nG)
			if lF < 1e-8 || lG < 1e-8 do continue
			dot := linalg.dot(nF / lF, nG / lG)
			if dot < flat_cos do continue
			// Convex: every turn goes the same way round the merged normal.
			nrm := linalg.cross(p1 - p0, p2 - p0)
			convex := true
			pp := [4]Vec3{p0, p1, p2, p3}
			for q in 0 ..< 4 {
				e1 := pp[(q + 1) % 4] - pp[q]
				e2 := pp[(q + 2) % 4] - pp[(q + 1) % 4]
				if linalg.dot(linalg.cross(e1, e2), nrm) <= 1e-8 {
					convex = false
					break
				}
			}
			if !convex do continue
			// Squareness: all four edges nearly the same length.
			lens := [4]f32{}
			for q in 0 ..< 4 do lens[q] = linalg.length(pp[(q + 1) % 4] - pp[q])
			lo, hi := lens[0], lens[0]
			for l in lens {
				lo = min(lo, l)
				hi = max(hi, l)
			}
			if hi < 1e-8 do continue
			append(&cands, Candidate{ff, gg, quad, uv, dot, lo / hi})
		}
	}
	less :: proc(a, b: Candidate) -> bool {
		if abs(a.flat - b.flat) > 1e-6 do return a.flat > b.flat
		if abs(a.square - b.square) > 1e-6 do return a.square > b.square
		if a.f1 != b.f1 do return a.f1 < b.f1
		return a.f2 < b.f2
	}
	slice.sort_by(cands[:], less)
	Merged :: struct { has: bool, quad: [4]u32, uv: [4][2]f32 }
	merged := make([]Merged, len(m.faces), context.temp_allocator)
	skip := make([]bool, len(m.faces), context.temp_allocator)
	used := make([]bool, len(m.faces), context.temp_allocator)
	made := 0
	for c in cands {
		if used[c.f1] || used[c.f2] do continue
		used[c.f1], used[c.f2] = true, true
		p, q := min(c.f1, c.f2), max(c.f1, c.f2)
		merged[p] = Merged{true, c.quad, c.uv}
		skip[q] = true
		made += 1
	}
	if made == 0 do return 0
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners)
	defer delete(faces_out)
	for f, fi in m.faces {
		if skip[fi] do continue
		first := u32(len(corners))
		if merged[fi].has {
			for k in 0 ..< 4 do append(&corners, Mesh_Corner{merged[fi].quad[k], merged[fi].uv[k]})
			append(&faces_out, Mesh_Face{first, 4, f.group, f.smooth})
		} else {
			for k in 0 ..< f.count do append(&corners, m.corners[f.first + k])
			append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
		}
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	corners, faces_out = nil, nil
	m.version += 1
	return made
}

@(private)
tri_cross2 :: proc(a, b, c: [2]f32) -> f32 {
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

@(private)
tri_point_in :: proc(p, a, b, c: [2]f32) -> bool {
	c1 := tri_cross2(a, b, p)
	c2 := tri_cross2(b, c, p)
	c3 := tri_cross2(c, a, p)
	has_neg := c1 < -1e-9 || c2 < -1e-9 || c3 < -1e-9
	has_pos := c1 > 1e-9 || c2 > 1e-9 || c3 > 1e-9
	return !(has_neg && has_pos)
}

// Split picked faces (all when empty) into triangles by ear clipping, so concave polygons come
// out correctly. UVs, groups, smoothing, points and frames are kept. Atomic on bad indices or a
// polygon that cannot be clipped.
mesh_triangulate :: proc(m: ^Mesh, faces: []int) -> bool {
	if len(m.faces) == 0 do return false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	if len(faces) == 0 {
		for fi in 0 ..< len(m.faces) do selected[fi] = true
	} else {
		for fi in faces {
			if fi < 0 || fi >= len(m.faces) do return false
			selected[fi] = true
		}
	}
	corners_out: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	defer delete(corners_out)
	defer delete(faces_out)
	changed := false
	for f, fi in m.faces {
		first := u32(len(corners_out))
		if !selected[fi] || f.count == 3 {
			for k in 0 ..< f.count do append(&corners_out, m.corners[f.first + k])
			append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
			continue
		}
		changed = true
		// Shared triangulation: ear-clips concave faces, fans what cannot be clipped, and drops
		// triangles whose corners repeat a point.
		buf := make([]u32, int(f.count - 2) * 3, context.temp_allocator)
		tn := mesh_face_triangles(m^, m.positions[:], f, buf)
		for ti in 0 ..< tn {
			c0 := buf[ti * 3]
			c1 := buf[ti * 3 + 1]
			c2 := buf[ti * 3 + 2]
			first_t := u32(len(corners_out))
			append(&corners_out, m.corners[c0], m.corners[c1], m.corners[c2])
			append(&faces_out, Mesh_Face{first_t, 3, f.group, f.smooth})
		}
	}
	if !changed do return true
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners_out, faces_out
	corners_out, faces_out = nil, nil
	m.version += 1
	return true
}

// --- Loop selection walks ---

@(private)
Loop_Edge :: struct {
	a, b:       u32,
	corner:     int,      // earliest corner index, the way edit mode names an edge
	faces:      [2]int,
	face_count: int,
}

@(private)
Loop_Vertex :: struct {
	edges: [5]int,        // up to five; five or more means not a four-edge point
	count: int,
}

// Append the geometric edge loop through the edge starting at `corner` to `out`, each edge named
// by its earliest corner.  At a point with four edges the walk takes the opposite edge; it stops
// at any other point or when it comes back to the start.  False when `corner` is not an edge.
mesh_edge_loop :: proc(m: ^Mesh, corner: int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	fi, _ := mesh_corner_face(m^, corner)
	if fi < 0 do return false

	edges: [dynamic]Loop_Edge
	defer delete(edges)
	edge_at := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	corner_edge := make([]int, len(m.corners), context.temp_allocator)
	for i in 0 ..< len(corner_edge) do corner_edge[i] = -1
	inc := make(map[u32]Loop_Vertex, context.temp_allocator)

	add_vertex_edge :: proc(inc: ^map[u32]Loop_Vertex, v: u32, eid: int) {
		vi := inc[v]
		if vi.count < len(vi.edges) {
			vi.edges[vi.count] = eid
			vi.count += 1
			inc[v] = vi
		}
	}

	for f, f_idx in m.faces {
		count := int(f.count)
		if count < 2 do continue
		for k in 0 ..< count {
			ci := int(f.first) + k
			a := m.corners[ci].vertex
			b := m.corners[int(f.first) + (k + 1) % count].vertex
			if a == b do continue
			key := mesh_edge_key(a, b)
			eid, found := edge_at[key]
			if !found {
				eid = len(edges)
				edge_at[key] = eid
				append(&edges, Loop_Edge{a = a, b = b, corner = ci, faces = {f_idx, -1}, face_count = 1})
				add_vertex_edge(&inc, a, eid)
				add_vertex_edge(&inc, b, eid)
			} else {
				e := &edges[eid]
				if e.faces[0] != f_idx && e.faces[1] != f_idx && e.face_count < 2 {
					e.faces[e.face_count] = f_idx
					e.face_count += 1
				}
			}
			corner_edge[ci] = eid
		}
	}
	start := corner_edge[corner]
	if start < 0 do return false

	// The edge opposite `eid` at vertex `v`, or -1 when v is not a four-edge point.
	next_at :: proc(m: ^Mesh, edges: []Loop_Edge, inc: ^map[u32]Loop_Vertex, corner_edge: []int, eid: int, v: u32) -> int {
		vi, has := inc[v]
		if !has || vi.count != 4 do return -1
		// Every face around the point must be a quad; a triangle touching a four-edge
		// point ends the loop rather than walking through a non-quad face.
		for i in 0 ..< vi.count {
			ne := edges[vi.edges[i]]
			for fi in 0 ..< ne.face_count {
				if m.faces[ne.faces[fi]].count != 4 do return -1
			}
		}
		e := edges[eid]
		adj: [8]int
		adj_n := 0
		for fi in 0 ..< e.face_count {
			f := m.faces[e.faces[fi]]
			count := int(f.count)
			for k in 0 ..< count {
				if m.corners[int(f.first) + k].vertex != v do continue
				prev := corner_edge[int(f.first) + (k + count - 1) % count]
				next := corner_edge[int(f.first) + k]
				if prev != eid && adj_n < len(adj) {
					adj[adj_n] = prev
					adj_n += 1
				}
				if next != eid && adj_n < len(adj) {
					adj[adj_n] = next
					adj_n += 1
				}
			}
		}
		opp := -1
		for i in 0 ..< vi.count {
			id := vi.edges[i]
			if id == eid do continue
			adjacent := false
			for j in 0 ..< adj_n do if adj[j] == id do adjacent = true
			if adjacent do continue
			if opp >= 0 do return -1   // ambiguous at a non-manifold point
			opp = id
		}
		return opp
	}

	visited := make([]bool, len(edges), context.temp_allocator)
	visited[start] = true
	append(out, edges[start].corner)
	for endpoint in ([2]u32{edges[start].a, edges[start].b}) {
		cur := start
		v := endpoint
		for {
			ne := next_at(m, edges[:], &inc, corner_edge, cur, v)
			if ne < 0 || ne >= len(edges) || visited[ne] do break
			visited[ne] = true
			append(out, edges[ne].corner)
			e := edges[ne]
			v = e.b if e.a == v else e.a
			cur = ne
		}
	}
	return true
}

@(private)
Loop_Face_Edge :: struct {
	faces: [2]int,
	count: int,
}

// Append the face ring through `face`, crossing the edge `corner` first (the same strip a Loop
// cut through that edge would cut), to `out`.  Stops at non-quads, boundaries, or the start.
mesh_face_loop :: proc(m: ^Mesh, face: int, corner: int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil || face < 0 || face >= len(m.faces) do return false
	f := m.faces[face]
	if f.count != 4 do return false
	cf, k := mesh_corner_face(m^, corner)
	if cf != face || k < 0 || k >= 4 do return false

	edge_faces := make(map[Mesh_Edge_Key]Loop_Face_Edge, context.temp_allocator)
	for g, gi in m.faces {
		count := int(g.count)
		for j in 0 ..< count {
			a := m.corners[int(g.first) + j].vertex
			b := m.corners[int(g.first) + (j + 1) % count].vertex
			key := mesh_edge_key(a, b)
			rec := edge_faces[key]
			if rec.count == 0 {
				rec.faces[0] = gi
				rec.count = 1
			} else if rec.faces[0] != gi && rec.count < 2 {
				rec.faces[1] = gi
				rec.count = 2
			}
			edge_faces[key] = rec
		}
	}
	across :: proc(m: ^Mesh, edge_faces: ^map[Mesh_Edge_Key]Loop_Face_Edge, from, edge: int, visited: []bool) -> (int, int) {
		ff := m.faces[from]
		count := int(ff.count)
		a := m.corners[int(ff.first) + edge].vertex
		b := m.corners[int(ff.first) + (edge + 1) % count].vertex
		key := mesh_edge_key(a, b)
		rec, has := edge_faces[key]
		if !has do return -1, -1
		next := -1
		for i in 0 ..< rec.count {
			nf := rec.faces[i]
			if nf != from && nf >= 0 {
				next = nf
				break
			}
		}
		if next < 0 || visited[next] || m.faces[next].count != 4 do return -1, -1
		nf := m.faces[next]
		for j in 0 ..< 4 {
			p := m.corners[int(nf.first) + j].vertex
			q := m.corners[int(nf.first) + (j + 1) % 4].vertex
			if (p == a && q == b) || (p == b && q == a) do return next, j
		}
		return -1, -1
	}

	visited := make([]bool, len(m.faces), context.temp_allocator)
	visited[face] = true
	append(out, face)
	for direction in 0 ..< 2 {
		cur_face := face
		cur_edge := (k + 2) % 4 if direction == 0 else k
		for {
			nf, ne := across(m, &edge_faces, cur_face, cur_edge, visited)
			if nf < 0 do break
			visited[nf] = true
			append(out, nf)
			cur_face, cur_edge = nf, (ne + 2) % 4
		}
	}
	return true
}

// --- Grow / shrink selection (append-only) ---

@(private)
Geo_Edge :: struct {
	a, b:       u32,
	corner:     int,
	faces:      [2]int,
	face_count: int,
}

@(private)
Geo_Adj :: struct {
	edges:       [dynamic]Geo_Edge,
	corner_edge: []int,     // Mesh.corners index -> geometric edge id
	point_head:  []int,     // Mesh.positions index -> first incidence node
	inc_edge:    [dynamic]int,
	inc_next:    [dynamic]int,
}

@(private)
geo_adj_add_point :: proc(adj: ^Geo_Adj, v: u32, eid: int) {
	if int(v) >= len(adj.point_head) do return
	node := len(adj.inc_edge)
	append(&adj.inc_edge, eid)
	append(&adj.inc_next, adj.point_head[v])
	adj.point_head[v] = node
}

@(private)
geo_adj_build :: proc(m: ^Mesh) -> Geo_Adj {
	adj: Geo_Adj
	adj.edges.allocator = context.temp_allocator
	adj.inc_edge.allocator = context.temp_allocator
	adj.inc_next.allocator = context.temp_allocator
	adj.corner_edge = make([]int, len(m.corners), context.temp_allocator)
	for i in 0 ..< len(adj.corner_edge) do adj.corner_edge[i] = -1
	adj.point_head = make([]int, len(m.positions), context.temp_allocator)
	for i in 0 ..< len(adj.point_head) do adj.point_head[i] = -1
	edge_at := make(map[Mesh_Edge_Key]int, context.temp_allocator)
	for f, fi in m.faces {
		count := int(f.count)
		if count < 2 do continue
		for k in 0 ..< count {
			ci := int(f.first) + k
			a := m.corners[ci].vertex
			b := m.corners[int(f.first) + (k + 1) % count].vertex
			if a == b || int(a) >= len(m.positions) || int(b) >= len(m.positions) do continue
			key := mesh_edge_key(a, b)
			eid, found := edge_at[key]
			if !found {
				eid = len(adj.edges)
				edge_at[key] = eid
				append(&adj.edges, Geo_Edge{a = a, b = b, corner = ci, faces = {fi, -1}, face_count = 1})
				geo_adj_add_point(&adj, a, eid)
				geo_adj_add_point(&adj, b, eid)
			} else {
				e := &adj.edges[eid]
				if e.face_count < 2 && e.faces[0] != fi && e.faces[1] != fi {
					e.faces[e.face_count] = fi
					e.face_count += 1
				}
			}
			adj.corner_edge[ci] = eid
		}
	}
	return adj
}

@(private)
geo_other_endpoint :: proc(e: Geo_Edge, v: u32) -> u32 {
	return e.b if e.a == v else e.a
}

@(private)
geo_any_at_point_unpicked :: proc(adj: ^Geo_Adj, v: u32, picked: []bool) -> bool {
	for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
		eid := adj.inc_edge[node]
		if !picked[eid] do return true
	}
	return false
}

// Grow the picks one step: points to edge neighbours, edges to edges sharing a picked point,
// faces to faces sharing a picked edge.  `selected` holds indices of the current kind and the
// result is unique, in index order.  Adjacency is built once, so the work is linear.
mesh_grow_selection :: proc(m: ^Mesh, kind: Mesh_Element, selected: []int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	out_len := len(out^)
	switch kind {
	case .Point:
		if out_len < 0 do return false
		picked := make([]bool, len(m.positions), context.temp_allocator)
		result := make([]bool, len(m.positions), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) { picked[i] = true; result[i] = true }
		adj := geo_adj_build(m)
		for v in 0 ..< len(picked) {
			if !picked[v] do continue
			for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
				other := geo_other_endpoint(adj.edges[adj.inc_edge[node]], u32(v))
				if int(other) < len(result) do result[other] = true
			}
		}
		for i in 0 ..< len(result) do if result[i] do append(out, i)
	case .Edge:
		adj := geo_adj_build(m)
		picked := make([]bool, len(adj.edges), context.temp_allocator)
		result := make([]bool, len(adj.edges), context.temp_allocator)
		for i in selected {
			if i < 0 || i >= len(adj.corner_edge) do continue
			eid := adj.corner_edge[i]
			if eid >= 0 do picked[eid] = true
		}
		for eid in 0 ..< len(adj.edges) do if picked[eid] do result[eid] = true
		for eid in 0 ..< len(adj.edges) {
			if !picked[eid] do continue
			e := adj.edges[eid]
			for v in ([2]u32{e.a, e.b}) {
				for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
					result[adj.inc_edge[node]] = true
				}
			}
		}
		for eid in 0 ..< len(adj.edges) do if result[eid] do append(out, adj.edges[eid].corner)
	case .Face:
		adj := geo_adj_build(m)
		picked := make([]bool, len(m.faces), context.temp_allocator)
		result := make([]bool, len(m.faces), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) { picked[i] = true; result[i] = true }
		for fi in 0 ..< len(m.faces) {
			if !picked[fi] do continue
			f := m.faces[fi]
			for k in 0 ..< int(f.count) {
				eid := adj.corner_edge[int(f.first) + k]
				if eid < 0 do continue
				e := adj.edges[eid]
				for j in 0 ..< e.face_count {
					other := e.faces[j]
					if other >= 0 && other < len(result) do result[other] = true
				}
			}
		}
		for i in 0 ..< len(result) do if result[i] do append(out, i)
	}
	return true
}

// Shrink the picks: drop every picked element that touches an unpicked neighbour (along an
// edge for points, at a shared point for edges, across a shared edge for faces).
mesh_shrink_selection :: proc(m: ^Mesh, kind: Mesh_Element, selected: []int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	switch kind {
	case .Point:
		picked := make([]bool, len(m.positions), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) do picked[i] = true
		adj := geo_adj_build(m)
		for v in 0 ..< len(picked) {
			if !picked[v] do continue
			border := false
			for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
				other := geo_other_endpoint(adj.edges[adj.inc_edge[node]], u32(v))
				if int(other) < len(picked) && !picked[other] { border = true; break }
			}
			if !border do append(out, v)
		}
	case .Edge:
		adj := geo_adj_build(m)
		picked := make([]bool, len(adj.edges), context.temp_allocator)
		for i in selected {
			if i < 0 || i >= len(adj.corner_edge) do continue
			eid := adj.corner_edge[i]
			if eid >= 0 do picked[eid] = true
		}
		for eid in 0 ..< len(adj.edges) {
			if !picked[eid] do continue
			e := adj.edges[eid]
			if geo_any_at_point_unpicked(&adj, e.a, picked) || geo_any_at_point_unpicked(&adj, e.b, picked) do continue
			append(out, e.corner)
		}
	case .Face:
		adj := geo_adj_build(m)
		picked := make([]bool, len(m.faces), context.temp_allocator)
		for i in selected do if i >= 0 && i < len(picked) do picked[i] = true
		for fi in 0 ..< len(m.faces) {
			if !picked[fi] do continue
			f := m.faces[fi]
			border := false
			for k in 0 ..< int(f.count) {
				eid := adj.corner_edge[int(f.first) + k]
				if eid < 0 do continue
				e := adj.edges[eid]
				for j in 0 ..< e.face_count {
					other := e.faces[j]
					if other >= 0 && other < len(picked) && !picked[other] { border = true; break }
				}
				if border do break
			}
			if !border do append(out, fi)
		}
	}
	return true
}

// Append every element of the connected piece containing `index` (points via edges, edges via
// shared points, faces via shared edges), in index order.  Builds adjacency once: linear time.
mesh_connected_selection :: proc(m: ^Mesh, kind: Mesh_Element, index: int, out: ^[dynamic]int) -> bool {
	if m == nil || out == nil do return false
	switch kind {
	case .Point:
		if index < 0 || index >= len(m.positions) do return false
		adj := geo_adj_build(m)
		visited := make([]bool, len(m.positions), context.temp_allocator)
		queue: [dynamic]int
		queue.allocator = context.temp_allocator
		append(&queue, index)
		visited[index] = true
		for head := 0; head < len(queue); head += 1 {
			v := queue[head]
			for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
				other := int(geo_other_endpoint(adj.edges[adj.inc_edge[node]], u32(v)))
				if other >= 0 && other < len(visited) && !visited[other] {
					visited[other] = true
					append(&queue, other)
				}
			}
		}
		for i in 0 ..< len(visited) do if visited[i] do append(out, i)
	case .Edge:
		adj := geo_adj_build(m)
		if index < 0 || index >= len(adj.corner_edge) do return false
		start := adj.corner_edge[index]
		if start < 0 do return false
		visited := make([]bool, len(adj.edges), context.temp_allocator)
		queue: [dynamic]int
		queue.allocator = context.temp_allocator
		append(&queue, start)
		visited[start] = true
		for head := 0; head < len(queue); head += 1 {
			e := adj.edges[queue[head]]
			for v in ([2]u32{e.a, e.b}) {
				for node := adj.point_head[v]; node >= 0; node = adj.inc_next[node] {
					ne := adj.inc_edge[node]
					if !visited[ne] {
						visited[ne] = true
						append(&queue, ne)
					}
				}
			}
		}
		for eid in 0 ..< len(adj.edges) do if visited[eid] do append(out, adj.edges[eid].corner)
	case .Face:
		if index < 0 || index >= len(m.faces) do return false
		adj := geo_adj_build(m)
		visited := make([]bool, len(m.faces), context.temp_allocator)
		queue: [dynamic]int
		queue.allocator = context.temp_allocator
		append(&queue, index)
		visited[index] = true
		for head := 0; head < len(queue); head += 1 {
			f := m.faces[queue[head]]
			for k in 0 ..< int(f.count) {
				eid := adj.corner_edge[int(f.first) + k]
				if eid < 0 do continue
				e := adj.edges[eid]
				for j in 0 ..< e.face_count {
					other := e.faces[j]
					if other >= 0 && other < len(visited) && !visited[other] {
						visited[other] = true
						append(&queue, other)
					}
				}
			}
		}
		for i in 0 ..< len(visited) do if visited[i] do append(out, i)
	}
	return true
}

// ---------------------------------------------------------------- UV unwrap

@(private)
Unwrap_Chart :: struct {
	faces:                 [dynamic]int,
	normal:                Vec3,
	u_axis, v_axis, ref:   Vec3,
	min_u, min_v:          f32,
	max_u, max_v:          f32,
	width, height:         f32,
	x, y:                  f32,
}

@(private)
unwrap_pack :: proc(charts: []Unwrap_Chart, order: []int, scale, pad: f32, store := false) -> bool {
	usable := 1 - 2 * pad
	if usable <= 0 do return false
	x := pad
	y := pad
	shelf_h := f32(0)
	eps := f32(1e-6)
	for ci in order {
		c := &charts[ci]
		rw := c.width * scale
		rh := c.height * scale
		if rw > usable + eps || rh > usable + eps do return false
		if x > pad && x + rw > 1 - pad + eps {
			x = pad
			y += shelf_h + pad
			shelf_h = 0
		}
		if y + rh > 1 - pad + eps do return false
		if store {
			c.x = x
			c.y = y
		}
		if rh > shelf_h do shelf_h = rh
		x += rw + pad
	}
	return true
}

// Give every face texture positions in [0,1] with no overlap: faces are split into charts by
// normal (the six box directions, with seams where adjacent faces turn away from each other),
// each chart is projected flat, and all charts are shelf-packed at one common texel scale.
// Only corner UVs change; points, faces and animation frames stay untouched. Call between
// mesh_edit_begin/mesh_edit_commit from a tool for a single undo step.
mesh_unwrap :: proc(m: ^Mesh, margin: f32 = 0.02) -> bool {
	n_faces := len(m.faces)
	if n_faces == 0 do return false
	pad := clamp(margin, 0, 0.45)
	scratch := context.temp_allocator
	normals := make([]Vec3, n_faces, scratch)
	buckets := make([]u8, n_faces, scratch)
	parent := make([]int, n_faces, scratch)
	for i in 0 ..< n_faces do parent[i] = i
	find :: proc(parent: []int, i: int) -> int {
		root := i
		for parent[root] != root do root = parent[root]
		j := i
		for parent[j] != root {
			next := parent[j]
			parent[j] = root
			j = next
		}
		return root
	}
	unite :: proc(parent: []int, a, b: int) {
		ra := find(parent, a)
		rb := find(parent, b)
		if ra != rb do parent[rb] = ra
	}
	edges := make(map[Mesh_Edge_Key]int, scratch)
	reserve(&edges, len(m.corners))
	for fi in 0 ..< n_faces {
		f := m.faces[fi]
		n := mesh_face_normal(m^, fi)
		normals[fi] = n
		ax, ay, az := abs(n.x), abs(n.y), abs(n.z)
		if ax >= ay && ax >= az do buckets[fi] = 0 if n.x >= 0 else 1
		else if ay >= az do buckets[fi] = 2 if n.y >= 0 else 3
		else do buckets[fi] = 4 if n.z >= 0 else 5
		for k in 0 ..< int(f.count) {
			a := m.corners[f.first + u32(k)].vertex
			b := m.corners[f.first + u32((k + 1) % int(f.count))].vertex
			if a == b do continue
			key := mesh_edge_key(a, b)
			if prev, has := edges[key]; has {
				if buckets[prev] == buckets[fi] && linalg.dot(normals[prev], n) >= 0.7 do unite(parent, prev, fi)
			} else {
				edges[key] = fi
			}
		}
	}

	root_chart := make([]int, n_faces, scratch)
	for i in 0 ..< n_faces do root_chart[i] = -1
	charts: [dynamic]Unwrap_Chart
	charts.allocator = scratch
	chart_faces: [dynamic][dynamic]int
	chart_faces.allocator = scratch
	for fi in 0 ..< n_faces {
		root := find(parent, fi)
		ci := root_chart[root]
		if ci < 0 {
			ci = len(charts)
			root_chart[root] = ci
			fc: [dynamic]int
			fc.allocator = scratch
			append(&charts, Unwrap_Chart{faces = fc})
			append(&chart_faces, fc)
		}
		append(&chart_faces[ci], fi)
		charts[ci].normal += normals[fi]
	}
	for ci in 0 ..< len(charts) {
		charts[ci].faces = chart_faces[ci]
		// Project along the chart's box axis, not its average normal: every face in the chart is
		// within 55 degrees of that axis, so no face can fold over another when flattened.
		b := buckets[charts[ci].faces[0]]
		n := Vec3{1,0,0} if b == 0 else Vec3{-1,0,0} if b == 1 else Vec3{0,1,0} if b == 2 else Vec3{0,-1,0} if b == 3 else Vec3{0,0,1} if b == 4 else Vec3{0,0,-1}
		charts[ci].normal = n
		a := Vec3{0, 0, 1} if abs(n.z) < 0.9 else Vec3{0, 1, 0}
		u := linalg.cross(a, n)
		ul := linalg.length(u)
		u = u / ul if ul > 1e-12 else Vec3{1, 0, 0}
		v := linalg.cross(n, u)
		charts[ci].u_axis = u
		charts[ci].v_axis = v
		f0 := m.faces[charts[ci].faces[0]]
		charts[ci].ref = m.positions[m.corners[f0.first].vertex]
		min_u, min_v := f32(1e30), f32(1e30)
		max_u, max_v := f32(-1e30), f32(-1e30)
		for fi in charts[ci].faces {
			f := m.faces[fi]
			for k in 0 ..< int(f.count) {
				p := m.positions[m.corners[f.first + u32(k)].vertex] - charts[ci].ref
				pu := linalg.dot(p, u)
				pv := linalg.dot(p, v)
				if pu < min_u do min_u = pu
				if pu > max_u do max_u = pu
				if pv < min_v do min_v = pv
				if pv > max_v do max_v = pv
			}
		}
		charts[ci].min_u, charts[ci].max_u = min_u, max_u
		charts[ci].min_v, charts[ci].max_v = min_v, max_v
		charts[ci].width = max(max_u - min_u, 0)
		charts[ci].height = max(max_v - min_v, 0)
	}

	Order :: struct { index: int, height, width: f32 }
	ord := make([]Order, len(charts), scratch)
	for i in 0 ..< len(charts) do ord[i] = Order{i, charts[i].height, charts[i].width}
	slice.sort_by(ord, proc(a, b: Order) -> bool {
		if a.height != b.height do return a.height > b.height
		if a.width != b.width do return a.width > b.width
		return a.index < b.index
	})
	order := make([]int, len(charts), scratch)
	for o, i in ord do order[i] = o.index

	usable := 1 - 2 * pad
	hi := f32(1e30)
	for c in charts {
		if c.width > 1e-12 do hi = min(hi, usable / c.width)
		if c.height > 1e-12 do hi = min(hi, usable / c.height)
	}
	if hi == 1e30 do hi = 1
	lo := f32(0)
	for _ in 0 ..< 40 {
		mid := (lo + hi) * 0.5
		if unwrap_pack(charts[:], order, mid, pad) {
			lo = mid
		} else {
			hi = mid
		}
	}
	scale := lo * 0.999999
	if scale <= 0 do scale = 1e-9
	unwrap_pack(charts[:], order, scale, pad, true)

	for ci in 0 ..< len(charts) {
		c := &charts[ci]
		for fi in c.faces {
			f := m.faces[fi]
			for k in 0 ..< int(f.count) {
				corner := &m.corners[f.first + u32(k)]
				d := m.positions[corner.vertex] - c.ref
				u := (linalg.dot(d, c.u_axis) - c.min_u) * scale + c.x
				v := (linalg.dot(d, c.v_axis) - c.min_v) * scale + c.y
				corner.uv = {clamp(u, 0, 1), clamp(v, 0, 1)}
			}
		}
	}
	m.version += 1
	return true
}

// Unwrap as one undo step for a tool.
mesh_unwrap_step :: proc(s: ^Scene, h: ^History, id: Mesh_ID, margin: f32 = 0.02) -> bool {
	m := find_mesh(s, id)
	if m == nil || len(m.faces) == 0 do return false
	before := mesh_edit_begin(s, id)
	_ = mesh_unwrap(m, margin)
	mesh_edit_commit(s, h, id, before)
	return true
}
