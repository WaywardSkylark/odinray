// SPDX-License-Identifier: GPL-2.0-or-later
// Reading and writing glTF 2.0. Import handles .gltf (JSON with embedded base64 or side .bin)
// and .glb, triangle primitives only, baked node transforms, UVs, groups and morph targets as
// animation frames. Export writes a .glb (and embedded .gltf) with triangles from the shared
// scene triangulator and frames as morph targets. Reading, writing and skins have files of their
// own; this one holds the small vector helpers they share.
package meshio

import "core:math"
import "src:scene"

@(private)
gltf_cross :: proc(a, b: scene.Vec3) -> scene.Vec3 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}

@(private)
gltf_dot :: proc(a, b: scene.Vec3) -> f32 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

@(private)
gltf_len :: proc(a: scene.Vec3) -> f32 {
	return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
}

@(private)
gltf_finite :: proc(v: f32) -> bool {
	return !math.is_nan(v) && !math.is_inf(v)
}

@(private)
gltf_transform_point :: proc(xf: scene.Mat4, p: scene.Vec3) -> scene.Vec3 {
	v := [4]f32{p.x, p.y, p.z, 1}
	r := [4]f32{}
	// Column-major 4x4 matrix times column vector.
	for row in 0 ..< 4 {
		r[row] = xf[0][row] * v[0] + xf[1][row] * v[1] + xf[2][row] * v[2] + xf[3][row] * v[3]
	}
	if abs(r[3]) > 1e-9 && abs(r[3] - 1) > 1e-6 do return {r[0] / r[3], r[1] / r[3], r[2] / r[3]}
	return {r[0], r[1], r[2]}
}

@(private)
gltf_identity :: proc() -> scene.Mat4 {
	m: scene.Mat4
	for i in 0 ..< 4 do m[i][i] = 1
	return m
}

@(private)
gltf_det3 :: proc(xf: scene.Mat4) -> f32 {
	m00, m01, m02 := xf[0][0], xf[0][1], xf[0][2]
	m10, m11, m12 := xf[1][0], xf[1][1], xf[1][2]
	m20, m21, m22 := xf[2][0], xf[2][1], xf[2][2]
	return m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20)
}

@(private)
linalg_mat_mul :: proc(a, b: scene.Mat4) -> scene.Mat4 {
	out: scene.Mat4
	for col in 0 ..< 4 {
		for row in 0 ..< 4 {
			s: f32
			for k in 0 ..< 4 do s += a[k][row] * b[col][k]
			out[col][row] = s
		}
	}
	return out
}
