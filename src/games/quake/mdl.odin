// SPDX-License-Identifier: GPL-2.0-or-later
// Quake I models (.mdl): read and write, every frame kept.
//
// The layout is the published Quake alias model: header, one skin, texture positions,
// triangles and alias frames (a frame group's poses become frames, marked in Mesh.frame_loops).
// Quake is Z-up and odinray Y-up; triangles are reversed.
//
// The Quake palette is not copied. The writer stores a blank 64x64 skin and normal index 0;
// the reader skips pixels and normals. This keeps the format code free of game data.
package quake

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

// One skin entry: where its pixels are and where the next entry starts. A group holds several
// pictures shown in turn; the first stands for it.
@(private = "file")
mdl_skin_at :: proc(b: ^Bytes, at, size: int) -> (pixels, next: int, ok: bool) {
	if !in_range(b, at, 8) do return
	if get_i32(b, at) == 0 do return at + 4, at + 4 + size, in_range(b, at + 4, size)
	count := int(get_i32(b, at + 4))
	if count < 1 || count > 1024 do return
	first := at + 8 + count * 4
	return first, first + count * size, in_range(b, first, count * size)
}

// Skin number `index` of a model: palette numbers, a slice of data.
mdl_skin :: proc(data: []u8, index: int) -> (w, h: int, pixels: []u8, ok: bool) {
	b := Bytes{data = data}
	if len(data) < MDL_HEADER || string(data[:4]) != "IDPO" do return
	w, h = int(get_i32(&b, 52)), int(get_i32(&b, 56))
	if index < 0 || index >= int(get_i32(&b, 48)) || w <= 0 || h <= 0 || w > 4096 || h > 4096 do return
	at := MDL_HEADER
	for i in 0 ..= index {
		first, next := mdl_skin_at(&b, at, w * h) or_return
		if i == index do return w, h, data[first:][:w * h], true
		at = next
	}
	return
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
	if num_frames < 1 || num_frames > MDL_MAX_FRAMES || num_verts < 0 || num_verts > 65535 ||
	   num_tris < 0 || num_tris > 65535 || num_skins < 0 || num_skins > 1024 || skin_w < 0 || skin_h < 0 {
		return fail(&m, "the model's counts are out of range")
	}
	at := MDL_HEADER
	for _ in 0 ..< num_skins {
		_, next, skin_ok := mdl_skin_at(&b, at, skin_w * skin_h)
		if !skin_ok do return fail(&m, "the skin is damaged")
		at = next
	}
	append(&m.groups, strings.clone("skin"))
	append(&m.group_images, strings.clone(""))
	// Quake I folds a model's skin: the back half of the picture is to the right of the front.
	// A point on the seam has one texture position; a triangle facing backwards adds half the
	// skin width there.
	uvs := make([][2]f32, num_verts, context.temp_allocator)
	on_seam := make([]bool, num_verts, context.temp_allocator)
	for v in 0 ..< num_verts {
		if !in_range(&b, at, 12) do return fail(&m, "a texture position is damaged")
		on_seam[v] = get_i32(&b, at) != 0
		s := f32(get_i32(&b, at + 4)); t := f32(get_i32(&b, at + 8))
		uvs[v] = {s / max(f32(skin_w), 1), t / max(f32(skin_h), 1)}   // t counts from the top row, as odinray does
		at += 12
	}
	tris := make([][3]int, num_tris, context.temp_allocator)
	faces_front := make([]bool, num_tris, context.temp_allocator)
	for tr in 0 ..< num_tris {
		if !in_range(&b, at, 16) do return fail(&m, "a triangle is damaged")
		faces_front[tr] = get_i32(&b, at) != 0
		tris[tr] = {int(get_i32(&b, at + 4)), int(get_i32(&b, at + 8)), int(get_i32(&b, at + 12))}
		for k in 0 ..< 3 do if tris[tr][k] < 0 || tris[tr][k] >= num_verts do return fail(&m, "a triangle names a point that is not there")
		at += 16
	}
	loops := 0
	for f in 0 ..< num_frames {
		if !in_range(&b, at, 4) do return fail(&m, fmt.tprintf("frame %d is damaged", f + 1))
		grouped := get_i32(&b, at) != 0; at += 4
		poses, times := 1, 0
		if grouped {
			// Several poses the game plays round by itself: how many, the bounds of them all, when
			// each ends (seconds from the start), then each pose as a frame of its own.
			if !in_range(&b, at, 4 + 8) do return fail(&m, fmt.tprintf("frame %d is damaged", f + 1))
			poses = int(get_i32(&b, at)); at += 4 + 8
			if poses < 1 || poses > MDL_MAX_FRAMES do return fail(&m, fmt.tprintf("frame %d has a bad number of poses", f + 1))
			if !in_range(&b, at, poses * 4) do return fail(&m, fmt.tprintf("frame %d is damaged", f + 1))
			times = at; at += poses * 4
			loops += 1
		}
		if len(m.frame_names) + poses > MDL_MAX_FRAMES do return fail(&m, "more than 1024 frames")
		last := f32(0)
		for p in 0 ..< poses {
			if !in_range(&b, at, 8 + 16) do return fail(&m, fmt.tprintf("frame %d is damaged", f + 1))
			at += 8             // bboxmin/bboxmax: 3 position bytes + normal index each
			first := len(m.frame_names) == 0
			append(&m.frame_names, get_name(&b, at, 16)); at += 16
			if grouped {
				until := get_f32(&b, times + p * 4)
				if !(until > last && until < 1e6) do return fail(&m, fmt.tprintf("frame %d has a bad pose time", f + 1))
				last = until
				resize(&m.frame_loops, len(m.frame_names))   // single frames before it: no loop
				m.frame_loops[len(m.frame_loops) - 1] = {u16(loops), until}
			}
			if !first do append(&m.frames, make([dynamic]scene.Vec3))
			pos := &m.positions if first else &m.frames[len(m.frames) - 1]
			for _ in 0 ..< num_verts {
				if !in_range(&b, at, 4) do return fail(&m, fmt.tprintf("frame %d runs past the end", f + 1))
				q := [3]f32{f32(mdl_get_u8(&b, at)) * scale[0] + origin[0],
				            f32(mdl_get_u8(&b, at + 1)) * scale[1] + origin[1],
				            f32(mdl_get_u8(&b, at + 2)) * scale[2] + origin[2]}
				append(pos, md3_from_quake(q))
				at += 4
			}
		}
	}
	for tr, ti in tris {
		vs := []u32{u32(tr[0]), u32(tr[2]), u32(tr[1])}
		us := [][2]f32{uvs[tr[0]], uvs[tr[2]], uvs[tr[1]]}
		if !faces_front[ti] do for v, k in vs do if on_seam[v] do us[k].x += 0.5
		scene.mesh_add_face(&m, vs, us, 0, true)
	}
	if b.bad do return fail(&m, "the file is shorter than its header says")
	m.version += 1
	return m, true, ""
}

@(private)
mdl_loop_at :: proc(m: scene.Mesh, f: int) -> u16 { return m.frame_loops[f].loop if f < len(m.frame_loops) else 0 }

// How many frames the entry that starts at frame f holds: a loop's poses, or 1.
@(private)
mdl_loop_length :: proc(m: scene.Mesh, f: int) -> int {
	n := 1
	if loop := mdl_loop_at(m, f); loop != 0 do for f + n <= len(m.frames) && mdl_loop_at(m, f + n) == loop do n += 1
	return n
}

write_mdl :: proc(m: scene.Mesh, name: string) -> (bytes: []u8, ok: bool, message: string) {
	frames := 1 + len(m.frames)
	if frames > MDL_MAX_FRAMES do return nil, false, "more than 1024 frames"
	frame_pos := make([][]scene.Vec3, frames, context.temp_allocator)
	frame_pos[0] = m.positions[:]
	for f, i in m.frames {
		if len(f) != len(m.positions) do return nil, false, "an animation frame does not match the model's points"
		frame_pos[i + 1] = f[:]
	}
	// Quake stores one texture position per point, so split a point where faces use different UVs.
	Key :: struct { vertex: u32, uv: [2]f32 }
	key_index := make(map[Key]int, context.temp_allocator)
	keys: [dynamic]Key
	key_at :: proc(m: scene.Mesh, corner: u32, keys: ^[dynamic]Key, map_: ^map[Key]int) -> int {
		k := Key{m.corners[corner].vertex, m.corners[corner].uv}
		if i, found := map_[k]; found do return i
		map_[k] = len(keys^)
		append(keys, k)
		return len(keys^) - 1
	}
	tris: [dynamic][3]int
	max_tris := 0
	for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3, context.temp_allocator)
	for f in m.faces {
		tn := scene.mesh_face_triangles(m, m.positions[:], f, tri_buf)
		for ti in 0 ..< tn {
			c0 := key_at(m, tri_buf[ti * 3], &keys, &key_index)
			c1 := key_at(m, tri_buf[ti * 3 + 1], &keys, &key_index)
			c2 := key_at(m, tri_buf[ti * 3 + 2], &keys, &key_index)
			append(&tris, {c0, c2, c1})   // clockwise for Quake
		}
	}
	defer delete(keys)
	defer delete(tris)
	if len(keys) > 65535 || len(tris) > 65535 do return nil, false, "more than 65535 points or triangles"
	// Pick one scale/origin for every frame, as the MDL header does.
	lo, hi := [3]f32{1e30, 1e30, 1e30}, [3]f32{-1e30, -1e30, -1e30}
	radius := f32(0)
	for f in frame_pos do for p in f {
		q := md3_to_quake(p)
		lo = {min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z)}
		hi = {max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z)}
		radius = max(radius, math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z))
	}
	if len(m.positions) == 0 do lo, hi = {}, {}
	scale := [3]f32{1, 1, 1}
	for i in 0 ..< 3 {
		span := hi[i] - lo[i]
		scale[i] = span / 255 if span > 1e-6 else 1
	}
	origin := lo
	skin_w, skin_h := MDL_SKIN_SIZE, MDL_SKIN_SIZE
	out: [dynamic]u8
	put_name(&out, "IDPO", 4); out[3] = 'O'
	put_i32(&out, 6)
	for i in 0 ..< 3 do put_f32(&out, scale[i])
	for i in 0 ..< 3 do put_f32(&out, origin[i])
	put_f32(&out, radius)
	for _ in 0 ..< 3 do put_f32(&out, 0)   // eye position
	put_i32(&out, 1); put_i32(&out, i32(skin_w)); put_i32(&out, i32(skin_h))
	entries := 0   // a loop's poses are one entry
	for f := 0; f < frames; f += mdl_loop_length(m, f) do entries += 1
	put_i32(&out, i32(len(keys))); put_i32(&out, i32(len(tris))); put_i32(&out, i32(entries))
	put_i32(&out, 0); put_i32(&out, 0); put_f32(&out, 0)
	put_i32(&out, 0)   // single skin group
	for _ in 0 ..< skin_w * skin_h do append(&out, 0)
	for k in keys {
		put_i32(&out, 0)
		put_i32(&out, i32(math.round(k.uv.x * f32(skin_w))))
		put_i32(&out, i32(math.round(k.uv.y * f32(skin_h))))
	}
	for tri in tris {
		put_i32(&out, 1)   // facesfront
		for v in tri do put_i32(&out, i32(v))
	}
	entry_end := 0
	for f in 0 ..< frames {
		if f == entry_end {
			entry_end += mdl_loop_length(m, f)
			if mdl_loop_at(m, f) == 0 {
				put_i32(&out, 0)   // single frame
			} else {
				put_i32(&out, 1)
				put_i32(&out, i32(entry_end - f))
				append(&out, 0, 0, 0, 0, 255, 255, 255, 0)
				for p in f ..< entry_end do put_f32(&out, m.frame_loops[p].until)
			}
		}
		// bboxmin and bboxmax are four-byte mdL_vertex_t values: three positions + normal.
		append(&out, 0, 0, 0, 0, 255, 255, 255, 0)
		put_name(&out, m.frame_names[f] if f < len(m.frame_names) else "", 16)
		for k in keys {
			q := md3_to_quake(frame_pos[f][k.vertex])
			for i in 0 ..< 3 do append(&out, u8(clamp(math.round((q[i] - origin[i]) / scale[i]), 0, 255)))
			append(&out, 0)   // normal index: no Quake palette or normal table is copied
		}
	}
	set_i32(&out, 80, transmute(i32)f32(len(out)))
	return out[:], true, ""
}

load_mdl :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	native := native_path(path)
	data, err := os.read_entire_file(native, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_mdl(data)
	if ok {
		m.source = strings.clone(path)
		resolve_model_images(&m)
		m.import_scale = 1.0 / 32.0
		m.saved = m.version
	}
	return
}

save_mdl :: proc(path: string, m: scene.Mesh) -> (ok: bool, message: string) {
	bytes, wok, wmessage := write_mdl(m, path)
	if !wok do return false, wmessage
	defer delete(bytes)
	native := native_path(path)
	if os.write_entire_file(native, bytes) != nil do return false, "could not write the file"
	return true, ""
}
