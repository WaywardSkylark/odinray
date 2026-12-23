// SPDX-License-Identifier: GPL-2.0-or-later
// Models that can't be made of brushes, as UT2004's own maps have them: a StaticMesh in the map, which
// stops players and shots by its triangles, an actor where it stands, and its baked light, one colour
// a corner. The layout of what follows the triangles was read from the maps and packages of the game.
package unreal

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "src:levels"
import "src:maths"
import "src:scene"

UT2_MESH_CORNERS_MAX :: 65535   // a triangle names its corners with 16 bits
UT2_LEAF_TRIANGLES :: 5         // to a box of the collision tree at most, as in the game's own meshes
UT2_MESH_FORMAT :: 11           // what its own meshes say

@(private = "file")
Mesh_Vertex :: struct {
	at, normal: scene.Vec3,   // in odinray's space, around the prop's middle
	uv:         [2]f32,
	lit_at:     scene.Vec3,   // where its light is taken: a little inside its face, clear of the wall it touches
}

// The triangles of one material: they and their corners stand together in the mesh's lists.
@(private = "file")
Mesh_Part :: struct {
	texture:            int,
	first, count:       int,   // triangles
	corners, corners_n: int,
}

// A box round some triangles: either two smaller boxes, the second right after the first, or triangles.
@(private = "file")
Tree_Box :: struct {
	lo, hi:       [3]f32,
	leaf:         bool,
	first, count: int,   // a leaf's triangles; first is the first smaller box otherwise
}

// Write the level's props into the map; left_out says why some can't be (temp allocator). False when
// the baker was stopped.
@(private)
ut2_props :: proc(u: ^Unr, lvl: ^levels.Level, baker: levels.Lightmap_Baker) -> (left_out: []string, ok: bool) {
	w := &u.w
	left := make([dynamic]string, context.temp_allocator)
	for &p, i in lvl.props {
		verts, tris, parts := prop_triangles(&p, lvl.materials[p.material] if p.material >= 0 && p.material < len(lvl.materials) else {})
		if len(tris) == 0 {
			append(&left, p.why)
			continue
		}
		if len(verts) > UT2_MESH_CORNERS_MAX || len(tris) > UT2_MESH_CORNERS_MAX {
			append(&left, fmt.tprintf("%s; as a mesh: more than %d corners or triangles", p.why, UT2_MESH_CORNERS_MAX))
			continue
		}
		// a part says with 16 bits where in the list of corners it starts
		if parts[len(parts) - 1].first * 3 > UT2_MESH_CORNERS_MAX {
			append(&left, fmt.tprintf("%s; as a mesh: more than %d triangles before its last picture", p.why, UT2_MESH_CORNERS_MAX / 3))
			continue
		}
		materials := levels.prop_materials(lvl, &p)
		for &part in parts do part.texture = u.textures[materials[part.texture]] if materials[part.texture] >= 0 && materials[part.texture] < len(u.textures) else u.world_tex
		mesh := pw_export(w, pw_class(w, "Engine", "StaticMesh"), fmt.tprintf("OdinMesh%d", i), RF_LOAD_ALL | RF_PUBLIC | RF_STANDALONE)
		light := pw_export(w, pw_class(w, "Engine", "StaticMeshInstance"), fmt.tprintf("StaticMeshInstance%d", i), RF_LOAD_ALL)
		solid := p.surface != .No_Collision && p.surface != .Water
		write_static_mesh(u, mesh, verts, tris, parts, solid)
		glow := write_mesh_light(u, lvl, light, &p, verts, baker) or_return

		at := to_unreal(p.middle, u.game)
		o, actor := unr_actor(u, "StaticMeshActor", fmt.tprintf("StaticMeshActor%d", i), at)
		put_object(w, o, "StaticMesh", mesh)
		put_object(w, o, "StaticMeshInstance", light)
		if glow > 0 do put_byte(w, o, "AmbientGlow", glow)
		put_vector(w, o, "ColLocation", at)
		if !solid do for name in ([]string{"bCollideActors", "bBlockActors", "bBlockKarma"}) do put_bool(w, o, name, false)
		put_end(w, o)
		append(&u.actors, actor)
	}
	return left[:], true
}

// The prop's triangles and their corners: a flat face has its own, smooth ones share theirs. They come by
// part; a part's texture is the group it is of, for now.
@(private = "file")
prop_triangles :: proc(p: ^levels.Prop, material: levels.Material) -> (verts: []Mesh_Vertex, tris: [][3]int, parts: []Mesh_Part) {
	m := &p.mesh
	corners := levels.prop_corners(p, material, false)
	Key :: struct { vertex: u32, uv: [2]f32, face, group: int }
	runs := make([dynamic]Mesh_Part, context.temp_allocator)
	index := make(map[Key]int, context.temp_allocator)
	out := make([dynamic]Mesh_Vertex, context.temp_allocator)
	list := make([dynamic][3]int, context.temp_allocator)
	round := make([]scene.Vec3, len(m.positions), context.temp_allocator)   // the smooth faces' normals at each point
	for f in m.faces do if f.smooth {
		n := scene.mesh_face_direction(m^, m.positions[:], f)
		for c in m.corners[f.first:][:f.count] do round[c.vertex] += n
	}
	for group in 0 ..< max(len(p.pictures), 1) {
		run := Mesh_Part{texture = group, first = len(list), corners = len(out)}
		for f, face in m.faces {
			if int(f.group) != group || f.count < 3 do continue
			normal := linalg.normalize0(scene.mesh_face_direction(m^, m.positions[:], f))
			if normal == {} do continue
			middle: scene.Vec3
			for c in m.corners[f.first:][:f.count] do middle += m.positions[c.vertex] / f32(f.count)
			buf := make([]u32, int(f.count - 2) * 3, context.temp_allocator)
			for t in 0 ..< scene.mesh_face_triangles(m^, m.positions[:], f, buf) {
				tri: [3]int
				for k in 0 ..< 3 {
					c := corners[buf[t * 3 + k]]
					key := Key{c.vertex, c.uv, -1 if f.smooth else face, group}
					at, had := index[key]
					if !had {
						at = len(out)
						index[key] = at
						pos := m.positions[c.vertex]
						n := linalg.normalize0(round[c.vertex]) if f.smooth else normal
						way := middle - pos
						append(&out, Mesh_Vertex{pos, normal if n == {} else n, c.uv, pos + way * min(0.5, f32(UT2_LIFT_IN) / unreal_scale(.UT2004) / max(linalg.length(way), 1e-6))})
					}
					tri[k] = at
				}
				append(&list, tri)
			}
		}
		run.count, run.corners_n = len(list) - run.first, len(out) - run.corners
		if run.count > 0 do append(&runs, run)
	}
	return out[:], list[:], runs[:]
}

// The collision tree: each box halved across its longest side. Puts the triangles in the leaves' order.
@(private)
collision_tree :: proc(points: [][3]f32, tris: [][3]int) -> []Tree_Box {
	boxes := make([dynamic]Tree_Box, 1, max(len(tris), 1), context.temp_allocator)
	middles := make([][3]f32, len(tris), context.temp_allocator)
	order := make([]int, len(tris), context.temp_allocator)
	for t, i in tris {
		middles[i] = (points[t[0]] + points[t[1]] + points[t[2]]) / 3
		order[i] = i
	}
	halve :: proc(boxes: ^[dynamic]Tree_Box, at: int, points: [][3]f32, tris: [][3]int, middles: [][3]f32, order: []int, first: int) {
		b := Tree_Box{lo = max(f32), hi = min(f32), leaf = len(order) <= UT2_LEAF_TRIANGLES, first = first, count = len(order)}
		for i in order do for v in tris[i] do b.lo, b.hi = linalg.min(b.lo, points[v]), linalg.max(b.hi, points[v])
		if b.leaf {
			boxes[at] = b
			return
		}
		size := b.hi - b.lo
		axis := 0
		for k in 1 ..< 3 do if size[k] > size[axis] do axis = k
		By :: struct { middles: [][3]f32, axis: int }
		by := By{middles, axis}
		context.user_ptr = &by
		slice.sort_by(order, proc(a, b: int) -> bool {
			by := (^By)(context.user_ptr)
			x, y := by.middles[a][by.axis], by.middles[b][by.axis]
			return x < y || x == y && a < b
		})
		b.first, b.count = len(boxes), 0
		boxes[at] = b
		append(boxes, Tree_Box{}, Tree_Box{})
		half := len(order) / 2
		halve(boxes, b.first, points, tris, middles, order[:half], first)
		halve(boxes, b.first + 1, points, tris, middles, order[half:], first + half)
	}
	halve(&boxes, 0, points, tris, middles, order, 0)
	sorted := make([][3]int, len(tris), context.temp_allocator)
	for i, k in order do sorted[k] = tris[i]
	copy(tris, sorted)
	return boxes[:]
}

@(private = "file")
write_static_mesh :: proc(u: ^Unr, ref: int, verts: []Mesh_Vertex, tris: [][3]int, parts: []Mesh_Part, solid: bool) {
	w := &u.w
	points := make([][3]f32, len(verts), context.temp_allocator)
	lo, hi := ([3]f32)(max(f32)), ([3]f32)(min(f32))
	for v, i in verts {
		points[i] = to_unreal(v.at, u.game)
		lo, hi = linalg.min(lo, points[i]), linalg.max(hi, points[i])
	}
	leaves := slice.clone(tris, context.temp_allocator)   // in the tree's order; the drawn ones stay by part
	boxes := collision_tree(points, leaves)
	part_of :: proc(parts: []Mesh_Part, corner: int) -> int {
		for part, i in parts do if corner < part.corners + part.corners_n do return i
		return 0
	}

	o := pw_data(w, ref)
	entry := make([dynamic]u8, 0, 32, context.temp_allocator)
	w_index(&entry, len(parts))
	for part in parts {
		put_bool(w, &entry, "EnableCollision", solid)
		put_object(w, &entry, "Material", part.texture)
		put_end(w, &entry)
	}
	prop_head(w, o, "Materials", .Array, len(entry))
	append(o, ..entry[:])
	put_end(w, o)

	bounds :: proc(o: ^[dynamic]u8, lo, hi: [3]f32) {
		w_vec(o, lo)
		w_vec(o, hi)
		w_u8(o, 1)
	}
	bounds(o, lo, hi)
	w_vec(o, (lo + hi) / 2)
	w_f32(o, linalg.length(hi - lo) / 2)
	w_index(o, len(parts))
	for part in parts {
		w_u32(o, 0)
		for v in ([]int{part.first * 3, part.corners, part.corners + part.corners_n - 1, part.count, part.count}) do w_u16(o, u16(v))
	}
	bounds(o, lo, hi)

	w_index(o, len(verts))
	for v, i in verts {
		w_vec(o, points[i])
		w_vec(o, to_unreal_dir(v.normal))
	}
	w_u32(o, 1)
	for _ in 0 ..< 2 {   // colours of its own: none, white
		w_index(o, len(verts))
		for _ in verts do w_u32(o, 0xffffffff)
		w_u32(o, 1)
	}
	w_index(o, 1)
	w_index(o, len(verts))
	for v in verts {
		w_f32(o, v.uv.x)
		w_f32(o, v.uv.y)
	}
	w_u32(o, 0)
	w_u32(o, 1)
	// Unreal's space is odinray's in a mirror, and its triangles turn the other way: the order holds.
	w_index(o, len(tris) * 3)
	for t in tris do for v in t do w_u16(o, u16(v))
	w_u32(o, 1)
	w_index(o, 0)   // the wire view's edges
	w_u32(o, 1)

	w_index(o, 0)   // no simpler shape to collide with
	w_index(o, len(boxes))
	for b in boxes {
		w_vec(o, b.lo)
		w_vec(o, b.hi)
		w_u32(o, 1 if b.leaf else 0)
		w_u16(o, u16(b.count if b.leaf else b.first))
		w_u16(o, u16(b.first if b.leaf else b.first + 1))
	}
	w_index(o, len(leaves))
	for t in leaves {
		for v in t do w_u16(o, u16(v))
		w_u16(o, u16(part_of(parts, t[0])))
	}

	// The editor's own triangles, and before them where in the file they end.
	end := len(o)
	w_u32(o, 0)
	w_index(o, len(tris))
	for t in tris {
		for v in t do w_vec(o, points[v])
		w_u32(o, 1)
		for v in t {
			w_f32(o, verts[v].uv.x)
			w_f32(o, verts[v].uv.y)
		}
		for _ in 0 ..< 3 do w_u32(o, 0xffffffff)
		w_u32(o, u32(part_of(parts, t[0])))
		w_u32(o, 0)
	}
	v := u32(len(o))
	for k in 0 ..< 4 do o[end + k] = u8(v >> uint(8 * k))
	append(&w.exports[ref - 1].fixups, end)
	w_u32(o, UT2_MESH_FORMAT)
	w_index(o, 0)   // no physics of its own
	put_end(w, o)
	w_u32(o, 0)
}

// The light of a placed mesh. The game doesn't show the colours: it lights each corner anew from the lamps
// listed here, where the corner's bit says that the lamp sees it (seen in the game: with no lamps it is black).
// glow is for the rest of the baked light, mostly what comes off the walls: its mean over the corners. Seen in
// the game: a step of AmbientGlow is as bright as a step of a wall's stored light.
@(private = "file")
write_mesh_light :: proc(u: ^Unr, lvl: ^levels.Level, ref: int, p: ^levels.Prop, verts: []Mesh_Vertex, baker: levels.Lightmap_Baker) -> (glow: int, ok: bool) {
	w := &u.w
	points := make([]scene.Vec3, len(verts), context.temp_allocator)
	normals := make([]scene.Vec3, len(verts), context.temp_allocator)
	colors := make([]scene.Vec3, len(verts), context.temp_allocator)
	for v, i in verts do points[i], normals[i], colors[i] = p.middle + v.lit_at, maths.normalize(v.normal), {1, 1, 1}
	if baker.bake != nil && !baker.bake(baker.user, points, normals, colors) do return
	o := pw_data(w, ref)
	put_end(w, o)
	w_index(o, len(verts))
	for c in colors {
		rgb := levels.lightmap_rgb(c)
		append(o, rgb[0], rgb[1], rgb[2], 255)
	}
	w_u32(o, 1)
	lamps, count := make([dynamic]u8, context.temp_allocator), 0
	given := make([]f64, len(verts), context.temp_allocator)
	for l in u.lights {
		seen := make([]u8, (len(verts) + 7) / 8, context.temp_allocator)   // the first corner in the lowest bit
		any := false
		for v, i in verts do if light := mesh_corner_light(u, lvl, l, to_v3(to_unreal(points[i], u.game)), to_v3(to_unreal_dir(normals[i]))); light > 0 {
			seen[i / 8] |= 1 << uint(i % 8)
			any = true
			given[i] += light
		}
		if !any do continue
		count += 1
		w_index(&lamps, l.actor)
		w_index(&lamps, len(seen))
		append(&lamps, ..seen)
		w_u32(&lamps, 1)
	}
	w_index(o, count)
	append(o, ..lamps[:])
	if baker.bake == nil do return 0, true
	rest: f64
	for c, i in colors {
		rgb := levels.lightmap_rgb(c)
		rest += max((f64(rgb[0]) + f64(rgb[1]) + f64(rgb[2])) / 3 - given[i], 0)
	}
	return int(min(rest / f64(max(len(colors), 1)) + 0.5, 254)), true   // 255 pulses
}

// About how much light the game gives this corner from the lamp, in steps of a wall's stored light; 0 when it
// doesn't reach it past the level's walls. Measured on boxes in the game, within a quarter; the sun's isn't.
// shortcut: a spotlight counts as shining all round, so a model beside its cone glows too little.
// shortcut: models throw no shadow on themselves or each other, only walls do; test their triangles if it shows.
@(private = "file")
mesh_corner_light :: proc(u: ^Unr, lvl: ^levels.Level, l: Unr_Light, at, normal: V3) -> f64 {
	from := at + normal * LUMEL_LIFT
	if l.sun == {} {
		d := l.at - from
		away := math.sqrt(dot3(d, d))
		if dot3(d, normal) <= 0 || away >= l.reach || bsp_blocked(&u.rock, from, l.at) do return 0
		return l.bright * dot3(d, normal) / away * (1 - away / l.reach)
	}
	if dot3(l.sun, normal) <= 0 do return 0
	// up to the sky, which is rock in the map
	a, b := to_v3(to_unreal(lvl.lo - WORLD_MARGIN, u.game)), to_v3(to_unreal(lvl.hi + WORLD_MARGIN, u.game))
	far := l.reach
	for k in 0 ..< 3 do if abs(l.sun[k]) > 1e-9 do far = min(far, max((a[k] - from[k]) / l.sun[k], (b[k] - from[k]) / l.sun[k]))
	return 0 if bsp_blocked(&u.rock, from, from + l.sun * max(far - 1, 0)) else l.bright * dot3(l.sun, normal)
}
