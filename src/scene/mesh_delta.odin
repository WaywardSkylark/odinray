// SPDX-License-Identifier: GPL-2.0-or-later
// Sparse mesh-shape undo: a step keeps only the changed middle/tail of each Mesh array and the
// changed metadata, so local edits and appends on big meshes cost little in history.
package scene

import "core:strings"

// A value array's changed span. prefix and suffix count equal elements in the shared prefix and
// suffix; middle slices hold the differing region inside the shorter array, and tails hold extra
// elements past its end (so appends do not swallow a long common suffix).
Mesh_Array_Delta :: struct($T: typeid) {
	prefix, suffix: int,
	before_mid, after_mid: []T,
	before_tail, after_tail: []T,
}

@(private)
clone_values :: proc(src: []$T) -> []T {
	if len(src) == 0 do return nil
	out := make([]T, len(src))
	copy(out, src)
	return out
}

@(private)
mesh_array_delta_make :: proc(old, new: []$T) -> Mesh_Array_Delta(T) {
	n := min(len(old), len(new))
	p := 0
	for p < n && old[p] == new[p] do p += 1
	s := 0
	for s < n - p && old[n - 1 - s] == new[n - 1 - s] do s += 1
	d := Mesh_Array_Delta(T){prefix = p, suffix = s}
	d.before_mid = clone_values(old[p:n - s])
	d.after_mid = clone_values(new[p:n - s])
	if len(old) > n do d.before_tail = clone_values(old[n:])
	if len(new) > n do d.after_tail = clone_values(new[n:])
	return d
}

@(private)
mesh_array_delta_destroy :: proc(d: ^Mesh_Array_Delta($T)) {
	delete(d.before_mid)
	delete(d.after_mid)
	delete(d.before_tail)
	delete(d.after_tail)
	d^ = {}
}

@(private)
mesh_array_delta_changed :: proc(d: ^Mesh_Array_Delta($T)) -> bool {
	return len(d.before_mid) > 0 || len(d.after_mid) > 0 || len(d.before_tail) > 0 || len(d.after_tail) > 0
}

@(private)
mesh_array_delta_bytes :: proc(d: ^Mesh_Array_Delta($T)) -> int {
	return (len(d.before_mid) + len(d.after_mid) + len(d.before_tail) + len(d.after_tail)) * size_of(T)
}

// Put the `after` or `before` side back into a live dynamic array by splicing its shared prefix,
// target middle, shared suffix and target tail. The current array is assumed to hold the other
// side of this delta.
@(private)
mesh_array_delta_apply :: proc(arr: ^[dynamic]$T, d: ^Mesh_Array_Delta(T), after: bool) {
	if !mesh_array_delta_changed(d) do return
	prefix, suffix := d.prefix, d.suffix
	tgt_mid := d.after_mid if after else d.before_mid
	tgt_tail := d.after_tail if after else d.before_tail
	cur_mid_len := len(d.before_mid) if after else len(d.after_mid)
	old_len := len(arr^)
	old_suffix_start := prefix + cur_mid_len
	new_suffix_start := prefix + len(tgt_mid)
	new_len := new_suffix_start + suffix + len(tgt_tail)
	if new_len > old_len {
		reserve(arr, new_len)
		resize(arr, new_len)
	}
	if suffix > 0 && new_suffix_start != old_suffix_start {
		copy(arr^[new_suffix_start:new_suffix_start + suffix], arr^[old_suffix_start:old_suffix_start + suffix])
	}
	if len(tgt_mid) > 0 do copy(arr^[prefix:prefix + len(tgt_mid)], tgt_mid)
	if len(tgt_tail) > 0 do copy(arr^[new_suffix_start + suffix:new_len], tgt_tail)
	if new_len < old_len do resize(arr, new_len)
}

Mesh_Meta :: struct {
	source:            string,
	saved:             u64,
	import_color:      Vec3,
	has_import_color:  bool,
	import_scale:      f32,
	lightmap:          string,
	loop:              bool,
	recipe:            Recipe,
}

Mesh_Shape_Delta :: struct {
	meta_before, meta_after: Mesh_Meta,
	positions:          Mesh_Array_Delta(Vec3),
	corners:            Mesh_Array_Delta(Mesh_Corner),
	faces:              Mesh_Array_Delta(Mesh_Face),
	groups:             Mesh_String_Delta,
	frame_names:        Mesh_String_Delta,
	group_shaders:       Mesh_String_Delta,
	group_images:       Mesh_String_Delta,
	group_texture_paths: Mesh_String_Delta,
	group_alpha_cutoff: Mesh_Array_Delta(f32),
	group_alpha_invert: Mesh_Array_Delta(bool),
	group_emission: Mesh_Array_Delta(Vec3),
	group_opacity: Mesh_Array_Delta(f32),
	group_look: Mesh_Array_Delta(u32),
	group_fullbright: Mesh_String_Delta,
	group_mask: Mesh_String_Delta,
	frames:             Mesh_Frames_Delta,
	tags:               Mesh_Tags_Delta,
	bones:              Mesh_Bones_Delta,
	skin:               Mesh_Array_Delta(Mesh_Skin),
	keys:               Mesh_Array_Delta(Bone_Key),
	moves:              Mesh_Array_Delta(Move_Mark),
	frame_loops:            Mesh_Array_Delta(Frame_Loop),
	kept_normals:            Mesh_Array_Delta(Vec3),
	kept_triangles:            Mesh_Array_Delta(Kept_Triangle),
}

@(private)
mesh_meta_from :: proc(m: ^Mesh) -> Mesh_Meta {
	return Mesh_Meta{
		source = strings.clone(m.source),
		saved = m.saved,
		import_color = m.import_color,
		has_import_color = m.has_import_color,
		import_scale = m.import_scale,
		lightmap = strings.clone(m.lightmap),
		loop = m.loop,
		recipe = recipe_clone(m.recipe),
	}
}

@(private)
mesh_meta_destroy :: proc(meta: ^Mesh_Meta) {
	delete(meta.source)
	delete(meta.lightmap)
	recipe_destroy(&meta.recipe)
	meta^ = {}
}

@(private)
mesh_shape_delta_make :: proc(before, after: ^Mesh) -> Mesh_Shape_Delta {
	return Mesh_Shape_Delta{
		meta_before = mesh_meta_from(before),
		meta_after = mesh_meta_from(after),
		positions = mesh_array_delta_make(before.positions[:], after.positions[:]),
		corners = mesh_array_delta_make(before.corners[:], after.corners[:]),
		faces = mesh_array_delta_make(before.faces[:], after.faces[:]),
		groups = mesh_string_delta_make(before.groups[:], after.groups[:]),
		frame_names = mesh_string_delta_make(before.frame_names[:], after.frame_names[:]),
		group_shaders = mesh_string_delta_make(before.group_shaders[:], after.group_shaders[:]),
		group_images = mesh_string_delta_make(before.group_images[:], after.group_images[:]),
		group_texture_paths = mesh_string_delta_make(before.group_texture_paths[:], after.group_texture_paths[:]),
		group_alpha_cutoff = mesh_array_delta_make(before.group_alpha_cutoff[:], after.group_alpha_cutoff[:]),
		group_alpha_invert = mesh_array_delta_make(before.group_alpha_invert[:], after.group_alpha_invert[:]),
		group_emission = mesh_array_delta_make(before.group_emission[:], after.group_emission[:]),
		group_opacity = mesh_array_delta_make(before.group_opacity[:], after.group_opacity[:]),
		group_look = mesh_array_delta_make(before.group_look[:], after.group_look[:]),
		group_fullbright = mesh_string_delta_make(before.group_fullbright[:], after.group_fullbright[:]),
		group_mask = mesh_string_delta_make(before.group_mask[:], after.group_mask[:]),
		frames = mesh_frames_delta_make(before.frames[:], after.frames[:]),
		tags = mesh_tags_delta_make(before.tags[:], after.tags[:]),
		bones = mesh_bones_delta_make(before.bones[:], after.bones[:]),
		skin = mesh_array_delta_make(before.skin[:], after.skin[:]),
		keys = mesh_array_delta_make(before.keys[:], after.keys[:]),
		moves = mesh_array_delta_make(before.moves[:], after.moves[:]),
		frame_loops = mesh_array_delta_make(before.frame_loops[:], after.frame_loops[:]),
		kept_normals = mesh_array_delta_make(before.kept_normals[:], after.kept_normals[:]),
		kept_triangles = mesh_array_delta_make(before.kept_triangles[:], after.kept_triangles[:]),
	}
}

@(private)
mesh_shape_delta_destroy :: proc(d: ^Mesh_Shape_Delta) {
	mesh_meta_destroy(&d.meta_before)
	mesh_meta_destroy(&d.meta_after)
	mesh_array_delta_destroy(&d.positions)
	mesh_array_delta_destroy(&d.corners)
	mesh_array_delta_destroy(&d.faces)
	mesh_string_delta_destroy(&d.groups)
	mesh_string_delta_destroy(&d.frame_names)
	mesh_string_delta_destroy(&d.group_shaders)
	mesh_string_delta_destroy(&d.group_images)
	mesh_string_delta_destroy(&d.group_texture_paths)
	mesh_array_delta_destroy(&d.group_alpha_cutoff)
	mesh_array_delta_destroy(&d.group_alpha_invert)
	mesh_array_delta_destroy(&d.group_emission)
	mesh_array_delta_destroy(&d.group_opacity)
	mesh_array_delta_destroy(&d.group_look)
	mesh_string_delta_destroy(&d.group_fullbright)
	mesh_string_delta_destroy(&d.group_mask)
	mesh_frames_delta_destroy(&d.frames)
	mesh_tags_delta_destroy(&d.tags)
	mesh_bones_delta_destroy(&d.bones)
	mesh_array_delta_destroy(&d.skin)
	mesh_array_delta_destroy(&d.keys)
	mesh_array_delta_destroy(&d.moves)
	mesh_array_delta_destroy(&d.frame_loops)
	mesh_array_delta_destroy(&d.kept_normals)
	mesh_array_delta_destroy(&d.kept_triangles)
	d^ = {}
}

// Bytes held by a mesh-shape undo step: its fixed delta record plus every changed slice/string.
mesh_shape_edit_bytes :: proc(e: Edit) -> int {
	d := e.mesh_shape
	n := size_of(Mesh_Shape_Delta)
	n += len(d.meta_before.source) + len(d.meta_after.source) + len(d.meta_before.lightmap) + len(d.meta_after.lightmap)
	n += recipe_bytes(d.meta_before.recipe) + recipe_bytes(d.meta_after.recipe)
	n += mesh_array_delta_bytes(&d.positions)
	n += mesh_array_delta_bytes(&d.corners)
	n += mesh_array_delta_bytes(&d.faces)
	n += mesh_string_delta_bytes(&d.groups)
	n += mesh_string_delta_bytes(&d.frame_names)
	n += mesh_string_delta_bytes(&d.group_shaders)
	n += mesh_string_delta_bytes(&d.group_images)
	n += mesh_string_delta_bytes(&d.group_texture_paths)
	n += mesh_array_delta_bytes(&d.group_alpha_cutoff)
	n += mesh_array_delta_bytes(&d.group_alpha_invert)
	n += mesh_array_delta_bytes(&d.group_emission)
	n += mesh_array_delta_bytes(&d.group_opacity)
	n += mesh_array_delta_bytes(&d.group_look)
	n += mesh_string_delta_bytes(&d.group_fullbright)
	n += mesh_string_delta_bytes(&d.group_mask)
	n += mesh_frames_delta_bytes(&d.frames)
	n += mesh_tags_delta_bytes(&d.tags)
	n += mesh_bones_delta_bytes(&d.bones)
	n += mesh_array_delta_bytes(&d.skin)
	n += mesh_array_delta_bytes(&d.keys)
	n += mesh_array_delta_bytes(&d.moves)
	n += mesh_array_delta_bytes(&d.frame_loops)
	n += mesh_array_delta_bytes(&d.kept_normals)
	n += mesh_array_delta_bytes(&d.kept_triangles)
	return n
}

@(private)
mesh_shape_apply_fields :: proc(m: ^Mesh, d: ^Mesh_Shape_Delta, after: bool) {
	mesh_array_delta_apply(&m.positions, &d.positions, after)
	mesh_array_delta_apply(&m.corners, &d.corners, after)
	mesh_array_delta_apply(&m.faces, &d.faces, after)
	mesh_string_delta_apply(&m.groups, &d.groups, after)
	mesh_string_delta_apply(&m.frame_names, &d.frame_names, after)
	mesh_string_delta_apply(&m.group_shaders, &d.group_shaders, after)
	mesh_string_delta_apply(&m.group_images, &d.group_images, after)
	mesh_string_delta_apply(&m.group_texture_paths, &d.group_texture_paths, after)
	mesh_array_delta_apply(&m.group_alpha_cutoff, &d.group_alpha_cutoff, after)
	mesh_array_delta_apply(&m.group_alpha_invert, &d.group_alpha_invert, after)
	mesh_array_delta_apply(&m.group_emission, &d.group_emission, after)
	mesh_array_delta_apply(&m.group_opacity, &d.group_opacity, after)
	mesh_array_delta_apply(&m.group_look, &d.group_look, after)
	mesh_string_delta_apply(&m.group_fullbright, &d.group_fullbright, after)
	mesh_string_delta_apply(&m.group_mask, &d.group_mask, after)
	mesh_frames_delta_apply(&m.frames, &d.frames, after)
	mesh_tags_delta_apply(&m.tags, &d.tags, after)
	mesh_bones_delta_apply(&m.bones, &d.bones, after)
	mesh_array_delta_apply(&m.skin, &d.skin, after)
	mesh_array_delta_apply(&m.keys, &d.keys, after)
	mesh_array_delta_apply(&m.moves, &d.moves, after)
	mesh_array_delta_apply(&m.frame_loops, &d.frame_loops, after)
	mesh_array_delta_apply(&m.kept_normals, &d.kept_normals, after)
	mesh_array_delta_apply(&m.kept_triangles, &d.kept_triangles, after)
	meta := d.meta_after if after else d.meta_before
	delete(m.source)
	m.source = strings.clone(meta.source)
	m.saved = meta.saved
	m.import_color = meta.import_color
	m.has_import_color = meta.has_import_color
	m.import_scale = meta.import_scale
	m.loop = meta.loop
	recipe_destroy(&m.recipe)
	m.recipe = recipe_clone(meta.recipe)
	m.recipe.checked = 0
	if m.lightmap != meta.lightmap {
		delete(m.lightmap)
		m.lightmap = strings.clone(meta.lightmap)
	}
}

@(private)
apply_mesh_shape_delta :: proc(s: ^Scene, id: Mesh_ID, d: ^Mesh_Shape_Delta, after: bool) {
	m := find_mesh(s, id)
	if m == nil do return
	version, shown := m.version, m.shown
	mesh_shape_apply_fields(m, d, after)
	m.version = version + 1
	m.shown = shown
	if shown < 0 {
		clear(&m.posed)
	} else {
		mesh_pose_update(m)
	}
	touch(s)
}

@(private)
mesh_array_delta_side_len :: proc(d: ^Mesh_Array_Delta($T), after: bool) -> int {
	mid := len(d.after_mid) if after else len(d.before_mid)
	tail := len(d.after_tail) if after else len(d.before_tail)
	return d.prefix + mid + d.suffix + tail
}

@(private)
mesh_string_delta_side_len :: proc(d: ^Mesh_String_Delta, after: bool) -> int {
	mid := len(d.after_mid) if after else len(d.before_mid)
	tail := len(d.after_tail) if after else len(d.before_tail)
	return d.prefix + mid + d.suffix + tail
}

@(private)
mesh_bones_delta_side_len :: proc(d: ^Mesh_Bones_Delta, after: bool) -> int {
	mid := len(d.after_mid) if after else len(d.before_mid)
	tail := len(d.after_tail) if after else len(d.before_tail)
	return d.prefix + mid + d.suffix + tail
}

@(private)
mesh_tags_delta_side_len :: proc(d: ^Mesh_Tags_Delta, after: bool) -> int {
	mid := len(d.after_mid) if after else len(d.before_mid)
	tail := len(d.after_tail) if after else len(d.before_tail)
	return d.prefix + mid + d.suffix + tail
}

@(private)
mesh_shape_delta_layout_matches :: proc(d: ^Mesh_Shape_Delta, m: ^Mesh, after: bool) -> bool {
	if len(m.positions) != mesh_array_delta_side_len(&d.positions, after) do return false
	if len(m.corners) != mesh_array_delta_side_len(&d.corners, after) do return false
	if len(m.faces) != mesh_array_delta_side_len(&d.faces, after) do return false
	if len(m.groups) != mesh_string_delta_side_len(&d.groups, after) do return false
	if len(m.frame_names) != mesh_string_delta_side_len(&d.frame_names, after) do return false
	if len(m.group_shaders) != mesh_string_delta_side_len(&d.group_shaders, after) do return false
	if len(m.group_images) != mesh_string_delta_side_len(&d.group_images, after) do return false
	if len(m.group_texture_paths) != mesh_string_delta_side_len(&d.group_texture_paths, after) do return false
	if len(m.group_alpha_cutoff) != mesh_array_delta_side_len(&d.group_alpha_cutoff, after) do return false
	if len(m.group_alpha_invert) != mesh_array_delta_side_len(&d.group_alpha_invert, after) do return false
	if len(m.group_emission) != mesh_array_delta_side_len(&d.group_emission, after) do return false
	if len(m.group_opacity) != mesh_array_delta_side_len(&d.group_opacity, after) do return false
	if len(m.group_look) != mesh_array_delta_side_len(&d.group_look, after) do return false
	if len(m.group_fullbright) != mesh_string_delta_side_len(&d.group_fullbright, after) do return false
	if len(m.group_mask) != mesh_string_delta_side_len(&d.group_mask, after) do return false
	tail := len(d.frames.after_tail) if after else len(d.frames.before_tail)
	if len(m.frames) != d.frames.prefix + len(d.frames.pairs) + d.frames.suffix + tail do return false
	if len(m.tags) != mesh_tags_delta_side_len(&d.tags, after) do return false
	if len(m.bones) != mesh_bones_delta_side_len(&d.bones, after) do return false
	if len(m.skin) != mesh_array_delta_side_len(&d.skin, after) do return false
	if len(m.keys) != mesh_array_delta_side_len(&d.keys, after) do return false
	if len(m.moves) != mesh_array_delta_side_len(&d.moves, after) do return false
	if len(m.frame_loops) != mesh_array_delta_side_len(&d.frame_loops, after) do return false
	if len(m.kept_normals) != mesh_array_delta_side_len(&d.kept_normals, after) do return false
	if len(m.kept_triangles) != mesh_array_delta_side_len(&d.kept_triangles, after) do return false
	return true
}

@(private)
mesh_array_delta_matches_side :: proc(d: ^Mesh_Array_Delta($T), arr: []T, after: bool) -> bool {
	if len(arr) != mesh_array_delta_side_len(d, after) do return false
	if !mesh_array_delta_changed(d) do return true
	mid := d.after_mid if after else d.before_mid
	tail := d.after_tail if after else d.before_tail
	for v, i in mid do if arr[d.prefix + i] != v do return false
	tail_start := d.prefix + len(mid) + d.suffix
	for v, i in tail do if arr[tail_start + i] != v do return false
	return true
}

@(private)
mesh_string_delta_matches_side :: proc(d: ^Mesh_String_Delta, arr: []string, after: bool) -> bool {
	if len(arr) != mesh_string_delta_side_len(d, after) do return false
	if !mesh_string_delta_changed(d) do return true
	mid := d.after_mid if after else d.before_mid
	tail := d.after_tail if after else d.before_tail
	for v, i in mid do if arr[d.prefix + i] != v do return false
	tail_start := d.prefix + len(mid) + d.suffix
	for v, i in tail do if arr[tail_start + i] != v do return false
	return true
}

@(private)
mesh_bones_delta_matches_side :: proc(d: ^Mesh_Bones_Delta, arr: []Mesh_Bone, after: bool) -> bool {
	if len(arr) != mesh_bones_delta_side_len(d, after) do return false
	if !mesh_bones_delta_changed(d) do return true
	mid := d.after_mid if after else d.before_mid
	tail := d.after_tail if after else d.before_tail
	for v, i in mid do if !mesh_bone_equal(arr[d.prefix + i], v) do return false
	tail_start := d.prefix + len(mid) + d.suffix
	for v, i in tail do if !mesh_bone_equal(arr[tail_start + i], v) do return false
	return true
}

@(private)
mesh_tags_delta_matches_side :: proc(d: ^Mesh_Tags_Delta, arr: []Mesh_Tag, after: bool) -> bool {
	if len(arr) != mesh_tags_delta_side_len(d, after) do return false
	if !mesh_tags_delta_changed(d) do return true
	mid := d.after_mid if after else d.before_mid
	tail := d.after_tail if after else d.before_tail
	for v, i in mid do if !mesh_tag_equal(arr[d.prefix + i], v) do return false
	tail_start := d.prefix + len(mid) + d.suffix
	for v, i in tail do if !mesh_tag_equal(arr[tail_start + i], v) do return false
	return true
}

@(private)
mesh_frames_delta_matches_side :: proc(d: ^Mesh_Frames_Delta, frames: [][dynamic]Vec3, after: bool) -> bool {
	tail := d.after_tail if after else d.before_tail
	if len(frames) != d.prefix + len(d.pairs) + d.suffix + len(tail) do return false
	if !mesh_frames_delta_changed(d) do return true
	for i in 0 ..< len(d.pairs) {
		if !mesh_array_delta_matches_side(&d.pairs[i], frames[d.prefix + i][:], after) do return false
	}
	tail_start := d.prefix + len(d.pairs) + d.suffix
	for ft, i in tail {
		if len(frames[tail_start + i]) != len(ft) do return false
		for p, k in ft do if frames[tail_start + i][k] != p do return false
	}
	return true
}

@(private)
mesh_meta_matches :: proc(meta: ^Mesh_Meta, m: ^Mesh) -> bool {
	return m.source == meta.source && m.saved == meta.saved && m.import_color == meta.import_color &&
		m.has_import_color == meta.has_import_color && m.import_scale == meta.import_scale && m.lightmap == meta.lightmap && m.loop == meta.loop
}

// True when m holds the chosen side of the delta, not merely the same lengths.
@(private)
mesh_shape_delta_matches_side :: proc(d: ^Mesh_Shape_Delta, m: ^Mesh, after: bool) -> bool {
	meta := d.meta_after if after else d.meta_before
	if !mesh_meta_matches(&meta, m) do return false
	if !mesh_array_delta_matches_side(&d.positions, m.positions[:], after) do return false
	if !mesh_array_delta_matches_side(&d.corners, m.corners[:], after) do return false
	if !mesh_array_delta_matches_side(&d.faces, m.faces[:], after) do return false
	if !mesh_string_delta_matches_side(&d.groups, m.groups[:], after) do return false
	if !mesh_string_delta_matches_side(&d.frame_names, m.frame_names[:], after) do return false
	if !mesh_string_delta_matches_side(&d.group_shaders, m.group_shaders[:], after) do return false
	if !mesh_string_delta_matches_side(&d.group_images, m.group_images[:], after) do return false
	if !mesh_string_delta_matches_side(&d.group_texture_paths, m.group_texture_paths[:], after) do return false
	if !mesh_array_delta_matches_side(&d.group_alpha_cutoff, m.group_alpha_cutoff[:], after) do return false
	if !mesh_array_delta_matches_side(&d.group_alpha_invert, m.group_alpha_invert[:], after) do return false
	if !mesh_array_delta_matches_side(&d.group_emission, m.group_emission[:], after) do return false
	if !mesh_array_delta_matches_side(&d.group_opacity, m.group_opacity[:], after) do return false
	if !mesh_array_delta_matches_side(&d.group_look, m.group_look[:], after) do return false
	if !mesh_string_delta_matches_side(&d.group_fullbright, m.group_fullbright[:], after) do return false
	if !mesh_string_delta_matches_side(&d.group_mask, m.group_mask[:], after) do return false
	if !mesh_frames_delta_matches_side(&d.frames, m.frames[:], after) do return false
	if !mesh_tags_delta_matches_side(&d.tags, m.tags[:], after) do return false
	if !mesh_bones_delta_matches_side(&d.bones, m.bones[:], after) do return false
	if !mesh_array_delta_matches_side(&d.skin, m.skin[:], after) do return false
	if !mesh_array_delta_matches_side(&d.keys, m.keys[:], after) do return false
	if !mesh_array_delta_matches_side(&d.moves, m.moves[:], after) do return false
	if !mesh_array_delta_matches_side(&d.frame_loops, m.frame_loops[:], after) do return false
	if !mesh_array_delta_matches_side(&d.kept_normals, m.kept_normals[:], after) do return false
	if !mesh_array_delta_matches_side(&d.kept_triangles, m.kept_triangles[:], after) do return false
	return true
}

@(private)
mesh_snapshot_is_empty :: proc(m: Mesh) -> bool {
	return m.source == "" && m.version == 0 && m.saved == 0 && m.shown == 0 &&
		len(m.positions) == 0 && len(m.corners) == 0 && len(m.faces) == 0 && len(m.groups) == 0 &&
		len(m.group_shaders) == 0 &&
		len(m.frames) == 0 && len(m.frame_names) == 0 && len(m.group_images) == 0 &&
		len(m.group_texture_paths) == 0 && len(m.group_alpha_cutoff) == 0 &&
		len(m.group_alpha_invert) == 0 && len(m.group_emission) == 0 && len(m.group_opacity) == 0 && len(m.group_look) == 0 && len(m.group_fullbright) == 0 && len(m.group_mask) == 0 && m.lightmap == "" && m.import_color == {} && !m.has_import_color &&
		m.import_scale == 0 && len(m.tags) == 0 && len(m.bones) == 0 && len(m.skin) == 0 && len(m.keys) == 0 && len(m.moves) == 0 && len(m.frame_loops) == 0 && len(m.kept_normals) == 0 && len(m.kept_triangles) == 0 && !m.loop &&
		len(m.posed) == 0
}

// Fold one more dragging commit into the last mesh-shape step: rebuild its original before state
// and diff it against the current mesh, so the whole drag remains one sparse step.
@(private)
mesh_shape_merge_dragging :: proc(d: ^Mesh_Shape_Delta, before: ^Mesh, live: ^Mesh) {
	base: Mesh
	if mesh_snapshot_is_empty(before^) {
		// An empty snapshot has no after-state to reverse: restore the old before side on a clone
		// of the live mesh. New drag changes outside that old span cannot be recovered without a
		// snapshot; tools that drag across unrelated regions should pass mesh_edit_begin's value.
		base = mesh_clone(live^)
		if mesh_shape_delta_layout_matches(d, &base, true) do mesh_shape_apply_fields(&base, d, false)
	} else if mesh_shape_delta_matches_side(d, before, false) {
		base = before^
		before^ = {}
	} else if mesh_shape_delta_matches_side(d, before, true) {
		base = before^
		before^ = {}
		mesh_shape_apply_fields(&base, d, false)
	} else {
		base = before^
		before^ = {}
	}
	new_delta := mesh_shape_delta_make(&base, live)
	mesh_shape_delta_destroy(d)
	d^ = new_delta
	mesh_destroy(&base)
}
