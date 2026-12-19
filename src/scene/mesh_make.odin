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

// The same shape as a plain one, made of faces that can be edited. False for shapes with no
// mesh form (planes, terrain, meshes already). Round shapes triangulate to exactly the count
// shape_triangle_count_detail reports for the same detail.
mesh_from_shape :: proc(shape: Shape, detail := Shape_Detail{}) -> (m: Mesh, ok: bool) {
	segments := shape_detail_segments(detail)
	#partial switch sh in shape {
	case Box:
		return mesh_box(sh.size), true
	case Sphere:
		seg, rings := shape_detail_counts(shape, segments)
		// Pole rows carry one distinct vertex per segment at the same pole position, so every
		// band face stays a quad and mesh_face_triangles reports two triangles per face.
		for j in 0 ..= rings {
			a := math.PI * (f32(j) / f32(rings) - 0.5)
			rad := sh.radius * math.cos(a)
			y := sh.radius * math.sin(a)
			if j == 0 || j == rings do rad = 0
			for i in 0 ..< seg {
				ang := 2 * math.PI * f32(i) / f32(seg)
				append(&m.positions, Vec3{rad * math.cos(ang), y, rad * math.sin(ang)})
			}
		}
		for j in 0 ..< rings {
			for i in 0 ..< seg {
				i2 := (i + 1) % seg
				lower := u32(j * seg + i)
				lower2 := u32(j * seg + i2)
				upper := u32((j + 1) * seg + i)
				upper2 := u32((j + 1) * seg + i2)
				face := [4]u32{lower, upper, upper2, lower2}
				if j == rings - 1 {
					// Start the top pole quad on a nondegenerate corner pair for face normals.
					face = [4]u32{upper2, lower2, lower, upper}
				}
				mesh_add_face(&m, face[:], nil, 0, true)
			}
		}
	case Cylinder:
		seg, _ := shape_detail_counts(shape, segments)
		h := sh.height * 0.5
		for i in 0 ..< seg {
			a := 2 * math.PI * f32(i) / f32(seg)
			append(&m.positions, Vec3{sh.radius * math.cos(a), -h, sh.radius * math.sin(a)})
		}
		for i in 0 ..< seg {
			a := 2 * math.PI * f32(i) / f32(seg)
			append(&m.positions, Vec3{sh.radius * math.cos(a), h, sh.radius * math.sin(a)})
		}
		bottom_center := u32(len(m.positions))
		append(&m.positions, Vec3{0, -h, 0})
		top_center := u32(len(m.positions))
		append(&m.positions, Vec3{0, h, 0})
		for i in 0 ..< seg {
			j := (i + 1) % seg
			bi, bj := u32(i), u32(j)
			ti, tj := u32(seg + i), u32(seg + j)
			quad := [4]u32{bi, ti, tj, bj}
			mesh_add_face(&m, quad[:], nil, 0, true)
		}
		// Each cap is a triangle fan around its own centre vertex: seg triangles per cap.
		for i in 0 ..< seg {
			j := (i + 1) % seg
			bi, bj := u32(i), u32(j)
			ti, tj := u32(seg + i), u32(seg + j)
			bottom := [3]u32{bottom_center, bi, bj}
			top := [3]u32{top_center, tj, ti}
			mesh_add_face(&m, bottom[:], nil, 0, false)
			mesh_add_face(&m, top[:], nil, 0, false)
		}
	case Cone:
		seg, _ := shape_detail_counts(shape, segments)
		base_y := -sh.height * 0.5
		apex_y := sh.height * 0.5
		for i in 0 ..< seg {
			a := 2 * math.PI * f32(i) / f32(seg)
			append(&m.positions, Vec3{sh.radius * math.cos(a), base_y, sh.radius * math.sin(a)})
		}
		// One midpoint vertex on each base edge splits its slanted side into two triangles.
		for i in 0 ..< seg {
			j := (i + 1) % seg
			p0 := m.positions[i]
			p1 := m.positions[j]
			append(&m.positions, (p0 + p1) * 0.5)
		}
		apex := u32(len(m.positions))
		append(&m.positions, Vec3{0, apex_y, 0})
		base_center := u32(len(m.positions))
		append(&m.positions, Vec3{0, base_y, 0})
		for i in 0 ..< seg {
			j := (i + 1) % seg
			bi, bj, mi := u32(i), u32(j), u32(seg + i)
			side0 := [3]u32{bi, apex, mi}
			side1 := [3]u32{apex, bj, mi}
			mesh_add_face(&m, side0[:], nil, 0, true)
			mesh_add_face(&m, side1[:], nil, 0, true)
		}
		for i in 0 ..< seg {
			j := (i + 1) % seg
			base := [3]u32{base_center, u32(i), u32(j)}
			mesh_add_face(&m, base[:], nil, 0, false)
		}
	case Torus:
		seg, rings := shape_detail_counts(shape, segments)
		profile_r := make([]f32, rings, context.temp_allocator)
		profile_y := make([]f32, rings, context.temp_allocator)
		for j in 0 ..< rings {
			a := 2 * math.PI * f32(j) / f32(rings)
			profile_r[j] = sh.major + sh.minor * math.cos(a)
			profile_y[j] = sh.minor * math.sin(a)
		}
		for j in 0 ..< rings {
			for i in 0 ..< seg {
				ang := 2 * math.PI * f32(i) / f32(seg)
				append(&m.positions, Vec3{profile_r[j] * math.cos(ang), profile_y[j], profile_r[j] * math.sin(ang)})
			}
		}
		for j in 0 ..< rings {
			k := (j + 1) % rings
			for i in 0 ..< seg {
				i2 := (i + 1) % seg
				a := u32(j * seg + i)
				b := u32(k * seg + i)
				c := u32(k * seg + i2)
				d := u32(j * seg + i2)
				face := [4]u32{a, b, c, d}
				if abs(profile_r[k]) < 1e-6 {
					face = [4]u32{c, d, a, b}
				}
				mesh_add_face(&m, face[:], nil, 0, true)
			}
		}
	case:
		return {}, false
	}
	_ = mesh_unwrap(&m, 0.02)
	append(&m.groups, strings.clone("shape"))
	return m, true
}
