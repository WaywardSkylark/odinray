// SPDX-License-Identifier: MIT
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private)
rig_near :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

// An arm of two bones: a root at the origin and an elbow one unit up. Turning the elbow turns only
// the points weighted to it; turning the root carries the elbow along; a point with no weights stays.
@(test)
rig_bones_turn_their_points_and_carry_their_children :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0.5, 0}, scene.Vec3{0, 2, 0}, scene.Vec3{5, 5, 5})
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	append(&m.bones, scene.Mesh_Bone{parent = 0, rest = linalg.matrix4_translate(scene.Vec3{0, 1, 0}), turn = 1})
	append(&m.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	append(&m.skin, scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}})

	scene.mesh_pose_update(&m)
	testing.expect(t, len(m.posed) == 0, "an unposed mesh draws its own points")

	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	m.bones[1].turn = quarter
	scene.mesh_pose_update(&m)
	pts := scene.mesh_points(m)
	testing.expect(t, rig_near(pts[0], {0, 0.5, 0}), "the root's point stays when only the elbow turns")
	testing.expect(t, rig_near(pts[1], {-1, 1, 0}), "the elbow's point turns about the elbow")
	testing.expect(t, rig_near(pts[2], {5, 5, 5}), "a point without weights stays")

	m.bones[0].turn = quarter
	scene.mesh_pose_update(&m)
	pts = scene.mesh_points(m)
	testing.expect(t, rig_near(pts[0], {-0.5, 0, 0}), "the root's point turns about the root")
	testing.expect(t, rig_near(pts[1], {-1, -1, 0}), "the elbow is carried by the root, and its turn adds on")
	testing.expect(t, rig_near(m.positions[1], {0, 2, 0}), "posing never changes the rest shape")

	m.bones[0].turn = 1
	m.bones[1].turn = 1
	scene.mesh_pose_update(&m)
	testing.expect(t, len(m.posed) == 0, "back to unposed")
}
