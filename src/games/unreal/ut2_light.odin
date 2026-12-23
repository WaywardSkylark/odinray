// SPDX-License-Identifier: GPL-2.0-or-later
// The lightmaps of a UT2004 map written here. UT2004 draws a wall with its baked colour: each
// surface has a rectangle of lumels on a 512 x 512 page, and a page is a DXT1 picture with one
// smaller size. The colours come from the caller's baker (odinray's raytracer).
package unreal

import "core:math"
import "core:math/linalg"
import "core:slice"
import "src:levels"
import "src:maths"
import "src:scene"

UT2_LUMEL :: f32(32)       // Unreal units between lumels, the editor's own spacing for a new surface
UT2_LUMELS_MAX :: 256      // lumels to a side at most; bigger surfaces get coarser lumels
UT2_PAGE :: 512            // lumels to a side of a page
UT2_LIFT_IN :: f64(1)      // Unreal units: a lumel on a surface's edge is lit from this far inside it

// One surface's lumels. A point p of the surface lies at lumel (dot(p, ax) + at.x, dot(p, ay) + at.y),
// a lumel's middle at its number plus a half; the surface itself starts one lumel in.
@(private)
Ut2_Lightmap :: struct {
	surf:   int,
	page:   int,
	x, y:   int,      // its corner on the page
	size:   [2]int,   // multiples of 8, so no 4 x 4 block of the page is shared, at either size
	ax, ay: V3,
	at:     [2]f64,
	corner: V3,       // the point at lumel (0, 0)
	dx, dy: V3,       // the way from one lumel to the next
}

@(private)
Ut2_Lighting :: struct {
	maps:     []Ut2_Lightmap,
	surf_map: []int,     // each surface's lightmap, -1 for none
	pages:    [][]u8,    // each page's colours, RGB
}

// Lay out and light every lit surface of the compiled level; false when the baker was stopped.
// Without a baker the walls are evenly lit. The result uses the temp allocator.
@(private)
ut2_bake_lighting :: proc(u: ^Unr, lvl: ^levels.Level, baker: levels.Lightmap_Baker) -> (out: Ut2_Lighting, ok: bool) {
	polys := make([][dynamic][]V3, len(u.surfs), context.temp_allocator)
	for n in u.tree.nodes {
		if polys[n.surf] == nil do polys[n.surf] = make([dynamic][]V3, 0, 2, context.temp_allocator)
		append(&polys[n.surf], n.pts)
	}
	maps := make([dynamic]Ut2_Lightmap, 0, len(u.surfs), context.temp_allocator)
	for s, si in u.surfs {
		if len(polys[si]) == 0 || s.flags & (PF_UNLIT | PF_INVISIBLE) != 0 do continue
		// Measured along the two world axes the surface faces least.
		k := 0
		for i in 1 ..< 3 do if abs(s.normal[i]) > abs(s.normal[k]) do k = i
		a, b := (k + 1) % 3, (k + 2) % 3
		ea, eb: V3
		ea[a], eb[b] = 1, 1
		lo, hi := [2]f64{math.F64_MAX, math.F64_MAX}, [2]f64{-math.F64_MAX, -math.F64_MAX}
		for pts in polys[si] do for q in pts {
			lo = {min(lo.x, q[a]), min(lo.y, q[b])}
			hi = {max(hi.x, q[a]), max(hi.y, q[b])}
		}
		m := Ut2_Lightmap{surf = si}
		per: [2]f64   // lumels to a unit
		for i in 0 ..< 2 {
			span := max(hi[i] - lo[i], 1)
			m.size[i] = clamp(int(math.ceil((span / f64(UT2_LUMEL) + 2) / 8)) * 8, 8, UT2_LUMELS_MAX)
			per[i] = f64(m.size[i] - 2) / span
			m.at[i] = 1 - lo[i] * per[i]
		}
		m.ax, m.ay = ea * per.x, eb * per.y
		from := [2]f64{-m.at.x / per.x - s.base[a], -m.at.y / per.y - s.base[b]}
		m.corner = plane_point(s.normal, ea, eb, s.base, from.x, from.y)
		m.dx = plane_point(s.normal, ea, eb, s.base, from.x + 1 / per.x, from.y) - m.corner
		m.dy = plane_point(s.normal, ea, eb, s.base, from.x, from.y + 1 / per.y) - m.corner
		append(&maps, m)
	}
	// Tallest first, side by side on shelves.
	slice.stable_sort_by(maps[:], proc(a, b: Ut2_Lightmap) -> bool { return a.size.y > b.size.y })
	out.surf_map = make([]int, len(u.surfs), context.temp_allocator)
	for &i in out.surf_map do i = -1
	page, x, y, shelf, lumels := 0, 0, 0, 0, 0
	for &m, i in maps {
		if x + m.size.x > UT2_PAGE do x, y, shelf = 0, y + shelf, 0
		if y + m.size.y > UT2_PAGE do page, x, y, shelf = page + 1, 0, 0, 0
		m.page, m.x, m.y = page, x, y
		x += m.size.x
		shelf = max(shelf, m.size.y)
		out.surf_map[m.surf] = i
		lumels += m.size.x * m.size.y
	}
	out.maps = maps[:]
	out.pages = make([][]u8, page + 1 if len(maps) > 0 else 0, context.temp_allocator)
	for &p in out.pages do p = make([]u8, UT2_PAGE * UT2_PAGE * 3, context.temp_allocator)

	points := make([]scene.Vec3, lumels)
	normals := make([]scene.Vec3, lumels)
	colors := make([]scene.Vec3, lumels)
	defer delete(points)
	defer delete(normals)
	defer delete(colors)
	curves := make(map[int]^levels.Curve, len(lvl.curves), context.temp_allocator)
	for &c in lvl.curves do if c.solid >= 0 do curves[c.solid] = &c
	n := 0
	for m in out.maps {
		normal := u.surfs[m.surf].normal
		curve := curves[u.surfs[m.surf].solid]
		face := maths.normalize(from_unreal_dir(to_f32(normal)))
		for ly in 0 ..< m.size.y do for lx in 0 ..< m.size.x {
			q := m.corner + m.dx * (f64(lx) + 0.5) + m.dy * (f64(ly) + 0.5)
			best, best_d := q, math.F64_MAX
			best_poly: []V3
			for pts in polys[m.surf] {
				if p, d := nearest_on_poly(pts, normal, q); d < best_d do best, best_d, best_poly = p, d, pts
			}
			if best_d > 0 {   // past the edge: a point on the edge itself may lie inside the next wall
				mid: V3
				for p in best_poly do mid += p
				mid /= f64(len(best_poly))
				way := mid - best
				best += way * min(0.5, UT2_LIFT_IN / max(math.sqrt(dot3(way, way)), 1e-9))
			}
			points[n], normals[n] = from_unreal(to_f32(best), u.game), face
			if curve != nil do points[n], normals[n] = curve_point(curve, points[n], face)
			n += 1
		}
	}
	if baker.bake == nil {
		for &c in colors do c = {1, 1, 1}
	} else if !baker.bake(baker.user, points, normals, colors) {
		return out, false
	}
	n = 0
	for m in out.maps do for ly in 0 ..< m.size.y do for lx in 0 ..< m.size.x {
		rgb := levels.lightmap_rgb(colors[n])
		at := ((m.y + ly) * UT2_PAGE + m.x + lx) * 3
		copy(out.pages[m.page][at:at + 3], rgb[:])
		n += 1
	}
	return out, true
}

// A point p of a flat side (facing n) of a curve's solid, moved onto the round surface it stands
// for, with that surface's normal: the side's middle lies inside the round shape the baker sees,
// where it would be black. A flat end keeps its own.
@(private)
curve_point :: proc(c: ^levels.Curve, p, n: scene.Vec3) -> (at, normal: scene.Vec3) {
	xf := c.transform
	if xf.scale.x * xf.scale.y * xf.scale.z == 0 || c.radius <= 0 do return p, n
	back := linalg.quaternion_inverse(xf.rotation)
	q := linalg.quaternion_mul_vector3(back, p - xf.position) / xf.scale
	face := linalg.normalize0(linalg.quaternion_mul_vector3(back, n) * xf.scale)
	round := scene.Vec3{q.x, 0, q.z}
	r, out := c.radius, round
	switch c.kind {
	case .Sphere:
		round = q
		out = q
	case .Cylinder:
		if abs(face.y) > 0.9 do return p, n
	case .Cone:
		if face.y < -0.9 || c.height <= 0 do return p, n
		r *= 0.5 - q.y / c.height
		out = linalg.normalize0(round) + {0, c.radius / c.height, 0}
	}
	far := linalg.length(round)
	if far < 1e-5 || r <= 0 do return p, n
	q += round * (r / far - 1)
	return xf.position + linalg.quaternion_mul_vector3(xf.rotation, q * xf.scale), linalg.normalize0(linalg.quaternion_mul_vector3(xf.rotation, out / xf.scale))
}

// A picture (w x h, `channels` bytes a texel, red first) as DXT1 blocks (temp allocator). A block's
// two colours are the two of its texels furthest from each other. One narrower than a block is
// drawn out to its size. DXT1 keeps few shades, more of green than of red and blue: with keep_hue
// each end is the shade above or below, by channel, that tints the block least (64 times the work).
@(private)
dxt1_encode :: proc(pixels: []u8, w, h: int, channels := 3, keep_hue := false) -> []u8 {
	most := [3]int{31, 63, 31}
	pack :: proc(c: [3]int) -> u16 { return u16(c.r) << 11 | u16(c.g) << 5 | u16(c.b) }
	out := make([dynamic]u8, 0, max(w, 4) * max(h, 4) / 2, context.temp_allocator)
	last: [16][3]int
	for by := 0; by < h; by += 4 do for bx := 0; bx < w; bx += 4 {
		texels: [16][3]int
		ends: [2][3]int
		far := -1
		for &t, i in texels {
			at := (min(by + i / 4, h - 1) * w + min(bx + i % 4, w - 1)) * channels
			t = {int(pixels[at]), int(pixels[at + 1]), int(pixels[at + 2])}
			for other in texels[:i + 1] {
				d := t - other
				if e := d.r * d.r + d.g * d.g + d.b * d.b; e > far do far, ends = e, {t, other}
			}
		}
		if len(out) > 0 && texels == last {   // most of a page is empty
			for _ in 0 ..< 8 do append(&out, out[len(out) - 8])
			continue
		}
		last = texels
		best_c0, best_c1: u16
		best_bits: u32
		best := max(int)
		for way in 0 ..< (64 if keep_hue else 1) {
			shades: [2][3]int
			for &c, e in shades do for k in 0 ..< 3 {
				if keep_hue do c[k] = min(ends[e][k] * most[k] / 255 + way >> uint(3 * e + k) & 1, most[k])
				else do c[k] = (ends[e][k] * most[k] + 127) / 255
			}
			c0, c1 := pack(shades[0]), pack(shades[1])
			if c0 < c1 do c0, c1 = c1, c0   // the larger first: four colours, none see-through
			a, b := rgb565(c0), rgb565(c1)
			table: [4][3]int
			for k in 0 ..< 3 {
				p, q := int(a[k]), int(b[k])
				table[0][k], table[1][k], table[2][k], table[3][k] = p, q, (2 * p + q) / 3, (p + 2 * q) / 3
			}
			bits: u32
			total := 0
			for t, i in texels {
				nearest, near := 0, max(int)
				for c, j in table[:4 if c0 != c1 else 1] {
					d := c - t
					e := d.r * d.r + d.g * d.g + d.b * d.b
					if keep_hue {
						rg, gb, br := d.r - d.g, d.g - d.b, d.b - d.r
						e += 4 * (rg * rg + gb * gb + br * br)   // a tint shows more than a shade
					}
					if e < near do nearest, near = j, e
				}
				bits |= u32(nearest) << uint(2 * i)
				total += near
			}
			if total < best do best, best_c0, best_c1, best_bits = total, c0, c1, bits
		}
		w_u16(&out, best_c0)
		w_u16(&out, best_c1)
		w_u32(&out, best_bits)
	}
	return out[:]
}

// A page's colours at half the size, each the mean of four (temp allocator).
@(private)
half_rgb :: proc(rgb: []u8, size: int) -> []u8 {
	h := size / 2
	out := make([]u8, h * h * 3, context.temp_allocator)
	for y in 0 ..< h do for x in 0 ..< h do for c in 0 ..< 3 {
		at := (2 * y * size + 2 * x) * 3 + c
		out[(y * h + x) * 3 + c] = u8((int(rgb[at]) + int(rgb[at + 3]) + int(rgb[at + size * 3]) + int(rgb[at + size * 3 + 3]) + 2) / 4)
	}
	return out
}
