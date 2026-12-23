// SPDX-License-Identifier: GPL-2.0-or-later
// The lightmaps of a UT99 map written here. UT99 keeps no baked colour: each surface has a grid
// of lumels and, for every light that reaches the surface, one bit per lumel saying whether that
// light sees it. The game shades from the light actors itself. A bit is set when the lumel is in
// the light's reach (25 units per step of LightRadius, plus one step), in front of the surface,
// and no wall of the compiled level lies between them. Glass lets light through.
package unreal

import "core:math"

LUMEL_TEXELS :: f64(32)   // texels between lumels, as UnrealEd spaces them on a plain surface
LUMEL_MAX :: 256          // lumels to a side at most; bigger surfaces get coarser lumels
LUMEL_LIFT :: f64(1)      // Unreal units: a lumel is tested from this far in front of its wall

// A light of the map, in Unreal units.
Unr_Light :: struct {
	actor: int,   // object reference of its actor
	at:    V3,
	reach: f64,
	bright: f64,   // LightBrightness, for UT2004's models
	aim:   V3,    // a spotlight's way (unit)
	sun:   V3,    // the way to it (unit), for one so far that it is the same everywhere
	cone:  f64,   // the cosine of its cone's half-angle; below -1 for a light all round
}

// One surface's lumel grid, as the level's LightMap list holds it.
Unr_Lightmap :: struct {
	offset:       int,      // its first byte in the light bits
	pan:          [2]f64,   // texture coordinates of lumel (0, 0)
	size:         [2]int,   // lumels across (UClamp) and down (VClamp)
	scale:        [2]f64,   // texture units between lumels
	light_actors: int,      // its lights' start in the level's light list; -1 for none
}

Unr_Lighting :: struct {
	maps:       [dynamic]Unr_Lightmap,
	surf_map:   []int,           // each surface's lightmap, -1 for none
	bits:       [dynamic]u8,
	lights:     [dynamic]int,    // lists of light actors, each ended by 0
	leaf_lights: []int,          // each air leaf's list of lights that reach into it
}

// Whether a wall of the level lies between a and b: some part of the segment is in rock.
bsp_blocked :: proc(t: ^Bsp_Tree, a, b: V3) -> bool {
	if len(t.nodes) == 0 do return false
	Part :: struct {
		node: int,
		a, b: V3,
	}
	stack := make([dynamic]Part, 0, 32, context.temp_allocator)
	append(&stack, Part{0, a, b})
	for len(stack) > 0 {
		p := pop(&stack)
		n := &t.nodes[p.node]
		da := dot3(n.plane.n, p.a) - n.plane.d
		db := dot3(n.plane.n, p.b) - n.plane.d
		if da >= 0 && db >= 0 {
			if n.front >= 0 do append(&stack, Part{n.front, p.a, p.b})
		} else if da < 0 && db < 0 {
			if n.back < 0 do return true
			append(&stack, Part{n.back, p.a, p.b})
		} else {
			m := p.a + (p.b - p.a) * (da / (da - db))
			if n.back < 0 do return true
			front, back := Part{n.front, p.a, m}, Part{n.back, m, p.b}
			if da < 0 do front, back = Part{n.front, m, p.b}, Part{n.back, p.a, m}
			append(&stack, back)
			if n.front >= 0 do append(&stack, front)
		}
	}
	return false
}

// The point of a plane (normal n) with texture coordinates (s, t) along the axes tu, tv from base.
@(private)
plane_point :: proc(n, tu, tv, base: V3, s, t: f64) -> V3 {
	det :: proc(a, b, c: V3) -> f64 { return dot3(a, cross3(b, c)) }
	d := det(n, tu, tv)
	if d == 0 do return base
	// Rows n, tu, tv times x = (0, s, t), by Cramer's rule.
	x := V3{
		det({0, s, t}, {n.y, tu.y, tv.y}, {n.z, tu.z, tv.z}),
		det({n.x, tu.x, tv.x}, {0, s, t}, {n.z, tu.z, tv.z}),
		det({n.x, tu.x, tv.x}, {n.y, tu.y, tv.y}, {0, s, t}),
	} / d
	return base + x
}

// The nearest point to q on a convex polygon (q on its plane).
@(private)
nearest_on_poly :: proc(pts: []V3, n, q: V3) -> (p: V3, dist: f64) {
	inside := true
	best, best_d := q, math.F64_MAX
	for a, i in pts {
		b := pts[(i + 1) % len(pts)]
		if dot3(cross3(b - a, q - a), n) < 0 do inside = false
		e := b - a
		k := clamp(dot3(q - a, e) / max(dot3(e, e), 1e-12), 0, 1)
		c := a + e * k
		if d := dot3(q - c, q - c); d < best_d do best, best_d = c, d
	}
	if inside do return q, 0
	return best, math.sqrt(best_d)
}

// Lumel grids and light bits for every surface of the compiled level, and the lights that reach
// each air leaf (for lighting players and pickups). rock is the level without its glass.
unr_bake_lighting :: proc(t, rock: ^Bsp_Tree, surfs: []Unr_Surf, lights: []Unr_Light) -> Unr_Lighting {
	out := Unr_Lighting{
		maps = make([dynamic]Unr_Lightmap, 0, len(surfs), context.temp_allocator),
		surf_map = make([]int, len(surfs), context.temp_allocator),
		bits = make([dynamic]u8, 0, 4096, context.temp_allocator),
		lights = make([dynamic]int, 0, 256, context.temp_allocator),
		leaf_lights = make([]int, t.leaves, context.temp_allocator),
	}
	append(&out.lights, 0)   // the empty list
	polys := make([][dynamic][]V3, len(surfs), context.temp_allocator)
	for n in t.nodes do if n.surf >= 0 && n.surf < len(surfs) {
		if polys[n.surf] == nil do polys[n.surf] = make([dynamic][]V3, 0, 2, context.temp_allocator)
		append(&polys[n.surf], n.pts)
	}
	for s, si in surfs {
		out.surf_map[si] = -1
		if len(polys[si]) == 0 || s.flags & PF_INVISIBLE != 0 do continue
		lo, hi := [2]f64{math.F64_MAX, math.F64_MAX}, [2]f64{-math.F64_MAX, -math.F64_MAX}
		for pts in polys[si] do for q in pts {
			c := [2]f64{dot3(q - s.base, s.u), dot3(q - s.base, s.v)}
			lo, hi = {min(lo.x, c.x), min(lo.y, c.y)}, {max(hi.x, c.x), max(hi.y, c.y)}
		}
		m := Unr_Lightmap{offset = len(out.bits), pan = lo - 0.125, light_actors = -1}
		for k in 0 ..< 2 {
			span := hi[k] - lo[k]
			axis := s.u if k == 0 else s.v
			step := s.lumel * math.sqrt(dot3(axis, axis)) if s.lumel > 0 else LUMEL_TEXELS
			m.size[k] = clamp(int(math.ceil(span / step)), 2, LUMEL_MAX)
			m.scale[k] = (span + 0.25) / f64(m.size[k] - 1)
		}
		// Each lumel's point to test: on the surface's polygons, lifted off the wall.
		lumels := make([]V3, m.size.x * m.size.y, context.temp_allocator)
		box_lo, box_hi := V3{math.F64_MAX, math.F64_MAX, math.F64_MAX}, -V3{math.F64_MAX, math.F64_MAX, math.F64_MAX}
		for y in 0 ..< m.size.y do for x in 0 ..< m.size.x {
			q := plane_point(s.normal, s.u, s.v, s.base, m.pan.x + f64(x) * m.scale.x, m.pan.y + f64(y) * m.scale.y)
			best, best_d := q, math.F64_MAX
			for pts in polys[si] {
				p, d := nearest_on_poly(pts, s.normal, q)
				if d < best_d do best, best_d = p, d
			}
			lumels[y * m.size.x + x] = best + s.normal * LUMEL_LIFT
			box_lo = {min(box_lo.x, best.x), min(box_lo.y, best.y), min(box_lo.z, best.z)}
			box_hi = {max(box_hi.x, best.x), max(box_hi.y, best.y), max(box_hi.z, best.z)}
		}
		row := (m.size.x + 7) / 8
		list_start := len(out.lights)
		for l in lights {
			if dot3(l.at - s.base, s.normal) <= 0 do continue   // behind the surface
			near := V3{clamp(l.at.x, box_lo.x, box_hi.x), clamp(l.at.y, box_lo.y, box_hi.y), clamp(l.at.z, box_lo.z, box_hi.z)}
			if d := near - l.at; dot3(d, d) > l.reach * l.reach do continue
			plane := make([]u8, row * m.size.y, context.temp_allocator)
			lit := false
			for q, i in lumels {
				d := q - l.at
				if dot3(d, d) > l.reach * l.reach || dot3(l.at - q, s.normal) <= 0 do continue
				if l.cone >= -1 && dot3(norm3(d), l.aim) < l.cone do continue   // outside a spotlight's cone
				if bsp_blocked(rock, q, l.at) do continue
				x, y := i % m.size.x, i / m.size.x
				plane[y * row + x / 8] |= 1 << uint(x % 8)
				lit = true
			}
			if !lit do continue
			append(&out.lights, l.actor)
			append(&out.bits, ..plane)
		}
		if len(out.lights) > list_start {
			append(&out.lights, 0)
			m.light_actors = list_start
		}
		out.surf_map[si] = len(out.maps)
		append(&out.maps, m)
	}
	leaf_lights(t, lights, &out.lights, out.leaf_lights)
	return out
}

// The lights that reach each air leaf, added to list (whose place 0 is the empty list); first
// gets where each leaf's own lights start.
@(private)
leaf_lights :: proc(t: ^Bsp_Tree, lights: []Unr_Light, list: ^[dynamic]int, first: []int) {
	// shortcut: a leaf lists every light whose reach meets its box, walls or not; per-leaf visibility if actors glow through walls.
	for box, li in t.leaf_box {
		start := len(list)
		for l in lights {
			near := V3{clamp(l.at.x, box[0].x, box[1].x), clamp(l.at.y, box[0].y, box[1].y), clamp(l.at.z, box[0].z, box[1].z)}
			if d := near - l.at; dot3(d, d) <= l.reach * l.reach do append(list, l.actor)
		}
		if len(list) == start do continue   // first stays 0: the empty list
		append(list, 0)
		first[li] = start
	}
}
