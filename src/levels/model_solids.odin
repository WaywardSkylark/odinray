// SPDX-License-Identifier: GPL-2.0-or-later
// A model as convex solids, so every game takes it like any wall: each loose piece of it that is
// closed and convex is one solid, and one that bends inwards is cut into some.
package levels

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import "src:maths"
import "src:scene"

MODEL_SOLIDS_MAX :: 256   // to one model: the games' compilers choke on more long before their limits

// Add the model to the level. When some piece can't be a solid nothing of it is added, and why says
// what is in the way (temp allocator).
@(private)
add_model :: proc(l: ^Level, xf: scene.Transform, m: ^scene.Mesh, material: int, surface: scene.Game_Surface) -> (why: string) {
	pts := scene.mesh_points(m^)
	// points in the same place are one, whatever the faces say
	places := make([dynamic]scene.Vec3, 0, len(pts), context.temp_allocator)
	seen := make(map[[3]i64]u32, context.temp_allocator)
	same := make([]u32, len(pts), context.temp_allocator)
	WELD :: 1e-4
	for p, i in pts {
		w := xf_point(xf, p)
		if math.is_nan(w.x + w.y + w.z) || math.is_inf(w.x + w.y + w.z) do return "it has a broken point"
		key := [3]i64{i64(math.round(f64(w.x) / WELD)), i64(math.round(f64(w.y) / WELD)), i64(math.round(f64(w.z) / WELD))}
		id, had := seen[key]
		if !had {
			id = u32(len(places))
			seen[key] = id
			append(&places, w)
		}
		same[i] = id
	}
	at := places[:]
	// Loose pieces by the model's own points first, for things that only stand against each other stay
	// apart so; a model whose faces share no points (many files') needs them joined by place.
	own := make([]u32, len(pts), context.temp_allocator)
	for &v, i in own do v = u32(i)
	mirrored := xf.scale.x * xf.scale.y * xf.scale.z < 0
	unread := make([dynamic]string, context.temp_allocator)
	pictures, skins := group_pictures(m, &unread), len(l.skins)
	solids: []Solid
	if solids, why = model_solids(m, at, same, own, mirrored, material, surface, pictures, &l.skins); why != "" {
		resize(&l.skins, skins)
		solids, why = model_solids(m, at, same, same, mirrored, material, surface, pictures, &l.skins)
	}
	if why != "" {
		resize(&l.skins, skins)
		for name in unread do delete(name)
		return why
	}
	append(&l.skins_unread, ..unread[:])
	for &solid in solids {
		solid.detail = true
		record_solid(l, solid)
	}
	for p in at do include_point(l, p)
	l.have_geometry = true
	return ""
}

@(private)
make_prop :: proc(xf: scene.Transform, m: ^scene.Mesh, material: int, surface: scene.Game_Surface, why: string) -> Prop {
	p := Prop{why = strings.clone(why), mesh = scene.mesh_clone(m^), material = material, surface = surface}
	lo, hi := scene.Vec3(math.F32_MAX), scene.Vec3(-math.F32_MAX)
	for v, i in scene.mesh_points(m^) {
		at := xf_point(xf, v)
		p.mesh.positions[i] = at
		lo, hi = linalg.min(lo, at), linalg.max(hi, at)
	}
	if len(p.mesh.positions) > 0 do p.middle = (lo + hi) / 2
	if math.is_nan(p.middle.x + p.middle.y + p.middle.z) || math.is_inf(p.middle.x + p.middle.y + p.middle.z) || strings.contains(why, "a broken point") {
		// no game can place it: only its name is kept
		p.middle = {}
		clear(&p.mesh.positions)
		clear(&p.mesh.faces)
		return p
	}
	for &v in p.mesh.positions do v -= p.middle
	mirrored := xf.scale.x * xf.scale.y * xf.scale.z < 0
	if mirrored do for f in p.mesh.faces do slice.reverse(p.mesh.corners[f.first:][:f.count])
	take_pictures(&p, m)
	return p
}

// Where the material's picture lies on the prop's corners (temp allocator): laid from the world along
// each face's main axis, at the size and from the place a wall's pattern has, so they match. Quake's
// games turn it the other way than Unreal on the walls that face along x.
prop_corners :: proc(p: ^Prop, m: Material, quake: bool) -> [dynamic]scene.Mesh_Corner {
	out := make([dynamic]scene.Mesh_Corner, len(p.mesh.corners), context.temp_allocator)
	copy(out[:], p.mesh.corners[:])
	tile := MATERIAL_TILE_SPAN_CELLS * material_texture_scale(m)
	for f in p.mesh.faces {
		if f.group != 0 do continue   // a picture of its own keeps its places
		n := scene.mesh_face_direction(p.mesh, p.mesh.positions[:], f)
		x, y, z := abs(n.x), abs(n.y), abs(n.z)
		for &c in out[f.first:][:f.count] {
			at := (p.mesh.positions[c.vertex] + p.middle - p.start) / tile
			if y >= x && y >= z {
				c.uv = {at.x, at.z}
			} else if x >= z {
				c.uv = {-at.z if quake else at.z, -at.y}
			} else {
				c.uv = {at.x, -at.y}
			}
			c.uv += 0.5
		}
	}
	return out
}

// A face's corners, without repeated points.
@(private = "file")
Outline :: struct { first, count, face: int, picture: u32 }

// The model's pieces as solids: corners at the points `at`, of which same[vertex] is a vertex's, and
// joined into pieces where their link[vertex] is the same. pictures are its groups'; how they lie on the
// solids' faces is added to skins.
@(private = "file")
model_solids :: proc(m: ^scene.Mesh, at: []scene.Vec3, same, link: []u32, mirrored: bool, material: int, surface: scene.Game_Surface, pictures: []u32, skins: ^[dynamic]Skin) -> (out: []Solid, why: string) {
	// the faces without repeated points, and the loose pieces they make
	corners := make([dynamic]u32, 0, len(m.corners), context.temp_allocator)
	links := make([dynamic]u32, 0, len(m.corners), context.temp_allocator)   // each corner's link
	places := make([dynamic][2]f32, 0, len(m.corners), context.temp_allocator)   // and its place on the picture
	outlines := make([dynamic]Outline, 0, len(m.faces), context.temp_allocator)
	joined := make([]u32, max(len(link), len(at)), context.temp_allocator)
	for &j, i in joined do j = u32(i)
	top :: proc(joined: []u32, i: u32) -> u32 {
		i := i
		for joined[i] != i {
			joined[i] = joined[joined[i]]
			i = joined[i]
		}
		return i
	}
	for f, face in m.faces {
		first := len(corners)
		for c in m.corners[f.first:][:f.count] {
			v := same[c.vertex]
			if len(corners) > first && corners[len(corners) - 1] == v do continue
			append(&corners, v)
			append(&links, link[c.vertex])
			append(&places, c.uv)
		}
		if len(corners) - first > 1 && corners[len(corners) - 1] == corners[first] {
			pop(&corners)
			pop(&links)
			pop(&places)
		}
		if len(corners) - first < 3 {
			resize(&corners, first)
			resize(&links, first)
			resize(&places, first)
			continue
		}
		append(&outlines, Outline{first, len(corners) - first, face, pictures[f.group] if int(f.group) < len(pictures) else 0})
		for v in links[first + 1:] do joined[top(joined, v)] = top(joined, links[first])
	}
	if len(outlines) == 0 do return nil, "it has no faces"

	Piece :: struct { faces: [dynamic]int, points: [dynamic]u32 }
	pieces := make([dynamic]Piece, 0, 16, context.temp_allocator)
	piece_of := make(map[u32]int, context.temp_allocator)
	in_piece := make(map[[2]u32]bool, context.temp_allocator)
	edges := make(map[[3]u32]int, context.temp_allocator)   // closed: every edge of a piece has a face on each side
	for o, i in outlines {
		root := top(joined, links[o.first])
		k, had := piece_of[root]
		if !had {
			k = len(pieces)
			if k >= MODEL_SOLIDS_MAX do return nil, fmt.tprintf("it has more than %d loose pieces", MODEL_SOLIDS_MAX)
			piece_of[root] = k
			append(&pieces, Piece{make([dynamic]int, 0, 8, context.temp_allocator), make([dynamic]u32, 0, 8, context.temp_allocator)})
		}
		append(&pieces[k].faces, i)
		for c in 0 ..< o.count {
			a, b := corners[o.first + c], corners[o.first + (c + 1) % o.count]
			edges[{u32(k), min(a, b), max(a, b)}] += 1
			if in_piece[{u32(k), a}] do continue
			in_piece[{u32(k), a}] = true
			append(&pieces[k].points, a)
		}
	}
	open, crowded := 0, 0
	for _, n in edges {
		if n == 1 do open += 1
		if n > 2 do crowded += 1
	}
	if open > 0 do return nil, fmt.tprintf("it isn't closed: %d open %s", open, "edge" if open == 1 else "edges")
	if crowded > 0 do return nil, fmt.tprintf("%d %s more than two faces", crowded, "edge joins" if crowded == 1 else "edges join")

	// each piece's triangles, and which way they look
	pos := make([]scene.Vec3, len(same), context.temp_allocator)
	for &p, i in pos do p = at[same[i]]
	skin_of := make([]Cut_Skin, len(pieces), context.temp_allocator)
	outwards, inwards := 0, 0
	for piece, k in pieces {
		skin := cut_skin(len(piece.faces) * 2)
		volume := f64(0)
		for fi in piece.faces {
			f := m.faces[outlines[fi].face]
			tris := make([]u32, int(f.count - 2) * 3, context.temp_allocator)
			for t in 0 ..< scene.mesh_face_triangles(m^, pos, f, tris) {
				p := [3]scene.Vec3{pos[m.corners[tris[t * 3]].vertex], pos[m.corners[tris[t * 3 + 1]].vertex], pos[m.corners[tris[t * 3 + 2]].vertex]}
				spots := [3][2]f32{m.corners[tris[t * 3]].uv, m.corners[tris[t * 3 + 1]].uv, m.corners[tris[t * 3 + 2]].uv}
				if mirrored do p[1], p[2], spots[1], spots[2] = p[2], p[1], spots[2], spots[1]
				append(&skin.points, p[0], p[1], p[2])
				append(&skin.places, spots[0], spots[1], spots[2])
				append(&skin.pictures, outlines[fi].picture)
				volume += f64(maths.dot(p[0] - at[piece.points[0]], maths.cross(p[1] - p[0], p[2] - p[0])))
			}
		}
		skin_of[k] = skin
		if volume > 0 {
			outwards += 1
		} else if volume < 0 {
			inwards += 1
		}
	}
	if inwards > 0 {
		if outwards == 0 do return nil, "its faces look inwards"
		// a hollow in it, perhaps: all pieces are cut as one
		all := cut_skin(1024)
		for skin in skin_of {
			append(&all.points, ..skin.points[:])
			append(&all.places, ..skin.places[:])
			append(&all.pictures, ..skin.pictures[:])
		}
		if out, why = cut_convex(all, material, surface, skins); why != "" do return nil, "some of its faces look inwards"
		return out, ""
	}

	solids := make([dynamic]Solid, 0, len(pieces), context.temp_allocator)
	for piece, k in pieces {
		if solid, ok := convex_solid(at, corners[:], places[:], outlines[:], piece.faces[:], piece.points[:], skins); ok {
			solid.material, solid.surface = material, surface
			append(&solids, solid)
		} else {
			parts, bad := cut_convex(skin_of[k], material, surface, skins)
			if bad != "" do return nil, bad
			append(&solids, ..parts)
		}
		if len(solids) > MODEL_SOLIDS_MAX do return nil, fmt.tprintf("it takes more than %d convex parts", MODEL_SOLIDS_MAX)
	}
	return solids[:], ""
}

// A closed piece as one solid, when it is convex: no point stands out of a face.
@(private = "file")
convex_solid :: proc(at: []scene.Vec3, corners: []u32, places: [][2]f32, outlines: []Outline, faces: []int, points: []u32, skins: ^[dynamic]Skin) -> (solid: Solid, ok: bool) {
	lo, hi, middle := at[points[0]], at[points[0]], scene.Vec3{}
	for v in points {
		lo, hi = linalg.min(lo, at[v]), linalg.max(hi, at[v])
		middle += at[v] / f32(len(points))
	}
	// how far a point may stand out of a face and the piece still count as convex
	slack := clamp(linalg.length(hi - lo) * 5e-4, 5e-4, 4e-3)
	for fi in faces {
		o := outlines[fi]
		outline := corners[o.first:][:o.count]
		spots := make([]scene.Vec3, o.count, context.temp_allocator)
		for v, i in outline do spots[i] = at[v]
		// a bent face is taken as its triangles
		flat := true
		n, mid := outline_plane(at, outline)
		for v in outline do if abs(maths.dot(at[v] - mid, n)) > slack do flat = false
		if flat {
			add_plane(&solid, n, mid, middle, slack, o.picture, spots, places[o.first:][:o.count], skins) or_return
			continue
		}
		for k in 1 ..< o.count - 1 {
			tri := [3]u32{outline[0], outline[k], outline[k + 1]}
			tn, tm := outline_plane(at, tri[:])
			add_plane(&solid, tn, tm, middle, slack, o.picture, {spots[0], spots[k], spots[k + 1]}, {places[o.first], places[o.first + k], places[o.first + k + 1]}, skins) or_return
		}
	}
	for f in solid.faces[:solid.face_count] {
		if maths.dot(f.point - middle, f.normal) < slack do return
		for v in points do if maths.dot(at[v] - f.point, f.normal) > slack do return
	}
	return solid, solid.face_count >= 4
}

// An outline's Newell normal (zero when it has no area) and its middle.
@(private = "file")
outline_plane :: proc(at: []scene.Vec3, outline: []u32) -> (n, mid: scene.Vec3) {
	for v in outline do mid += at[v] / f32(len(outline))
	for v, i in outline {
		a, b := at[v] - mid, at[outline[(i + 1) % len(outline)]] - mid
		n += maths.cross(a, b)
	}
	if maths.length(n) < 1e-10 do return {}, mid
	return maths.normalize(n), mid
}

// Add a face's plane to the solid, turned away from its middle, unless it has it already or the face
// has no area. False when the solid is full. Faces that share a plane keep their picture only when it
// runs on from one to the next.
@(private = "file")
add_plane :: proc(solid: ^Solid, normal, point, middle: scene.Vec3, slack: f32, picture: u32, points: []scene.Vec3, places: [][2]f32, skins: ^[dynamic]Skin) -> bool {
	if normal == {} do return true
	n := -normal if maths.dot(normal, point - middle) < 0 else normal
	for &f in solid.faces[:solid.face_count] {
		if maths.dot(f.normal, n) > 0.99999 && abs(maths.dot(point - f.point, f.normal)) <= slack {
			if f.skin != 0 && !skin_fits(skins[f.skin - 1], picture, points, places) do f.skin = 0
			return true
		}
	}
	if solid.face_count >= len(solid.faces) do return false
	solid.faces[solid.face_count] = {n, point, keep_skin(skins, fit_skin(picture, points, places))}
	solid.face_count += 1
	return true
}
