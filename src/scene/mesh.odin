// SPDX-License-Identifier: GPL-2.0-or-later
// Polygon meshes: points, and faces of three or more corners. Faces keep their corner count
// (quads stay quads) because editing works on faces; renderers ask for triangles.
package scene

import "core:math/linalg"
import "core:strings"

Mesh_ID :: distinct u32   // 1-based place in Scene.meshes; 0 is "no mesh"

// One corner of one face: which point, and where it sits on a texture. Texture positions live
// on corners, not points, so two faces can meet at a point with different texture positions.
Mesh_Corner :: struct {
	vertex:   u32,
	uv:       [2]f32,
	light_uv: [2]f32,   // into Mesh.lightmap
	color:    [4]u8,    // baked light (Prelight), linear; alpha 0: none (corners the tools make start so)
}

// The colour of a corner as the renderers use it: white when it has none.
corner_color :: proc(c: Mesh_Corner) -> [3]f32 {
	if c.color.a == 0 do return {1, 1, 1}
	return {f32(c.color.r), f32(c.color.g), f32(c.color.b)} / 255
}

// The colour halfway along an edge, for the tools that split one.
corner_color_mid :: proc(a, b: Mesh_Corner) -> [4]u8 {
	if a.color.a == 0 || b.color.a == 0 do return a.color if b.color.a == 0 else b.color
	return {u8((u32(a.color.r) + u32(b.color.r)) / 2), u8((u32(a.color.g) + u32(b.color.g)) / 2), u8((u32(a.color.b) + u32(b.color.b)) / 2), 255}
}

// Whether any corner has a colour (Prelight was used on it).
mesh_has_colors :: proc(m: Mesh) -> bool {
	for c in m.corners do if c.color.a != 0 do return true
	return false
}

mesh_clear_colors :: proc(m: ^Mesh) {
	for &c in m.corners do c.color = {}
	m.version += 1
}

// A face is `count` corners starting at `first` in Mesh.corners, counter-clockwise seen from outside.
Mesh_Face :: struct {
	first, count: u32,
	group:        u16,    // place in Mesh.groups: a named part (an OBJ group, a model surface)
	smooth:       bool,   // shade as part of a curved surface, not as a flat facet
}

// A named attachment point of an animated model (for example "tag_weapon"): where it is and
// which way it faces, in every frame.
Mesh_Tag :: struct {
	name:   string,
	frames: [dynamic]Mesh_Tag_Frame,
}

Mesh_Tag_Frame :: struct { origin: Vec3, axis: [3]Vec3 }

// A frame that is one pose of a run the game plays round by itself (a torch's flame).
Frame_Loop :: struct {
	loop:  u16,   // which run: frames next to each other with the same number; 0 for none
	until: f32,   // seconds from the run's start to where this pose ends
}

Mesh :: struct {
	source:    string,   // the file it was read from, as given; the scene file refers to it
	positions: [dynamic]Vec3,
	corners:   [dynamic]Mesh_Corner,
	faces:     [dynamic]Mesh_Face,
	groups:    [dynamic]string,
	version:   u64,      // bumped on every change, so renderers know when to rebuild what they cache
	saved:     u64,      // the version that is in the file; different means there are unsaved changes
	stand_in:  bool,     // a box in place of a model whose file can't be read just now
	// Animation, kept whole from the model files that have it. `positions` is frame 0, the one
	// shown and edited; `frames` holds frames 1 and on, each as long as `positions`.
	frames:       [dynamic][dynamic]Vec3,
	frame_names:  [dynamic]string,   // one per frame, frame 0 first; may be empty
	frame_loops:  [dynamic]Frame_Loop,   // one per frame, frame 0 first; may be shorter: the rest stand alone
	group_shaders: [dynamic]string,   // per group: original shader, independent of its preview picture, "" for none
	group_images: [dynamic]string,   // per group: the image name the file stores, "" for none
	group_texture_paths: [dynamic]string,   // per group: load-time resolved plain image path, "" when unknown
	group_alpha_cutoff: [dynamic]f32,   // per group: alpha below this is invisible; 0 means opaque
	group_alpha_invert: [dynamic]bool,  // per group: cut alpha at or above the cutoff instead
	lightmap:     string,   // a compiled level's baked light (path or data: URI), read through each corner's light_uv; "" for none
	group_fullbright: [dynamic]string,   // per group: a picture of the texels the game draws unlit (Quake's fullbright colours), black elsewhere, or ""; may be shorter than groups
	group_emission: [dynamic]Vec3,
	group_opacity: [dynamic]f32,   // per group: how opaque the game draws it see-through (Quake II trans33/66, Quake III blended shaders), 0 for solid; may be shorter than groups  // per group: light it gives off in the raytracer (a Quake III surface light); may be shorter than groups
	group_look:   [dynamic]u32,   // per group: the look its faces wear, see looks.odin; may be shorter than groups
	group_mask:   [dynamic]string,   // per group: the picture of its painted finish, see finish.odin; "" for none, may be shorter than groups
	import_color:   Vec3,   // material colour from the model file (glTF baseColorFactor)
	has_import_color: bool,
	import_scale:   f32,    // uniform scale applied when imported; 0 means 1
	tags:         [dynamic]Mesh_Tag,
	shown:        int,               // the frame the renderers draw; 0 is `positions`, and editing uses 0
	bones:        [dynamic]Mesh_Bone,  // see rig.odin
	skin:         [dynamic]Mesh_Skin,  // one per point when rigged; a point past the end follows no bone
	keys:         [dynamic]Bone_Key,   // animation keys on the bones, see rig_keys.odin
	moves:        [dynamic]Move_Mark,  // named moves on the key timeline, see rig_moves.odin
	loop:         bool,                // the keys play round: after the last key the pose blends back to the first
	kept_normals:   [dynamic]Vec3,     // the model file's own, see mesh_kept.odin
	kept_triangles: [dynamic]Kept_Triangle,
	posed:        [dynamic]Vec3,       // `positions` in the current pose; empty when unposed
	recipe:       Recipe,              // the numbers it was made from, see recipe.odin
	library:      string,              // the library file it was added from, "" for none; the model is its own copy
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
	delete(m.frame_loops)
	delete(m.kept_normals)
	delete(m.kept_triangles)
	for g in m.group_shaders do delete(g)
	for g in m.group_images do delete(g)
	delete(m.group_shaders)
	delete(m.group_images)
	for g in m.group_texture_paths do delete(g)
	delete(m.group_texture_paths)
	delete(m.group_alpha_cutoff)
	delete(m.group_alpha_invert)
	delete(m.group_emission)
	delete(m.group_opacity)
	delete(m.group_look)
	for g in m.group_mask do delete(g)
	delete(m.group_mask)
	for g in m.group_fullbright do delete(g)
	delete(m.group_fullbright)
	delete(m.lightmap)
	for t in m.tags {
		delete(t.name)
		delete(t.frames)
	}
	delete(m.tags)
	for b in m.bones do delete(b.name)
	delete(m.bones)
	delete(m.skin)
	delete(m.keys)
	delete(m.moves)
	delete(m.posed)
	recipe_destroy(&m.recipe)
	delete(m.library)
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

mesh_clone :: proc(m: Mesh) -> Mesh {
	out := Mesh{source = strings.clone(m.source), version = m.version, saved = m.saved, import_color = m.import_color, has_import_color = m.has_import_color, import_scale = m.import_scale, shown = m.shown, loop = m.loop}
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
	append(&out.frame_loops, ..m.frame_loops[:])
	for g in m.group_shaders do append(&out.group_shaders, strings.clone(g))
	for g in m.group_images do append(&out.group_images, strings.clone(g))
	for g in m.group_texture_paths do append(&out.group_texture_paths, strings.clone(g))
	append(&out.group_alpha_cutoff, ..m.group_alpha_cutoff[:])
	append(&out.group_alpha_invert, ..m.group_alpha_invert[:])
	append(&out.group_emission, ..m.group_emission[:])
	append(&out.group_opacity, ..m.group_opacity[:])
	append(&out.group_look, ..m.group_look[:])
	for g in m.group_mask do append(&out.group_mask, strings.clone(g))
	for g in m.group_fullbright do append(&out.group_fullbright, strings.clone(g))
	out.lightmap = strings.clone(m.lightmap)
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
	append(&out.keys, ..m.keys[:])
	append(&out.moves, ..m.moves[:])
	append(&out.posed, ..m.posed[:])
	append(&out.kept_normals, ..m.kept_normals[:])
	append(&out.kept_triangles, ..m.kept_triangles[:])
	out.recipe = recipe_clone(m.recipe)
	out.library = strings.clone(m.library)
	out.stand_in = m.stand_in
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
		append(&m.corners, Mesh_Corner{vertex = v, uv = uv})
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

// A picture supplied by the artist replaces the imported surface's shader.
// Resolving a preview of that shader leaves the name intact.
mesh_drop_shader :: proc(m: ^Mesh, group: int) {
	if group < 0 || group >= len(m.group_shaders) do return
	delete(m.group_shaders[group])
	m.group_shaders[group] = ""
}
