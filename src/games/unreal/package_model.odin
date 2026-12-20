// SPDX-License-Identifier: GPL-2.0-or-later
// The two geometry objects of a map package. A Polys object is a brush as the mapper built it:
// a list of flat polygons. A Model is a brush's holder and, for the level itself, the compiled
// result of all brushes cut together (the BSP): the walls exactly as the game draws them.
package unreal

// Polygon and surface flags used here.
PF_INVISIBLE     :: u32(0x00000001)
PF_MASKED        :: u32(0x00000002)
PF_TRANSLUCENT   :: u32(0x00000004)
PF_FAKE_BACKDROP :: u32(0x00000080)   // the sky shows through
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
}

Bsp_Surf :: struct {
	texture:   int,   // object reference
	flags:     u32,
	base:      int,   // in Model.points
	normal:    int,   // in Model.vectors, as are the two texture axes
	texture_u: int,
	texture_v: int,
	pan:       [2]f32,
}

Model :: struct {
	polys:   int,   // object reference of the brush's Polys
	vectors: [][3]f32,
	points:  [][3]f32,
	nodes:   []Bsp_Node,
	surfs:   []Bsp_Surf,
	verts:   []int,   // each a place in points
	sound:   bool,    // every face's numbers lie inside the lists above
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
		r_take(&r, 16)   // plane
		r_take(&r, 8)    // zone mask
		r_u8(&r)         // flags
		n.vert_pool = r_index(&r)
		n.surf = r_index(&r)
		r_index(&r)      // back, front and same-plane children
		r_index(&r)
		r_index(&r)
		r_index(&r)      // collision bound
		r_index(&r)      // render bound
		// UT2004: a bounding sphere. Packages before version 126 are taken to keep two; none
		// was at hand to check, and all of UT2004's own maps are 126 to 128.
		if is_ue2(p) do r_take(&r, 16 if p.version >= 126 else 32)
		r_index(&r)      // zones
		r_index(&r)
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
		if !is_ue2(p) {
			r_index(&r)   // lightmap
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
	// zones, and nothing past them is needed.
	if r_i32(&r) == 0 do m.polys = r_index(&r)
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
