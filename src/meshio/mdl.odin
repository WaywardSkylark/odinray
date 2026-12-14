// SPDX-License-Identifier: MIT
// Quake I models (.mdl): read and write, every frame kept.
//
// The layout is the published Quake alias model: header, one skin, texture positions,
// triangles and alias frames. Quake is Z-up and odinray Y-up; triangles are reversed.
//
// The Quake palette is not copied. The writer stores a blank 64x64 skin and normal index 0;
// the reader skips pixels and normals. This keeps the format code free of game data.
package meshio

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "src:scene"

MDL_HEADER :: 84
MDL_SKIN_SIZE :: 64
MDL_MAX_FRAMES :: 1024

@(private)
mdl_get_u8 :: proc(b: ^Bytes, at: int) -> u8 {
	if !in_range(b, at, 1) do return 0
	return b.data[at]
}

read_mdl :: proc(data: []u8) -> (m: scene.Mesh, ok: bool, message: string) {
	b := Bytes{data = data}
	fail :: proc(m: ^scene.Mesh, what: string) -> (scene.Mesh, bool, string) {
		scene.mesh_destroy(m)
		return {}, false, what
	}
	if len(data) < MDL_HEADER || string(data[:4]) != "IDPO" do return fail(&m, "not a Quake model (no IDPO at the start)")
	if v := get_i32(&b, 4); v != 6 do return fail(&m, fmt.tprintf("MDL version %d, expected 6", v))
	scale := [3]f32{get_f32(&b, 8), get_f32(&b, 12), get_f32(&b, 16)}
	origin := [3]f32{get_f32(&b, 20), get_f32(&b, 24), get_f32(&b, 28)}
	skin_w := int(get_i32(&b, 52)); skin_h := int(get_i32(&b, 56))
	num_verts := int(get_i32(&b, 60)); num_tris := int(get_i32(&b, 64)); num_frames := int(get_i32(&b, 68))
	num_skins := int(get_i32(&b, 48))
	if num_frames < 1 || num_frames > MDL_MAX_FRAMES || num_verts < 0 || num_tris < 0 || num_skins < 0 ||
	   skin_w < 0 || skin_h < 0 {
		return fail(&m, "the model's counts are out of range")
	}
	at := MDL_HEADER
	// One skin group. A group skin has a count and frames; only the first picture is used here.
	if num_skins > 0 {
		if !in_range(&b, at, 4) do return fail(&m, "the skin is damaged")
		group := get_i32(&b, at); at += 4
		if group != 0 do return fail(&m, "grouped MDL skins are not supported")
	}
	skin_bytes := skin_w * skin_h
	if skin_bytes > 0 {
		if !in_range(&b, at, skin_bytes) do return fail(&m, "the skin is damaged")
		at += skin_bytes
	}
	append(&m.groups, strings.clone("skin"))
	append(&m.group_images, strings.clone(""))
	uvs := make([][2]f32, num_verts, context.temp_allocator)
	for v in 0 ..< num_verts {
		if !in_range(&b, at, 12) do return fail(&m, "a texture position is damaged")
		s := f32(get_i32(&b, at + 4)); t := f32(get_i32(&b, at + 8))
		uvs[v] = {s / max(f32(skin_w), 1), 1 - t / max(f32(skin_h), 1)}
		at += 12
	}
	tris := make([][3]int, num_tris, context.temp_allocator)
	for tr in 0 ..< num_tris {
		if !in_range(&b, at, 16) do return fail(&m, "a triangle is damaged")
		tris[tr] = {int(get_i32(&b, at + 4)), int(get_i32(&b, at + 8)), int(get_i32(&b, at + 12))}
		for k in 0 ..< 3 do if tris[tr][k] < 0 || tris[tr][k] >= num_verts do return fail(&m, "a triangle names a point that is not there")
		at += 16
	}
	for f in 0 ..< num_frames {
		if !in_range(&b, at, 4 + 6 + 16) do return fail(&m, fmt.tprintf("frame %d is damaged", f + 1))
		_ = get_i32(&b, at)   // frame type (single)
		at += 4
		at += 6             // bbox bytes, not needed: points carry their positions
		name := get_name(&b, at, 16); at += 16
		append(&m.frame_names, name)
		if f > 0 do append(&m.frames, make([dynamic]scene.Vec3))
		pos := &m.positions if f == 0 else &m.frames[f - 1]
		for v in 0 ..< num_verts {
			if !in_range(&b, at, 4) do return fail(&m, fmt.tprintf("frame %d runs past the end", f + 1))
			q := [3]f32{f32(mdl_get_u8(&b, at)) * scale[0] + origin[0],
			            f32(mdl_get_u8(&b, at + 1)) * scale[1] + origin[1],
			            f32(mdl_get_u8(&b, at + 2)) * scale[2] + origin[2]}
			append(pos, from_quake(q))
			at += 4
		}
	}
	for tr in tris {
		// reverse clockwise triangles
		vs := []u32{u32(tr[0]), u32(tr[2]), u32(tr[1])}
		us := [][2]f32{uvs[tr[0]], uvs[tr[2]], uvs[tr[1]]}
		scene.mesh_add_face(&m, vs, us, 0, true)
	}
	if b.bad do return fail(&m, "the file is shorter than its header says")
	m.version += 1
	return m, true, ""
}

write_mdl :: proc(m: scene.Mesh, name: string) -> (bytes: []u8, ok: bool, message: string) {
	frames := 1 + len(m.frames)
	if frames > MDL_MAX_FRAMES do return nil, false, "more than 1024 frames"
	if len(m.positions) > 65535 do return nil, false, "more than 65535 points"
	frame_pos := make([][]scene.Vec3, frames, context.temp_allocator)
	frame_pos[0] = m.positions[:]
	for f, i in m.frames {
		if len(f) != len(m.positions) do return nil, false, "an animation frame does not match the model's points"
		frame_pos[i + 1] = f[:]
	}
	// Pick one scale/origin for every frame, as the MDL header does.
	lo, hi := [3]f32{1e30, 1e30, 1e30}, [3]f32{-1e30, -1e30, -1e30}
	for f in frame_pos do for p in f {
		q := to_quake(p)
		lo = {min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z)}
		hi = {max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z)}
	}
	if len(m.positions) == 0 do lo, hi = {}, {}
	scale := [3]f32{1, 1, 1}
	for i in 0 ..< 3 {
		span := hi[i] - lo[i]
		scale[i] = span / 255 if span > 1e-6 else 1
	}
	origin := lo
	// Build triangles and texture positions for all corners.
	tris: [dynamic][2][3]int
	defer delete(tris)
	for f in m.faces {
		for k in 1 ..< f.count - 1 {
			a := int(m.corners[f.first].vertex)
			c := int(m.corners[f.first + u32(k)].vertex)
			b := int(m.corners[f.first + u32(k) + 1].vertex)
			append(&tris, [2][3]int{{a, b, c}, {a, c, b}})
		}
	}
	if len(tris) > 65535 do return nil, false, "more than 65535 triangles"
	skin_w, skin_h := MDL_SKIN_SIZE, MDL_SKIN_SIZE
	ofs_skins := MDL_HEADER
	ofs_st := ofs_skins + 4 + skin_w * skin_h
	ofs_tris := ofs_st + len(m.positions) * 12
	ofs_frames := ofs_tris + len(tris) * 16
	frame_size := 4 + 6 + 16 + len(m.positions) * 4
	out: [dynamic]u8
	put_name(&out, "IDPO", 4); out[3] = 'O'
	put_i32(&out, 6)
	for i in 0 ..< 3 do put_f32(&out, scale[i])
	for i in 0 ..< 3 do put_f32(&out, origin[i])
	put_f32(&out, math.sqrt(max(hi.x * hi.x + hi.y * hi.y + hi.z * hi.z, 0)))
	for _ in 0 ..< 3 do put_f32(&out, 0)   // eye position
	put_i32(&out, 1); put_i32(&out, i32(skin_w)); put_i32(&out, i32(skin_h))
	put_i32(&out, i32(len(m.positions))); put_i32(&out, i32(len(tris))); put_i32(&out, i32(frames))
	put_i32(&out, 0); put_i32(&out, 0); put_f32(&out, 0)
	put_i32(&out, 0)   // single skin group
	for _ in 0 ..< skin_w * skin_h do append(&out, 0)
	// Texture positions are per point. MDL's t runs down the picture.
	for p, i in m.positions {
		uv := [2]f32{}
		for c in m.corners do if int(c.vertex) == i { uv = c.uv; break }
		_ = p
		put_i32(&out, 0)
		put_i32(&out, i32(math.round(uv.x * f32(skin_w))))
		put_i32(&out, i32(math.round((1 - uv.y) * f32(skin_h))))
	}
	for tri in tris {
		put_i32(&out, 1)   // facesfront
		for v in tri[0] do put_i32(&out, i32(v))
	}
	for f in 0 ..< frames {
		put_i32(&out, 0)   // single frame
		fmin, fmax := [3]u8{}, [3]u8{}
		for i in 0 ..< 3 {
			fmin[i] = 0; fmax[i] = 255
		}
		append(&out, fmin[0], fmin[1], fmin[2], fmax[0], fmax[1], fmax[2])
		put_name(&out, m.frame_names[f] if f < len(m.frame_names) else "", 16)
		for p in frame_pos[f] {
			q := to_quake(p)
			for i in 0 ..< 3 do append(&out, u8(clamp(math.round((q[i] - origin[i]) / scale[i]), 0, 255)))
			append(&out, 0)   // normal index: the Quake palette/normals are not copied
		}
	}
	_ = ofs_frames
	return out[:], true, ""
}

load_mdl :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_mdl(data)
	if ok {
		m.source = strings.clone(path)
		m.saved = m.version
	}
	return
}

save_mdl :: proc(path: string, m: scene.Mesh) -> (ok: bool, message: string) {
	bytes, wok, wmessage := write_mdl(m, path)
	if !wok do return false, wmessage
	defer delete(bytes)
	if os.write_entire_file(path, bytes) != nil do return false, "could not write the file"
	return true, ""
}
