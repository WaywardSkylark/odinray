// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III models (.md3): read and write, every animation frame and tag kept.
//
// The layout follows the published format description (icculus.org, "MD3 format"). A model is
// a header, frames (bounds and a name), tags (per frame) and surfaces; a surface has a shader
// name, triangles, texture positions and, per frame, every point again as 16-bit numbers in
// 1/64 units with a packed normal.
//
// Quake is Z-up and odinray Y-up: a Quake point (x, y, z) is odinray's (x, z, -y). Quake faces
// turn clockwise seen from the front, odinray's counter-clockwise, so triangles are reversed both
// ways. Sizes stay in Quake units (a player is about 56 tall); the window scales models on import.
package quake

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "src:scene"

MD3_HEADER :: 108
MD3_FRAME :: 56
MD3_TAG :: 112
MD3_SURFACE :: 108
MD3_SHADER :: 68
// The engine's limits; a file past them does not load in Quake III.
MD3_MAX_FRAMES :: 1024
MD3_MAX_TAGS :: 16
MD3_MAX_SURFACES :: 32
MD3_MAX_VERTS :: 4096
MD3_MAX_TRIANGLES :: 8192

@(private)
md3_from_quake :: proc(v: [3]f32) -> scene.Vec3 { return {v.x, v.z, -v.y} }
@(private)
md3_to_quake :: proc(v: scene.Vec3) -> [3]f32 { return {v.x, -v.z, v.y} }

// A bounds-checked little-endian reader: a damaged file gives an error, never a crash.
@(private)
Bytes :: struct { data: []u8, bad: bool }

@(private)
in_range :: proc(b: ^Bytes, at, size: int) -> bool {
	if at < 0 || size < 0 || at > len(b.data) - size {
		b.bad = true
		return false
	}
	return true
}
@(private)
get_i32 :: proc(b: ^Bytes, at: int) -> i32 {
	if !in_range(b, at, 4) do return 0
	return i32(u32(b.data[at]) | u32(b.data[at + 1]) << 8 | u32(b.data[at + 2]) << 16 | u32(b.data[at + 3]) << 24)
}
@(private)
get_i16 :: proc(b: ^Bytes, at: int) -> i16 {
	if !in_range(b, at, 2) do return 0
	return i16(u16(b.data[at]) | u16(b.data[at + 1]) << 8)
}
@(private)
get_f32 :: proc(b: ^Bytes, at: int) -> f32 { return transmute(f32)get_i32(b, at) }
@(private)
get_vec :: proc(b: ^Bytes, at: int) -> [3]f32 { return {get_f32(b, at), get_f32(b, at + 4), get_f32(b, at + 8)} }
@(private)
get_name :: proc(b: ^Bytes, at, size: int) -> string {
	if !in_range(b, at, size) do return ""
	n := 0
	for n < size && b.data[at + n] != 0 do n += 1
	return strings.clone(string(b.data[at:at + n]))
}

read_md3 :: proc(data: []u8) -> (m: scene.Mesh, ok: bool, message: string) {
	b := Bytes{data = data}
	fail :: proc(m: ^scene.Mesh, what: string) -> (scene.Mesh, bool, string) {
		scene.mesh_destroy(m)
		return {}, false, what
	}
	if len(data) < MD3_HEADER || string(data[:4]) != "IDP3" do return fail(&m, "not a Quake III model (no IDP3 at the start)")
	if v := get_i32(&b, 4); v != 15 do return fail(&m, fmt.tprintf("MD3 version %d, expected 15", v))
	num_frames := int(get_i32(&b, 76))
	num_tags := int(get_i32(&b, 80))
	num_surfaces := int(get_i32(&b, 84))
	ofs_frames := int(get_i32(&b, 92))
	ofs_tags := int(get_i32(&b, 96))
	ofs_surfaces := int(get_i32(&b, 100))
	if num_frames < 1 || num_frames > MD3_MAX_FRAMES || num_tags < 0 || num_tags > MD3_MAX_TAGS || num_surfaces < 0 || num_surfaces > MD3_MAX_SURFACES {
		return fail(&m, "the model's counts are out of range")
	}
	for i in 0 ..< num_frames do append(&m.frame_names, get_name(&b, ofs_frames + i * MD3_FRAME + 40, 16))
	for i in 0 ..< num_frames - 1 do append(&m.frames, make([dynamic]scene.Vec3))
	for t in 0 ..< num_tags {
		tag := scene.Mesh_Tag{name = get_name(&b, ofs_tags + t * MD3_TAG, 64)}
		for f in 0 ..< num_frames {
			at := ofs_tags + (f * num_tags + t) * MD3_TAG
			// Quake stores the local x/y/z images as rows in Z-up space.  Odin's local coordinates
			// swap y and z, so the clean basis columns are [P a0, P a2, -P a1].
			a0 := md3_from_quake(get_vec(&b, at + 76))
			a1 := md3_from_quake(get_vec(&b, at + 88))
			a2 := md3_from_quake(get_vec(&b, at + 100))
			append(&tag.frames, scene.Mesh_Tag_Frame{
				origin = md3_from_quake(get_vec(&b, at + 64)),
				axis = {a0, a2, {-a1.x, -a1.y, -a1.z}},
			})
		}
		append(&m.tags, tag)
	}
	at := ofs_surfaces
	for s in 0 ..< num_surfaces {
		if !in_range(&b, at, MD3_SURFACE) || string(data[at:at + 4]) != "IDP3" do return fail(&m, fmt.tprintf("surface %d is damaged", s + 1))
		surf_frames := int(get_i32(&b, at + 72))
		num_shaders := int(get_i32(&b, at + 76))
		num_verts := int(get_i32(&b, at + 80))
		num_tris := int(get_i32(&b, at + 84))
		ofs_tris := at + int(get_i32(&b, at + 88))
		ofs_shaders := at + int(get_i32(&b, at + 92))
		ofs_st := at + int(get_i32(&b, at + 96))
		ofs_xyz := at + int(get_i32(&b, at + 100))
		ofs_end := int(get_i32(&b, at + 104))
		if surf_frames != num_frames || num_verts < 0 || num_verts > MD3_MAX_VERTS || num_tris < 0 || num_tris > MD3_MAX_TRIANGLES || ofs_end <= 0 {
			return fail(&m, fmt.tprintf("surface %d has counts out of range", s + 1))
		}
		if !in_range(&b, at, ofs_end) do return fail(&m, fmt.tprintf("surface %d runs past the end of the file", s + 1))
		append(&m.groups, get_name(&b, at + 4, 64))
		append(&m.group_images, get_name(&b, ofs_shaders, 64) if num_shaders > 0 else strings.clone(""))
		base := u32(len(m.positions))
		for f in 0 ..< num_frames {
			pos := &m.positions if f == 0 else &m.frames[f - 1]
			for v in 0 ..< num_verts {
				p := ofs_xyz + (f * num_verts + v) * 8
				q := [3]f32{f32(get_i16(&b, p)), f32(get_i16(&b, p + 2)), f32(get_i16(&b, p + 4))} / 64
				append(pos, md3_from_quake(q))
			}
		}
		for tri in 0 ..< num_tris {
			p := ofs_tris + tri * 12
			idx := [3]i32{get_i32(&b, p), get_i32(&b, p + 8), get_i32(&b, p + 4)}   // reversed: clockwise to counter-clockwise
			vs: [3]u32
			uvs: [3][2]f32
			for k in 0 ..< 3 {
				if idx[k] < 0 || int(idx[k]) >= num_verts do return fail(&m, fmt.tprintf("surface %d: a triangle names a point that is not there", s + 1))
				vs[k] = base + u32(idx[k])
				uvs[k] = {get_f32(&b, ofs_st + int(idx[k]) * 8), get_f32(&b, ofs_st + int(idx[k]) * 8 + 4)}   // t counts from the top row, as odinray does
			}
			scene.mesh_add_face(&m, vs[:], uvs[:], u16(s), true)
		}
		if b.bad do return fail(&m, fmt.tprintf("surface %d runs past the end of the file", s + 1))
		at += ofs_end
	}
	if b.bad do return fail(&m, "the file is shorter than its header says")
	m.version += 1
	return m, true, ""
}

// Pack a unit normal as Quake III does: high byte the angle round the up axis, low byte the
// angle down from it, each 0..255 for a full turn.
@(private)
pack_normal :: proc(n: [3]f32) -> i16 {
	if n.x == 0 && n.y == 0 do return 0 if n.z > 0 else 128
	a := int(math.atan2(n.y, n.x) * 255 / (2 * math.PI)) & 255
	b := int(math.acos(clamp(n.z, -1, 1)) * 255 / (2 * math.PI)) & 255
	return i16(a << 8 | b)
}

@(private)
put_i32 :: proc(out: ^[dynamic]u8, v: i32) { u := u32(v); append(out, u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24)) }
@(private)
put_i16 :: proc(out: ^[dynamic]u8, v: i16) { u := u16(v); append(out, u8(u), u8(u >> 8)) }
@(private)
put_f32 :: proc(out: ^[dynamic]u8, v: f32) { put_i32(out, transmute(i32)v) }
@(private)
put_vec :: proc(out: ^[dynamic]u8, v: [3]f32) { for x in v do put_f32(out, x) }
@(private)
put_name :: proc(out: ^[dynamic]u8, s: string, size: int) {
	n := min(len(s), size - 1)   // always ends with a zero
	append(out, ..transmute([]u8)s[:n])
	for _ in n ..< size do append(out, 0)
}
@(private)
set_i32 :: proc(out: ^[dynamic]u8, at: int, v: i32) { u := u32(v); out[at], out[at + 1], out[at + 2], out[at + 3] = u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24) }

// The file bytes for a mesh, or a message saying why it cannot be an MD3 (too many points in a
// part, a point too far out for 16-bit numbers). Each group becomes a surface. The caller owns the bytes.
write_md3 :: proc(m: scene.Mesh, name: string) -> (bytes: []u8, ok: bool, message: string) {
	frames := 1 + len(m.frames)
	frame_pos := make([][]scene.Vec3, frames, context.temp_allocator)
	frame_pos[0] = m.positions[:]
	for f, i in m.frames {
		if len(f) != len(m.positions) do return nil, false, "an animation frame does not match the model's points"
		frame_pos[i + 1] = f[:]
	}
	if frames > MD3_MAX_FRAMES do return nil, false, "more than 1024 frames"
	if len(m.tags) > MD3_MAX_TAGS do return nil, false, "more than 16 tags"
	// One surface per group that has faces.
	used := make([]bool, max(len(m.groups), 1), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(used) do used[f.group] = true
	surfaces := 0
	for u in used do if u do surfaces += 1
	if surfaces > MD3_MAX_SURFACES do return nil, false, "more than 32 parts"
	for p in frame_pos do for v in p do for x in md3_to_quake(v) do if abs(x) * 64 > 32767 do return nil, false, "a point is more than 511 units from the middle"

	max_tris := 0
	for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3, context.temp_allocator)
	out: [dynamic]u8
	put_name(&out, "IDP3", 4)
	out[3] = '3'   // put_name keeps a zero at the end; the ident has none
	put_i32(&out, 15)
	put_name(&out, name, 64)
	put_i32(&out, 0)
	put_i32(&out, i32(frames))
	put_i32(&out, i32(len(m.tags)))
	put_i32(&out, i32(surfaces))
	put_i32(&out, 0)   // skins: unused by the engine
	ofs_frames := MD3_HEADER
	ofs_tags := ofs_frames + frames * MD3_FRAME
	ofs_surfaces := ofs_tags + frames * len(m.tags) * MD3_TAG
	put_i32(&out, i32(ofs_frames))
	put_i32(&out, i32(ofs_tags))
	put_i32(&out, i32(ofs_surfaces))
	put_i32(&out, 0)   // end of file, set below

	// Bounds cover only the points this file's faces use: a player's head.md3 holds the whole
	// model's points, and Quake III sizes the head on the status bar from these bounds.
	point_used := make([]bool, len(m.positions), context.temp_allocator)
	for f in m.faces {
		if int(f.group) >= len(used) || !used[f.group] do continue
		for c in f.first ..< f.first + f.count do point_used[m.corners[c].vertex] = true
	}
	for f in 0 ..< frames {
		lo, hi := [3]f32{1e30, 1e30, 1e30}, [3]f32{-1e30, -1e30, -1e30}
		radius: f32
		for v, i in frame_pos[f] {
			if i < len(point_used) && !point_used[i] do continue
			q := md3_to_quake(v)
			lo, hi = linalg.min(lo, q), linalg.max(hi, q)
			radius = max(radius, linalg.length(q))
		}
		if lo.x > hi.x do lo, hi = {}, {}
		put_vec(&out, lo)
		put_vec(&out, hi)
		put_vec(&out, {})
		put_f32(&out, radius)
		put_name(&out, m.frame_names[f] if f < len(m.frame_names) else "", 16)
	}
	for f in 0 ..< frames {
		for t in m.tags {
			tf := t.frames[f] if f < len(t.frames) else scene.Mesh_Tag_Frame{axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}
			put_name(&out, t.name, 64)
			put_vec(&out, md3_to_quake(tf.origin))
			// Inverse of the reader's basis conversion: [P^T c0, P^T (-c2), P^T c1].
			put_vec(&out, md3_to_quake(tf.axis[0]))
			put_vec(&out, md3_to_quake({-tf.axis[2].x, -tf.axis[2].y, -tf.axis[2].z}))
			put_vec(&out, md3_to_quake(tf.axis[1]))
		}
	}

	for g in 0 ..< len(used) {
		if !used[g] do continue
		// The surface's points: one per different (point, texture position) pair its corners use.
		Key :: struct { vertex: u32, uv: [2]f32 }
		index := make(map[Key]i32, context.temp_allocator)
		keys: [dynamic]Key
		keys.allocator = context.temp_allocator
		surf_tris: [dynamic][3]i32
		surf_tris.allocator = context.temp_allocator
		for f in m.faces {
			if int(f.group) != g do continue
			at :: proc(m: scene.Mesh, c: u32, index: ^map[Key]i32, keys: ^[dynamic]Key) -> i32 {
				k := Key{m.corners[c].vertex, m.corners[c].uv}
				if i, found := index[k]; found do return i
				index[k] = i32(len(keys))
				append(keys, k)
				return i32(len(keys) - 1)
			}
			tn := scene.mesh_face_triangles(m, m.positions[:], f, tri_buf)
			for ti in 0 ..< tn {   // clockwise for Quake
				c0 := tri_buf[ti * 3]
				c1 := tri_buf[ti * 3 + 1]
				c2 := tri_buf[ti * 3 + 2]
				append(&surf_tris, [3]i32{at(m, c0, &index, &keys), at(m, c2, &index, &keys), at(m, c1, &index, &keys)})
			}
		}
		group_name := m.groups[g] if g < len(m.groups) else "surface"
		if len(keys) > MD3_MAX_VERTS || len(surf_tris) > MD3_MAX_TRIANGLES {
			delete(out)
			return nil, false, fmt.tprintf("part %q has %d points and %d triangles; Quake III takes 4096 and 8192", group_name, len(keys), len(surf_tris))
		}
		// Smooth normals per frame, in Quake space: each point takes the faces around it.
		normals := make([][3]f32, len(keys), context.temp_allocator)
		start := len(out)
		ofs_shaders := MD3_SURFACE
		ofs_tris := ofs_shaders + MD3_SHADER
		ofs_st := ofs_tris + len(surf_tris) * 12
		ofs_xyz := ofs_st + len(keys) * 8
		ofs_end := ofs_xyz + frames * len(keys) * 8
		put_name(&out, "IDP3", 4)
		out[start + 3] = '3'
		put_name(&out, group_name, 64)
		put_i32(&out, 0)
		put_i32(&out, i32(frames))
		put_i32(&out, 1)
		put_i32(&out, i32(len(keys)))
		put_i32(&out, i32(len(surf_tris)))
		put_i32(&out, i32(ofs_tris))
		put_i32(&out, i32(ofs_shaders))
		put_i32(&out, i32(ofs_st))
		put_i32(&out, i32(ofs_xyz))
		put_i32(&out, i32(ofs_end))
		put_name(&out, m.group_images[g] if g < len(m.group_images) else "", 64)
		put_i32(&out, 0)
		for t in surf_tris do for i in t do put_i32(&out, i)
		for k in keys {
			put_f32(&out, k.uv.x)
			put_f32(&out, k.uv.y)   // t counts from the top row of the picture, as odinray's v does
		}
		for f in 0 ..< frames {
			for &n in normals do n = {}
			for t in surf_tris {
				a := md3_to_quake(frame_pos[f][keys[t[0]].vertex])
				b := md3_to_quake(frame_pos[f][keys[t[1]].vertex])
				c := md3_to_quake(frame_pos[f][keys[t[2]].vertex])
				n := linalg.cross(c - a, b - a)   // the triangle is clockwise, so this looks out
				for i in t do normals[i] += n
			}
			for k, i in keys {
				q := md3_to_quake(frame_pos[f][k.vertex])
				for x in q do put_i16(&out, i16(math.round(x * 64)))
				l := linalg.length(normals[i])
				put_i16(&out, pack_normal(normals[i] / l if l > 1e-12 else {0, 0, 1}))
			}
		}
		assert(len(out) - start == ofs_end, "an MD3 surface's size does not match its offsets")
	}
	set_i32(&out, 104, i32(len(out)))
	return out[:], true, ""
}

load_md3 :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	native := native_path(path)
	data, err := os.read_entire_file(native, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_md3(data)
	if ok {
		m.source = strings.clone(path)
		m.saved = m.version
		mesh_shader_cutouts(&m)
		resolve_model_images(&m)
		m.import_scale = 1.0 / 32.0
	}
	return
}

save_md3 :: proc(path: string, m: scene.Mesh) -> (ok: bool, message: string) {
	bytes: []u8
	bytes, ok, message = write_md3(m, path)
	if !ok do return
	defer delete(bytes)
	native := native_path(path)
	if os.write_entire_file(native, bytes) != nil do return false, "could not write the file"
	return true, ""
}
