// SPDX-License-Identifier: GPL-2.0-or-later
// The normals a model file came with, so that a model nobody changed goes out as it came in. They are kept by
// triangle, found again by where its points are in every frame: the tools know nothing of them, and a triangle whose
// points moved simply has none any more. The views work their own out, as ever.
package scene

import "core:math/linalg"

// points: its three normals, in Mesh.kept_normals each has one for every frame, together.
Kept_Triangle :: struct { key: u64, points: [3]u32 }

// A triangle's key, and which of its points it starts from: the same whichever one the triangle was written from.
@(private = "file")
kept_key :: proc(frames: []^[dynamic]Vec3, v: [3]u32) -> (key: u64, start: int) {
	before :: proc(a, b: Vec3) -> bool {
		if a.x != b.x do return a.x < b.x
		if a.y != b.y do return a.y < b.y
		return a.z < b.z
	}
	for k in 1 ..< 3 do if before(frames[0][v[k]], frames[0][v[start]]) do start = k
	key = 14695981039346656037
	for pos in frames do for k in 0 ..< 3 do for x in pos[v[(start + k) % 3]] {
		key = (key ~ u64(transmute(u32)(x + 0))) * 1099511628211   // + 0: minus zero is zero
		key ~= key >> 29
	}
	return
}

// Remember a triangle's normals. v: its points in the mesh; points: which of kept_normals they have.
mesh_keep_normals :: proc(m: ^Mesh, frames: []^[dynamic]Vec3, v, points: [3]u32) {
	key, s := kept_key(frames, v)
	append(&m.kept_triangles, Kept_Triangle{key, {points[s], points[(s + 1) % 3], points[(s + 2) % 3]}})
}

mesh_kept_normal :: proc(m: Mesh, point: i32, frame: int) -> Vec3 {
	return m.kept_normals[int(point) * (len(m.frames) + 1) + frame]
}

// Which kept normal each corner has, or -1; nil when none has one. A corner of a changed triangle takes the one its
// neighbours have there, so the light has no seam. Temp memory.
mesh_corner_normals :: proc(m: ^Mesh) -> []i32 {
	if len(m.kept_triangles) == 0 do return nil
	points := len(m.kept_normals) / (len(m.frames) + 1)
	known := make(map[u64][3]u32, len(m.kept_triangles), context.temp_allocator)
	for t in m.kept_triangles do if int(max(t.points[0], t.points[1], t.points[2])) < points do known[t.key] = t.points
	out := make([]i32, len(m.corners), context.temp_allocator)
	for &o in out do o = -1
	Place :: struct { vertex: u32, uv: [2]f32 }
	there := make(map[Place]i32, context.temp_allocator)
	frames := mesh_all_frames(m)
	most := 0
	for f in m.faces do most = max(most, int(f.count))
	tris := make([]u32, max(most - 2, 0) * 3, context.temp_allocator)
	for f in m.faces do if f.smooth do for t in 0 ..< mesh_face_triangles(m^, m.positions[:], f, tris) {
		c := [3]u32{tris[3 * t], tris[3 * t + 1], tris[3 * t + 2]}
		key, s := kept_key(frames, {m.corners[c[0]].vertex, m.corners[c[1]].vertex, m.corners[c[2]].vertex})
		normals := known[key] or_continue
		for n, k in normals {
			corner := c[(s + k) % 3]
			out[corner] = i32(n)
			there[{m.corners[corner].vertex, m.corners[corner].uv}] = i32(n)
		}
	}
	if len(there) == 0 do return nil
	for f in m.faces do if f.smooth do for c in f.first ..< f.first + f.count do if out[c] < 0 {
		if n, found := there[{m.corners[c].vertex, m.corners[c].uv}]; found do out[c] = n
	}
	return out
}

// Take the normals of `from` along into a mesh that has its faces from `first_face` on, with every point moved by xf
// and each face the other way round when xf mirrors.
mesh_take_normals :: proc(to: ^Mesh, from: ^Mesh, xf: Mat4, first_face := 0) {
	corner := mesh_corner_normals(from)
	if corner == nil do return
	part := matrix[3, 3]f32{
		xf[0, 0], xf[0, 1], xf[0, 2],
		xf[1, 0], xf[1, 1], xf[1, 2],
		xf[2, 0], xf[2, 1], xf[2, 2],
	}
	det := linalg.determinant(part)
	if det == 0 do return
	turn := linalg.transpose(linalg.inverse(part))
	to_frames := len(to.frames) + 1
	from_frames := len(from.frames) + 1
	base := u32(len(to.kept_normals) / to_frames)
	for p in 0 ..< len(from.kept_normals) / from_frames do for f in 0 ..< to_frames {
		append(&to.kept_normals, linalg.normalize0(turn * from.kept_normals[p * from_frames + min(f, from_frames - 1)]))
	}
	frames := mesh_all_frames(to)
	most := 0
	for f in from.faces do most = max(most, int(f.count))
	tris := make([]u32, max(most - 2, 0) * 3, context.temp_allocator)
	for f, fi in from.faces {
		g := to.faces[first_face + fi]
		next: for t in 0 ..< mesh_face_triangles(to^, to.positions[:], g, tris) {
			v, points: [3]u32
			for k in 0 ..< 3 {
				at := tris[3 * t + k] - g.first
				n := corner[f.first + (f.count - 1 - at if det < 0 else at)]
				if n < 0 do continue next
				v[k], points[k] = to.corners[g.first + at].vertex, base + u32(n)
			}
			mesh_keep_normals(to, frames, v, points)
		}
	}
}
