// SPDX-License-Identifier: GPL-2.0-or-later
// Reference-node rendering and picking: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:trace"
import app "src:."

@(private = "file")
refr_project :: proc(c: scene.Camera, p: maths.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(c)
	proj := scene.camera_proj(c, f32(w) / f32(h))
	v4 := linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1})
	clip := linalg.matrix_mul_vector(proj, v4)
	if clip.w <= 1e-5 do return 0, 0, false
	return int((clip.x / clip.w * 0.5 + 0.5) * f32(w)),
		int((0.5 - clip.y / clip.w * 0.5) * f32(h)), true
}

@(private = "file")
refr_luma :: proc(c: u32) -> f32 {
	return 0.2126 * f32((c >> 16) & 0xff) + 0.7152 * f32((c >> 8) & 0xff) + 0.0722 * f32(c & 0xff)
}

@(private = "file")
refr_draw_scene :: proc(s: ^scene.Scene, v: ^raster.Target) {
	raster.draw(v, s)
}

@(private = "file")
refr_count_different :: proc(a, b: []u32) -> int {
	n := 0
	for p, i in a do if p != b[i] do n += 1
	return n
}

@(test)
reference_raster_working_view_is_drawn_dimmed_and_signature_tracks_it :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.15, 0.3, 0.6}, horizon = {0.5, 0.65, 0.85}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.9, 0.25, 0.15}, roughness = 0.8})
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	h: scene.History
	defer scene.history_destroy(&h)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	x, y, ok := refr_project(s.camera, {0, 1, 0}, v.w, v.h)
	testing.expect(t, ok, "the box centre projects into the viewport")
	if !ok do return
	ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(v.w), (f32(y) + 0.5) / f32(v.h), f32(v.w) / f32(v.h))
	sky := maths.pack_rgb(scene.sky_color(s.sky, ray.dir))
	refr_draw_scene(&s, &v)
	normal := v.color[y * v.w + x]
	testing.expectf(t, normal != sky, "the normal box is drawn: pixel %08x is not sky %08x", normal, sky)
	sig_normal := raster.scene_signature(&s)

	testing.expect(t, scene.set_reference(&s, &h, box, true), "marking a reference is an edit")
	sig_reference := raster.scene_signature(&s)
	testing.expect(t, sig_reference != sig_normal, "toggling reference changes the viewport signature")
	refr_draw_scene(&s, &v)
	dim := v.color[y * v.w + x]
	testing.expectf(t, dim != sky, "the reference box is still drawn in the working view: %08x vs sky %08x", dim, sky)
	testing.expectf(t, refr_luma(dim) < refr_luma(normal) * 0.85 && refr_luma(dim) > 0,
		"the reference box is clearly dimmer: normal %08x reference %08x", normal, dim)

	testing.expect(t, scene.undo(&s, &h), "the reference toggle undoes")
	testing.expect(t, raster.scene_signature(&s) == sig_normal, "undo restores the viewport signature")
	refr_draw_scene(&s, &v)
	testing.expect_value(t, v.color[y * v.w + x], normal)

	vals := scene.node_values(scene.find_node(&s, box))
	vals.hidden = true
	testing.expect(t, scene.set_node(&s, &h, box, vals), "hiding the box is an edit")
	refr_draw_scene(&s, &v)
	testing.expectf(t, v.color[y * v.w + x] == sky, "a hidden box stays absent: pixel %08x, sky %08x", v.color[y * v.w + x], sky)
}

@(test)
reference_does_not_dim_or_hide_children :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.15, 0.3, 0.6}, horizon = {0.5, 0.65, 0.85}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.9, 0.25, 0.15}, roughness = 0.8})
	group := scene.add_node(&s, "Group", scene.Group{}, {0, 1, 0}, mat)
	child := scene.add_node(&s, "Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
	scene.find_node(&s, child).parent = group
	h: scene.History
	defer scene.history_destroy(&h)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	x, y, ok := refr_project(s.camera, {0, 1, 0}, v.w, v.h)
	testing.expect(t, ok, "the child of a group projects into the viewport")
	if !ok do return
	refr_draw_scene(&s, &v)
	before := v.color[y * v.w + x]
	testing.expect(t, scene.set_reference(&s, &h, group, true), "marking the group reference is an edit")
	refr_draw_scene(&s, &v)
	after := v.color[y * v.w + x]
	testing.expectf(t, before != 0 && after == before, "a child of a reference group draws unchanged: %08x -> %08x", before, after)

	// A reference shape as parent: the parent itself dims, its attached child stays ordinary.
	s2: scene.Scene
	defer scene.destroy(&s2)
	s2.camera = scene.Camera{target = {0, 1, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s2.sky = s.sky
	append(&s2.lights, scene.Light{dir = maths.normalize({0.4, 0.8, 0.3}), color = {1, 1, 1}})
	mat2 := scene.add_material(&s2, scene.Material{color = {0.9, 0.25, 0.15}, roughness = 0.8})
	parent := scene.add_node(&s2, "Parent", scene.Shape(scene.Box{size = {1, 1, 1}}), {-1.5, 1, 0}, mat2)
	kid := scene.add_node(&s2, "Kid", scene.Shape(scene.Box{size = {1, 1, 1}}), {2.5, 0, 0}, mat2)
	scene.find_node(&s2, kid).parent = parent
	v2 := raster.target_make(160, 90)
	defer raster.target_destroy(&v2)
	px, py, pok := refr_project(s2.camera, {-1.5, 1, 0}, v2.w, v2.h)
	kx, ky, kok := refr_project(s2.camera, {1, 1, 0}, v2.w, v2.h)
	testing.expect(t, pok && kok, "the reference parent shape and its child project")
	if !pok || !kok do return
	refr_draw_scene(&s2, &v2)
	parent_normal := v2.color[py * v2.w + px]
	child_normal := v2.color[ky * v2.w + kx]
	scene.find_node(&s2, parent).reference = true
	scene.touch(&s2)
	refr_draw_scene(&s2, &v2)
	parent_ref := v2.color[py * v2.w + px]
	child_ref := v2.color[ky * v2.w + kx]
	testing.expectf(t, refr_luma(parent_ref) < refr_luma(parent_normal) * 0.85, "the reference parent shape is dimmed")
	testing.expectf(t, child_ref == child_normal, "the child under a reference shape draws unchanged: %08x -> %08x", child_normal, child_ref)
}

@(test)
reference_is_left_out_of_trace_hits_picks_and_samples :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.sky = scene.Sky{top = {0.12, 0.24, 0.48}, horizon = {0.12, 0.24, 0.48}}
	mat := scene.add_material(&s, scene.Material{color = {0.85, 0.2, 0.15}, roughness = 1})
	ref_box := scene.add_node(&s, "Ref Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, 0}, mat)
	scene.find_node(&s, ref_box).reference = true
	ray := scene.Ray{origin = {0, 0, 5}, dir = {0, 0, -1}}
	_, hit_ref := trace.hit_scene(&s, ray)
	testing.expect(t, !hit_ref, "a ray through a reference box hits nothing")
	picked_ref, _ := trace.pick(&s, ray)
	testing.expect(t, picked_ref == 0, "a reference box is never picked")
	sky_sample := trace.sample(&s, ray)
	sky_color := scene.sky_color(s.sky, ray.dir)
	testing.expectf(t, abs(sky_sample.x - sky_color.x) < 1e-3 && abs(sky_sample.y - sky_color.y) < 1e-3 && abs(sky_sample.z - sky_color.z) < 1e-3,
		"a reference-only ray returns the sky, got %v want %v", sky_sample, sky_color)

	behind := scene.add_node(&s, "Behind", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0, -3}, mat)
	root, part, point := trace.pick_part(&s, ray)
	testing.expectf(t, root == behind && part == behind, "pick goes to the normal box behind, got root %d part %d want %d", root, part, behind)
	testing.expectf(t, abs(point.z + 2) < 1e-3, "picks the near face at z=-2, got %v", point)
	hit, ok := trace.hit_scene(&s, ray)
	testing.expectf(t, ok && hit.node == u32(behind) && abs(hit.t - 7) < 1e-3,
		"trace hits the normal box behind: ok=%v node=%d t=%v", ok, hit.node, hit.t)
}

@(test)
trace_snapshots_leave_reference_nodes_out_but_keep_their_children :: proc(t: ^testing.T) {
	// No booleans: flatten_plain and the lamp list.
	{
		s: scene.Scene
		defer scene.destroy(&s)
		mat := scene.add_material(&s, scene.Material{color = {0.8, 0.3, 0.2}, roughness = 1})
		ref_box := scene.add_node(&s, "Ref Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {-3, 0, 0}, mat)
		scene.find_node(&s, ref_box).reference = true
		group := scene.add_node(&s, "Ref Group", scene.Group{}, {3, 0, 0}, mat)
		scene.find_node(&s, group).reference = true
		child := scene.add_node(&s, "Group Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
		scene.find_node(&s, child).parent = group
		ref_lamp := scene.add_node(&s, "Ref Lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 2, radius = 0.4}), {0, 3, 0}, mat)
		scene.find_node(&s, ref_lamp).reference = true
		r := trace.make_renderer(8, 8, false, false, 1)
		defer trace.destroy(&r)
		_ = trace.step(&r, &s)
		testing.expect(t, r.snap != nil, "the snapshot is built")
		if r.snap == nil do return
		found_child, found_ref := false, false
		for sh in r.snap.scene.shapes {
			if sh.node == u32(child) do found_child = true
			if sh.node == u32(ref_box) do found_ref = true
		}
		testing.expect(t, found_child, "the child of a reference group is in the snapshot shapes")
		testing.expect(t, !found_ref, "the reference box is not in the snapshot shapes")
		testing.expectf(t, len(r.snap.scene.lamps) == 0, "the reference lamp is not in the snapshot lamps, got %d", len(r.snap.scene.lamps))
		_, ok_child := trace.hit_scene(&s, scene.Ray{origin = {3, 0, 5}, dir = {0, 0, -1}})
		testing.expect(t, ok_child, "the normal child of a reference group is traced")
		_, ok_ref := trace.hit_scene(&s, scene.Ray{origin = {-3, 0, 5}, dir = {0, 0, -1}})
		testing.expect(t, !ok_ref, "the reference box itself is not traced")
		root, part, _ := trace.pick_part(&s, scene.Ray{origin = {3, 0, 5}, dir = {0, 0, -1}})
		testing.expectf(t, root == child && part == child, "clicking the child of a reference group picks the child, got root %d part %d want %d", root, part, child)
	}
	// With a boolean in the scene: its operands are in the boolean nodes, everything else is in the
	// shapes; reference leaves and reference booleans are left out, their ordinary children stay.
	{
		s: scene.Scene
		defer scene.destroy(&s)
		mat := scene.add_material(&s, scene.Material{color = {0.8, 0.3, 0.2}, roughness = 1})
		op := scene.add_node(&s, "Union", scene.Node_Kind(scene.CSG_Op.Union), {0, 0, 0}, mat)
		normal_child := scene.add_node(&s, "Normal", scene.Shape(scene.Box{size = {1, 1, 1}}), {-2, 0, 0}, mat)
		scene.find_node(&s, normal_child).parent = op
		ref_operand := scene.add_node(&s, "Ref Operand", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 0, 0}, mat)
		scene.find_node(&s, ref_operand).parent = op
		scene.find_node(&s, ref_operand).reference = true
		ref_group := scene.add_node(&s, "Ref Group", scene.Group{}, {5, 0, 0}, mat)
		scene.find_node(&s, ref_group).reference = true
		group_child := scene.add_node(&s, "Group Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
		scene.find_node(&s, group_child).parent = ref_group
		ref_op := scene.add_node(&s, "Ref Boolean", scene.Node_Kind(scene.CSG_Op.Difference), {8, 0, 0}, mat)
		scene.find_node(&s, ref_op).reference = true
		ref_op_child := scene.add_node(&s, "Ref Boolean Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
		scene.find_node(&s, ref_op_child).parent = ref_op
		ref_lamp := scene.add_node(&s, "Ref Lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 2, radius = 0.4}), {0, 3, 0}, mat)
		scene.find_node(&s, ref_lamp).reference = true
		r := trace.make_renderer(8, 8, false, false, 1)
		defer trace.destroy(&r)
		_ = trace.step(&r, &s)
		testing.expect(t, r.snap != nil && r.snap.scene.has_csg, "the boolean snapshot is built")
		if r.snap == nil do return
		found_normal, found_group_child, found_ref_op_child := false, false, false
		found_ref_operand := false
		for n in r.snap.scene.nodes {
			if n.op != .Leaf do continue
			if n.source == normal_child do found_normal = true
			if n.source == ref_operand do found_ref_operand = true
		}
		for sh in r.snap.scene.shapes {
			if sh.node == u32(group_child) do found_group_child = true
			if sh.node == u32(ref_op_child) do found_ref_op_child = true
			if sh.node == u32(ref_operand) do found_ref_operand = true
		}
		testing.expect(t, found_normal, "the normal boolean operand is in the snapshot")
		testing.expect(t, found_group_child, "the child of a reference group is in the snapshot")
		testing.expect(t, found_ref_op_child, "the child of a reference boolean is still in the snapshot")
		testing.expect(t, !found_ref_operand, "the reference boolean operand itself is not in the snapshot")
		testing.expectf(t, len(r.snap.scene.lamps) == 0, "the reference lamp is not in the boolean snapshot lamps, got %d", len(r.snap.scene.lamps))
		_, ok_ref_operand := trace.hit_scene(&s, scene.Ray{origin = {2, 0, 5}, dir = {0, 0, -1}})
		testing.expect(t, !ok_ref_operand, "the reference boolean operand is not traced")
		_, ok_group_child := trace.hit_scene(&s, scene.Ray{origin = {5, 0, 5}, dir = {0, 0, -1}})
		testing.expect(t, ok_group_child, "the child of a reference group is traced in a boolean scene")
		_, ok_ref_op_child := trace.hit_scene(&s, scene.Ray{origin = {8, 0, 5}, dir = {0, 0, -1}})
		testing.expect(t, ok_ref_op_child, "the child of a reference boolean is traced in a boolean scene")
		picked_ref, _ := trace.pick(&s, scene.Ray{origin = {2, 0, 5}, dir = {0, 0, -1}})
		testing.expect(t, picked_ref == 0, "the reference boolean operand is not picked")
		root, part, _ := trace.pick_part(&s, scene.Ray{origin = {5, 0, 5}, dir = {0, 0, -1}})
		testing.expectf(t, root == group_child && part == group_child, "the child of a reference group is picked through the boolean path, got root %d part %d want %d", root, part, group_child)
	}
}

@(test)
reference_mesh_points_edges_and_faces_remain_pickable :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // edit mode is program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	id := scene.add_node(&s, "Ref Mesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	scene.find_node(&s, id).reference = true
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	w, h := 320, 180
	node := scene.find_node(&s, id)

	vx, vy, vok := refr_project(s.camera, {1, 1, 1}, w, h)
	testing.expect(t, vok, "the reference mesh corner projects into the viewport")
	if vok do testing.expectf(t, raster.pick_mesh_point(&s, node, vx, vy, w, h) == 7, "reference mesh point pick finds corner 7")
	ex, ey, eok := refr_project(s.camera, {0, 1, 1}, w, h)
	testing.expect(t, eok, "the reference mesh edge projects into the viewport")
	if eok do testing.expectf(t, raster.pick_mesh_edge(&s, node, ex, ey, w, h) == 6, "reference mesh edge pick finds corner 6")
	fx, fy, fok := refr_project(s.camera, {0, 0, 1}, w, h)
	testing.expect(t, fok, "the reference mesh face projects into the viewport")
	if !fok do return
	testing.expectf(t, raster.pick_mesh_face(&s, node, fx, fy, w, h) == 1, "reference mesh face pick finds the front face")
	old_kind := app.edit.kind
	defer app.edit.kind = old_kind
	if vok {
		app.edit.kind = .Point
		testing.expectf(t, app.edit_pick(&s, node, vx, vy, w, h) == 7, "edit point pick finds the reference mesh point")
	}
	if eok {
		app.edit.kind = .Edge
		testing.expectf(t, app.edit_pick(&s, node, ex, ey, w, h) == 6, "edit edge pick finds the reference mesh edge")
	}
	app.edit.kind = .Face
	testing.expectf(t, app.edit_pick(&s, node, fx, fy, w, h) == 1, "edit face pick finds the reference mesh face")
}

@(private = "file")
refr_marker_scene :: proc(reference, hidden: bool) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.4, distance = 8, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.15, 0.3, 0.6}, horizon = {0.5, 0.65, 0.85}}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	ids: [dynamic]scene.Node_ID
	defer delete(ids)
	append(&ids, scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 1, 0}, mat))
	arrival := scene.add_node(&s, "Arrival", scene.Node_Kind(scene.Arrival{}), {2, 0.75, 0}, mat)
	append(&ids, arrival)
	append(&ids, scene.add_node(&s, "Pad", scene.Node_Kind(scene.Jump_Pad{landing = arrival}), {0, 0, 0}, mat))
	append(&ids, scene.add_node(&s, "Item", scene.Node_Kind(scene.Item{kind = .Health}), {-2, 1, 0}, mat))
	append(&ids, scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 0.9, 0.75}, brightness = 20, radius = 0.2}), {0, 2, 0}, mat))
	for id in ids {
		n := scene.find_node(&s, id)
		n.reference = reference
		n.hidden = hidden
	}
	return s
}

@(test)
reference_marker_overlays_draw_dimmed_without_crashing :: proc(t: ^testing.T) {
	normal_scene := refr_marker_scene(false, false)
	defer scene.destroy(&normal_scene)
	ref_scene := refr_marker_scene(true, false)
	defer scene.destroy(&ref_scene)
	hidden_scene := refr_marker_scene(false, true)
	defer scene.destroy(&hidden_scene)
	vn := raster.target_make(160, 90)
	defer raster.target_destroy(&vn)
	vr := raster.target_make(160, 90)
	defer raster.target_destroy(&vr)
	vh := raster.target_make(160, 90)
	defer raster.target_destroy(&vh)
	refr_draw_scene(&normal_scene, &vn)
	refr_draw_scene(&ref_scene, &vr)
	refr_draw_scene(&hidden_scene, &vh)
	testing.expectf(t, refr_count_different(vn.color, vr.color) > 0, "reference marker colours differ from ordinary marker colours")
	testing.expectf(t, refr_count_different(vr.color, vh.color) > 0, "reference markers are still drawn (dimmed) rather than absent")
}
