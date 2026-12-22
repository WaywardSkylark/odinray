// SPDX-License-Identifier: GPL-2.0-or-later
// The two geometry objects of a map package. A Polys object is a brush as the mapper built it:
// a list of flat polygons. A Model is a brush's holder and, for the level itself, the compiled
// result of all brushes cut together (the BSP): the walls exactly as the game draws them.
package unreal

import "core:math"

// Polygon and surface flags used here.
PF_INVISIBLE     :: u32(0x00000001)
PF_MASKED        :: u32(0x00000002)
PF_TRANSLUCENT   :: u32(0x00000004)
PF_FAKE_BACKDROP :: u32(0x00000080)   // the sky shows through
PF_UNLIT         :: u32(0x00400000)
PF_PORTAL        :: u32(0x04000000)

// One polygon of a brush, in the brush's own space.
Poly :: struct {
	base, normal:         [3]f32,
	texture_u, texture_v: [3]f32,   // texture axes: a point's texel is dot(point - base, axis) + pan
	vertices:             [][3]f32,
	flags:                u32,
	texture:              int,      // object reference
	pan:                  [2]f32,
}

// Read a Polys export. The polygons use the temp allocator.
read_polys :: proc(p: ^Package, e: ^Export) -> (polys: []Poly, ok: bool) {
	_, r := export_props(p, e)
	count := r_i32(&r)
	r_i32(&r)   // room kept for more, the same number
	if r.bad || count < 0 || count > (len(r.data) - r.at) / 58 do return nil, false   // 58: the least a polygon takes
	out := make([dynamic]Poly, 0, count, context.temp_allocator)
	for _ in 0 ..< count {
		po: Poly
		n := r_index(&r)
		if r.bad || n < 0 || n > 64 do return nil, false
		po.base = r_vec(&r)
		po.normal = r_vec(&r)
		po.texture_u = r_vec(&r)
		po.texture_v = r_vec(&r)
		po.vertices = make([][3]f32, n, context.temp_allocator)
		for &v in po.vertices do v = r_vec(&r)
		po.flags = r_u32(&r)
		r_index(&r)   // the brush actor
		po.texture = r_index(&r)
		r_index(&r)   // item name
		r_index(&r)   // link
		r_index(&r)   // brush polygon number
		if p.version < 78 {
			u := f32(i16(r_u16(&r)))
			v := f32(i16(r_u16(&r)))
			po.pan = {u, v}   // UT2004 keeps the pan in the base point
		}
		if p.version >= 106 do r_f32(&r)   // lightmap scale
		if r.bad do return nil, false
		append(&out, po)
	}
	return out[:], true
}

// One convex face of the compiled level: a fan of points with its surface.
Bsp_Node :: struct {
	vert_pool: int,   // first of its entries in Model.verts
	surf:      int,
	count:     int,   // how many points; 0 for a node that only splits space
	plane:     [4]f32,   // a point is in front when dot(xyz, point) - w > 0
	back:      int,      // the nodes behind and in front, -1 for none
	front:     int,
	zone:      [2]int,   // the zone behind and in front
	collision: int,      // its hull's start in Model.hulls, -1 for none
}

Bsp_Surf :: struct {
	texture:   int,   // object reference
	flags:     u32,
	base:      int,   // in Model.points
	normal:    int,   // in Model.vectors, as are the two texture axes
	texture_u: int,
	texture_v: int,
	pan:       [2]f32,
	lightmap:  int,   // UT99: in Model.lightmaps, -1 for none
}

// A surface's lumel grid (UT99): for each light in its list, one bit per lumel, set where that
// light sees the lumel. Lumel (x, y) lies at texture coordinates pan + (x, y) * scale.
Lightmap_Index :: struct {
	offset:       int,      // in Model.light_bits
	pan:          [2]f32,
	size:         [2]int,
	scale:        [2]f32,
	light_actors: int,      // in Model.light_actors, -1 for none
}

Model :: struct {
	polys:   int,   // object reference of the brush's Polys
	vectors: [][3]f32,
	points:  [][3]f32,
	nodes:   []Bsp_Node,
	surfs:   []Bsp_Surf,
	verts:   []int,   // each a place in points
	sound:   bool,    // every face's numbers lie inside the lists above
	zones:   int,
	hulls:   []i32,   // UT99 levels: per hull, nodes (HULL_FLIP for the plane reversed), -1, box
	lightmaps:    []Lightmap_Index,   // UT99 levels, as are the two below
	light_bits:   []u8,
	light_actors: []int,   // lists of light actor references, each ended by 0
}

HULL_FLIP :: i32(0x40000000)   // in Model.hulls: the node's plane taken the other way round

// What the game finds at a point, by its own walk down the level's tree from node 0 (the
// engine's PointRegion and point check, UT99): the zone (the game kills a player it finds in
// zone 0), and whether the point is in rock it collides with. Rock behind a node counts only
// inside the node's collision hull: without one, the game lets players through.
model_point :: proc(m: ^Model, at: [3]f32) -> (zone: int, solid: bool) {
	if len(m.nodes) == 0 do return 0, false
	i, front := 0, false
	for _ in 0 ..< len(m.nodes) {
		n := m.nodes[i]
		front = n.plane.x * at.x + n.plane.y * at.y + n.plane.z * at.z - n.plane.w > 0
		next := n.front if front else n.back
		if next < 0 || next >= len(m.nodes) do break
		i = next
	}
	n := m.nodes[i]
	zone = n.zone[1 if front else 0]
	if front || n.collision < 0 || n.collision >= len(m.hulls) do return zone, false
	for e in m.hulls[n.collision:] {
		if e == -1 do return zone, true
		j := int(e & ~HULL_FLIP)
		if j < 0 || j >= len(m.nodes) do return zone, false
		pl := m.nodes[j].plane
		d := pl.x * at.x + pl.y * at.y + pl.z * at.z - pl.w
		if (d > 0) != (e & HULL_FLIP != 0) do return zone, false
	}
	return zone, false
}

// Whether a light (an actor reference) lights surface surf at point at, as the map's bits say;
// listed tells whether the light is in the surface's list at all.
model_lumel :: proc(m: ^Model, surf: int, at: [3]f32, light: int) -> (lit, listed: bool) {
	if surf < 0 || surf >= len(m.surfs) do return
	s := m.surfs[surf]
	if s.lightmap < 0 || s.lightmap >= len(m.lightmaps) do return
	l := m.lightmaps[s.lightmap]
	if l.light_actors < 0 || l.scale.x == 0 || l.scale.y == 0 do return
	if s.base >= len(m.points) || s.texture_u >= len(m.vectors) || s.texture_v >= len(m.vectors) do return
	d := at - m.points[s.base]
	tu, tv := m.vectors[s.texture_u], m.vectors[s.texture_v]
	x := int(math.round((d.x * tu.x + d.y * tu.y + d.z * tu.z - l.pan.x) / l.scale.x))
	y := int(math.round((d.x * tv.x + d.y * tv.y + d.z * tv.z - l.pan.y) / l.scale.y))
	if x < 0 || y < 0 || x >= l.size.x || y >= l.size.y do return
	row := (l.size.x + 7) / 8
	for k := 0; l.light_actors + k < len(m.light_actors); k += 1 {
		a := m.light_actors[l.light_actors + k]
		if a == 0 do return
		if a != light do continue
		i := l.offset + k * row * l.size.y + y * row + x / 8
		if i >= len(m.light_bits) do return false, true
		return m.light_bits[i] & (1 << uint(x % 8)) != 0, true
	}
	return
}

// A list's length, refused when the bytes left could not hold that many items of at least
// each bytes: a damaged file must not make the reader set aside memory for a list it lacks.
@(private)
read_count :: proc(r: ^Reader, each: int) -> int {
	n := r_index(r)
	if n < 0 || n > (len(r.data) - r.at) / each do r.bad = true
	return 0 if r.bad else n
}

@(private)
read_vectors :: proc(r: ^Reader) -> [][3]f32 {
	n := read_count(r, 12)
	out := make([][3]f32, n, context.temp_allocator)
	for &v in out do v = r_vec(r)
	return out
}

// Read a Model export: its compiled faces when it has any, and a brush's Polys reference.
// The lists use the temp allocator.
read_model :: proc(p: ^Package, e: ^Export) -> (m: Model, ok: bool) {
	_, r := export_props(p, e)
	r_take(&r, 25)   // bounding box: two corners and a valid byte
	r_take(&r, 16)   // bounding sphere
	m.vectors = read_vectors(&r)
	m.points = read_vectors(&r)
	node_count := read_count(&r, 43)
	nodes := make([dynamic]Bsp_Node, 0, node_count, context.temp_allocator)
	for _ in 0 ..< node_count {
		if r.bad do break
		n: Bsp_Node
		for &c in n.plane do c = r_f32(&r)
		r_take(&r, 8)    // zone mask
		r_u8(&r)         // flags
		n.vert_pool = r_index(&r)
		n.surf = r_index(&r)
		n.back = r_index(&r)
		n.front = r_index(&r)
		r_index(&r)      // the next node on the same plane
		n.collision = r_index(&r)
		r_index(&r)      // render bound
		// UT2004: a bounding sphere. Packages before version 126 are taken to keep two; none
		// was at hand to check, and all of UT2004's own maps are 126 to 128.
		if is_ue2(p) do r_take(&r, 16 if p.version >= 126 else 32)
		n.zone[0] = r_index(&r)
		n.zone[1] = r_index(&r)
		n.count = int(r_u8(&r))
		r_take(&r, 8)    // leaves
		if is_ue2(p) do r_take(&r, 12)   // UT2004: section, first vertex, lightmap
		append(&nodes, n)
	}
	m.nodes = nodes[:]
	surf_count := read_count(&r, 12)
	surfs := make([dynamic]Bsp_Surf, 0, surf_count, context.temp_allocator)
	for _ in 0 ..< surf_count {
		if r.bad do break
		s: Bsp_Surf
		s.texture = r_index(&r)
		s.flags = r_u32(&r)
		s.base = r_index(&r)
		s.normal = r_index(&r)
		s.texture_u = r_index(&r)
		s.texture_v = r_index(&r)
		s.lightmap = -1
		if !is_ue2(p) {
			s.lightmap = r_index(&r)
			r_index(&r)   // brush polygon
			u := f32(i16(r_u16(&r)))
			v := f32(i16(r_u16(&r)))
			s.pan = {u, v}
			r_index(&r)   // brush actor
		} else {
			r_index(&r)      // brush polygon
			r_index(&r)      // brush actor
			r_take(&r, 16)   // plane
			r_f32(&r)        // lightmap scale
		}
		append(&surfs, s)
	}
	m.surfs = surfs[:]
	vert_count := read_count(&r, 2)
	verts := make([]int, vert_count, context.temp_allocator)
	for &v in verts {
		v = r_index(&r)
		r_index(&r)   // side
	}
	m.verts = verts
	r_i32(&r)   // shared sides
	// A brush's model has no zones and its Polys reference comes next; the level's model has
	// zones.
	m.zones = r_i32(&r)
	if m.zones == 0 do m.polys = r_index(&r)
	// UT99 levels: on to the collision hulls (layout checked on the game's own maps).
	// A copy of the reader: the hulls are only for checks, and a level drawn needs none of it.
	if t := r; m.zones > 0 && !is_ue2(p) {
		for _ in 0 ..< m.zones {
			r_index(&t)       // zone actor
			r_take(&t, 16)    // connectivity, visibility
		}
		r_index(&t)           // Polys
		maps := make([]Lightmap_Index, read_count(&t, 26), context.temp_allocator)
		for &l in maps {
			l.offset = r_i32(&t)
			pan := r_vec(&t)
			l.pan = pan.xy
			l.size = {r_index(&t), r_index(&t)}
			l.scale = {r_f32(&t), r_f32(&t)}
			l.light_actors = r_i32(&t)
		}
		bits := r_take(&t, read_count(&t, 1))
		r_take(&t, read_count(&t, 25) * 25)   // bounds
		hulls := make([]i32, read_count(&t, 4), context.temp_allocator)
		for &h in hulls do h = i32(r_i32(&t))
		leaves := read_count(&t, 11)
		for _ in 0 ..< leaves {   // zone, lights, volumetric lights, visible zones
			r_index(&t)
			r_index(&t)
			r_index(&t)
			r_take(&t, 8)
		}
		actors := make([]int, read_count(&t, 1), context.temp_allocator)
		for &a in actors do a = r_index(&t)
		if !t.bad do m.hulls, m.lightmaps, m.light_bits, m.light_actors = hulls, maps, bits, actors
	}
	if r.bad do return m, false
	m.sound = model_sound(&m)
	return m, true
}

// Whether every face of the compiled model points at things that exist: a layout read wrongly
// shows here, as nonsense numbers.
@(private)
model_sound :: proc(m: ^Model) -> bool {
	inside :: proc(i, n: int) -> bool { return i >= 0 && i < n }
	for n in m.nodes {
		if n.count == 0 do continue
		if !inside(n.surf, len(m.surfs)) || n.vert_pool < 0 || n.vert_pool + n.count > len(m.verts) do return false
		s := m.surfs[n.surf]
		if !inside(s.base, len(m.points)) || !inside(s.normal, len(m.vectors)) do return false
		if !inside(s.texture_u, len(m.vectors)) || !inside(s.texture_v, len(m.vectors)) do return false
		for k in 0 ..< n.count do if !inside(m.verts[n.vert_pool + k], len(m.points)) do return false
	}
	return true
}
