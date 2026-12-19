// SPDX-License-Identifier: GPL-2.0-or-later
// Making meshes: a box, a revolved outline, and the mesh form of a basic shape.
package scene

import "core:math"
import "core:strings"

BOX_UV_COLS :: 3
BOX_UV_ROWS :: 2
BOX_UV_MARGIN :: f32(0.03)

// A box of six quads, centred on its own origin: the simplest mesh to start editing from. Each
// face gets its own padded cell in a 3 x 2 texture atlas so a paint stroke on one face cannot
// land on another.
mesh_box :: proc(size: Vec3) -> Mesh {
	m: Mesh
	h := size * 0.5
	for i in 0 ..< 8 do append(&m.positions, Vec3{h.x if i & 1 != 0 else -h.x, h.y if i & 2 != 0 else -h.y, h.z if i & 4 != 0 else -h.z})
	append(&m.groups, strings.clone("box"))
	quads := [6][4]u32{{0, 2, 3, 1}, {4, 5, 7, 6}, {0, 1, 5, 4}, {2, 6, 7, 3}, {0, 4, 6, 2}, {1, 3, 7, 5}}
	for q, fi in quads {
		q := q
		col := fi % BOX_UV_COLS
		row := fi / BOX_UV_COLS
		u0 := f32(col) / f32(BOX_UV_COLS) + BOX_UV_MARGIN
		u1 := f32(col + 1) / f32(BOX_UV_COLS) - BOX_UV_MARGIN
		v0 := f32(row) / f32(BOX_UV_ROWS) + BOX_UV_MARGIN
		v1 := f32(row + 1) / f32(BOX_UV_ROWS) - BOX_UV_MARGIN
		uvs := [4][2]f32{{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}}
		mesh_add_face(&m, q[:], uvs[:])
	}
	return m
}

// Turn a profile in (distance from the y axis, height) round the y axis, `segments` times, into
// faces that look outwards. The profile runs upwards on its outer side; a point on the axis
// becomes one point. `closed` joins the last profile point back to the first (a torus).
@(private)
mesh_revolve :: proc(m: ^Mesh, profile: [][2]f32, segments: int, closed, cap_bottom, cap_top, smooth: bool) {
	first := make([]u32, len(profile), context.temp_allocator)   // each profile point's first index
	for p, j in profile {
		first[j] = u32(len(m.positions))
		if p.x < 1e-6 {
			append(&m.positions, Vec3{0, p.y, 0})
			continue
		}
		for i in 0 ..< segments {
			a := 2 * math.PI * f32(i) / f32(segments)
			append(&m.positions, Vec3{p.x * math.cos(a), p.y, p.x * math.sin(a)})
		}
	}
	at :: proc(first: []u32, profile: [][2]f32, j, i, segments: int) -> u32 {
		return first[j] if profile[j].x < 1e-6 else first[j] + u32(i % segments)
	}
	rows := len(profile) if closed else len(profile) - 1
	for j in 0 ..< rows {
		k := (j + 1) % len(profile)
		for i in 0 ..< segments {
			quad := [4]u32{at(first, profile, j, i, segments), at(first, profile, k, i, segments), at(first, profile, k, i + 1, segments), at(first, profile, j, i + 1, segments)}
			face: [4]u32
			n := 0
			for q in quad do if n == 0 || (q != face[n - 1] && q != face[0]) {
				face[n] = q
				n += 1
			}
			if n >= 3 do mesh_add_face(m, face[:n], nil, 0, smooth)
		}
	}
	ring := make([]u32, segments, context.temp_allocator)
	if cap_bottom && profile[0].x >= 1e-6 {
		for i in 0 ..< segments do ring[i] = first[0] + u32(i)
		mesh_add_face(m, ring, nil, 0, false)
	}
	last := len(profile) - 1
	if cap_top && profile[last].x >= 1e-6 {
		for i in 0 ..< segments do ring[i] = first[last] + u32(segments - 1 - i)
		mesh_add_face(m, ring, nil, 0, false)
	}
}

// The same shape as a plain one, made of faces that can be edited. False for shapes with no
// mesh form (planes, terrain, meshes already). Round shapes triangulate to exactly the count
// shape_triangle_count_detail reports for the same detail.
mesh_from_shape :: proc(shape: Shape, detail := Shape_Detail{}) -> (m: Mesh, ok: bool) {
	segments := shape_detail_segments(detail)
	profile: [dynamic][2]f32
	profile.allocator = context.temp_allocator
	#partial switch sh in shape {
	case Box:
		return mesh_box(sh.size), true
	case Sphere:
		seg, rings := shape_detail_counts(shape, segments)
		for j in 0 ..= rings {
			a := math.PI * (f32(j) / f32(rings) - 0.5)
			append(&profile, [2]f32{sh.radius * math.cos(a) if 0 < j && j < rings else 0, sh.radius * math.sin(a)})
		}
		mesh_revolve(&m, profile[:], seg, false, false, false, true)
	case Cylinder:
		seg, _ := shape_detail_counts(shape, segments)
		append(&profile, [2]f32{sh.radius, -sh.height / 2}, [2]f32{sh.radius, sh.height / 2})
		mesh_revolve(&m, profile[:], seg, false, true, true, true)
	case Cone:
		seg, _ := shape_detail_counts(shape, segments)
		append(&profile, [2]f32{sh.radius, -sh.height / 2}, [2]f32{0, sh.height / 2})
		mesh_revolve(&m, profile[:], seg, false, true, false, true)
	case Torus:
		seg, rings := shape_detail_counts(shape, segments)
		for j in 0 ..< rings {
			a := 2 * math.PI * f32(j) / f32(rings)
			// Keep the profile off the axis so every closed-profile row stays a quad even when a
			// torus's inner equator touches it (major == minor).
			r := max(sh.major + sh.minor * math.cos(a), f32(1e-6))
			append(&profile, [2]f32{r, sh.minor * math.sin(a)})
		}
		mesh_revolve(&m, profile[:], seg, true, false, false, true)
	case:
		return {}, false
	}
	_ = mesh_unwrap(&m, 0.02)
	append(&m.groups, strings.clone("shape"))
	return m, true
}

LATHE_ON_AXIS :: f32(0.02)   // a lathe outline point this close to the axis sits on it

// A lathe: the outline (distance from the axis, height), as the user drew it, spun `sides`
// times into a closed, editable mesh. Points near the axis go onto it, repeats are dropped, an
// outline drawn downwards is turned round so the faces look outwards, and an end off the axis
// gets a flat cap. False when fewer than two points remain or every point is on the axis.
mesh_lathe :: proc(outline: [][2]f32, sides: int) -> (m: Mesh, ok: bool) {
	profile := make([dynamic][2]f32, context.temp_allocator)
	for p in outline {
		q := [2]f32{max(p.x, 0), p.y}
		if q.x < LATHE_ON_AXIS do q.x = 0
		if len(profile) > 0 {
			last := profile[len(profile) - 1]
			if abs(last.x - q.x) < 1e-4 && abs(last.y - q.y) < 1e-4 do continue
			if last.x == 0 && q.x == 0 do continue   // two axis points in a row would make a face of no area
		}
		append(&profile, q)
	}
	off_axis := false
	for p in profile do if p.x > 0 do off_axis = true
	if len(profile) < 2 || !off_axis || sides < 3 do return {}, false
	if profile[0].y > profile[len(profile) - 1].y {
		for i in 0 ..< len(profile) / 2 do profile[i], profile[len(profile) - 1 - i] = profile[len(profile) - 1 - i], profile[i]
	}
	mesh_revolve(&m, profile[:], sides, false, true, true, true)
	_ = mesh_unwrap(&m, 0.02)
	append(&m.groups, strings.clone("lathe"))
	return m, true
}
