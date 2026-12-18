// SPDX-License-Identifier: GPL-2.0-or-later
// Sparse mesh-shape undo: every Mesh field round-trips through every mesh tool, and a local
// edit on a huge mesh stores a tiny delta instead of whole-mesh copies.
package tests

import "core:fmt"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:scene"

@(private)
mu_same_vecs :: proc(a, b: []scene.Vec3) -> bool {
	if len(a) != len(b) do return false
	for p, i in a do if p != b[i] do return false
	return true
}

@(private)
mu_same_strings :: proc(a, b: []string) -> bool {
	if len(a) != len(b) do return false
	for s, i in a do if s != b[i] do return false
	return true
}

@(private)
mu_same_mesh_content :: proc(a, b: ^scene.Mesh) -> bool {
	if a.source != b.source || a.saved != b.saved || a.shown != b.shown do return false
	if a.import_color != b.import_color || a.has_import_color != b.has_import_color || a.import_scale != b.import_scale do return false
	if !mu_same_vecs(a.positions[:], b.positions[:]) do return false
	if len(a.corners) != len(b.corners) do return false
	for c, i in a.corners do if c != b.corners[i] do return false
	if len(a.faces) != len(b.faces) do return false
	for f, i in a.faces {
		g := b.faces[i]
		if f.first != g.first || f.count != g.count || f.group != g.group || f.smooth != g.smooth do return false
	}
	if !mu_same_strings(a.groups[:], b.groups[:]) do return false
	if !mu_same_strings(a.frame_names[:], b.frame_names[:]) do return false
	if !mu_same_strings(a.group_images[:], b.group_images[:]) do return false
	if !mu_same_strings(a.group_texture_paths[:], b.group_texture_paths[:]) do return false
	if len(a.group_alpha_cutoff) != len(b.group_alpha_cutoff) do return false
	for v, i in a.group_alpha_cutoff do if v != b.group_alpha_cutoff[i] do return false
	if len(a.group_alpha_invert) != len(b.group_alpha_invert) do return false
	for v, i in a.group_alpha_invert do if v != b.group_alpha_invert[i] do return false
	if len(a.frames) != len(b.frames) do return false
	for f, i in a.frames do if !mu_same_vecs(f[:], b.frames[i][:]) do return false
	if len(a.tags) != len(b.tags) do return false
	for t, i in a.tags {
		u := b.tags[i]
		if t.name != u.name || len(t.frames) != len(u.frames) do return false
		for tf, fi in t.frames {
			uf := u.frames[fi]
			if tf.origin != uf.origin do return false
			for ax in 0 ..< 3 do if tf.axis[ax] != uf.axis[ax] do return false
		}
	}
	if len(a.bones) != len(b.bones) do return false
	for bn, i in a.bones {
		cn := b.bones[i]
		if bn.name != cn.name || bn.parent != cn.parent || bn.rest != cn.rest || bn.turn != cn.turn || bn.move != cn.move do return false
	}
	if len(a.skin) != len(b.skin) do return false
	for s, i in a.skin do if s != b.skin[i] do return false
	if !mu_same_vecs(a.posed[:], b.posed[:]) do return false
	return true
}

@(private)
mu_decorate :: proc(m: ^scene.Mesh) {
	m.source = strings.clone("rich-model.obj")
	m.saved = 5
	m.shown = 0
	m.import_color = {0.2, 0.4, 0.6}
	m.has_import_color = true
	m.import_scale = 0.02
	if len(m.groups) == 0 {
		append(&m.groups, strings.clone("body"))
		append(&m.groups, strings.clone("trim"))
	}
	ng := len(m.groups)
	for len(m.group_images) < ng do append(&m.group_images, fmt.aprintf("image%d.png", len(m.group_images)))
	for len(m.group_texture_paths) < ng do append(&m.group_texture_paths, fmt.aprintf("textures/image%d.png", len(m.group_texture_paths)))
	for len(m.group_alpha_cutoff) < ng do append(&m.group_alpha_cutoff, f32(0.5) if len(m.group_alpha_cutoff) == 0 else f32(0))
	for len(m.group_alpha_invert) < ng do append(&m.group_alpha_invert, len(m.group_alpha_invert) == 1)
	if len(m.frames) == 0 {
		frame: [dynamic]scene.Vec3
		for p in m.positions do append(&frame, scene.Vec3{p.x + 0.25, p.y + 0.1, p.z})
		append(&m.frames, frame)
	}
	if len(m.frame_names) == 0 {
		append(&m.frame_names, strings.clone("Rest"))
		append(&m.frame_names, strings.clone("Wave"))
	}
	if len(m.tags) == 0 {
		for ti in 0 ..< 2 {
			t := scene.Mesh_Tag{name = strings.clone("tag_hand" if ti == 0 else "tag_top")}
			for fi in 0 ..< 1 + len(m.frames) {
				append(&t.frames, scene.Mesh_Tag_Frame{
					origin = {f32(ti), f32(fi), 0.5},
					axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
				})
			}
			append(&m.tags, t)
		}
	}
	if len(m.bones) == 0 {
		rig_skin_rig(m, true)
		names := [3]string{"Root", "Arm", "Tip"}
		for &b, i in m.bones {
			if i < len(names) {
				delete(b.name)
				b.name = strings.clone(names[i])
			}
		}
		scene.mesh_pose_update(m)
	}
	m.version = 7
}

@(private)
mu_tool_run :: proc(tool: string, m: ^scene.Mesh) -> bool {
	if tool == "unwrap" do return scene.mesh_unwrap(m, 0.02)
	return rig_skin_run_tool(tool, m)
}

@(test)
mesh_undo_shape_tools_round_trip_every_field :: proc(t: ^testing.T) {
	tools := []string{
		"extrude", "inset", "delete_face", "delete_faces", "delete_faces_drop", "flip",
		"subdivide_face", "subdivide_faces", "smooth", "smooth_open", "split_edge", "split_edges",
		"loop_cut", "bevel", "bevel_touch", "weld", "join", "connect",
		"mirror_x", "mirror_y", "mirror_z", "fill_hole", "bridge", "dissolve",
		"extrude_edges", "extrude_edges_quad", "duplicate", "attach",
		"tris_to_quads", "triangulate", "drop_unused", "drop_unused_extra", "unwrap",
	}
	for tool in tools {
		m := scene.mesh_box({2, 2, 2}) if tool == "triangulate" else rig_skin_base(tool)
		mu_decorate(&m)
		s: scene.Scene
		h: scene.History
		id := scene.add_mesh(&s, m)
		original := scene.mesh_clone(scene.find_mesh(&s, id)^)
		before := scene.mesh_edit_begin(&s, id)
		live := scene.find_mesh(&s, id)
		ok := mu_tool_run(tool, live)
		testing.expectf(t, ok, "%s: tool should succeed on the rich mesh", tool)
		if !ok {
			scene.mesh_destroy(&before)
			scene.mesh_destroy(&original)
			scene.destroy(&s)
			scene.history_destroy(&h)
			continue
		}
		scene.mesh_edit_commit(&s, &h, id, before)
		testing.expectf(t, len(h.edits) == 1 && h.at == 1 && h.edits[0].is_mesh_shape && h.edits[0].mesh == id, "%s: one mesh-shape step", tool)
		after := scene.mesh_clone(scene.find_mesh(&s, id)^)
		testing.expectf(t, scene.undo(&s, &h), "%s: undo", tool)
		testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &original), "%s: undo restores the mesh exactly", tool)
		testing.expectf(t, scene.find_mesh(&s, id).version > original.version, "%s: undo keeps version moving forward", tool)
		testing.expectf(t, scene.redo(&s, &h), "%s: redo", tool)
		testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after), "%s: redo restores the mesh exactly", tool)
		scene.mesh_destroy(&after)
		scene.mesh_destroy(&original)
		scene.destroy(&s)
		scene.history_destroy(&h)
	}
}

@(test)
mesh_undo_separate_round_trips_every_field :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	mu_decorate(&m)
	s: scene.Scene
	h: scene.History
	id := scene.add_mesh(&s, m)
	original := scene.mesh_clone(scene.find_mesh(&s, id)^)
	before := scene.mesh_edit_begin(&s, id)
	part, ok := scene.mesh_separate(scene.find_mesh(&s, id), {0, 1})
	testing.expect(t, ok, "separate succeeds on the rich mesh")
	if ok do scene.mesh_destroy(&part)
	scene.mesh_edit_commit(&s, &h, id, before)
	testing.expect(t, len(h.edits) == 1 && h.edits[0].is_mesh_shape, "separate makes one mesh-shape step")
	after := scene.mesh_clone(scene.find_mesh(&s, id)^)
	testing.expect(t, scene.undo(&s, &h), "undo separate")
	testing.expect(t, mu_same_mesh_content(scene.find_mesh(&s, id), &original), "undo restores the separated mesh exactly")
	testing.expect(t, scene.redo(&s, &h), "redo separate")
	testing.expect(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after), "redo restores the separated mesh exactly")
	scene.mesh_destroy(&after)
	scene.mesh_destroy(&original)
	scene.destroy(&s)
	scene.history_destroy(&h)
}

@(test)
mesh_undo_rig_shape_tools_round_trip_every_field :: proc(t: ^testing.T) {
	tools := []string{"add_bone", "delete_bone", "rename_bone", "auto_weights", "reset_bone", "reset_pose", "keep_pose_as_frame"}
	for tool in tools {
		m := scene.mesh_box({2, 2, 2})
		mu_decorate(&m)
		s: scene.Scene
		h: scene.History
		id := scene.add_mesh(&s, m)
		if tool == "reset_bone" || tool == "reset_pose" {
			live := scene.find_mesh(&s, id)
			_ = scene.pose_turn_bone(live, 1, {0, 0, 1}, 0.5)
			scene.mesh_pose_update(live)
		}
		original := scene.mesh_clone(scene.find_mesh(&s, id)^)
		ok := false
		switch tool {
		case "add_bone":
			ok = scene.mesh_add_bone(&s, &h, id, 1, {0, 1, 0}, "Extra") >= 0
		case "delete_bone":
			ok = scene.mesh_delete_bone(&s, &h, id, 2)
		case "rename_bone":
			ok = scene.mesh_rename_bone(&s, &h, id, 1, "Renamed")
		case "auto_weights":
			ok = scene.mesh_auto_weights(&s, &h, id)
		case "reset_bone":
			ok = scene.mesh_reset_bone(&s, &h, id, 1)
		case "reset_pose":
			ok = scene.mesh_reset_pose(&s, &h, id)
		case "keep_pose_as_frame":
			ok = scene.mesh_keep_pose_as_frame(&s, &h, id)
		}
		testing.expectf(t, ok, "%s: rig tool succeeds", tool)
		if !ok {
			scene.mesh_destroy(&original)
			scene.destroy(&s)
			scene.history_destroy(&h)
			continue
		}
		testing.expectf(t, len(h.edits) == 1 && h.at == 1 && h.edits[0].is_mesh_shape, "%s: one mesh-shape step", tool)
		after := scene.mesh_clone(scene.find_mesh(&s, id)^)
		testing.expectf(t, scene.undo(&s, &h), "%s: undo", tool)
		testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &original), "%s: undo restores the rigged mesh exactly", tool)
		testing.expectf(t, scene.redo(&s, &h), "%s: redo", tool)
		testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after), "%s: redo restores the rigged mesh exactly", tool)
		scene.mesh_destroy(&after)
		scene.mesh_destroy(&original)
		scene.destroy(&s)
		scene.history_destroy(&h)
	}
}

@(test)
mesh_undo_extrude_face_on_huge_mesh_stores_a_small_delta :: proc(t: ^testing.T) {
	W :: 250
	H :: 400
	m: scene.Mesh
	reserve(&m.positions, (W + 1) * (H + 1))
	reserve(&m.corners, W * H * 4)
	reserve(&m.faces, W * H)
	for j in 0 ..= H {
		for i in 0 ..= W {
			append(&m.positions, scene.Vec3{f32(i), 0, f32(j)})
		}
	}
	for j in 0 ..< H {
		for i in 0 ..< W {
			a := u32(j * (W + 1) + i)
			b := a + 1
			d := u32((j + 1) * (W + 1) + i)
			c := d + 1
			first := u32(len(m.corners))
			append(&m.corners,
				scene.Mesh_Corner{vertex = a, uv = {0, 0}},
				scene.Mesh_Corner{vertex = b, uv = {1, 0}},
				scene.Mesh_Corner{vertex = c, uv = {1, 1}},
				scene.Mesh_Corner{vertex = d, uv = {0, 1}},
			)
			append(&m.faces, scene.Mesh_Face{first = first, count = 4, group = 0})
		}
	}
	full_bytes := len(m.positions) * size_of(scene.Vec3) + len(m.corners) * size_of(scene.Mesh_Corner) + len(m.faces) * size_of(scene.Mesh_Face)
	s: scene.Scene
	h: scene.History
	id := scene.add_mesh(&s, m)
	original := scene.mesh_clone(scene.find_mesh(&s, id)^)
	before := scene.mesh_edit_begin(&s, id)
	ok := scene.mesh_extrude_face(scene.find_mesh(&s, id), 0, 0.1)
	testing.expect(t, ok, "extruding one face of the huge mesh succeeds")
	if !ok {
		scene.mesh_destroy(&before)
		scene.mesh_destroy(&original)
		scene.destroy(&s)
		scene.history_destroy(&h)
		return
	}
	scene.mesh_edit_commit(&s, &h, id, before)
	after := scene.mesh_clone(scene.find_mesh(&s, id)^)
	testing.expectf(t, len(h.edits) == 1 && h.edits[0].is_mesh_shape, "one mesh-shape step recorded")
	stored := scene.mesh_shape_edit_bytes(h.edits[0])
	testing.expectf(t, stored > 0 && stored * 100 < full_bytes, "extrude stores %d bytes for a %d byte mesh", stored, full_bytes)
	e := h.edits[0]
	testing.expectf(t, len(e.mesh_shape.positions.before_mid) == 0 && len(e.mesh_shape.positions.after_tail) == 4, "positions store only the appended four points")
	testing.expectf(t, len(e.mesh_shape.corners.before_mid) <= 8 && len(e.mesh_shape.corners.after_tail) <= 32, "corners store only the moved face and wall corners")
	testing.expectf(t, len(e.mesh_shape.faces.before_mid) <= 4 && len(e.mesh_shape.faces.after_tail) == 4, "faces store only the appended walls")
	testing.expectf(t, scene.undo(&s, &h), "undo huge extrude")
	testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &original), "undo restores the huge mesh exactly")
	testing.expectf(t, scene.redo(&s, &h), "redo huge extrude")
	testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after), "redo restores the huge mesh exactly")
	scene.mesh_destroy(&after)
	scene.mesh_destroy(&original)
	scene.destroy(&s)
	scene.history_destroy(&h)
}

@(test)
mesh_undo_drag_steps_fold_with_begin_snapshots :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	mu_decorate(&m)
	s: scene.Scene
	h: scene.History
	id := scene.add_mesh(&s, m)
	original := scene.mesh_clone(scene.find_mesh(&s, id)^)
	before := scene.mesh_edit_begin(&s, id)
	_ = scene.pose_turn_bone(scene.find_mesh(&s, id), 1, {0, 0, 1}, 0.2)
	scene.mesh_edit_commit(&s, &h, id, before, false)
	before2 := scene.mesh_edit_begin(&s, id)
	_ = scene.pose_turn_bone(scene.find_mesh(&s, id), 2, {1, 0, 0}, 0.25)
	scene.mesh_edit_commit(&s, &h, id, before2, true)
	testing.expectf(t, len(h.edits) == 1 && h.at == 1, "two drag moves are one undo step, got %d edits", len(h.edits))
	after := scene.mesh_clone(scene.find_mesh(&s, id)^)
	testing.expectf(t, scene.undo(&s, &h), "undo drag")
	testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &original), "undo restores the state before the drag")
	testing.expectf(t, scene.redo(&s, &h), "redo drag")
	testing.expectf(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after), "redo restores the final drag state")
	scene.mesh_destroy(&after)
	scene.mesh_destroy(&original)
	scene.destroy(&s)
	scene.history_destroy(&h)
}


@(test)
mesh_undo_delta_round_trips_every_changed_field :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	mu_decorate(&m)
	s: scene.Scene
	h: scene.History
	id := scene.add_mesh(&s, m)
	original := scene.mesh_clone(scene.find_mesh(&s, id)^)

	// Step A changes metadata and grows/changes every array (middle and after tails).
	before_a := scene.mesh_edit_begin(&s, id)
	a := scene.find_mesh(&s, id)
	delete(a.source)
	a.source = strings.clone("changed-model.glb")
	a.saved = 42
	a.import_color = {0.9, 0.1, 0.3}
	a.has_import_color = false
	a.import_scale = 1.75
	a.positions[0] += {0.5, 0, 0}
	append(&a.positions, {9, 9, 9})
	a.corners[0].uv = {0.9, 0.1}
	append(&a.corners, scene.Mesh_Corner{vertex = 0, uv = {0.25, 0.75}})
	a.faces[0].smooth = true
	append(&a.faces, scene.Mesh_Face{0, 3, 1, true})
	delete(a.groups[0])
	a.groups[0] = strings.clone("changed-body")
	append(&a.groups, strings.clone("extra-a"), strings.clone("extra-b"))
	delete(a.frame_names[0])
	a.frame_names[0] = strings.clone("Idle")
	append(&a.frame_names, strings.clone("Pose Added"))
	delete(a.group_images[0])
	a.group_images[0] = strings.clone("changed.png")
	append(&a.group_images, strings.clone("extra-a.png"), strings.clone("extra-b.png"))
	delete(a.group_texture_paths[0])
	a.group_texture_paths[0] = strings.clone("textures/changed.png")
	append(&a.group_texture_paths, strings.clone("textures/extra-a.png"), strings.clone("textures/extra-b.png"))
	a.group_alpha_cutoff[0] = 0.75
	append(&a.group_alpha_cutoff, 0.2, 0.3)
	a.group_alpha_invert[0] = !a.group_alpha_invert[0]
	append(&a.group_alpha_invert, true, false)
	a.frames[0][0] += {0.2, 0, 0}
	append(&a.frames[0], {8, 8, 8})
	new_frame: [dynamic]scene.Vec3
	append(&new_frame, ..a.positions[:])
	append(&a.frames, new_frame)
	delete(a.tags[0].name)
	a.tags[0].name = strings.clone("tag_changed")
	a.tags[0].frames[0].origin = {1, 2, 3}
	append(&a.tags[0].frames, scene.Mesh_Tag_Frame{origin = {4, 5, 6}, axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}})
	new_tag := scene.Mesh_Tag{name = strings.clone("tag_new")}
	append(&new_tag.frames, scene.Mesh_Tag_Frame{origin = {7, 8, 9}, axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}})
	append(&a.tags, new_tag)
	delete(a.bones[0].name)
	a.bones[0].name = strings.clone("RootChanged")
	a.bones[1].turn = linalg.quaternion_angle_axis_f32(0.25, {0, 0, 1})
	append(&a.bones, scene.Mesh_Bone{name = strings.clone("Extra"), parent = 2, rest = 1, turn = 1})
	a.skin[0].weight[0] = 0.25
	a.skin[0].weight[1] = 0.75
	append(&a.skin, a.skin[0])
	scene.mesh_pose_update(a)
	scene.mesh_edit_commit(&s, &h, id, before_a)
	after_a := scene.mesh_clone(scene.find_mesh(&s, id)^)

	// Step B changes metadata again and shrinks/changes every array (before tails).
	before_b := scene.mesh_edit_begin(&s, id)
	b := scene.find_mesh(&s, id)
	delete(b.source)
	b.source = strings.clone("second-model.glb")
	b.saved = 7
	b.import_color = {0.1, 0.8, 0.2}
	b.has_import_color = true
	b.import_scale = 0.5
	b.positions[0] -= {0.1, 0, 0}
	resize(&b.positions, len(b.positions) - 1)
	b.corners[0].uv = {0.4, 0.6}
	resize(&b.corners, len(b.corners) - 1)
	b.faces[0].smooth = false
	resize(&b.faces, len(b.faces) - 1)
	delete(b.groups[len(b.groups) - 1])
	resize(&b.groups, len(b.groups) - 1)
	delete(b.groups[0])
	b.groups[0] = strings.clone("second-body")
	delete(b.frame_names[len(b.frame_names) - 1])
	resize(&b.frame_names, len(b.frame_names) - 1)
	delete(b.frame_names[0])
	b.frame_names[0] = strings.clone("Idle 2")
	delete(b.group_images[len(b.group_images) - 1])
	resize(&b.group_images, len(b.group_images) - 1)
	delete(b.group_images[0])
	b.group_images[0] = strings.clone("second.png")
	delete(b.group_texture_paths[len(b.group_texture_paths) - 1])
	resize(&b.group_texture_paths, len(b.group_texture_paths) - 1)
	delete(b.group_texture_paths[0])
	b.group_texture_paths[0] = strings.clone("textures/second.png")
	b.group_alpha_cutoff[0] = 0.15
	resize(&b.group_alpha_cutoff, len(b.group_alpha_cutoff) - 1)
	b.group_alpha_invert[0] = !b.group_alpha_invert[0]
	resize(&b.group_alpha_invert, len(b.group_alpha_invert) - 1)
	resize(&b.frames[0], len(b.frames[0]) - 1)
	b.frames[0][0] -= {0.3, 0, 0}
	delete(b.frames[len(b.frames) - 1])
	resize(&b.frames, len(b.frames) - 1)
	delete(b.tags[0].name)
	b.tags[0].name = strings.clone("tag_second")
	b.tags[0].frames[0].origin = {2, 3, 4}
	resize(&b.tags[0].frames, len(b.tags[0].frames) - 1)
	delete(b.tags[len(b.tags) - 1].name)
	delete(b.tags[len(b.tags) - 1].frames)
	resize(&b.tags, len(b.tags) - 1)
	delete(b.bones[0].name)
	b.bones[0].name = strings.clone("RootSecond")
	b.bones[1].turn = linalg.quaternion_angle_axis_f32(-0.25, {0, 1, 0})
	delete(b.bones[len(b.bones) - 1].name)
	resize(&b.bones, len(b.bones) - 1)
	b.skin[0].weight[0] = 0.4
	b.skin[0].weight[1] = 0.6
	resize(&b.skin, len(b.skin) - 1)
	scene.mesh_pose_update(b)
	scene.mesh_edit_commit(&s, &h, id, before_b)
	after_b := scene.mesh_clone(scene.find_mesh(&s, id)^)

	testing.expect(t, len(h.edits) == 2 && h.at == 2, "two steps recorded")
	testing.expect(t, scene.undo(&s, &h), "undo step B")
	testing.expect(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after_a), "undo B restores step A exactly")
	testing.expect(t, scene.undo(&s, &h), "undo step A")
	testing.expect(t, mu_same_mesh_content(scene.find_mesh(&s, id), &original), "undo A restores the decorated mesh exactly")
	testing.expect(t, scene.redo(&s, &h), "redo step A")
	testing.expect(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after_a), "redo A restores step A exactly")
	testing.expect(t, scene.redo(&s, &h), "redo step B")
	testing.expect(t, mu_same_mesh_content(scene.find_mesh(&s, id), &after_b), "redo B restores step B exactly")
	scene.mesh_destroy(&after_b)
	scene.mesh_destroy(&after_a)
	scene.mesh_destroy(&original)
	scene.destroy(&s)
	scene.history_destroy(&h)
}
