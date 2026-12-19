// SPDX-License-Identifier: GPL-2.0-or-later
// Point lights from glowing Box/Cylinder/Cone shapes sit just outside their own brush, so the
// light entity is not trapped inside the solid and Quake/Quake II lighting still compiles.
package levels

import "core:math"
import "core:math/linalg"
import "src:scene"

LIGHT_OUTSET :: f32(0.1)   // odinray units beyond the shape's face

@(private)
Light_Shape :: enum { Other, Box, Cylinder, Cone, Sphere }

@(private)
Pending_Light :: struct {
	kind:     Light_Shape,
	xf:       scene.Transform,
	emission: scene.Vec3,
	size:     scene.Vec3,
	radius:   f32,
	height:   f32,
	solid:    int,   // own solid index in Level.solids, or -1
}

// Distance from the shape centre to its farthest point along world direction dir.
@(private)
pending_light_support :: proc(pl: Pending_Light, dir: scene.Vec3) -> f32 {
	dl := linalg.quaternion_mul_vector3(linalg.quaternion_inverse(pl.xf.rotation), dir)
	sx, sy, sz := pl.xf.scale.x, pl.xf.scale.y, pl.xf.scale.z
	switch pl.kind {
	case .Box:
		return abs(dl.x * sx) * pl.size.x * 0.5 + abs(dl.y * sy) * pl.size.y * 0.5 + abs(dl.z * sz) * pl.size.z * 0.5
	case .Cylinder:
		horiz := pl.radius * math.sqrt((dl.x * sx) * (dl.x * sx) + (dl.z * sz) * (dl.z * sz))
		return abs(dl.y * sy) * pl.height * 0.5 + horiz
	case .Cone:
		hn := math.sqrt((dl.x * sx) * (dl.x * sx) + (dl.z * sz) * (dl.z * sz))
		base_center := -dl.y * sy * pl.height * 0.5
		base := base_center + pl.radius * hn
		apex := dl.y * sy * pl.height * 0.5
		return max(base, apex)
	case .Sphere:
		return pl.radius * max(sx, sy, sz)
	case .Other:
	}
	return 0
}

// Quake light per unit of emission and of glowing surface area, so a lamp gives the same light in
// a level as in odinray's own render. Lightmaps are stored in half-sRGB under the engines'
// overbright bit, and q3map2's Q3 point light uses 7500/1024 of the irradiance scale: this
// factor makes the light entity value (brightness * 300) land on odinray's brightness in every
// game instead of blowing out the room. A baked lightmap still matches q3map2's (see
// tests/light_bake_tests.odin).
LIGHT_PER_AREA :: f32(1.0 / (20 * math.PI)) * f32(0.58026667)

// A Lamp's brightness is its light one unit away, like a glowing ball's emission times pi times
// its radius squared, so a Lamp exports the light a glowing ball of the same strength would.
LAMP_LIGHT :: 4 * LIGHT_PER_AREA

// The glowing surface area of a lamp shape, in square odinray units; 0 when not known.
@(private)
pending_light_area :: proc(pl: Pending_Light) -> f32 {
	sx, sy, sz := pl.xf.scale.x, pl.xf.scale.y, pl.xf.scale.z
	switch pl.kind {
	case .Box:
		a, b, c := pl.size.x * sx, pl.size.y * sy, pl.size.z * sz
		return 2 * (a * b + b * c + c * a)
	case .Cylinder:
		r, h := pl.radius * math.sqrt(sx * sz), pl.height * sy
		return 2 * math.PI * r * (r + h)
	case .Cone:
		r, h := pl.radius * math.sqrt(sx * sz), pl.height * sy
		return math.PI * r * (r + math.sqrt(r * r + h * h))
	case .Sphere:
		r := pl.radius * math.cbrt(sx * sy * sz)
		return 4 * math.PI * r * r
	case .Other:
	}
	return 0
}

@(private)
light_point_blocked :: proc(l: ^Level, p: scene.Vec3, skip_solid: int) -> bool {
	for sol, si in l.solids {
		if si == skip_solid || sol.face_count == 0 do continue
		faces := sol.faces
		inside := true
		for f in faces[:sol.face_count] {
			if linalg.dot(p - f.point, f.normal) >= 1e-4 {
				inside = false
				break
			}
		}
		if inside do return true
	}
	return false
}

@(private)
pending_light_ceiling_like :: proc(l: ^Level, pl: Pending_Light) -> bool {
	if pl.solid < 0 || !l.have_bounds do return false
	down := scene.Vec3{0, -1, 0}
	up := scene.Vec3{0, 1, 0}
	// A shape touching a solid below (a table, stem or floor) is a table/floor lamp, not a
	// ceiling lamp.
	probe_down := pl.xf.position + down * (pending_light_support(pl, down) + 0.02)
	if light_point_blocked(l, probe_down, pl.solid) do return false
	// A ceiling lamp hangs under a ceiling solid above it, close enough to mount on it.
	up_support := pending_light_support(pl, up)
	for gap in ([3]f32{0.15, 0.35, 0.6}) {
		if light_point_blocked(l, pl.xf.position + up * (up_support + gap), pl.solid) do return true
	}
	// Open-top rooms may have no ceiling brush: treat a shape near the very top as a ceiling lamp.
	return pl.xf.position.y > l.lo.y + (l.hi.y - l.lo.y) * 0.8
}

@(private)
pending_light_position :: proc(l: ^Level, pl: Pending_Light) -> scene.Vec3 {
	center := pl.xf.position
	if pl.solid < 0 || pl.solid >= len(l.solids) do return center
	if pending_light_ceiling_like(l, pl) {
		down := scene.Vec3{0, -1, 0}
		pos := center + down * (pending_light_support(pl, down) + LIGHT_OUTSET)
		if !light_point_blocked(l, pos, pl.solid) do return pos
	}
	sol := l.solids[pl.solid]
	// Try the faces nearest the shape centre first, skipping faces whose outside point lies in
	// another solid (a floor, table or stem).
	order: [MAX_SOLID_FACES]int
	dist: [MAX_SOLID_FACES]f32
	count := 0
	for i in 0 ..< sol.face_count {
		f := sol.faces[i]
		d := linalg.dot(f.point - center, f.normal)
		if d < 0 do d = 0
		j := count
		for j > 0 && dist[j - 1] > d {
			order[j] = order[j - 1]
			dist[j] = dist[j - 1]
			j -= 1
		}
		order[j] = i
		dist[j] = d
		count += 1
	}
	for k in 0 ..< count {
		f := sol.faces[order[k]]
		for out in ([3]f32{LIGHT_OUTSET, 0.5, 2.0}) {
			pos := center + f.normal * (dist[k] + out)
			if !light_point_blocked(l, pos, pl.solid) do return pos
		}
	}
	if count > 0 {
		f := sol.faces[order[0]]
		return center + f.normal * (dist[0] + LIGHT_OUTSET)
	}
	return center
}

@(private)
resolve_pending_lights :: proc(l: ^Level, pending: []Pending_Light) {
	for pl in pending {
		pos := pl.xf.position if pl.kind == .Other || pl.kind == .Sphere else pending_light_position(l, pl)
		collect_light(l, pos, pl.emission, pending_light_area(pl))
	}
}
