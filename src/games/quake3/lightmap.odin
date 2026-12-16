// SPDX-License-Identifier: GPL-2.0-or-later
// Lightmaps baked outside q3map2: find where each lightmap texel sits on the level, let a baker
// light those points, and write the result into the BSP's lightmap lump. q3map2's own -light
// stage still allocates the lightmaps and writes the light grid; only the texels are replaced.
package quake3

import "core:fmt"
import "core:math"
import "src:games/quake"
import "src:scene"

LIGHTMAP_SIZE :: 128
LIGHTMAP_LUMP :: 14
@(private = "file") LIGHTMAP_BYTES :: LIGHTMAP_SIZE * LIGHTMAP_SIZE * 3
@(private = "file") PATCH_LM_SEGMENTS :: 8   // per 3x3 block of a curved patch

// One lightmap texel to bake: which page and pixel, and the point and normal it shows, in odinray
// space (Y up, scene units).
Lightmap_Texel :: struct {
	page, x, y: int,
	point:      scene.Vec3,
	normal:     scene.Vec3,
	inside:     bool,   // its centre is on a triangle, not in the half-texel pad round its edge
}

// One drawVert with what lightmap rasterizing needs, in Quake space.
Lm_Vert :: struct {
	pos, normal: scene.Vec3,
	st:          [2]f32,   // lightmap coordinates, 0..1 across the page
}

// Gives each point its light: one colour per point, linear, what a white matte surface there
// would show. False stops the bake.
Lightmap_Bake_Proc :: #type proc(user: rawptr, points, normals: []scene.Vec3, out: []scene.Vec3) -> bool

Lightmap_Baker :: struct {
	bake: Lightmap_Bake_Proc,
	user: rawptr,
}

// The texel grid of one page. Each texel keeps the best candidate: inside a triangle beats the pad.
@(private = "file")
Page :: struct {
	set:    [LIGHTMAP_SIZE * LIGHTMAP_SIZE]u8,   // 0 none, 1 pad, 2 inside
	texels: [LIGHTMAP_SIZE * LIGHTMAP_SIZE]Lightmap_Texel,
}

// Mark the texels of one triangle on a page: centres inside it, plus a half-texel pad round its
// edges so bilinear filtering never reaches an unlit texel. Point and normal are interpolated with
// the barycentric weights clamped onto the triangle, so pad texels stay on the surface.
rasterize_lightmap_triangle :: proc(page: int, set: []u8, texels: []Lightmap_Texel, a, b, c: Lm_Vert) {
	P :: [2]f32
	pa := P{a.st[0], a.st[1]} * LIGHTMAP_SIZE
	pb := P{b.st[0], b.st[1]} * LIGHTMAP_SIZE
	pc := P{c.st[0], c.st[1]} * LIGHTMAP_SIZE
	area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
	if abs(area) < 1e-8 do return
	x0 := max(int(math.floor(min(pa.x, pb.x, pc.x) - 0.5)), 0)
	y0 := max(int(math.floor(min(pa.y, pb.y, pc.y) - 0.5)), 0)
	x1 := min(int(math.ceil(max(pa.x, pb.x, pc.x) + 0.5)), LIGHTMAP_SIZE - 1)
	y1 := min(int(math.ceil(max(pa.y, pb.y, pc.y) + 0.5)), LIGHTMAP_SIZE - 1)
	// Signed distance of q from edge u->v, in texels, positive inside (for either winding).
	edge :: proc(u, v, q: [2]f32, sign: f32) -> f32 {
		d := v - u
		l := math.sqrt(d.x * d.x + d.y * d.y)
		if l < 1e-12 do return 0
		return sign * (d.x * (q.y - u.y) - d.y * (q.x - u.x)) / l
	}
	sign: f32 = 1 if area > 0 else -1
	for y in y0 ..= y1 do for x in x0 ..= x1 {
		q := P{f32(x) + 0.5, f32(y) + 0.5}
		e0, e1, e2 := edge(pb, pc, q, sign), edge(pc, pa, q, sign), edge(pa, pb, q, sign)
		inside := e0 >= 0 && e1 >= 0 && e2 >= 0
		if !inside && (e0 < -0.5 || e1 < -0.5 || e2 < -0.5) do continue
		i := y * LIGHTMAP_SIZE + x
		level: u8 = 2 if inside else 1
		if set[i] >= level do continue
		// Barycentric weights from the (unclamped) edge areas, clamped onto the triangle.
		wa := max(sign * ((pb.x - q.x) * (pc.y - q.y) - (pb.y - q.y) * (pc.x - q.x)), 0)
		wb := max(sign * ((pc.x - q.x) * (pa.y - q.y) - (pc.y - q.y) * (pa.x - q.x)), 0)
		wc := max(sign * ((pa.x - q.x) * (pb.y - q.y) - (pa.y - q.y) * (pb.x - q.x)), 0)
		sum := wa + wb + wc
		if sum <= 0 do continue
		wa, wb, wc = wa / sum, wb / sum, wc / sum
		pos := a.pos * wa + b.pos * wb + c.pos * wc
		n := a.normal * wa + b.normal * wb + c.normal * wc
		nl := math.sqrt(n.x * n.x + n.y * n.y + n.z * n.z)
		if nl < 1e-6 do continue
		set[i] = level
		texels[i] = Lightmap_Texel{page = page, x = x, y = y, point = quake.from_quake(pos), normal = quake.from_quake_dir(n / nl), inside = inside}
	}
}

@(private = "file")
lm_vert :: proc(drawverts: []u8, index: int) -> Lm_Vert {
	base := index * 44
	r :: quake.read_f32
	return {
		pos    = {r(drawverts, base + 0), r(drawverts, base + 4), r(drawverts, base + 8)},
		st     = {r(drawverts, base + 20), r(drawverts, base + 24)},
		normal = {r(drawverts, base + 28), r(drawverts, base + 32), r(drawverts, base + 36)},
	}
}

@(private = "file")
lm_mix :: proc(a, b, c: Lm_Vert, w0, w1, w2: f32) -> Lm_Vert {
	return {pos = a.pos * w0 + b.pos * w1 + c.pos * w2, normal = a.normal * w0 + b.normal * w1 + c.normal * w2, st = a.st * w0 + b.st * w1 + c.st * w2}
}

// Every texel the BSP's lightmapped surfaces cover, in page order. Pages are allocated in the
// temp allocator while working; the result uses context.allocator.
lightmap_texels :: proc(data: []u8) -> (texels: [dynamic]Lightmap_Texel, pages: int, ok: bool, message: string) {
	version, lumps, header_ok := read_bsp_header(data)
	if !header_ok || version != BSP_VERSION do return {}, 0, false, fmt.aprintf("not a Quake III BSP")
	for l in lumps do if l.offset < 0 || l.length < 0 || l.offset + l.length > len(data) {
		return {}, 0, false, fmt.aprintf("a BSP lump is outside the file")
	}
	lump :: proc(data: []u8, l: BSP_Lump) -> []u8 { return data[l.offset:l.offset + l.length] }
	verts, indexes, surfaces := lump(data, lumps[10]), lump(data, lumps[11]), lump(data, lumps[13])
	pages = lumps[LIGHTMAP_LUMP].length / LIGHTMAP_BYTES
	vert_count, index_count := len(verts) / 44, len(indexes) / 4
	if pages == 0 do return {}, 0, true, ""
	grid := make([]Page, pages, context.temp_allocator)
	for si in 0 ..< len(surfaces) / 104 {
		at := si * 104
		get :: proc(b: []u8, at: int) -> int { return int(i32(quake.read_le32(b, at))) }
		kind, first_vert, num_verts := get(surfaces, at + 8), get(surfaces, at + 12), get(surfaces, at + 16)
		first_index, num_indexes, page := get(surfaces, at + 20), get(surfaces, at + 24), get(surfaces, at + 28)
		if page < 0 || page >= pages do continue   // vertex-lit or unlit
		if first_vert < 0 || num_verts <= 0 || first_vert + num_verts > vert_count do continue
		g := &grid[page]
		switch kind {
		case 1, 3:   // planar faces and triangle soups
			if first_index < 0 || first_index + num_indexes > index_count do continue
			for k := 0; k + 2 < num_indexes; k += 3 {
				i0 := get(indexes, (first_index + k) * 4)
				i1 := get(indexes, (first_index + k + 1) * 4)
				i2 := get(indexes, (first_index + k + 2) * 4)
				if i0 < 0 || i1 < 0 || i2 < 0 || i0 >= num_verts || i1 >= num_verts || i2 >= num_verts do continue
				rasterize_lightmap_triangle(page, g.set[:], g.texels[:], lm_vert(verts, first_vert + i0), lm_vert(verts, first_vert + i1), lm_vert(verts, first_vert + i2))
			}
		case 2:   // curved patch: biquadratic 3x3 blocks of control points, tessellated finely
			w, h := get(surfaces, at + 96), get(surfaces, at + 100)
			if !patch_valid_dims(w, h) || w * h != num_verts do continue
			for by := 0; by + 2 < h; by += 2 do for bx := 0; bx + 2 < w; bx += 2 {
				ctrl: [3][3]Lm_Vert
				for j in 0 ..< 3 do for i in 0 ..< 3 do ctrl[j][i] = lm_vert(verts, first_vert + (by + j) * w + bx + i)
				N :: PATCH_LM_SEGMENTS
				pts: [N + 1][N + 1]Lm_Vert
				for j in 0 ..= N do for i in 0 ..= N {
					u0, u1, u2 := patch_quad_weights(f32(i) / N)
					v0, v1, v2 := patch_quad_weights(f32(j) / N)
					row: [3]Lm_Vert
					for r in 0 ..< 3 do row[r] = lm_mix(ctrl[r][0], ctrl[r][1], ctrl[r][2], u0, u1, u2)
					pts[j][i] = lm_mix(row[0], row[1], row[2], v0, v1, v2)
				}
				for j in 0 ..< N do for i in 0 ..< N {
					rasterize_lightmap_triangle(page, g.set[:], g.texels[:], pts[j][i], pts[j][i + 1], pts[j + 1][i + 1])
					rasterize_lightmap_triangle(page, g.set[:], g.texels[:], pts[j][i], pts[j + 1][i + 1], pts[j + 1][i])
				}
			}
		}
	}
	for &g in grid do for i in 0 ..< len(g.set) do if g.set[i] != 0 do append(&texels, g.texels[i])
	return texels, pages, true, ""
}

// How a baked colour is stored. The engine doubles lightmap values (its overbright shift), and a
// texture is already in sRGB, so storing half the sRGB of the light makes texture x lightmap x 2
// come out as the sRGB of colour x light: odinray's own picture. Light brighter than the byte can
// hold is scaled down as a whole, keeping its colour, as q3map2 does.
lightmap_rgb :: proc(c: scene.Vec3) -> [3]u8 {
	enc :: proc(v: f32) -> f32 {
		c := max(v, 0)
		s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1 / 2.4) - 0.055
		return s * 0.5 * 255
	}
	v := [3]f32{enc(c.x), enc(c.y), enc(c.z)}
	top := max(v[0], v[1], v[2])
	if top > 255 do v *= 255 / top
	return {u8(v[0] + 0.5), u8(v[1] + 0.5), u8(v[2] + 0.5)}
}

// Replace the BSP's lightmap texels with baked ones, in place. progress counts nothing itself:
// the baker reports its own. Texels no surface covers keep q3map2's values.
bake_lightmaps :: proc(data: []u8, baker: Lightmap_Baker) -> (ok: bool, message: string) {
	texels, pages, found, why := lightmap_texels(data)
	defer delete(texels)
	if !found do return false, why
	if pages == 0 || len(texels) == 0 do return true, ""
	points := make([]scene.Vec3, len(texels))
	normals := make([]scene.Vec3, len(texels))
	colors := make([]scene.Vec3, len(texels))
	defer delete(points)
	defer delete(normals)
	defer delete(colors)
	for t, i in texels {
		points[i] = t.point
		normals[i] = t.normal
	}
	if !baker.bake(baker.user, points, normals, colors) do return false, fmt.aprintf("export canceled")
	_, lumps, _ := read_bsp_header(data)
	lm := data[lumps[LIGHTMAP_LUMP].offset:]
	for t, i in texels {
		at := t.page * LIGHTMAP_BYTES + (t.y * LIGHTMAP_SIZE + t.x) * 3
		rgb := lightmap_rgb(colors[i])
		lm[at + 0], lm[at + 1], lm[at + 2] = rgb[0], rgb[1], rgb[2]
	}
	return true, ""
}
