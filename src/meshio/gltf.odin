// SPDX-License-Identifier: MIT
// Reading and writing glTF 2.0. Import handles .gltf (JSON with embedded base64 or side .bin)
// and .glb, triangle primitives only, baked node transforms, UVs, groups and morph targets as
// animation frames. Export writes a .glb (and embedded .gltf) with triangles from the shared
// scene triangulator and frames as morph targets.
package meshio

import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "src:scene"
import "src:texture"

@(private)
GLTF_MAX_JOINTS :: 4096
@(private)
GLTF_MAX_SKIN_SETS :: 16
@(private)
GLTF_MAX_ANIM_FRAMES :: 512
@(private)
GLTF_MAX_ANIM_POINTS :: 8_000_000
@(private)
GLTF_ANIM_RATE :: 15

@(private)
gltf_f32 :: proc(v: json.Value) -> (f32, bool) {
	if x, ok := v.(json.Integer); ok do return f32(x), true
	if x, ok := v.(json.Float); ok do return f32(x), true
	return 0, false
}

@(private)
gltf_int :: proc(v: json.Value) -> (int, bool) {
	if x, ok := v.(json.Integer); ok do return int(x), true
	if x, ok := v.(json.Float); ok {
		if x != math.trunc(x) do return 0, false
		return int(x), true
	}
	return 0, false
}

@(private)
gltf_string :: proc(v: json.Value) -> (string, bool) {
	if x, ok := v.(json.String); ok do return string(x), true
	return "", false
}

@(private)
gltf_obj :: proc(v: json.Value) -> (json.Object, bool) {
	if x, ok := v.(json.Object); ok do return x, true
	return {}, false
}

@(private)
gltf_arr :: proc(v: json.Value) -> ([]json.Value, bool) {
	if x, ok := v.(json.Array); ok do return x[:], true
	return nil, false
}

@(private)
gltf_field_arr :: proc(o: json.Object, key: string) -> ([]json.Value, bool) {
	v, has := o[key]
	if !has do return nil, false
	return gltf_arr(v)
}

@(private)
gltf_field_obj :: proc(o: json.Object, key: string) -> (json.Object, bool) {
	v, has := o[key]
	if !has do return {}, false
	return gltf_obj(v)
}

@(private)
gltf_field_int :: proc(o: json.Object, key: string, default_value: int) -> (int, bool) {
	v, has := o[key]
	if !has do return default_value, true
	return gltf_int(v)
}

@(private)
gltf_le_u16 :: proc(data: []u8, at: int) -> u16 {
	return u16(data[at]) | u16(data[at + 1]) << 8
}

@(private)
gltf_le_u32 :: proc(data: []u8, at: int) -> u32 {
	return u32(data[at]) | u32(data[at + 1]) << 8 | u32(data[at + 2]) << 16 | u32(data[at + 3]) << 24
}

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
gltf_mat4_finite :: proc(m: scene.Mat4) -> bool {
	for c in 0 ..< 4 do for r in 0 ..< 4 do if !gltf_finite(m[c][r]) do return false
	return true
}

@(private)
gltf_det4 :: proc(m: scene.Mat4) -> f32 {
	// Explicit expansion along the first row of the row-major view.
	v: [4][4]f32
	for c in 0 ..< 4 do for r in 0 ..< 4 do v[r][c] = m[c][r]
	d := v[0][0] * (v[1][1] * (v[2][2] * v[3][3] - v[2][3] * v[3][2]) - v[1][2] * (v[2][1] * v[3][3] - v[2][3] * v[3][1]) + v[1][3] * (v[2][1] * v[3][2] - v[2][2] * v[3][1]))
	d -= v[0][1] * (v[1][0] * (v[2][2] * v[3][3] - v[2][3] * v[3][2]) - v[1][2] * (v[2][0] * v[3][3] - v[2][3] * v[3][0]) + v[1][3] * (v[2][0] * v[3][2] - v[2][2] * v[3][0]))
	d += v[0][2] * (v[1][0] * (v[2][1] * v[3][3] - v[2][3] * v[3][1]) - v[1][1] * (v[2][0] * v[3][3] - v[2][3] * v[3][0]) + v[1][3] * (v[2][0] * v[3][1] - v[2][1] * v[3][0]))
	d -= v[0][3] * (v[1][0] * (v[2][1] * v[3][2] - v[2][2] * v[3][1]) - v[1][1] * (v[2][0] * v[3][2] - v[2][2] * v[3][0]) + v[1][2] * (v[2][0] * v[3][1] - v[2][1] * v[3][0]))
	return d
}

@(private)
gltf_decompose_trs :: proc(m: scene.Mat4) -> (t: scene.Vec3, r: quaternion128, s: scene.Vec3, ok: bool) {
	t = {m[3][0], m[3][1], m[3][2]}
	c0 := scene.Vec3{m[0][0], m[0][1], m[0][2]}
	c1 := scene.Vec3{m[1][0], m[1][1], m[1][2]}
	c2 := scene.Vec3{m[2][0], m[2][1], m[2][2]}
	sx, sy, sz := gltf_len(c0), gltf_len(c1), gltf_len(c2)
	if sx > 1e-12 do c0 /= sx
	if sy > 1e-12 do c1 /= sy
	if sz > 1e-12 do c2 /= sz
	if gltf_dot(gltf_cross(c0, c1), c2) < 0 {
		sx = -sx
		c0 = -c0
	}
	m3: linalg.Matrix3f32
	m3[0, 0] = c0.x; m3[1, 0] = c0.y; m3[2, 0] = c0.z
	m3[0, 1] = c1.x; m3[1, 1] = c1.y; m3[2, 1] = c1.z
	m3[0, 2] = c2.x; m3[1, 2] = c2.y; m3[2, 2] = c2.z
	q := linalg.quaternion_from_matrix3_f32(m3)
	ql := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	if ql > 1e-9 {
		r = quaternion(w = q.w / ql, x = q.x / ql, y = q.y / ql, z = q.z / ql)
	} else {
		r = quaternion(w = 1, x = 0, y = 0, z = 0)
	}
	s = {sx, sy, sz}
	return t, r, s, true
}

@(private)
gltf_node_trs :: proc(node: json.Object) -> (t: scene.Vec3, r: quaternion128, s: scene.Vec3, ok: bool, message: string) {
	t = {0, 0, 0}
	r = quaternion(w = 1, x = 0, y = 0, z = 0)
	s = {1, 1, 1}
	if mv, has := node["matrix"]; has {
		arr, aok := gltf_arr(mv)
		if !aok || len(arr) != 16 do return t, r, s, false, "a node matrix is not 16 numbers"
		local := gltf_identity()
		for i in 0 ..< 16 {
			v, vok := gltf_f32(arr[i])
			if !vok do return t, r, s, false, "a node matrix has a non-number"
			local[i / 4][i % 4] = v
		}
		dt, dr, ds, dok := gltf_decompose_trs(local)
		if !dok do return t, r, s, false, "a node matrix cannot be decomposed"
		return dt, dr, ds, true, ""
	}
	if tv, has := node["translation"]; has {
		a, aok := gltf_arr(tv)
		if !aok || len(a) != 3 do return t, r, s, false, "a node translation is not three numbers"
		for i in 0 ..< 3 {
			v, vok := gltf_f32(a[i]); if !vok do return t, r, s, false, "a node translation has a non-number"
			t[i] = v
		}
	}
	if sv, has := node["scale"]; has {
		a, aok := gltf_arr(sv)
		if !aok || len(a) != 3 do return t, r, s, false, "a node scale is not three numbers"
		for i in 0 ..< 3 {
			v, vok := gltf_f32(a[i]); if !vok do return t, r, s, false, "a node scale has a non-number"
			s[i] = v
		}
	}
	if rv, has := node["rotation"]; has {
		a, aok := gltf_arr(rv)
		if !aok || len(a) != 4 do return t, r, s, false, "a node rotation is not four numbers"
		rr: [4]f32
		for i in 0 ..< 4 {
			v, vok := gltf_f32(a[i]); if !vok do return t, r, s, false, "a node rotation has a non-number"
			rr[i] = v
		}
		l := math.sqrt(rr[0] * rr[0] + rr[1] * rr[1] + rr[2] * rr[2] + rr[3] * rr[3])
		if l > 1e-12 {
			for i in 0 ..< 4 do rr[i] /= l
			r = quaternion(w = rr[3], x = rr[0], y = rr[1], z = rr[2])
		}
	}
	return t, r, s, true, ""
}

@(private)
Gltf_Buffer :: struct {
	data:     []u8,
	declared: int,
}

@(private)
Gltf_Accessor_Info :: struct {
	data:       []u8,
	start:      int,
	count:      int,
	comps:      int,
	comp_size:  int,
	comp_type:  int,
	stride:     int,
	normalized: bool,
}

@(private)
gltf_component_size :: proc(t: int) -> int {
	switch t {
	case 5120, 5121: return 1
	case 5122, 5123: return 2
	case 5125, 5126: return 4
	}
	return 0
}

@(private)
gltf_type_comps :: proc(t: string) -> int {
	switch t {
	case "SCALAR": return 1
	case "VEC2": return 2
	case "VEC3": return 3
	case "VEC4": return 4
	case "MAT2": return 4
	case "MAT3": return 9
	case "MAT4": return 16
	}
	return 0
}

@(private)
gltf_accessor_info :: proc(root: json.Object, buffers: []Gltf_Buffer, idx: int) -> (info: Gltf_Accessor_Info, ok: bool, message: string) {
	accessors, aok := gltf_field_arr(root, "accessors")
	if !aok && len(root) > 0 do return info, false, "glTF has no accessors"
	if idx < 0 || idx >= len(accessors) do return info, false, "accessor index is out of range"
	acc_obj, ok2 := gltf_obj(accessors[idx])
	if !ok2 do return info, false, "an accessor is not an object"
	if _, sparse := acc_obj["sparse"]; sparse do return info, false, "sparse accessors are not supported"
	view_idx, vok := gltf_field_int(acc_obj, "bufferView", -1)
	if !vok || view_idx < 0 do return info, false, "an accessor has no bufferView"
	views, vwok := gltf_field_arr(root, "bufferViews")
	if !vwok && len(root) > 0 do return info, false, "glTF has no bufferViews"
	if view_idx >= len(views) do return info, false, "bufferView index is out of range"
	view_obj, vobjok := gltf_obj(views[view_idx])
	if !vobjok do return info, false, "a bufferView is not an object"
	buf_idx, bok := gltf_field_int(view_obj, "buffer", -1)
	if !bok || buf_idx < 0 || buf_idx >= len(buffers) do return info, false, "bufferView buffer index is out of range"
	view_off, vook := gltf_field_int(view_obj, "byteOffset", 0)
	view_len, vlok := gltf_field_int(view_obj, "byteLength", -1)
	if !vook || !vlok || view_off < 0 || view_len < 0 do return info, false, "a bufferView has a bad range"
	buf := buffers[buf_idx]
	if i64(view_off) + i64(view_len) > i64(buf.declared) do return info, false, "a bufferView runs past its buffer"
	if i64(view_off) + i64(view_len) > i64(len(buf.data)) do return info, false, "the buffer is shorter than its bufferView"
	stride, striok := gltf_field_int(view_obj, "byteStride", 0)
	if !striok || stride < 0 do return info, false, "a bufferView has a bad byteStride"
	acc_off, aook := gltf_field_int(acc_obj, "byteOffset", 0)
	count, cok := gltf_field_int(acc_obj, "count", -1)
	comp_type, ctok := gltf_field_int(acc_obj, "componentType", 0)
	if !aook || !cok || !ctok || acc_off < 0 || count < 0 do return info, false, "an accessor has a bad range"
	comp_size := gltf_component_size(comp_type)
	if comp_size == 0 do return info, false, "an accessor has an unknown componentType"
	type_name, tok := "", false
	if tv, has := acc_obj["type"]; has do type_name, tok = gltf_string(tv)
	if !tok do return info, false, "an accessor has no type"
	comps := gltf_type_comps(type_name)
	if comps == 0 do return info, false, "an accessor has an unknown type"
	elem_size := comp_size * comps
	if stride == 0 do stride = elem_size
	if stride < elem_size do return info, false, "a bufferView stride is smaller than its element"
	if acc_off > view_len do return info, false, "an accessor runs past its bufferView"
	if count > 0 {
		// Check with subtraction and division so a hostile huge count cannot overflow.
		if view_len - acc_off < elem_size do return info, false, "an accessor runs past its bufferView"
		if count > 1 && count - 1 > (view_len - acc_off - elem_size) / stride do return info, false, "an accessor runs past its bufferView"
	}
	normalized := false
	if nv, has := acc_obj["normalized"]; has {
		if b, bok := nv.(json.Boolean); bok do normalized = bool(b)
	}
	info.data = buf.data
	info.start = view_off + acc_off
	info.count = count
	info.comps = comps
	info.comp_size = comp_size
	info.comp_type = comp_type
	info.stride = stride
	info.normalized = normalized
	return info, true, ""
}

@(private)
gltf_sample_float :: proc(info: Gltf_Accessor_Info, at: int) -> f32 {
	switch info.comp_type {
	case 5126:
		return transmute(f32)gltf_le_u32(info.data, at)
	case 5121:
		v := f32(info.data[at])
		return v / 255 if info.normalized else v
	case 5120:
		v := f32(i8(info.data[at]))
		return max(v / 127, -1) if info.normalized else v
	case 5123:
		v := f32(gltf_le_u16(info.data, at))
		return v / 65535 if info.normalized else v
	case 5122:
		v := f32(i16(gltf_le_u16(info.data, at)))
		return max(v / 32767, -1) if info.normalized else v
	case 5125:
		return f32(gltf_le_u32(info.data, at))
	}
	return 0
}

@(private)
gltf_read_floats :: proc(root: json.Object, buffers: []Gltf_Buffer, idx: int, comps: int) -> (values: []f32, ok: bool, message: string) {
	info, iok, msg := gltf_accessor_info(root, buffers, idx)
	if !iok do return nil, false, msg
	if info.comps != comps do return nil, false, fmt.tprintf("accessor has %d components, expected %d", info.comps, comps)
	values = make([]f32, info.count * comps, context.temp_allocator)
	for i in 0 ..< info.count {
		for c in 0 ..< comps {
			values[i * comps + c] = gltf_sample_float(info, info.start + i * info.stride + c * info.comp_size)
		}
	}
	return values, true, ""
}

@(private)
gltf_read_u32 :: proc(root: json.Object, buffers: []Gltf_Buffer, idx: int) -> (values: []u32, ok: bool, message: string) {
	info, iok, msg := gltf_accessor_info(root, buffers, idx)
	if !iok do return nil, false, msg
	if info.comps != 1 do return nil, false, "an index accessor is not SCALAR"
	if info.comp_type != 5121 && info.comp_type != 5123 && info.comp_type != 5125 do return nil, false, "an index accessor has a bad componentType"
	values = make([]u32, info.count, context.temp_allocator)
	for i in 0 ..< info.count {
		at := info.start + i * info.stride
		switch info.comp_type {
		case 5121: values[i] = u32(info.data[at])
		case 5123: values[i] = u32(gltf_le_u16(info.data, at))
		case 5125: values[i] = gltf_le_u32(info.data, at)
		}
	}
	return values, true, ""
}

@(private)
Gltf_Pending :: struct {
	positions:    [dynamic]scene.Vec3,
	targets:      [dynamic][dynamic]scene.Vec3,
	indices:      [dynamic]u32,
	uvs:          [dynamic][2]f32,
	has_uv:       bool,
	smooth:       bool,   // the file gave normals: the model is meant to look curved
	face_smooth:  [dynamic]bool,   // per triangle, from the vertex normals when present
	group:        string,
	image:        string,
	alpha_cutoff: f32,
	target_names: [dynamic]string,
	has_skin:     bool,
	skin_index:   int,
	node_idx:     int,
	mesh_world:   scene.Mat4,
	skin_bones:   [dynamic][4]u16,
	skin_weights: [dynamic][4]f32,
}

@(private)
Gltf_Context :: struct {
	root:     json.Object,
	buffers:  []Gltf_Buffer,
	pending:  [dynamic]Gltf_Pending,
	nodes:    []json.Value,
	visited:  []bool,
	meshes:   []json.Value,
	has_import_color: bool,
	import_color:     scene.Vec3,
	node_parent: []int,
	has_skin:    bool,
	joint_nodes: []int,
	skin_remap:  []u16,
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
gltf_node_local :: proc(node: json.Object) -> (local: scene.Mat4, ok: bool, message: string) {
	if mv, has := node["matrix"]; has {
		arr, aok := gltf_arr(mv)
		if !aok || len(arr) != 16 do return {}, false, "a node matrix is not 16 numbers"
		local = gltf_identity()
		for i in 0 ..< 16 {
			v, vok := gltf_f32(arr[i])
			if !vok do return {}, false, "a node matrix has a non-number"
			local[i / 4][i % 4] = v
		}
		return local, true, ""
	}
	t := scene.Vec3{0, 0, 0}
	r := [4]f32{0, 0, 0, 1}
	s := scene.Vec3{1, 1, 1}
	if tv, has := node["translation"]; has {
		a, aok := gltf_arr(tv)
		if !aok || len(a) != 3 do return {}, false, "a node translation is not three numbers"
		for i in 0 ..< 3 {
			v, vok := gltf_f32(a[i]); if !vok do return {}, false, "a node translation has a non-number"
			t[i] = v
		}
	}
	if sv, has := node["scale"]; has {
		a, aok := gltf_arr(sv)
		if !aok || len(a) != 3 do return {}, false, "a node scale is not three numbers"
		for i in 0 ..< 3 {
			v, vok := gltf_f32(a[i]); if !vok do return {}, false, "a node scale has a non-number"
			s[i] = v
		}
	}
	if rv, has := node["rotation"]; has {
		a, aok := gltf_arr(rv)
		if !aok || len(a) != 4 do return {}, false, "a node rotation is not four numbers"
		for i in 0 ..< 4 {
			v, vok := gltf_f32(a[i]); if !vok do return {}, false, "a node rotation has a non-number"
			r[i] = v
		}
	}
	// Normalise the quaternion; zero becomes identity.
	l := math.sqrt(r[0] * r[0] + r[1] * r[1] + r[2] * r[2] + r[3] * r[3])
	if l > 1e-12 {
		for i in 0 ..< 4 do r[i] /= l
	} else {
		r = {0, 0, 0, 1}
	}
	x, y, z, w := r[0], r[1], r[2], r[3]
	rot := gltf_identity()
	rot[0][0] = 1 - 2 * (y * y + z * z)
	rot[0][1] = 2 * (x * y + z * w)
	rot[0][2] = 2 * (x * z - y * w)
	rot[1][0] = 2 * (x * y - z * w)
	rot[1][1] = 1 - 2 * (x * x + z * z)
	rot[1][2] = 2 * (y * z + x * w)
	rot[2][0] = 2 * (x * z + y * w)
	rot[2][1] = 2 * (y * z - x * w)
	rot[2][2] = 1 - 2 * (x * x + y * y)
	tr := gltf_identity()
	tr[3][0], tr[3][1], tr[3][2] = t.x, t.y, t.z
	sc := gltf_identity()
	sc[0][0], sc[1][1], sc[2][2] = s.x, s.y, s.z
	local = linalg_mat_mul(tr, linalg_mat_mul(rot, sc))
	return local, true, ""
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

@(private)
Gltf_Material_Info :: struct {
	image:       string,
	color:       scene.Vec3,
	has_color:   bool,
	alpha_cutoff: f32,
}

@(private)
gltf_primitive_material :: proc(ctx: ^Gltf_Context, prim_obj: json.Object) -> (info: Gltf_Material_Info, ok: bool, message: string) {
	mv, has_material := prim_obj["material"]
	if !has_material do return info, true, ""
	mi, miok := gltf_int(mv)
	if !miok do return info, false, "primitive material index is not a number"
	mats, mok := gltf_field_arr(ctx.root, "materials")
	if !mok || mi < 0 || mi >= len(mats) do return info, false, "primitive material index is out of range"
	mobj, mobjok := gltf_obj(mats[mi])
	if !mobjok do return info, false, "a material is not an object"
	// glTF's default base colour is white, so any material overrides the importer's grey.
	info.color = {1, 1, 1}
	info.has_color = true
	if am, has_am := mobj["alphaMode"]; has_am {
		s, sok := gltf_string(am)
		if !sok do return info, false, "a material alphaMode is not a string"
		if s == "MASK" {
			cutoff := f32(0.5)
			if ac, has_ac := mobj["alphaCutoff"]; has_ac {
				v, vok := gltf_f32(ac)
				if !vok do return info, false, "a material alphaCutoff is not a number"
				cutoff = v
			}
			info.alpha_cutoff = clamp(cutoff, 0, 1)
		}
	}
	pbr_val, has_pbr := mobj["pbrMetallicRoughness"]
	if !has_pbr do return info, true, ""
	pbr, pbrok := gltf_obj(pbr_val)
	if !pbrok do return info, false, "a material pbrMetallicRoughness is not an object"
	if bcf, has_bcf := pbr["baseColorFactor"]; has_bcf {
		arr, aok := gltf_arr(bcf)
		if !aok || len(arr) < 3 do return info, false, "a material baseColorFactor is not a colour"
		vals: [3]f32
		for i in 0 ..< 3 {
			v, vok := gltf_f32(arr[i])
			if !vok do return info, false, "a material baseColorFactor is not a colour"
			vals[i] = v
		}
		info.color = {vals[0], vals[1], vals[2]}
	}
	bc_val, has_bc := pbr["baseColorTexture"]
	if !has_bc do return info, true, ""
	bc, bcok := gltf_obj(bc_val)
	if !bcok do return info, false, "baseColorTexture is not an object"
	ti, tiok := gltf_field_int(bc, "index", -1)
	if !tiok || ti < 0 do return info, false, "baseColorTexture has no texture index"
	textures, tok := gltf_field_arr(ctx.root, "textures")
	if !tok || ti >= len(textures) do return info, false, "baseColorTexture texture index is out of range"
	tex_obj, texok := gltf_obj(textures[ti])
	if !texok do return info, false, "a texture is not an object"
	source_val, has_source := tex_obj["source"]
	if !has_source do return info, true, ""
	si, siok := gltf_int(source_val)
	if !siok || si < 0 do return info, false, "a texture source is not a valid image index"
	images, iok := gltf_field_arr(ctx.root, "images")
	if !iok || si >= len(images) do return info, false, "texture image index is out of range"
	img_obj, imgok := gltf_obj(images[si])
	if !imgok do return info, false, "an image is not an object"
	if uv, has_uri := img_obj["uri"]; has_uri {
		s, sok := gltf_string(uv)
		if !sok do return info, false, "an image uri is not a string"
		info.image = strings.clone(s, context.temp_allocator)
		return info, true, ""
	}
	if bv, has_bv := img_obj["bufferView"]; has_bv {
		vi, viok := gltf_int(bv)
		if !viok || vi < 0 do return info, false, "an image bufferView index is not a number"
		views, vok := gltf_field_arr(ctx.root, "bufferViews")
		if !vok || vi >= len(views) do return info, false, "image bufferView index is out of range"
		vobj, vok2 := gltf_obj(views[vi])
		if !vok2 do return info, false, "an image bufferView is not an object"
		bi, bok := gltf_field_int(vobj, "buffer", -1)
		off, ook := gltf_field_int(vobj, "byteOffset", 0)
		length, lok := gltf_field_int(vobj, "byteLength", -1)
		if !bok || !ook || !lok || bi < 0 || bi >= len(ctx.buffers) || off < 0 || length < 0 do return info, false, "an image bufferView has a bad range"
		buf := ctx.buffers[bi]
		if i64(off) + i64(length) > i64(buf.declared) || i64(off) + i64(length) > i64(len(buf.data)) do return info, false, "an image bufferView runs past its buffer"
		mime := "image/png"
		if mt, has_mt := img_obj["mimeType"]; has_mt {
			if s, sok := gltf_string(mt); sok && s != "" do mime = s
		}
		b64, _ := base64.encode(buf.data[off:off + length], base64.ENC_TABLE, context.temp_allocator)
		info.image = fmt.aprintf("data:%s;base64,%s", mime, b64, allocator = context.temp_allocator)
		return info, true, ""
	}
	return info, false, "a texture image has neither uri nor bufferView"
}

@(private)
gltf_key_set_index :: proc(key: string, prefix_len: int) -> (index: int, ok: bool) {
	if len(key) <= prefix_len do return 0, false
	idx := 0
	for i in prefix_len ..< len(key) {
		c := key[i]
		if c < '0' || c > '9' do return 0, false
		idx = idx * 10 + int(c - '0')
		if idx > 1000 do return 0, false
	}
	return idx, true
}

@(private)
gltf_skin_joint_count :: proc(ctx: ^Gltf_Context, skin_idx: int) -> (count: int, ok: bool, message: string) {
	skins, sok := gltf_field_arr(ctx.root, "skins")
	if !sok do return 0, false, "glTF has no skins"
	if skin_idx < 0 || skin_idx >= len(skins) do return 0, false, "skin index is out of range"
	sobj, ok2 := gltf_obj(skins[skin_idx])
	if !ok2 do return 0, false, "a skin is not an object"
	joints, jok := gltf_field_arr(sobj, "joints")
	if !jok || len(joints) == 0 do return 0, false, "a skin has no joints"
	if len(joints) > GLTF_MAX_JOINTS do return 0, false, "a skin has too many joints"
	return len(joints), true, ""
}

@(private)
gltf_read_joints_set :: proc(root: json.Object, buffers: []Gltf_Buffer, idx: int, count: int, set: int) -> (values: []u32, ok: bool, message: string) {
	info, iok, imsg := gltf_accessor_info(root, buffers, idx)
	if !iok do return nil, false, imsg
	if info.comps != 4 do return nil, false, fmt.tprintf("JOINTS_%d is not VEC4", set)
	if info.comp_type != 5121 && info.comp_type != 5123 do return nil, false, fmt.tprintf("JOINTS_%d has a bad componentType", set)
	if info.count != count do return nil, false, fmt.tprintf("JOINTS_%d count does not match POSITION", set)
	values = make([]u32, count * 4, context.temp_allocator)
	for i in 0 ..< count {
		at := info.start + i * info.stride
		for c in 0 ..< 4 {
			switch info.comp_type {
			case 5121: values[i * 4 + c] = u32(info.data[at + c])
			case 5123: values[i * 4 + c] = u32(gltf_le_u16(info.data, at + c * 2))
			}
		}
	}
	return values, true, ""
}

@(private)
gltf_read_weights_set :: proc(root: json.Object, buffers: []Gltf_Buffer, idx: int, count: int, set: int) -> (values: []f32, ok: bool, message: string) {
	info, iok, imsg := gltf_accessor_info(root, buffers, idx)
	if !iok do return nil, false, imsg
	if info.comps != 4 do return nil, false, fmt.tprintf("WEIGHTS_%d is not VEC4", set)
	if info.comp_type != 5126 && info.comp_type != 5121 && info.comp_type != 5123 do return nil, false, fmt.tprintf("WEIGHTS_%d has a bad componentType", set)
	if info.count != count do return nil, false, fmt.tprintf("WEIGHTS_%d count does not match POSITION", set)
	values = make([]f32, count * 4, context.temp_allocator)
	for i in 0 ..< count {
		at := info.start + i * info.stride
		for c in 0 ..< 4 do values[i * 4 + c] = gltf_sample_float(info, at + c * info.comp_size)
	}
	return values, true, ""
}

@(private)
gltf_add_primitive :: proc(ctx: ^Gltf_Context, prim_obj: json.Object, world: scene.Mat4, mesh_obj: json.Object, node_name: string, mesh_idx: int, node_idx: int, skin_idx: int) -> (ok: bool, message: string) {
	mode, mok := gltf_field_int(prim_obj, "mode", 4)
	if !mok do return false, "a primitive has a bad mode"
	if mode != 4 do return false, fmt.tprintf("primitive mode %d is not supported: only triangles are supported", mode)
	attrs, aok := gltf_field_obj(prim_obj, "attributes")
	if !aok do return false, "a primitive has no attributes"
	pos_val, has_pos := attrs["POSITION"]
	if !has_pos do return false, "a triangle primitive has no POSITION attribute"
	pos_idx, pok := gltf_int(pos_val)
	if !pok do return false, "POSITION accessor index is not a number"
	pos, rok, msg := gltf_read_floats(ctx.root, ctx.buffers, pos_idx, 3)
	if !rok do return false, msg
	count := len(pos) / 3
	if count == 0 do return false, "a primitive has no points"

	pending: Gltf_Pending
	pending.positions.allocator = context.temp_allocator
	pending.targets.allocator = context.temp_allocator
	pending.indices.allocator = context.temp_allocator
	pending.uvs.allocator = context.temp_allocator
	pending.face_smooth.allocator = context.temp_allocator
	pending.target_names.allocator = context.temp_allocator
	pending.skin_bones.allocator = context.temp_allocator
	pending.skin_weights.allocator = context.temp_allocator
	flip := gltf_det3(world) < 0
	for i in 0 ..< count {
		p := scene.Vec3{pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]}
		append(&pending.positions, gltf_transform_point(world, p))
	}
	// Indices: explicit or trivially sequential.
	if iv, has_i := prim_obj["indices"]; has_i {
		idx, iok := gltf_int(iv)
		if !iok do return false, "primitive indices is not an accessor number"
		vals, uok, umsg := gltf_read_u32(ctx.root, ctx.buffers, idx)
		if !uok do return false, umsg
		pending.indices = make([dynamic]u32, 0, len(vals), context.temp_allocator)
		for v in vals do append(&pending.indices, v)
	} else {
		pending.indices = make([dynamic]u32, 0, count, context.temp_allocator)
		for i in 0 ..< count do append(&pending.indices, u32(i))
	}
	if len(pending.indices) % 3 != 0 do return false, "triangle indices are not a multiple of 3"
	for v in pending.indices do if int(v) >= count do return false, "a triangle index names a point that is not there"
	// NORMAL: per-face smooth/flat follows whether the corner normals agree with the face.
	if nv, has_n := attrs["NORMAL"]; has_n {
		nidx, nok := gltf_int(nv)
		if !nok do return false, "NORMAL accessor index is not a number"
		normals, nrok, nmsg := gltf_read_floats(ctx.root, ctx.buffers, nidx, 3)
		if !nrok do return false, nmsg
		if len(normals) / 3 != count do return false, "NORMAL count does not match POSITION"
		for t := 0; t + 2 < len(pending.indices); t += 3 {
			i0, i1, i2 := pending.indices[t], pending.indices[t + 1], pending.indices[t + 2]
			p0 := scene.Vec3{pos[int(i0) * 3], pos[int(i0) * 3 + 1], pos[int(i0) * 3 + 2]}
			p1 := scene.Vec3{pos[int(i1) * 3], pos[int(i1) * 3 + 1], pos[int(i1) * 3 + 2]}
			p2 := scene.Vec3{pos[int(i2) * 3], pos[int(i2) * 3 + 1], pos[int(i2) * 3 + 2]}
			fn := gltf_cross(p1 - p0, p2 - p0)
			fl := gltf_len(fn)
			smooth := true
			if fl > 1e-12 {
				un := scene.Vec3{fn.x / fl, fn.y / fl, fn.z / fl}
				flat := true
				for vi in ([3]u32{i0, i1, i2}) {
					n := scene.Vec3{normals[int(vi) * 3], normals[int(vi) * 3 + 1], normals[int(vi) * 3 + 2]}
					nl := gltf_len(n)
					if nl < 1e-9 || gltf_dot(scene.Vec3{n.x / nl, n.y / nl, n.z / nl}, un) < 0.9995 {
						flat = false
						break
					}
				}
				smooth = !flat
			}
			append(&pending.face_smooth, smooth)
		}
		pending.smooth = true
	}
	if flip {
		for i := 0; i + 2 < len(pending.indices); i += 3 {
			pending.indices[i + 1], pending.indices[i + 2] = pending.indices[i + 2], pending.indices[i + 1]
		}
	}
	if tuv, has_uv := attrs["TEXCOORD_0"]; has_uv {
		uv_idx, uok := gltf_int(tuv)
		if !uok do return false, "TEXCOORD_0 accessor index is not a number"
		uvs, vok, vmsg := gltf_read_floats(ctx.root, ctx.buffers, uv_idx, 2)
		if !vok do return false, vmsg
		if len(uvs) / 2 != count do return false, "TEXCOORD_0 count does not match POSITION"
		for i in 0 ..< count do append(&pending.uvs, [2]f32{uvs[i * 2], uvs[i * 2 + 1]})
		pending.has_uv = true
	}
	// Target names live in mesh.extras.targetNames.
	if extras, eok := gltf_field_obj(mesh_obj, "extras"); eok {
		if tn, has := extras["targetNames"]; has {
			if arr, aok := gltf_arr(tn); aok {
				for item in arr {
					if s, sok := gltf_string(item); sok do append(&pending.target_names, s)
				}
			}
		}
	}
	if targets_val, has_targets := prim_obj["targets"]; has_targets {
		targets, tok := gltf_arr(targets_val)
		if !tok do return false, "primitive targets is not an array"
		for t in targets {
			tobj, tok2 := gltf_obj(t)
			if !tok2 do return false, "a morph target is not an object"
			delta: []f32
			if tp, has_tp := tobj["POSITION"]; has_tp {
				tpi, tpok := gltf_int(tp)
				if !tpok do return false, "a morph target POSITION index is not a number"
				d, dok, dmsg := gltf_read_floats(ctx.root, ctx.buffers, tpi, 3)
				if !dok do return false, dmsg
				if len(d) / 3 != count do return false, "morph target POSITION count does not match POSITION"
				delta = d
			}
			frame: [dynamic]scene.Vec3
			frame.allocator = context.temp_allocator
			for i in 0 ..< count {
				local := scene.Vec3{pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]}
				if delta != nil do local += scene.Vec3{delta[i * 3], delta[i * 3 + 1], delta[i * 3 + 2]}
				append(&frame, gltf_transform_point(world, local))
			}
			append(&pending.targets, frame)
		}
	}
	// Skin attributes: keep the four biggest valid influences and normalise them.
	max_set := -1
	has_j: [GLTF_MAX_SKIN_SETS]bool
	has_w: [GLTF_MAX_SKIN_SETS]bool
	for key, _ in attrs {
		if strings.has_prefix(key, "JOINTS_") {
			si, sok := gltf_key_set_index(key, 7)
			if !sok do return false, "a JOINTS attribute name is not a number"
			if si >= GLTF_MAX_SKIN_SETS do return false, "too many skin joint sets"
			has_j[si] = true
			max_set = max(max_set, si)
		} else if strings.has_prefix(key, "WEIGHTS_") {
			si, sok := gltf_key_set_index(key, 8)
			if !sok do return false, "a WEIGHTS attribute name is not a number"
			if si >= GLTF_MAX_SKIN_SETS do return false, "too many skin joint sets"
			has_w[si] = true
			max_set = max(max_set, si)
		}
	}
	if max_set >= 0 {
		if skin_idx < 0 do return false, "skin attributes on a node with no skin"
		joint_count, jcok, jcmsg := gltf_skin_joint_count(ctx, skin_idx)
		if !jcok do return false, jcmsg
		joint_sets: [GLTF_MAX_SKIN_SETS][]u32
		weight_sets: [GLTF_MAX_SKIN_SETS][]f32
		for si in 0 ..= max_set {
			if has_j[si] != has_w[si] do return false, fmt.tprintf("JOINTS_%d and WEIGHTS_%d must be paired", si, si)
			if !has_j[si] do continue
			jv, jok2 := gltf_int(attrs[fmt.tprintf("JOINTS_%d", si)])
			if !jok2 do return false, fmt.tprintf("JOINTS_%d is not an accessor number", si)
			wv, wok2 := gltf_int(attrs[fmt.tprintf("WEIGHTS_%d", si)])
			if !wok2 do return false, fmt.tprintf("WEIGHTS_%d is not an accessor number", si)
			jvals, jrok, jrmsg := gltf_read_joints_set(ctx.root, ctx.buffers, jv, count, si)
			if !jrok do return false, jrmsg
			wvals, wrok, wrmsg := gltf_read_weights_set(ctx.root, ctx.buffers, wv, count, si)
			if !wrok do return false, wrmsg
			joint_sets[si] = jvals
			weight_sets[si] = wvals
		}
		for i in 0 ..< count {
			Cand :: struct { joint: u32, weight: f32 }
			cands: [GLTF_MAX_SKIN_SETS * 4]Cand
			nc := 0
			for si in 0 ..= max_set {
				if !has_j[si] do continue
				for c in 0 ..< 4 {
					j := joint_sets[si][i * 4 + c]
					w := weight_sets[si][i * 4 + c]
					if j >= u32(joint_count) do continue
					if !gltf_finite(w) || !(w > 0) do continue
					cands[nc] = {j, w}
					nc += 1
				}
			}
			keep: [GLTF_MAX_SKIN_SETS * 4]bool
			if nc > 4 {
				for _ in 0 ..< 4 {
					best := -1
					for ci in 0 ..< nc {
						if keep[ci] do continue
						if best < 0 || cands[ci].weight > cands[best].weight do best = ci
					}
					if best >= 0 do keep[best] = true
				}
			} else {
				for ci in 0 ..< nc do keep[ci] = true
			}
			total: f32
			for ci in 0 ..< nc do if keep[ci] do total += cands[ci].weight
			bones_out: [4]u16
			weights_out: [4]f32
			out_i := 0
			if total > 0 {
				for ci in 0 ..< nc {
					if !keep[ci] || out_i >= 4 do continue
					bones_out[out_i] = u16(cands[ci].joint)
					weights_out[out_i] = cands[ci].weight / total
					out_i += 1
				}
			}
			append(&pending.skin_bones, bones_out)
			append(&pending.skin_weights, weights_out)
		}
		pending.has_skin = true
		pending.skin_index = skin_idx
		pending.node_idx = node_idx
		pending.mesh_world = world
	}
	group := ""
	if pv, has := prim_obj["name"]; has do if s, ok := gltf_string(pv); ok do group = s
	if group == "" {
		if mv, has := mesh_obj["name"]; has do if s, ok := gltf_string(mv); ok do group = s
	}
	if group == "" do group = node_name
	if group == "" do group = fmt.tprintf("mesh%d", mesh_idx)
	pending.group = strings.clone(group, context.temp_allocator)
	mi_info, iok, imsg := gltf_primitive_material(ctx, prim_obj)
	if !iok do return false, imsg
	pending.image = mi_info.image
	pending.alpha_cutoff = mi_info.alpha_cutoff
	if !ctx.has_import_color && mi_info.has_color {
		ctx.has_import_color = true
		ctx.import_color = mi_info.color
	}
	append(&ctx.pending, pending)
	return true, ""
}

@(private)
gltf_add_mesh :: proc(ctx: ^Gltf_Context, mesh_idx: int, world: scene.Mat4, node_name: string, node_idx: int, skin_idx: int) -> (ok: bool, message: string) {
	if mesh_idx < 0 || mesh_idx >= len(ctx.meshes) do return false, "a node names a mesh that does not exist"
	mesh_obj, mok := gltf_obj(ctx.meshes[mesh_idx])
	if !mok do return false, "a mesh is not an object"
	prims, pok := gltf_field_arr(mesh_obj, "primitives")
	if !pok do return false, "a mesh has no primitives"
	for pv in prims {
		prim_obj, o := gltf_obj(pv)
		if !o do return false, "a primitive is not an object"
		ok2, msg := gltf_add_primitive(ctx, prim_obj, world, mesh_obj, node_name, mesh_idx, node_idx, skin_idx)
		if !ok2 do return false, msg
	}
	return true, ""
}

@(private)
gltf_visit_node :: proc(ctx: ^Gltf_Context, idx: int, parent: scene.Mat4, depth: int, node_name: string) -> (ok: bool, message: string) {
	if depth > 256 do return false, "node hierarchy is too deep"
	if idx < 0 || idx >= len(ctx.nodes) do return false, "a node index is out of range"
	if ctx.visited[idx] do return false, "node hierarchy is not a tree"
	ctx.visited[idx] = true
	node, nok := gltf_obj(ctx.nodes[idx])
	if !nok do return false, "a node is not an object"
	local, lok, lmsg := gltf_node_local(node)
	if !lok do return false, lmsg
	world := linalg_mat_mul(parent, local)
	name := node_name
	if nv, has := node["name"]; has do if s, sok := gltf_string(nv); sok do name = s
	skin_idx := -1
	if sv, has := node["skin"]; has {
		si, siok := gltf_int(sv)
		if !siok do return false, "a node skin index is not a number"
		skins, skok := gltf_field_arr(ctx.root, "skins")
		if !skok || si < 0 || si >= len(skins) do return false, "node skin index is out of range"
		skin_idx = si
	}
	if mv, has := node["mesh"]; has {
		mi, miok := gltf_int(mv)
		if !miok do return false, "a node mesh index is not a number"
		ok2, msg := gltf_add_mesh(ctx, mi, world, name, idx, skin_idx)
		if !ok2 do return false, msg
	}
	if cv, has := node["children"]; has {
		children, cok := gltf_arr(cv)
		if !cok do return false, "node children is not an array"
		for ch in children {
			ci, ciok := gltf_int(ch)
			if !ciok do return false, "a child node index is not a number"
			ok2, msg := gltf_visit_node(ctx, ci, world, depth + 1, name)
			if !ok2 do return false, msg
		}
	}
	return true, ""
}

@(private)
gltf_split_data_uri :: proc(uri: string) -> (payload: string, ok: bool, message: string) {
	comma := strings.index_byte(uri, ',')
	if comma < 0 do return "", false, "a data URI has no comma"
	head := uri[:comma]
	if !strings.has_suffix(head, ";base64") do return "", false, "only base64 data URIs are supported"
	return uri[comma + 1:], true, ""
}

@(private)
gltf_hex_digit :: proc(c: u8) -> int {
	switch c {
	case '0' ..= '9': return int(c - '0')
	case 'a' ..= 'f': return int(c - 'a') + 10
	case 'A' ..= 'F': return int(c - 'A') + 10
	}
	return -1
}

@(private)
gltf_percent_decode :: proc(s: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	i := 0
	for i < len(s) {
		if s[i] == '%' && i + 2 < len(s) {
			hi := gltf_hex_digit(s[i + 1])
			lo := gltf_hex_digit(s[i + 2])
			if hi >= 0 && lo >= 0 {
				strings.write_byte(&b, u8(hi * 16 + lo))
				i += 3
				continue
			}
		}
		strings.write_byte(&b, s[i])
		i += 1
	}
	return strings.to_string(b)
}

@(private)
gltf_dir_of :: proc(path: string) -> string {
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' do return path[:i + 1]
	}
	return ""
}

@(private)
Gltf_Anim_Path :: enum u8 { Translation, Rotation, Scale }

@(private)
Gltf_Anim_Channel :: struct {
	node:   int,
	path:   Gltf_Anim_Path,
	times:  []f32,
	values: []f32,
	step:   bool,
}

@(private)
gltf_anim_eval :: proc(ch: ^Gltf_Anim_Channel, t: f32) -> (out: [4]f32, ok: bool, message: string) {
	n := len(ch.times)
	if n == 0 do return out, false, "an animation sampler has no keyframes"
	if t <= ch.times[0] {
		comps := 4 if ch.path == .Rotation else 3
		for c in 0 ..< comps do out[c] = ch.values[c]
		return out, true, ""
	}
	if t >= ch.times[n - 1] {
		base := (n - 1) * (4 if ch.path == .Rotation else 3)
		comps := 3 if ch.path != .Rotation else 4
		for c in 0 ..< comps do out[c] = ch.values[base + c]
		return out, true, ""
	}
	lo, hi := 0, n - 1
	for hi - lo > 1 {
		mid := (lo + hi) / 2
		if ch.times[mid] <= t {
			lo = mid
		} else {
			hi = mid
		}
	}
	u := f32(0)
	if !ch.step && ch.times[hi] > ch.times[lo] do u = clamp((t - ch.times[lo]) / (ch.times[hi] - ch.times[lo]), 0, 1)
	comps := 4 if ch.path == .Rotation else 3
	if ch.path == .Rotation {
		q0v := ch.values[lo * 4:lo * 4 + 4]
		q1v := ch.values[hi * 4:hi * 4 + 4]
		q0 := quaternion(w = q0v[3], x = q0v[0], y = q0v[1], z = q0v[2])
		q1 := quaternion(w = q1v[3], x = q1v[0], y = q1v[1], z = q1v[2])
		l0 := math.sqrt(q0.x * q0.x + q0.y * q0.y + q0.z * q0.z + q0.w * q0.w)
		l1 := math.sqrt(q1.x * q1.x + q1.y * q1.y + q1.z * q1.z + q1.w * q1.w)
		if l0 > 1e-12 do q0 = quaternion(w = q0.w / l0, x = q0.x / l0, y = q0.y / l0, z = q0.z / l0)
		if l1 > 1e-12 do q1 = quaternion(w = q1.w / l1, x = q1.x / l1, y = q1.y / l1, z = q1.z / l1)
		q := linalg.quaternion_slerp(q0, q1, u)
		out = {q.x, q.y, q.z, q.w}
		return out, true, ""
	}
	for c in 0 ..< comps {
		out[c] = ch.values[lo * comps + c] * (1 - u) + ch.values[hi * comps + c] * u
	}
	return out, true, ""
}

@(private)
gltf_bake_animations :: proc(ctx: ^Gltf_Context, m: ^scene.Mesh) -> (ok: bool, message: string) {
	if len(m.bones) == 0 || len(m.positions) == 0 do return true, ""
	anims_val, has_anims := ctx.root["animations"]
	if !has_anims do return true, ""
	anims, aok := gltf_arr(anims_val)
	if !aok do return false, "animations is not an array"
	if len(anims) == 0 do return true, ""
	n_nodes := len(ctx.nodes)
	base_t := make([]scene.Vec3, n_nodes, context.temp_allocator)
	base_r := make([]quaternion128, n_nodes, context.temp_allocator)
	base_s := make([]scene.Vec3, n_nodes, context.temp_allocator)
	for nv, ni in ctx.nodes {
		nobj, nok := gltf_obj(nv)
		if !nok do return false, "a node is not an object"
		t, r, s, tok, tmsg := gltf_node_trs(nobj)
		if !tok do return false, tmsg
		base_t[ni], base_r[ni], base_s[ni] = t, r, s
	}
	inv_rest := make([]scene.Mat4, len(m.bones), context.temp_allocator)
	for b, bi in m.bones {
		if !gltf_mat4_finite(b.rest) || abs(gltf_det4(b.rest)) < 1e-12 do return false, "a bone rest matrix is singular"
		inv_rest[bi] = linalg.inverse(b.rest)
	}
	existing_frames := len(m.frames)
	existing_points := 0
	for fr in m.frames do existing_points += len(fr)
	added_frames := 0
	new_names: [dynamic]string
	new_names.allocator = context.temp_allocator
	t_nodes := make([]scene.Vec3, n_nodes, context.temp_allocator)
	r_nodes := make([]quaternion128, n_nodes, context.temp_allocator)
	s_nodes := make([]scene.Vec3, n_nodes, context.temp_allocator)
	worlds := make([]scene.Mat4, n_nodes, context.temp_allocator)
	done := make([]bool, n_nodes, context.temp_allocator)
	stack := make([]int, n_nodes, context.temp_allocator)
	skin_moves := make([]scene.Mat4, len(m.bones), context.temp_allocator)
	for av, ai in anims {
		aobj, aobjok := gltf_obj(av)
		if !aobjok do return false, "an animation is not an object"
		anim_name := ""
		if nv, has := aobj["name"]; has {
			if s, sok := gltf_string(nv); sok do anim_name = s
		}
		if anim_name == "" do anim_name = fmt.tprintf("animation%d", ai)
		channels, cok := gltf_field_arr(aobj, "channels")
		samplers, smok := gltf_field_arr(aobj, "samplers")
		if !cok || !smok do return false, "an animation has no channels or samplers"
		if len(channels) > 4096 do return false, "an animation has too many channels"
		chans: [dynamic]Gltf_Anim_Channel
		chans.allocator = context.temp_allocator
		for cv in channels {
			cobj, cobjok := gltf_obj(cv)
			if !cobjok do return false, "an animation channel is not an object"
			si, siok := gltf_field_int(cobj, "sampler", -1)
			if !siok || si < 0 || si >= len(samplers) do return false, "an animation channel sampler index is out of range"
			target, tok := gltf_field_obj(cobj, "target")
			if !tok do return false, "an animation channel has no target"
			node_i, nok := gltf_field_int(target, "node", -1)
			if !nok || node_i < 0 || node_i >= n_nodes do return false, "an animation channel node index is out of range"
			path_val, has_path := target["path"]
			if !has_path do return false, "an animation channel has no target path"
			pstr, pok := gltf_string(path_val)
			if !pok do return false, "an animation channel target path is not a string"
			path: Gltf_Anim_Path
			comps: int
			switch pstr {
			case "translation": path = .Translation; comps = 3
			case "rotation":    path = .Rotation; comps = 4
			case "scale":       path = .Scale; comps = 3
			case "weights":     continue
			case:               return false, "an animation channel target path is not supported"
			}
			sobj, sobjok := gltf_obj(samplers[si])
			if !sobjok do return false, "an animation sampler is not an object"
			input_idx, iok := gltf_field_int(sobj, "input", -1)
			output_idx, ook := gltf_field_int(sobj, "output", -1)
			if !iok || !ook || input_idx < 0 || output_idx < 0 do return false, "an animation sampler has bad accessor indices"
			step := false
			if iv, has := sobj["interpolation"]; has {
				istr, isok := gltf_string(iv)
				if !isok do return false, "an animation sampler interpolation is not a string"
				switch istr {
				case "LINEAR": step = false
				case "STEP":   step = true
				case:          return false, "animation interpolation is not supported"
				}
			}
			times, tok2, tmsg := gltf_read_floats(ctx.root, ctx.buffers, input_idx, 1)
			if !tok2 do return false, tmsg
			if len(times) == 0 do return false, "an animation sampler has no keyframes"
			if len(times) > 1_000_000 do return false, "an animation sampler has too many keyframes"
			for k in 0 ..< len(times) {
				if !gltf_finite(times[k]) do return false, "an animation keyframe time is not a number"
				if k > 0 && times[k] <= times[k - 1] do return false, "animation keyframe times are not increasing"
			}
			values, vok, vmsg := gltf_read_floats(ctx.root, ctx.buffers, output_idx, comps)
			if !vok do return false, vmsg
			if len(values) != len(times) * comps do return false, "an animation sampler output count does not match its keyframes"
			for v in values do if !gltf_finite(v) do return false, "an animation output has a non-number"
			append(&chans, Gltf_Anim_Channel{node_i, path, times, values, step})
		}
		if len(chans) == 0 do continue
		max_time := f32(0)
		for ch in chans do max_time = max(max_time, ch.times[len(ch.times) - 1])
		allowed_frames := GLTF_MAX_ANIM_FRAMES - added_frames
		point_room := GLTF_MAX_ANIM_POINTS - existing_points - added_frames * len(m.positions)
		if point_room < len(m.positions) do break
		allowed_frames = min(allowed_frames, point_room / len(m.positions))
		if allowed_frames <= 0 do break
		frames_n := 1
		if max_time > 0 {
			limit := f32(GLTF_ANIM_RATE)
			if max_time > f32(allowed_frames - 1) / limit {
				frames_n = allowed_frames
			} else {
				frames_n = int(math.floor_f32(max_time * limit)) + 1
			}
		}
		if frames_n < 1 do frames_n = 1
		if frames_n > allowed_frames do frames_n = allowed_frames
		for n in 0 ..< frames_n {
			t := f32(n) / f32(GLTF_ANIM_RATE)
			copy(t_nodes, base_t)
			copy(r_nodes, base_r)
			copy(s_nodes, base_s)
			for &ch in chans {
				if ch.path == .Translation || ch.path == .Rotation || ch.path == .Scale {
					val, eval_ok, eval_msg := gltf_anim_eval(&ch, t)
					if !eval_ok do return false, eval_msg
					switch ch.path {
					case .Translation: t_nodes[ch.node] = {val[0], val[1], val[2]}
					case .Scale:       s_nodes[ch.node] = {val[0], val[1], val[2]}
					case .Rotation:
						q := quaternion(w = val[3], x = val[0], y = val[1], z = val[2])
						ql := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
						if ql > 1e-12 do q = quaternion(w = q.w / ql, x = q.x / ql, y = q.y / ql, z = q.z / ql)
						else do q = quaternion(w = 1, x = 0, y = 0, z = 0)
						r_nodes[ch.node] = q
					}
				}
			}
			for i in 0 ..< n_nodes do done[i] = false
			for ni in 0 ..< n_nodes {
				if done[ni] do continue
				sp := 0
				cur := ni
				for cur >= 0 && !done[cur] {
					if sp >= n_nodes do return false, "node hierarchy has a cycle"
					stack[sp] = cur
					sp += 1
					cur = ctx.node_parent[cur] if cur < len(ctx.node_parent) else -1
				}
				for k := sp - 1; k >= 0; k -= 1 {
					nd := stack[k]
					local := linalg.matrix4_from_trs(t_nodes[nd], r_nodes[nd], s_nodes[nd])
					p := ctx.node_parent[nd] if nd < len(ctx.node_parent) else -1
					worlds[nd] = local if p < 0 else linalg_mat_mul(worlds[p], local)
					done[nd] = true
				}
			}
			for b, bi in m.bones {
				if ctx.joint_nodes[bi] >= 0 && ctx.joint_nodes[bi] < n_nodes {
					skin_moves[bi] = linalg_mat_mul(worlds[ctx.joint_nodes[bi]], inv_rest[bi])
				} else {
					skin_moves[bi] = gltf_identity()
				}
			}
			frame := make([dynamic]scene.Vec3, 0, len(m.positions))
			for p, pi in m.positions {
				if pi < len(m.skin) {
					sk := m.skin[pi]
					sum: scene.Vec3
					total: f32
					for k in 0 ..< 4 {
						w := sk.weight[k]
						bi := int(sk.bone[k])
						if w <= 0 || bi >= len(m.bones) do continue
						sum += w * gltf_transform_point(skin_moves[bi], p)
						total += w
					}
					append(&frame, sum / total if total > 0 else p)
				} else {
					append(&frame, p)
				}
			}
			append(&m.frames, frame)
			append(&new_names, fmt.tprintf("%s %d", anim_name, n))
			added_frames += 1
		}
	}
	if len(new_names) > 0 {
		if len(m.frame_names) == 0 {
			append(&m.frame_names, strings.clone("base"))
			for k in 0 ..< existing_frames {
				append(&m.frame_names, strings.clone(fmt.tprintf("frame %d", k + 1)))
			}
		}
		for len(m.frame_names) < existing_frames + 1 {
			append(&m.frame_names, strings.clone(fmt.tprintf("frame %d", len(m.frame_names))))
		}
		for name in new_names do append(&m.frame_names, strings.clone(name))
	}
	return true, ""
}

@(private)
gltf_build_skin :: proc(ctx: ^Gltf_Context, skin_idx: int, mesh_world: scene.Mat4, m: ^scene.Mesh) -> (ok: bool, message: string) {
	skins, sok := gltf_field_arr(ctx.root, "skins")
	if !sok do return false, "glTF has no skins"
	if skin_idx < 0 || skin_idx >= len(skins) do return false, "skin index is out of range"
	sobj, sok2 := gltf_obj(skins[skin_idx])
	if !sok2 do return false, "a skin is not an object"
	joints, jok := gltf_field_arr(sobj, "joints")
	if !jok || len(joints) == 0 do return false, "a skin has no joints"
	n := len(joints)
	if n > GLTF_MAX_JOINTS do return false, "a skin has too many joints"
	joint_nodes := make([]int, n, context.temp_allocator)
	joint_pos := make(map[int]int, context.temp_allocator)
	for jv, j in joints {
		ni, niok := gltf_int(jv)
		if !niok || ni < 0 || ni >= len(ctx.nodes) do return false, "a skin joint is not a node index"
		joint_nodes[j] = ni
		joint_pos[ni] = j
	}
	ibm_val, has_ibm := sobj["inverseBindMatrices"]
	if !has_ibm do return false, "a skin has no inverseBindMatrices"
	ibm_idx, iok := gltf_int(ibm_val)
	if !iok do return false, "a skin inverseBindMatrices is not an accessor number"
	ibm_vals, rok, rmsg := gltf_read_floats(ctx.root, ctx.buffers, ibm_idx, 16)
	if !rok do return false, rmsg
	if len(ibm_vals) / 16 != n do return false, "inverse bind matrix count does not match joints"
	inv_ibm := make([]scene.Mat4, n, context.temp_allocator)
	for j in 0 ..< n {
		mat: scene.Mat4
		for c in 0 ..< 4 {
			for r in 0 ..< 4 do mat[c][r] = ibm_vals[j * 16 + c * 4 + r]
		}
		if !gltf_mat4_finite(mat) do return false, "a skin inverse bind matrix has a non-number"
		if abs(gltf_det4(mat)) < 1e-12 do return false, "a skin inverse bind matrix is singular"
		inv := linalg.inverse(mat)
		if !gltf_mat4_finite(inv) do return false, "a skin inverse bind matrix is singular"
		inv_ibm[j] = inv
	}
	// Parent joint for each joint: nearest ancestor that is itself in the skin's joints.
	parent_orig := make([]int, n, context.temp_allocator)
	for j in 0 ..< n do parent_orig[j] = -1
	for j in 0 ..< n {
		cur := ctx.node_parent[joint_nodes[j]] if joint_nodes[j] >= 0 && joint_nodes[j] < len(ctx.node_parent) else -1
		steps := 0
		for cur >= 0 {
			steps += 1
			if steps > len(ctx.nodes) do return false, "skin joint hierarchy has a cycle"
			if pj, has := joint_pos[cur]; has {
				parent_orig[j] = pj
				break
			}
			cur = ctx.node_parent[cur] if cur < len(ctx.node_parent) else -1
		}
	}
	// Stable topological order: parents before children.
	emitted := make([]bool, n, context.temp_allocator)
	order := make([dynamic]int, 0, n, context.temp_allocator)
	for len(order) < n {
		progressed := false
		for j in 0 ..< n {
			if emitted[j] do continue
			p := parent_orig[j]
			if p < 0 || emitted[p] {
				emitted[j] = true
				append(&order, j)
				progressed = true
			}
		}
		if !progressed do return false, "skin joint hierarchy has a cycle"
	}
	remap := make([]u16, n, context.temp_allocator)
	for orig, ni in order do remap[orig] = u16(ni)
	ctx.joint_nodes = make([]int, n, context.temp_allocator)
	for orig, ni in order {
		node_idx := joint_nodes[orig]
		name := ""
		if nobj, nok := gltf_obj(ctx.nodes[node_idx]); nok {
			if nv, has := nobj["name"]; has {
				if str, str_ok := gltf_string(nv); str_ok do name = str
			}
		}
		parent := -1
		if parent_orig[orig] >= 0 do parent = int(remap[parent_orig[orig]])
		rest := linalg_mat_mul(mesh_world, inv_ibm[orig])
		if !gltf_mat4_finite(rest) do return false, "a bone rest matrix has a non-number"
		append(&m.bones, scene.Mesh_Bone{
			name = strings.clone(name),
			parent = parent,
			rest = rest,
			turn = quaternion(w = 1, x = 0, y = 0, z = 0),
		})
		ctx.joint_nodes[ni] = node_idx
	}
	ctx.skin_remap = remap
	ctx.has_skin = true
	return true, ""
}

// Read a .gltf or .glb from bytes. base_dir is used for external .bin URIs.
read_gltf_bytes :: proc(data: []u8, base_dir: string) -> (m: scene.Mesh, ok: bool, message: string) {
	base := meshio_native_path(base_dir)
	json_bytes := data
	bin_chunk: []u8
	if len(data) >= 12 && string(data[:4]) == "glTF" {
		if gltf_le_u32(data, 4) != 2 do return {}, false, "only glTF 2.0 binary files are supported"
		total := int(gltf_le_u32(data, 8))
		if total < 20 || total > len(data) do return {}, false, "the GLB length is past the end of the file"
		at := 12
		have_json := false
		for at + 8 <= total {
			clen := int(gltf_le_u32(data, at))
			ctype := gltf_le_u32(data, at + 4)
			at += 8
			if clen < 0 || at + clen > total do return {}, false, "a GLB chunk runs past the end of the file"
			chunk := data[at:at + clen]
			if ctype == 0x4E4F534A && !have_json {
				json_bytes = chunk
				have_json = true
			} else if ctype == 0x004E4942 && bin_chunk == nil {
				bin_chunk = chunk
			}
			at += clen
			at += (4 - (at % 4)) % 4   // chunks are padded to four bytes
		}
		if !have_json do return {}, false, "the GLB has no JSON chunk"
	}
	// JSON parsers here require NUL padding, while .gltf files and GLB chunks pad with spaces/newlines.
	for len(json_bytes) > 0 {
		c := json_bytes[len(json_bytes) - 1]
		if c == 0 || c == ' ' || c == '\n' || c == '\r' || c == '\t' do json_bytes = json_bytes[:len(json_bytes) - 1]
		else do break
	}
	root_val, jerr := json.parse(json_bytes, .JSON, true, context.temp_allocator)
	if jerr != .None do return {}, false, fmt.tprintf("not valid glTF JSON: %v", jerr)
	root, rok := gltf_obj(root_val)
	if !rok do return {}, false, "the glTF root is not an object"

	// Resolve buffers: embedded base64, GLB binary chunk, or side files.
	buffers: [dynamic]Gltf_Buffer
	buffers.allocator = context.temp_allocator
	buf_arr, has_buffers := gltf_field_arr(root, "buffers")
	if !has_buffers do return {}, false, "glTF has no buffers"
	bin_used := false
	for bv in buf_arr {
		bobj, bok := gltf_obj(bv)
		if !bok do return {}, false, "a buffer is not an object"
		declared, dok := gltf_field_int(bobj, "byteLength", -1)
		if !dok || declared < 0 do return {}, false, "a buffer has no byteLength"
		bdata: []u8
		has_uri := false
		uri := ""
		if uv, has := bobj["uri"]; has {
			has_uri = true
			s, sok := gltf_string(uv)
			if !sok do return {}, false, "a buffer uri is not a string"
			uri = s
		}
		if has_uri {
			if strings.has_prefix(uri, "data:") {
				payload, pok, pmsg := gltf_split_data_uri(uri)
				if !pok do return {}, false, pmsg
				decoded, derr := base64.decode(payload, base64.DEC_TABLE, context.temp_allocator)
				if derr != nil do return {}, false, "a base64 buffer is damaged"
				bdata = decoded
			} else {
				decoded := meshio_native_path(gltf_percent_decode(uri))
				path := decoded
				if !strings.has_prefix(path, "/") && !strings.has_prefix(path, "\\") do path = strings.concatenate({base, decoded}, context.temp_allocator)
				file_data, ferr := os.read_entire_file(path, context.temp_allocator)
				if ferr != nil do return {}, false, fmt.tprintf("could not read buffer %s", uri)
				bdata = file_data
			}
		} else {
			if bin_chunk == nil || bin_used do return {}, false, "a buffer has no uri and there is no GLB binary chunk"
			bin_used = true
			bdata = bin_chunk
		}
		if declared > len(bdata) do return {}, false, "a buffer is shorter than its byteLength"
		append(&buffers, Gltf_Buffer{bdata, declared})
	}

	// Nodes and meshes.
	meshes, has_meshes := gltf_field_arr(root, "meshes")
	if !has_meshes do return {}, false, "glTF has no meshes"
	nodes, has_nodes := gltf_field_arr(root, "nodes")
	ctx := Gltf_Context{root = root, buffers = buffers[:], meshes = meshes, nodes = nodes}
	ctx.pending.allocator = context.temp_allocator
	ctx.node_parent = make([]int, len(nodes), context.temp_allocator)
	for i in 0 ..< len(nodes) do ctx.node_parent[i] = -1
	for nv, ni in nodes {
		nobj, nok := gltf_obj(nv)
		if !nok do continue
		if cv, has := nobj["children"]; has {
			if carr, cok := gltf_arr(cv); cok {
				for ch in carr {
					if ci, ciok := gltf_int(ch); ciok && ci >= 0 && ci < len(nodes) do ctx.node_parent[ci] = ni
				}
			}
		}
	}
	if has_nodes {
		ctx.visited = make([]bool, len(nodes), context.temp_allocator)
		roots: [dynamic]int
		roots.allocator = context.temp_allocator
		scenes, has_scenes := gltf_field_arr(root, "scenes")
		if has_scenes && len(scenes) > 0 {
			si, siok := gltf_field_int(root, "scene", 0)
			if !siok || si < 0 || si >= len(scenes) do return {}, false, "the default scene index is out of range"
			sobj, sok := gltf_obj(scenes[si])
			if !sok do return {}, false, "a scene is not an object"
			sn, snok := gltf_field_arr(sobj, "nodes")
			if !snok do return {}, false, "a scene has no nodes"
			for n in sn {
				ni, niok := gltf_int(n)
				if !niok do return {}, false, "a scene node index is not a number"
				append(&roots, ni)
			}
		} else {
			parent_of := make([]bool, len(nodes), context.temp_allocator)
			for nv in nodes {
				if nobj, ok2 := gltf_obj(nv); ok2 {
					if cv, has := nobj["children"]; has {
						if carr, cok := gltf_arr(cv); cok {
							for ch in carr {
								ci, ciok := gltf_int(ch)
								if ciok && ci >= 0 && ci < len(parent_of) do parent_of[ci] = true
							}
						}
					}
				}
			}
			for i in 0 ..< len(nodes) do if !parent_of[i] do append(&roots, i)
		}
		for r in roots {
			ok2, msg := gltf_visit_node(&ctx, r, gltf_identity(), 0, "")
			if !ok2 do return {}, false, msg
		}
	} else {
		for mesh_idx in 0 ..< len(meshes) {
			ok2, msg := gltf_add_mesh(&ctx, mesh_idx, gltf_identity(), "", -1, -1)
			if !ok2 do return {}, false, msg
		}
	}
	if len(ctx.pending) == 0 do return {}, false, "no triangle primitives were found"

	// Skinned primitives share one skeleton on a Mesh.
	skin_idx := -1
	skin_world: scene.Mat4
	for p in ctx.pending {
		if !p.has_skin do continue
		if skin_idx < 0 {
			skin_idx = p.skin_index
			skin_world = p.mesh_world
		} else if p.skin_index != skin_idx {
			return {}, false, "only one skin per mesh is supported"
		}
	}
	if skin_idx >= 0 {
		sok, smsg := gltf_build_skin(&ctx, skin_idx, skin_world, &m)
		if !sok {
			scene.mesh_destroy(&m)
			return {}, false, smsg
		}
	}

	// Assemble the scene mesh: one group per pending primitive/mesh, morph targets as frames.
	max_targets := 0
	for p in ctx.pending do max_targets = max(max_targets, len(p.targets))
	has_names := false
	names: [dynamic]string
	names.allocator = context.temp_allocator
	for t in 0 ..< max_targets {
		name := ""
		for p in ctx.pending do if t < len(p.target_names) && p.target_names[t] != "" {
			name = p.target_names[t]
			break
		}
		if name != "" do has_names = true
		append(&names, name)
	}
	if has_names {
		append(&m.frame_names, strings.clone("base"))
		for t in 0 ..< max_targets {
			name := names[t]
			if name == "" do name = fmt.tprintf("frame %d", t + 1)
			append(&m.frame_names, strings.clone(name))
		}
	}
	for p in ctx.pending {
		gi := len(m.groups)
		append(&m.groups, strings.clone(p.group))
		append(&m.group_images, strings.clone(p.image))
		append(&m.group_alpha_cutoff, p.alpha_cutoff)
		base := u32(len(m.positions))
		for pt in p.positions do append(&m.positions, pt)
		if ctx.has_skin {
			if p.has_skin {
				for vi in 0 ..< len(p.positions) {
					out: scene.Mesh_Skin
					if vi < len(p.skin_bones) && vi < len(p.skin_weights) {
						raw := p.skin_bones[vi]
						for k in 0 ..< 4 {
							bi := raw[k]
							out.weight[k] = p.skin_weights[vi][k]
							out.bone[k] = ctx.skin_remap[bi] if int(bi) < len(ctx.skin_remap) else 0
						}
					}
					append(&m.skin, out)
				}
			} else {
				for _ in 0 ..< len(p.positions) do append(&m.skin, scene.Mesh_Skin{})
			}
		}
		for i := 0; i + 2 < len(p.indices); i += 3 {
			first := u32(len(m.corners))
			idx := [3]u32{p.indices[i], p.indices[i + 1], p.indices[i + 2]}
			for k in 0 ..< 3 {
				uv: [2]f32
				if p.has_uv && int(idx[k]) < len(p.uvs) do uv = p.uvs[idx[k]]
				append(&m.corners, scene.Mesh_Corner{base + idx[k], uv})
			}
			smooth := p.smooth
			tri := i / 3
			if tri < len(p.face_smooth) do smooth = p.face_smooth[tri]
			append(&m.faces, scene.Mesh_Face{first, 3, u16(gi), smooth})
		}
	}
	for t in 0 ..< max_targets {
		frame: [dynamic]scene.Vec3
		for p in ctx.pending {
			if t < len(p.targets) {
				for pt in p.targets[t] do append(&frame, pt)
			} else {
				for pt in p.positions do append(&frame, pt)
			}
		}
		append(&m.frames, frame)
	}
	if ctx.has_skin && len(m.bones) > 0 {
		bok, bmsg := gltf_bake_animations(&ctx, &m)
		if !bok {
			scene.mesh_destroy(&m)
			return {}, false, bmsg
		}
	}
	m.import_color = ctx.import_color
	m.has_import_color = ctx.has_import_color
	m.version += 1
	return m, true, ""
}

@(private)
gltf_uri_encode :: proc(s: string, allocator := context.temp_allocator) -> string {
	// Escape characters that would break a JSON string or URI; model names are short.
	b := strings.builder_make(allocator)
	for ch in transmute([]u8)s {
		switch ch {
		case '\\': strings.write_string(&b, "\\\\")
		case '"': strings.write_string(&b, "\\\"")
		case '\n': strings.write_string(&b, "\\n")
		case '\r': strings.write_string(&b, "\\r")
		case '\t': strings.write_string(&b, "\\t")
		case: 
			if ch < 0x20 do fmt.sbprintf(&b, "\\u%04x", ch)
			else do strings.write_byte(&b, ch)
		}
	}
	return strings.to_string(b)
}

@(private)
gltf_json_string :: proc(s: string) -> string {
	// Reuse the JSON escaper for embedding names.
	return gltf_uri_encode(s)
}

@(private)
gltf_put_u32_le :: proc(out: ^[dynamic]u8, v: u32) {
	append(out, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
gltf_put_u16_le :: proc(out: ^[dynamic]u8, v: u16) {
	append(out, u8(v), u8(v >> 8))
}

@(private)
gltf_put_f32_le :: proc(out: ^[dynamic]u8, v: f32) {
	gltf_put_u32_le(out, transmute(u32)v)
}

@(private)
gltf_pad4 :: proc(out: ^[dynamic]u8, pad_byte: u8 = 0) {
	for len(out^) % 4 != 0 do append(out, pad_byte)
}

// Write a .glb from a mesh. Each group becomes a mesh/primitive; frames become morph targets.
write_glb :: proc(m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil) -> (bytes: []u8, ok: bool, message: string) {
	if len(m.faces) == 0 do return nil, false, "no faces to write"
	for f, fi in m.frames do if len(f) != len(m.positions) do return nil, false, fmt.tprintf("animation frame %d does not match the model's points", fi + 1)
	// Gather vertices/indices per group.
	Group_Part :: struct {
		name:      string,
		group:     int,
		positions: [dynamic]scene.Vec3,
		uvs:       [dynamic][2]f32,
		normals:   [dynamic]scene.Vec3,
		indices:   [dynamic]u32,
		old_vertex: [dynamic]u32,
		image_bytes: []u8,
		image_mime:  string,
		has_image:   bool,
		alpha_cutoff: f32,
	}
	parts: [dynamic]Group_Part
	parts.allocator = context.temp_allocator
	max_corners := 0
	for f in m.faces do max_corners = max(max_corners, int(f.count))
	tri_buf := make([]u32, max(0, max_corners - 2) * 3, context.temp_allocator)
	part_of := make(map[int]int, context.temp_allocator)
	for f in m.faces {
		gi := int(f.group)
		pi, has := part_of[gi]
		if !has {
			pi = len(parts)
			part_of[gi] = pi
			p: Group_Part
			p.positions.allocator = context.temp_allocator
			p.uvs.allocator = context.temp_allocator
			p.normals.allocator = context.temp_allocator
			p.indices.allocator = context.temp_allocator
			p.old_vertex.allocator = context.temp_allocator
			name := "mesh"
			if gi < len(m.groups) && m.groups[gi] != "" do name = m.groups[gi]
			p.name = name
			p.group = gi
			if gi < len(m.group_alpha_cutoff) do p.alpha_cutoff = m.group_alpha_cutoff[gi]
			append(&parts, p)
		}
		p := &parts[pi]
	}
	// Smooth vertex normals average the smooth faces at each point; flat faces use their own.
	face_normals := make([]scene.Vec3, len(m.faces), context.temp_allocator)
	smooth_acc := make([]scene.Vec3, len(m.positions), context.temp_allocator)
	for f, fi in m.faces {
		fn := scene.mesh_face_normal(m, fi)
		if gltf_len(fn) < 1e-9 do fn = {0, 1, 0}   // glTF wants unit normals, even on a face with no area
		face_normals[fi] = fn
		if f.smooth {
			for k in 0 ..< f.count {
				v := m.corners[f.first + k].vertex
				smooth_acc[v].x += fn.x
				smooth_acc[v].y += fn.y
				smooth_acc[v].z += fn.z
			}
		}
	}
	for &n in smooth_acc {
		l := gltf_len(n)
		if l > 1e-9 {
			n.x /= l; n.y /= l; n.z /= l
		} else {
			n = {}
		}
	}
	// Vertex dedup key: group, point, texture position, normal and smooth/flat side.
	V_Key :: struct {
		group:  int,
		vertex: u32,
		u, v:   f32,
		nx, ny, nz: f32,
		smooth: bool,
	}
	vmap := make(map[V_Key]u32, context.temp_allocator)
	for f, fi in m.faces {
		gi := int(f.group)
		pi := part_of[gi]
		p := &parts[pi]
		fn := face_normals[fi]
		tn := scene.mesh_face_triangles(m, m.positions[:], f, tri_buf)
		for ti in 0 ..< tn {
			for k in 0 ..< 3 {
				ci := tri_buf[ti * 3 + k]
				c := m.corners[ci]
				nrm := fn
				if f.smooth {
					nrm = smooth_acc[c.vertex]
					if gltf_len(nrm) < 1e-9 do nrm = fn
				}
				vk := V_Key{gi, c.vertex, c.uv.x, c.uv.y, nrm.x, nrm.y, nrm.z, f.smooth}
				li, has := vmap[vk]
				if !has {
					li = u32(len(p.positions))
					vmap[vk] = li
					append(&p.positions, m.positions[c.vertex])
					append(&p.uvs, c.uv)
					append(&p.normals, nrm)
					append(&p.old_vertex, c.vertex)
				}
				append(&p.indices, li)
			}
		}
	}
	if len(parts) == 0 do return nil, false, "no triangle faces to write"
	// Resolve each group's picture into bytes to embed as a bufferView image.
	for &p in parts {
		img := m.group_images[p.group] if p.group >= 0 && p.group < len(m.group_images) else ""
		if img == "" do continue
		data: []u8
		mime := "image/png"
		if strings.has_prefix(img, "data:") {
			comma := strings.index_byte(img, ',')
			if comma < 0 do continue
			head := img[:comma]
			if !strings.has_suffix(head, ";base64") do continue
			semi := strings.index_byte(head, ';')
			if semi > 5 do mime = head[5:semi]
			decoded, derr := base64.decode(img[comma + 1:], base64.DEC_TABLE, context.temp_allocator)
			if derr != nil || len(decoded) == 0 do continue
			data = decoded
		} else {
			gname := m.groups[p.group] if p.group >= 0 && p.group < len(m.groups) else p.name
			resolved := texture.resolve_mesh_image(m.source, gname, img)
			if resolved == "" do continue
			resolved = meshio_native_path(resolved)
			file_data, ferr := os.read_entire_file(resolved, context.temp_allocator)
			if ferr != nil || len(file_data) == 0 do continue
			data = file_data
			lower := strings.to_lower(resolved, context.temp_allocator)
			if strings.has_suffix(lower, ".jpg") || strings.has_suffix(lower, ".jpeg") do mime = "image/jpeg"
			else if strings.has_suffix(lower, ".tga") do mime = "image/x-tga"
			else if strings.has_suffix(lower, ".bmp") do mime = "image/bmp"
		}
		if mime != "image/png" && mime != "image/jpeg" {
			// glTF images must be PNG or JPEG; Quake skins are TGA.
			tex, tok, _ := texture.texture_load(img if strings.has_prefix(img, "data:") else texture.resolve_mesh_image(m.source, m.groups[p.group] if p.group < len(m.groups) else p.name, img))
			if !tok do continue
			png_data, pok := texture.texture_png(tex)
			if !pok do continue
			data, mime = png_data, "image/png"
		}
		p.image_bytes = data
		p.image_mime = mime
		p.has_image = true
	}
	bin: [dynamic]u8
	bin.allocator = context.temp_allocator
	acc_s: [dynamic]string
	view_s: [dynamic]string
	mesh_s: [dynamic]string
	node_s: [dynamic]string
	mat_s: [dynamic]string
	tex_s: [dynamic]string
	img_s: [dynamic]string
	acc_s.allocator = context.temp_allocator
	view_s.allocator = context.temp_allocator
	mesh_s.allocator = context.temp_allocator
	node_s.allocator = context.temp_allocator
	mat_s.allocator = context.temp_allocator
	tex_s.allocator = context.temp_allocator
	img_s.allocator = context.temp_allocator
	has_factor := false
	factor := scene.Vec3{}
	if c, cok := material_color.?; cok {
		factor = c
		has_factor = true
	} else if m.has_import_color {
		factor = m.import_color
		has_factor = true
	}
	acc_count, view_count := 0, 0
	add_view :: proc(view_s: ^[dynamic]string, view_count: ^int, off, byte_len, target: int) -> int {
		append(view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d,\"target\":%d}}", off, byte_len, target, allocator = context.temp_allocator))
		idx := view_count^
		view_count^ += 1
		return idx
	}
	add_acc :: proc(acc_s: ^[dynamic]string, acc_count: ^int, bv: int, count: int, typ: string, comp: int, minmax: string) -> int {
		append(acc_s, fmt.aprintf("{{\"bufferView\":%d,\"componentType\":%d,\"count\":%d,\"type\":\"%s\"%s}}", bv, comp, count, typ, minmax, allocator = context.temp_allocator))
		idx := acc_count^
		acc_count^ += 1
		return idx
	}
	for p, pi in parts {
		// POSITION
		gltf_pad4(&bin)
		off := len(bin)
		lo, hi := scene.Vec3{1e30, 1e30, 1e30}, scene.Vec3{-1e30, -1e30, -1e30}
		for pos in p.positions {
			gltf_put_f32_le(&bin, pos.x); gltf_put_f32_le(&bin, pos.y); gltf_put_f32_le(&bin, pos.z)
			lo.x = min(lo.x, pos.x); lo.y = min(lo.y, pos.y); lo.z = min(lo.z, pos.z)
			hi.x = max(hi.x, pos.x); hi.y = max(hi.y, pos.y); hi.z = max(hi.z, pos.z)
		}
		bv_pos := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
		mm := fmt.tprintf(",\"min\":[%v,%v,%v],\"max\":[%v,%v,%v]", lo.x, lo.y, lo.z, hi.x, hi.y, hi.z)
		apos := add_acc(&acc_s, &acc_count, bv_pos, len(p.positions), "VEC3", 5126, mm)
		// TEXCOORD_0
		gltf_pad4(&bin)
		off = len(bin)
		for uv in p.uvs { gltf_put_f32_le(&bin, uv.x); gltf_put_f32_le(&bin, uv.y) }
		bv_uv := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
		auv := add_acc(&acc_s, &acc_count, bv_uv, len(p.uvs), "VEC2", 5126, "")
		// NORMAL
		gltf_pad4(&bin)
		off = len(bin)
		for n in p.normals {
			gltf_put_f32_le(&bin, n.x); gltf_put_f32_le(&bin, n.y); gltf_put_f32_le(&bin, n.z)
		}
		bv_norm := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
		anorm := add_acc(&acc_s, &acc_count, bv_norm, len(p.normals), "VEC3", 5126, "")
		// JOINTS_0 / WEIGHTS_0 for rigged meshes.
		ajoints, aweights := -1, -1
		if len(m.bones) > 0 {
			gltf_pad4(&bin)
			off = len(bin)
			for old_v in p.old_vertex {
				sk: scene.Mesh_Skin
				if int(old_v) < len(m.skin) do sk = m.skin[old_v]
				for k in 0 ..< 4 do gltf_put_u16_le(&bin, sk.bone[k])
			}
			bv_joints := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			ajoints = add_acc(&acc_s, &acc_count, bv_joints, len(p.positions), "VEC4", 5123, "")
			gltf_pad4(&bin)
			off = len(bin)
			for old_v in p.old_vertex {
				sk: scene.Mesh_Skin
				if int(old_v) < len(m.skin) do sk = m.skin[old_v]
				for k in 0 ..< 4 do gltf_put_f32_le(&bin, sk.weight[k])
			}
			bv_weights := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			aweights = add_acc(&acc_s, &acc_count, bv_weights, len(p.positions), "VEC4", 5126, "")
		}
		// indices (uint32)
		gltf_pad4(&bin)
		off = len(bin)
		for idx in p.indices do gltf_put_u32_le(&bin, idx)
		bv_idx := add_view(&view_s, &view_count, off, len(bin) - off, 34963)
		aidx := add_acc(&acc_s, &acc_count, bv_idx, len(p.indices), "SCALAR", 5125, "")
		// Morph targets.
		target_json: [dynamic]string
		target_json.allocator = context.temp_allocator
		for frame in m.frames do if len(m.bones) == 0 {
			gltf_pad4(&bin)
			off = len(bin)
			dlo, dhi := scene.Vec3{1e30, 1e30, 1e30}, scene.Vec3{-1e30, -1e30, -1e30}
			for old_v in p.old_vertex {
				d := frame[old_v] - m.positions[old_v]
				gltf_put_f32_le(&bin, d.x); gltf_put_f32_le(&bin, d.y); gltf_put_f32_le(&bin, d.z)
				dlo.x = min(dlo.x, d.x); dlo.y = min(dlo.y, d.y); dlo.z = min(dlo.z, d.z)
				dhi.x = max(dhi.x, d.x); dhi.y = max(dhi.y, d.y); dhi.z = max(dhi.z, d.z)
			}
			bv_t := add_view(&view_s, &view_count, off, len(bin) - off, 34962)
			dmm := fmt.tprintf(",\"min\":[%v,%v,%v],\"max\":[%v,%v,%v]", dlo.x, dlo.y, dlo.z, dhi.x, dhi.y, dhi.z)
			at := add_acc(&acc_s, &acc_count, bv_t, len(p.positions), "VEC3", 5126, dmm)
			append(&target_json, fmt.aprintf("{{\"POSITION\":%d}}", at, allocator = context.temp_allocator))
		}
		// Material, embedded image and alpha cutout for this group.
		mat_idx := -1
		tex_idx := -1
		if p.has_image {
			gltf_pad4(&bin)
			img_off := len(bin)
			append(&bin, ..p.image_bytes)
			append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", img_off, len(p.image_bytes), allocator = context.temp_allocator))
			img_bv := view_count
			view_count += 1
			img_idx := len(img_s)
			append(&img_s, fmt.aprintf("{{\"bufferView\":%d,\"mimeType\":\"%s\"}}", img_bv, gltf_json_string(p.image_mime), allocator = context.temp_allocator))
			tex_idx = len(tex_s)
			append(&tex_s, fmt.aprintf("{{\"source\":%d}}", img_idx, allocator = context.temp_allocator))
		}
		if p.has_image || p.alpha_cutoff > 0 || has_factor {
			mb := strings.builder_make(context.temp_allocator)
			strings.write_string(&mb, "{\"pbrMetallicRoughness\":{")
			if has_factor {
				fmt.sbprintf(&mb, "\"baseColorFactor\":[%v,%v,%v,1]", clamp(factor.x, 0, 1), clamp(factor.y, 0, 1), clamp(factor.z, 0, 1))
			}
			if p.has_image {
				if has_factor do strings.write_byte(&mb, ',')
				fmt.sbprintf(&mb, "\"baseColorTexture\":{{\"index\":%d}}", tex_idx)
			}
			strings.write_byte(&mb, '}')
			if p.alpha_cutoff > 0 do fmt.sbprintf(&mb, ",\"alphaMode\":\"MASK\",\"alphaCutoff\":%v", clamp(p.alpha_cutoff, 0, 1))
			strings.write_byte(&mb, '}')
			mat_idx = len(mat_s)
			append(&mat_s, strings.to_string(mb))
		}
		// Mesh JSON.
		mj := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&mj, "{{\"name\":\"%s\",\"primitives\":[{{\"attributes\":{{\"POSITION\":%d,\"TEXCOORD_0\":%d,\"NORMAL\":%d", gltf_json_string(p.name), apos, auv, anorm)
		if len(m.bones) > 0 do fmt.sbprintf(&mj, ",\"JOINTS_0\":%d,\"WEIGHTS_0\":%d", ajoints, aweights)
		fmt.sbprintf(&mj, "}},\"indices\":%d", aidx)
		if mat_idx >= 0 do fmt.sbprintf(&mj, ",\"material\":%d", mat_idx)
		names_json := ""
		if len(target_json) > 0 {
			strings.write_string(&mj, ",\"targets\":[")
			for idx, ti in target_json {
				if ti > 0 do strings.write_string(&mj, ",")
				strings.write_string(&mj, idx)
			}
			strings.write_string(&mj, "]")
			// targetNames from frame_names[1..] when present.
			names_b := strings.builder_make(context.temp_allocator)
			any_name := false
			for k in 0 ..< len(m.frames) {
				name := ""
				if k + 1 < len(m.frame_names) do name = m.frame_names[k + 1]
				else if k < len(m.frame_names) do name = m.frame_names[k]
				if name != "" do any_name = true
				if k > 0 do strings.write_string(&names_b, ",")
				fmt.sbprintf(&names_b, "\"%s\"", gltf_json_string(name))
			}
			if any_name {
				names_json = fmt.aprintf(",\"extras\":{{\"targetNames\":[%s]}}", strings.to_string(names_b), allocator = context.temp_allocator)
			}
		}
		strings.write_string(&mj, "}]")
		if names_json != "" do strings.write_string(&mj, names_json)
		strings.write_string(&mj, "}")
		append(&mesh_s, strings.to_string(mj))
		if len(m.bones) > 0 {
			append(&node_s, fmt.aprintf("{{\"mesh\":%d,\"name\":\"%s\",\"skin\":0}}", pi, gltf_json_string(p.name), allocator = context.temp_allocator))
		} else {
			append(&node_s, fmt.aprintf("{{\"mesh\":%d,\"name\":\"%s\"}}", pi, gltf_json_string(p.name), allocator = context.temp_allocator))
		}
	}
	// Skin: inverse bind matrices and joint nodes with local TRS from rest.
	joint_s: [dynamic]string
	joint_s.allocator = context.temp_allocator
	skin_ibm_acc := -1
	if len(m.bones) > 0 {
		part_count := len(parts)
		children: [dynamic][dynamic]int
		children.allocator = context.temp_allocator
		for _ in 0 ..< len(m.bones) {
			c: [dynamic]int
			c.allocator = context.temp_allocator
			append(&children, c)
		}
		for b, bi in m.bones do if b.parent >= 0 do append(&children[b.parent], part_count + bi)
		for b, bi in m.bones {
			local := b.rest
			if b.parent >= 0 do local = linalg_mat_mul(linalg.inverse(m.bones[b.parent].rest), b.rest)
			t, r, sc, dok := gltf_decompose_trs(local)
			if !dok do return nil, false, "a bone rest matrix could not be decomposed"
			jb := strings.builder_make(context.temp_allocator)
			fmt.sbprintf(&jb, "{{\"name\":\"%s\",\"translation\":[%v,%v,%v],\"rotation\":[%v,%v,%v,%v],\"scale\":[%v,%v,%v]",
				gltf_json_string(b.name), t.x, t.y, t.z, r.x, r.y, r.z, r.w, sc.x, sc.y, sc.z)
			if len(children[bi]) > 0 {
				strings.write_string(&jb, ",\"children\":[")
				for ch, ci in children[bi] {
					if ci > 0 do strings.write_byte(&jb, ',')
					fmt.sbprintf(&jb, "%d", ch)
				}
				strings.write_byte(&jb, ']')
			}
			strings.write_byte(&jb, '}')
			append(&joint_s, strings.to_string(jb))
		}
		gltf_pad4(&bin)
		ibm_off := len(bin)
		for b in m.bones {
			if !gltf_mat4_finite(b.rest) || abs(gltf_det4(b.rest)) < 1e-12 do return nil, false, "a bone rest matrix is singular"
			inv := linalg.inverse(b.rest)
			if !gltf_mat4_finite(inv) do return nil, false, "a bone rest matrix is singular"
			for col in 0 ..< 4 {
				for row in 0 ..< 4 do gltf_put_f32_le(&bin, inv[col][row])
			}
		}
		append(&view_s, fmt.aprintf("{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", ibm_off, len(bin) - ibm_off, allocator = context.temp_allocator))
		ibm_bv := view_count
		view_count += 1
		skin_ibm_acc = add_acc(&acc_s, &acc_count, ibm_bv, len(m.bones), "MAT4", 5126, "")
	}
	// Final JSON.
	j := strings.builder_make(context.temp_allocator)
	strings.write_string(&j, "{\"asset\":{\"version\":\"2.0\",\"generator\":\"odinray\"},\"scene\":0,\"scenes\":[{\"nodes\":[")
	for i in 0 ..< len(parts) {
		if i > 0 do strings.write_string(&j, ",")
		fmt.sbprintf(&j, "%d", i)
	}
	if len(m.bones) > 0 {
		for b, bi in m.bones {
			if b.parent >= 0 do continue
			strings.write_byte(&j, ',')
			fmt.sbprintf(&j, "%d", len(parts) + bi)
		}
	}
	strings.write_string(&j, "]}],\"nodes\":[")
	first_node := true
	for s2 in node_s {
		if !first_node do strings.write_byte(&j, ',')
		first_node = false
		strings.write_string(&j, s2)
	}
	for s2 in joint_s {
		if !first_node do strings.write_byte(&j, ',')
		first_node = false
		strings.write_string(&j, s2)
	}
	strings.write_string(&j, "],\"meshes\":[")
	for s, i in mesh_s {
		if i > 0 do strings.write_string(&j, ",")
		strings.write_string(&j, s)
	}
	strings.write_string(&j, "]")
	if len(mat_s) > 0 {
		strings.write_string(&j, ",\"materials\":[")
		for s2, i in mat_s {
			if i > 0 do strings.write_string(&j, ",")
			strings.write_string(&j, s2)
		}
		strings.write_string(&j, "],\"textures\":[")
		for s2, i in tex_s {
			if i > 0 do strings.write_string(&j, ",")
			strings.write_string(&j, s2)
		}
		strings.write_string(&j, "],\"images\":[")
		for s2, i in img_s {
			if i > 0 do strings.write_string(&j, ",")
			strings.write_string(&j, s2)
		}
		strings.write_string(&j, "]")
	}
	if len(m.bones) > 0 {
		strings.write_string(&j, ",\"skins\":[{\"name\":\"skin\",\"joints\":[")
		for b, bi in m.bones {
			if bi > 0 do strings.write_byte(&j, ',')
			fmt.sbprintf(&j, "%d", len(parts) + bi)
		}
		strings.write_string(&j, "],\"inverseBindMatrices\":")
		fmt.sbprintf(&j, "%d}]", skin_ibm_acc)
	}
	strings.write_string(&j, ",\"accessors\":[")
	for s, i in acc_s {
		if i > 0 do strings.write_string(&j, ",")
		strings.write_string(&j, s)
	}
	strings.write_string(&j, "],\"bufferViews\":[")
	for s, i in view_s {
		if i > 0 do strings.write_string(&j, ",")
		strings.write_string(&j, s)
	}
	gltf_pad4(&bin)
	fmt.sbprintf(&j, "],\"buffers\":[{{\"byteLength\":%d}}]}}", len(bin))
	json_str := strings.to_string(j)
	// GLB container: 12-byte header, padded JSON chunk, padded BIN chunk.
	json_padded := len(json_str)
	for json_padded % 4 != 0 do json_padded += 1
	out: [dynamic]u8
	out.allocator = context.temp_allocator
	gltf_put_u32_le(&out, 0x46546C67)
	gltf_put_u32_le(&out, 2)
	gltf_put_u32_le(&out, u32(12 + 8 + json_padded + 8 + len(bin)))
	gltf_put_u32_le(&out, u32(json_padded))
	gltf_put_u32_le(&out, 0x4E4F534A)
	for i in 0 ..< json_padded do append(&out, json_str[i] if i < len(json_str) else u8(' '))
	gltf_put_u32_le(&out, u32(len(bin)))
	gltf_put_u32_le(&out, 0x004E4942)
	append(&out, ..bin[:])
	result := make([]u8, len(out))
	copy(result, out[:])
	return result, true, ""
}

@(private)
write_gltf_json :: proc(m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil) -> (text: string, ok: bool, message: string) {
	// Reuse write_glb by converting the GLB's JSON chunk and binary into an embedded data URI.
	glb, gok, gmsg := write_glb(m, material_color)
	if !gok do return "", false, gmsg
	defer delete(glb)
	if len(glb) < 20 do return "", false, "internal glTF write failed"
	json_len := int(gltf_le_u32(glb, 12))
	json_start := 20
	bin_start := json_start + json_len + 8
	if bin_start > len(glb) do return "", false, "internal glTF write failed"
	bin_len := int(gltf_le_u32(glb, json_start + json_len))
	if bin_start + bin_len > len(glb) do return "", false, "internal glTF write failed"
	json_text := string(glb[json_start:json_start + json_len])
	// Replace the buffers array (last field) with an embedded base64 data URI.
	marker := "],\"buffers\":[{\"byteLength\":"
	at := strings.last_index(json_text, marker)
	if at < 0 do return "", false, "internal glTF write failed"
	b64, _ := base64.encode(glb[bin_start:bin_start + bin_len], base64.ENC_TABLE, context.temp_allocator)
	b := strings.builder_make()
	strings.write_string(&b, json_text[:at + 2])
	fmt.sbprintf(&b, "\"buffers\":[{{\"byteLength\":%d,\"uri\":\"data:application/octet-stream;base64,%s\"}}]}}", bin_len, b64)
	return strings.to_string(b), true, ""
}

load_gltf :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	native := meshio_native_path(path)
	data, err := os.read_entire_file(native, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_gltf_bytes(data, gltf_dir_of(native))
	if ok {
		m.source = strings.clone(path)
		m.saved = m.version
	}
	return
}

save_glb :: proc(path: string, m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil) -> (ok: bool, message: string) {
	bytes, wok, wmsg := write_glb(m, material_color)
	if !wok do return false, wmsg
	defer delete(bytes)
	native := meshio_native_path(path)
	if os.write_entire_file(native, bytes) != nil do return false, "could not write the file"
	return true, ""
}

save_gltf :: proc(path: string, m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil) -> (ok: bool, message: string) {
	text, wok, wmsg := write_gltf_json(m, material_color)
	if !wok do return false, wmsg
	defer delete(text)
	native := meshio_native_path(path)
	if os.write_entire_file(native, transmute([]u8)text) != nil do return false, "could not write the file"
	return true, ""
}
