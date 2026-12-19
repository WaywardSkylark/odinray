// SPDX-License-Identifier: GPL-2.0-or-later
// glTF skins and animations: joints and weights, rest poses, and animations baked into frames.
package meshio

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:scene"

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
		// odinray's own keys: take them back as they were instead of baking frames from the samples.
		if extras, has_extras := gltf_field_obj(aobj, "extras"); has_extras {
			if keys, has_keys := gltf_field_arr(extras, "odinray_keys"); has_keys {
				kok, kmsg := gltf_read_odinray_keys(m, keys)
				if !kok do return false, kmsg
				if lv, has_loop := extras["odinray_loop"]; has_loop {
					if b, is_bool := lv.(json.Boolean); is_bool do m.loop = bool(b)
				}
				continue
			}
		}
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

// The keys an odinray glTF keeps in its animation's extras: [bone, frame, kind, qx, qy, qz, qw,
// mx, my, mz] each. A key naming a bone the model lacks, or a damaged one, is refused.
@(private)
gltf_read_odinray_keys :: proc(m: ^scene.Mesh, keys: []json.Value) -> (ok: bool, message: string) {
	if len(keys) > 1_000_000 do return false, "the model has too many keys"
	for kv in keys {
		row, rok := gltf_arr(kv)
		if !rok || len(row) != 10 do return false, "an odinray key is not ten numbers"
		n: [10]f32
		for v, i in row {
			#partial switch x in v {
			case json.Integer: n[i] = f32(x)
			case json.Float:   n[i] = f32(x)
			case:              return false, "an odinray key is not ten numbers"
			}
			if !gltf_finite(n[i]) do return false, "an odinray key has a non-number"
		}
		bone, frame, kind := int(n[0]), int(n[1]), int(n[2])
		if bone < 0 || bone >= len(m.bones) || frame < 0 || frame > 1_000_000 do return false, "an odinray key names a bone or frame that is not there"
		if kind < 0 || kind >= len(scene.Key_Kind) do kind = 0
		q := quaternion(x = n[3], y = n[4], z = n[5], w = n[6])
		ql := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
		if ql < 1e-12 do return false, "an odinray key's turn is zero"
		q = quaternion(x = q.x / ql, y = q.y / ql, z = q.z / ql, w = q.w / ql)
		append(&m.keys, scene.Bone_Key{bone = bone, frame = frame, kind = scene.Key_Kind(kind), turn = q, move = {n[7], n[8], n[9]}})
	}
	return true, ""
}
