// SPDX-License-Identifier: GPL-2.0-or-later
// Models in exported levels: each closed, convex piece is a solid; what can't be one is named.
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:levels"
import "src:scene"

@(private = "file")
add_model_node :: proc(s: ^scene.Scene, name: string, m: scene.Mesh, at: scene.Vec3) -> scene.Node_ID {
	return scene.add_node(s, name, scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(s, m)}), at, 0)
}

// Is p inside one of the level's solids?
@(private = "file")
solid_at :: proc(l: ^levels.Level, p: scene.Vec3) -> bool {
	for &sol in l.solids {
		inside := true
		for f in sol.faces[:sol.face_count] do if linalg.dot(p - f.point, f.normal) > 1e-4 do inside = false
		if inside do return true
	}
	return false
}

@(test)
a_circle_of_pillars_is_twelve_solids :: proc(t: ^testing.T) {
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	pillar := scene.mesh_box({0.5, 3, 0.5})
	id := scene.add_mesh(&s, pillar)
	node := scene.add_node(&s, "Pillars", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 1.5, 0}, 0)
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Circle), "")
	values := scene.find_mesh(&s, id).recipe.values
	values[scene.CIRCLE_COPIES], values[scene.CIRCLE_RADIUS] = 12, 6
	testing.expect_value(t, scene.recipe_change(&s, &h, id, values), "")
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect_value(t, len(l.solids), 12)
	testing.expect_value(t, l.skipped_message, "")
	for sol in l.solids do testing.expect_value(t, sol.face_count, 6)
	testing.expect(t, !solid_at(&l, {0, 1.5, 0}), "the middle is free")
	hits := 0
	for i in 0 ..< 360 {
		a := math.to_radians(f32(i))
		if solid_at(&l, {6 * math.cos(a), 1.5, 6 * math.sin(a)}) do hits += 1
	}
	testing.expectf(t, hits > 40 && hits < 90, "twelve pillars stand on the ring: %d of 360", hits)
	testing.expect(t, l.have_bounds && l.hi.y > 2.99 && l.lo.x < -5.9, "the level reaches round them")

	q1, q2, q3 := quake.build_map(&l, "x.wad"), quake2.build_map(&l), quake3.build_map(&l)
	defer delete(q1.text)
	defer delete(q2.text)
	defer delete(q3.text)
	for text, i in ([]string{q1.text, q2.text, q3.text}) {
		testing.expectf(t, strings.count(text, "mat0") == 72, "Quake game %d has the twelve pillars' six sides: %d", i, strings.count(text, "mat0"))
	}
	t3d := unreal.write_t3d(&l, .UT99, "")
	defer delete(t3d)
	testing.expectf(t, strings.count(t3d, "CsgOper=CSG_Add") == 12, "and the .t3d: %d", strings.count(t3d, "CsgOper=CSG_Add"))

	scene.find_node(&s, node).game_surface = .Left_Out
	without := levels.describe_scene(&s)
	defer levels.destroy_level(&without)
	testing.expect(t, len(without.solids) == 0 && without.skipped_message == "", "left out when asked, without a word")
}

@(test)
models_turned_mirrored_and_side_by_side_are_solids :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	// two boxes sharing a whole side, as a wall of blocks does
	two := scene.mesh_box({1, 1, 1})
	n := u32(len(two.positions))
	for i in 0 ..< n do append(&two.positions, two.positions[i] + {1, 0, 0})
	for f in two.faces[:6] {
		first := u32(len(two.corners))
		for c in f.first ..< f.first + f.count {
			corner := two.corners[c]
			corner.vertex += n
			append(&two.corners, corner)
		}
		append(&two.faces, scene.Mesh_Face{first, f.count, f.group, false})
	}
	id := add_model_node(&s, "Blocks", two, {0, 2, 0})
	node := scene.find_node(&s, id)
	node.xform.rotation = linalg.quaternion_angle_axis_f32(0.7, {0, 1, 0})
	node.xform.scale = {-2, 1, 0.5}
	// a box whose sides share no points, as many files store it
	loose := scene.mesh_box({1, 1, 1})
	points := make([dynamic]scene.Vec3)
	for &c in loose.corners {
		append(&points, loose.positions[c.vertex])
		c.vertex = u32(len(points) - 1)
	}
	delete(loose.positions)
	loose.positions = points
	add_model_node(&s, "Loose", loose, {5, 1, 0})
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect_value(t, l.skipped_message, "")
	testing.expect_value(t, len(l.solids), 3)
	testing.expect(t, solid_at(&l, {0, 2, 0}) && solid_at(&l, {5, 1, 0}), "where they stand")
	testing.expect(t, !solid_at(&l, {0, 2.6, 0}) && !solid_at(&l, {5.6, 1, 0}), "and not beside")
}

@(test)
a_model_that_cant_be_solid_is_named :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	holed := scene.mesh_box({1, 1, 1})
	pop(&holed.faces)
	add_model_node(&s, "Crate", holed, {0, 1, 0})
	flag: scene.Mesh
	append(&flag.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{1, 1, 0})
	append(&flag.groups, strings.clone("part"))
	_ = scene.mesh_add_face(&flag, {0, 1, 2}, nil, 0)
	add_model_node(&s, "Flag", flag, {3, 1, 0})
	dented := scene.mesh_box({1, 1, 1})
	for &p in dented.positions do if p.x > 0 && p.y > 0 && p.z > 0 do p = {0.1, 0.1, 0.1}
	add_model_node(&s, "Dent", dented, {6, 1, 0})
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect_value(t, len(l.solids), 0)
	for part in ([]string{"models left out: ", "Crate (it isn't closed: 4 open edges)", "Flag (it isn't closed: 3 open edges)", "Dent (a piece of it is hollow or bends inwards)"}) {
		testing.expectf(t, strings.contains(l.skipped_message, part), "%q is in %q", part, l.skipped_message)
	}
}
