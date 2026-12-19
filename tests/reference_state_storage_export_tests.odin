// SPDX-License-Identifier: GPL-2.0-or-later
// Reference nodes: node storage and undo, scene-file round trip, triangle counts, level and
// model export.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:levels"
import "src:meshio"
import "src:raster"
import "src:scene"
import "src:scenefile"

@(private = "file")
reference_same_path :: proc(a, b: string) -> bool {
	x, _ := strings.replace_all(a, "\\", "/", context.temp_allocator)
	y, _ := strings.replace_all(b, "\\", "/", context.temp_allocator)
	return x == y
}

@(private = "file")
reference_mark :: proc(s: ^scene.Scene, id: scene.Node_ID) {
	scene.find_node(s, id).reference = true
}

@(test)
reference_default_and_undo_redo :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.Node_ID(2)
	n := scene.find_node(&s, id)
	testing.expect(t, n != nil && !n.reference, "a node is not a reference by default")

	before := s.edit_count
	testing.expect(t, scene.set_reference(&s, &h, id, true), "marking a reference succeeds")
	testing.expect_value(t, h.at, 1)
	testing.expect(t, s.edit_count == before + 1, "marking a reference is an edit")
	testing.expect(t, scene.find_node(&s, id).reference, "the node is a reference")
	testing.expect(t, !scene.find_node(&s, id).hidden, "reference does not use hidden")

	testing.expect(t, scene.set_reference(&s, &h, id, true), "setting the same reference returns true")
	testing.expect_value(t, h.at, 1)
	testing.expect(t, s.edit_count == before + 1, "an unchanged reference is no edit and adds no step")

	testing.expect(t, scene.set_reference(&s, &h, id, false), "unmarking is another step")
	testing.expect_value(t, h.at, 2)
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, id).reference, "undo restores the reference")
	testing.expect(t, scene.redo(&s, &h) && !scene.find_node(&s, id).reference, "redo clears it again")
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, id).reference, "undo restores it once more")
	testing.expect(t, scene.undo(&s, &h) && !scene.find_node(&s, id).reference, "undo reaches the default")

	v := scene.node_values(scene.find_node(&s, id))
	testing.expect(t, !v.reference, "node_values carries reference")
	v.reference = true
	testing.expect(t, !scene.same_values(scene.node_values(scene.find_node(&s, id)), v), "reference is compared in Node_Values")
	testing.expect(t, scene.set_node(&s, &h, id, v), "set_node changes the reference")
	testing.expect(t, scene.find_node(&s, id).reference, "set_node applied the reference")
	testing.expect(t, scene.undo(&s, &h) && !scene.find_node(&s, id).reference, "set_node's reference undoes")

	parent := scene.add_node(&s, "Parent", scene.Node_Kind(scene.Group{}), {}, 0)
	child := scene.add_node(&s, "Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, 0)
	scene.find_node(&s, child).parent = parent
	testing.expect(t, scene.set_reference(&s, &h, parent, true), "mark the group as a reference")
	testing.expect(t, !scene.find_node(&s, child).reference, "a child does not inherit reference")
	testing.expect(t, !scene.set_reference(&s, &h, scene.Node_ID(99), true), "a missing node is refused")

	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	found_parent, found_child := false, false
	for node in kept.nodes {
		if node.name == "Parent" {
			found_parent = true
			testing.expect(t, node.reference, "without_removed keeps reference")
		}
		if node.name == "Child" {
			found_child = true
			testing.expect(t, !node.reference, "without_removed keeps the child normal")
		}
	}
	testing.expect(t, found_parent && found_child, "without_removed kept both nodes")
}

@(test)
reference_scene_file_round_trip_and_old_files :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.Node_ID(2)
	testing.expect(t, scene.set_reference(&s, &h, id, true), "mark the sphere as a reference")
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "\n  reference\n"), "reference is written as a bare property line")
	testing.expect(t, !strings.contains(text, "reference true") && !strings.contains(text, "reference 1"), "reference has no value")

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	if msg != "" do delete(msg)
	testing.expectf(t, ok, "the scene reads back")
	if ok {
		testing.expect_value(t, len(back.nodes), 2)
		if len(back.nodes) == 2 {
			testing.expect(t, back.nodes[1].reference, "reference survives the round trip")
			testing.expect(t, !back.nodes[0].reference, "other nodes stay normal")
		}
	}

	plain := scene.default_scene()
	defer scene.destroy(&plain)
	plain_text := scenefile.write(&plain)
	defer delete(plain_text)
	testing.expect(t, !strings.contains(plain_text, "reference"), "a false reference is not written")

	old_text := `odinray scene 1
camera target 0 1 0 yaw 0 pitch 0 distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
material color 1 1 1 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Box" box size 1 1 1
`
	old_scene: scene.Scene
	defer scene.destroy(&old_scene)
	ok, msg = scenefile.read(old_text, &old_scene)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "an old file without a reference line still reads")
	if ok {
		testing.expect_value(t, len(old_scene.nodes), 1)
		if len(old_scene.nodes) == 1 do testing.expect(t, !old_scene.nodes[0].reference, "old nodes default to normal")
	}

	bad_text := strings.concatenate({old_text, "  reference true\n"}, context.temp_allocator)
	bad_scene: scene.Scene
	defer scene.destroy(&bad_scene)
	ok, msg = scenefile.read(bad_text, &bad_scene)
	testing.expect(t, !ok, "reference with extra fields is refused")
	testing.expect(t, strings.contains(msg, "expected 1 fields"), "the bad reference gives a plain field error")
	if msg != "" do delete(msg)
}

@(test)
triangle_counts_skip_reference_nodes :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{})

	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	ref_box := scene.add_node(&s, "RefBox", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	cone := scene.add_node(&s, "ConeUnderRefBox", scene.Shape(scene.Cone{radius = 1, height = 1}), {}, mat)
	ref_group := scene.add_node(&s, "RefGroup", scene.Node_Kind(scene.Group{}), {}, mat)
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	ref_cube := scene.add_node(&s, "RefCube", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)

	scene.find_node(&s, cone).parent = ref_box
	scene.find_node(&s, sphere).parent = ref_group
	scene.find_node(&s, ref_cube).parent = ref_group
	testing.expect(t, scene.set_reference(&s, &h, ref_box, true), "mark the box reference")
	testing.expect(t, scene.set_reference(&s, &h, ref_group, true), "mark the group reference")
	testing.expect(t, scene.set_reference(&s, &h, ref_cube, true), "mark the cube inside reference")

	box_tris := 12
	cone_tris := 2 * 24 - 2
	sphere_tris := 2 * 24 * 15
	total := box_tris + cone_tris + sphere_tris
	testing.expect_value(t, scene.node_triangle_count(&s, box), box_tris)
	testing.expect_value(t, scene.node_triangle_count(&s, ref_box), 0)
	testing.expect_value(t, scene.node_triangle_count(&s, cone), cone_tris)
	testing.expect_value(t, scene.node_triangle_count(&s, ref_group), sphere_tris)
	testing.expect_value(t, scene.node_triangle_count(&s, sphere), sphere_tris)
	testing.expect_value(t, scene.node_triangle_count(&s, ref_cube), 0)

	testing.expect_value(t, scene.node_shape_triangles(&s, scene.find_node(&s, ref_box)), 0)
	testing.expect_value(t, scene.node_shape_triangles(&s, scene.find_node(&s, cone)), cone_tris)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, ref_box)), 0)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, ref_cube)), 0)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, box)), box_tris)

	counts := scene.triangle_counts(&s, ref_box)
	testing.expect_value(t, counts.total, total)
	testing.expect_value(t, counts.selected, 0)
	testing.expect_value(t, scene.triangle_counts(&s, ref_group).selected, sphere_tris)
	testing.expect_value(t, scene.triangle_counts(&s, box).selected, box_tris)
	testing.expect_value(t, scene.triangle_counts(&s, 0).selected, 0)
}

@(test)
reference_toggle_undo_restores_triangle_count :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{})
	_ = scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, mat)
	ball := scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {}, mat)
	ball_tris := 2 * 24 * 15

	counts := scene.triangle_counts(&s, ball)
	testing.expect_value(t, counts.total, 12 + ball_tris)
	testing.expect_value(t, counts.selected, ball_tris)

	testing.expect(t, scene.set_reference(&s, &h, ball, true), "mark the ball reference")
	counts = scene.triangle_counts(&s, ball)
	testing.expect_value(t, counts.total, 12)
	testing.expect_value(t, counts.selected, 0)
	testing.expect_value(t, raster.shape_triangles(&s, scene.find_node(&s, ball)), 0)

	testing.expect(t, scene.set_reference(&s, &h, ball, false), "unmark the ball reference")
	counts = scene.triangle_counts(&s, ball)
	testing.expect_value(t, counts.total, 12 + ball_tris)
	testing.expect_value(t, counts.selected, ball_tris)

	testing.expect(t, scene.undo(&s, &h), "undo the unmark")
	counts = scene.triangle_counts(&s, ball)
	testing.expect_value(t, counts.total, 12)
	testing.expect_value(t, counts.selected, 0)

	testing.expect(t, scene.redo(&s, &h), "redo the unmark")
	counts = scene.triangle_counts(&s, ball)
	testing.expect_value(t, counts.total, 12 + ball_tris)
	testing.expect_value(t, counts.selected, ball_tris)
}

@(test)
level_export_skips_reference_nodes_and_arrivals :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})

	_ = scene.add_node(&s, "NormalBox", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	ref_group := scene.add_node(&s, "RefGroup", scene.Node_Kind(scene.Group{}), {4, 0, 0}, mat)
	child_box := scene.add_node(&s, "ChildBox", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 1, 0}, mat)
	scene.find_node(&s, child_box).parent = ref_group
	reference_mark(&s, ref_group)

	_ = scene.add_node(&s, "NormalLamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 1, radius = 2}), {2, 2, 0}, mat)
	_ = scene.add_node(&s, "NormalStart", scene.Node_Kind(scene.Player_Start{}), {0, 0, 5}, mat)
	_ = scene.add_node(&s, "NormalItem", scene.Node_Kind(scene.Item{kind = .Health}), {1, 0, 5}, mat)

	ref_box := scene.add_node(&s, "RefBox", scene.Shape(scene.Box{size = {2, 2, 2}}), {-4, 1, 0}, mat)
	ref_sphere := scene.add_node(&s, "RefSphere", scene.Shape(scene.Sphere{radius = 1}), {-6, 1, 0}, mat)
	ref_plane := scene.add_node(&s, "RefPlane", scene.Shape(scene.Plane{}), {0, -1, 0}, mat)
	ref_torus := scene.add_node(&s, "RefTorus", scene.Shape(scene.Torus{major = 1, minor = 0.2}), {-8, 1, 0}, mat)
	mesh_id := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	ref_mesh := scene.add_node(&s, "RefMesh", scene.Shape(scene.Mesh_Ref{mesh = mesh_id}), {-10, 1, 0}, mat)
	terrain_node := scene.add_node(&s, "RefTerrain", scene.Shape(scene.Heightfield{
		res = {2, 2}, size = {2, 1, 2}, samples = make([]f32, 4),
	}), {-12, 0, 0}, mat)
	ref_lamp := scene.add_node(&s, "RefLamp", scene.Node_Kind(scene.Lamp{color = {1, 0, 0}, brightness = 1, radius = 2}), {8, 2, 0}, mat)
	ref_start := scene.add_node(&s, "RefStart", scene.Node_Kind(scene.Player_Start{}), {20, 0, 5}, mat)
	ref_item := scene.add_node(&s, "RefItem", scene.Node_Kind(scene.Item{kind = .Health}), {1, 0, 7}, mat)
	for id in ([]scene.Node_ID{ref_box, ref_sphere, ref_plane, ref_torus, ref_mesh, terrain_node, ref_lamp, ref_start, ref_item}) {
		reference_mark(&s, id)
	}

	ref_arrival := scene.add_node(&s, "RefArrival", scene.Node_Kind(scene.Arrival{}), {9, 0, 0}, mat)
	reference_mark(&s, ref_arrival)
	_ = scene.add_node(&s, "PadToRef", scene.Node_Kind(scene.Jump_Pad{landing = ref_arrival}), {10, 0, 0}, mat)
	normal_arrival := scene.add_node(&s, "NormalArrival", scene.Node_Kind(scene.Arrival{}), {12, 0, 0}, mat)
	_ = scene.add_node(&s, "TeleToNormal", scene.Node_Kind(scene.Teleporter{destination = normal_arrival}), {14, 0, 0}, mat)

	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect_value(t, len(lvl.solids), 2)
	testing.expect_value(t, len(lvl.curves), 0)
	testing.expect_value(t, lvl.terrain_prisms, 0)
	testing.expect_value(t, len(lvl.spawns), 1)
	if len(lvl.spawns) == 1 {
		sp := lvl.spawns[0].position
		testing.expect(t, abs(sp.x - 0) < 1e-3 && abs(sp.y - 0) < 1e-3 && abs(sp.z - 5) < 1e-3, "the normal player start is exported")
	}
	testing.expect_value(t, len(lvl.items), 1)
	testing.expect_value(t, len(lvl.lights), 1)
	testing.expect_value(t, len(lvl.jumps), 0)
	testing.expect_value(t, lvl.skipped.unlinked, 1)
	testing.expect_value(t, len(lvl.teleports), 1)
	testing.expect_value(t, lvl.skipped.spheres, 0)
	testing.expect_value(t, lvl.skipped.tori, 0)
	testing.expect_value(t, lvl.skipped.meshes, 0)
	testing.expect_value(t, lvl.skipped.planes, 0)
	testing.expect(t, strings.contains(lvl.skipped_message, "no arrival"), "only the pad to the reference arrival is noted skipped: %q", lvl.skipped_message)
}

@(test)
reference_only_mesh_saves_no_side_files :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}})

	mesh_a := scene.mesh_box({1, 1, 1})
	mesh_a_id := scene.add_mesh(&s, mesh_a)
	mesh_b := scene.mesh_box({1, 1, 1})
	mesh_b_id := scene.add_mesh(&s, mesh_b)

	ref_a := scene.add_node(&s, "RefA", scene.Shape(scene.Mesh_Ref{mesh = mesh_a_id}), {0, 0, 0}, mat)
	testing.expect(t, scene.set_reference(&s, &h, ref_a, true), "mark the mesh node reference")

	dir := test_temp_path(t)
	scene_path := strings.concatenate({dir, "/refs.odinray"}, context.temp_allocator)
	side_a := strings.concatenate({dir, "/refs-mesh1.obj"}, context.temp_allocator)
	side_b := strings.concatenate({dir, "/refs-mesh2.obj"}, context.temp_allocator)

	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "saving a scene with a reference-only mesh succeeds")
	testing.expect(t, !os.exists(side_a), "a mesh used only by a reference node gets no side file")
	testing.expect_value(t, scene.find_mesh(&s, mesh_a_id).source, "")
	testing.expect(t, scenefile.save(scene_path, &s), "the scene file still saves")
	testing.expect(t, os.exists(scene_path), "the scene file exists")

	ref_b := scene.add_node(&s, "RefB", scene.Shape(scene.Mesh_Ref{mesh = mesh_b_id}), {0, 2, 0}, mat)
	testing.expect(t, scene.set_reference(&s, &h, ref_b, true), "mark the second reference-only mesh node")
	_ = scene.add_node(&s, "NormalA", scene.Shape(scene.Mesh_Ref{mesh = mesh_a_id}), {2, 0, 0}, mat)
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "a shared mesh saves")
	testing.expect(t, os.exists(side_a), "a mesh shared with a normal node gets its side file")
	testing.expect(t, reference_same_path(scene.find_mesh(&s, mesh_a_id).source, side_a), "the shared mesh names its side file")
	testing.expect(t, !os.exists(side_b), "a mesh used only by another reference node still gets no side file")

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "node \"RefA\""), "the scene file keeps the reference node")
	testing.expect(t, strings.contains(text, "node \"NormalA\""), "the scene file keeps the normal node")
	testing.expect(t, strings.contains(text, "\n  reference\n"), "the scene file keeps the reference line")
}
