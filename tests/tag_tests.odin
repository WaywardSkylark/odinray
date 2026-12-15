// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:scene"
import "src:scenefile"

@(private="file")
near3 :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

@(test)
tag_attachment_follows_the_parent_shown_frame :: proc(t: ^testing.T) {
	mesh := scene.mesh_box({1, 1, 1})
	frame: [dynamic]scene.Vec3
	for p in mesh.positions do append(&frame, p)
	append(&mesh.frames, frame)
	tag := scene.Mesh_Tag{name = strings.clone("tag_torso")}
	append(&tag.frames,
		scene.Mesh_Tag_Frame{{1, 2, 3}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}},
		scene.Mesh_Tag_Frame{{4, 5, 6}, {{0, 0, -1}, {0, 1, 0}, {1, 0, 0}}})
	append(&mesh.tags, tag)

	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.5, pitch = 0.25, distance = 4, fov_y = 0.8}
	mid := scene.add_mesh(&s, mesh)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	legs := scene.add_node(&s, "Legs", scene.Shape(scene.Mesh_Ref{mesh = mid}), {10, 0, 0}, mat)
	scene.find_node(&s, legs).xform.scale = {2, 2, 2}
	body := scene.add_node(&s, "Body", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0.5, 0, 0}, mat)
	body_node := scene.find_node(&s, body)
	body_node.parent, body_node.tag = legs, strings.clone("tag_torso")

	w0 := scene.node_world_xform(&s, body_node)
	testing.expectf(t, near3(w0.position, {13, 4, 6}), "frame 0 places the body at the tag, got %v", w0.position)
	testing.expectf(t, near3(w0.scale, {2, 2, 2}), "the parent scale carries down, got %v", w0.scale)

	scene.mesh_show_frame(&s, mid, 1)
	w1 := scene.node_world_xform(&s, body_node)
	// Tag origin (4,5,6) * parent scale 2 + (10,0,0) = (18,10,12); child (0.5,0,0) scaled
	// by 2 then rotated 90 degrees around Y becomes (0,0,-1).
	testing.expectf(t, near3(w1.position, {18, 10, 11}), "frame 1 moves to the new tag, got %v", w1.position)
	testing.expectf(t, near3(linalg.quaternion_mul_vector3(w1.rotation, scene.Vec3{1, 0, 0}), {0, 0, -1}),
		"the tag axis turns the child")

	// A missing tag falls back to the ordinary parent transform.
	delete(body_node.tag)
	body_node.tag = strings.clone("missing")
	wm := scene.node_world_xform(&s, body_node)
	testing.expectf(t, near3(wm.position, {11, 0, 0}), "a missing tag is ordinary parenting, got %v", wm.position)
}

@(test)
tag_line_round_trips_through_a_scene_file :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.5, pitch = 0.25, distance = 4, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	legs := scene.add_node(&s, "Legs", scene.Group{}, {0, 0, 0}, mat)
	body := scene.add_node(&s, "Body", scene.Group{}, {0, 0, 0}, mat)
	bn := scene.find_node(&s, body)
	bn.parent, bn.tag = legs, strings.clone("tag_torso")

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "tag tag_torso"), "the tag line is written")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, message := scenefile.read(text, &back)
	testing.expectf(t, ok, "the scene reads: %s", message)
	delete(message)
	if !ok do return
	testing.expectf(t, len(back.nodes) >= 2 && back.nodes[1].tag == "tag_torso", "the tag line is read back")
}
