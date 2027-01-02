// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

viewport_matrix :: proc(s: ^scene.Scene, aspect: f32) -> maths.Mat4 {
	return linalg.matrix_mul(scene.camera_proj(s.camera, aspect), scene.camera_view(s.camera))
}

// A world point to screen and view depth. The camera ray and this use the same matrices.
project :: proc(vp: maths.Mat4, p: maths.Vec3, w, h: int) -> (Vec2, f32, bool) {
	clip := linalg.matrix_mul_vector(vp, [4]f32{p.x, p.y, p.z, 1})
	if clip.w <= 1e-6 do return {}, 0, false
	ndc := Vec2{clip.x / clip.w, clip.y / clip.w}
	// clip.w is the distance along the view, which is what the depth buffer holds.
	return { (ndc.x * 0.5 + 0.5) * f32(w), (0.5 - ndc.y * 0.5) * f32(h) }, clip.w, true
}

// Sutherland-Hodgman against the view-space near plane, then project the resulting fan and fill
// its part in rows[0] to rows[1].
draw_triangle :: proc(t: ^Target, vp: maths.Mat4, tri_arg: World_Tri, s: ^scene.Scene, view: maths.Mat4, lights: Point_Lights, frame: Camera_Frame, rows: [2]int) {
	tri := tri_arg
	eye := scene.camera_eye(s.camera)
	// Closed plain shapes are culled before touching the clipper or any pixel. Meshes are
	// two-sided: their back faces are drawn darker so an open or flipped face does not vanish.
	if !tri.ghost && !tri.two_sided && maths.dot(tri.normal, eye - tri.a) <= 0 do return
	if tri.back_lit && maths.dot(tri.normal, eye - tri.a) < 0 {
		tri.c0, tri.c1, tri.c2 = tri.b0, tri.b1, tri.b2
	} else if tri.back_dark && maths.dot(tri.normal, eye - tri.a) < 0 {
		tri.c0 *= 0.42
		tri.c1 *= 0.42
		tri.c2 *= 0.42
	}
	node := &s.nodes[0]
	placed_node: scene.Node
	if tri.pattern.kind != .None || tri.pattern_pixel {
		for &n in s.nodes {
			if n.id == scene.Node_ID(tri.node) {
				if n.parent != 0 {
					placed_node = n
					placed_node.xform = scene.node_world_xform(s, &n)
					node = &placed_node
				} else {
					node = &n
				}
				break
			}
		}
	}
	look: scene.Node
	if (tri.pattern.kind != .None || tri.pattern_pixel) && node.material != tri.material {   // the thing as this triangle wears it
		look = node^
		look.material = tri.material
		node = &look
	}
	poly: [MAX_POLY]Tri_Vertex
	n := 0
	pts := [3]maths.Vec3{tri.a, tri.b, tri.c}
	cols := [3]maths.Vec3{tri.c0, tri.c1, tri.c2}
	if tri.mask != nil {   // its corners carry their normals instead, toward the eye
		cols = {tri.n0, tri.n1, tri.n2}
		if maths.dot(tri.normal, eye - tri.a) < 0 do cols = {-tri.n0, -tri.n1, -tri.n2}
	}
	locals: [3]maths.Vec3
	uvs: [3][2]f32 = {tri.uv0, tri.uv1, tri.uv2}
	luvs: [3][2]f32 = {tri.luv0, tri.luv1, tri.luv2}
	if tri.pattern_pixel {
		locals = {world_to_local(node, tri.a), world_to_local(node, tri.b), world_to_local(node, tri.c)}
	}
	for i in 0 ..< 3 {
		a := pts[i]
		b := pts[(i + 1) % 3]
		ca := cols[i]
		cb := cols[(i + 1) % 3]
		la := locals[i]
		lb := locals[(i + 1) % 3]
		ua := uvs[i]
		ub := uvs[(i + 1) % 3]
		lua := luvs[i]
		lub := luvs[(i + 1) % 3]
		va := linalg.matrix_mul_vector(view, [4]f32{a.x, a.y, a.z, 1})
		vb := linalg.matrix_mul_vector(view, [4]f32{b.x, b.y, b.z, 1})
		ain := va.z <= -scene.NEAR
		bin := vb.z <= -scene.NEAR
		if ain {
			poly[n] = Tri_Vertex{a, -va.z, ca, la, ua, lua}
			n += 1
			if n >= MAX_POLY do return
		}
		if ain != bin {
			k := (-scene.NEAR - va.z) / (vb.z - va.z)
			p := a + (b - a) * k
			poly[n] = Tri_Vertex{p, scene.NEAR, ca + (cb - ca) * k, la + (lb - la) * k, ua + (ub - ua) * k, lua + (lub - lua) * k}
			n += 1
			if n >= MAX_POLY do return
		}
	}
	if n < 3 do return
	glass: Glass
	glass_ptr: ^Glass
	if tri.transmissive && !tri.ghost {
		if g, ok := glass_for_triangle(t, s, tri, view); ok {
			glass = g
			glass_ptr = &glass
		}
	}
	// Fan the convex clip polygon. Shade colours are interpolated across the screen triangle.
	for i in 1 ..< n - 1 {
		if len(t.facing) > 0 do draw_projected(true, t, vp, poly[0], poly[i], poly[i + 1], tri.node, tri.ghost, glass_ptr, tri.pattern, tri.pattern_base, tri.pattern_pixel, tri.normal, s, node, tri.tex, lights, frame, rows, tri.light, tri.bright, tri.mask)
		else do draw_projected(false, t, vp, poly[0], poly[i], poly[i + 1], tri.node, tri.ghost, glass_ptr, tri.pattern, tri.pattern_base, tri.pattern_pixel, tri.normal, s, node, tri.tex, lights, frame, rows, tri.light, tri.bright, tri.mask)
	}
}

// FACING: note which way each pixel looks. Two procedures, so that the view doesn't ask at every pixel.
draw_projected :: proc(
	$FACING: bool, t: ^Target, vp: maths.Mat4, a, b, c: Tri_Vertex, node: u32,
	ghost: bool, glass: ^Glass, pattern: scene.Pattern, pattern_base: maths.Vec3, pattern_pixel: bool,
	normal: maths.Vec3, s: ^scene.Scene, node_ptr: ^scene.Node, tex: ^Mesh_Group_Tex, lights: Point_Lights, frame: Camera_Frame, rows: [2]int,
	light: ^Mesh_Group_Tex = nil, bright: ^Mesh_Group_Tex = nil, mask: ^Mesh_Group_Tex = nil,
) #no_bounds_check {
	pa, wa, oka := project(vp, a.p, t.w, t.h)
	pb, wb, okb := project(vp, b.p, t.w, t.h)
	pc, wc, okc := project(vp, c.p, t.w, t.h)
	if !oka || !okb || !okc || wa <= 0 || wb <= 0 || wc <= 0 do return
	area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
	if math.abs(area) < 1e-5 do return
	ca, cb, cc := a.color, b.color, c.color
	la, lb, lc := a.local, b.local, c.local
	ua, ub, uc := a.uv, b.uv, c.uv
	lua, lub, luc := a.luv, b.luv, c.luv
	if area < 0 {
		pb, pc = pc, pb
		wb, wc = wc, wb
		cb, cc = cc, cb
		lb, lc = lc, lb
		ub, uc = uc, ub
		lub, luc = luc, lub
	}
	has_light := light != nil && light.w > 0 && light.h > 0 && len(light.linear) >= light.pw * light.ph
	has_bright := has_light && bright != nil && bright.w > 0 && bright.h > 0 && len(bright.linear) >= bright.pw * bright.ph
	has_tex := tex != nil && tex.w > 0 && tex.h > 0 && len(tex.linear) >= tex.pw * tex.ph
	col0 := maths.pack_rgb(ca)
	col1 := maths.pack_rgb(cb)
	col2 := maths.pack_rgb(cc)
	den := (pb.y - pc.y) * (pa.x - pc.x) + (pc.x - pb.x) * (pa.y - pc.y)
	ps := [3]Vec2{pa, pb, pc}
	ws := [3]f32{wa, wb, wc}
	miny := max(int(math.floor(min(pa.y, min(pb.y, pc.y)))), rows[0])
	maxy := min(int(math.ceil(max(pa.y, max(pb.y, pc.y)))), rows[1])
	if miny > maxy do return
	need_weights := pattern_pixel || has_tex || has_light
	inv_wa, inv_wb, inv_wc := 1 / wa, 1 / wb, 1 / wc
	db0_dx := (pb.y - pc.y) / den
	db1_dx := (pc.y - pa.y) / den
	dp0_dx := db0_dx * inv_wa
	dp1_dx := db1_dx * inv_wb
	flat_col := col0 == col1 && col1 == col2
	uax, ubx, ucx := ua.x, ub.x, uc.x
	uay, uby, ucy := ua.y, ub.y, uc.y
	du0x, du1x := uax - ucx, ubx - ucx
	du0y, du1y := uay - ucy, uby - ucy
	for y in miny ..= maxy {
		py := f32(y) + 0.5
		xs: [3]f32
		zs: [3]f32
		n := 0
		for e in 0 ..< 3 {
			p0 := ps[e]
			p1 := ps[(e + 1) % 3]
			w0 := ws[e]
			w1 := ws[(e + 1) % 3]
			lo := min(p0.y, p1.y)
			hi := max(p0.y, p1.y)
			if py < lo || py >= hi do continue
			k := (py - p0.y) / (p1.y - p0.y)
			xs[n] = p0.x + (p1.x - p0.x) * k
			zs[n] = 1 / w0 + (1 / w1 - 1 / w0) * k
			n += 1
		}
		if n < 2 do continue
		if xs[0] > xs[1] {
			xs[0], xs[1] = xs[1], xs[0]
			zs[0], zs[1] = zs[1], zs[0]
		}
		xa := max(int(math.ceil(xs[0] - 0.5)), 0)
		xb := min(int(math.floor(xs[1] - 0.5)), t.w - 1)
		if xa > xb do continue
		diw := (zs[1] - zs[0]) / max(xs[1] - xs[0], 1e-6)
		iw := zs[0] + (f32(xa) + 0.5 - xs[0]) * diw
		p0, p1: f32
		if need_weights {
			px0 := f32(xa) + 0.5
			b0r := ((pb.y - pc.y) * (px0 - pc.x) + (pc.x - pb.x) * (py - pc.y)) / den
			b1r := ((pc.y - pa.y) * (px0 - pc.x) + (pa.x - pc.x) * (py - pc.y)) / den
			p0 = b0r * inv_wa
			p1 = b1r * inv_wb
		}
		first := iw
		for x in xa ..= xb {
			when FACING do iw = first + f32(x - xa) * diw   // small steps added up drift, and differently in each row
			if ghost && (x + y) % 2 != 0 {
				iw += diw
				if need_weights {
					p0 += dp0_dx; p1 += dp1_dx
				}
				continue
			}
			i := y * t.w + x
			if ghost || iw > t.depth[i] {
				if !ghost do t.depth[i] = iw
				when FACING do t.facing[i] = normal
				if (has_tex || has_light) && !pattern_pixel {
					inv_sum := 1 / iw
					tex_col := maths.Vec3{1, 1, 1}
					u := ucx + (du0x * p0 + du1x * p1) * inv_sum
					v := ucy + (du0y * p0 + du1y * p1) * inv_sum
					if has_tex do tex_col = fast_texture_sample(tex, {u, v})
					if has_light {
						lu := luc.x + ((lua.x - luc.x) * p0 + (lub.x - luc.x) * p1) * inv_sum
						lv := luc.y + ((lua.y - luc.y) * p0 + (lub.y - luc.y) * p1) * inv_sum
						tex_col *= fast_texture_sample(light, {lu, lv}) * LIGHTMAP_GAIN
						tex_col = {min(tex_col.x, 1), min(tex_col.y, 1), min(tex_col.z, 1)}
						// a fullbright texel shows as it is, unlit (the max keeps filtered edges smooth)
						// shortcut: in light above full a fullbright texel is lit too; a mask would fix it
						if has_bright {
							fb := fast_texture_sample(bright, {u, v})
							tex_col = {max(tex_col.x, fb.x), max(tex_col.y, fb.y), max(tex_col.z, fb.z)}
						}
					}
					if flat_col {
						t.color[i] = pack_rgb_fast(ca * tex_col)
					} else {
						sb0 := p0 * wa
						sb1 := p1 * wb
						c := (ca * sb0 + cb * sb1 + cc * (1 - sb0 - sb1)) * tex_col
						t.color[i] = pack_rgb_fast(c)
					}
				} else if pattern_pixel {
					p2 := iw - p0 - p1
					inv_sum := 1 / iw
					tex_col := maths.Vec3{1, 1, 1}
					if has_tex {
						u := (uax * p0 + ubx * p1 + ucx * p2) * inv_sum
						v := (uay * p0 + uby * p1 + ucy * p2) * inv_sum
						tex_col = fast_texture_sample(tex, {u, v})
					}
					n0 := p0 * inv_sum
					n1 := p1 * inv_sum
					n2 := p2 * inv_sum
					local := la * n0 + lb * n1 + lc * n2
					point := a.p * n0 + b.p * n1 + c.p * n2
					pattern := pattern
					if shape, ok := node_ptr.kind.(scene.Shape); ok {
						if hf, is_terrain := shape.(scene.Heightfield); is_terrain do pattern = scene.terrain_pattern(pattern, hf)
						if _, is_plane := shape.(scene.Plane); is_plane {
							dir := sky_dir(frame, (f32(x) + .5) / f32(t.w), (f32(y) + .5) / f32(t.h))
							n := local_normal(node_ptr, {0, 1, 0})
							d2 := maths.dot(dir, n)
							if math.abs(d2) > 1e-8 {
								tt := maths.dot(node_ptr.xform.position - frame.eye, n) / d2
								local = world_to_local(node_ptr, frame.eye + dir * tt)
								local.y = 0   // exactly on the plane, or the checker flickers between two layers
							}
						}
					}
					if mask != nil {
						u := (uax * p0 + ubx * p1 + ucx * p2) * inv_sum
						v := (uay * p0 + uby * p1 + ucy * p2) * inv_sum
						finish := transmute([scene.Finish]f32)fast_texel_sample(mask, {u, v})
						round := maths.normalize(ca * n0 + cb * n1 + cc * n2)
						c := shade_node_local_lit(s, lights, node_ptr, round, point, local, tex_col, &finish)
						if node_ptr.reference do c *= REFERENCE_DIM
						t.color[i] = maths.pack_rgb(c)
					} else if mi := int(node_ptr.material); mi >= 0 && mi < len(s.materials) && (s.materials[mi].graph.count > 0 || s.materials[mi].metal > 0) {
						c := shade_node_local_lit(s, lights, node_ptr, normal, point, local, tex_col)
						if node_ptr.reference do c *= REFERENCE_DIM
						t.color[i] = maths.pack_rgb(c)
					} else {
						pcol := pattern_color(pattern_base * tex_col, pattern, local, normal)
						if node_ptr.reference do pcol *= REFERENCE_DIM
						t.color[i] = maths.pack_rgb(shade_point_lit(s, lights, pcol, normal, point))
					}
				} else if flat_col {
					t.color[i] = col0
				} else {
					px := f32(x) + 0.5
					w0 := ((pb.y - pc.y) * (px - pc.x) + (pc.x - pb.x) * (py - pc.y)) / den
					w1 := ((pc.y - pa.y) * (px - pc.x) + (pa.x - pc.x) * (py - pc.y)) / den
					w2 := 1 - w0 - w1
					r := int(f32((col0 >> 16) & 0xff) * w0 + f32((col1 >> 16) & 0xff) * w1 + f32((col2 >> 16) & 0xff) * w2)
					g := int(f32((col0 >> 8) & 0xff) * w0 + f32((col1 >> 8) & 0xff) * w1 + f32((col2 >> 8) & 0xff) * w2)
					b := int(f32(col0 & 0xff) * w0 + f32(col1 & 0xff) * w1 + f32(col2 & 0xff) * w2)
					t.color[i] = u32(clamp(r, 0, 255)) << 16 | u32(clamp(g, 0, 255)) << 8 | u32(clamp(b, 0, 255))
				}
				if glass != nil do glass_pixel(t, glass, i, x, y, iw)
				if ghost {
					c := t.color[i]
					t.color[i] = u32(f32((c >> 16) & 0xff) * 0.55) << 16 |
						u32(f32((c >> 8) & 0xff) * 0.55) << 8 |
						u32(f32(c & 0xff) * 0.55)
				}
				t.ids[i] = node
			}
			iw += diw
			if need_weights {
				p0 += dp0_dx; p1 += dp1_dx
			}
		}
	}
}

under_selected :: proc(s: ^scene.Scene, id: u32, selected: scene.Node_ID) -> bool {
	if selected == 0 do return false
	if id == u32(selected) do return true
	cur := scene.Node_ID(id)
	for _ in 0 ..< len(s.nodes) {
		found := false
		for n in s.nodes do if n.id == cur {
			if n.parent == selected do return true
			if n.parent == 0 do return false
			cur = n.parent
			found = true
			break
		}
		if !found do return false
	}
	return false
}

// The selection's halo: a lemon band two pixels wide just outside the shape, then a dark edge,
// so it reads on any colour behind it. It is drawn over whatever is in front, so a picked thing
// that is partly hidden still shows where it is. Also notes the shape's box on screen in
// t.sel_box (for the name tag); t.sel_visible is false when none of it is on screen.
HALO_LIGHT :: u32(0x00FFE040)
HALO_DARK :: u32(0x00103038)
HOVER_RING :: u32(0x00FFFFFF)

outline :: proc(t: ^Target, selected: scene.Node_ID, s: ^scene.Scene) {
	t.sel_visible = false
	box, ok := ring(t, selected, s, 5, 10, HALO_LIGHT, HALO_DARK)
	if ok {
		t.sel_box = box
		t.sel_visible = true
	}
}

// A thin white ring round the thing under the pointer: what a click would pick.
hover_ring :: proc(t: ^Target, hover: scene.Node_ID, s: ^scene.Scene) {
	_, _ = ring(t, hover, s, 2, 2, HOVER_RING, HOVER_RING)
}

// Colour the pixels outside node `id`'s shape: those within sqrt(near2) of it get `near`, those
// within sqrt(far2) get `far`. Returns the shape's box on screen.
@(private)
ring :: proc(t: ^Target, id: scene.Node_ID, s: ^scene.Scene, near2, far2: int, near, far: u32) -> (box: [4]int, ok: bool) {
	if id == 0 || t.w <= 0 || t.h <= 0 do return
	mask := make([]bool, t.w * t.h, context.temp_allocator)
	last_id, last_in := u32(0xFFFFFFFF), false
	x0, y0, x1, y1 := t.w, t.h, -1, -1
	for y in 0 ..< t.h {
		for x in 0 ..< t.w {
			i := y * t.w + x
			pid := t.ids[i]
			if pid != last_id {
				last_id = pid
				last_in = pid != 0 && under_selected(s, pid, id)
			}
			if !last_in do continue
			mask[i] = true
			x0, y0 = min(x0, x), min(y0, y)
			x1, y1 = max(x1, x), max(y1, y)
		}
	}
	if x1 < 0 do return
	r := 0
	for r * r < far2 do r += 1
	for y in max(y0 - r, 0) ..= min(y1 + r, t.h - 1) {
		for x in max(x0 - r, 0) ..= min(x1 + r, t.w - 1) {
			i := y * t.w + x
			if mask[i] do continue
			best := far2 + 1
			for dy in -r ..= r {
				yy := y + dy
				if yy < 0 || yy >= t.h do continue
				for dx in -r ..= r {
					d := dx * dx + dy * dy
					if d >= best do continue
					xx := x + dx
					if xx < 0 || xx >= t.w do continue
					if mask[yy * t.w + xx] do best = d
				}
			}
			if best <= near2 do t.color[i] = near
			else if best <= far2 do t.color[i] = far
		}
	}
	return {x0, y0, x1, y1}, true
}
