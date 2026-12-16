// SPDX-License-Identifier: GPL-2.0-or-later
// Sparse undo records for the owned and nested Mesh arrays: string lists, frames, tags and bones.
package scene

import "core:strings"

// One string array's changed span: prefix and suffix counts are shared, the middle is the
// differing range before and after, and the tails are entries past the shorter array's end.
Mesh_String_Delta :: struct {
	prefix, suffix: int,
	before_mid, after_mid: []string,
	before_tail, after_tail: []string,
}

@(private)
clone_strings :: proc(src: []string) -> []string {
	if len(src) == 0 do return nil
	out := make([]string, len(src))
	for s, i in src do out[i] = strings.clone(s)
	return out
}

@(private)
destroy_strings :: proc(src: []string) {
	for s in src do delete(s)
	delete(src)
}

@(private)
mesh_string_delta_make :: proc(old, new: []string) -> Mesh_String_Delta {
	n := min(len(old), len(new))
	p := 0
	for p < n && old[p] == new[p] do p += 1
	s := 0
	for s < n - p && old[n - 1 - s] == new[n - 1 - s] do s += 1
	d := Mesh_String_Delta{prefix = p, suffix = s}
	d.before_mid = clone_strings(old[p:n - s])
	d.after_mid = clone_strings(new[p:n - s])
	if len(old) > n do d.before_tail = clone_strings(old[n:])
	if len(new) > n do d.after_tail = clone_strings(new[n:])
	return d
}

@(private)
mesh_string_delta_destroy :: proc(d: ^Mesh_String_Delta) {
	destroy_strings(d.before_mid)
	destroy_strings(d.after_mid)
	destroy_strings(d.before_tail)
	destroy_strings(d.after_tail)
	d^ = {}
}

@(private)
mesh_string_delta_changed :: proc(d: ^Mesh_String_Delta) -> bool {
	return len(d.before_mid) > 0 || len(d.after_mid) > 0 || len(d.before_tail) > 0 || len(d.after_tail) > 0
}

@(private)
mesh_string_delta_bytes :: proc(d: ^Mesh_String_Delta) -> int {
	n := 0
	for part in ([4][]string{d.before_mid, d.after_mid, d.before_tail, d.after_tail}) {
		n += len(part) * size_of(string)
		for s in part do n += len(s)
	}
	return n
}

@(private)
mesh_string_delta_apply :: proc(arr: ^[dynamic]string, d: ^Mesh_String_Delta, after: bool) {
	if !mesh_string_delta_changed(d) do return
	tgt_mid := d.after_mid if after else d.before_mid
	tgt_tail := d.after_tail if after else d.before_tail
	cur_mid_len := len(d.before_mid) if after else len(d.after_mid)
	old_suffix_start := d.prefix + cur_mid_len
	new_len := d.prefix + len(tgt_mid) + d.suffix + len(tgt_tail)
	new_arr: [dynamic]string
	reserve(&new_arr, new_len)
	for i in 0 ..< d.prefix do append(&new_arr, strings.clone(arr^[i]))
	for s in tgt_mid do append(&new_arr, strings.clone(s))
	for i in 0 ..< d.suffix do append(&new_arr, strings.clone(arr^[old_suffix_start + i]))
	for s in tgt_tail do append(&new_arr, strings.clone(s))
	for s in arr^ do delete(s)
	delete(arr^)
	arr^ = new_arr
}

// Bones carry one owned name each, like a string array with value payloads.
Mesh_Bones_Delta :: struct {
	prefix, suffix: int,
	before_mid, after_mid: []Mesh_Bone,
	before_tail, after_tail: []Mesh_Bone,
}

@(private)
mesh_bone_equal :: proc(a, b: Mesh_Bone) -> bool {
	return a.name == b.name && a.parent == b.parent && a.rest == b.rest && a.turn == b.turn && a.move == b.move
}

@(private)
mesh_bone_clone :: proc(b: Mesh_Bone) -> Mesh_Bone {
	out := b
	out.name = strings.clone(b.name)
	return out
}

@(private)
clone_bones :: proc(src: []Mesh_Bone) -> []Mesh_Bone {
	if len(src) == 0 do return nil
	out := make([]Mesh_Bone, len(src))
	for b, i in src do out[i] = mesh_bone_clone(b)
	return out
}

@(private)
destroy_bones :: proc(src: []Mesh_Bone) {
	for b in src do delete(b.name)
	delete(src)
}

@(private)
mesh_bones_delta_make :: proc(old, new: []Mesh_Bone) -> Mesh_Bones_Delta {
	n := min(len(old), len(new))
	p := 0
	for p < n && mesh_bone_equal(old[p], new[p]) do p += 1
	s := 0
	for s < n - p && mesh_bone_equal(old[n - 1 - s], new[n - 1 - s]) do s += 1
	d := Mesh_Bones_Delta{prefix = p, suffix = s}
	d.before_mid = clone_bones(old[p:n - s])
	d.after_mid = clone_bones(new[p:n - s])
	if len(old) > n do d.before_tail = clone_bones(old[n:])
	if len(new) > n do d.after_tail = clone_bones(new[n:])
	return d
}

@(private)
mesh_bones_delta_destroy :: proc(d: ^Mesh_Bones_Delta) {
	destroy_bones(d.before_mid)
	destroy_bones(d.after_mid)
	destroy_bones(d.before_tail)
	destroy_bones(d.after_tail)
	d^ = {}
}

@(private)
mesh_bones_delta_changed :: proc(d: ^Mesh_Bones_Delta) -> bool {
	return len(d.before_mid) > 0 || len(d.after_mid) > 0 || len(d.before_tail) > 0 || len(d.after_tail) > 0
}

@(private)
mesh_bones_delta_bytes :: proc(d: ^Mesh_Bones_Delta) -> int {
	n := 0
	for part in ([4][]Mesh_Bone{d.before_mid, d.after_mid, d.before_tail, d.after_tail}) {
		n += len(part) * size_of(Mesh_Bone)
		for b in part do n += len(b.name)
	}
	return n
}

@(private)
mesh_bones_delta_apply :: proc(arr: ^[dynamic]Mesh_Bone, d: ^Mesh_Bones_Delta, after: bool) {
	if !mesh_bones_delta_changed(d) do return
	tgt_mid := d.after_mid if after else d.before_mid
	tgt_tail := d.after_tail if after else d.before_tail
	cur_mid_len := len(d.before_mid) if after else len(d.after_mid)
	old_suffix_start := d.prefix + cur_mid_len
	new_len := d.prefix + len(tgt_mid) + d.suffix + len(tgt_tail)
	new_arr: [dynamic]Mesh_Bone
	reserve(&new_arr, new_len)
	for i in 0 ..< d.prefix do append(&new_arr, mesh_bone_clone(arr^[i]))
	for b in tgt_mid do append(&new_arr, mesh_bone_clone(b))
	for i in 0 ..< d.suffix do append(&new_arr, mesh_bone_clone(arr^[old_suffix_start + i]))
	for b in tgt_tail do append(&new_arr, mesh_bone_clone(b))
	for b in arr^ do delete(b.name)
	delete(arr^)
	arr^ = new_arr
}

// Named mesh tags, each with its own nested frame array.
Mesh_Tags_Delta :: struct {
	prefix, suffix: int,
	before_mid, after_mid: []Mesh_Tag,
	before_tail, after_tail: []Mesh_Tag,
}

@(private)
mesh_tag_equal :: proc(a, b: Mesh_Tag) -> bool {
	if a.name != b.name || len(a.frames) != len(b.frames) do return false
	for f, i in a.frames do if f != b.frames[i] do return false
	return true
}

@(private)
mesh_tag_clone :: proc(t: Mesh_Tag) -> Mesh_Tag {
	out := Mesh_Tag{name = strings.clone(t.name)}
	append(&out.frames, ..t.frames[:])
	return out
}

@(private)
mesh_tag_destroy :: proc(t: ^Mesh_Tag) {
	delete(t.name)
	delete(t.frames)
	t^ = {}
}

@(private)
clone_tags :: proc(src: []Mesh_Tag) -> []Mesh_Tag {
	if len(src) == 0 do return nil
	out := make([]Mesh_Tag, len(src))
	for t, i in src do out[i] = mesh_tag_clone(t)
	return out
}

@(private)
destroy_tags :: proc(src: []Mesh_Tag) {
	for &t in src do mesh_tag_destroy(&t)
	delete(src)
}

@(private)
mesh_tags_delta_make :: proc(old, new: []Mesh_Tag) -> Mesh_Tags_Delta {
	n := min(len(old), len(new))
	p := 0
	for p < n && mesh_tag_equal(old[p], new[p]) do p += 1
	s := 0
	for s < n - p && mesh_tag_equal(old[n - 1 - s], new[n - 1 - s]) do s += 1
	d := Mesh_Tags_Delta{prefix = p, suffix = s}
	d.before_mid = clone_tags(old[p:n - s])
	d.after_mid = clone_tags(new[p:n - s])
	if len(old) > n do d.before_tail = clone_tags(old[n:])
	if len(new) > n do d.after_tail = clone_tags(new[n:])
	return d
}

@(private)
mesh_tags_delta_destroy :: proc(d: ^Mesh_Tags_Delta) {
	destroy_tags(d.before_mid)
	destroy_tags(d.after_mid)
	destroy_tags(d.before_tail)
	destroy_tags(d.after_tail)
	d^ = {}
}

@(private)
mesh_tags_delta_changed :: proc(d: ^Mesh_Tags_Delta) -> bool {
	return len(d.before_mid) > 0 || len(d.after_mid) > 0 || len(d.before_tail) > 0 || len(d.after_tail) > 0
}

@(private)
mesh_tags_delta_bytes :: proc(d: ^Mesh_Tags_Delta) -> int {
	n := 0
	for part in ([4][]Mesh_Tag{d.before_mid, d.after_mid, d.before_tail, d.after_tail}) {
		n += len(part) * size_of(Mesh_Tag)
		for t in part {
			n += len(t.name) + len(t.frames) * size_of(Mesh_Tag_Frame)
		}
	}
	return n
}

@(private)
mesh_tags_delta_apply :: proc(arr: ^[dynamic]Mesh_Tag, d: ^Mesh_Tags_Delta, after: bool) {
	if !mesh_tags_delta_changed(d) do return
	tgt_mid := d.after_mid if after else d.before_mid
	tgt_tail := d.after_tail if after else d.before_tail
	cur_mid_len := len(d.before_mid) if after else len(d.after_mid)
	old_suffix_start := d.prefix + cur_mid_len
	new_len := d.prefix + len(tgt_mid) + d.suffix + len(tgt_tail)
	new_arr: [dynamic]Mesh_Tag
	reserve(&new_arr, new_len)
	for i in 0 ..< d.prefix do append(&new_arr, mesh_tag_clone(arr^[i]))
	for t in tgt_mid do append(&new_arr, mesh_tag_clone(t))
	for i in 0 ..< d.suffix do append(&new_arr, mesh_tag_clone(arr^[old_suffix_start + i]))
	for t in tgt_tail do append(&new_arr, mesh_tag_clone(t))
	for &t in arr^ do mesh_tag_destroy(&t)
	delete(arr^)
	arr^ = new_arr
}

// Animation frames: an outer array of point arrays. Changed outer frames keep an inner point
// delta, and extra frames past the shorter outer array are copied whole in the tails.
Mesh_Frames_Delta :: struct {
	prefix, suffix: int,
	pairs: []Mesh_Array_Delta(Vec3),
	before_tail, after_tail: [][]Vec3,
}

@(private)
mesh_frame_equal :: proc(a, b: [dynamic]Vec3) -> bool {
	if len(a) != len(b) do return false
	for p, i in a do if p != b[i] do return false
	return true
}

@(private)
clone_frame_tail :: proc(frames: [][dynamic]Vec3) -> [][]Vec3 {
	if len(frames) == 0 do return nil
	out := make([][]Vec3, len(frames))
	for f, i in frames {
		pts := make([]Vec3, len(f))
		copy(pts, f[:])
		out[i] = pts
	}
	return out
}

@(private)
destroy_frame_tail :: proc(tail: [][]Vec3) {
	for f in tail do delete(f)
	delete(tail)
}

@(private)
mesh_frames_delta_make :: proc(old, new: [][dynamic]Vec3) -> Mesh_Frames_Delta {
	n := min(len(old), len(new))
	p := 0
	for p < n && mesh_frame_equal(old[p], new[p]) do p += 1
	s := 0
	for s < n - p && mesh_frame_equal(old[n - 1 - s], new[n - 1 - s]) do s += 1
	d := Mesh_Frames_Delta{prefix = p, suffix = s}
	pair_count := n - p - s
	if pair_count > 0 {
		d.pairs = make([]Mesh_Array_Delta(Vec3), pair_count)
		for i in 0 ..< pair_count {
			idx := p + i
			d.pairs[i] = mesh_array_delta_make(old[idx][:], new[idx][:])
		}
	}
	if len(old) > n do d.before_tail = clone_frame_tail(old[n:])
	if len(new) > n do d.after_tail = clone_frame_tail(new[n:])
	return d
}

@(private)
mesh_frames_delta_destroy :: proc(d: ^Mesh_Frames_Delta) {
	for &p in d.pairs do mesh_array_delta_destroy(&p)
	delete(d.pairs)
	destroy_frame_tail(d.before_tail)
	destroy_frame_tail(d.after_tail)
	d^ = {}
}

@(private)
mesh_frames_delta_changed :: proc(d: ^Mesh_Frames_Delta) -> bool {
	return len(d.pairs) > 0 || len(d.before_tail) > 0 || len(d.after_tail) > 0
}

@(private)
mesh_frames_delta_bytes :: proc(d: ^Mesh_Frames_Delta) -> int {
	n := len(d.pairs) * size_of(Mesh_Array_Delta(Vec3))
	for &p in d.pairs do n += mesh_array_delta_bytes(&p)
	for tail in ([2][][]Vec3{d.before_tail, d.after_tail}) {
		n += len(tail) * size_of([]Vec3)
		for f in tail do n += len(f) * size_of(Vec3)
	}
	return n
}

@(private)
mesh_frames_delta_apply :: proc(frames: ^[dynamic][dynamic]Vec3, d: ^Mesh_Frames_Delta, after: bool) {
	if !mesh_frames_delta_changed(d) do return
	for i in 0 ..< len(d.pairs) {
		mesh_array_delta_apply(&frames^[d.prefix + i], &d.pairs[i], after)
	}
	shared := d.prefix + len(d.pairs) + d.suffix
	for i := shared; i < len(frames^); i += 1 do delete(frames^[i])
	resize(frames, shared)
	tgt_tail := d.after_tail if after else d.before_tail
	for ft in tgt_tail {
		f: [dynamic]Vec3
		append(&f, ..ft)
		append(frames, f)
	}
}
