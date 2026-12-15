// SPDX-License-Identifier: GPL-2.0-or-later
// Rig weight heat map overlay, weight brush sampling and the brush cursor outline.
package raster

import "core:sync"
import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

// Blue at 0, red at 1, linear in the RGB bytes. NaN is treated as an unweighted point.
rig_weight_colour :: proc(weight: f32) -> u32 {
	w := weight
	if w != w do w = 0
	w = clamp(w, 0, 1)
	r := u32(math.round(w * 255))
	b := u32(math.round((1 - w) * 255))
	return (r << 16) | b
}

@(private)
rig_weight_world_point :: proc(xf: scene.Transform, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(xf.rotation, p * xf.scale) + xf.position
}

@(private)
rig_weight_world_normal :: proc(xf: scene.Transform, n: maths.Vec3) -> maths.Vec3 {
	inv_scale := maths.Vec3{
		1 / (xf.scale.x if math.abs(xf.scale.x) > 1e-9 else 1),
		1 / (xf.scale.y if math.abs(xf.scale.y) > 1e-9 else 1),
		1 / (xf.scale.z if math.abs(xf.scale.z) > 1e-9 else 1),
	}
	wn := linalg.quaternion_mul_vector3(xf.rotation, n * inv_scale)
	if maths.length(wn) <= 1e-12 do return {}
	return maths.normalize(wn)
}

@(private)
rig_weight_base_colour :: proc(weight: f32) -> maths.Vec3 {
	w := weight
	if w != w do w = 0
	w = clamp(w, 0, 1)
	return {w, 0, 1 - w}
}

@(private)
Rig_Weight_Clip_Vertex :: struct {
	world:  maths.Vec3,
	colour: maths.Vec3,
	view_z: f32,
}

@(private)
rig_weight_view_z :: proc(view: maths.Mat4, p: maths.Vec3) -> f32 {
	return linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1}).z
}

@(private)
rig_weight_fill_triangle :: proc(
	t: ^Target, depth_buf: []f32, pa0, pb0, pc0: Vec2,
	inva0, invb0, invc0: f32,
	ca0, cb0, cc0: maths.Vec3,
) {
	pa, pb, pc := pa0, pb0, pc0
	inva, invb, invc := inva0, invb0, invc0
	ca, cb, cc := ca0, cb0, cc0
	area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
	if math.abs(area) < 1e-5 do return
	if area < 0 {
		pb, pc = pc, pb
		invb, invc = invc, invb
		cb, cc = cc, cb
		area = -area
	}

	min_x := max(int(math.floor(min(pa.x, min(pb.x, pc.x)))), 0)
	max_x := min(int(math.ceil(max(pa.x, max(pb.x, pc.x)))), t.w - 1)
	min_y := max(int(math.floor(min(pa.y, min(pb.y, pc.y)))), 0)
	max_y := min(int(math.ceil(max(pa.y, max(pb.y, pc.y)))), t.h - 1)
	if min_x > max_x || min_y > max_y do return

	for y in min_y ..= max_y {
		py := f32(y) + 0.5
		for x in min_x ..= max_x {
			px := f32(x) + 0.5
			w0 := ((pb.y - pc.y) * (px - pc.x) + (pc.x - pb.x) * (py - pc.y)) / area
			w1 := ((pc.y - pa.y) * (px - pc.x) + (pa.x - pc.x) * (py - pc.y)) / area
			w2 := 1 - w0 - w1
			if w0 < 0 || w1 < 0 || w2 < 0 do continue
			inv_depth := inva * w0 + invb * w1 + invc * w2
			i := y * t.w + x
			if !(inv_depth * (1 + 0.005) >= depth_buf[i]) do continue
			// Lit linear colour is a vertex attribute: perspective-correct it by 1/depth.
			den := inv_depth
			if !(den > 0) do continue
			colour := (ca * inva * w0 + cb * invb * w1 + cc * invc * w2) / den
			t.color[i] = maths.pack_rgb(colour)
			depth_buf[i] = inv_depth
		}
	}
}

@(private)
rig_weight_raster_triangle :: proc(
	t: ^Target, depth_buf: []f32, vp, view: maths.Mat4,
	a, b, c: maths.Vec3, ca, cb, cc: maths.Vec3,
) {
	va := Rig_Weight_Clip_Vertex{a, ca, rig_weight_view_z(view, a)}
	vb := Rig_Weight_Clip_Vertex{b, cb, rig_weight_view_z(view, b)}
	vc := Rig_Weight_Clip_Vertex{c, cc, rig_weight_view_z(view, c)}
	in_a := va.view_z <= -scene.NEAR
	in_b := vb.view_z <= -scene.NEAR
	in_c := vc.view_z <= -scene.NEAR
	if !in_a && !in_b && !in_c do return

	src := [3]Rig_Weight_Clip_Vertex{va, vb, vc}
	inside := [3]bool{in_a, in_b, in_c}
	poly: [4]Rig_Weight_Clip_Vertex
	n := 0
	if in_a && in_b && in_c {
		poly[0], poly[1], poly[2] = va, vb, vc
		n = 3
	} else {
		// Sutherland-Hodgman against the single near plane; a triangle clips to at most four vertices.
		for i in 0 ..< 3 {
			ia := src[i]
			ib := src[(i + 1) % 3]
			a_in := inside[i]
			b_in := inside[(i + 1) % 3]
			if a_in && b_in {
				poly[n] = ib
				n += 1
			} else if a_in && !b_in {
				k := clamp((-scene.NEAR - ia.view_z) / (ib.view_z - ia.view_z), 0, 1)
				poly[n] = Rig_Weight_Clip_Vertex{
					world = ia.world + (ib.world - ia.world) * k,
					colour = ia.colour + (ib.colour - ia.colour) * k,
					view_z = -scene.NEAR,
				}
				n += 1
			} else if !a_in && b_in {
				k := clamp((-scene.NEAR - ia.view_z) / (ib.view_z - ia.view_z), 0, 1)
				poly[n] = Rig_Weight_Clip_Vertex{
					world = ia.world + (ib.world - ia.world) * k,
					colour = ia.colour + (ib.colour - ia.colour) * k,
					view_z = -scene.NEAR,
				}
				n += 1
				poly[n] = ib
				n += 1
			}
		}
	}
	if n < 3 do return

	screens: [4]Vec2
	invs: [4]f32
	colours: [4]maths.Vec3
	for i in 0 ..< n {
		screen, depth, ok := project(vp, poly[i].world, t.w, t.h)
		if !ok || depth <= 0 do return
		screens[i] = screen
		invs[i] = 1 / depth
		colours[i] = poly[i].colour
	}
	for i in 1 ..< n - 1 {
		rig_weight_fill_triangle(
			t, depth_buf,
			screens[0], screens[i], screens[i + 1],
			invs[0], invs[i], invs[i + 1],
			colours[0], colours[i], colours[i + 1],
		)
	}
}

// Paint the selected mesh surface with the selected bone's weights. The overlay depth-tests
// against the picture already in `target` and leaves the depth buffer untouched.
draw_rig_weights :: proc(target: ^Target, s: ^scene.Scene, node: ^scene.Node, bone: int) {
	sync.mutex_lock(&raster_draw_mutex)
	defer sync.mutex_unlock(&raster_draw_mutex)
	if target == nil || s == nil || node == nil || target.w <= 0 || target.h <= 0 do return
	if len(target.color) < target.w * target.h || len(target.depth) < target.w * target.h do return
	if node.hidden do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(s, ref.mesh)
	if mesh == nil do return
	if bone < 0 || bone >= len(mesh.bones) do return

	pts := scene.mesh_points(mesh^)
	if len(pts) == 0 do return

	xf := scene.node_world_xform(s, node)
	world := make([]maths.Vec3, len(pts), context.temp_allocator)
	weights := make([]f32, len(pts), context.temp_allocator)
	for p, i in pts {
		world[i] = rig_weight_world_point(xf, p)
		skin: scene.Mesh_Skin
		if i < len(mesh.skin) do skin = mesh.skin[i]
		weights[i] = scene.skin_weight_for_bone(skin, bone)
	}

	// Smooth points average the face normals of the smooth faces that meet there, matching
	// raster.draw's mesh tessellation; flat faces shade with the face normal.
	point_n := make([]maths.Vec3, len(pts), context.temp_allocator)
	for face in mesh.faces {
		first := int(face.first)
		count := int(face.count)
		if !face.smooth || count < 3 || first < 0 || first + count > len(mesh.corners) do continue
		fn := scene.mesh_face_direction(mesh^, pts, face)
		if maths.length(fn) <= 1e-12 do continue
		for k in 0 ..< count {
			vi := int(mesh.corners[first + k].vertex)
			if vi >= 0 && vi < len(pts) do point_n[vi] += fn
		}
	}
	for &n in point_n {
		if maths.length(n) > 1e-9 {
			n = maths.normalize(n)
		} else {
			n = {}
		}
	}

	max_tris := 0
	for f in mesh.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	if max_tris == 0 do return
	buf := make([]u32, max_tris * 3, context.temp_allocator)
	// Local depth starts from the picture's depth buffer so scene occluders still hide the
	// mesh, while the overlay itself draws near faces over far ones without changing target.depth.
	depth_buf := make([]f32, target.w * target.h, context.temp_allocator)
	copy(depth_buf, target.depth[:target.w * target.h])

	collect_point_lights(s)
	vp := viewport_matrix(s, f32(target.w) / f32(target.h))
	view := scene.camera_view(s.camera)
	for face in mesh.faces {
		first := int(face.first)
		count := int(face.count)
		if count < 3 || first < 0 || first + count > len(mesh.corners) do continue
		fn := scene.mesh_face_direction(mesh^, pts, face)
		if maths.length(fn) < 1e-9 do continue
		face_n := rig_weight_world_normal(xf, fn)
		tn := scene.mesh_face_triangles(mesh^, pts, face, buf)
		for ti in 0 ..< tn {
			corner := [3]int{int(buf[ti * 3]), int(buf[ti * 3 + 1]), int(buf[ti * 3 + 2])}
			verts: [3]int
			valid := true
			for j in 0 ..< 3 {
				if corner[j] < 0 || corner[j] >= len(mesh.corners) {
					valid = false
					break
				}
				v := int(mesh.corners[corner[j]].vertex)
				if v < 0 || v >= len(pts) {
					valid = false
					break
				}
				verts[j] = v
			}
			if !valid do continue
			colours: [3]maths.Vec3
			for j in 0 ..< 3 {
				v := verts[j]
				n := face_n
				if face.smooth {
					ln := point_n[v]
					if maths.length(ln) < 1e-9 do ln = fn
					n = rig_weight_world_normal(xf, ln)
				}
				colours[j] = shade_point(s, rig_weight_base_colour(weights[v]), n, world[v])
			}
			rig_weight_raster_triangle(
				target, depth_buf, vp, view,
				world[verts[0]], world[verts[1]], world[verts[2]],
				colours[0], colours[1], colours[2],
			)
		}
	}
}

@(private)
rig_weight_brush_put :: proc(pixels: []u32, w, h, x, y: int, colour: u32) {
	if x < 0 || y < 0 || x >= w || y >= h do return
	pixels[y * w + x] = colour
}

// Reusable per-frame cache for weight brush sampling: world points, world point normals and
// their projected screen position/depth, prepared once and queried by many brush hits.
Weight_Brush_Cache :: struct {
	ready:       bool,
	w, h:        int,
	node:        ^scene.Node,
	world:       [dynamic]maths.Vec3,
	normals:     [dynamic]maths.Vec3,
	screen:      [dynamic]Vec2,
	view_depth:  [dynamic]f32,
}

weight_brush_cache_destroy :: proc(cache: ^Weight_Brush_Cache) {
	if cache == nil do return
	delete(cache.world)
	delete(cache.normals)
	delete(cache.screen)
	delete(cache.view_depth)
	cache^ = {}
}

weight_brush_prepare :: proc(
	cache: ^Weight_Brush_Cache, s: ^scene.Scene, node: ^scene.Node, w, h: int,
) -> bool {
	if cache == nil do return false
	cache.ready = false
	if s == nil || node == nil || w <= 0 || h <= 0 do return false
	mesh := mesh_pick_mesh(s, node)
	if mesh == nil do return false
	pts := scene.mesh_points(mesh^)
	if len(pts) == 0 do return false

	count := len(pts)
	resize(&cache.world, count)
	resize(&cache.normals, count)
	resize(&cache.screen, count)
	resize(&cache.view_depth, count)
	for &n in cache.normals do n = {}

	xf := scene.node_world_xform(s, node)
	for p, i in pts do cache.world[i] = rig_weight_world_point(xf, p)

	// Per-point vertex normals from the displayed faces, in mesh space, then rotated into world.
	for face in mesh.faces {
		first := int(face.first)
		face_count := int(face.count)
		if face_count < 3 || first < 0 || first + face_count > len(mesh.corners) do continue
		fn := scene.mesh_face_direction(mesh^, pts, face)
		if maths.length(fn) <= 1e-12 do continue
		for k in 0 ..< face_count {
			vi := int(mesh.corners[first + k].vertex)
			if vi >= 0 && vi < count do cache.normals[vi] += fn
		}
	}
	for &n in cache.normals do n = rig_weight_world_normal(xf, n)

	vp := viewport_matrix(s, f32(w) / f32(h))
	for p, i in cache.world {
		screen, view_depth, ok := project(vp, p, w, h)
		if !ok {
			cache.screen[i] = {}
			cache.view_depth[i] = 0
			continue
		}
		cache.screen[i] = screen
		cache.view_depth[i] = view_depth
	}

	cache.w = w
	cache.h = h
	cache.node = node
	cache.ready = true
	return true
}

weight_brush_hits_cached :: proc(
	cache: ^Weight_Brush_Cache, s: ^scene.Scene, node: ^scene.Node,
	px, py, w, h: int, size_px, softness: f32, xray: bool,
	depth: []f32, out: ^[dynamic]scene.Weight_Hit,
) -> bool {
	if cache == nil || s == nil || node == nil || out == nil || w <= 0 || h <= 0 do return false
	radius := size_px * 0.5
	if !(radius > 0) do return false
	if !cache.ready do return false
	if cache.node != node || cache.w != w || cache.h != h {
		if !weight_brush_prepare(cache, s, node, w, h) do return false
	}

	soft := softness
	if soft != soft do soft = 0
	inner := radius * (1 - clamp(soft, 0, 1))
	limit2 := radius * radius
	center := Vec2{f32(px) + 0.5, f32(py) + 0.5}
	eye := scene.camera_eye(s.camera)

	for i in 0 ..< len(cache.world) {
		if maths.length(cache.normals[i]) <= 1e-6 do continue
		screen := cache.screen[i]
		view_depth := cache.view_depth[i]
		if !(view_depth > 0) do continue
		if screen.x < 0 || screen.x >= f32(w) || screen.y < 0 || screen.y >= f32(h) do continue
		dx := screen.x - center.x
		dy := screen.y - center.y
		d2 := dx * dx + dy * dy
		if d2 > limit2 do continue
		p := cache.world[i]
		if !xray {
			if maths.dot(cache.normals[i], eye - p) <= 0 do continue
			if len(depth) >= w * h {
				ix := int(math.floor(screen.x))
				iy := int(math.floor(screen.y))
				di := iy * w + ix
				inv_depth := 1 / view_depth
				if !(inv_depth * (1 + 0.005) >= depth[di]) do continue
			}
		}
		d := math.sqrt(d2)
		falloff := f32(1)
		if d > inner && radius > inner {
			t := clamp((radius - d) / (radius - inner), 0, 1)
			falloff = t * t * (3 - 2 * t)
		}
		append(out, scene.Weight_Hit{point = u32(i), falloff = falloff})
	}
	return len(out^) > 0
}

// Sample mesh points inside the screen-space brush disc and append their falloff weights.
// The caller clears `out` before a stroke; this procedure only appends.
weight_brush_hits :: proc(
	s: ^scene.Scene, node: ^scene.Node, px, py, w, h: int,
	size_px, softness: f32, xray: bool, depth: []f32,
	out: ^[dynamic]scene.Weight_Hit,
) -> bool {
	if s == nil || node == nil || out == nil || w <= 0 || h <= 0 do return false
	radius := size_px * 0.5
	if !(radius > 0) do return false
	cache: Weight_Brush_Cache
	defer weight_brush_cache_destroy(&cache)
	if !weight_brush_prepare(&cache, s, node, w, h) do return false
	return weight_brush_hits_cached(&cache, s, node, px, py, w, h, size_px, softness, xray, depth, out)
}

// One-pixel hollow circle on the screen copy; radius <= 0 marks the single centre pixel.
draw_brush_mark :: proc(pixels: []u32, w, h, cx, cy, radius: int, colour: u32) {
	if w <= 0 || h <= 0 || len(pixels) < w * h do return
	col := colour & 0x00ffffff
	if radius <= 0 {
		rig_weight_brush_put(pixels, w, h, cx, cy, col)
		return
	}
	x := radius
	y := 0
	err := 1 - radius
	for x >= y {
		rig_weight_brush_put(pixels, w, h, cx + x, cy + y, col)
		rig_weight_brush_put(pixels, w, h, cx + y, cy + x, col)
		rig_weight_brush_put(pixels, w, h, cx - y, cy + x, col)
		rig_weight_brush_put(pixels, w, h, cx - x, cy + y, col)
		rig_weight_brush_put(pixels, w, h, cx - x, cy - y, col)
		rig_weight_brush_put(pixels, w, h, cx - y, cy - x, col)
		rig_weight_brush_put(pixels, w, h, cx + y, cy - x, col)
		rig_weight_brush_put(pixels, w, h, cx + x, cy - y, col)
		y += 1
		if err < 0 {
			err += 2 * y + 1
		} else {
			x -= 1
			err += 2 * (y - x) + 1
		}
	}
}
