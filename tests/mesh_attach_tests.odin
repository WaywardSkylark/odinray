// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:scene"

@(private)
attach_volume :: proc(m: scene.Mesh) -> f32 {
	v: f32
	tris := scene.mesh_triangles(m, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		v += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	return v
}

@(test)
attach_appends_transformed_points_faces_and_frames :: proc(t: ^testing.T) {
	dst := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&dst)
	src := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&src)
	d_moved, s_moved: [dynamic]scene.Vec3
	for p in dst.positions do append(&d_moved, p + {0, 1, 0})
	append(&dst.frames, d_moved)
	for p in src.positions do append(&s_moved, p + {0, 0, 1})
	append(&src.frames, s_moved)
	xf := linalg.matrix4_translate_f32({2, 0, 0})
	testing.expect(t, scene.mesh_attach(&dst, src, xf), "attach succeeds")
	testing.expect(t, len(dst.positions) == 16 && len(dst.faces) == 12, "points and faces appended")
	testing.expectf(t, len(dst.frames[0]) == 16, "frame grows with the attached points")
	expect := src.frames[0][0] + scene.Vec3{2, 0, 0}
	testing.expectf(t, linalg.length(dst.frames[0][8] - expect) < 1e-4, "source frame moved through xf with dst")
	testing.expectf(t, abs(attach_volume(dst) - 16) < 1e-3, "two boxes volume %v", attach_volume(dst))
}

@(test)
attach_copies_a_frameless_source_into_every_dst_frame :: proc(t: ^testing.T) {
	dst := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&dst)
	src := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&src)
	moved: [dynamic]scene.Vec3
	for p in dst.positions do append(&moved, p + {0, 2, 0})
	append(&dst.frames, moved)
	testing.expect(t, scene.mesh_attach(&dst, src, linalg.matrix4_translate_f32({3, 0, 0})), "frameless source attaches")
	testing.expect(t, len(dst.positions) == 16, "base points appended")
	testing.expectf(t, len(dst.frames[0]) == 16, "base points copied into the dst frame too")
	// The copied frame point is the base source point moved by xf, not the moved dst source.
	expect := src.positions[0] + scene.Vec3{3, 0, 0}
	testing.expectf(t, linalg.length(dst.frames[0][8] - expect) < 1e-4, "frameless base went into the frame")
}

@(test)
attach_merges_groups_and_follows_images :: proc(t: ^testing.T) {
	dst: scene.Mesh
	append(&dst.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0}, {1,0,1}, {2,0,1}, {2,0,2}, {1,0,2})
	_ = scene.mesh_add_face(&dst, {0,1,2,3})
	_ = scene.mesh_add_face(&dst, {4,5,6,7}, nil, 1)
	append(&dst.groups, strings.clone("A"), strings.clone("B"))
	append(&dst.group_images, strings.clone(""), strings.clone("b.png"))
	defer scene.mesh_destroy(&dst)

	src: scene.Mesh
	append(&src.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {2,0,0}, {3,0,0}, {3,0,1}, {2,0,1})
	_ = scene.mesh_add_face(&src, {0,1,2,3})
	_ = scene.mesh_add_face(&src, {4,5,6,7}, nil, 1)
	append(&src.groups, strings.clone("A"), strings.clone("C"))
	append(&src.group_images, strings.clone("a.png"), strings.clone("c.png"))
	defer scene.mesh_destroy(&src)

	testing.expect(t, scene.mesh_attach(&dst, src, linalg.matrix4_translate_f32({0, 0, 0})), "attach with groups")
	testing.expect(t, len(dst.groups) == 3, "same name merges, new name appends")
	testing.expect(t, dst.groups[0] == "A" && dst.groups[2] == "C", "group order A, B, C")
	testing.expect(t, dst.group_images[0] == "a.png" && dst.group_images[1] == "b.png" && dst.group_images[2] == "c.png", "images follow groups")
	testing.expect(t, dst.faces[2].group == 0 && dst.faces[3].group == 2, "copied faces point at merged groups")
}

@(test)
attach_mirrored_matrix_flips_winding :: proc(t: ^testing.T) {
	dst: scene.Mesh
	defer scene.mesh_destroy(&dst)
	src := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&src)
	xf := linalg.matrix4_scale_f32({-1, 1, 1})
	testing.expect(t, scene.mesh_attach(&dst, src, xf), "negative scale attach succeeds")
	testing.expect(t, len(dst.faces) == 6, "all faces appended")
	testing.expectf(t, abs(attach_volume(dst) - 8) < 1e-3, "mirrored faces still point outwards, volume %v", attach_volume(dst))
	testing.expect(t, dst.positions[1].x < 0, "points mirrored through xf")
}

@(test)
attach_refuses_frame_mismatch_atomically :: proc(t: ^testing.T) {
	dst := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&dst)
	src := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&src)
	moved: [dynamic]scene.Vec3
	for p in src.positions do append(&moved, p + {0, 1, 0})
	append(&src.frames, moved)
	faces, points := len(dst.faces), len(dst.positions)
	testing.expect(t, !scene.mesh_attach(&dst, src, linalg.matrix4_translate_f32({0, 0, 0})), "one animated side against a still dst is refused")
	testing.expect(t, len(dst.faces) == faces && len(dst.positions) == points && len(dst.frames) == 0, "refusal changes nothing")
}
