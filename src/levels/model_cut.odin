// SPDX-License-Identifier: GPL-2.0-or-later
// Cutting a closed model that bends inwards into convex solids: a tree of its own faces' planes,
// whose cells with nothing but model in them are the parts.
package levels

import "core:math"
import "core:math/linalg"
import "src:scene"

CUT_MAX_PARTS :: 64

@(private = "file")
V :: [3]f64

@(private = "file")
Cut_Plane :: struct { n: V, d: f64, skin: Skin }   // inside where dot(n, p) <= d

@(private = "file")
Cut_Poly :: struct { pts: []V, plane: int }

// A model's triangles, three points each, with their places on the picture each triangle has (0: none).
@(private)
Cut_Skin :: struct {
	points:   [dynamic]scene.Vec3,
	places:   [dynamic][2]f32,
	pictures: [dynamic]u32,
}

@(private)
cut_skin :: proc(triangles: int) -> Cut_Skin {
	return {make([dynamic]scene.Vec3, 0, triangles * 3, context.temp_allocator), make([dynamic][2]f32, 0, triangles * 3, context.temp_allocator), make([dynamic]u32, 0, triangles, context.temp_allocator)}
}

// The convex parts of the closed skin made of the triangles, three points each and outwards by
// their order; or why there are none. Parts and message use the temp allocator.
@(private)
cut_convex :: proc(skin: Cut_Skin, material: int, surface: scene.Game_Surface, skins: ^[dynamic]Skin) -> (parts: []Solid, why: string) {
	triangles := skin.points[:]
	TOO_MANY :: "it bends too much to cut into 64 convex parts"
	if len(triangles) / 3 > 20_000 do return nil, TOO_MANY
	EPS :: 1e-4   // a level unit is 32 to 60 game units: well under what a game tells apart
	planes := make([dynamic]Cut_Plane, 0, len(triangles) / 3, context.temp_allocator)
	polys := make([dynamic]Cut_Poly, 0, len(triangles) / 3, context.temp_allocator)
	lo, hi := V(math.F64_MAX), V(-math.F64_MAX)
	volume := f64(0)
	for i := 0; i + 2 < len(triangles); i += 3 {
		pts := make([]V, 3, context.temp_allocator)
		for &p, k in pts {
			q := triangles[i + k]
			p = {f64(q.x), f64(q.y), f64(q.z)}
			lo, hi = linalg.min(lo, p), linalg.max(hi, p)
		}
		n := linalg.cross(pts[1] - pts[0], pts[2] - pts[0])
		volume += linalg.dot(pts[0], n) / 6
		if linalg.length(n) < 1e-10 do continue
		pl := Cut_Plane{n = linalg.normalize(n)}
		pl.d = linalg.dot(pl.n, pts[0])
		// a flat side's triangles share one plane
		at := -1
		for q, k in planes do if linalg.dot(q.n, pl.n) > 0.999999 {
			same := true
			for p in pts do if abs(linalg.dot(q.n, p) - q.d) > EPS do same = false
			if same {
				at = k
				break
			}
		}
		picture, places := skin.pictures[i / 3], skin.places[i:][:3]
		if at >= 0 {
			if q := &planes[at]; !skin_fits(q.skin, picture, triangles[i:][:3], places) do q.skin = {}
		} else {
			at = len(planes)
			pl.skin = fit_skin(picture, triangles[i:][:3], places)
			append(&planes, pl)
		}
		append(&polys, Cut_Poly{pts, at})
	}
	if len(polys) < 4 || volume <= 0 do return nil, "a piece of it is flat"
	reach := linalg.length(hi - lo) + 1

	Step :: struct { plane: int, front: bool }
	Work :: struct { polys: []Cut_Poly, path: []Step }
	out := make([dynamic]Solid, 0, 8, context.temp_allocator)
	stack := make([dynamic]Work, 0, 32, context.temp_allocator)
	append(&stack, Work{polys[:], nil})
	made := f64(0)
	for rounds := 0; len(stack) > 0; rounds += 1 {
		if rounds > 20_000 do return nil, TOO_MANY
		w := pop(&stack)
		// The side with the fewest others cut; best one with everything behind it, which parts nothing.
		best, best_score := -1, max(int)
		tried := make(map[int]bool, context.temp_allocator)
		for c in w.polys {
			if c.plane in tried do continue
			if len(tried) >= 48 do break
			tried[c.plane] = true
			front, cuts := 0, 0
			for p in w.polys do if p.plane != c.plane {
				f, b := cut_reach(p.pts, planes[c.plane])
				if f > EPS {
					front += 1
					if b < -EPS do cuts += 1
				}
			}
			score := 0 if front == 0 else 1 + cuts * 8 + abs(len(w.polys) - 2 * front)
			if score < best_score do best, best_score = c.plane, score
			if score == 0 do break
		}
		pl := planes[best]
		front := make([dynamic]Cut_Poly, 0, len(w.polys), context.temp_allocator)
		back := make([dynamic]Cut_Poly, 0, len(w.polys), context.temp_allocator)
		for p in w.polys {
			if p.plane == best do continue
			f, b := cut_reach(p.pts, pl)
			switch {
			case f <= EPS && b >= -EPS:
				if linalg.dot(planes[p.plane].n, pl.n) < 0 do append(&front, p)   // the model is on its other side
			case f <= EPS:  append(&back, p)
			case b >= -EPS: append(&front, p)
			case:
				append(&front, Cut_Poly{cut_poly(p.pts, {n = -pl.n, d = -pl.d}), p.plane})
				append(&back, Cut_Poly{cut_poly(p.pts, pl), p.plane})
			}
		}
		extend :: proc(path: []Step, s: Step) -> []Step {
			longer := make([]Step, len(path) + 1, context.temp_allocator)
			copy(longer, path)
			longer[len(path)] = s
			return longer
		}
		if len(front) > 0 do append(&stack, Work{front[:], extend(w.path, {best, true})})
		if len(back) > 0 {
			append(&stack, Work{back[:], extend(w.path, {best, false})})
			continue
		}
		// nothing behind the last side: all model
		path := extend(w.path, {best, false})
		sides := make([dynamic]Cut_Plane, 0, len(path), context.temp_allocator)
		add_side: for s in path {
			q := planes[s.plane]
			if s.front do q = {n = -q.n, d = -q.d}   // where it was cut
			for &have in sides do if linalg.dot(have.n, q.n) > 0.999999 && abs(have.d - q.d) < 2 * EPS do continue add_side
			append(&sides, q)
		}
		solid := Solid{material = material, surface = surface}
		cell := f64(0)
		thin := false
		for q, i in sides {
			face := cut_sheet(q, (lo + hi) / 2, reach)
			for other, k in sides {
				if k != i do face = cut_poly(face, other)
				if len(face) < 3 do break
			}
			area := f64(0)
			mid: V
			for p, k in face {
				mid += p / f64(len(face))
				if k >= 2 do area += linalg.dot(linalg.cross(face[k - 1] - face[0], p - face[0]), q.n) / 2
			}
			if len(face) < 3 || abs(area) < 1e-8 do continue   // (a plane the part doesn't reach)
			cell += abs(area) * (q.d - linalg.dot(q.n, (lo + hi) / 2)) / 3
			if solid.face_count >= MAX_SOLID_FACES do return nil, "a part of it has more than 64 sides"
			solid.faces[solid.face_count] = {{f32(q.n.x), f32(q.n.y), f32(q.n.z)}, {f32(mid.x), f32(mid.y), f32(mid.z)}, keep_skin(skins, q.skin)}
			solid.face_count += 1
		}
		if solid.face_count < 4 || cell < 1e-8 do thin = true
		if thin do continue
		if len(out) >= CUT_MAX_PARTS do return nil, TOO_MANY
		made += cell
		append(&out, solid)
	}
	// The parts together are the model, unless its faces cross each other.
	if abs(made - volume) > 0.01 * volume + 1e-6 do return nil, "its faces cross each other"
	return out[:], ""
}

// How far a polygon reaches in front of the plane, and behind it (negative).
@(private = "file")
cut_reach :: proc(pts: []V, pl: Cut_Plane) -> (front, back: f64) {
	front, back = -math.F64_MAX, math.F64_MAX
	for p in pts {
		d := linalg.dot(pl.n, p) - pl.d
		front, back = max(front, d), min(back, d)
	}
	return
}

// The part of a convex polygon behind the plane (temp allocator).
@(private = "file")
cut_poly :: proc(pts: []V, pl: Cut_Plane) -> []V {
	out := make([dynamic]V, 0, len(pts) + 1, context.temp_allocator)
	for p, i in pts {
		q := pts[(i + 1) % len(pts)]
		a, b := linalg.dot(pl.n, p) - pl.d, linalg.dot(pl.n, q) - pl.d
		if a <= 0 do append(&out, p)
		if (a < 0 && b > 0) || (a > 0 && b < 0) do append(&out, p + (q - p) * (a / (a - b)))
	}
	return out[:]
}

// A square of the plane that reaches past the whole model, turned like the plane.
@(private = "file")
cut_sheet :: proc(pl: Cut_Plane, middle: V, reach: f64) -> []V {
	mid := middle - pl.n * (linalg.dot(pl.n, middle) - pl.d)
	u := linalg.normalize(linalg.cross(pl.n, V{0, 1, 0} if abs(pl.n.y) < 0.9 else V{1, 0, 0})) * reach
	v := linalg.cross(pl.n, u)
	out := make([]V, 4, context.temp_allocator)
	out[0], out[1], out[2], out[3] = mid - u - v, mid + u - v, mid + u + v, mid - u + v
	return out
}
