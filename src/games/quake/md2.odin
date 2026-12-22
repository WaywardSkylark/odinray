// SPDX-License-Identifier: GPL-2.0-or-later
// Quake II models (.md2): read and write, every frame kept.
//
// Header and frame layout follow the published MD2 description. Quake is Z-up; odinray is Y-up,
// so points turn (x,y,z) -> (x,z,-y). Quake triangles are clockwise, odinray's counter-clockwise,
// so every triangle is reversed. Sizes stay in Quake units.
//
// The engine's normal table and palette are Quake II data, not part of this project. The reader
// ignores normals; the writer stores normal index 0 and a blank skin. This is deliberate.
package quake

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "src:scene"

MD2_HEADER :: 68
MD2_FRAME_BASE :: 40
MD2_MAX_FRAMES :: 1024
MD2_MAX_VERTS :: 65535
MD2_MAX_TRIS :: 65535

@(private)
get_u8 :: proc(b: ^Bytes, at: int) -> u8 {
	if !in_range(b, at, 1) do return 0
	return b.data[at]
}
@(private)
get_u16 :: proc(b: ^Bytes, at: int) -> u16 { return u16(get_i16(b, at)) }
@(private)
put_u16 :: proc(out: ^[dynamic]u8, v: u16) { append(out, u8(v), u8(v >> 8)) }

read_md2 :: proc(data: []u8) -> (m: scene.Mesh, ok: bool, message: string) {
	b := Bytes{data = data}
	fail :: proc(m: ^scene.Mesh, what: string) -> (scene.Mesh, bool, string) {
		scene.mesh_destroy(m)
		return {}, false, what
	}
	if len(data) < MD2_HEADER || string(data[:4]) != "IDP2" do return fail(&m, "not a Quake II model (no IDP2 at the start)")
	if v := get_i32(&b, 4); v != 8 do return fail(&m, fmt.tprintf("MD2 version %d, expected 8", v))
	skin_w := int(get_i32(&b, 8)); skin_h := int(get_i32(&b, 12))
	frame_size := int(get_i32(&b, 16))
	num_skins := int(get_i32(&b, 20)); num_verts := int(get_i32(&b, 24))
	num_st := int(get_i32(&b, 28)); num_tris := int(get_i32(&b, 32))
	num_glcmds := int(get_i32(&b, 36)); num_frames := int(get_i32(&b, 40))
	ofs_skins := int(get_i32(&b, 44)); ofs_st := int(get_i32(&b, 48))
	ofs_tris := int(get_i32(&b, 52)); ofs_frames := int(get_i32(&b, 56))
	ofs_glcmds := int(get_i32(&b, 60)); ofs_end := int(get_i32(&b, 64))
	if num_frames < 1 || num_frames > MD2_MAX_FRAMES || num_verts < 0 || num_verts > MD2_MAX_VERTS ||
	   num_tris < 0 || num_tris > MD2_MAX_TRIS || num_st < 0 || num_st > 1 << 20 || num_skins < 0 || num_skins > 1024 || skin_w < 0 || skin_h < 0 ||
	   frame_size < MD2_FRAME_BASE || frame_size < MD2_FRAME_BASE + num_verts * 4 {
		return fail(&m, "the model's counts are out of range")
	}
	if !in_range(&b, 0, ofs_end) || ofs_end > len(data) do return fail(&m, "the file is shorter than its header says")
	append(&m.groups, strings.clone("skin"))
	append(&m.group_images, get_name(&b, ofs_skins, 64) if num_skins > 0 else strings.clone(""))
	_ = num_glcmds
	_ = ofs_glcmds
	for f in 0 ..< num_frames {
		at := ofs_frames + f * frame_size
		if !in_range(&b, at, MD2_FRAME_BASE + num_verts * 4) do return fail(&m, fmt.tprintf("frame %d is damaged", f + 1))
		sx := get_f32(&b, at); sy := get_f32(&b, at + 4); sz := get_f32(&b, at + 8)
		tx := get_f32(&b, at + 12); ty := get_f32(&b, at + 16); tz := get_f32(&b, at + 20)
		name := get_name(&b, at + 24, 16)
		append(&m.frame_names, name)
		if f > 0 do append(&m.frames, make([dynamic]scene.Vec3))
		pos := &m.positions if f == 0 else &m.frames[f - 1]
		for v in 0 ..< num_verts {
			p := at + MD2_FRAME_BASE + v * 4
			q := [3]f32{f32(get_u8(&b, p)) * sx + tx, f32(get_u8(&b, p + 1)) * sy + ty, f32(get_u8(&b, p + 2)) * sz + tz}
			append(pos, md3_from_quake(q))
		}
	}
	// Texture positions are shared by all frames in MD2.
	st := make([][2]f32, num_st, context.temp_allocator)
	for s in 0 ..< num_st {
		p := ofs_st + s * 4
		ss := f32(get_u16(&b, p)); tt := f32(get_u16(&b, p + 2))
		st[s] = {ss / max(f32(skin_w), 1), tt / max(f32(skin_h), 1)}   // t counts from the top row, as odinray does
	}
	for tr in 0 ..< num_tris {
		p := ofs_tris + tr * 12
		vi := [3]int{int(get_u16(&b, p)), int(get_u16(&b, p + 2)), int(get_u16(&b, p + 4))}
		ti := [3]int{int(get_u16(&b, p + 6)), int(get_u16(&b, p + 8)), int(get_u16(&b, p + 10))}
		vs: [3]u32
		uvs: [3][2]f32
		for k in 0 ..< 3 {
			if vi[k] < 0 || vi[k] >= num_verts || ti[k] < 0 || ti[k] >= num_st do return fail(&m, "a triangle names a point or texture position that is not there")
			vs[k] = u32(vi[k])
			uvs[k] = st[ti[k]]
		}
		// reverse clockwise to counter-clockwise
		scene.mesh_add_face(&m, []u32{vs[0], vs[2], vs[1]}, [] [2]f32{uvs[0], uvs[2], uvs[1]}, 0, true)
	}
	if b.bad do return fail(&m, "the file is shorter than its header says")
	m.version += 1
	return m, true, ""
}

write_md2 :: proc(m: scene.Mesh, name: string) -> (bytes: []u8, ok: bool, message: string) {
	frames := 1 + len(m.frames)
	if frames > MD2_MAX_FRAMES do return nil, false, "more than 1024 frames"
	if len(m.positions) > MD2_MAX_VERTS do return nil, false, "more than 65535 points"
	frame_pos := make([][]scene.Vec3, frames, context.temp_allocator)
	frame_pos[0] = m.positions[:]
	for f, i in m.frames {
		if len(f) != len(m.positions) do return nil, false, "an animation frame does not match the model's points"
		frame_pos[i + 1] = f[:]
	}
	// Build triangle and texture-position lists. MD2 has one texture-coordinate list shared by
	// all frames; one position is written per triangle corner.
	tris: [dynamic][3]u32
	sts: [dynamic][3][2]f32
	defer delete(tris)
	defer delete(sts)
	max_tris := 0
	for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3, context.temp_allocator)
	for f in m.faces {
		tn := scene.mesh_face_triangles(m, m.positions[:], f, tri_buf)
		for ti in 0 ..< tn {
			c0 := m.corners[tri_buf[ti * 3]]
			c1 := m.corners[tri_buf[ti * 3 + 1]]
			c2 := m.corners[tri_buf[ti * 3 + 2]]
			append(&tris, [3]u32{c0.vertex, c2.vertex, c1.vertex})   // clockwise for Quake
			append(&sts, [3][2]f32{c0.uv, c2.uv, c1.uv})
		}
	}
	if len(tris) > MD2_MAX_TRIS do return nil, false, "more than 65535 triangles"
	// Texture positions are numbered with 16 bits: share equal ones so big models still fit.
	st_index := make(map[[2]f32]u16, context.temp_allocator)
	st_list: [dynamic][2]f32
	st_list.allocator = context.temp_allocator
	tri_st := make([][3]u16, len(tris), context.temp_allocator)
	for tri, t in sts do for uv, k in tri {
		i, found := st_index[uv]
		if !found {
			if len(st_list) >= 65535 do return nil, false, "more than 65535 different texture positions"
			i = u16(len(st_list))
			st_index[uv] = i
			append(&st_list, uv)
		}
		tri_st[t][k] = i
	}
	skin_w, skin_h := 64, 64
	frame_size := MD2_FRAME_BASE + len(m.positions) * 4
	ofs_skins := MD2_HEADER
	ofs_st := ofs_skins + 64
	ofs_tris := ofs_st + len(st_list) * 4
	ofs_frames := ofs_tris + len(tris) * 12
	ofs_end := ofs_frames + frames * frame_size
	out: [dynamic]u8
	put_name(&out, "IDP2", 4); out[3] = '2'
	put_i32(&out, 8); put_i32(&out, i32(skin_w)); put_i32(&out, i32(skin_h))
	put_i32(&out, i32(frame_size)); put_i32(&out, 1); put_i32(&out, i32(len(m.positions)))
	put_i32(&out, i32(len(st_list))); put_i32(&out, i32(len(tris))); put_i32(&out, 0)
	put_i32(&out, i32(frames)); put_i32(&out, i32(ofs_skins)); put_i32(&out, i32(ofs_st))
	put_i32(&out, i32(ofs_tris)); put_i32(&out, i32(ofs_frames)); put_i32(&out, 0); put_i32(&out, i32(ofs_end))
	// The skin is only a path in MD2 (the picture is a separate file), so it is kept.
	put_name(&out, m.group_images[0] if len(m.group_images) > 0 else "", 64)
	for uv in st_list {
		put_u16(&out, u16(clamp(math.round(uv.x * f32(skin_w)), 0, 65535)))
		put_u16(&out, u16(clamp(math.round(uv.y * f32(skin_h)), 0, 65535)))
	}
	for t, tr in tris {
		for i in t do put_u16(&out, u16(i))
		for k in 0 ..< 3 do put_u16(&out, tri_st[tr][k])
	}
	for f in 0 ..< frames {
		// Pick a per-frame scale that fits the unsigned bytes.
		lo, hi := [3]f32{1e30, 1e30, 1e30}, [3]f32{-1e30, -1e30, -1e30}
		for p in frame_pos[f] {
			q := md3_to_quake(p)
			lo = {min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z)}
			hi = {max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z)}
		}
		if len(frame_pos[f]) == 0 do lo, hi = {}, {}
		scale := [3]f32{1, 1, 1}; translate := [3]f32{}
		for i in 0 ..< 3 {
			span := hi[i] - lo[i]
			scale[i] = span / 255 if span > 1e-6 else 1
			translate[i] = lo[i]
		}
		put_f32(&out, scale[0]); put_f32(&out, scale[1]); put_f32(&out, scale[2])
		put_f32(&out, translate[0]); put_f32(&out, translate[1]); put_f32(&out, translate[2])
		put_name(&out, m.frame_names[f] if f < len(m.frame_names) else "", 16)
		for p in frame_pos[f] {
			q := md3_to_quake(p)
			for i in 0 ..< 3 {
				v := u8(clamp(math.round((q[i] - translate[i]) / scale[i]), 0, 255))
				append(&out, v)
			}
			append(&out, 0)   // normal index 0: the GPL normal table is not used
		}
	}
	set_i32(&out, 64, i32(len(out)))
	return out[:], true, ""
}

load_md2 :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	native := native_path(path)
	data, err := os.read_entire_file(native, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_md2(data)
	if ok {
		m.source = strings.clone(path)
		resolve_model_images(&m)
		m.import_scale = 1.0 / 32.0
		m.saved = m.version
	}
	return
}

save_md2 :: proc(path: string, m: scene.Mesh) -> (ok: bool, message: string) {
	bytes: []u8
	bytes, ok, message = write_md2(m, path)
	if !ok do return
	defer delete(bytes)
	native := native_path(path)
	if os.write_entire_file(native, bytes) != nil do return false, "could not write the file"
	return true, ""
}
