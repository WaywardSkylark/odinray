// SPDX-License-Identifier: GPL-2.0-or-later
// Turning a scene into a Quake 1 .map: brushes, seal, lights and player starts.
package levelio

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"
import "src:maths"
import "src:scene"

// One odinray unit is 32 Quake units; odinray is Y-up and Quake is Z-up.
Q1_SCALE :: f32(32)
Q1_SEAL_MARGIN :: f32(32)       // Quake units between the scene and the seal's inner faces
Q1_SEAL_THICKNESS :: f32(32)    // Quake units of sky brush around the seal
Q1_TERRAIN_MAX_CELLS :: 8       // at most 8 x 8 cells per terrain (128 prisms)
Q1_TERRAIN_BASE :: f32(-1)      // odinray units below the terrain's zero height
// Original Quake BSP29 engine limits: 4096 brushes, 32767 planes/nodes/clipnodes,
// 8192 leafs, 4096 texinfo, 65535 faces/verts/marksurfaces, 256000 edges, 1 MiB lightdata.
Q1_MAX_BRUSHES :: 4096
Q1_MAX_FACES :: 65535
Q1_MAX_VERTS :: 65535
Q1_MAX_LEAFS :: 8192
Q1_MAX_TEXINFO :: 4096
Q1_MAX_LIGHTING :: 1024 * 1024

// Quake is Z-up and odinray Y-up: a Quake point (x, y, z) is odinray (x, z, -y),
// so odinray -> Quake is (x, -z, y), multiplied by 32 here.
to_quake :: proc(p: scene.Vec3) -> scene.Vec3 {
	return {p.x * Q1_SCALE, -p.z * Q1_SCALE, p.y * Q1_SCALE}
}

to_quake_dir :: proc(d: scene.Vec3) -> scene.Vec3 {
	return {d.x, -d.z, d.y}
}

from_quake :: proc(p: scene.Vec3) -> scene.Vec3 {
	return {p.x / Q1_SCALE, p.z / Q1_SCALE, -p.y / Q1_SCALE}
}

Skipped_Counts :: struct {
	spheres, tori, booleans, meshes, planes: int,
}

Map_Result :: struct {
	text:            string,
	skipped:         Skipped_Counts,
	skipped_message: string,
	brushes:         int,
	terrain_prisms:  int,
	seal_brushes:    int,
	player_starts:   int,
	lights:          int,
}

Map_Brush :: struct {
	faces:    [20]Map_Face,
	face_count: int,
	material: int,   // material number, or -1 for the seal's sky texture
}

Map_Face :: struct {
	normal: scene.Vec3,
	point:  scene.Vec3,
}

Q1_Light :: struct {
	origin:     scene.Vec3,
	color:      scene.Vec3,
	brightness: f32,
}

Q1_Player :: struct {
	origin: scene.Vec3,
	angle:  f32,
}

Map_Builder :: struct {
	s:              ^scene.Scene,
	brushes:        [dynamic]Map_Brush,
	lights:         [dynamic]Q1_Light,
	players:        [dynamic]Q1_Player,
	skipped:        Skipped_Counts,
	terrain_prisms: int,
	seal_brushes:   int,
	have_bounds:    bool,
	have_geometry:  bool,
	lo, hi:         scene.Vec3,   // Quake units of the exported geometry
}

@(private)
xf_point :: proc(xf: scene.Transform, local: scene.Vec3) -> scene.Vec3 {
	return xf.position + linalg.quaternion_mul_vector3(xf.rotation, local * xf.scale)
}

@(private)
node_hidden :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	if n.hidden do return true
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := scene.find_node(s, cur)
		if p == nil do break
		if p.hidden do return true
		cur = p.parent
	}
	return false
}

@(private)
under_boolean :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := scene.find_node(s, cur)
		if p == nil do break
		if _, is_op := p.kind.(scene.CSG_Op); is_op do return true
		cur = p.parent
	}
	return false
}

@(private)
include_point :: proc(b: ^Map_Builder, p: scene.Vec3) {
	if !b.have_bounds {
		b.lo, b.hi, b.have_bounds = p, p, true
		return
	}
	b.lo = {min(b.lo.x, p.x), min(b.lo.y, p.y), min(b.lo.z, p.z)}
	b.hi = {max(b.hi.x, p.x), max(b.hi.y, p.y), max(b.hi.z, p.z)}
}

// Add a convex polygon face. n is the Newell normal of the polygon; it is turned away from the
// brush's centroid so any winding (and mirrored scales) still give outward planes.
@(private)
add_face :: proc(b: ^Map_Builder, brush: ^Map_Brush, pts: []scene.Vec3, centroid: scene.Vec3) {
	if len(pts) < 3 do return
	n: scene.Vec3
	fc: scene.Vec3
	for p in pts {
		include_point(b, p)
		fc += p
	}
	fc /= f32(len(pts))
	for i in 0 ..< len(pts) {
		a := pts[i]
		c := pts[(i + 1) % len(pts)]
		n.x += (a.y - c.y) * (a.z + c.z)
		n.y += (a.z - c.z) * (a.x + c.x)
		n.z += (a.x - c.x) * (a.y + c.y)
	}
	if maths.dot(n, fc - centroid) < 0 do n = -n
	l := maths.length(n)
	if l < 1e-9 do return
	n /= l
	if brush.face_count >= len(brush.faces) do return
	brush.faces[brush.face_count] = Map_Face{normal = n, point = fc}
	brush.face_count += 1
	b.have_geometry = true
}

@(private)
add_box :: proc(b: ^Map_Builder, xf: scene.Transform, size: scene.Vec3, material: int) {
	h := size * 0.5
	local := [8]scene.Vec3{
		{-h.x, -h.y, -h.z}, { h.x, -h.y, -h.z}, { h.x,  h.y, -h.z}, {-h.x,  h.y, -h.z},
		{-h.x, -h.y,  h.z}, { h.x, -h.y,  h.z}, { h.x,  h.y,  h.z}, {-h.x,  h.y,  h.z},
	}
	q: [8]scene.Vec3
	centroid: scene.Vec3
	for c, i in local {
		q[i] = to_quake(xf_point(xf, c))
		centroid += q[i]
	}
	centroid /= 8
	faces := [6][4]int{
		{0, 1, 2, 3}, {4, 5, 6, 7},
		{0, 1, 5, 4}, {3, 2, 6, 7},
		{0, 4, 7, 3}, {1, 2, 6, 5},
	}
	brush: Map_Brush
	brush.material = material
	for f in faces {
		pts: [4]scene.Vec3
		for k in 0 ..< 4 do pts[k] = q[f[k]]
		add_face(b, &brush, pts[:], centroid)
	}
	if brush.face_count > 0 do append(&b.brushes, brush)
}

@(private)
add_cylinder :: proc(b: ^Map_Builder, xf: scene.Transform, radius, height: f32, material: int) {
	SEGS :: 16
	bottom, top: [SEGS]scene.Vec3
	centroid: scene.Vec3
	for i in 0 ..< SEGS {
		a := math.PI * 2 * f32(i) / f32(SEGS)
		lb := scene.Vec3{radius * math.cos(a), -height * 0.5, radius * math.sin(a)}
		lt := scene.Vec3{radius * math.cos(a),  height * 0.5, radius * math.sin(a)}
		bottom[i] = to_quake(xf_point(xf, lb))
		top[i] = to_quake(xf_point(xf, lt))
		centroid += bottom[i] + top[i]
	}
	centroid /= f32(SEGS * 2)
	brush: Map_Brush
	brush.material = material
	for i in 0 ..< SEGS {
		j := (i + 1) % SEGS
		pts := [4]scene.Vec3{bottom[i], bottom[j], top[j], top[i]}
		add_face(b, &brush, pts[:], centroid)
	}
	add_face(b, &brush, bottom[:], centroid)
	add_face(b, &brush, top[:], centroid)
	if brush.face_count > 0 do append(&b.brushes, brush)
}

@(private)
add_cone :: proc(b: ^Map_Builder, xf: scene.Transform, radius, height: f32, material: int) {
	SEGS :: 16
	base: [SEGS]scene.Vec3
	centroid: scene.Vec3
	for i in 0 ..< SEGS {
		a := math.PI * 2 * f32(i) / f32(SEGS)
		local := scene.Vec3{radius * math.cos(a), -height * 0.5, radius * math.sin(a)}
		base[i] = to_quake(xf_point(xf, local))
		centroid += base[i]
	}
	apex := to_quake(xf_point(xf, {0, height * 0.5, 0}))
	centroid = (centroid + apex) / f32(SEGS + 1)
	brush: Map_Brush
	brush.material = material
	for i in 0 ..< SEGS {
		j := (i + 1) % SEGS
		pts := [3]scene.Vec3{base[i], base[j], apex}
		add_face(b, &brush, pts[:], centroid)
	}
	add_face(b, &brush, base[:], centroid)
	if brush.face_count > 0 do append(&b.brushes, brush)
}

@(private)
add_prism :: proc(b: ^Map_Builder, top_arg, bottom_arg: [3]scene.Vec3, material: int) {
	top := top_arg
	bottom := bottom_arg
	centroid: scene.Vec3
	for p in top do centroid += p
	for p in bottom do centroid += p
	centroid /= 6
	brush: Map_Brush
	brush.material = material
	add_face(b, &brush, top[:], centroid)
	add_face(b, &brush, bottom[:], centroid)
	for i in 0 ..< 3 {
		j := (i + 1) % 3
		pts := [4]scene.Vec3{top[i], top[j], bottom[j], bottom[i]}
		add_face(b, &brush, pts[:], centroid)
	}
	if brush.face_count > 0 do append(&b.brushes, brush)
}

// Only the top surface is raytraced, so the solid terrain is a slab of triangular prisms
// down to a fixed base.  A 129 x 129 grid is sampled in at most 8 x 8 cells (stride 16)
// so the BSP stays well under the Quake BSP29 limits.
@(private)
add_terrain :: proc(b: ^Map_Builder, xf: scene.Transform, sh: scene.Heightfield, material: int) {
	resx, resz := sh.res[0], sh.res[1]
	if resx < 2 || resz < 2 || len(sh.samples) < resx * resz do return
	stride_x := (resx - 2 + Q1_TERRAIN_MAX_CELLS) / Q1_TERRAIN_MAX_CELLS
	stride_z := (resz - 2 + Q1_TERRAIN_MAX_CELLS) / Q1_TERRAIN_MAX_CELLS
	if stride_x < 1 do stride_x = 1
	if stride_z < 1 do stride_z = 1
	nx := (resx - 1 + stride_x - 1) / stride_x
	nz := (resz - 1 + stride_z - 1) / stride_z
	for j in 0 ..< nz {
		iz0 := j * stride_z
		iz1 := min(iz0 + stride_z, resz - 1)
		for i in 0 ..< nx {
			ix0 := i * stride_x
			ix1 := min(ix0 + stride_x, resx - 1)
			if ix1 <= ix0 || iz1 <= iz0 do continue
			h00 := sh.samples[iz0 * resx + ix0] * sh.size.y
			h10 := sh.samples[iz0 * resx + ix1] * sh.size.y
			h01 := sh.samples[iz1 * resx + ix0] * sh.size.y
			h11 := sh.samples[iz1 * resx + ix1] * sh.size.y
			x0 := (f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x
			x1 := (f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x
			z0 := (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z
			z1 := (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z
			q00 := to_quake(xf_point(xf, {x0, h00, z0}))
			q10 := to_quake(xf_point(xf, {x1, h10, z0}))
			q01 := to_quake(xf_point(xf, {x0, h01, z1}))
			q11 := to_quake(xf_point(xf, {x1, h11, z1}))
			b00 := to_quake(xf_point(xf, {x0, Q1_TERRAIN_BASE, z0}))
			b10 := to_quake(xf_point(xf, {x1, Q1_TERRAIN_BASE, z0}))
			b01 := to_quake(xf_point(xf, {x0, Q1_TERRAIN_BASE, z1}))
			b11 := to_quake(xf_point(xf, {x1, Q1_TERRAIN_BASE, z1}))
			add_prism(b, {q00, q10, q11}, {b00, b10, b11}, material)
			add_prism(b, {q00, q11, q01}, {b00, b11, b01}, material)
			b.terrain_prisms += 2
		}
	}
}

@(private)
add_axis_box_q :: proc(b: ^Map_Builder, lo, hi: scene.Vec3, material: int) {
	brush: Map_Brush
	brush.material = material
	centroid := (lo + hi) * 0.5
	faces := [6][4]scene.Vec3{
		{{hi.x, lo.y, lo.z}, {hi.x, hi.y, lo.z}, {hi.x, hi.y, hi.z}, {hi.x, lo.y, hi.z}},
		{{lo.x, lo.y, lo.z}, {lo.x, lo.y, hi.z}, {lo.x, hi.y, hi.z}, {lo.x, hi.y, lo.z}},
		{{lo.x, hi.y, lo.z}, {lo.x, hi.y, hi.z}, {hi.x, hi.y, hi.z}, {hi.x, hi.y, lo.z}},
		{{lo.x, lo.y, lo.z}, {hi.x, lo.y, lo.z}, {hi.x, lo.y, hi.z}, {lo.x, lo.y, hi.z}},
		{{lo.x, lo.y, hi.z}, {hi.x, lo.y, hi.z}, {hi.x, hi.y, hi.z}, {lo.x, hi.y, hi.z}},
		{{lo.x, lo.y, lo.z}, {lo.x, hi.y, lo.z}, {hi.x, hi.y, lo.z}, {hi.x, lo.y, lo.z}},
	}
	for &f in faces do add_face(b, &brush, f[:], centroid)
	if brush.face_count > 0 do append(&b.brushes, brush)
}

@(private)
add_seal :: proc(b: ^Map_Builder, s: ^scene.Scene) {
	lo, hi := b.lo, b.hi
	have := b.have_bounds
	if !have {
		for p in b.players {
			if !have { lo, hi, have = p.origin, p.origin, true } else {
				lo = {min(lo.x, p.origin.x), min(lo.y, p.origin.y), min(lo.z, p.origin.z)}
				hi = {max(hi.x, p.origin.x), max(hi.y, p.origin.y), max(hi.z, p.origin.z)}
			}
		}
		for l in b.lights {
			if !have { lo, hi, have = l.origin, l.origin, true } else {
				lo = {min(lo.x, l.origin.x), min(lo.y, l.origin.y), min(lo.z, l.origin.z)}
				hi = {max(hi.x, l.origin.x), max(hi.y, l.origin.y), max(hi.z, l.origin.z)}
			}
		}
	}
	ilo, ihi: scene.Vec3
	if have {
		ilo = lo - {Q1_SEAL_MARGIN, Q1_SEAL_MARGIN, Q1_SEAL_MARGIN}
		ihi = hi + {Q1_SEAL_MARGIN, Q1_SEAL_MARGIN, Q1_SEAL_MARGIN}
		if !b.have_geometry {
			// A marker or light alone still gets a room a player can stand in.
			c := (ilo + ihi) * 0.5
			if ihi.x - ilo.x < 256 { ilo.x, ihi.x = c.x - 128, c.x + 128 }
			if ihi.y - ilo.y < 256 { ilo.y, ihi.y = c.y - 128, c.y + 128 }
			if ihi.z - ilo.z < 192 { ihi.z = ilo.z + 192 }
		}
	} else {
		// Empty scene: a room around the camera target.
		c := to_quake(s.camera.target)
		ilo = {c.x - 256, c.y - 256, c.z - 32}
		ihi = {c.x + 256, c.y + 256, c.z + 256}
	}
	t := Q1_SEAL_THICKNESS
	olo := ilo - {t, t, t}
	ohi := ihi + {t, t, t}
	add_axis_box_q(b, {olo.x, olo.y, olo.z}, {ohi.x, ohi.y, ilo.z}, -1)
	add_axis_box_q(b, {olo.x, olo.y, ihi.z}, {ohi.x, ohi.y, ohi.z}, -1)
	add_axis_box_q(b, {olo.x, olo.y, ilo.z}, {ilo.x, ohi.y, ihi.z}, -1)
	add_axis_box_q(b, {ihi.x, olo.y, ilo.z}, {ohi.x, ohi.y, ihi.z}, -1)
	add_axis_box_q(b, {ilo.x, olo.y, ilo.z}, {ihi.x, ilo.y, ihi.z}, -1)
	add_axis_box_q(b, {ilo.x, ihi.y, ilo.z}, {ihi.x, ohi.y, ihi.z}, -1)
	b.seal_brushes = 6
}

@(private)
player_facing :: proc(xf: scene.Transform) -> f32 {
	fwd := linalg.quaternion_mul_vector3(xf.rotation, scene.Vec3{1, 0, 0})
	q := to_quake_dir(fwd)
	if math.hypot(q.x, q.y) < 1e-5 do return 0
	a := math.to_degrees(math.atan2(q.y, q.x))
	if a < 0 do a += 360
	if a >= 360 do a -= 360
	return a
}

@(private)
camera_facing :: proc(s: ^scene.Scene) -> f32 {
	d := s.camera.target - scene.camera_eye(s.camera)
	q := to_quake_dir(d)
	if math.hypot(q.x, q.y) < 1e-5 do return 0
	a := math.to_degrees(math.atan2(q.y, q.x))
	if a < 0 do a += 360
	if a >= 360 do a -= 360
	return a
}

@(private)
collect_emission :: proc(b: ^Map_Builder, n: ^scene.Node, xf: scene.Transform) {
	s := b.s
	mi := int(n.material)
	if mi < 0 || mi >= len(s.materials) do return
	em := s.materials[mi].emission
	mx := max(em.x, max(em.y, em.z))
	if mx <= 1e-5 do return
	append(&b.lights, Q1_Light{
		origin = to_quake(xf.position),
		color = em,
		brightness = clamp(mx * 300, 50, 1000),
	})
}

@(private)
skipped_message :: proc(sk: Skipped_Counts) -> string {
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	add :: proc(parts: ^[dynamic]string, n: int, name: string) {
		if n <= 0 do return
		append(parts, fmt.tprintf("%d %s", n, name))
	}
	add(&parts, sk.spheres, "sphere")
	add(&parts, sk.tori, "torus")
	add(&parts, sk.booleans, "boolean")
	add(&parts, sk.meshes, "mesh")
	add(&parts, sk.planes, "plane")
	if len(parts) == 0 do return ""
	b := strings.builder_make(context.allocator)
	strings.write_string(&b, "skipped: ")
	for p, i in parts {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, p)
	}
	return strings.to_string(b)
}

build_map :: proc(s: ^scene.Scene, wad_name: string) -> Map_Result {
	b := Map_Builder{s = s}
	b.brushes.allocator = context.allocator
	b.lights.allocator = context.allocator
	b.players.allocator = context.allocator
	for &n in s.nodes {
		if node_hidden(s, &n) do continue
		if _, is_op := n.kind.(scene.CSG_Op); is_op {
			if !under_boolean(s, &n) do b.skipped.booleans += 1
			continue
		}
		if under_boolean(s, &n) do continue
		xf := scene.node_world_xform(s, &n)
		kind := n.kind
		switch k in kind {
		case scene.Shape:
			collect_emission(&b, &n, xf)
			mi := int(n.material)
			if mi < 0 || mi >= len(s.materials) do mi = 0
			switch sh in k {
			case scene.Box:
				add_box(&b, xf, sh.size, mi)
			case scene.Cylinder:
				add_cylinder(&b, xf, sh.radius, sh.height, mi)
			case scene.Cone:
				add_cone(&b, xf, sh.radius, sh.height, mi)
			case scene.Heightfield:
				add_terrain(&b, xf, sh, mi)
			case scene.Sphere:
				b.skipped.spheres += 1
			case scene.Torus:
				b.skipped.tori += 1
			case scene.Mesh_Ref:
				b.skipped.meshes += 1
			case scene.Plane:
				b.skipped.planes += 1
			}
		case scene.Player_Start:
			append(&b.players, Q1_Player{origin = to_quake(xf.position), angle = player_facing(xf)})
		case scene.Group:
		case scene.CSG_Op:
		}
	}
	if len(b.players) == 0 {
		append(&b.players, Q1_Player{
			origin = to_quake(s.camera.target),
			angle = camera_facing(s),
		})
	}
	// Include lights and player starts in the seal's bounds even when there is no brush geometry.
	for l in b.lights do include_point(&b, l.origin)
	for p in b.players do include_point(&b, p.origin)
	// For the seal, content bounds must include markers/entities even if only they exist.
	add_seal(&b, s)

	text := write_map(&b, wad_name)
	res := Map_Result{
		text = text,
		skipped = b.skipped,
		skipped_message = skipped_message(b.skipped),
		brushes = len(b.brushes),
		terrain_prisms = b.terrain_prisms,
		seal_brushes = b.seal_brushes,
		player_starts = len(b.players),
		lights = len(b.lights),
	}
	delete(b.brushes)
	delete(b.lights)
	delete(b.players)
	return res
}

@(private)
wfloat :: proc(b: ^strings.Builder, v: f32) {
	buf: [64]byte
	val := v
	if val == 0 do val = 0
	r, ok := strconv.write_float(buf[:], f64(val), 'g', -1, 32, nil)
	strings.write_string(b, r if ok else "0")
}

@(private)
wvec3 :: proc(b: ^strings.Builder, v: scene.Vec3) {
	wfloat(b, v.x)
	strings.write_byte(b, ' ')
	wfloat(b, v.y)
	strings.write_byte(b, ' ')
	wfloat(b, v.z)
}

@(private)
wpoint :: proc(b: ^strings.Builder, p: scene.Vec3) {
	strings.write_string(b, "( ")
	wvec3(b, p)
	strings.write_string(b, " )")
}

@(private)
write_texture_name :: proc(b: ^strings.Builder, material: int) {
	if material < 0 {
		strings.write_string(b, "sky")
	} else {
		strings.write_string(b, "mat")
		fmt.sbprintf(b, "%d", material)
	}
}

@(private)
write_brush :: proc(b: ^strings.Builder, brush: Map_Brush) {
	strings.write_string(b, "{\n")
	for i in 0 ..< brush.face_count {
		f := brush.faces[i]
		n := f.normal
		u: scene.Vec3
		if abs(n.z) < 0.9 {
			u = maths.cross(n, scene.Vec3{0, 0, 1})
		} else {
			u = maths.cross(n, scene.Vec3{1, 0, 0})
		}
		ul := maths.length(u)
		if ul < 1e-9 do continue
		u /= ul
		v := maths.cross(u, n)
		p1 := f.point
		p2 := p1 + u * 32
		p3 := p1 + v * 32
		wpoint(b, p1)
		strings.write_byte(b, ' ')
		wpoint(b, p2)
		strings.write_byte(b, ' ')
		wpoint(b, p3)
		strings.write_byte(b, ' ')
		write_texture_name(b, brush.material)
		strings.write_string(b, " 0 0 0 1 1\n")
	}
	strings.write_string(b, "}\n")
}

@(private)
write_entities :: proc(b: ^strings.Builder, bld: ^Map_Builder, wad_name: string) {
	s := bld.s
	strings.write_string(b, "{\n")
	strings.write_string(b, "\"classname\" \"worldspawn\"\n")
	strings.write_string(b, "\"wad\" \"")
	for ci in 0 ..< len(wad_name) {
		c := wad_name[ci]
		if c == '"' || c == '\\' do strings.write_byte(b, '\\')
		strings.write_byte(b, c)
	}
	strings.write_string(b, "\"\n")
	if len(s.lights) > 0 {
		l := s.lights[0]
		mx := max(l.color.x, max(l.color.y, l.color.z))
		dl := maths.length(l.dir)
		if mx > 0 && dl > 1e-9 {
			dir := l.dir / dl
			t := -to_quake_dir(dir)
			tx, ty := t.x, t.y
			if abs(tx) < 1e-9 do tx = 0
			if abs(ty) < 1e-9 do ty = 0
			yaw := f32(0)
			if math.hypot(tx, ty) >= 1e-9 do yaw = math.to_degrees(math.atan2(ty, tx))
			pitch := math.to_degrees(math.asin(clamp(t.z, -1, 1)))
			if yaw < 0 do yaw += 360
			if yaw >= 360 do yaw -= 360
			strings.write_string(b, "\"_sunlight\" \"200\"\n")
			strings.write_string(b, "\"_sunlight_mangle\" \"")
			wfloat(b, yaw)
			strings.write_byte(b, ' ')
			wfloat(b, pitch)
			strings.write_string(b, " 0\"\n")
			strings.write_string(b, "\"_sunlight_color\" \"")
			fmt.sbprintf(b, "%d %d %d", int(clamp(l.color.x, 0, 1) * 255 + 0.5), int(clamp(l.color.y, 0, 1) * 255 + 0.5), int(clamp(l.color.z, 0, 1) * 255 + 0.5))
			strings.write_string(b, "\"\n")
		}
	}
	for brush in bld.brushes do write_brush(b, brush)
	strings.write_string(b, "}\n")
	for p in bld.players {
		strings.write_string(b, "{\n\"classname\" \"info_player_start\"\n\"origin\" \"")
		wvec3(b, p.origin)
		strings.write_string(b, "\"\n\"angle\" \"")
		wfloat(b, p.angle)
		strings.write_string(b, "\"\n}\n")
	}
	for l in bld.lights {
		mx := max(l.color.x, max(l.color.y, l.color.z))
		if mx <= 0 do continue
		strings.write_string(b, "{\n\"classname\" \"light\"\n\"origin\" \"")
		wvec3(b, l.origin)
		strings.write_string(b, "\"\n\"light\" \"")
		wfloat(b, l.brightness)
		strings.write_string(b, "\"\n\"_color\" \"")
		fmt.sbprintf(b, "%d %d %d", int(clamp(l.color.x / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.y / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.z / mx, 0, 1) * 255 + 0.5))
		strings.write_string(b, "\"\n}\n")
	}
}

@(private)
write_map :: proc(bld: ^Map_Builder, wad_name: string) -> string {
	b := strings.builder_make(context.allocator)
	write_entities(&b, bld, wad_name)
	return strings.to_string(b)
}
