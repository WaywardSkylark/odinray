// SPDX-License-Identifier: GPL-2.0-or-later
// A plain group: things put under one parent move, turn and scale with it, and each stays an
// ordinary thing, so the scene file, the raytracer and level export treat them as before.
package tests

import "core:math/linalg"
import "core:testing"
import "src:levels"
import "src:maths"
import "src:scene"
import "src:scenefile"
import "src:trace"

@(private = "file")
group_test_scene :: proc(s: ^scene.Scene) -> (wall, post, ground: scene.Node_ID) {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.5, pitch = 0.4, distance = 12, fov_y = 0.8}
	mat := scene.add_material(s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	ground = scene.add_node(s, "Ground", scene.Node_Kind(scene.Shape(scene.Plane{})), {0, 0, 0}, mat)
	wall = scene.add_node(s, "Wall", scene.Node_Kind(scene.Shape(scene.Box{size = {4, 2, 0.5}})), {0, 1, -3}, mat)
	post = scene.add_node(s, "Post", scene.Node_Kind(scene.Shape(scene.Cylinder{radius = 0.3, height = 2})), {2, 1, 1}, mat)
	return
}

@(test)
group_keeps_things_in_place_and_moves_them_as_one :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	wall, post, ground := group_test_scene(&s)
	testing.expect(t, scene.group_nodes(&s, &h, {wall}) == 0, "one thing is no group")
	g := scene.group_nodes(&s, &h, {wall, post, ground, wall})   // the ground and a repeat are left out
	testing.expect(t, g != 0, "two things make a group")
	if g == 0 do return
	gn := scene.find_node(&s, g)
	_, is_group := gn.kind.(scene.Group)
	testing.expect(t, is_group && gn.xform.position == {1, 1, -1}, "a plain group at their middle")
	testing.expect(t, scene.find_node(&s, ground).parent == 0, "the ground stays out")
	world :: proc(s: ^scene.Scene, id: scene.Node_ID) -> maths.Vec3 { return scene.node_world_xform(s, scene.find_node(s, id)).position }
	testing.expect(t, linalg.length(world(&s, wall) - {0, 1, -3}) < 1e-5 && linalg.length(world(&s, post) - {2, 1, 1}) < 1e-5, "they stay where they were")
	// Moving and turning the group carries both.
	v := scene.node_values(scene.find_node(&s, g))
	v.xform.position += {0, 0, 5}
	scene.set_node(&s, &h, g, v)
	testing.expect(t, linalg.length(world(&s, wall) - {0, 1, 2}) < 1e-5 && linalg.length(world(&s, post) - {2, 1, 6}) < 1e-5, "moving the group moves both")
	// Undo twice: the move, then the group.
	testing.expect(t, scene.undo(&s, &h) && scene.undo(&s, &h), "undo")
	testing.expect(t, scene.find_node(&s, wall).parent == 0 && scene.find_node(&s, g).hidden, "undo takes the group away")
	testing.expect(t, scene.redo(&s, &h) && scene.find_node(&s, wall).parent == g, "redo brings it back")
	// Take apart (Ungroup) frees them where they are.
	testing.expect(t, scene.take_apart(&s, &h, g), "ungroup")
	testing.expect(t, scene.find_node(&s, wall).parent == 0 && linalg.length(scene.find_node(&s, wall).xform.position - {0, 1, -3}) < 1e-5, "free again, in place")
}

// The same things grouped and not: the level description, the raytracer's hits and the scene
// file agree.
@(test)
group_is_seen_as_its_things_everywhere :: proc(t: ^testing.T) {
	plain, grouped: scene.Scene
	defer scene.destroy(&plain)
	defer scene.destroy(&grouped)
	h: scene.History
	defer scene.history_destroy(&h)
	_, _, _ = group_test_scene(&plain)
	wall, post, _ := group_test_scene(&grouped)
	g := scene.group_nodes(&grouped, &h, {wall, post})
	testing.expect(t, g != 0)

	// Level export's description: the same solids, face for face.
	a, b := levels.describe_scene(&plain), levels.describe_scene(&grouped)
	defer levels.destroy_level(&a)
	defer levels.destroy_level(&b)
	testing.expectf(t, len(a.solids) == len(b.solids) && len(a.solids) > 0, "same solid count, %d and %d", len(a.solids), len(b.solids))
	if len(a.solids) == len(b.solids) {
		for i in 0 ..< len(a.solids) {
			sa, sb := a.solids[i], b.solids[i]
			same := sa.face_count == sb.face_count
			for f in 0 ..< min(sa.face_count, sb.face_count) {
				same = same && linalg.length(sa.faces[f].normal - sb.faces[f].normal) < 1e-4 && abs(linalg.dot(sa.faces[f].point - sb.faces[f].point, sa.faces[f].normal)) < 1e-3
			}
			testing.expectf(t, same, "solid %d is the same grouped", i)
		}
	}

	// The raytracer: a ray onto the wall hits it at the same place; picking gives the group.
	r := maths.Ray{origin = {0.5, 1.5, 5}, dir = {0, 0, -1}}
	id_a, p_a := trace.pick(&plain, r)
	id_b, p_b := trace.pick(&grouped, r)
	testing.expectf(t, id_a != 0 && id_b == g && linalg.length(p_a - p_b) < 1e-4, "hit %v and %v; picked %d", p_a, p_b, id_b)

	// The scene file keeps the group and where everything is.
	text := scenefile.write(&grouped, context.temp_allocator)
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "reads back: %s", msg)
	if msg != "" do delete(msg)
	found := 0
	for &n in back.nodes do if n.name == "Wall" || n.name == "Post" {
		p := scene.node_world_xform(&back, &n).position
		testing.expect(t, n.parent != 0, "still in the group after a save")
		testing.expect(t, linalg.length(p - ({0, 1, -3} if n.name == "Wall" else {2, 1, 1})) < 1e-4, "and in place")
		found += 1
	}
	testing.expect(t, found == 2)
}
