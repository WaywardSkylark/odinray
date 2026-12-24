// SPDX-License-Identifier: GPL-2.0-or-later
// What metal mirrors in the working view. The raytracer lights metal only by what it reflects, so in a
// dark room it is dark. Here the surroundings of each metal thing are looked at once, coarsely, from
// its middle, lit about as the raytracer lights them, and kept until the scene changes.
package raster

import "core:math"
import "src:maths"
import "src:scene"
import "src:texture"

@(private) METAL_SIDE :: 4                                 // looks along each side of a cube's six faces
@(private) METAL_LOOKS :: 6 * METAL_SIDE * METAL_SIDE
@(private) METAL_THINGS :: 16
@(private) METAL_TESTS :: 20_000_000   // shortcut: past this many triangle tests (or METAL_THINGS) more metal things share the nearest one's surroundings; a tree over the triangles would give each its own
@(private) METAL_SKY :: f32(0.22)      // the raytracer's SKY_GAIN: the sky's light on matte surfaces

@(private)
Metal_Light :: struct {
	node: u32,
	at:   maths.Vec3,
	all:  maths.Vec3,                  // the mean of light
	light: [METAL_LOOKS]maths.Vec3,
}

@(private = "file")
Metal_Tri :: struct { a, b, c: maths.Vec3, tri: int, node: u32 }

@(private = "file")
Metal_Job :: struct {
	s:      ^scene.Scene,
	lights: Point_Lights,
	image:  ^texture.Texture,
	tris:   []World_Tri,
	solid:  []Metal_Tri,
	out:    []Metal_Light,
}

material_is_metal :: proc(m: ^scene.Material) -> bool { return m.metal > 0 || m.graph.out[.Metal] > 0 }

@(private)
node_is_metal :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	_, is_shape := n.kind.(scene.Shape)
	i := int(n.material)
	return is_shape && !n.hidden && i >= 0 && i < len(s.materials) && material_is_metal(&s.materials[i])
}

@(private = "file")
look_dir :: proc(k: int) -> maths.Vec3 {
	face, row, col := k / (METAL_SIDE * METAL_SIDE), k / METAL_SIDE % METAL_SIDE, k % METAL_SIDE
	d: maths.Vec3
	axis := face / 2
	d[axis] = 1 if face % 2 == 0 else -1
	d[(axis + 1) % 3] = (f32(col) + 0.5) * 2 / METAL_SIDE - 1
	d[(axis + 2) % 3] = (f32(row) + 0.5) * 2 / METAL_SIDE - 1
	return maths.normalize(d)
}

// The light from direction d, between the four nearest looks of the face it goes through.
@(private = "file")
look_up :: proc(l: ^Metal_Light, d: maths.Vec3) -> maths.Vec3 {
	axis := 0
	for k in 1 ..< 3 do if abs(d[k]) > abs(d[axis]) do axis = k
	far := max(abs(d[axis]), 1e-9)
	first := (axis * 2 + (0 if d[axis] >= 0 else 1)) * METAL_SIDE * METAL_SIDE
	x := clamp((d[(axis + 1) % 3] / far + 1) * METAL_SIDE / 2 - 0.5, 0, METAL_SIDE - 1)
	y := clamp((d[(axis + 2) % 3] / far + 1) * METAL_SIDE / 2 - 0.5, 0, METAL_SIDE - 1)
	x0, y0 := min(int(x), METAL_SIDE - 2), min(int(y), METAL_SIDE - 2)
	fx, fy := x - f32(x0), y - f32(y0)
	i := first + y0 * METAL_SIDE + x0
	return (l.light[i] * (1 - fx) + l.light[i + 1] * fx) * (1 - fy) +
		(l.light[i + METAL_SIDE] * (1 - fx) + l.light[i + METAL_SIDE + 1] * fx) * fy
}

// What a metal surface at `point` mirrors to the eye, before its own colour.
@(private)
metal_mirrors :: proc(s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal, point: maths.Vec3, roughness: f32) -> maths.Vec3 {
	toward := maths.normalize(point - scene.camera_eye(s.camera))
	facing := normal if maths.dot(normal, toward) <= 0 else -normal
	d := toward - facing * (2 * maths.dot(facing, toward))
	best: ^Metal_Light
	for &l in lights.metal {
		if l.node == u32(n.id) { best = &l; break }
		if best == nil || maths.length(l.at - point) < maths.length(best.at - point) do best = &l
	}
	if best == nil do return scene.sky_color(s.sky, d)
	blur := clamp(roughness * roughness * 0.6, 0, 1)   // a dull metal mirrors a wide part of what is around it
	return look_up(best, d) * (1 - blur) + best.all * blur
}

@(private = "file")
metal_sky :: proc(j: ^Metal_Job, d: maths.Vec3) -> maths.Vec3 {
	if j.image == nil do return scene.sky_color(j.s.sky, d)
	c := texture.sample(j.image, scene.sky_image_uv(j.s.sky, d))
	return {c[0], c[1], c[2]}
}

@(private = "file")
metal_look :: proc(j: ^Metal_Job, l: ^Metal_Light, d: maths.Vec3) -> maths.Vec3 {
	near, at, bu, bv := f32(1e30), -1, f32(0), f32(0)
	for &q in j.solid {
		if q.node == l.node do continue
		t, u, v, hit := ray_triangle(l.at, d, q.a, q.b, q.c)
		if !hit || t >= near do continue
		near, at, bu, bv = t, q.tri, u, v
	}
	if at < 0 do return metal_sky(j, d)
	tri := &j.tris[at]
	n := scene.find_node(j.s, scene.Node_ID(tri.node))
	if n == nil do return {}
	point := l.at + d * near
	normal := tri.normal if maths.dot(tri.normal, d) < 0 else -tri.normal
	base := maths.Vec3{0.8, 0.8, 0.8}
	if i := int(n.material); i >= 0 && i < len(j.s.materials) {
		m := &j.s.materials[i]
		if maths.length(m.emission) > 1e-6 do return m.emission
		placed := n^
		placed.xform = scene.node_world_xform(j.s, n)
		local := world_to_local(&placed, point)
		base = scene.material_surface(m, local, normal).color if m.graph.count > 0 else pattern_color(m.color, m.pattern, local, normal)
	}
	if tri.tex != nil && len(tri.tex.linear) >= tri.tex.pw * tri.tex.ph {
		base *= fast_texture_sample(tri.tex, tri.uv0 * (1 - bu - bv) + tri.uv1 * bu + tri.uv2 * bv)
	}
	lit := metal_sky(j, maths.normalize(normal + maths.Vec3{0, 0.4, 0})) * METAL_SKY
	if len(j.s.lights) > 0 {
		sun := j.s.lights[0]
		if facing := maths.dot(normal, sun.dir); facing > 0 {
			from, shaded := point + normal * max(near * 1e-3, 1e-3), false
			for &q in j.solid {
				if _, _, _, hit := ray_triangle(from, sun.dir, q.a, q.b, q.c); hit { shaded = true; break }
			}
			if !shaded do lit += sun.color * facing
		}
	}
	for i in 0 ..< j.lights.count do lit += j.lights.items[i].color * point_light_at(j.lights.items[i], point, normal)
	return base * lit
}

@(private = "file")
metal_gather :: proc(t: ^Target, s: ^scene.Scene, count: int) {
	clear(&t.metal)
	solid := make([dynamic]Metal_Tri, 0, count)
	defer delete(solid)
	reference := false
	for &q, i in t.tris[:count] {
		if i == 0 || t.tris[i - 1].node != q.node {
			n := scene.find_node(s, scene.Node_ID(q.node))
			reference = n != nil && n.reference
		}
		if reference || q.ghost || q.transmissive do continue
		append(&solid, Metal_Tri{q.a, q.b, q.c, i, q.node})
	}
	most := clamp(METAL_TESTS / (METAL_LOOKS * 2 * max(len(solid), 1)), 1, METAL_THINGS)
	for i := 0; i < count && len(t.metal) < most; {
		id := t.tris[i].node
		low, high := t.tris[i].a, t.tris[i].a
		for ; i < count && t.tris[i].node == id; i += 1 {
			for p in ([3]maths.Vec3{t.tris[i].a, t.tris[i].b, t.tris[i].c}) do for k in 0 ..< 3 {
				low[k], high[k] = min(low[k], p[k]), max(high[k], p[k])
			}
		}
		if n := scene.find_node(s, scene.Node_ID(id)); n != nil && node_is_metal(s, n) do append(&t.metal, Metal_Light{node = id, at = (low + high) / 2})
	}
	job := Metal_Job{s = s, lights = t.point_lights, tris = t.tris[:count], solid = solid[:], out = t.metal[:]}
	if s.sky.image != "" do if tex, ok, _ := texture.texture_load(s.sky.image); ok do job.image = tex
	parallel(len(t.metal) * METAL_LOOKS, &job, proc(data: rawptr, i: int) {
		j := cast(^Metal_Job)data
		l := &j.out[i / METAL_LOOKS]
		l.light[i % METAL_LOOKS] = metal_look(j, l, look_dir(i % METAL_LOOKS))
	}, alone = len(t.metal) * len(solid) < 2000)
	for &l in t.metal {
		for c in l.light do l.all += c
		l.all /= METAL_LOOKS
	}
}

// Looks around again when the scene has changed, and colours the metal things anew when that or the
// camera did: what they mirror goes by the eye.
@(private)
metal_update :: proc(t: ^Target, s: ^scene.Scene, sig: u64, count: int) {
	if !scene_has_metal(s) {
		t.metal_late = false   // or the window would draw again for ever
		return
	}
	around := hstr(sig, s.sky.image)
	around = hf32(around, s.sky.image_scale)
	t.metal_late = t.metal_hold && len(t.metal) > 0 && t.metal_sig != around
	if !t.metal_late && (len(t.metal) == 0 || t.metal_sig != around) {
		metal_gather(t, s, count)
		t.metal_sig, t.metal_eye = around, math.F32_MAX
	}
	t.point_lights.metal = t.metal[:]
	eye := scene.camera_eye(s.camera)
	if len(t.metal) == 0 || t.metal_eye == eye do return
	t.metal_eye = eye
	tops := make(map[scene.Node_ID]bool, context.temp_allocator)
	for &n in s.nodes do if node_is_metal(s, &n) do tops[top_node(s, &n)] = true
	k := 0
	for ni in 0 ..< len(s.nodes) {
		if s.nodes[ni].parent != 0 do continue
		if k >= len(t.things) do return
		th := &t.things[k]
		k += 1
		if th.node in tops do thing_colour(t, s, ni, th, t.point_lights)
	}
}

@(private = "file")
top_node :: proc(s: ^scene.Scene, n: ^scene.Node) -> scene.Node_ID {
	n := n
	for _ in 0 ..< len(s.nodes) {
		up := scene.find_node(s, n.parent) if n.parent != 0 else nil
		if up == nil do break
		n = up
	}
	return n.id
}
