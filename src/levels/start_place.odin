// SPDX-License-Identifier: GPL-2.0-or-later
// Where the player starts in a level whose scene has no player start: where the camera looks, or, when
// something stands there, on the floor nearest to it that has room for a player.
package levels

import "core:math"
import "core:math/linalg"
import "src:scene"

// The room a standing player takes around a start's position, that of Quake's hull; the others' are smaller.
@(private = "file")
HALF_WIDTH :: f32(0.5)
@(private = "file")
BELOW :: f32(0.75)
@(private = "file")
ABOVE :: f32(1)
@(private = "file")
STEP :: f32(0.3)   // floors this much apart are one to stand on
@(private = "file")
ROOM_WIDTH :: f32(4)
@(private = "file")
GRID :: f32(0.25)
// shortcut: looks 16 units each way, further if a scene's camera is ever aimed deep inside something big
@(private = "file")
RINGS :: 64

@(private)
start_place :: proc(l: ^Level, target: scene.Vec3) -> (at: scene.Vec3, found: bool) {
	if start_fits(l, target) do return target, true
	// a room's ceiling is a floor too, so what has a roof over it all round is left for no place without one
	roofed := true
	for d in ([4][2]f32{{1.5, 0}, {-1.5, 0}, {0, 1.5}, {0, -1.5}}) do roofed &&= covered(l, target + {d.x, 0, d.y})
	best := math.INF_F32
	for ring in 0 ..= RINGS {
		if f32(ring) * GRID >= best do break
		for i in -ring ..= ring do for j in -ring ..= ring {
			if max(abs(i), abs(j)) != ring do continue
			x, z := target.x + f32(i) * GRID, target.z + f32(j) * GRID
			across := linalg.length([2]f32{f32(i), f32(j)}) * GRID
			for &floor in l.solids {
				if !stops_players(floor.surface) || floor.surface == .Water do continue
				_, top, over := column_span(&floor, x, z)
				if !over do continue
				p := scene.Vec3{x, top + BELOW, z}
				cost := across + 2 * abs(p.y - target.y)   // rather beside a thing than on it
				if cost >= best do continue
				stands := true
				for c in ([4][2]f32{{-1, -1}, {-1, 1}, {1, -1}, {1, 1}}) {
					corner := floor_near(l, x + c.x * HALF_WIDTH, z + c.y * HALF_WIDTH, top) or_else -math.INF_F32
					if corner < top - STEP do stands = false
					p.y = max(p.y, corner + BELOW)
				}
				if stands && start_fits(l, p) && (!roofed || covered(l, p)) do at, best, found = p, cost, true
			}
		}
	}
	return
}

@(private = "file")
stops_players :: proc(s: scene.Game_Surface) -> bool { return s != .No_Collision && s != .Left_Out }

// Whether a player at p touches nothing. A solid counts as touched unless one of its faces parts the two,
// which near an edge asks for a little more room than is needed.
@(private = "file")
start_fits :: proc(l: ^Level, p: scene.Vec3) -> bool {
	EPS :: f32(0.01)
	lo := p - {HALF_WIDTH, BELOW - EPS, HALF_WIDTH}
	hi := p + {HALF_WIDTH, ABOVE, HALF_WIDTH}
	mid, half := (lo + hi) / 2, (hi - lo) / 2
	for &s in l.solids {
		if s.face_count == 0 || !stops_players(s.surface) do continue
		apart := false
		for f in s.faces[:s.face_count] do if linalg.dot(mid - f.point, f.normal) >= linalg.dot(half, linalg.abs(f.normal)) - 1e-4 {
			apart = true
			break
		}
		if !apart do return false
	}
	for c in l.curves {
		if c.kind != .Sphere || !stops_players(c.surface) do continue   // cylinders and cones also have a solid
		sc := c.transform.scale
		r := c.radius * max(abs(sc.x), abs(sc.y), abs(sc.z))
		if linalg.length(c.transform.position - linalg.clamp(c.transform.position, lo, hi)) < r do return false
	}
	for &prop in l.props do if stops_players(prop.surface) {
		// shortcut: a face counts as the box around it; its own shape when big slanted ones get in the way
		all_a, all_b := scene.Vec3(math.INF_F32), scene.Vec3(-math.INF_F32)
		for f in prop.mesh.faces {
			a, b := scene.Vec3(math.INF_F32), scene.Vec3(-math.INF_F32)
			for c in prop.mesh.corners[f.first:][:f.count] {
				q := prop.mesh.positions[c.vertex] + prop.middle
				a, b = linalg.min(a, q), linalg.max(b, q)
			}
			if boxes_meet(a, b, lo, hi) do return false
			all_a, all_b = linalg.min(all_a, a), linalg.max(all_b, b)
		}
		// inside a hollow thing the player would be shut in; a model this wide may be the room itself
		if min(all_b.x - all_a.x, all_b.z - all_a.z) < ROOM_WIDTH && boxes_meet(all_a, all_b, lo, hi) do return false
	}
	return true
}

@(private = "file")
boxes_meet :: proc(a_lo, a_hi, b_lo, b_hi: scene.Vec3) -> bool {
	for k in 0 ..< 3 do if a_lo[k] >= b_hi[k] || a_hi[k] <= b_lo[k] do return false
	return true
}

// Where the upright line at x, z goes through a solid.
@(private = "file")
column_span :: proc(s: ^Solid, x, z: f32) -> (lo, hi: f32, through: bool) {
	lo, hi = -math.INF_F32, math.INF_F32
	for f in s.faces[:s.face_count] {
		rest := f.normal.x * (x - f.point.x) + f.normal.z * (z - f.point.z)
		if f.normal.y > 1e-5 do hi = min(hi, f.point.y - rest / f.normal.y)
		else if f.normal.y < -1e-5 do lo = max(lo, f.point.y - rest / f.normal.y)
		else if rest > 0 do return
	}
	return lo, hi, lo < hi && hi < math.INF_F32
}

// The highest floor at x, z within a step of y.
@(private = "file")
floor_near :: proc(l: ^Level, x, z, y: f32) -> (at: f32, found: bool) {
	for &s in l.solids {
		if !stops_players(s.surface) || s.surface == .Water do continue
		if _, top, over := column_span(&s, x, z); over && abs(top - y) <= STEP && (!found || top > at) do at, found = top, true
	}
	return
}

// Whether something hangs over the head of a player at p; a thing on the ground that p is at the foot of doesn't.
@(private = "file")
covered :: proc(l: ^Level, p: scene.Vec3) -> bool {
	for &s in l.solids do if stops_players(s.surface) {
		if under, _, over := column_span(&s, p.x, p.z); over && under >= p.y + ABOVE - 0.01 do return true
	}
	return false
}
