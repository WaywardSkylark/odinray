// SPDX-License-Identifier: GPL-2.0-or-later
// glTF 2.0 reading: JSON and buffer access, primitives, materials, the node tree, and .gltf/.glb files.
package meshio

import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "src:scene"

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
	luvs:         [dynamic][2]f32,   // TEXCOORD_1: where the mesh's lightmap is read (odinray's own files)
	colors:       [dynamic][4]u8,    // COLOR_0: corner colours (Prelight), alpha dropped
	kept:         []f32,             // _KEPT: 1 where a vertex has the normal its model came with (odinray's own files)
	normals:      [dynamic][]f32,    // NORMAL, then what each morph target adds, when kept
	points:       []f32,             // _POINT: the point each vertex was before a seam split it (odinray's own files)
	smooth:       bool,   // the file gave normals: the model is meant to look curved
	face_smooth:  [dynamic]bool,   // per triangle, from the vertex normals when present
	group:        string,
	image:        string,
	fullbright:   string,
	opacity:      f32,
	alpha_cutoff: f32,
	target_names: [dynamic]string,
	has_skin:     bool,
	skin_index:   int,
	node_idx:     int,
	node:         int,    // the node it hangs on, -1 without nodes
	node_name:    string,
	origin:       scene.Vec3,   // where that node's own middle is
	material:     int,    // -1 for none
	file_normals: []f32,  // NORMAL as it is in the file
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
	morph_max_targets: int,
	total_positions:   int,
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
Gltf_Material_Info :: struct {
	image:       string,
	color:       scene.Vec3,
	has_color:   bool,
	alpha_cutoff: f32,
	fullbright:  string,   // the emissive texture (temp): odinray keeps Quake's fullbright texels there
	opacity:     f32,      // alphaMode BLEND: the base colour's alpha (a see-through group); 0 otherwise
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
	blend := false
	if am, has_am := mobj["alphaMode"]; has_am {
		s, sok := gltf_string(am)
		if !sok do return info, false, "a material alphaMode is not a string"
		blend = s == "BLEND"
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
	// (read leniently: a picture that cannot be found only loses the unlit texels)
	if et, has_et := gltf_field_obj(mobj, "emissiveTexture"); has_et {
		if textures, tok := gltf_field_arr(ctx.root, "textures"); tok {
			if ti, _ := gltf_field_int(et, "index", -1); ti >= 0 && ti < len(textures) {
				if tex_obj, texok := gltf_obj(textures[ti]); texok {
					if si, siok := gltf_field_int(tex_obj, "source", -1); siok && si >= 0 {
						if img, iok, _ := gltf_image_source(ctx, si); iok do info.fullbright = img
					}
				}
			}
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
		if blend && len(arr) >= 4 {
			if a, aok2 := gltf_f32(arr[3]); aok2 && a < 1 do info.opacity = clamp(a, 0.01, 1)
		}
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
	img, iok, imsg := gltf_image_source(ctx, si)
	if !iok do return info, false, imsg
	info.image = img
	return info, true, ""
}

// An image's uri, or its embedded bytes as a data: URI (temp memory).
@(private)
gltf_image_source :: proc(ctx: ^Gltf_Context, si: int) -> (image: string, ok: bool, message: string) {
	images, iok := gltf_field_arr(ctx.root, "images")
	if !iok || si >= len(images) do return "", false, "texture image index is out of range"
	img_obj, imgok := gltf_obj(images[si])
	if !imgok do return "", false, "an image is not an object"
	if uv, has_uri := img_obj["uri"]; has_uri {
		s, sok := gltf_string(uv)
		if !sok do return "", false, "an image uri is not a string"
		return strings.clone(s, context.temp_allocator), true, ""
	}
	if bv, has_bv := img_obj["bufferView"]; has_bv {
		vi, viok := gltf_int(bv)
		if !viok || vi < 0 do return "", false, "an image bufferView index is not a number"
		views, vok := gltf_field_arr(ctx.root, "bufferViews")
		if !vok || vi >= len(views) do return "", false, "image bufferView index is out of range"
		vobj, vok2 := gltf_obj(views[vi])
		if !vok2 do return "", false, "an image bufferView is not an object"
		bi, bok := gltf_field_int(vobj, "buffer", -1)
		off, ook := gltf_field_int(vobj, "byteOffset", 0)
		length, lok := gltf_field_int(vobj, "byteLength", -1)
		if !bok || !ook || !lok || bi < 0 || bi >= len(ctx.buffers) || off < 0 || length < 0 do return "", false, "an image bufferView has a bad range"
		buf := ctx.buffers[bi]
		if i64(off) + i64(length) > i64(buf.declared) || i64(off) + i64(length) > i64(len(buf.data)) do return "", false, "an image bufferView runs past its buffer"
		mime := "image/png"
		if mt, has_mt := img_obj["mimeType"]; has_mt {
			if s, sok := gltf_string(mt); sok && s != "" do mime = s
		}
		b64, _ := base64.encode(buf.data[off:off + length], base64.ENC_TABLE, context.temp_allocator)
		return fmt.aprintf("data:%s;base64,%s", mime, b64, allocator = context.temp_allocator), true, ""
	}
	return "", false, "a texture image has neither uri nor bufferView"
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
	pending.normals.allocator = context.temp_allocator
	pending.indices.allocator = context.temp_allocator
	pending.uvs.allocator = context.temp_allocator
	pending.luvs.allocator = context.temp_allocator
	pending.colors.allocator = context.temp_allocator
	pending.face_smooth.allocator = context.temp_allocator
	pending.target_names.allocator = context.temp_allocator
	pending.skin_bones.allocator = context.temp_allocator
	pending.skin_weights.allocator = context.temp_allocator
	pending.node, pending.node_name = node_idx, node_name
	pending.origin = gltf_transform_point(world, {})
	pending.material = -1
	if mv, has := prim_obj["material"]; has do if mi, whole := gltf_int(mv); whole do pending.material = mi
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
	// NORMAL: a triangle is flat when its corners share one normal. (It need not be the triangle's
	// own: half of a bent four-sided face has the whole face's.)
	if nv, has_n := attrs["NORMAL"]; has_n {
		nidx, nok := gltf_int(nv)
		if !nok do return false, "NORMAL accessor index is not a number"
		normals, nrok, nmsg := gltf_read_floats(ctx.root, ctx.buffers, nidx, 3)
		if !nrok do return false, nmsg
		if len(normals) / 3 != count do return false, "NORMAL count does not match POSITION"
		pending.file_normals = normals
		// A model another program moved in its file has lost them: they would need turning too.
		if tkept, has_kept := attrs["_KEPT"]; has_kept && world == 1 {
			if kept_idx, kok := gltf_int(tkept); kok {
				if kept, vok, _ := gltf_read_floats(ctx.root, ctx.buffers, kept_idx, 1); vok && len(kept) == count {
					pending.kept = kept
					append(&pending.normals, normals)
				}
			}
		}
		for t := 0; t + 2 < len(pending.indices); t += 3 {
			i0, i1, i2 := pending.indices[t], pending.indices[t + 1], pending.indices[t + 2]
			p0 := scene.Vec3{pos[int(i0) * 3], pos[int(i0) * 3 + 1], pos[int(i0) * 3 + 2]}
			p1 := scene.Vec3{pos[int(i1) * 3], pos[int(i1) * 3 + 1], pos[int(i1) * 3 + 2]}
			p2 := scene.Vec3{pos[int(i2) * 3], pos[int(i2) * 3 + 1], pos[int(i2) * 3 + 2]}
			fn := gltf_cross(p1 - p0, p2 - p0)
			fl := gltf_len(fn)
			smooth := true
			if fl > 1e-12 {
				first: scene.Vec3
				flat := true
				for vi, k in ([3]u32{i0, i1, i2}) {
					n := scene.Vec3{normals[int(vi) * 3], normals[int(vi) * 3 + 1], normals[int(vi) * 3 + 2]}
					nl := gltf_len(n)
					if nl >= 1e-9 && k == 0 do first = n / nl
					if nl < 1e-9 || gltf_dot(n / nl, first) < 0.9995 {
						flat = false
						break
					}
				}
				smooth = !flat || pending.kept != nil && pending.kept[i0] + pending.kept[i1] + pending.kept[i2] == 3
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
	if tluv, has_luv := attrs["TEXCOORD_1"]; has_luv {
		if luv_idx, lok := gltf_int(tluv); lok {
			if luvs, vok, _ := gltf_read_floats(ctx.root, ctx.buffers, luv_idx, 2); vok && len(luvs) / 2 == count {
				for i in 0 ..< count do append(&pending.luvs, [2]f32{luvs[i * 2], luvs[i * 2 + 1]})
			}
		}
	}
	if tpoint, has_point := attrs["_POINT"]; has_point {
		if point_idx, pok := gltf_int(tpoint); pok {
			if points, vok, _ := gltf_read_floats(ctx.root, ctx.buffers, point_idx, 1); vok && len(points) == count do pending.points = points
		}
	}
	// COLOR_0 is RGB or RGBA; a file whose colours can't be read opens without them.
	if tcol, has_col := attrs["COLOR_0"]; has_col {
		if col_idx, cok := gltf_int(tcol); cok {
			for comps in ([2]int{4, 3}) {
				cols, vok, _ := gltf_read_floats(ctx.root, ctx.buffers, col_idx, comps)
				if !vok || len(cols) / comps != count do continue
				for i in 0 ..< count {
					b :: proc(x: f32) -> u8 { return u8(clamp(x, 0, 1) * 255 + 0.5) }
					append(&pending.colors, [4]u8{b(cols[i * comps]), b(cols[i * comps + 1]), b(cols[i * comps + 2]), 255})
				}
				break
			}
		}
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
	target_list: []json.Value
	if targets_val, has_targets := prim_obj["targets"]; has_targets {
		targets, tok := gltf_arr(targets_val)
		if !tok do return false, "primitive targets is not an array"
		target_list = targets
	}
	if len(target_list) > GLTF_MAX_ANIM_FRAMES do return false, "too many morph target frames"
	new_max_targets := max(ctx.morph_max_targets, len(target_list))
	new_total_positions := ctx.total_positions + count
	if new_max_targets > 0 && i64(new_max_targets) * i64(new_total_positions) > i64(GLTF_MAX_ANIM_POINTS) {
		return false, "morph targets have too many points"
	}
	for t in target_list {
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
		if pending.kept != nil {
			if tn, has_tn := tobj["NORMAL"]; has_tn {
				if tni, tnok := gltf_int(tn); tnok {
					if d, dok, _ := gltf_read_floats(ctx.root, ctx.buffers, tni, 3); dok && len(d) / 3 == count do append(&pending.normals, d)
				}
			}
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
	ctx.morph_max_targets = new_max_targets
	ctx.total_positions = new_total_positions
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
	pending.fullbright = mi_info.fullbright
	pending.opacity = mi_info.opacity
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

// Read a .gltf or .glb from bytes. base_dir is used for external .bin URIs.
read_gltf_bytes :: proc(data: []u8, base_dir: string) -> (m: scene.Mesh, ok: bool, message: string) {
	ctx: Gltf_Context
	if ctx, ok, message = gltf_gather(data, base_dir); !ok do return
	return gltf_assemble(&ctx)
}

// The file's parts with triangles, not yet a mesh. Temp memory.
@(private)
gltf_gather :: proc(data: []u8, base_dir: string) -> (ctx: Gltf_Context, ok: bool, message: string) {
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
	ctx = Gltf_Context{root = root, buffers = buffers[:], meshes = meshes, nodes = nodes}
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
	return ctx, true, ""
}

// One mesh of the gathered parts, a group each.
@(private)
gltf_assemble :: proc(ctx: ^Gltf_Context) -> (m: scene.Mesh, ok: bool, message: string) {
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
		sok, smsg := gltf_build_skin(ctx, skin_idx, skin_world, &m)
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
		if p.opacity > 0 {
			for len(m.group_opacity) < gi do append(&m.group_opacity, 0)
			append(&m.group_opacity, p.opacity)
		}
		if p.fullbright != "" {
			for len(m.group_fullbright) < gi do append(&m.group_fullbright, strings.clone(""))
			append(&m.group_fullbright, strings.clone(p.fullbright))
		}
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
				luv: [2]f32
				if int(idx[k]) < len(p.luvs) do luv = p.luvs[idx[k]]
				col: [4]u8
				if int(idx[k]) < len(p.colors) do col = p.colors[idx[k]]
				append(&m.corners, scene.Mesh_Corner{vertex = base + idx[k], uv = uv, light_uv = luv, color = col})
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
	gltf_join_points(&m, ctx.pending[:])
	gltf_keep_normals(&m, ctx.pending[:])
	if ctx.has_skin && len(m.bones) > 0 {
		bok, bmsg := gltf_bake_animations(ctx, &m)
		if !bok {
			scene.mesh_destroy(&m)
			return {}, false, bmsg
		}
	}
	m.import_color = ctx.import_color
	m.has_import_color = ctx.has_import_color
	// odinray's own: a compiled level's baked light, named in the file's extras
	if extras, eok := gltf_field_obj(ctx.root, "extras"); eok {
		if li, has := extras["odinray_lightmap"]; has {
			if idx, iok := gltf_int(li); iok && idx >= 0 {
				if img, imok, _ := gltf_image_source(ctx, idx); imok do m.lightmap = strings.clone(img)
			}
		}
		if own, has := gltf_field_obj(extras, "odinray_model"); has do gltf_read_odinray_model(&m, own)
	}
	m.version += 1
	return m, true, ""
}

// Make the vertices a seam split one point again, if they are still at one place in every frame and move with the same
// bones: another program may have changed the file.
@(private)
gltf_join_points :: proc(m: ^scene.Mesh, parts: []Gltf_Pending) {
	frames := scene.mesh_all_frames(m)
	at := make([]u32, len(m.positions), context.temp_allocator)   // each vertex's new number
	point := make(map[f32]int, context.temp_allocator)
	i, kept := 0, 0
	for p in parts do for k in 0 ..< len(p.positions) {
		defer i += 1
		if k < len(p.points) {
			j, known := point[p.points[k]]
			same := known && (len(m.skin) == 0 || m.skin[i] == m.skin[j])
			if same do for pos in frames do if pos[i] != pos[j] do same = false
			if same {
				at[i] = u32(j)
				continue
			}
			if !known do point[p.points[k]] = kept
		}
		at[i] = u32(kept)
		for pos in frames do pos[kept] = pos[i]
		if len(m.skin) > 0 do m.skin[kept] = m.skin[i]
		kept += 1
	}
	if kept == i do return
	for pos in frames do resize(pos, kept)
	if len(m.skin) > 0 do resize(&m.skin, kept)
	for &c in m.corners do c.vertex = at[c.vertex]
}

// The normals the model came with, for each triangle that has its three.
@(private)
gltf_keep_normals :: proc(m: ^scene.Mesh, parts: []Gltf_Pending) {
	frames := scene.mesh_all_frames(m)
	face := 0
	for p in parts {
		defer face += len(p.indices) / 3
		if p.kept == nil || len(p.normals) != len(frames) do continue
		base := u32(len(m.kept_normals) / len(frames))
		for v in 0 ..< len(p.kept) do for n, f in p.normals {
			normal := scene.Vec3{n[3 * v], n[3 * v + 1], n[3 * v + 2]}
			if f > 0 do normal += {p.normals[0][3 * v], p.normals[0][3 * v + 1], p.normals[0][3 * v + 2]}
			append(&m.kept_normals, normal)
		}
		for t in 0 ..< len(p.indices) / 3 {
			i := [3]u32{p.indices[3 * t], p.indices[3 * t + 1], p.indices[3 * t + 2]}
			if p.kept[i[0]] + p.kept[i[1]] + p.kept[i[2]] != 3 do continue
			c := m.corners[m.faces[face + t].first:][:3]
			scene.mesh_keep_normals(m, frames, {c[0].vertex, c[1].vertex, c[2].vertex}, base + i)
		}
	}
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
