// SPDX-License-Identifier: GPL-2.0-or-later
// A model as convex solids, so every game takes it like any wall: each loose piece of it that is
// closed and convex is one solid.
package levels

import "core:fmt"
import "core:math"
import "core:math/linalg"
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
	solids: []Solid
	if solids, why = model_solids(m, at, same, own, material, surface); why != "" {
		if solids, why = model_solids(m, at, same, same, material, surface); why != "" do return why
	}
	for solid in solids do record_solid(l, solid)
	for p in at do include_point(l, p)
	l.have_geometry = true
	return ""
}

// The model's pieces as solids: corners at the points `at`, of which same[vertex] is a vertex's, and
// joined into pieces where their link[vertex] is the same.
@(private = "file")
model_solids :: proc(m: ^scene.Mesh, at: []scene.Vec3, same, link: []u32, material: int, surface: scene.Game_Surface) -> (out: []Solid, why: string) {
	// the faces without repeated points, and the loose pieces they make
	Outline :: struct { first, count: int }
	corners := make([dynamic]u32, 0, len(m.corners), context.temp_allocator)
	links := make([dynamic]u32, 0, len(m.corners), context.temp_allocator)   // each corner's link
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
	for f in m.faces {
		first := len(corners)
		for c in m.corners[f.first:][:f.count] {
			v := same[c.vertex]
			if len(corners) > first && corners[len(corners) - 1] == v do continue
			append(&corners, v)
			append(&links, link[c.vertex])
		}
		if len(corners) - first > 1 && corners[len(corners) - 1] == corners[first] {
			pop(&corners)
			pop(&links)
		}
		if len(corners) - first < 3 {
			resize(&corners, first)
			resize(&links, first)
			continue
		}
		append(&outlines, Outline{first, len(corners) - first})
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

	solids := make([dynamic]Solid, 0, len(pieces), context.temp_allocator)
	for piece in pieces {
		solid := Solid{material = material, surface = surface}
		lo, hi, middle := at[piece.points[0]], at[piece.points[0]], scene.Vec3{}
		for v in piece.points {
			lo, hi = linalg.min(lo, at[v]), linalg.max(hi, at[v])
			middle += at[v] / f32(len(piece.points))
		}
		// how far a point may stand out of a face and the piece still count as convex
		slack := clamp(linalg.length(hi - lo) * 5e-4, 5e-4, 4e-3)
		for fi in piece.faces {
			o := outlines[fi]
			outline := corners[o.first:][:o.count]
			// a bent face is taken as its triangles
			flat := true
			n, mid := outline_plane(at, outline)
			for v in outline do if abs(maths.dot(at[v] - mid, n)) > slack do flat = false
			if flat {
				if !add_plane(&solid, n, mid, middle, slack) do return nil, too_round()
				continue
			}
			for k in 1 ..< o.count - 1 {
				tri := [3]u32{outline[0], outline[k], outline[k + 1]}
				tn, tm := outline_plane(at, tri[:])
				if !add_plane(&solid, tn, tm, middle, slack) do return nil, too_round()
			}
		}
		for f in solid.faces[:solid.face_count] {
			if maths.dot(f.point - middle, f.normal) < slack do return nil, "a piece of it is flat"
			for v in piece.points do if maths.dot(at[v] - f.point, f.normal) > slack do return nil, "a piece of it is hollow or bends inwards"
		}
		if solid.face_count < 4 do return nil, "a piece of it is flat"
		append(&solids, solid)
	}
	return solids[:], ""

	too_round :: proc() -> string { return fmt.tprintf("a piece of it has more than %d sides", MAX_SOLID_FACES) }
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
// has no area. False when the solid is full.
@(private = "file")
add_plane :: proc(solid: ^Solid, normal, point, middle: scene.Vec3, slack: f32) -> bool {
	if normal == {} do return true
	n := -normal if maths.dot(normal, point - middle) < 0 else normal
	for f in solid.faces[:solid.face_count] {
		if maths.dot(f.normal, n) > 0.99999 && abs(maths.dot(point - f.point, f.normal)) <= slack do return true
	}
	if solid.face_count >= len(solid.faces) do return false
	solid.faces[solid.face_count] = {n, point}
	solid.face_count += 1
	return true
}
