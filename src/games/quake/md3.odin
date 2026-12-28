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
import "src:lib/models/md3"
import "src:scene"

MD3_HEADER :: 108
MD3_FRAME :: 56
MD3_TAG :: 112
MD3_SURFACE :: 108
// The format's limits; a file past them does not load anywhere.
MD3_MAX_FRAMES :: 1024
MD3_MAX_TAGS :: 16
MD3_MAX_SURFACES :: 32
MD3_MAX_VERTS :: 4096
MD3_MAX_TRIANGLES :: 8192
// What Quake III and OpenArena take in one surface; with more, the game refuses the whole model.
MD3_GAME_VERTS :: 999
MD3_GAME_TRIANGLES :: 1999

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

// A packed normal: two angles, of which the writer cuts what is past the step. So they are read a little past it, and
// written again they are the same bytes.
@(private)
md3_normal :: proc(packed: u16) -> [3]f32 {
	STEP :: 2 * math.PI / 255
	if packed == 128 do return {0, 0, -1}   // straight down has a code of its own
	round, down := int(packed >> 8), int(packed & 255)
	lat := (f32(round) + 0.01) * STEP if round < 128 else (f32(round - 256) - 0.01) * STEP
	lng := (f32(down) + 0.01) * STEP if down < 128 else f32(down) * 2 * math.PI / 256
	return {math.cos(lat) * math.sin(lng), math.sin(lat) * math.sin(lng), math.cos(lng)}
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
		shader := get_name(&b, ofs_shaders, 64) if num_shaders > 0 else ""
		append(&m.group_images, shader)
		append(&m.group_shaders, strings.clone(shader))
		base := u32(len(m.positions))
		for f in 0 ..< num_frames {
			pos := &m.positions if f == 0 else &m.frames[f - 1]
			for v in 0 ..< num_verts {
				p := ofs_xyz + (f * num_verts + v) * 8
				q := [3]f32{f32(get_i16(&b, p)), f32(get_i16(&b, p + 2)), f32(get_i16(&b, p + 4))} / 64
				append(pos, md3_from_quake(q))
			}
		}
		for v in 0 ..< num_verts do for f in 0 ..< num_frames {
			append(&m.kept_normals, md3_from_quake(md3_normal(u16(get_i16(&b, ofs_xyz + (f * num_verts + v) * 8 + 6)))))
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
	frames := scene.mesh_all_frames(&m)
	for f in m.faces {
		v := [3]u32{m.corners[f.first].vertex, m.corners[f.first + 1].vertex, m.corners[f.first + 2].vertex}
		scene.mesh_keep_normals(&m, frames, v, v)
	}
	m.version += 1
	return m, true, ""
}

// Little-endian byte helpers shared by the MD2 and MDL exporters.
@(private)
put_i32 :: proc(out: ^[dynamic]u8, v: i32) { u := u32(v); append(out, u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24)) }
@(private)
put_f32 :: proc(out: ^[dynamic]u8, v: f32) { put_i32(out, transmute(i32)v) }
@(private)
put_name :: proc(out: ^[dynamic]u8, s: string, size: int) {
	n := min(len(s), size - 1)   // always ends with a zero
	append(out, ..transmute([]u8)s[:n])
	for _ in n ..< size do append(out, 0)
}
@(private)
set_i32 :: proc(out: ^[dynamic]u8, at: int, v: i32) { u := u32(v); out[at], out[at + 1], out[at + 2], out[at + 3] = u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24) }

// What a surface of the file may hold: all the format can (q3map2 takes that), or what the game
// loads, for which a bigger group is split into several surfaces.
MD3_Limits :: struct {points, triangles: int}
GAME_LIMITS :: MD3_Limits{MD3_GAME_VERTS, MD3_GAME_TRIANGLES}
MD3_Fit :: enum { Format, Game }

MD3_Key :: struct { vertex: u32, uv: [2]f32, kept: i32 }   // kept: the normal the model came with, counted from 1
// A surface to write: some of a group's points and triangles.
MD3_Part :: struct {
	name:   string,
	group:  int,
	keys:   []MD3_Key,   // the group's points: one per different (point, texture position) pair
	all:    [][3]i32,    // the group's triangles, clockwise for Quake, into keys
	points: []i32,       // this surface's points, into keys
	tris:   [][3]i32,    // and its triangles, into points
}

// The surfaces a mesh makes, one per group that has faces or more when split. In temp memory.
// shortcut: a split takes triangles in the mesh's order; one in a shuffled order makes more
// surfaces than it needs, so grow them over neighbours if real models hit the 32.
md3_parts :: proc(m: scene.Mesh, fit: MD3_Fit, limits := GAME_LIMITS) -> []MD3_Part {
	context.allocator = context.temp_allocator
	groups := max(len(m.groups), 1)
	keys := make([][dynamic]MD3_Key, groups)
	tris := make([][dynamic][3]i32, groups)
	index := make([]map[MD3_Key]i32, groups)
	max_tris := 0
	for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
	tri_buf := make([]u32, max_tris * 3)
	used := make([]bool, groups)
	whole := m
	corner_normals := scene.mesh_corner_normals(&whole)
	for f in m.faces {
		g := int(f.group)
		if g >= groups do continue
		used[g] = true
		tn := scene.mesh_face_triangles(m, m.positions[:], f, tri_buf)
		for ti in 0 ..< tn {
			tri: [3]i32
			for c, k in ([3]u32{tri_buf[ti * 3], tri_buf[ti * 3 + 2], tri_buf[ti * 3 + 1]}) {
				key := MD3_Key{m.corners[c].vertex, m.corners[c].uv, corner_normals[c] + 1 if corner_normals != nil else 0}
				i, found := index[g][key]
				if !found {
					i = i32(len(keys[g]))
					index[g][key] = i
					append(&keys[g], key)
				}
				tri[k] = i
			}
			append(&tris[g], tri)
		}
	}

	out: [dynamic]MD3_Part
	for g in 0 ..< groups {
		if !used[g] do continue
		part := MD3_Part{name = m.groups[g] if g < len(m.groups) else "surface", group = g, keys = keys[g][:], all = tris[g][:]}
		if fit == .Format || len(keys[g]) <= limits.points && len(tris[g]) <= limits.triangles {
			points := make([]i32, len(keys[g]))
			for &p, i in points do p = i32(i)
			part.points, part.tris = points, tris[g][:]
			append(&out, part)
			continue
		}
		at := make([]i32, len(keys[g]))   // each point's place in the surface being filled, or -1
		for &a in at do a = -1
		points: [dynamic]i32
		filled: [dynamic][3]i32
		for t, ti in tris[g] {
			fresh := 0
			for i, k in t do if at[i] < 0 && (k == 0 || i != t[0]) && (k < 2 || i != t[1]) do fresh += 1
			if len(points) + fresh > limits.points || len(filled) == limits.triangles {
				part.points, part.tris = points[:], filled[:]
				append(&out, part)
				for i in points do at[i] = -1
				points, filled = {}, {}
			}
			own: [3]i32
			for i, k in t {
				if at[i] < 0 {
					at[i] = i32(len(points))
					append(&points, i)
				}
				own[k] = at[i]
			}
			append(&filled, own)
			if ti == len(tris[g]) - 1 {
				part.points, part.tris = points[:], filled[:]
				append(&out, part)
			}
		}
	}
	// The pieces of a group need names of their own: a skin file names each surface.
	for &p, i in out {
		if i == 0 || out[i - 1].group != p.group do continue
		base := p.name[:min(len(p.name), 48)]
		for n := 2; ; n += 1 {
			p.name = fmt.tprintf("%s_part%d", base, n)
			taken := false
			for other, j in out do if j != i && strings.equal_fold(other.name, p.name) do taken = true
			if !taken do break
		}
	}
	return out[:]
}

// The file bytes for a mesh, or a message saying why it cannot be an MD3 (too many points in a
// part, a point too far out for 16-bit numbers). Each group becomes a surface, or several to fit the
// game. The caller owns the bytes.
write_md3 :: proc(m: scene.Mesh, name: string, fit := MD3_Fit.Format, limits := GAME_LIMITS) -> (bytes: []u8, ok: bool, message: string) {
	frames := 1 + len(m.frames)
	frame_pos := make([][]scene.Vec3, frames, context.temp_allocator)
	frame_pos[0] = m.positions[:]
	for f, i in m.frames {
		if len(f) != len(m.positions) do return nil, false, "an animation frame does not match the model's points"
		frame_pos[i + 1] = f[:]
	}
	if frames > MD3_MAX_FRAMES do return nil, false, "more than 1024 frames"
	if len(m.tags) > MD3_MAX_TAGS do return nil, false, "more than 16 tags"
	parts := md3_parts(m, fit, limits)
	if len(parts) > MD3_MAX_SURFACES do return nil, false, "more than 32 parts"
	for p in parts do if len(p.points) > MD3_MAX_VERTS || len(p.tris) > MD3_MAX_TRIANGLES {
		return nil, false, fmt.tprintf("part %q has %d points and %d triangles; an MD3 takes %d and %d", p.name, len(p.points), len(p.tris), MD3_MAX_VERTS, MD3_MAX_TRIANGLES)
	}
	for p in frame_pos do for v in p do for x in md3_to_quake(v) do if abs(x) * 64 > 32767 do return nil, false, "a point is more than 511 units from the middle"

	// Avoid allocating all animation samples when the points alone exceed the file limit.
	point_count := 0
	for part in parts do point_count += len(part.points) * frames
	if point_count > md3.MAX_FILE / size_of(md3.Point) do return nil, false, "the MD3 file would be larger than 64 MiB"

	header: md3.Header
	copy(header.name[:63], name)
	model := md3.Model{
		header = &header,
		frames = make([]md3.Frame, frames, context.temp_allocator),
		tag_count = len(m.tags),
		tags = make([]md3.Tag, frames * len(m.tags), context.temp_allocator),
		surfaces = make([]md3.Surface, len(parts), context.temp_allocator),
	}

	// Bounds cover only the points this file's faces use: a player's head.md3 holds the whole
	// model's points, and Quake III sizes the head on the status bar from these bounds.
	point_used := make([]bool, len(m.positions), context.temp_allocator)
	for f in m.faces {
		if int(f.group) >= max(len(m.groups), 1) do continue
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
		frame := &model.frames[f]
		frame.bounds = {lo, hi}
		frame.radius = radius
		if f < len(m.frame_names) do copy(frame.name[:15], m.frame_names[f])
		for t, i in m.tags {
			tf := t.frames[f] if f < len(t.frames) else scene.Mesh_Tag_Frame{axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}
			tag := &model.tags[f * model.tag_count + i]
			copy(tag.name[:63], t.name)
			tag.pose.origin = md3_to_quake(tf.origin)
			// Inverse of the reader's basis conversion: [P^T c0, P^T (-c2), P^T c1].
			tag.pose.axis = {md3_to_quake(tf.axis[0]), md3_to_quake(-tf.axis[2]), md3_to_quake(tf.axis[1])}
		}
	}

	for part, si in parts {
		surface := &model.surfaces[si]
		surface.name = part.name
		surface.shaders = make([]md3.Shader, 1, context.temp_allocator)
		if part.group < len(m.group_images) do copy(surface.shaders[0].name[:63], m.group_images[part.group])
		surface.indices = make([]i32, 3 * len(part.tris), context.temp_allocator)
		for &tri, i in part.tris do copy(surface.indices[3 * i:], tri[:])
		surface.uv = make([]md3.UV, len(part.points), context.temp_allocator)
		for i, j in part.points do surface.uv[j] = part.keys[i].uv
		surface.points = make([]md3.Point, frames * len(part.points), context.temp_allocator)

		// Smooth normals per frame, in Quake space: each point takes the faces around it, those in
		// the group's other surfaces too, so a split leaves no seam in the light.
		normals := make([][3]f32, len(part.keys), context.temp_allocator)
		for f in 0 ..< frames {
			for &n in normals do n = {}
			for t in part.all {
				a := md3_to_quake(frame_pos[f][part.keys[t[0]].vertex])
				b := md3_to_quake(frame_pos[f][part.keys[t[1]].vertex])
				c := md3_to_quake(frame_pos[f][part.keys[t[2]].vertex])
				n := linalg.cross(c - a, b - a)   // the triangle is clockwise, so this looks out
				l := linalg.length(n)
				if l == 0 do continue
				n /= l
				// Weighed by its angle at the point: how a surface is cut into triangles, and how big
				// its neighbours are, says nothing about which way it faces.
				angle :: proc(at, b, c: [3]f32) -> f32 {
					u, v := b - at, c - at
					return math.atan2(linalg.length(linalg.cross(u, v)), linalg.dot(u, v))
				}
				normals[t[0]] += n * angle(a, b, c)
				normals[t[1]] += n * angle(b, c, a)
				normals[t[2]] += n * angle(c, a, b)
			}
			for i, j in part.points {
				q := md3_to_quake(frame_pos[f][part.keys[i].vertex])
				l := linalg.length(normals[i])
				n := normals[i] / l if l > 1e-12 else scene.Vec3{0, 0, 1}
				if kept := part.keys[i].kept; kept > 0 do n = md3_to_quake(scene.mesh_kept_normal(m, kept - 1, f))
				point, err := md3.pack_point(q, n)
				if err != "" do return nil, false, "a point or its normal has an invalid coordinate"
				surface.points[f * len(part.points) + j] = point
			}
		}
	}
	data, err := md3.write(&model)
	switch err {
	case "": return data, true, ""
	case "MD3 length": return nil, false, "the MD3 file would be larger than 64 MiB"
	case "MD3 surface name": return nil, false, "a part name contains a zero byte"
	case "Invalid MD3 texture coordinates": return nil, false, "a texture coordinate is invalid or too large"
	case "Invalid MD3 tag", "Invalid MD3 tag axis": return nil, false, "a tag has an invalid or oversized position or axis"
	case "Invalid MD3 frame": return nil, false, "an animation frame has invalid bounds"
	}
	return nil, false, "the mesh cannot be stored in an MD3 file"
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
