// SPDX-License-Identifier: GPL-2.0-or-later
// Taking a mesh apart and putting meshes together.
package scene

import "core:math/linalg"
import "core:strings"

// Move picked faces into a new Mesh (points, frames, groups, images, names and tags included),
// leaving them out of m and dropping m's now unused points. Refuses without changing either
// mesh on a bad face index or empty selection.
mesh_separate :: proc(m: ^Mesh, faces: []int) -> (part: Mesh, ok: bool) {
	if len(faces) == 0 do return {}, false
	selected := make([]bool, len(m.faces), context.temp_allocator)
	count := 0
	for fi in faces {
		if fi < 0 || fi >= len(m.faces) do return {}, false
		if !selected[fi] {
			selected[fi] = true
			count += 1
		}
	}
	if count == 0 do return {}, false
	part.version = 1   // no `source`: it is a new model, saved to a file of its own (never over m's)
	for b in m.bones {
		c := b
		c.name = strings.clone(b.name)
		append(&part.bones, c)
	}
	mesh_skin_ensure_len(m, len(m.positions))
	remap := make([]int, len(m.positions), context.temp_allocator)
	for &r in remap do r = -1
	// Collect only the points the picked faces use.
	for f, fi in m.faces {
		if !selected[fi] do continue
		for k in 0 ..< f.count {
			v := m.corners[f.first + k].vertex
			if remap[v] >= 0 do continue
			remap[v] = len(part.positions)
			append(&part.positions, m.positions[v])
			if len(m.skin) > 0 do append(&part.skin, mesh_skin_valid(&part, m.skin[v]))
		}
	}
	for old_frame in m.frames {
		nf: [dynamic]Vec3
		resize(&nf, len(part.positions))
		for new, old in remap do if new >= 0 do nf[new] = old_frame[old]
		append(&part.frames, nf)
	}
	for f, fi in m.faces {
		if !selected[fi] do continue
		first := u32(len(part.corners))
		for k in 0 ..< f.count {
			c := m.corners[f.first + k]
			c.vertex = u32(remap[c.vertex])
			append(&part.corners, c)
		}
		append(&part.faces, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	for g in m.groups do append(&part.groups, strings.clone(g))
	for n in m.frame_names do append(&part.frame_names, strings.clone(n))
	append(&part.frame_loops, ..m.frame_loops[:])
	append(&part.kept_normals, ..m.kept_normals[:])
	append(&part.kept_triangles, ..m.kept_triangles[:])
	for g in m.group_shaders do append(&part.group_shaders, strings.clone(g))
	for g in m.group_images do append(&part.group_images, strings.clone(g))
	for g in m.group_texture_paths do append(&part.group_texture_paths, strings.clone(g))
	append(&part.group_alpha_cutoff, ..m.group_alpha_cutoff[:])
	append(&part.group_alpha_invert, ..m.group_alpha_invert[:])
	append(&part.group_emission, ..m.group_emission[:])
	append(&part.group_opacity, ..m.group_opacity[:])
	append(&part.group_look, ..m.group_look[:])
	for g in m.group_mask do append(&part.group_mask, strings.clone(g))
	for g in m.group_fullbright do append(&part.group_fullbright, strings.clone(g))
	part.import_color = m.import_color
	part.has_import_color = m.has_import_color
	part.import_scale = m.import_scale
	part.lightmap = strings.clone(m.lightmap)
	for t in m.tags {
		c := Mesh_Tag{name = strings.clone(t.name)}
		append(&c.frames, ..t.frames[:])
		append(&part.tags, c)
	}
	// Remove the moved faces from m and drop points only they used.
	corners: [dynamic]Mesh_Corner
	faces_out: [dynamic]Mesh_Face
	for f, fi in m.faces {
		if selected[fi] do continue
		first := u32(len(corners))
		for k in 0 ..< f.count do append(&corners, m.corners[f.first + k])
		append(&faces_out, Mesh_Face{first, f.count, f.group, f.smooth})
	}
	delete(m.corners)
	delete(m.faces)
	m.corners, m.faces = corners, faces_out
	_ = mesh_drop_unused(m)
	m.version += 1
	mesh_looks_trim(&part)
	mesh_pose_refresh(m)
	mesh_pose_refresh(&part)
	return part, true
}

@(private)
mesh_attach_group :: proc(dst: ^Mesh, src: Mesh, src_groups: []int, looks: []u32) {
	looked := false
	for look in looks do looked |= look != 0
	if looked && len(dst.groups) == 0 do append(&dst.groups, strings.clone("plain"))   // its faces keep a group of their own
	// Keep the per-group image data and the cut-out settings parallel to groups on dst first.
	for len(dst.group_images) < len(dst.groups) do append(&dst.group_images, strings.clone(""))
	for len(dst.group_texture_paths) < len(dst.groups) do append(&dst.group_texture_paths, strings.clone(""))
	for len(dst.group_alpha_cutoff) < len(dst.groups) do append(&dst.group_alpha_cutoff, 0)
	for len(dst.group_alpha_invert) < len(dst.groups) do append(&dst.group_alpha_invert, false)
	for g, gi in src.groups {
		idx := -1
		shader := src.group_shaders[gi] if gi < len(src.group_shaders) else ""
		for d, di in dst.groups {
			if shader != (dst.group_shaders[di] if di < len(dst.group_shaders) else "") do continue
			if d == g && group_mask(dst^, di) == group_mask(src, gi) && group_look(dst^, di) == (looks[gi] if gi < len(looks) else 0) {
				idx = di
				break
			}
		}
		src_cutoff := src.group_alpha_cutoff[gi] if gi < len(src.group_alpha_cutoff) else 0
		src_invert := gi < len(src.group_alpha_invert) && src.group_alpha_invert[gi]
		src_glow := src.group_emission[gi] if gi < len(src.group_emission) else {}
		if idx < 0 {
			idx = len(dst.groups)
			append(&dst.groups, strings.clone(group_free_name(dst^, g if g != "" || gi >= len(looks) || looks[gi] == 0 else "part")))
			if gi < len(looks) && looks[gi] != 0 {
				for len(dst.group_look) < idx do append(&dst.group_look, 0)
				append(&dst.group_look, looks[gi])
			}
			if mask := group_mask(src, gi); mask != "" do group_mask_put(dst, idx, mask)
			img := ""
			if gi < len(src.group_images) do img = src.group_images[gi]
			texture_path := ""
			if gi < len(src.group_texture_paths) do texture_path = src.group_texture_paths[gi]
			if shader != "" {
				for len(dst.group_shaders) < idx do append(&dst.group_shaders, "")
				append(&dst.group_shaders, strings.clone(shader))
			}
			append(&dst.group_images, strings.clone(img))
			append(&dst.group_texture_paths, strings.clone(texture_path))
			append(&dst.group_alpha_cutoff, src_cutoff)
			append(&dst.group_alpha_invert, src_invert)
			for len(dst.group_emission) < idx do append(&dst.group_emission, Vec3{})
			if src_glow != {} do append(&dst.group_emission, src_glow)
			if gi < len(src.group_opacity) && src.group_opacity[gi] > 0 {
				for len(dst.group_opacity) < idx do append(&dst.group_opacity, 0)
				append(&dst.group_opacity, src.group_opacity[gi])
			}
			if gi < len(src.group_fullbright) && src.group_fullbright[gi] != "" {
				for len(dst.group_fullbright) < idx do append(&dst.group_fullbright, strings.clone(""))
				append(&dst.group_fullbright, strings.clone(src.group_fullbright[gi]))
			}
		} else {
			if idx < len(dst.group_images) && dst.group_images[idx] == "" {
				img := ""
				if gi < len(src.group_images) do img = src.group_images[gi]
				if img != "" do dst.group_images[idx] = strings.clone(img)
			}
			if idx < len(dst.group_texture_paths) && dst.group_texture_paths[idx] == "" {
				texture_path := ""
				if gi < len(src.group_texture_paths) do texture_path = src.group_texture_paths[gi]
				if texture_path != "" do dst.group_texture_paths[idx] = strings.clone(texture_path)
			}
			if idx < len(dst.group_alpha_cutoff) && dst.group_alpha_cutoff[idx] == 0 && src_cutoff > 0 {
				dst.group_alpha_cutoff[idx] = src_cutoff
				dst.group_alpha_invert[idx] = src_invert
			}
		}
		src_groups[gi] = idx
	}
	for len(dst.group_images) < len(dst.groups) do append(&dst.group_images, strings.clone(""))
	for len(dst.group_texture_paths) < len(dst.groups) do append(&dst.group_texture_paths, strings.clone(""))
	for len(dst.group_alpha_cutoff) < len(dst.groups) do append(&dst.group_alpha_cutoff, 0)
	for len(dst.group_alpha_invert) < len(dst.groups) do append(&dst.group_alpha_invert, false)
}

// Append src's points (transformed by xf, which takes src local space into dst local space),
// faces, corners/UVs and groups into dst. Equal frame counts append frame by frame; a source
// with no animation frames copies its base points into every dst frame; any other mismatch is
// refused before anything changes. A negative determinant mirrors faces and reverses winding.
mesh_attach :: proc(dst: ^Mesh, src: Mesh, xf: Mat4, looks: []u32 = nil) -> bool {
	src := src
	if len(src.groups) == 0 && len(looks) > 0 {
		src.groups = make([dynamic]string, 1, context.temp_allocator)
		src.groups[0] = "part"
	}
	if len(src.frames) > 0 && len(src.frames) != len(dst.frames) do return false
	// Atomic: all validation is here before the first write to dst.
	m00, m01, m02 := xf[0][0], xf[0][1], xf[0][2]
	m10, m11, m12 := xf[1][0], xf[1][1], xf[1][2]
	m20, m21, m22 := xf[2][0], xf[2][1], xf[2][2]
	det := m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20)
	flip := det < 0
	transform :: proc(xf: Mat4, p: Vec3) -> Vec3 {
		v := linalg.matrix_mul_vector(xf, [4]f32{p.x, p.y, p.z, 1})
		if abs(v[3]) > 1e-9 && abs(v[3] - 1) > 1e-6 do return Vec3{v.x / v[3], v.y / v[3], v.z / v[3]}
		return Vec3{v.x, v.y, v.z}
	}
	// Groups first (no failure below this point, so dst is changed only as a whole).
	src_group_map := make([]int, len(src.groups), context.temp_allocator)
	for &m in src_group_map do m = 0
	mesh_attach_group(dst, src, src_group_map, looks)
	// Two meshes' baked light can't share one picture: the joined mesh goes without.
	if dst.lightmap != src.lightmap {
		delete(dst.lightmap)
		dst.lightmap = ""
	}
	old_n := len(dst.positions)
	base := u32(len(dst.positions))
	for p in src.positions do append(&dst.positions, transform(xf, p))
	if len(src.frames) > 0 {
		for frame, fi in src.frames {
			for p in frame do append(&dst.frames[fi], transform(xf, p))
		}
	} else {
		for &frame in dst.frames {
			for p in src.positions do append(&frame, transform(xf, p))
		}
	}
	// Keep dst's skin long enough for forward appended points. A source with a skin contributes
	// its weights where its bones exist in dst; otherwise its bones come along and are remapped.
	if len(src.skin) > 0 || len(dst.skin) > 0 {
		if len(dst.skin) > 0 {
			mesh_skin_ensure_len(dst, old_n)
		} else if len(src.skin) > 0 {
			for _ in 0 ..< old_n do append(&dst.skin, {})
		}
		merge_bones := false
		if len(src.skin) > 0 {
			for s in src.skin {
				for k in 0 ..< 4 {
					w := s.weight[k]
					if !(w > 0) do continue
					b := int(s.bone[k])
					if b < 0 || b >= len(src.bones) do continue
					if b >= len(dst.bones) do merge_bones = true
				}
			}
		}
		bone_offset := 0
		if merge_bones {
			bone_offset = len(dst.bones)
			for b in src.bones {
				c := b
				c.name = strings.clone(b.name)
				c.rest = xf * b.rest
				c.turn = 1
				c.move = {}
				if c.parent >= 0 do c.parent += bone_offset
				append(&dst.bones, c)
			}
		}
		for i in 0 ..< len(src.positions) {
			out: Mesh_Skin
			if i < len(src.skin) {
				s := src.skin[i]
				for k in 0 ..< 4 {
					w := s.weight[k]
					if !(w > 0) do continue
					b := int(s.bone[k])
					if b < 0 || b >= len(src.bones) do continue
					if merge_bones do b += bone_offset
					if b >= len(dst.bones) do continue
					out.bone[k] = u16(b)
					out.weight[k] = w
				}
			}
			append(&dst.skin, mesh_skin_valid(dst, out))
		}
	}
	for f in src.faces {
		first := u32(len(dst.corners))
		group := u16(0)
		if int(f.group) < len(src_group_map) do group = u16(src_group_map[f.group])
		if flip {
			for k := int(f.count) - 1; k >= 0; k -= 1 {
				c := src.corners[f.first + u32(k)]
				c.vertex = base + c.vertex
				append(&dst.corners, c)
			}
		} else {
			for k in 0 ..< f.count {
				c := src.corners[f.first + k]
				c.vertex = base + c.vertex
				append(&dst.corners, c)
			}
		}
		append(&dst.faces, Mesh_Face{first, f.count, group, f.smooth})
	}
	mesh_take_normals(dst, &src, xf, len(dst.faces) - len(src.faces))
	dst.version += 1
	mesh_pose_refresh(dst)
	return true
}
