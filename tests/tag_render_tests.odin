// SPDX-License-Identifier: GPL-2.0-or-later
// Tag-transform rendering and picking tests: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:trace"

@(private="file")
tag_render_project :: proc(c: scene.Camera, p: maths.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(c)
	proj := scene.camera_proj(c, f32(w) / f32(h))
	v4 := linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1})
	clip := linalg.matrix_mul_vector(proj, v4)
	if clip.w <= 1e-5 do return 0, 0, false
	return int((clip.x / clip.w * 0.5 + 0.5) * f32(w)),
		int((0.5 - clip.y / clip.w * 0.5) * f32(h)), true
}

@(private="file")
tag_render_scene :: proc() -> (s: scene.Scene, parent_id, child_id: scene.Node_ID, parent_mesh: scene.Mesh_ID) {
	s.camera = scene.Camera{target = {0, 2, -2}, yaw = 0, pitch = 0, distance = 3, fov_y = 0.8}
	s.sky = scene.Sky{top = {0.1, 0.2, 0.4}, horizon = {0.3, 0.4, 0.5}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.3, 0.8, 0.5}), color = {1, 1, 1}})
	parent_mat := scene.add_material(&s, scene.Material{color = {0.25, 0.25, 0.3}, roughness = 1})
	child_mat := scene.add_material(&s, scene.Material{color = {0.9, 0.15, 0.1}, roughness = 1})

	// The parent's own geometry sits far off screen; its tag is the only part we render to.
	parent_mesh_data := scene.mesh_box({0.2, 0.2, 0.2})
	for &p in parent_mesh_data.positions do p += scene.Vec3{5, 5, 0}
	frame: [dynamic]scene.Vec3
	for p in parent_mesh_data.positions do append(&frame, p)
	append(&parent_mesh_data.frames, frame)
	mount := scene.Mesh_Tag{name = strings.clone("tag_mount")}
	append(&mount.frames,
		scene.Mesh_Tag_Frame{{1, 1, 0}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}},
		scene.Mesh_Tag_Frame{{2, 2, 0}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}})
	append(&parent_mesh_data.tags, mount)

	parent_mesh = scene.add_mesh(&s, parent_mesh_data)
	child_mesh := scene.add_mesh(&s, scene.mesh_box({0.4, 0.4, 0.4}))
	parent_id = scene.add_node(&s, "Parent", scene.Shape(scene.Mesh_Ref{mesh = parent_mesh}), {0, 0, 0}, parent_mat)
	pn := scene.find_node(&s, parent_id)
	pn.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	pn.xform.scale = {2, 2, 2}
	child_id = scene.add_node(&s, "Child", scene.Shape(scene.Mesh_Ref{mesh = child_mesh}), {0, 0, 0}, child_mat)
	cn := scene.find_node(&s, child_id)
	cn.parent = parent_id
	cn.tag = strings.clone("tag_mount")
	scene.touch(&s)
	return
}

@(test)
tag_child_raster_draws_at_tagged_place_and_follows_shown_frame :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s, _, child_id, parent_mesh := tag_render_scene()
	defer scene.destroy(&s)
	v := raster.target_make(65, 65)
	defer raster.target_destroy(&v)

	// Parent scale 2 and 90-degree Y turn place tag (1,1,0) at world (0,2,-2).
	raster.draw(&v, &s)
	x, y, ok := tag_render_project(s.camera, {0, 2, -2}, v.w, v.h)
	testing.expect(t, ok, "the tagged child centre projects into the viewport")
	if ok {
		got := v.ids[y * v.w + x]
		testing.expectf(t, got == u32(child_id), "raster pixel at the tag place belongs to child %d, got %d", child_id, got)
	}

	// Frame 1 moves tag (2,2,0) to world (0,4,-4); the child follows.
	scene.mesh_show_frame(&s, parent_mesh, 1)
	s.camera.target = {0, 4, -4}
	raster.draw(&v, &s)
	x1, y1, ok1 := tag_render_project(s.camera, {0, 4, -4}, v.w, v.h)
	testing.expect(t, ok1, "the frame 1 tagged child centre projects into the viewport")
	if ok1 {
		got := v.ids[y1 * v.w + x1]
		testing.expectf(t, got == u32(child_id), "frame 1 raster pixel belongs to child %d, got %d", child_id, got)
	}
}

@(test)
trace_pick_hits_tagged_child_at_expected_place_and_follows_frame :: proc(t: ^testing.T) {
	s, parent_id, child_id, parent_mesh := tag_render_scene()
	defer scene.destroy(&s)

	ray := scene.Ray{origin = {0, 2, 5}, dir = {0, 0, -1}}
	root, child, point := trace.pick_part(&s, ray)
	testing.expectf(t, root == parent_id && child == child_id, "pick root %d child %d, want %d, %d", root, child, parent_id, child_id)
	testing.expectf(t, abs(point.x) < 1e-3 && abs(point.y - 2) < 1e-3 && abs(point.z + 1.6) < 1e-3,
		"tagged child is picked at its world place, got %v", point)

	hit, ok := trace.hit_scene(&s, ray)
	testing.expectf(t, ok && abs(hit.point.z + 1.6) < 1e-3, "trace ray hits the tagged child at z=-1.6, ok=%v point=%v", ok, hit.point)

	scene.mesh_show_frame(&s, parent_mesh, 1)
	miss, _, _ := trace.pick_part(&s, ray)
	testing.expectf(t, miss == 0, "the old frame position no longer hits the child, got %d", miss)
	ray1 := scene.Ray{origin = {0, 4, 5}, dir = {0, 0, -1}}
	root1, child1, point1 := trace.pick_part(&s, ray1)
	testing.expectf(t, root1 == parent_id && child1 == child_id, "frame 1 pick root %d child %d, want %d, %d", root1, child1, parent_id, child_id)
	testing.expectf(t, abs(point1.z + 3.6) < 1e-3, "frame 1 tagged child is picked at z=-3.6, got %v", point1)
}

@(test)
scene_signature_changes_when_tag_or_shown_frame_changes :: proc(t: ^testing.T) {
	s, _, child_id, parent_mesh := tag_render_scene()
	defer scene.destroy(&s)
	sig0 := raster.scene_signature(&s)

	h: scene.History
	defer scene.history_destroy(&h)
	scene.set_tag(&s, &h, child_id, "tag_other")
	sig_tag := raster.scene_signature(&s)
	testing.expectf(t, sig_tag != sig0, "changing the node tag changes the signature")

	scene.set_tag(&s, &h, child_id, "tag_mount")
	sig_restored := raster.scene_signature(&s)
	testing.expectf(t, sig_restored == sig0, "restoring the tag restores the signature")
	scene.mesh_show_frame(&s, parent_mesh, 1)
	sig_frame := raster.scene_signature(&s)
	testing.expectf(t, sig_frame != sig_restored, "showing another mesh frame changes the signature")

	m := scene.find_mesh(&s, parent_mesh)
	m.tags[0].frames[0].origin.x += 1
	sig_tag_data := raster.scene_signature(&s)
	testing.expectf(t, sig_tag_data != sig_frame, "changing a tag frame changes the signature")
}
